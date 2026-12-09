local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local Texture = import("goluwa/render/texture.lua")
local event = import("goluwa/event.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local snow_surface = import("goluwa/render3d/weather/snow_surface.lua")
local snow_press = import("goluwa/render3d/weather/snow_press.lua")
local snow_cover = {}
snow_cover.MIN_DEPTH = 0.01
snow_cover.EDGE_JUMP = 0.1
-- snow rises from an edge to its full depth over the depth divided by this (how steep cohesive snow stands where it
-- has no support beside it), with a rounded profile, so a narrow top holds a ridge about as tall as it is wide
snow_cover.EDGE_RISE = 2.5
snow_cover.MAX_LIP_TEXELS = 24
-- the snow's top is blurred over about this many times its depth, so relief smaller than the snow is buried under a
-- soft swell instead of showing through it
snow_cover.SMOOTH = 1
snow_cover.MAX_SMOOTH_TEXELS = 32
local SLOTS = 8
-- a step between two texels of the map that snow does not bridge: steeper in the world than snow lies on and taller
-- than the jump. the map looks along the fall, which wind tilts, so a depth difference alone would read ordinary ground
-- sloping away from the wind as a ledge
snow_cover.STEP_SLOPE = math.tan(math.rad(50))
-- snow buries a step much lower than itself: only one taller than this share of its depth (or EDGE_JUMP) is a ledge
snow_cover.BURY = 0.8
-- deep snow buries the ground under anything narrow (a branch, a rail, a bench) as flakes drift in from its sides:
-- where the surface falls to a floor on both sides within this many times the depth, the ground layer runs on under
-- it at the floor's height, and the snow on top of the narrow thing is a layer of caps of its own
snow_cover.BRIDGE = 1
snow_cover.MAX_BRIDGE_TEXELS = 32
local STEP_BLOCK = {
	{"axis_x", "vec3"},
	{"axis_y", "vec3"},
	{"axis_z", "vec3"},
	{"step_texel", "float"},
	{"step_depth_per_meter", "float"},
	{"step_jump", "float"},
}
local params = {}

local function write_step_block(block)
	for i = 0, 2 do
		block.axis_x[i] = params.axis_x[i + 1]
		block.axis_y[i] = params.axis_y[i + 1]
		block.axis_z[i] = params.axis_z[i + 1]
	end

	block.step_texel = params.texel
	block.step_depth_per_meter = params.depth_per_meter
	block.step_jump = math.max(snow_cover.EDGE_JUMP, params.depth * snow_cover.BURY)
end

local function get_step_glsl(block_name)
	return (
		[[
		bool snow_step(vec2 texels, float depth_difference) {
			vec3 d = ($B.axis_x * texels.x + $B.axis_y * texels.y) * $B.step_texel + $B.axis_z * (depth_difference / $B.step_depth_per_meter);
			return abs(d.y) > $B.step_jump && abs(d.y) > ]] .. string.format("%.4f", snow_cover.STEP_SLOPE) .. [[ * length(d.xz);
		}
	]]
	):gsub("%$B", block_name)
end

local shared = {}

local function get_pipeline()
	if shared.pipeline then return shared.pipeline end

	shared.pipeline = EasyPipelineCompute.New{
		Name = "snow_cover",
		DescriptorSetCount = SLOTS,
		StorageImages = {
			{Name = "snow_map", Format = "rg32f", Access = "writeonly"},
			{Name = "caps_map", Format = "rg32f", Access = "writeonly"},
		},
		SampledImages = {{Name = "shelter"}},
		UniformBuffers = {
			{
				Name = "snow_params",
				Block = {
					{"size", "int"},
					{"lip_texels", "int"},
					{"bridge_texels", "int"},
					{"depth_per_meter", "float"},
					{"texel", "float"},
					{"depth", "float"},
					{"lip", "float"},
					unpack(STEP_BLOCK),
				},
				Write = function(self, block)
					block.size = params.size
					block.lip_texels = params.lip_texels
					block.bridge_texels = params.bridge_texels
					block.depth_per_meter = params.depth_per_meter
					block.texel = params.texel
					block.depth = params.depth
					block.lip = params.lip
					write_step_block(block)
					return block
				end,
			},
		},
		Shader = get_step_glsl("snow_params") .. [[
			float shelter_depth(ivec2 p) {
				p = clamp(p, ivec2(0), ivec2(snow_params.size - 1));
				return texelFetch(shelter, p, 0).r;
			}

			void main() {
				ivec2 p = ivec2(gl_GlobalInvocationID.xy);

				if (p.x >= snow_params.size || p.y >= snow_params.size) return;

				float d = shelter_depth(p);

				if (d >= 0.9999) {
					imageStore(snow_map, p, vec4(2.0, d, 0.0, 0.0));
					imageStore(caps_map, p, vec4(2.0, d, 0.0, 0.0));
					return;
				}

				float dpm = snow_params.depth_per_meter;
				float dl = shelter_depth(p - ivec2(1, 0));
				float dr = shelter_depth(p + ivec2(1, 0));
				float dd = shelter_depth(p - ivec2(0, 1));
				float du = shelter_depth(p + ivec2(0, 1));
				float sx = !snow_step(vec2(2.0, 0.0), dr - dl) ? (dr - dl) * 0.5 : (abs(dr - d) < abs(dl - d) ? dr - d : d - dl);
				float sy = !snow_step(vec2(0.0, 2.0), du - dd) ? (du - dd) * 0.5 : (abs(du - d) < abs(dd - d) ? du - d : d - dd);
				vec2 slope = vec2(sx, sy) / (dpm * snow_params.texel);
				// the map looks along the fall, which wind tilts far for slow snow; what holds snow is the slope against
				// gravity, so the surface's normal is rebuilt in the world from its slope across the map
				float up = normalize(slope.x * snow_params.axis_x + slope.y * snow_params.axis_y - snow_params.axis_z).y;
				float nearest = float(snow_params.lip_texels + 1);

				for (int i = 0; i < 16; i++) {
					float a = float(i) * 0.3926991;
					vec2 dir = vec2(cos(a), sin(a));

					for (int r = 1; r <= snow_params.lip_texels; r++) {
						if (float(r) >= nearest) break;

						ivec2 q = p + ivec2(round(dir * float(r)));

						if (any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q, ivec2(snow_params.size)))) break;

						// only where the surface falls away: snow piles against a wall rather than thinning toward it
						float drop = shelter_depth(q) - d;

						if (drop > 0.0 && snow_step(vec2(q - p), drop)) {
							nearest = float(r);
							break;
						}
					}
				}

				float t = clamp((nearest - 0.5) * snow_params.texel / snow_params.lip, 0.0, 1.0);
				float taper = 1.0 - (1.0 - t) * (1.0 - t);
				float thickness = snow_params.depth * smoothstep(0.5, 0.87, up) * taper;
				// under something narrow: the floor it stands over on both sides along one axis, at this point between them
				float floor_depth = 2.0;
				float span = 1e9;
				const ivec2 AXES[4] = ivec2[4](ivec2(1, 0), ivec2(0, 1), ivec2(1, 1), ivec2(1, -1));

				for (int a = 0; a < 4; a++) {
					float found[2] = float[2](2.0, 2.0);
					float reach[2] = float[2](0.0, 0.0);

					for (int side = 0; side < 2; side++) {
						ivec2 dir = AXES[a] * (side == 0 ? 1 : -1);

						for (int r = 1; r <= snow_params.bridge_texels; r++) {
							ivec2 q = p + dir * r;

							if (any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q, ivec2(snow_params.size)))) break;

							float below = shelter_depth(q);

							if (below - d > 0.0 && snow_step(vec2(q - p), below - d)) {
								found[side] = below;
								reach[side] = float(r) * length(vec2(AXES[a]));
								break;
							}
						}
					}

					if (found[0] < 1.5 && found[1] < 1.5 && reach[0] + reach[1] < span) {
						span = reach[0] + reach[1];
						floor_depth = mix(found[0], found[1], reach[0] / span);
					}
				}

				if (floor_depth < 1.5) {
					imageStore(snow_map, p, vec4(floor_depth - snow_params.depth * dpm, floor_depth, 0.0, 0.0));
					imageStore(caps_map, p, vec4(d - thickness * dpm, d, 0.0, 0.0));
					return;
				}

				imageStore(snow_map, p, vec4(d - thickness * dpm, d, 0.0, 0.0));
				imageStore(caps_map, p, vec4(2.0, d, 0.0, 0.0));
			}
		]],
	}
	return shared.pipeline
end

local get_smooth_pipeline

do
	local pipelines = {}

	function get_smooth_pipeline(axis)
		if pipelines[axis] then return pipelines[axis] end

		pipelines[axis] = EasyPipelineCompute.New{
			Name = "snow_cover_smooth_" .. axis,
			DescriptorSetCount = SLOTS,
			StorageImages = {
				{Name = "source_map", Format = "rg32f", Access = "readonly"},
				{Name = "target_map", Format = "rg32f", Access = "writeonly"},
			},
			UniformBuffers = {
				{
					Name = "smooth_params",
					Block = {
						{"size", "int"},
						{"radius", "int"},
						{"axis", "int"},
						unpack(STEP_BLOCK),
					},
					Write = function(self, block)
						block.size = params.size
						block.radius = params.smooth_radius
						block.axis = axis
						write_step_block(block)
						return block
					end,
				},
			},
			Shader = get_step_glsl("smooth_params") .. [[
				void main() {
					ivec2 p = ivec2(gl_GlobalInvocationID.xy);

					if (p.x >= smooth_params.size || p.y >= smooth_params.size) return;

					vec2 center = imageLoad(source_map, p).rg;

					if (center.r > 1.5) {
						imageStore(target_map, p, vec4(center, 0.0, 0.0));
						return;
					}

					bool first = smooth_params.axis == 0;
					ivec2 step_dir = first ? ivec2(1, 0) : ivec2(0, 1);
					int radius = smooth_params.radius;
					float sigma = float(radius) * 0.5 + 0.5;
					float sum = 0.0;
					float weight_sum = 0.0;

					for (int i = -radius; i <= radius; i++) {
						ivec2 q = clamp(p + step_dir * i, ivec2(0), ivec2(smooth_params.size - 1));
						vec2 n = imageLoad(source_map, q).rg;

						if (n.r > 1.5 || snow_step(vec2(step_dir * i), n.g - center.g)) continue;

						float w = exp(-float(i * i) / (2.0 * sigma * sigma));
						sum += n.r * w;
						weight_sum += w;
					}

					// the top is blurred, not the thickness, so the snow is thinner over a bump and deeper around it; it
					// never sinks below the surface, where what stands taller than the snow shows through
					float top = sum / weight_sum;
					imageStore(target_map, p, vec4(first ? top : min(top, center.g), center.g, 0.0, 0.0));
				}
			]],
		}
		return pipelines[axis]
	end
end

-- a snow map and its mesh over one shelter map, with the caps on narrow things as a second map and mesh; coarse ones
-- give way to the fine one where it covers. each uses four of the pipelines' descriptor slots, so two can be built in
-- one frame
local SnowCover = {}
SnowCover.__index = SnowCover
local instances = {}

-- surfaces: {level, half_size, cells} for each mesh drawn over the map, finest first
function snow_cover.New(name, coarse, surfaces)
	local self = setmetatable(
		{
			name = name,
			coarse = coarse,
			state = {},
			slot_base = #instances * 4,
			surfaces = {},
			caps = {},
			matrix = ffi.new("float[16]"),
			built = false,
			blend = {matrix = ffi.new("float[16]"), inverse = ffi.new("float[16]")},
		},
		SnowCover
	)
	assert(self.slot_base + 4 <= SLOTS, "too many snow covers for the descriptor slots")

	for i, config in ipairs(surfaces) do
		self.surfaces[i] = snow_surface.New(name .. "_" .. config.level, config.level, config.half_size, config.cells)
		self.caps[i] = snow_surface.New(
			name .. "_caps_" .. config.level,
			config.level,
			config.half_size,
			config.cells,
			true
		)
	end

	instances[#instances + 1] = self
	return self
end

function SnowCover:Build(map, cmd)
	local state = self.state
	local shelter = map:GetDepthTexture(1)
	local size = shelter:GetWidth()

	if not state.layers or state.layers[1].texture:GetWidth() ~= size then
		state.layers = {}

		for i = 1, 2 do
			state.layers[i] = {
				raw = Texture.New{
					width = size,
					height = size,
					format = "r32g32_sfloat",
					mip_map_levels = 1,
					image = {usage = {"storage"}},
				},
				blurred = Texture.New{
					width = size,
					height = size,
					format = "r32g32_sfloat",
					mip_map_levels = 1,
					image = {usage = {"storage"}},
				},
				texture = Texture.New{
					width = size,
					height = size,
					format = "r32g32_sfloat",
					mip_map_levels = 1,
					image = {usage = {"sampled", "storage"}},
					sampler = {
						min_filter = "linear",
						mag_filter = "linear",
						wrap_s = "clamp_to_edge",
						wrap_t = "clamp_to_edge",
					},
				},
			}
		end
	end

	local m = map:GetLightSpaceMatrix(1)
	local texel = map:GetCascadeTexelWorldSize(1)
	local depth = surface_weather.snow_depth
	params.size = size
	params.depth_per_meter = math.sqrt(m.m02 * m.m02 + m.m12 * m.m12 + m.m22 * m.m22)
	local axis_x = Vec3(m.m00, m.m10, m.m20):GetNormalized()
	local axis_y = Vec3(m.m01, m.m11, m.m21):GetNormalized()
	local axis_z = Vec3(m.m02, m.m12, m.m22):GetNormalized()
	params.axis_x = {axis_x.x, axis_x.y, axis_x.z}
	params.axis_y = {axis_y.x, axis_y.y, axis_y.z}
	params.axis_z = {axis_z.x, axis_z.y, axis_z.z}
	params.texel = texel
	params.depth = depth
	params.lip = math.max(depth / snow_cover.EDGE_RISE, texel)
	params.lip_texels = math.min(math.ceil(params.lip / texel), snow_cover.MAX_LIP_TEXELS)
	params.smooth_radius = math.max(
		math.min(math.ceil(depth * snow_cover.SMOOTH / texel), snow_cover.MAX_SMOOTH_TEXELS),
		1
	)
	params.bridge_texels = math.min(math.ceil(depth * snow_cover.BRIDGE / texel), snow_cover.MAX_BRIDGE_TEXELS)
	local slot = ((render.GetCurrentFrame() or 1) - 1) % 2 * 2 + 1 + self.slot_base
	local groups = math.ceil(size / 8)
	local floor, caps = state.layers[1], state.layers[2]
	local pipeline = get_pipeline()
	pipeline:BindStorageImage(cmd, slot, "snow_map", floor.raw)
	pipeline:BindStorageImage(cmd, slot, "caps_map", caps.raw)
	pipeline:BindSampledImage(cmd, slot, "shelter", shelter)
	pipeline:UploadConstants()
	pipeline.pipeline:Dispatch(cmd, groups, groups, 1, slot, pipeline.dynamic_offsets)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	local horizontal = get_smooth_pipeline(0)
	local vertical = get_smooth_pipeline(1)

	for i, layer in ipairs(state.layers) do
		horizontal:BindStorageImage(cmd, slot + i - 1, "source_map", layer.raw)
		horizontal:BindStorageImage(cmd, slot + i - 1, "target_map", layer.blurred)
		horizontal:UploadConstants()
		horizontal.pipeline:Dispatch(cmd, groups, groups, 1, slot + i - 1, horizontal.dynamic_offsets)
	end

	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}

	for i, layer in ipairs(state.layers) do
		vertical:BindStorageImage(cmd, slot + i - 1, "source_map", layer.blurred)
		vertical:BindStorageImage(cmd, slot + i - 1, "target_map", layer.texture)
		vertical:UploadConstants()
		vertical.pipeline:Dispatch(cmd, groups, groups, 1, slot + i - 1, vertical.dynamic_offsets)
	end

	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	render.TransitionResourceToShaderRead(floor.texture, {cmd = cmd})
	render.TransitionResourceToShaderRead(caps.texture, {cmd = cmd})
	local coarse = not self.coarse and snow_cover.coarse.built and snow_cover.coarse.blend or nil

	for i, surface in ipairs(self.surfaces) do
		surface:Build(cmd, floor.texture, m, size, params.depth_per_meter, coarse)
		self.caps[i]:Build(cmd, caps.texture, m, size, params.depth_per_meter)
	end

	m:CopyToFloatPointer(self.matrix)
	self.built = true

	-- what the fine cover turns into toward its edge; it is built again to meet the new coarse snow
	if self.coarse then
		self.blend.texture = floor.texture
		ffi.copy(self.blend.matrix, self.matrix, 64)
		m:GetInverse(Matrix44()):CopyToFloatPointer(self.blend.inverse)

		if snow_cover.near.state.map then
			snow_cover.near.state.pending = snow_cover.near.state.map
		end
	end

	if not self.coarse then surface_weather.snow_near_matrix = self.matrix end
end

function SnowCover:Update(map)
	local state = self.state
	local rendered = map.cascade[1].last_rendered_frame

	-- a map waiting to be drawn again (invalidated, or the scene changed) keeps the snow it has meanwhile; hiding it
	-- for those frames would blink it out and leave what is under it in the antialiasing's history
	if
		surface_weather.snow_depth >= snow_cover.MIN_DEPTH and
		map.enabled and
		not rendered
	then
		return
	end

	if surface_weather.snow_depth < snow_cover.MIN_DEPTH or not map.enabled then
		state.key = nil
		self.built = false

		for i, surface in ipairs(self.surfaces) do
			surface:Hide()
			self.caps[i]:Hide()
		end

		if not self.coarse then surface_weather.snow_near_matrix = nil end

		return
	end

	local key = rendered .. " " .. surface_weather.snow_depth
	state.map = map

	if key ~= state.key then
		state.key = key
		state.pending = map
	end
end

-- the light space matrix the cover's mesh was last built with (16 floats), or nil while it shows nothing
function SnowCover:GetMatrix()
	return self.built and self.matrix or nil
end

-- what was pressed into the snow this frame (snow_press) is put into the fine cover's mesh, not the caps (nothing
-- walks on a rail) nor the coarse cover, which the fine one covers where it presses
event.AddListener("PreRenderPass", "snow_cover", function()
	local cmd = render.GetCommandBuffer()
	snow_press.Flush(cmd)

	for _, cover in ipairs(instances) do
		local map = cover.state.pending

		if map then
			cover.state.pending = nil
			cover:Build(map, cmd)
		end
	end

	local pressed = snow_press.ConsumeDirty()

	if pressed and snow_cover.near.built then
		if pressed ~= "all" then
			local margin = surface_weather.snow_depth * 2
			pressed[2], pressed[5] = pressed[2] - margin, pressed[5] + margin
		end

		for _, surface in ipairs(snow_cover.near.surfaces) do
			surface:Refresh(cmd, pressed)
		end
	end
end)

snow_cover.coarse = snow_cover.New("coarse", true, {{level = snow_surface.LEVELS, half_size = 0.5, cells = 512}})
snow_cover.near = snow_cover.New(
	"near",
	false,
	{
		{level = 0, half_size = 0.125, cells = 512},
		{level = 1, half_size = 0.25, cells = 512},
		{level = 2, half_size = 0.5, cells = 512},
	}
)
return snow_cover
