local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local pvars = import("goluwa/cli/pvars.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local exposure_model = import("goluwa/render3d/post/exposure.lua")
local MIN_SAMPLES = 8
local MAX_SAMPLES = 48
local TILE = 16
pvars.StartGroup("Post", "Motion blur", {store = false, prefix = "motion_blur_"})
local enabled = pvars.Setup2{
	key = "r_motion_blur",
	default = true,
	help = "blur along each pixel's screen motion, from the velocity buffer",
}
local max_length = pvars.Setup2{
	key = "r_motion_blur_max",
	default = 40,
	min = 4,
	max = 160,
	help = "the longest blur in pixels",
}
local trailing = pvars.Setup2{
	key = "r_motion_blur_trailing",
	default = true,
	help = "blur only behind what moves, like a shutter that closes on the frame, so the leading edge stays at its true position. Off blurs both ways around the frame, which stretches things ahead of where they are",
}
pvars.EndGroup()

local function get_tile_texture(name)
	return render3d.pipelines[name]:GetFramebuffer():GetAttachment("blur")
end

local function uniform_buffer(tile_textures)
	return {
		Name = "mb_data",
		Block = {
			render3d.camera_block,
			render3d.prev_camera_block,
			{"source_tex", "int"},
			{"depth_tex", "int"},
			{"velocity_tex", "int"},
			{"translucent_motion_tex", "int"},
			{"tiles_tex", "int"},
			{"neighbors_tex", "int"},
			post_source.pre_exposure_block,
			exposure_model.camera_block,
			{"frame_time", "float"},
			{"max_length", "float"},
			{"trailing", "int"},
			{"frame", "int"},
		},
		Write = function(self, block)
			block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("motion_blur"))
			block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
			block.velocity_tex = render3d.velocity_enabled:Get() and
				self:GetTextureIndex(gbuffer_layout.GetTexture("velocity")) or
				-1
			block.translucent_motion_tex = render3d.IsPassEnabled("translucent") and
				self:GetTextureIndex(render3d.pipelines.translucent_accumulate:GetFramebuffer():GetAttachment("motion")) or
				-1
			block.tiles_tex = tile_textures and
				self:GetTextureIndex(get_tile_texture("motion_blur_tiles")) or
				-1
			block.neighbors_tex = tile_textures and
				self:GetTextureIndex(get_tile_texture("motion_blur_neighbors")) or
				-1
			exposure_model.WriteCameraBlock(block)
			block.frame_time = math.max(system.GetFrameTime(), 0.0001)
			block.max_length = max_length:Get()
			block.trailing = trailing:Get() and 1 or 0
			block.frame = system.GetFrameNumber()
			return block
		end,
	}
end

local BLUR_GLSL = post_source.GetPreExposureGLSL("mb_data") .. exposure_model.GetCameraSettingsGLSL("mb_data") .. screen_reconstruct.GetViewRayFromUVGLSL("mb_data") .. screen_reconstruct.GetViewDepthGLSL("mb_data") .. screen_reconstruct.GetViewPosGLSL("mb_data") .. [[
			static const int TILE = ]] .. TILE .. [[;

			static int2 size;
			static float2 gbuffer_scale;
			static float exposure;
			static float blur_scale;

			int2 gbuffer_pixel(int2 pixel) {
				return int2((float2(pixel) + 0.5) * gbuffer_scale);
			}

			float2 get_motion(int2 pixel, float depth) {
				pixel = clamp(pixel, int2(0), size - 1);
				float2 motion;

				if (depth > 0.0 && mb_data.velocity_tex != -1) {
					motion = fetch_texel(TEXTURE(mb_data.velocity_tex), gbuffer_pixel(pixel), 0).xy;
				} else {
					float2 uv = (float2(pixel) + 0.5) / float2(size);
					float4 prev_clip;

					if (depth > 0.0) {
						float4 world_pos = mul(float4(get_view_pos(uv, depth), 1.0), mb_data.inv_view);
						prev_clip = mul(float4(world_pos.xyz, 1.0), mul(mb_data.prev_view, mb_data.prev_projection));
					} else {
						prev_clip = mul(float4(get_view_ray(uv), 1.0), mul(float4x4(float3x3(mb_data.prev_view)), mb_data.prev_projection));
					}

					motion = prev_clip.w <= 0.0001 ? float2(0.0) : uv - (prev_clip.xy / prev_clip.w * 0.5 + 0.5);
				}

				if (mb_data.translucent_motion_tex != -1) {
					float4 translucent = fetch_texel(TEXTURE(mb_data.translucent_motion_tex), gbuffer_pixel(pixel), 0);
					float coverage = min(translucent.b, 1.0);

					if (coverage > 0.0) motion = lerp(motion, translucent.rg / translucent.b, coverage);
				}

				return motion;
			}

			float2 motion_to_blur(float2 motion) {
				float2 blur = motion * float2(size) * blur_scale;
				float len = length(blur);
				float keep = smoothstep(1.0, 2.5, len) * min(mb_data.max_length / max(len, 1e-4), 1.0);
				return blur * keep;
			}

			float2 get_blur(int2 pixel, float depth) {
				return motion_to_blur(get_motion(pixel, depth));
			}


			void init_blur() {
				size = texture_size(TEXTURE(mb_data.source_tex), 0);
				gbuffer_scale = float2(texture_size(TEXTURE(mb_data.depth_tex), 0)) / float2(size);
				blur_scale = mb_data.pre_exposure_tex != -1 ? camera_settings(get_exposure()).z / mb_data.frame_time : 1.0;
			}
]]
return RenderPass.RegisterPass{
	Name = "motion_blur",
	Group = "motion blur",
	EnabledVar = enabled,
	SceneColorFramebuffer = function()
		return render3d.IsPassEnabled("motion_blur") and
			render3d.pipelines.motion_blur:GetFramebuffer() or
			nil
	end,
	Pipelines = {
		{
			-- the longest blur of each tile, so the blur pass finds what reaches a pixel in a few cached reads instead of probing the full res buffers
			Name = "motion_blur_tiles",
			ComputePass = true,
			ColorFormat = {{"r16g16_sfloat", {"blur", "rg"}}},
			FramebufferCount = 1,
			Scale = 1 / TILE,
			LocalSize = {x = TILE, y = TILE, z = 1},
			StorageImages = {
				{
					Name = "out_tiles",
					Format = "rg16f",
					Access = "writeonly",
					Attachment = "blur",
					DstStage = {"compute", "fragment"},
				},
			},
			UniformBuffers = {uniform_buffer(false)},
			OnDraw = function(self, cmd, fb, frame, desc)
				self:UploadConstants()
				self.pipeline:DispatchForSize(cmd, fb.width * TILE, fb.height * TILE, 1, desc, self.dynamic_offsets)
			end,
			Shader = BLUR_GLSL .. [[
			groupshared float2 s_blur[TILE * TILE];

			void main() {
				init_blur();
				int2 tile = int2(workgroup_id.xy);
				int2 tiles = image_size(out_tiles);
				int2 local_id = int2(workgroup_thread_id.xy);
				int2 first = tile * TILE;
				// the scaled image rounds its size, so the last row and column of tiles take the remaining pixels
				int2 last = select(equal(tile, tiles - 1), size, min(first + TILE, size));
				float2 best = float2(0.0);

				for (int y = first.y + local_id.y; y < last.y; y += TILE) {
					for (int x = first.x + local_id.x; x < last.x; x += TILE) {
						int2 pixel = int2(x, y);
						float2 blur = get_blur(pixel, fetch_texel(TEXTURE(mb_data.depth_tex), gbuffer_pixel(pixel), 0).r);

						if (dot(blur, blur) > dot(best, best)) best = blur;
					}
				}

				uint index = workgroup_thread_index;
				s_blur[index] = best;
				GroupMemoryBarrierWithGroupSync();

				for (uint stride = TILE * TILE / 2; stride > 0u; stride >>= 1u) {
					if (index < stride) {
						float2 other = s_blur[index + stride];

						if (dot(other, other) > dot(s_blur[index], s_blur[index])) s_blur[index] = other;
					}

					GroupMemoryBarrierWithGroupSync();
				}

				if (index == 0u) out_tiles[tile] = float4(s_blur[0], 0.0, 0.0);
			}
		]],
		},
		{
			Name = "motion_blur_neighbors",
			ComputePass = true,
			ColorFormat = {{"r16g16_sfloat", {"blur", "rg"}}},
			FramebufferCount = 1,
			Scale = 1 / TILE,
			StorageImages = {
				{
					Name = "out_neighbors",
					Format = "rg16f",
					Access = "writeonly",
					Attachment = "blur",
					DstStage = "fragment",
				},
			},
			UniformBuffers = {
				{
					Name = "neighbor_data",
					Block = {
						{"tiles_tex", "int"},
						{"max_length", "float"},
						{"trailing", "int"},
					},
					Write = function(self, block)
						block.tiles_tex = self:GetTextureIndex(get_tile_texture("motion_blur_tiles"))
						block.max_length = max_length:Get()
						block.trailing = trailing:Get() and 1 or 0
						return block
					end,
				},
			},
			Shader = [[
			static const int TILE = ]] .. TILE .. [[;

			void main() {
				int2 tile = int2(thread_id.xy);
				int2 tiles = image_size(out_neighbors);

				if (any((tile >= tiles))) return;

				int radius = int(ceil(neighbor_data.max_length / float(TILE)));
				float reach_scale = neighbor_data.trailing != 0 ? 1.0 : 2.0;
				float2 best = float2(0.0);

				for (int y = max(tile.y - radius, 0); y <= min(tile.y + radius, tiles.y - 1); y++) {
					for (int x = max(tile.x - radius, 0); x <= min(tile.x + radius, tiles.x - 1); x++) {
						float2 blur = fetch_texel(TEXTURE(neighbor_data.tiles_tex), int2(x, y), 0).xy;
						float gap = length(float2(max(abs(int2(x, y) - tile) - 1, int2(0)))) * float(TILE);

						if (dot(blur, blur) > dot(best, best) && gap * reach_scale <= length(blur)) best = blur;
					}
				}

				out_neighbors[tile] = float4(best, 0.0, 0.0);
			}
		]],
		},
		{
			Name = "motion_blur",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}, {Attachment = "blurred_motion"}},
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"color", "rgba"}},
				{"r16g16_sfloat", {"blurred_motion", "rg"}},
			},
			UniformBuffers = {uniform_buffer(true)},
			Shader = post_source.GetCompressGLSL() .. BLUR_GLSL .. [[
			static const int MIN_SAMPLES = ]] .. MIN_SAMPLES .. [[;
			static const int MAX_SAMPLES = ]] .. MAX_SAMPLES .. [[;

			float cone(float dist, float len) {
				return clamp(1.0 - dist / max(len, 1e-4), 0.0, 1.0);
			}

			float cylinder(float dist, float len) {
				return 1.0 - smoothstep(0.95 * len, 1.05 * len, dist);
			}

			void main() {
				if (!pass_init()) return;
				init_blur();
				int2 pixel = pass_pixel;
				float2 uv = (float2(pixel) + 0.5) / float2(size);
				exposure = mb_data.pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
				float4 center = fetch_texel(TEXTURE(mb_data.source_tex), pixel, 0);
				float center_depth = fetch_texel(TEXTURE(mb_data.depth_tex), gbuffer_pixel(pixel), 0).r;
				float2 center_motion = get_motion(pixel, center_depth);
				float2 center_blur = motion_to_blur(center_motion);
				float center_z = get_view_depth(uv, center_depth);

				float jitter = frac(52.9829189 * frac(dot(pass_coord, float2(0.06711056, 0.00583715)) + float(mb_data.frame % 8) * 0.618034));
				float reach_scale = mb_data.trailing != 0 ? 1.0 : 2.0;
				float2 direction = center_blur;
				int2 tiles = texture_size(TEXTURE(mb_data.tiles_tex), 0);
				int2 tile = min(pixel / TILE, tiles - 1);

				if (length(fetch_texel(TEXTURE(mb_data.neighbors_tex), tile, 0).xy) >= 1.0) {
					int radius = int(ceil(mb_data.max_length / float(TILE)));
					float2 pixel_center = float2(pixel) + 0.5;

					for (int y = max(tile.y - radius, 0); y <= min(tile.y + radius, tiles.y - 1); y++) {
						for (int x = max(tile.x - radius, 0); x <= min(tile.x + radius, tiles.x - 1); x++) {
							float2 blur = fetch_texel(TEXTURE(mb_data.tiles_tex), int2(x, y), 0).xy;
							float blur_len = length(blur);
							float dist = length(max(abs(pixel_center - (float2(x, y) + 0.5) * float(TILE)) - 0.5 * float(TILE), float2(0.0)));

							if (blur_len > length(direction) && dist * reach_scale <= blur_len) direction = blur;
						}
					}
				}

				float len = length(direction);

				if (len < 1.0) {
					set_color(center);
					set_blurred_motion(center_motion);
					return;
				}

				int count = clamp(int(ceil(len * 0.5)), MIN_SAMPLES, MAX_SAMPLES);
				float shift = mb_data.trailing != 0 ? 0.0 : 0.5;
				float noise = jitter - 0.5;
				float3 sum = float3(0.0);
				float total = 0.0;
				float center_weight = float(count) / max(len, 1.0);
				sum += compress(center.rgb, exposure) * center_weight;
				float2 motion_sum = center_motion * center_weight;
				total += center_weight;

				for (int i = 0; i < count; i++) {
					float t = (float(i) + 0.5 + noise) / float(count) - shift;
					int2 p = clamp(pixel + int2(round(direction * t)), int2(0), size - 1);
					float dist = abs(t) * len * reach_scale;
					float depth = fetch_texel(TEXTURE(mb_data.depth_tex), gbuffer_pixel(p), 0).r;
					float z = get_view_depth((float2(p) + 0.5) / float2(size), depth);
					float extent = 0.1 * center_z + 0.1 * mb_data.view_scale;
					float in_front = clamp(1.0 - (z - center_z) / extent, 0.0, 1.0);
					float behind = clamp(1.0 - (center_z - z) / extent, 0.0, 1.0);
					float2 sample_motion = get_motion(p, depth);
					float sample_len = length(motion_to_blur(sample_motion));
					float weight = in_front * cone(dist, sample_len) +
						behind * cone(dist, length(center_blur)) +
						2.0 * cylinder(dist, sample_len) * cylinder(dist, length(center_blur));
					sum += compress(fetch_texel(TEXTURE(mb_data.source_tex), p, 0).rgb, exposure) * weight;
					motion_sum += sample_motion * weight;
					total += weight;
				}

				set_color(float4(decompress(sum / total, exposure), center.a));
				set_blurred_motion(motion_sum / total);
			}
		]],
		},
	},
}
