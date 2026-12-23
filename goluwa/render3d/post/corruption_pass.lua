local ffi = require("ffi")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local ribbons = import("goluwa/render3d/vfx/blade_ribbons.lua")
local corruption = import("goluwa/render3d/post/corruption.lua")
local held_view, held_projection = ffi.new("float[16]"), ffi.new("float[16]")
local passes = {
	{
		-- how far to look aside, how much color to lose (negative: turned around) and the depth of what breaks it
		Name = "corruption_mask",
		IsEnabled = ribbons.IsCorrupting,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
			{"r16g16b16a16_sfloat", {"look", "rgba"}},
		},
		ClearColors = {{0, 0, 0, 0}, {0, 0, 0, 0}},
		OnDraw = function(self, cmd)
			ribbons.Draw(render3d.pipelines.blade_ribbons_corruption, cmd)
		end,
		Fragment = {Shader = "void main() { set_color(float4(0.0)); set_look(float4(0.0)); }"},
	},
	ribbons.BuildCorruptionPass(),
	{
		Name = "corruption_held",
		ComputePass = true,
		StorageImages = {{Attachment = "color"}},
		IsEnabled = function()
			return corruption.holding
		end,
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		UniformBuffers = {
			{
				Name = "held_data",
				Block = {{"source_tex", "int"}},
				Write = function(self, block)
					block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("corruption"))
					local camera = render3d.GetCamera()
					camera:BuildViewMatrix():CopyToFloatPointer(held_view)
					camera:BuildProjectionMatrix():CopyToFloatPointer(held_projection)
					return block
				end,
			},
		},
		Shader = [[
			void main() {
				if (!pass_init()) return;
				set_color(fetch_texel(TEXTURE(held_data.source_tex), pass_pixel, 0));
			}
		]],
	},
	{
		Name = "corruption",
		ComputePass = true,
		StorageImages = {{Attachment = "color"}},
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		UniformBuffers = {
			{
				Name = "corrupt",
				Block = {
					render3d.camera_block,
					{"held_view", "mat4"},
					{"held_projection", "mat4"},
					post_source.pre_exposure_block,
					{"source_tex", "int"},
					{"mask_tex", "int"},
					{"mask_look_tex", "int"},
					{"held_tex", "int"},
					{"depth_tex", "int"},
					{"count", "int"},
					{"time", "float"},
					{"shape", "vec4", corruption.MAX},
					{"look", "vec4", corruption.MAX},
					{"state", "vec4", corruption.MAX},
				},
				Write = function(self, block)
					ffi.copy(block.held_view, held_view, 64)
					ffi.copy(block.held_projection, held_projection, 64)
					block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("corruption"))
					block.mask_tex = ribbons.IsCorrupting() and
						self:GetTextureIndex(render3d.pipelines.corruption_mask:GetFramebuffer():GetAttachment("color")) or
						-1
					block.mask_look_tex = ribbons.IsCorrupting() and
						self:GetTextureIndex(render3d.pipelines.corruption_mask:GetFramebuffer():GetAttachment("look")) or
						-1
					block.held_tex = self:GetTextureIndex(render3d.pipelines.corruption_held:GetFramebuffer():GetAttachment("color"))
					block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
					block.count = #corruption.fields
					block.time = system.GetElapsedTime() % 1000

					for i, field in ipairs(corruption.fields) do
						local slot = i - 1
						block.shape[slot][0] = field.position.x
						block.shape[slot][1] = field.position.y
						block.shape[slot][2] = field.position.z
						block.shape[slot][3] = field.Radius
						block.look[slot][0] = field.Slip
						block.look[slot][1] = field.Drain
						block.look[slot][2] = corruption.IsLagging(field) and 1 or 0
						block.look[slot][3] = corruption.GetIntensity(field)
						block.state[slot][0] = field.seed
						block.state[slot][1] = field.Pixels
						block.state[slot][2] = field.Split
					end

					return block
				end,
			},
		},
		Shader = glsl_common.GetLuminanceGLSL() .. glsl_common.GetHashGLSL() .. screen_reconstruct.GetWorldPosFromUVGLSL("corrupt") .. screen_reconstruct.GetWorldRayGLSL("corrupt") .. [[
			float random(int a, int b, int c) {
				return pcg_unorm(pcg3d(uint3(int3(a, b, c) + 4096)).x);
			}

			float noise(float2 p) {
				int2 c = int2(floor(p));
				float2 f = frac(p);
				f = f * f * (3.0 - 2.0 * f);
				return lerp(lerp(random(c.x, c.y, 71), random(c.x + 1, c.y, 71), f.x), lerp(random(c.x, c.y + 1, 71), random(c.x + 1, c.y + 1, 71), f.x), f.y);
			}

			float scene_depth(float2 uv) {
				float2 size = float2(texture_size(TEXTURE(corrupt.depth_tex), 0));
				return fetch_texel(TEXTURE(corrupt.depth_tex), int2(clamp(uv, float2(0.0), float2(0.9999)) * size), 0).r;
			}

			float scene_distance(float2 uv) {
				float depth = scene_depth(uv);
				return depth > 0.0 ? distance(get_world_pos(uv, depth), corrupt.camera_position) : 1e6;
			}

			// along a direction and across it, and back
			float2 turn(float2 p, float2 grain) {
				return float2(dot(p, grain), dot(p, float2(-grain.y, grain.x)));
			}

			float2 turn_back(float2 p, float2 grain) {
				return grain * p.x + float2(-grain.y, grain.x) * p.y;
			}

			float2 direction(float turns) {
				return float2(cos(turns * 6.2831853), sin(turns * 6.2831853));
			}

			void main() {
				if (!pass_init()) return;
				float2 uv = in_uv;
				float2 size = float2(texture_size(TEXTURE(corrupt.source_tex), 0));
				float2 grain = float2(1.0, 0.0);
				int part = 0;
				float stroke = 0.0;
				float ember = 0.0;
				float4 scene = fetch_texel(TEXTURE(corrupt.source_tex), pass_pixel, 0);
				float2 offset = float2(0.0);
				float drain = 0.0;
				float front = 0.0;
				float away = 1.0;
				float pixels = 0.0;
				float split = 0.0;
				bool lags = false;
				bool broken = false;

				if (corrupt.mask_tex != -1) {
					float4 mask = fetch_texel(TEXTURE(corrupt.mask_tex), pass_pixel, 0);

					if (mask.a > 0.0) {
						broken = true;
						offset = mask.xy;
						drain = mask.z;
						float4 mask_look = fetch_texel(TEXTURE(corrupt.mask_look_tex), pass_pixel, 0);
						pixels = mask_look.x;
						split = mask_look.y;
						part = int(mask_look.z);
						stroke = mask_look.w;

						if (part != 0) grain = direction(random(part, 3, 1));
						front = distance(get_world_pos(uv, mask.a), corrupt.camera_position);
						away = front;
					}
				}

				if (corrupt.count > 0) {
					float3 ray = get_world_ray();
					float3 ahead = corrupt.inv_view[2].xyz;
					float here = scene_distance(uv);
					int beat = int(corrupt.time * 13.0);

					for (int i = 0; i < corrupt.count; i++) {
						float4 shape = corrupt.shape[i];
						float4 look = corrupt.look[i];
						float3 to = shape.xyz - corrupt.camera_position;
						// on the plane through its middle that faces the camera, which keeps the slices straight
						float along = dot(to, ahead) / dot(ray, ahead);

						if (along <= shape.w * 0.2 || here < along - shape.w) continue;

						float3 beside = (ray * along - to) / shape.w;
						float2 at = float2(dot(beside, corrupt.inv_view[0].xyz), dot(beside, corrupt.inv_view[1].xyz));

						bool in_pixels = corrupt.state[i].y > 0.0;

						if (abs(at.y) >= (in_pixels ? 1.6 : 1.0)) continue;

						int seed = int(corrupt.state[i].x * 16.0);

						if (in_pixels) {
							float dots = corrupt.projection[0][0] * 0.5 / along * size.x * shape.w;

							// lines one pixel thin that run on past it, mostly level
							for (int k = 0; k < 9; k++) {
								float2 way = k < 5 ? float2(1.0, 0.0) : k < 7 ? float2(0.0, 1.0) : direction(random(k, seed + 20, beat));
								float2 middle = float2(random(k, seed + 21, beat), random(k, seed + 22, beat)) * 1.5 - 0.75;
								float2 from_line = turn(at - middle, way);
								float reach = lerp(0.1, 1.2, pow(random(k, seed + 23, beat), 2.0)) * look.w;

								if (floor(from_line.y * abs(dots) + 0.5) == 0.0 && abs(from_line.x) < reach) {
									stroke = 1.0 + float(k);
									broken = true;
									front = max(along - shape.w, 0.0);
									away = along;
								}
							}

							// straight cuts leave triangles and odd pieces of it, inside of an outline that is as crooked
							int slow = beat / 2;
							int piece = 1;
							float hull = 0.0;

							for (int k = 0; k < 8; k++) {
								float cut = random(k, seed + 24, slow);
								piece = piece * 2 + (dot(at, direction(cut)) > (random(k, seed + 25, slow) - 0.5) * 1.3 ? 1 : 0);
								hull = max(hull, dot(at, direction((float(k) + cut) / 8.0)) / lerp(0.35, 1.25, random(k, seed + 26, slow)));
							}

							float fate = random(piece, seed + 27, slow);

							// a piece that is broken as a whole, its rows run any way
							if (fate < 0.36 * look.y && hull < look.w * 1.2) {
								broken = true;
								front = max(along - shape.w, 0.0);
								away = along;
								part = piece + seed * 512 + slow % 64 + 1;
								grain = direction(random(part, 3, 1));
								pixels = corrupt.state[i].y * lerp(0.4, 1.4, random(part, 4, 1));
								split = corrupt.state[i].z * look.w * (random(part, 5, 1) * 2.0 - 0.6);
								lags = lags || (look.z > 0.0 && random(part, 6, 1) < 0.4);
								offset += grain * (random(part, 7, 1) - 0.5) * look.x * look.w * corrupt.projection[0][0] * 0.5 / along;
								continue;
							}

							// wide blocks of two sizes, fewer the further out and the later
							float2 block = at * shape.w / (corrupt.state[i].y * float2(5.0, 1.1));
							int2 cell = int2(floor(block * 0.5));
							int large = random(cell.x + seed, cell.y, beat) < 0.4 ? 2 : 1;
							cell = int2(floor(block / float(large)));
							float2 corner = frac(block / float(large)) - 0.5;
							float inside = 1.0 - dot(at, at);

							if (inside <= 0.0) continue;

							// red and blue come apart all over it
							broken = true;
							front = max(along - shape.w, 0.0);
							away = along;
							split = max(split, corrupt.state[i].z * look.w * inside);
							// the edges of what stands in it are torn into a comb
							float comb = random(int(floor(at.y * shape.w * 110.0)), seed + 10, beat);
							offset.x += (comb - 0.5) * 2.0 * comb * comb * look.x * 0.3 * inside * look.w * corrupt.projection[0][0] * 0.5 / along;

							// left alone in some of the pieces, crowded in others
							if (random(cell.x + seed + 50, cell.y, beat + large) >= inside * look.w * look.y * (fate < 0.7 ? 1.0 : 0.2)) continue;

							// half of the blocks have lost a corner or more
							float torn = random(cell.x, cell.y + seed, beat + 60);

							if (torn < 0.5 && dot(corner, direction(torn * 2.0)) > 0.06) continue;

							lags = lags || (look.z > 0.0 && random(cell.y / 2, seed + 6, beat) < 0.5);
							pixels = corrupt.state[i].y * float(large) * lerp(0.35, 1.0, random(cell.x, cell.y + seed, beat + 40));
							split = corrupt.state[i].z * look.w * (random(cell.y / 2, seed + 7, beat) * 2.0 - 0.6);

							if (random(cell.y / 2, seed + 8, beat) < 0.35) {
								offset.x += (random(cell.y / 2, seed + 9, beat) - 0.5) * 2.0 * look.x * look.w * corrupt.projection[0][0] * 0.5 / abs(dot(to, ahead));
							}

							continue;
						}

						// it rots: holes with frayed edges eat into it and crumble, and what is left is dragged along
						float inside = 1.0 - length(at);

						if (inside <= 0.0) continue;

						float2 place = at * shape.w;
						float2 drag = float2(noise(place * 13.0 + corrupt.state[i].x + corrupt.time * 0.7), noise(place * 13.0 + corrupt.state[i].x + 40.0 - corrupt.time * 0.6)) - 0.5;
						float2 q = place + drag * 0.06 + corrupt.state[i].x;
						float rot = 0.0;
						float weight = 0.5;
						float2 octave = q * 7.0;

						for (int k = 0; k < 7; k++) {
							rot += weight * noise(octave);
							octave = float2(octave.x * 1.6 - octave.y * 1.2, octave.x * 1.2 + octave.y * 1.6) * 1.05 + 7.3;
							weight *= 0.74;
						}

						rot = (rot * 0.592 - 0.5) * 1.35 + 0.5;

						// more of what stands in it than of the air around that
						float left = lerp(1.0, abs(here - along) < 0.5 ? 0.46 : 0.58, smoothstep(0.0, 0.55, inside) * look.w * look.y);
						float by = rot - left;
						broken = true;
						front = max(along - shape.w, 0.0);
						lags = lags || (look.z > 0.0 && noise(q * 6.0 + 90.0) > 0.55);
						offset += drag * look.x * look.w * smoothstep(0.0, 0.4, inside) * abs(float2(corrupt.projection[0][0], corrupt.projection[1][1])) * 0.5 / along;
						drain = max(drain, smoothstep(0.0, 0.02, by));
						// a hair of light where it still eats, here and there
						ember = max(ember, exp(-abs(by - 0.008) * 220.0) * smoothstep(0.55, 0.8, noise(q * 11.0 + 20.0)) * look.w);
					}
				}

				if (!broken) {
					set_color(scene);
					return;
				}

				// what stands before it is not part of it
				if (scene_distance(uv + offset) < front) offset = float2(0.0);

				float2 from = clamp(uv + offset, float2(0.0), float2(1.0));
				float metre = abs(corrupt.projection[0][0]) * 0.5 / max(away, 0.3);
				int2 region = int2(0);

				if (pixels > 0.0) {
					float coarse = max(floor(pixels * metre * size.x), 2.0);
					int beat = int(corrupt.time * 13.0);
					float2 pixel = turn(from * size, grain);
					region = part != 0 ? int2(part, 77) : int2(floor(pixel / (coarse * float2(9.0, 4.0))));
					float kind = random(region.x, region.y, beat);
					// a pixel is held on to for the rest of a run along its row or its column, or for a block
					float line = max(floor(coarse / 7.0), 1.0);

					if (kind < 0.6) {
						int row = int(floor(pixel.y / line));
						float run = coarse * lerp(1.5, 16.0, random(row, region.x, 5));
						pixel = float2((floor(pixel.x / run + random(row, 9, 9)) - random(row, 9, 9)) * run, (float(row) + 0.5) * line);
					} else if (kind < 0.75) {
						int column = int(floor(pixel.x / line));
						float run = coarse * lerp(1.5, 12.0, random(column, region.y, 6));
						pixel = float2((float(column) + 0.5) * line, (floor(pixel.y / run + random(column, 8, 8)) - random(column, 8, 8)) * run);
					} else {
						pixel = (floor(pixel / coarse) + 0.5) * coarse;
					}

					from = clamp(turn_back(pixel, grain) / size, float2(0.0), float2(0.9999));
				}

				float2 apart = float2(split * metre, 0.0);
				float3 color = sample_texture(TEXTURE(corrupt.source_tex), from).rgb;

				if (split != 0.0) {
					color.r = sample_texture(TEXTURE(corrupt.source_tex), from + apart).r;
					color.b = sample_texture(TEXTURE(corrupt.source_tex), from - apart).b;
				}

				if (lags) {
					float depth = scene_depth(from);
					float3 world = depth > 0.0 ? get_world_pos(from, depth) : corrupt.camera_position + get_world_ray() * 500.0;
					float4 clip = mul(float4(world, 1.0), mul(corrupt.held_view, corrupt.held_projection));
					float2 then = clip.xy / max(clip.w, 0.0001) * 0.5 + 0.5;

					if (clip.w > 0.0 && all(then >= float2(0.0)) && all(then <= float2(1.0))) {
						color = float3(
							sample_texture(TEXTURE(corrupt.held_tex), then + apart).r,
							sample_texture(TEXTURE(corrupt.held_tex), then).g,
							sample_texture(TEXTURE(corrupt.held_tex), then - apart).b
						);
					}
				}

				float exposure = corrupt.pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;

				if (pixels > 0.0) {
					// the bits of its bytes are flipped, swapped between the channels or stuck
					float3 level = color * exposure / (1.0 + color * exposure);
					int3 bytes = int3(clamp(level, float3(0.0), float3(1.0)) * 255.0);
					int beat = int(corrupt.time * 13.0);
					float fault = random(region.x + 31, region.y, beat);
					// color is only lost in rows: whole blocks of it look like a texture that is missing
					int stripe = int(floor(turn(uv * size, grain).y / max(floor(pixels * metre * size.x * (part != 0 ? lerp(0.05, 0.6, random(part, 9, 1)) : 0.12)), 1.0)));
					float swapped = random(stripe / 2, region.x + 5, beat) < 0.3 ? random(region.x, stripe / 6, beat + 1) : 1.0;

					// what a whole piece has become: the picture turned around, black and white, as it was, or like the rest
					float turned = part != 0 ? random(part, 8, 1) : 1.0;

					if (turned < 0.22) {
						if (random(stripe, part, 2) < 0.5) bytes = 255 - bytes;
					} else if (turned < 0.42) {
						bytes = int3(dot(float3(bytes), float3(0.3, 0.6, 0.1)) > 70.0 ? 248 : 4);
					} else if (turned < 0.62) {
						bytes = bytes.brg;
					} else if (turned < 0.68) {
						bytes = int3(4);
					} else if (swapped < 0.3) {
						bytes ^= int3(0xB0, 0x00, 0x90);
					} else if (swapped < 0.5) {
						bytes ^= int3(0x08, 0x98, 0x20);
					} else if (swapped < 0.75) {
						bytes = (bytes.gbr * 3) & 0xFF;
					} else if (fault < 0.22) {
						bytes = int3(dot(float3(bytes), float3(0.3, 0.6, 0.1)) > 70.0 ? 248 : 4);
					} else if (fault < 0.42) {
						bytes = int3(3);
					} else {
						bytes &= 0xE0;
					}

					level = min(float3(bytes) / 255.0, float3(0.96));
					color = level / (1.0 - level) / exposure;
				}

				if (stroke > 0.0) {
					float ink = random(int(stroke), 91, int(corrupt.time * 13.0));
					float3 level = ink < 0.5 ? float3(0.95) : ink < 0.65 ? float3(0.01) : ink < 0.75 ? float3(0.93, 0.1, 0.7) : ink < 0.85 ? float3(0.2, 0.93, 0.3) : ink < 0.93 ? float3(0.1, 0.8, 0.93) : float3(0.93, 0.1, 0.05);
					color = level / (1.0 - level) / exposure;
				}

				float light = luminance(color);

				if (drain > 0.0) color = lerp(color, min(light, 1.0 / exposure) * float3(0.03, 0.012, 0.06), drain);

				if (ember > 0.0) {
					float3 level = float3(0.4, 0.1, 0.8) * ember;
					color += level / (1.0 - level) / exposure;
				}

				set_color(float4(color, scene.a));
			}
		]],
	},
}
return RenderPass.RegisterPass{
	Name = "corruption",
	ShouldDraw = corruption.IsActive,
	SceneColorFramebuffer = function()
		return corruption.IsActive() and
			render3d.IsPassEnabled("corruption") and
			render3d.pipelines.corruption.framebuffers and
			render3d.pipelines.corruption:GetFramebuffer() or
			nil
	end,
	Pipelines = passes,
}
