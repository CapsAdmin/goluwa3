local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local pvars = import("goluwa/cli/pvars.lua")
local light_grid = {}
import.loaded["goluwa/render3d/lighting/light_grid.lua"] = light_grid
local scene_lights = import("goluwa/render3d/lighting/scene_lights.lua")
pvars.StartGroup("Rendering", "Lights", {store = false})
local cull_luminance = pvars.Setup2{
	key = "r_light_grid_cull_luminance",
	default = 0.001,
	help = "a light is left out of a light grid cell when it cannot light a white surface in the cell brighter than this, in exposed luminance (18% grey is 0.18), so lights far below the current exposure cost nothing; 0 keeps every light within its range",
}
pvars.EndGroup()
light_grid.LEVELS = 4
light_grid.DIM = 32
light_grid.CELL_SIZE = 2
light_grid.words = scene_lights.capacity / 32
local HEADER_BYTES = 16 * light_grid.LEVELS + 16
local BINDING_GRID = 1
local rt_stage = nil
local buffer = nil

function light_grid.SetCapacity(cmd, capacity)
	if capacity / 32 == light_grid.words then return end

	light_grid.words = capacity / 32

	if buffer then
		buffer:Remove()
		buffer = nil
		light_grid.GetBuffer(cmd)
	end
end

function light_grid.GetBuffer(cmd)
	if not buffer then
		rt_stage = render.GetDevice().ray_tracing_supported and "ray_tracing_shader_khr" or nil
		buffer = render.CreateBuffer{
			byte_size = HEADER_BYTES + (
					light_grid.LEVELS * light_grid.DIM ^ 3 + 1
				) * light_grid.words * 4,
			buffer_usage = {"storage_buffer", "transfer_dst"},
			memory_property = {"device_local"},
			label = "light_grid",
		}
		cmd:FillBuffer(buffer, 0, buffer:GetSize(), 0)
		cmd:PipelineBarrier{
			srcStage = "transfer",
			dstStage = {"compute", "fragment", rt_stage},
			bufferBarriers = {
				{
					buffer = buffer,
					srcAccessMask = "transfer_write",
					dstAccessMask = "shader_read",
				},
			},
		}
	end

	return buffer
end

function light_grid.Bind(self, cmd, desc, binding)
	local grid = light_grid.GetBuffer(cmd)
	self:UpdateDescriptorSet("storage_buffer", desc, binding, 0, grid, grid:GetSize())
end

local function declarations(binding)
	return string.format(
		[[
		#define LIGHT_GRID_LEVELS %d
		#define LIGHT_GRID_DIM %d
		struct LightGrid {
			vec4 m_light_grid_levels[LIGHT_GRID_LEVELS];
			ivec4 m_light_grid_info;
			uint m_light_grid_cells[];
		};
		[vk::binding(%d, 0)] GLSLShaderStorageBuffer<LightGrid, Std430DataLayout> LightGrid_block;
		#define light_grid_levels LightGrid_block.m_light_grid_levels
		#define light_grid_info LightGrid_block.m_light_grid_info
		#define light_grid_cells LightGrid_block.m_light_grid_cells
	]],
		light_grid.LEVELS,
		light_grid.DIM,
		binding
	)
end

function light_grid.GetGLSL(binding)
	return declarations(binding) .. [[
		int light_grid_cell(vec3 P) {
			for (int l = 0; l < light_grid_info.x; l++) {
				vec4 level = light_grid_levels[l];
				ivec3 c = ivec3(floor((P - level.xyz) / level.w));

				if (all(greaterThanEqual(c, ivec3(0))) && all(lessThan(c, ivec3(LIGHT_GRID_DIM)))) {
					return ((l * LIGHT_GRID_DIM + c.z) * LIGHT_GRID_DIM + c.y) * LIGHT_GRID_DIM + c.x;
				}
			}

			return light_grid_info.x == 0 ? -1 : LIGHT_GRID_LEVELS * LIGHT_GRID_DIM * LIGHT_GRID_DIM * LIGHT_GRID_DIM;
		}

		int light_grid_words(int light_count) {
			return (light_count + 31) / 32;
		}

		uint light_grid_word(int cell, int w, int light_count) {
			if (cell >= 0) return light_grid_cells[cell * light_grid_info.y + w];

			int n = light_count - w * 32;
			return n >= 32 ? 0xFFFFFFFFu : n <= 0 ? 0u : (1u << uint(n)) - 1u;
		}
	]]
end

light_grid.pipeline = {
	Name = "light_grid",
	ComputePass = true,
	ComputeInput = true,
	LocalSize = {x = 4, y = 4, z = 4},
	StorageBuffers = {{binding_index = BINDING_GRID}},
	UniformBuffers = {
		{
			Name = "light_grid_data",
			Block = {
				{"lights", "uint64_t"},
				{"light_count", "int"},
				{"words", "int"},
				{"levels", "vec4", light_grid.LEVELS},
				{"cull_luminance", "float"},
				{"exposure_tex", "int"},
			},
			Write = function(self, block)
				local lights = render3d.GetLights()
				local exposure = import("goluwa/render3d/core/post_source.lua").GetExposureTexture(true)
				block.exposure_tex = exposure and self:GetTextureIndex(exposure) or -1
				block.cull_luminance = cull_luminance:Get()
				block.lights = scene_lights.GetAddress(lights, self)
				block.light_count = #lights
				block.words = light_grid.words
				local camera = render3d.GetCamera():GetPosition()

				for l = 0, light_grid.LEVELS - 1 do
					local size = light_grid.CELL_SIZE * 2 ^ l
					local half = light_grid.DIM / 2
					block.levels[l][0] = (math.floor(camera.x / size) - half) * size
					block.levels[l][1] = (math.floor(camera.y / size) - half) * size
					block.levels[l][2] = (math.floor(camera.z / size) - half) * size
					block.levels[l][3] = size
				end

				return block
			end,
		},
	},
	OnPreDraw = function(self, cmd, frame, desc)
		light_grid.Bind(self, cmd, desc, BINDING_GRID)
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		local grid = light_grid.GetBuffer(cmd)
		cmd:PipelineBarrier{
			srcStage = {"compute", "fragment", rt_stage},
			dstStage = "compute",
			bufferBarriers = {{buffer = grid, srcAccessMask = "shader_read", dstAccessMask = "shader_write"}},
		}
		self:UploadConstants()
		self.pipeline:DispatchForSize(
			cmd,
			light_grid.DIM,
			light_grid.DIM,
			light_grid.DIM * light_grid.LEVELS,
			desc,
			self.dynamic_offsets
		)
		cmd:PipelineBarrier{
			srcStage = "compute",
			dstStage = {"compute", "fragment", rt_stage},
			bufferBarriers = {{buffer = grid, srcAccessMask = "shader_write", dstAccessMask = "shader_read"}},
		}
	end,
	CustomDeclarations = declarations(BINDING_GRID),
	Shader = scene_lights.GetLightGLSLCode() .. [[
		static const int LIGHT_GRID_GROUP = 64;
		groupshared vec4 group_position[LIGHT_GRID_GROUP];
		groupshared vec4 group_direction[LIGHT_GRID_GROUP];
		groupshared vec4 group_params[LIGHT_GRID_GROUP];
		groupshared vec4 group_falloff[LIGHT_GRID_GROUP];
		groupshared float group_power[LIGHT_GRID_GROUP];
		static float cull_illuminance;

		bool light_grid_reaches(int i, vec3 box_min, vec3 box_max, float radius) {
			vec4 position = group_position[i];
			int type = int(position.w);

			if (type == 0) return true;

			float range = group_params[i].x;
			vec3 d = position.xyz - clamp(position.xyz, box_min, box_max);

			if (dot(d, d) >= range * range) return false;

			vec4 falloff = group_falloff[i];
			float nearest = length(d);

			if (group_power[i] < cull_illuminance * max(falloff.x + nearest * (falloff.y + nearest * falloff.z), 0.0025)) return false;

			if (type == 1) return true;

			vec3 from_light = (box_min + box_max) * 0.5 - position.xyz;
			vec3 direction = normalize(group_direction[i].xyz);
			float axial = dot(from_light, direction);

			if (type == 2) return axial - radius <= 0.2 * (length(from_light) + radius);

			float cosine = clamp(group_params[i].z, -1.0, 1.0);

			if (cosine < 0.0) return true;

			float radial = length(from_light - direction * axial);
			float sine = sqrt(max(1.0 - cosine * cosine, 0.0));
			return axial >= -radius && radial * cosine - axial * sine <= radius;
		}

		void main() {
			ivec3 id = ivec3(gl_GlobalInvocationID);
			int l = id.z / LIGHT_GRID_DIM;
			int local_index = int(gl_LocalInvocationIndex);
			int count = light_grid_data.light_count;
			int words = light_grid_data.words;
			ivec3 c = ivec3(id.xy, id.z % LIGHT_GRID_DIM);
			vec4 level = light_grid_data.levels[l];
			vec3 box_min = level.xyz + vec3(c) * level.w;
			vec3 box_max = box_min + level.w;
			float radius = level.w * 0.86602540378;
			int cell = ((l * LIGHT_GRID_DIM + c.z) * LIGHT_GRID_DIM + c.y) * LIGHT_GRID_DIM + c.x;
			float exposure = light_grid_data.exposure_tex == -1 ? 0.0 : texture(TEXTURE(light_grid_data.exposure_tex), vec2(0.5)).r;
			cull_illuminance = exposure > 0.0 ? light_grid_data.cull_luminance * 3.14159265359 / exposure : 0.0;
			bool far = id == ivec3(0);
			vec4 outer = light_grid_data.levels[LIGHT_GRID_LEVELS - 1];
			vec3 outer_min = outer.xyz;
			vec3 outer_max = outer.xyz + outer.w * float(LIGHT_GRID_DIM);
			int far_cell = LIGHT_GRID_LEVELS * LIGHT_GRID_DIM * LIGHT_GRID_DIM * LIGHT_GRID_DIM;

			if (far) {
				for (int i = 0; i < LIGHT_GRID_LEVELS; i++) {
					light_grid_levels[i] = light_grid_data.levels[i];
				}

				light_grid_info = ivec4(LIGHT_GRID_LEVELS, words, 0, 0);
			}

			for (int base = 0; base < count; base += LIGHT_GRID_GROUP) {
				barrier();

				if (base + local_index < count) {
					lights_t light = scene_light(light_grid_data.lights, base + local_index);
					group_position[local_index] = light.position;
					group_direction[local_index] = light.direction;
					group_params[local_index] = light.params;
					group_falloff[local_index] = light.falloff;
					group_power[local_index] = light.color.a * light.params.w;
				}

				barrier();
				int n = min(LIGHT_GRID_GROUP, count - base);

				for (int half_word = 0; half_word < 2 && half_word * 32 < n; half_word++) {
					uint bits = 0u;
					uint far_bits = 0u;

					for (int b = 0; b < 32 && half_word * 32 + b < n; b++) {
						int k = half_word * 32 + b;

						if (light_grid_reaches(k, box_min, box_max, radius)) bits |= 1u << uint(b);

						if (far) {
							vec4 position = group_position[k];
							float range = group_params[k].x;

							if (int(position.w) == 0 || int(position.w) == 2 || any(lessThan(position.xyz - range, outer_min)) || any(greaterThan(position.xyz + range, outer_max))) far_bits |= 1u << uint(b);
						}
					}

					int w = base / 32 + half_word;
					light_grid_cells[cell * words + w] = bits;

					if (far) light_grid_cells[far_cell * words + w] = far_bits;
				}
			}
		}
	]],
}
return light_grid
