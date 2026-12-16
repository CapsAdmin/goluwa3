local render3d = import("goluwa/render3d/render3d.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local local_adaptation = import("goluwa/render3d/post/local_adaptation.lua")
local GRID_X, GRID_Y, GRID_Z = local_adaptation.GRID_X, local_adaptation.GRID_Y, local_adaptation.GRID_Z

local function is_enabled()
	return local_adaptation.IsEnabled() and post_source.GetExposureTexture() ~= nil
end

return {
	{
		Name = "local_adaptation_grid",
		IsEnabled = is_enabled,
		ComputePass = true,
		ColorFormat = {{"r32g32b32a32_sfloat", {"grid", "rgba"}}},
		FramebufferSize = {x = GRID_X * GRID_Z, y = GRID_Y},
		FramebufferCount = 1,
		LocalSize = {x = 16, y = 16, z = 1},
		StorageImages = {
			{
				Name = "out_grid",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "grid",
				DstStage = "compute",
			},
		},
		SampledImages = {
			{
				Name = "source_tex",
				GetTexture = function()
					return import("goluwa/render3d/post/filters.lua").GetPassInput()
				end,
			},
			{
				Name = "exposure_tex",
				GetTexture = function()
					return post_source.GetExposureTexture()
				end,
			},
			{
				Name = "prev_exposure_tex",
				GetTexture = function()
					return post_source.GetExposureTexture(true)
				end,
			},
		},
		Block = {
			{"unused", "int"},
		},
		Write = function(self, block)
			return block
		end,
		OnDraw = function(self, cmd, fb, frame, desc)
			self:UploadConstants()
			self.pipeline:DispatchForSize(cmd, GRID_X * 16, GRID_Y * 16, 1, desc, self.dynamic_offsets)
		end,
		Shader = glsl_common.GetLuminanceGLSL() .. post_source.GetPreExposureFromExposureGLSL() .. local_adaptation.GetGridGLSL() .. [[
												
			#define FIXED 256.0
			#define CHROMA_OFFSET 16.0
			groupshared uint cell_level[LOCAL_GRID_Z];
			groupshared uint cell_a[LOCAL_GRID_Z];
			groupshared uint cell_b[LOCAL_GRID_Z];
			groupshared uint cell_count[LOCAL_GRID_Z];

			void main() {
				uint id = workgroup_thread_index;

				if (id < uint(LOCAL_GRID_Z)) {
					cell_level[id] = 0u;
					cell_a[id] = 0u;
					cell_b[id] = 0u;
					cell_count[id] = 0u;
				}

				GroupMemoryBarrierWithGroupSync();
				int2 tile = int2(workgroup_id.xy);
				float2 uv = (float2(tile) + (float2(workgroup_thread_id.xy) + 0.5) / 16.0) / float2(LOCAL_GRID_X, LOCAL_GRID_Y);
				float exposure = sample_texture(exposure_tex, float2(0.5)).r / pre_exposure_from_exposure(sample_texture(prev_exposure_tex, float2(0.5)).r);
				float3 col = source_tex.SampleLevel(uv, 0.0).rgb;
				float l = local_log_level(col * exposure);
				float2 chroma = clamp(local_chroma(col), float2(-CHROMA_OFFSET), float2(CHROMA_OFFSET));
				int z = local_bin(l);
				atomic_add(cell_level[z], uint((l - LOCAL_LOG_MIN) * FIXED));
				atomic_add(cell_a[z], uint((chroma.x + CHROMA_OFFSET) * FIXED));
				atomic_add(cell_b[z], uint((chroma.y + CHROMA_OFFSET) * FIXED));
				atomic_add(cell_count[z], 1u);
				GroupMemoryBarrierWithGroupSync();

				if (id < uint(LOCAL_GRID_Z)) {
					float count = float(cell_count[id]);
					float3 sum = float3(float(cell_level[id]), float(cell_a[id]), float(cell_b[id])) / FIXED + float3(LOCAL_LOG_MIN, -CHROMA_OFFSET, -CHROMA_OFFSET) * count;
					out_grid[int2(tile.x + int(id) * LOCAL_GRID_X, tile.y)] = float4(sum, count);
				}
			}
		]],
	},
	{
		Name = "local_adaptation_blur",
		IsEnabled = is_enabled,
		ComputePass = true,
		ColorFormat = {{"r32g32b32a32_sfloat", {"grid", "rgba"}}},
		FramebufferSize = {x = GRID_X * GRID_Z, y = GRID_Y},
		FramebufferCount = 1,
		StorageImages = {
			{
				Name = "out_grid",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "grid",
				DstStage = "compute",
			},
		},
		SampledImages = {
			{
				Name = "grid_tex",
				GetTexture = function()
					return render3d.pipelines.local_adaptation_grid:GetFramebuffer():GetAttachment("grid")
				end,
			},
		},
		Block = {
			{"unused", "int"},
		},
		Write = function(self, block)
			return block
		end,
		Shader = [[
			#define LOCAL_GRID_X ]] .. GRID_X .. [[

			#define LOCAL_GRID_Y ]] .. GRID_Y .. [[

			#define LOCAL_GRID_Z ]] .. GRID_Z .. [[

						
			void main() {
				int2 pos = int2(thread_id.xy);

				if (pos.x >= LOCAL_GRID_X * LOCAL_GRID_Z || pos.y >= LOCAL_GRID_Y) return;

				int3 cell = int3(pos.x % LOCAL_GRID_X, pos.y, pos.x / LOCAL_GRID_X);
				const float w5[5] = float[5](1.0, 4.0, 6.0, 4.0, 1.0);
				const float w3[3] = float[3](1.0, 2.0, 1.0);
				float4 sum = float4(0.0);

				for (int dz = -1; dz <= 1; dz++) {
					int z = cell.z + dz;

					if (z < 0 || z >= LOCAL_GRID_Z) continue;

					for (int dy = -2; dy <= 2; dy++) {
						for (int dx = -2; dx <= 2; dx++) {
							int2 xy = clamp(cell.xy + int2(dx, dy), int2(0), int2(LOCAL_GRID_X - 1, LOCAL_GRID_Y - 1));
							sum += fetch_texel(grid_tex, int2(xy.x + z * LOCAL_GRID_X, xy.y), 0) * w5[dx + 2] * w5[dy + 2] * w3[dz + 1];
						}
					}
				}

				out_grid[pos] = sum / 1024.0;
			}
		]],
	},
}
