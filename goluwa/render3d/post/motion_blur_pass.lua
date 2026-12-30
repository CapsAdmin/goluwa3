local engine = import("goluwa/render3d/post/filters/engine.lua")
local filters = import("goluwa/render3d/post/filters.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local pvars = import("goluwa/cli/pvars.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local exposure_model = import("goluwa/render3d/post/exposure.lua")
local reference = import("goluwa/render3d/post/motion_blur_reference.lua")
local MIN_SAMPLES = 8
local MAX_SAMPLES = 48
local TILE = 16
-- how many textures the lists of tiles are in, each has room for 8 a tile, two to a component
local LIST_TEXTURES = 4
local LIST_SIZE = LIST_TEXTURES * 8
-- the last frame's picture before the blur, how it moved and how far away it was, written once a frame
local history_frame, history_frame_time

local function get_history(attachment)
	return render3d.pipelines.motion_blur_history:GetFramebuffer((system.GetFrameNumber() + 1) % 2 + 1):GetAttachment(attachment)
end

local function get_tile_texture(name)
	return render3d.pipelines[name]:GetFramebuffer():GetAttachment("blur")
end

local function list_images(access)
	local images = {}

	for i = 1, LIST_TEXTURES do
		images[i] = {
			Name = "list_" .. i,
			Format = "rgba32ui",
			Access = access,
			Type = "uimage2D",
			GetTexture = function()
				return render3d.pipelines.motion_blur_neighbors:GetFramebuffer():GetAttachment("list_" .. i)
			end,
			DstStage = "compute",
		}
	end

	return images
end

-- a line of shader code for each texture of the lists, with N as its number from 1
local function each_list(code)
	local lines = {}

	for i = 1, LIST_TEXTURES do
		lines[i] = code:gsub("N", i)
	end

	return table.concat(lines, "\n")
end

local function list_formats()
	local formats = {}

	for i = 1, LIST_TEXTURES do
		formats[i] = {"r32g32b32a32_uint", {"list_" .. i, "rgba"}}
	end

	return formats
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
			{"bends_tex", "int"},
			{"ranges_tex", "int"},
			{"blurred_tex", "int"},
			{"soften", "float"},
			{"history_color_tex", "int"},
			{"history_data_tex", "int"},
			{"history_time_scale", "float"},
			post_source.pre_exposure_block,
			exposure_model.camera_block,
			{"frame_time", "float"},
			{"shutter", "float"},
			{"max_length", "float"},
			{"trailing", "int"},
			{"camera_turn", "float"},
			{"camera_move", "float"},
			{"objects", "float"},
			{"frame", "int"},
		},
		Write = function(self, block)
			block.source_tex = self:GetTextureIndex(filters.GetPassInput())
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
			block.bends_tex = tile_textures and
				self:GetTextureIndex(render3d.pipelines.motion_blur_tiles:GetFramebuffer():GetAttachment("bend")) or
				-1
			block.ranges_tex = tile_textures and
				self:GetTextureIndex(render3d.pipelines.motion_blur_tiles:GetFramebuffer():GetAttachment("range")) or
				-1
			local blur = render3d.pipelines.motion_blur
			block.blurred_tex = blur.framebuffers and
				self:GetTextureIndex(blur:GetFramebuffer():GetAttachment("color")) or
				-1
			block.soften = engine.motion_blur:Get("soften")
			local has_history = history_frame == system.GetFrameNumber() - 1
			block.history_color_tex = has_history and self:GetTextureIndex(get_history("color")) or -1
			block.history_data_tex = has_history and self:GetTextureIndex(get_history("data")) or -1
			-- motion is per frame, the last frame may have been longer or shorter
			block.history_time_scale = has_history and
				math.max(system.GetFrameTime(), 0.0001) / history_frame_time or
				1
			block.neighbors_tex = tile_textures and
				self:GetTextureIndex(get_tile_texture("motion_blur_neighbors")) or
				-1
			exposure_model.WriteCameraBlock(block)
			block.frame_time = math.max(system.GetFrameTime(), 0.0001)
			block.shutter = engine.motion_blur:Get("shutter")
			block.max_length = engine.motion_blur:Get("max")
			block.trailing = engine.motion_blur:Get("trailing") and 1 or 0
			block.camera_turn = engine.motion_blur:Get("camera_turn")
			block.camera_move = engine.motion_blur:Get("camera_move")
			block.objects = engine.motion_blur:Get("objects")
			block.frame = system.GetFrameNumber()
			return block
		end,
	}
end

-- also remembers that the history of this frame is there
local function history_uniform_buffer()
	local buffer = uniform_buffer(false)
	local write = buffer.Write
	buffer.Write = function(self, block)
		write(self, block)
		history_frame = system.GetFrameNumber()
		history_frame_time = block.frame_time
		return block
	end
	return buffer
end

local BLUR_GLSL = post_source.GetPreExposureGLSL("mb_data") .. exposure_model.GetCameraSettingsGLSL("mb_data") .. screen_reconstruct.GetViewRayFromUVGLSL("mb_data") .. screen_reconstruct.GetViewDepthGLSL("mb_data") .. screen_reconstruct.GetViewPosGLSL("mb_data") .. [[
			static const int TILE = ]] .. TILE .. [[;

			static int2 size;
			static float2 gbuffer_scale;
			static float exposure;
			static float blur_scale;
			static bool is_weighted;
			// from this frame's view space to the last frame's clip space, for the camera's motion and its turning alone
			static float4x4 camera_change;
			static float4x4 camera_turn_change;

			// a blur reaching off screen goes the other way along its line instead: repeating the edge pixel smears it into
			// stripes, and mirroring the picture at the edge folds what crosses it
			int2 on_screen(int2 pixel, int2 offset) {
				int2 p = pixel + offset;

				if (any(p < int2(0)) || any(p >= size)) p = pixel - offset;

				return clamp(p, int2(0), size - 1);
			}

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

			// the motion to blur by, with the shares of it that the camera's turning, its moving and the objects have
			float2 weigh_motion(int2 pixel, float depth, float2 motion) {
				if (!is_weighted) return motion;

				float2 uv = (float2(clamp(pixel, int2(0), size - 1)) + 0.5) / float2(size);
				float3 from = depth > 0.0 ? get_view_pos(uv, depth) : get_view_ray(uv);
				float4 turned = mul(float4(from, 1.0), camera_turn_change);
				float4 moved = depth > 0.0 ? mul(float4(from, 1.0), camera_change) : turned;

				if (turned.w <= 0.0001 || moved.w <= 0.0001) return motion;

				float2 turn = uv - (turned.xy / turned.w * 0.5 + 0.5);
				float2 camera = uv - (moved.xy / moved.w * 0.5 + 0.5);
				float2 weighted = turn * mb_data.camera_turn + (camera - turn) * mb_data.camera_move + (motion - camera) * mb_data.objects;
				// no longer than it really is, so what moves with the camera stays sharp though each share alone is long
				return weighted * min(length(motion) / max(length(weighted), 1e-7), 1.0);
			}

			float2 motion_to_blur(float2 motion) {
				float2 blur = motion * float2(size) * blur_scale;
				float len = length(blur);
				float keep = smoothstep(1.0, 2.5, len) * min(mb_data.max_length / max(len, 1e-4), 1.0);
				return blur * keep;
			}

			float2 get_blur(int2 pixel, float depth) {
				return motion_to_blur(weigh_motion(pixel, depth, get_motion(pixel, depth)));
			}


			void init_blur() {
				size = texture_size(TEXTURE(mb_data.source_tex), 0);
				gbuffer_scale = float2(texture_size(TEXTURE(mb_data.depth_tex), 0)) / float2(size);
				float shutter = mb_data.shutter;

				if (shutter <= 0.0) shutter = mb_data.pre_exposure_tex != -1 ? camera_settings(get_exposure()).z : mb_data.frame_time;

				blur_scale = shutter / mb_data.frame_time;
				is_weighted = mb_data.camera_turn != 1.0 || mb_data.camera_move != 1.0 || mb_data.objects != 1.0;

				if (is_weighted) {
					float4x4 last = mul(mb_data.prev_view, mb_data.prev_projection);
					float4x4 last_turned = mul(float4x4(float3x3(mb_data.prev_view)), mb_data.prev_projection);
					camera_change = mul(mb_data.inv_view, last);
					camera_turn_change = mul(float4x4(float3x3(mb_data.inv_view)), last_turned);
				}
			}

			// half the change in blur since the last frame, in pixels, which bends the path of what turns or speeds up
			float2 get_bend(int2 pixel, float depth, float2 motion, float2 weighted, float2 blur) {
				if (mb_data.history_data_tex == -1 || mb_data.velocity_tex == -1 || depth <= 0.0) return float2(0.0);

				float2 prev_uv = (float2(pixel) + 0.5) / float2(size) - motion;

				if (any(prev_uv < 0.0) || any(prev_uv >= 1.0)) return float2(0.0);

				float4 last = fetch_texel(TEXTURE(mb_data.history_data_tex), int2(prev_uv * float2(size)), 0);
				float z = fetch_texel(TEXTURE(mb_data.velocity_tex), gbuffer_pixel(pixel), 0).z;

				// something else was there
				if (abs(last.z - z) > 0.05 * z + 0.1 * mb_data.view_scale) return float2(0.0);

				float2 bend = (weighted - last.xy * mb_data.history_time_scale) * float2(size) * 0.5 * blur_scale;
				// a blur cut to the longest there is covers less time, over which it bends less
				bend *= min(mb_data.max_length / max(length(weighted * float2(size)) * blur_scale, 1e-4), 1.0);
				float limit = 0.6 * length(blur) / max(blur_scale, 1.0);
				return bend * min(limit / max(length(bend), 1e-4), 1.0);
			}

			// where along its path the point the pixel moves with is, at a share t of the shutter time
			float2 path(float2 blur, float2 bend, float t) {
				return blur * t + bend * t * (1.0 - blur_scale * t);
			}

			// whether the stretch from a to b, relative to the pixel, passes the box
			bool crosses(float2 a, float2 b, float2 low, float2 high) {
				float2 delta = b - a;
				float2 inverse = 1.0 / select((abs(delta) < 1e-4), float2(1e-4), delta);
				float2 first = (low - a) * inverse;
				float2 second = (high - a) * inverse;
				float2 near_t = min(first, second);
				float2 far_t = max(first, second);
				return max(max(near_t.x, near_t.y), 0.0) <= min(min(far_t.x, far_t.y), 1.0);
			}

			bool path_crosses(float2 blur, float2 bend, float2 low, float2 high) {
				float start = mb_data.trailing != 0 ? 0.0 : -0.5;
				float2 a = path(blur, bend, start);
				float2 b = path(blur, bend, start + 0.5);
				float2 c = path(blur, bend, start + 1.0);
				return crosses(a, b, low, high) || crosses(b, c, low, high);
			}

			// whether what is in the tile, blurred by this, is smeared over a pixel between first and last: the path the
			// pixel gathers along has to pass the tile, with some room for the other directions in it
			bool reaches(float2 first, float2 last, int2 tile, float2 blur, float2 bend) {
				float2 low = float2(tile) * float(TILE) - 0.25 * float(TILE);
				return path_crosses(blur, bend, low - last, low + 1.5 * float(TILE) - first);
			}
]]
return {
	{
		-- the longest blur of each tile (xy) and that of its nearest moving pixel (zw), so the blur pass finds what reaches a pixel in a few cached reads instead of probing the full res buffers.
		-- the nearest is kept for what moves in front of a background that blurs longer
		Name = "motion_blur_tiles",
		ComputePass = true,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"blur", "rgba"}},
			{"r16g16b16a16_sfloat", {"bend", "rgba"}},
			{"r16g16b16a16_sfloat", {"range", "rgba"}},
		},
		FramebufferCount = 1,
		Scale = 1 / TILE,
		LocalSize = {x = TILE, y = TILE, z = 1},
		StorageImages = {
			{
				Name = "out_tiles",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "blur",
				DstStage = {"compute", "fragment"},
			},
			{
				Name = "out_bends",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "bend",
				DstStage = {"compute", "fragment"},
			},
			{
				Name = "out_ranges",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "range",
				DstStage = "compute",
			},
		},
		UniformBuffers = {uniform_buffer(false)},
		OnDraw = function(self, cmd, fb, frame, desc)
			self:UploadConstants()
			self.pipeline:DispatchForSize(cmd, fb.width * TILE, fb.height * TILE, 1, desc, self.dynamic_offsets)
		end,
		Shader = BLUR_GLSL .. [[
			groupshared float4 s_blur[TILE * TILE];
			groupshared float4 s_bend[TILE * TILE];
			groupshared float s_depth[TILE * TILE];
			// the least blur in the tile, negated, and the most
			groupshared float4 s_range[TILE * TILE];

			void main() {
				init_blur();
				int2 tile = int2(workgroup_id.xy);
				int2 tiles = image_size(out_tiles);
				int2 local_id = int2(workgroup_thread_id.xy);
				int2 first = tile * TILE;
				// the scaled image rounds its size, so the last row and column of tiles take the remaining pixels
				int2 last = select((tile == tiles - 1), size, min(first + TILE, size));
				float2 best = float2(0.0);
				float2 nearest = float2(0.0);
				float nearest_depth = -1.0;
				float2 best_bend = float2(0.0);
				float2 nearest_bend = float2(0.0);
				float4 range = float4(-60000.0);

				for (int y = first.y + local_id.y; y < last.y; y += TILE) {
					for (int x = first.x + local_id.x; x < last.x; x += TILE) {
						int2 pixel = int2(x, y);
						float depth = fetch_texel(TEXTURE(mb_data.depth_tex), gbuffer_pixel(pixel), 0).r;
						float2 motion = get_motion(pixel, depth);
						float2 weighted = weigh_motion(pixel, depth, motion);
						float2 blur = motion_to_blur(weighted);
						float2 bend = get_bend(pixel, depth, motion, weighted, blur);
						range = max(range, float4(-blur, blur));

						if (dot(blur, blur) > dot(best, best)) {
							best = blur;
							best_bend = bend;
						}

						// reversed depth, larger is nearer
						if (depth > nearest_depth && dot(blur, blur) >= 1.0) {
							nearest = blur;
							nearest_bend = bend;
nearest_depth = depth;
						}
					}
				}

				uint index = workgroup_thread_index;
				s_blur[index] = float4(best, nearest);
				s_bend[index] = float4(best_bend, nearest_bend);
				s_range[index] = range;
s_depth[index] = nearest_depth;
				GroupMemoryBarrierWithGroupSync();

				for (uint stride = TILE * TILE / 2; stride > 0u; stride >>= 1u) {
					if (index < stride) {
						float4 other = s_blur[index + stride];
						s_range[index] = max(s_range[index], s_range[index + stride]);

						if (dot(other.xy, other.xy) > dot(s_blur[index].xy, s_blur[index].xy)) {
							s_blur[index].xy = other.xy;
							s_bend[index].xy = s_bend[index + stride].xy;
						}

						if (s_depth[index + stride] > s_depth[index]) {
							s_blur[index].zw = other.zw;
							s_bend[index].zw = s_bend[index + stride].zw;
s_depth[index] = s_depth[index + stride];
						}
					}

					GroupMemoryBarrierWithGroupSync();
				}

				if (index == 0u) {
					out_tiles[tile] = s_blur[0];
					out_bends[tile] = s_bend[0];
					out_ranges[tile] = float4(-s_range[0].xy, s_range[0].zw);
				}
			}
		]],
	},
	{
		-- the longest blur reaching each tile, and the list of the tiles whose blur may be smeared over some pixel of it
		-- and differs from what the tile itself does, for the blur pass to look through instead of every tile around
		Name = "motion_blur_neighbors",
		ComputePass = true,
		ColorFormat = list.extend({{"r16g16_sfloat", {"blur", "rg"}}}, list_formats()),
		FramebufferCount = 1,
		Scale = 1 / TILE,
		StorageImages = list.extend(
			{
				{
					Name = "out_neighbors",
					Format = "rg16f",
					Access = "writeonly",
					Attachment = "blur",
					DstStage = "compute",
				},
			},
			list_images("writeonly")
		),
		UniformBuffers = {uniform_buffer(true)},
		Shader = BLUR_GLSL .. [[
			static const int LIST_SIZE = ]] .. LIST_SIZE .. [[;

			uint4 pack_list(uint list[LIST_SIZE], int i) {
				return uint4(list[i], list[i + 2], list[i + 4], list[i + 6]) | uint4(list[i + 1], list[i + 3], list[i + 5], list[i + 7]) << 16;
			}

			void main() {
				init_blur();
				int2 tile = int2(thread_id.xy);
				int2 tiles = image_size(out_neighbors);

				if (any((tile >= tiles))) return;

				int radius = int(ceil(mb_data.max_length / float(TILE))) + 1;
				float reach_scale = mb_data.trailing != 0 ? 1.0 : 2.0;
				float2 best = float2(0.0);
				// where the pixels of the tile are, with how far the blur pass dithers them
				float2 first = float2(tile * TILE) - 0.25 * float(TILE);
				float2 last = float2(select((tile == tiles - 1), size, (tile + 1) * TILE)) + 0.25 * float(TILE);
				float4 range = fetch_texel(TEXTURE(mb_data.ranges_tex), tile, 0);
				uint list[LIST_SIZE];
				float differences[LIST_SIZE];
				int count = 0;

				for (int i = 0; i < LIST_SIZE; i++) list[i] = 0u;

				for (int y = max(tile.y - radius, 0); y <= min(tile.y + radius, tiles.y - 1); y++) {
					for (int x = max(tile.x - radius, 0); x <= min(tile.x + radius, tiles.x - 1); x++) {
						int2 from = int2(x, y);
						float4 blurs = fetch_texel(TEXTURE(mb_data.tiles_tex), from, 0);
						float2 longest = dot(blurs.xy, blurs.xy) > dot(blurs.zw, blurs.zw) ? blurs.xy : blurs.zw;

						if (dot(longest, longest) < 1.0) continue;

						float gap = length(float2(max(abs(from - tile) - 2, int2(0)))) * float(TILE);

						if (dot(longest, longest) > dot(best, best) && gap * reach_scale <= length(longest)) best = longest;

						float4 bends = fetch_texel(TEXTURE(mb_data.bends_tex), from, 0);

						for (int k = 0; k < 2; k++) {
							float2 blur = k == 0 ? blurs.xy : blurs.zw;
							float2 bend = k == 0 ? bends.xy : bends.zw;

							if (dot(blur, blur) < 1.0 || (k == 1 && all(blurs.xy == blurs.zw))) continue;

							// the blur pass lays nothing over a pixel that moves about the same way
							float difference = length(max(abs(blur - range.xy), abs(blur - range.zw)));

							if (difference <= 0.2 * length(blur) || !reaches(first, last, from, blur, bend)) continue;

							// a full list keeps what differs most, which is what the blur pass looks for
							int slot = count;

							if (count == LIST_SIZE) {
								slot = 0;

								for (int i = 1; i < LIST_SIZE; i++) {
									if (differences[i] < differences[slot]) slot = i;
								}

								if (difference <= differences[slot]) continue;
							} else {
								count++;
							}

							uint2 offset = uint2(from - tile + 32);
							list[slot] = 0x8000u | (uint(k) << 12) | (offset.y << 6) | offset.x;
							differences[slot] = difference;
						}
					}
				}

				out_neighbors[tile] = float4(best, 0.0, 0.0);
]] .. each_list("				list_N[tile] = pack_list(list, (N - 1) * 8);") .. [[

			}
		]],
	},
	{
		Name = "motion_blur",
		ComputePass = true,
		StorageImages = list.extend(
			{{Attachment = "color"}, {Attachment = "blurred_motion"}},
			list_images("readonly")
		),
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
			{"r16g16_sfloat", {"blurred_motion", "rg"}},
		},
		UniformBuffers = {uniform_buffer(true)},
		Shader = post_source.GetCompressGLSL() .. BLUR_GLSL .. [[
			static const int MIN_SAMPLES = ]] .. MIN_SAMPLES .. [[;
			static const int MAX_SAMPLES = ]] .. MAX_SAMPLES .. [[;

			float get_depth_of(int2 pixel) {
				return fetch_texel(TEXTURE(mb_data.depth_tex), gbuffer_pixel(pixel), 0).r;
			}

			float get_z(int2 pixel, float depth) {
				return get_view_depth((float2(pixel) + 0.5) / float2(size), depth);
			}

			float3 get_color(int2 pixel) {
				return compress(fetch_texel(TEXTURE(mb_data.source_tex), pixel, 0).rgb, exposure);
			}

			// what is behind something at a pixel, for a surface moving by motion and no nearer than min_z: from the
			// last frame where it could be seen there, else from the same surface mirrored about the pixel
			bool get_hidden(int2 pixel, float2 motion, float min_z, int2 mirrored, out float3 color) {
				color = float3(0.0);

				if (mb_data.history_data_tex != -1) {
					float2 prev_uv = (float2(pixel) + 0.5) / float2(size) - motion;

					if (all(prev_uv >= 0.0) && all(prev_uv < 1.0) && fetch_texel(TEXTURE(mb_data.history_data_tex), int2(prev_uv * float2(size)), 0).z >= min_z) {
						color = compress(sample_texture(TEXTURE(mb_data.history_color_tex), prev_uv).rgb, exposure);
						return true;
					}
				}

				if (any(mirrored < int2(0)) || any(mirrored >= size)) return false;

				if (get_z(mirrored, get_depth_of(mirrored)) < min_z) return false;

				color = get_color(mirrored);
				return true;
			}

			void main() {
				if (!pass_init()) return;
				init_blur();
				int2 pixel = pass_pixel;
				float2 uv = (float2(pixel) + 0.5) / float2(size);
				exposure = mb_data.pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
				float4 center = fetch_texel(TEXTURE(mb_data.source_tex), pixel, 0);
				float center_depth = get_depth_of(pixel);
				float2 center_motion = get_motion(pixel, center_depth);
				float2 center_weighted = weigh_motion(pixel, center_depth, center_motion);
				float2 center_blur = motion_to_blur(center_weighted);
				float2 center_bend = get_bend(pixel, center_depth, center_motion, center_weighted, center_blur);
				float center_z = get_view_depth(uv, center_depth);

				float jitter = frac(52.9829189 * frac(dot(pass_coord, float2(0.06711056, 0.00583715))) + float(mb_data.frame % 8) * 0.618034);
				float dither = frac(52.9829189 * frac(dot(pass_coord.yx, float2(0.06711056, 0.00583715))) + float(mb_data.frame % 8) * 0.618034);
				int2 tiles = texture_size(TEXTURE(mb_data.tiles_tex), 0);
				int2 tile = min(pixel / TILE, tiles - 1);
				float center_len = length(center_blur);
				// besides along its own path the pixel gathers along the most different one that reaches it, so
				// what moves one way is not lost in, or does not take away, a blur going another way
				float2 other = float2(0.0);
				float2 other_bend = float2(0.0);

				uint4 list = list_1[tile];

				if (list.x != 0u) {
					// dithered so that going from one tile's reach to the next is grain and not an edge
					float2 pixel_center = float2(pixel) + 0.5 + (float2(jitter, dither) - 0.5) * 0.5 * float(TILE);
					float difference = 0.0;

					for (int i = 0; i < ]] .. LIST_SIZE .. [[; i++) {
]] .. each_list("						if (i == (N - 1) * 8) list = list_N[tile];") .. [[

						uint entry = (list[(i >> 1) & 3] >> uint((i & 1) * 16)) & 0xFFFFu;

						if (entry == 0u) break;

						int2 from = tile + int2(int(entry & 63u), int((entry >> 6) & 63u)) - 32;
						bool second = (entry & 0x1000u) != 0u;
						float4 blurs = fetch_texel(TEXTURE(mb_data.tiles_tex), from, 0);
						float2 blur = second ? blurs.zw : blurs.xy;
						float d = length(blur - center_blur);

						if (d <= difference) continue;

						float4 bends = fetch_texel(TEXTURE(mb_data.bends_tex), from, 0);
						float2 bend = second ? bends.zw : bends.xy;

						if (reaches(pixel_center, pixel_center, from, blur, bend)) {
							other = blur;
							other_bend = bend;
							difference = d;
						}
					}
				}

				float other_len = length(other);
				float len = max(center_len, other_len);

				if (len < 1.0) {
					set_color(center);
					set_blurred_motion(center_motion);
					return;
				}

				float shift = mb_data.trailing != 0 ? 0.0 : 0.5;
				float noise = jitter - 0.5;
				float extent = 0.1 * center_z + 0.1 * mb_data.view_scale;
				float3 color = compress(center.rgb, exposure);
				float2 motion = center_motion;

				// the pixel's own surface, and what is behind it where that moves by itself
				if (center_len >= 1.0) {
					int count = clamp(int(ceil(center_len * 0.5)), MIN_SAMPLES, MAX_SAMPLES);
					float3 sum = float3(0.0);
					float2 motion_sum = float2(0.0);
					float total = 0.0;
					float hidden = 0.0;
					float behind_count = 0.0;
					float2 behind_motion = float2(0.0);
					float2 behind_blur = float2(0.0);
					float behind_z = 0.0;
					// the nearest place along the path where what is behind shows
					int2 shows = int2(0);
					float shows_t = 2.0;

					for (int i = 0; i < count; i++) {
						float t = (float(i) + 0.5 + noise) / float(count) - shift;
						int2 offset = int2(round(path(center_blur, center_bend, t)));
						int2 p = on_screen(pixel, offset);
						float depth = get_depth_of(p);
						float z = get_z(p, depth);
						float2 sample_motion = get_motion(p, depth);
						float2 sample_blur = motion_to_blur(weigh_motion(p, depth, sample_motion));
						bool different = length(sample_blur - center_blur) > 0.3 * len + 3.0;

						if (different && z > center_z + extent) {
							behind_count += 1.0;
							
							if (abs(t) < shows_t) {
								shows = offset;
								shows_t = abs(t);
							}

							if (z > behind_z) {
								behind_z = z;
								behind_motion = sample_motion;
								behind_blur = sample_blur;
							}

							continue;
						}

						if (different && z < center_z - extent) {
							float3 found;

							if (get_hidden(p, center_motion, center_z - extent, pixel - offset, found)) {
								sum += found;
								motion_sum += center_motion;
								hidden += 1.0;
							}

							continue;
						}

						sum += get_color(p);
						motion_sum += sample_motion;
						total += 1.0;
					}

					if (total + hidden > 0.0) {
						color = sum / (total + hidden);
						motion = motion_sum / (total + hidden);
					}

					// the surface covers the pixel for the share of the shutter time the path is on it
					if (behind_count > 0.0) {
						float min_z = 0.9 * behind_z - 0.1 * mb_data.view_scale;
						int behind_steps = clamp(int(ceil(length(behind_blur) * 0.5)), 1, MAX_SAMPLES);
						float3 behind_sum = float3(0.0);
						float behind_total = 0.0;

						for (int i = 0; i < behind_steps; i++) {
							float t = (float(i) + 0.5 + noise) / float(behind_steps) - shift;
							int2 offset = int2(round(behind_blur * t));
							int2 p = on_screen(pixel, offset);

							if (get_z(p, get_depth_of(p)) >= min_z) {
								behind_sum += get_color(p);
								behind_total += 1.0;
							} else {
								float3 found;

								if (get_hidden(p, behind_motion, min_z, pixel - offset, found)) {
									behind_sum += found;
									behind_total += 1.0;
								} else if (get_z(clamp(p + shows, int2(0), size - 1), get_depth_of(clamp(p + shows, int2(0), size - 1))) >= min_z) {
									behind_sum += get_color(clamp(p + shows, int2(0), size - 1));
									behind_total += 1.0;
								}
							}
						}

						if (behind_total > 0.0) {
							float covered = total / (total + behind_count);
							color = lerp(behind_sum / behind_total, color, covered);
							motion = lerp(behind_motion, motion, covered);
						}
					}
				}

				// what is nearer and sweeps across the pixel another way, laid over it
				if (other_len >= 1.0 && length(other - center_blur) > 0.2 * len) {
					int count = clamp(int(ceil(other_len * 0.5)), MIN_SAMPLES, MAX_SAMPLES);
					float reach_scale = mb_data.trailing != 0 ? 1.0 : 2.0;
					float3 sum = float3(0.0);
					float2 motion_sum = float2(0.0);
					float total = 0.0;

					for (int i = 0; i < count; i++) {
						float t = (float(i) + 0.5 + noise) / float(count) - shift;
						float2 offset = path(other, other_bend, t);
						int2 p = pixel + int2(round(offset));

						if (any(p < int2(0)) || any(p >= size)) continue;

						float depth = get_depth_of(p);
						float nearer = clamp((center_z - get_z(p, depth)) / extent, 0.0, 1.0);

						if (nearer <= 0.0) continue;

						float2 sample_motion = get_motion(p, depth);
						float2 sample_blur = motion_to_blur(weigh_motion(p, depth, sample_motion));
						float sample_len = length(sample_blur);

						if (sample_len < 1.0) continue;

						// which way the path goes here
						float2 heading = other + other_bend * (1.0 - 2.0 * blur_scale * t);
						float along = dot(sample_blur / sample_len, heading / max(length(heading), 1e-4));
						along = smoothstep(0.5, 0.95, mb_data.trailing != 0 ? along : abs(along));
						float reach = clamp(sample_len - abs(t) * other_len * reach_scale + 1.0, 0.0, 1.0);
						// each hit is the share of its own blur the sample spends on this stretch
						float covered = nearer * reach * along * other_len / (float(count) * max(sample_len, 0.25 * other_len));
						sum += get_color(p) * covered;
						motion_sum += sample_motion * covered;
						total += covered;
					}

					if (total > 0.0) {
						color = lerp(color, sum / total, min(total, 1.0));
						motion = lerp(motion, motion_sum / total, min(total, 1.0));
					}
				}

				set_color(float4(decompress(color, exposure), center.a));
				set_blurred_motion(motion);
			}
		]],
	},
	{
		-- smears over what the blur leaves sharp where things move differently: edges of what hardly moves in front of
		-- what does, and the seams of what was filled in. not motion blur, only there to hide them
		Name = "motion_blur_soften",
		ComputePass = true,
		StorageImages = {{Attachment = "color"}},
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		UniformBuffers = {uniform_buffer(true)},
		Shader = post_source.GetCompressGLSL() .. BLUR_GLSL .. [[
			static const int TAPS = 24;
			// how far to the sides the smear spreads, as a share of its length, for edges that lie along the motion
			static const float SPREAD = 0.15;
			static const int RINGS = 3;
			static const int DIRECTIONS = 8;

			float2 get_blur_at(int2 pixel) {
				pixel = clamp(pixel, int2(0), size - 1);
				return get_blur(pixel, fetch_texel(TEXTURE(mb_data.depth_tex), gbuffer_pixel(pixel), 0).r);
			}

			// how much the blurs of the tiles around one differ from a pixel's
			float tile_spread(int2 tile, float2 blur) {
				int2 tiles = texture_size(TEXTURE(mb_data.tiles_tex), 0);
				float spread = 0.0;

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						float4 blurs = fetch_texel(TEXTURE(mb_data.tiles_tex), clamp(tile + int2(x, y), int2(0), tiles - 1), 0);
						spread = max(spread, length(blurs.xy - blur));

						if (dot(blurs.zw, blurs.zw) >= 1.0) spread = max(spread, length(blurs.zw - blur));
					}
				}

				return spread;
			}

			// which way things move around a pixel: the longest blur reaching the tiles about it, blended so it turns
			// without a seam. opposite blurs smear the same way, so they are not to cancel
			float2 get_heading(int2 pixel) {
				int2 tiles = texture_size(TEXTURE(mb_data.neighbors_tex), 0);
				float2 at = (float2(pixel) + 0.5) / float(TILE) - 0.5;
				int2 first = int2(floor(at));
				float2 f = at - float2(first);
				float2 sum = float2(0.0);

				for (int k = 0; k < 4; k++) {
					int2 offset = int2(k % 2, k / 2);
					float2 blur = fetch_texel(TEXTURE(mb_data.neighbors_tex), clamp(first + offset, int2(0), tiles - 1), 0).xy;
					float weight = (offset.x == 1 ? f.x : 1.0 - f.x) * (offset.y == 1 ? f.y : 1.0 - f.y);
					sum += (dot(blur, sum) < 0.0 ? -blur : blur) * weight;
				}

				return sum / max(length(sum), 1e-4);
			}

			void main() {
				if (!pass_init()) return;
				init_blur();
				int2 pixel = pass_pixel;
				float4 center = fetch_texel(TEXTURE(mb_data.blurred_tex), pixel, 0);
				float jitter = frac(52.9829189 * frac(dot(pass_coord, float2(0.06711056, 0.00583715))) + float(mb_data.frame % 8) * 0.618034);
				float radius = 0.0;

				if (mb_data.soften > 0.0) {
					float2 center_blur = get_blur_at(pixel);

					// how differently something near moves, counting less the farther it is so the smear fades out
					for (int ring = 1; ring <= RINGS; ring++) {
						float away = float(ring) / float(RINGS);

						for (int i = 0; i < DIRECTIONS; i++) {
							float angle = (float(i) + jitter) * 6.2831853 / float(DIRECTIONS);
							float2 offset = float2(cos(angle), sin(angle)) * away * mb_data.soften;
							float difference = length(get_blur_at(pixel + int2(round(offset))) - center_blur);
							float falloff = 1.0 - away + 1.0 / float(RINGS);
							radius = max(radius, min(0.25 * difference, mb_data.soften) * falloff);
						}
					}

					// the seams inside a blur are not where motion changes. what moves is blurred already, so it can
					// be smeared wherever motions mix around it, blended between tiles to leave no edge of its own
					float moving = saturate((length(center_blur) - 2.0) / 16.0);

					if (moving > 0.0) {
						float2 at = (float2(pixel) + 0.5) / float(TILE) - 0.5;
						int2 first = int2(floor(at));
						float2 f = at - float2(first);
						float spread = lerp(
							lerp(tile_spread(first, center_blur), tile_spread(first + int2(1, 0), center_blur), f.x),
							lerp(tile_spread(first + int2(0, 1), center_blur), tile_spread(first + int2(1, 1), center_blur), f.x),
							f.y
						);
						radius = max(radius, min(0.25 * spread, mb_data.soften) * moving);
					}
				}

				if (radius < 0.75) {
					set_color(center);
					return;
				}

				exposure = mb_data.pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
				float3 sum = float3(0.0);
				float2 heading = get_heading(pixel);
				float2 side = float2(-heading.y, heading.x);

				for (int i = 0; i < TAPS; i++) {
					float along = (float(i) + jitter) / float(TAPS) * 2.0 - 1.0;
					float across = (frac(float(i) * 0.618034 + jitter) - 0.5) * 2.0 * SPREAD;
					int2 p = on_screen(pixel, int2(round((heading * along + side * across) * radius)));
					sum += compress(fetch_texel(TEXTURE(mb_data.blurred_tex), p, 0).rgb, exposure);
				}

				set_color(float4(decompress(sum / float(TAPS), exposure), center.a));
			}
		]],
	},
	{
		-- the picture, the motion it was blurred by and view depth for the next frame to read
		Name = "motion_blur_history",
		ComputePass = true,
		FramebufferCount = 2,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
			{"r16g16b16a16_sfloat", {"data", "rgba"}},
		},
		StorageImages = {
			{
				Name = "out_color",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "color",
				DstStage = {"compute", "fragment"},
			},
			{
				Name = "out_data",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "data",
				DstStage = {"compute", "fragment"},
			},
		},
		UniformBuffers = {history_uniform_buffer()},
		Shader = BLUR_GLSL .. [[
			void main() {
				init_blur();
				int2 pixel = int2(thread_id.xy);

				if (any((pixel >= size))) return;

				float depth = fetch_texel(TEXTURE(mb_data.depth_tex), gbuffer_pixel(pixel), 0).r;
				float z = get_view_depth((float2(pixel) + 0.5) / float2(size), depth);
				out_color[pixel] = fetch_texel(TEXTURE(mb_data.source_tex), pixel, 0);
				out_data[pixel] = float4(weigh_motion(pixel, depth, get_motion(pixel, depth)), min(z, 60000.0), 0.0);
			}
		]],
	},
	{
		-- the average of the sub frames of motion_blur_reference, and the last one of them that was complete
		Name = "motion_blur_reference",
		ComputePass = true,
		FramebufferCount = 1,
		ColorFormat = {
			{"r32g32b32a32_sfloat", {"average", "rgba"}},
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
		},
		StorageImages = {
			{
				Name = "out_average",
				Format = "rgba32f",
				Attachment = "average",
				DstStage = {"compute", "fragment"},
			},
			{
				Name = "out_shown",
				Format = "rgba16f",
				Attachment = "color",
				DstStage = {"compute", "fragment"},
			},
		},
		UniformBuffers = {
			{
				Name = "reference_data",
				Block = {{"source_tex", "int"}, {"weight", "float"}, {"publish", "int"}},
				Write = function(self, block)
					block.source_tex = self:GetTextureIndex(filters.GetPassInput())
					local weight, publish = reference.TakeSample()
					block.weight = weight
					block.publish = publish and 1 or 0
					return block
				end,
			},
		},
		Shader = [[
			void main() {
				int2 pixel = int2(thread_id.xy);

				if (any((pixel >= image_size(out_average)))) return;

				float4 color = fetch_texel(TEXTURE(reference_data.source_tex), pixel, 0);

				// the first sub frame replaces what was there, which may be anything
				if (reference_data.weight < 1.0) color = lerp(out_average[pixel], color, reference_data.weight);

				out_average[pixel] = color;

				if (reference_data.publish != 0) out_shown[pixel] = color;
			}
		]],
	},
}
