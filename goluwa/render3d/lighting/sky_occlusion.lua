local pvars = import("goluwa/cli/pvars.lua")
local event = import("goluwa/event.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local Entity = import("goluwa/entities/entity.lua")
local ShadowMap = import("goluwa/render3d/shadows/map.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local ffi = require("ffi")
-- how much of the sky reaches a place, for when nothing is traced. A map seen from straight above gives the heights
-- around each cell, and each cell keeps four of them: a quarter of what is around it is lower than the first, half of
-- it lower than the second and so on, so they say how much of it lies above a place
local sky_occlusion = {}
sky_occlusion.SIZE = 128
-- meters
sky_occlusion.CELL = 1
-- the map moves with the camera in steps of this many cells
sky_occlusion.SNAP = 16
sky_occlusion.HEIGHT_MAP_SIZE = 512
sky_occlusion.HEIGHT_MAP_DEPTH = 300
sky_occlusion.GROUP = 8
-- the share of the sky's light that is anywhere, for all that bounces. Rooms with an opening get about that much
sky_occlusion.BOUNCE = 0.015
pvars.StartGroup("Lighting", "Sky occlusion", {store = false})
local enabled = pvars.Setup2{
	key = "sky_occlusion",
	default = true,
	help = "without ray traced global illumination, darken what lies below roofs, trees and bridges by a map of the heights around the camera",
}
pvars.EndGroup()
local state

local function create_state()
	local caster = Entity.New{Name = "sky_occlusion_caster", transform = {}}
	-- it stays when the world is cleared
	caster:UnParent()
	caster.transform:SetRotation(Quat(-1, 0, 0, 1):Normalize())
	local map = ShadowMap.New{
		mode = "directional",
		directional_projection_mode = "orthographic",
		light = caster,
		size = Vec2() + sky_occlusion.HEIGHT_MAP_SIZE,
		format = "d16_unorm",
		cascade_count = 1,
		ortho_size = (sky_occlusion.SIZE * sky_occlusion.CELL) / 2 + 1,
		far_plane = sky_occlusion.HEIGHT_MAP_DEPTH,
		role = "heights",
	}
	map:SetUpdatePolicy{shadow_update_mode = "on_move", static_only = true}
	return {
		caster = caster,
		map = map,
		rect = ffi.new("float[4]"),
		params = {origin = ffi.new("float[2]"), height_matrix = ffi.new("float[16]")},
		buffer = render.CreateBuffer{
			byte_size = sky_occlusion.SIZE ^ 2 * 16,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"device_local"},
			label = "sky_occlusion",
		},
		heights = render.CreateBuffer{
			byte_size = sky_occlusion.SIZE ^ 2 * 2 * 4,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"device_local"},
			label = "sky_occlusion_heights",
		},
		pipeline = EasyPipelineCompute.New{
			Name = "sky_occlusion",
			DescriptorSetCount = math.max(render.GetSwapchainImageCount() or 1, 1) + 1,
			LocalSize = {x = sky_occlusion.GROUP, y = sky_occlusion.GROUP, z = 1},
			Block = {
				{"cells", "uint64_t"},
				{"heights", "uint64_t"},
				{"height_matrix", "mat4"},
				{"origin", "vec2"},
				{"height_texture", "int"},
				{"lowest", "float"},
				{"stage", "int"},
			},
			Write = function(self, block)
				local p = state.params
				block.cells, block.heights = p.cells, p.heights
				block.stage = p.stage
				ffi.copy(block.height_matrix, p.height_matrix, 64)
				block.origin[0], block.origin[1] = p.origin[0], p.origin[1]
				block.height_texture = p.height_texture
				block.lowest = p.lowest
				return block
			end,
			Shader = [[
				#define SIZE ]] .. sky_occlusion.SIZE .. [[

				#define CELL ]] .. ("%.3f"):format(sky_occlusion.CELL) .. [[

				// the cells at most 3 away
				#define SAMPLES 29
				struct SkyOcclusionCells_t { float4 c[]; }; typealias SkyOcclusionCells = Ptr<SkyOcclusionCells_t>;
				struct SkyOcclusionHeights_t { float h[]; }; typealias SkyOcclusionHeights = Ptr<SkyOcclusionHeights_t>;

				uint cell_index(int2 p) {
					p = clamp(p, int2(0), int2(SIZE - 1));
					return uint(p.y * SIZE + p.x);
				}

				float fetch_height(float2 xz) {
					float4x4 m = compute.height_matrix;
					int2 size = texture_size(TEXTURE(compute.height_texture), 0);
					float4 clip = mul(float4(xz.x, 0.0, xz.y, 1.0), m);
					float2 uv = clip.xy / clip.w * 0.5 + 0.5;
					float stored = fetch_texel(TEXTURE(compute.height_texture), clamp(int2(uv * float2(size)), int2(0), size - 1), 0).r;
					// straight down, so depth changes with height alone
					return stored <= 0.0 || stored >= 1.0 ? 0.0 : max((stored - m[3].z) / m[1].z - compute.lowest, 0.0);
				}

				void main() {
					int2 p = int2(thread_id.xy);
					uint count = uint(SIZE * SIZE);

					// what does not cover a whole cell, as a lamp post or a fence, hides no sky worth mentioning
					if (compute.stage == 0) {
						float lowest = 1e9;

						for (int i = 0; i < 16; i++) {
							lowest = min(lowest, fetch_height(compute.origin + (float2(p) + (float2(float(i % 4), float(i / 4)) + 0.5) / 4.0) * CELL));
						}

						SkyOcclusionHeights(compute.heights).h[cell_index(p)] = lowest;
						return;
					}

					// a roof reaches further than it does, or the blur lets in light along the walls below it
					if (compute.stage == 1) {
						float highest = 0.0;

						for (int y = -2; y <= 2; y++) {
							for (int x = -2; x <= 2; x++) {
								if (x * x + y * y > 5) continue;

								highest = max(highest, SkyOcclusionHeights(compute.heights).h[cell_index(p + int2(x, y))]);
							}
						}

						SkyOcclusionHeights(compute.heights).h[count + cell_index(p)] = highest;
						return;
					}

					float around[SAMPLES];
					float weights[SAMPLES];
					float total = 0.0;
					int samples = 0;

					for (int y = -3; y <= 3; y++) {
						for (int x = -3; x <= 3; x++) {
							if (x * x + y * y > 9) continue;

							around[samples] = SkyOcclusionHeights(compute.heights).h[count + cell_index(p + int2(x, y))];
							weights[samples] = 1.0 - float(x * x + y * y) / 12.25;
							total += weights[samples];
							samples++;
						}
					}

					float4 levels = float4(1e9);

					for (int i = 0; i < SAMPLES; i++) {
						float share = 0.0;

						for (int k = 0; k < SAMPLES; k++) {
							if (around[k] <= around[i]) share += weights[k];
						}

						share /= total;

						for (int level = 0; level < 4; level++) {
							if (share >= min(float(level + 1) / 4.0, 0.95)) levels[level] = min(levels[level], around[i]);
						}
					}

					SkyOcclusionCells(compute.cells).c[cell_index(p)] = levels;
				}
			]],
		},
	}
end

function sky_occlusion.IsActive()
	return enabled:Get() and not render.GetDevice().ray_query_supported
end

event.AddListener("Update", "sky_occlusion", function()
	if not (render3d.pipelines and render3d.pipelines.sky_occlusion) then return end

	if not sky_occlusion.IsActive() then
		if state then state.map:SetEnabled(false) end

		return
	end

	state = state or create_state()
	state.map:SetEnabled(true)
	local step = sky_occlusion.CELL * sky_occlusion.SNAP
	local camera = render3d.GetCamera():GetPosition()
	state.caster.transform:SetPosition(
		Vec3(
			math.floor(camera.x / step + 0.5) * step,
			math.floor(camera.y / step + 0.5) * step,
			math.floor(camera.z / step + 0.5) * step
		)
	)
end)

function sky_occlusion.Draw(cmd)
	if not state or not sky_occlusion.IsActive() then return end

	local map = state.map

	if not map:IsCascadeSampleable(1) or state.drawn_frame == map.last_update_frame then
		return
	end

	state.drawn_frame = map.last_update_frame
	local center = state.caster.transform:GetPosition()
	local half = sky_occlusion.SIZE * sky_occlusion.CELL / 2
	local p = state.params
	local lowest = center.y - sky_occlusion.HEIGHT_MAP_DEPTH / 2
	p.cells, p.heights = state.buffer:GetDeviceAddress(), state.heights:GetDeviceAddress()
	p.origin[0], p.origin[1] = center.x - half, center.z - half
	p.lowest = lowest
	p.height_texture = state.pipeline:GetTextureIndex(map:GetDepthTexture(1))
	map:GetLightSpaceMatrix(1):CopyToFloatPointer(p.height_matrix)
	local slot = (
			(
				render.GetCurrentFrame() or
				1
			) - 1
		) % math.max(render.GetSwapchainImageCount() or 1, 1) + 1
	local groups = sky_occlusion.SIZE / sky_occlusion.GROUP
	gpu_timing.BeginScope(cmd, "sky_occlusion", "lighting")
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}

	for stage = 0, 2 do
		p.stage = stage
		state.pipeline:Dispatch(cmd, groups, groups, 1, slot)
		cmd:PipelineBarrier{
			srcStage = "compute",
			dstStage = stage == 2 and "all_commands" or "compute",
			memoryBarrier = true,
		}
	end

	gpu_timing.EndScope(cmd)
	state.rect[0], state.rect[1], state.rect[2], state.rect[3] = p.origin[0], p.origin[1], 1 / sky_occlusion.CELL, lowest
	state.ready = true
end

function sky_occlusion.GetBlockLayout()
	return {
		{"sky_occlusion", "uint64_t"},
		{"sky_occlusion_rect", "vec4"},
	}
end

function sky_occlusion.WriteBlock(block)
	if not (state and state.ready and sky_occlusion.IsActive()) then
		block.sky_occlusion = 0
		return
	end

	block.sky_occlusion = state.buffer:GetDeviceAddress()
	ffi.copy(block.sky_occlusion_rect, state.rect, 16)
end

function sky_occlusion.GetGLSL()
	return [[
		struct SkyOcclusionCells_t { float4 c[]; }; typealias SkyOcclusionCells = Ptr<SkyOcclusionCells_t>;

		bool sky_occlusion_available() {
			return gi_data.sky_occlusion != 0ul;
		}

		float sky_occlusion_cell(uint i, float height) {
			return dot(saturate((height - SkyOcclusionCells(gi_data.sky_occlusion).c[i]) * 2.0 + 1.0), float4(0.25));
		}

		// how much of the sky a surface sees, with a normal of 0 a place in the air
		float sky_occlusion_visibility(float3 P, float3 N) {
			static const int SIZE = ]] .. sky_occlusion.SIZE .. [[;
			float4 rect = gi_data.sky_occlusion_rect;
			// on the side of a wall that it faces
			float2 position = (P.xz + N.xz * 2.0 - rect.xy) * rect.z - 0.5;
			float2 inside = min(position, float2(float(SIZE - 1)) - position);
			float border = saturate(min(inside.x, inside.y) / 8.0);

			if (border <= 0.0) return 1.0;

			int2 cell = int2(floor(position));
			float2 f = position - float2(cell);
			uint i = uint(cell.y * SIZE + cell.x);
			// a ceiling and the top of a wall lie just below the roof
			float height = P.y - rect.w + 0.1 - 0.75 * (1.0 - N.y);
			float visibility = lerp(
				lerp(sky_occlusion_cell(i, height), sky_occlusion_cell(i + 1u, height), f.x),
				lerp(sky_occlusion_cell(i + uint(SIZE), height), sky_occlusion_cell(i + uint(SIZE) + 1u, height), f.x),
				f.y
			);
			return lerp(1.0, visibility, border);
		}

		// what is left of the sky's light in a direction, and what bounces around, which has no direction or color
		float3 sky_occlusion_light(float3 sky, float3 mean, float visibility) {
			return lerp(float3(luminance(mean) * ]] .. ("%.4f"):format(sky_occlusion.BOUNCE) .. [[), sky, visibility);
		}
	]]
end

return sky_occlusion
