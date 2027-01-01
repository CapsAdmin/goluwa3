local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local assets = import("goluwa/assets.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local ambient_occlusion = import("goluwa/render3d/lighting/ambient_occlusion.lua")
local gi = import("goluwa/render3d/lighting/gi.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local hit = import("goluwa/render3d/scene/hit.lua")
-- the brightest that a sample can be, 1 is white on the screen. Without rays this is all that bounces, and the few samples that find a
-- lamp at night would be dots on the walls next to it
local BOUNCE_MAX_EXPOSED = hit.IsSupported() and "1e9" or ("%.5f"):format(4 / post_source.PRE_EXPOSURE_HEADROOM)
local RAY_COUNT = 32
local SAMPLE_COUNT = ambient_occlusion.GetSamples()
local SAMPLE_SKEW = 3.5
local GOLDEN_ANGLE = math.pi * (3 - math.sqrt(5))
local SCALE = 0.5
local RATIO = math.floor(1 / SCALE + 0.5)
local BLUR_DISTANCE_SIGMA = 2
local BLUR_DEPTH_SIGMA = 0.02
local BLUR_NORMAL_POWER = 8
local RAY_DIRECTIONS = {}
local SAMPLE_INNER = {}
local SAMPLE_OUTER = {}
local SAMPLE_WEIGHT = {}

for i = 0, RAY_COUNT - 1 do
	local angle = i * GOLDEN_ANGLE
	local radius = math.sqrt((i + 0.5) / RAY_COUNT)
	RAY_DIRECTIONS[i + 1] = string.format(
		"float3(%.7f, %.7f, %.7f)",
		math.cos(angle) * radius,
		math.sin(angle) * radius,
		math.sqrt(1 - radius * radius)
	)
end

for i = 0, SAMPLE_COUNT - 1 do
	local inner = (i / SAMPLE_COUNT) ^ (SAMPLE_SKEW * 0.5)
	local outer = ((i + 1) / SAMPLE_COUNT) ^ (SAMPLE_SKEW * 0.5)
	local angle = i * GOLDEN_ANGLE
	SAMPLE_INNER[i + 1] = string.format("float2(%.7f, %.7f)", math.cos(angle) * inner, math.sin(angle) * inner)
	SAMPLE_OUTER[i + 1] = string.format("float2(%.7f, %.7f)", math.cos(angle) * outer, math.sin(angle) * outer)
	SAMPLE_WEIGHT[i + 1] = string.format("%.7f", math.sqrt(outer * outer - inner * inner))
end

return RenderPass.RegisterPass{
	Name = "ambient_occlusion",
	Group = "ambient occlusion",
	Pipelines = {
		{
			Name = "ambient_occlusion",
			ComputePass = true,
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"bounce_ao", "rgba"}},
				{"r16g16b16a16_sfloat", {"bent_normal", "rgba"}},
			},
			FramebufferCount = 1,
			Scale = SCALE,
			StorageImages = {
				{
					Name = "out_color",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "bounce_ao",
					DstStage = "compute",
				},
				{
					Name = "out_bent_normal",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "bent_normal",
					DstStage = "compute",
				},
			},
			UniformBuffers = {
				{
					Name = "lighting_data",
					Block = {
						render3d.camera_block,
						render3d.last_frame_block,
						post_source.pre_exposure_block,
						{"blue_noise_tex", "int"},
						{"frame", "int"},
						{"gi_enabled", "int"},
						{"gi_strength", "float"},
						{"gi_screen_tex", "int"},
						{"radius", "float"},
						{"screen_radius", "float"},
						{"backface_threshold", "float"},
						{"backface_boost", "float"},
						{"inverse_max_slope", "float"},
						gbuffer_layout.block,
					},
					Write = function(self, block)
						block.blue_noise_tex = self:GetTextureIndex(
							assert(
								assets.GetTexture("textures/render/blue_noise.lua"),
								"the blue noise texture is not registered"
							)
						)
						block.frame = system.GetFrameNumber() % 4096
						block.gi_enabled = ambient_occlusion.IsGIEnabled() and block.last_frame_tex ~= -1 and 1 or 0
						block.gi_strength = ambient_occlusion.GetGIStrength()
						local screen = gi.GetScreenTexture()
						block.gi_screen_tex = screen and self:GetTextureIndex(screen) or -1
						block.radius = ambient_occlusion.GetRadius()
						block.screen_radius = ambient_occlusion.GetScreenRadius()
						block.backface_threshold = ambient_occlusion.GetBackfaceThreshold()
						block.backface_boost = ambient_occlusion.GetBackfaceBoost()
						block.inverse_max_slope = 1 / ambient_occlusion.GetMaxSlopeCompensation()
						return block
					end,
				},
			},
			Shader = [[
			static float2 in_uv;

			static const int RAY_COUNT = ]] .. RAY_COUNT .. [[;
			static const int SAMPLE_COUNT = ]] .. SAMPLE_COUNT .. [[;
			static const float3 RAY_DIRECTIONS[RAY_COUNT] = float3[RAY_COUNT](]] .. table.concat(RAY_DIRECTIONS, ", ") .. [[);
			static const float2 SAMPLE_INNER[SAMPLE_COUNT] = float2[SAMPLE_COUNT](]] .. table.concat(SAMPLE_INNER, ", ") .. [[);
			static const float2 SAMPLE_OUTER[SAMPLE_COUNT] = float2[SAMPLE_COUNT](]] .. table.concat(SAMPLE_OUTER, ", ") .. [[);
			static const float SAMPLE_WEIGHT[SAMPLE_COUNT] = float[SAMPLE_COUNT](]] .. table.concat(SAMPLE_WEIGHT, ", ") .. [[);
			static const float BELOW_HORIZON_WEIGHT = 0.25;
			static const float BOUNCE_MAX_LUMINANCE = 30000.0;

			]] .. compute_helpers.GetScreenHelpersGLSL() .. glsl_common.GetBlueNoiseGLSL() .. gbuffer_layout.GetDecodeGLSL("lighting_data") .. post_source.GetPreExposureGLSL("lighting_data") .. [[
			]] .. screen_reconstruct.GetWorldPosGLSL("lighting_data") .. [[
			]] .. screen_reconstruct.GetWorldPosFromUVGLSL("lighting_data", {function_name = "get_world_pos_uv"}) .. [[

			void set_color(float3 bounce, float ao, float3 bent, float view_depth) {
				out_color[get_screen_pos()] = float4(bounce, ao);
				out_bent_normal[get_screen_pos()] = float4(bent, view_depth);
			}

]] .. screen_reconstruct.GetGeometricNormalGLSL("lighting_data", {world_pos_function = "get_world_pos_uv"}) .. [[

			float3 rotate_between(float3 v, float3 from, float3 to) {
				float3 axis = cross(from, to);
				return v * dot(from, to) + cross(axis, v) + axis * (dot(axis, v) / (1.0 + dot(from, to)));
			}

			float3 get_view_pos(float2 uv, float depth) {
				float4 v = mul(float4(uv * 2.0 - 1.0, depth, 1.0), lighting_data.inv_projection);
				return v.xyz / v.w;
			}

			void get_ambient_occlusion(float2 uv, float3 world_pos, float3 N, out float ao, out float3 bounce, out float3 bent) {
				float3 p = (mul(float4(world_pos, 1.0), lighting_data.view)).xyz;
				float linear_depth = -p.z;
				float3 V = normalize(-p);
				float3 view_normal = normalize(mul(N, float3x3(lighting_data.view)));
				float3 view_up = mul(float3(0.0, 1.0, 0.0), float3x3(lighting_data.view));

				float probe_sky = 0.0;

				if (lighting_data.gi_screen_tex != -1) {
					float2 probe_uv = lighting_data.velocity_tex == -1 ? uv : uv - sample_texture(TEXTURE(lighting_data.velocity_tex), uv).xy;
					float visibility = sample_texture(TEXTURE(lighting_data.gi_screen_tex), probe_uv).a;
					probe_sky = clamp(visibility / max(0.5 * (1.0 + N.y), 0.05), 0.0, 1.0);
				}

				float below_horizon_weight = BELOW_HORIZON_WEIGHT * (1.0 - probe_sky);

				int2 screen_size = texture_size(TEXTURE(lighting_data.depth_tex), 0);
				int2 pixel = int2(uv * float2(screen_size));
				float4 noise_texel = float4(0.5);
				if (lighting_data.blue_noise_tex >= 0) noise_texel = blue_noise_texel(TEXTURE(lighting_data.blue_noise_tex), pixel);
				float2 noise = blue_noise_r2(noise_texel.rg, float(lighting_data.frame));
				float2 noise_b = blue_noise_r2(noise_texel.ba, float(lighting_data.frame));
				float offset_dither = noise.x;
				float sample_angle = noise.y * 6.2831853;
				float tangent_angle = noise_b.x * 6.2831853;
				float flip = noise_b.y < 0.5 ? -1.0 : 1.0;

				float world_radius = lighting_data.radius * lighting_data.view_scale;
				float max_apparent = abs(lighting_data.inv_projection[1][1]) * lighting_data.screen_radius * 2.0;
				float clamped_radius = min(world_radius, linear_depth * max_apparent * rsqrt(max_apparent * max_apparent + 1.0));
				float apparent_radius = clamped_radius * rsqrt(linear_depth * linear_depth - clamped_radius * clamped_radius);
				float circle_radius = apparent_radius * linear_depth;

				float pixel_size = abs(lighting_data.inv_projection[0][0]) / (float(screen_size.x) / ]] .. RATIO .. [[.0) * 1.41421356 * linear_depth;
				float3 center = p + view_normal * pixel_size;

				float basis_a = 1.0 / (1.0 + V.z);
				float basis_b = V.x * V.y * basis_a;
				float3 circle_right = float3(V.x * V.x * basis_a - 1.0, basis_b, V.x) * flip * circle_radius;
				float3 circle_up = float3(basis_b, V.y * V.y * basis_a - 1.0, V.y) * circle_radius;
				float2 sample_rotation = float2(cos(sample_angle), sin(sample_angle));

				float tangent_a = 1.0 / max(1.0 + view_normal.z, 1e-4);
				float tangent_b = view_normal.x * view_normal.y * tangent_a;
				float3 tangent_0 = float3(view_normal.x * view_normal.x * tangent_a - 1.0, tangent_b, view_normal.x);
				float3 bitangent_0 = float3(tangent_b, view_normal.y * view_normal.y * tangent_a - 1.0, view_normal.y);
				float3 tangent = cos(tangent_angle) * tangent_0 + sin(tangent_angle) * bitangent_0;
				float3 bitangent = cos(tangent_angle) * bitangent_0 - sin(tangent_angle) * tangent_0;

				float history_scale = get_pre_exposure() / get_previous_pre_exposure();
				float bounce_max = min(BOUNCE_MAX_LUMINANCE * get_pre_exposure(), ]] .. BOUNCE_MAX_EXPOSED .. [[);
				float2 history_texel = 1.0 / float2(screen_size);
				float3 total_bounce = float3(0.0);
				uint ray_bits = 0u;

				for (int i = 0; i < SAMPLE_COUNT; i++) {
					float2 offset = lerp(SAMPLE_INNER[i], SAMPLE_OUTER[i], offset_dither);
					float2 rotated = float2(
						sample_rotation.x * offset.x - sample_rotation.y * offset.y,
						sample_rotation.y * offset.x + sample_rotation.x * offset.y
					);
					float4 clip = mul(float4(center + circle_right * rotated.x + circle_up * rotated.y, 1.0), lighting_data.projection);

					if (clip.w <= 0.0) continue;

					float2 sample_uv = clip.xy / clip.w * 0.5 + 0.5;

					if (sample_uv.x < 0.0 || sample_uv.x > 1.0 || sample_uv.y < 0.0 || sample_uv.y > 1.0) continue;

					float sample_depth = gbuffer_depth(sample_uv);

					if (sample_depth == 0.0) continue;

					float3 d_pos = get_view_pos(sample_uv, sample_depth) - center;
					float length_squared = dot(d_pos, d_pos);

					if (length_squared >= clamped_radius * clamped_radius || dot(d_pos, view_normal) <= 0.0) continue;

					float inverse_length = rsqrt(length_squared);
					float3 direction = d_pos * inverse_length;
					float3 sample_normal = normalize(mul(gbuffer_normal(sample_uv), float3x3(lighting_data.view)));
					bool sample_thin = gbuffer_is_thin(sample_uv);
					float slope = rsqrt(max(dot(sample_normal, V), lighting_data.inverse_max_slope));
					float occluder_radius = clamped_radius * SAMPLE_WEIGHT[i] * slope * inverse_length;
					float sample_dot = dot(sample_normal, direction);
					float facing = sample_thin ? 1.0 : clamp(-sample_dot, 0.0, 1.0);

					if (!sample_thin) {
						if (sample_dot < lighting_data.backface_threshold) {
							direction = normalize(direction - sample_normal * (occluder_radius / max(1.0 - occluder_radius * occluder_radius * 0.5, 1e-6)));
						} else {
							occluder_radius *= lerp(1.0, slope, lighting_data.backface_boost);
						}
					}

					float3 hemisphere_direction = float3(dot(direction, tangent), dot(direction, bitangent), dot(direction, view_normal));
					float occluder_cos = max(0.0, 1.0 - occluder_radius * occluder_radius * 0.5);
					uint occluded = 0u;

					for (int k = 0; k < RAY_COUNT; k++) {
						if (dot(RAY_DIRECTIONS[k], hemisphere_direction) > occluder_cos) occluded |= 1u << uint(k);
					}

					uint fresh = occluded & ~ray_bits;

					if (lighting_data.gi_enabled != 0 && fresh != 0u) {
						float2 history_uv = lighting_data.velocity_tex == -1 ? sample_uv : sample_uv - sample_texture(TEXTURE(lighting_data.velocity_tex), sample_uv).xy;

						if (history_uv.x > 0.0 && history_uv.x < 1.0 && history_uv.y > 0.0 && history_uv.y < 1.0) {
							float3 hit = (
								sample_texture(TEXTURE(lighting_data.last_frame_tex), history_uv + history_texel * float2(-1.5, -0.5)).rgb +
								sample_texture(TEXTURE(lighting_data.last_frame_tex), history_uv + history_texel * float2(0.5, -1.5)).rgb +
								sample_texture(TEXTURE(lighting_data.last_frame_tex), history_uv + history_texel * float2(1.5, 0.5)).rgb +
								sample_texture(TEXTURE(lighting_data.last_frame_tex), history_uv + history_texel * float2(-0.5, 1.5)).rgb
							) * (0.25 * history_scale);
							hit *= min(1.0, bounce_max / max(luminance(hit), 1e-6));
							total_bounce += hit * (float(countbits(fresh)) / float(RAY_COUNT) * facing);
						}
					}

					ray_bits |= occluded;
				}

				float up_tangent = dot(tangent, view_up);
				float up_bitangent = dot(bitangent, view_up);
				float up_normal = dot(view_normal, view_up);
				float sky_open = 0.0;
				float sky_total = 0.0;
				float3 bent_tangent = float3(0.0);

				for (int k = 0; k < RAY_COUNT; k++) {
					float3 ray = RAY_DIRECTIONS[k];
					float up = ray.x * up_tangent + ray.y * up_bitangent + ray.z * up_normal;
					float direction_weight = below_horizon_weight + (1.0 - below_horizon_weight) * clamp(up, 0.0, 1.0);
					bool covered = ((ray_bits >> uint(k)) & 1u) != 0u;
					sky_total += direction_weight;

					if (!covered) sky_open += direction_weight;

					bent_tangent += ray * (covered ? (up <= 0.0 ? 1.0 - below_horizon_weight : 0.0) : 1.0);
				}

				ao = clamp(sky_open / sky_total, 0.0, 1.0);
				bounce = total_bounce * lighting_data.gi_strength;
				float3 open_bent = tangent * bent_tangent.x + bitangent * bent_tangent.y + view_normal * bent_tangent.z;
				float bent_length = length(open_bent);
				bent = bent_length > 1e-4 ? normalize(mul((open_bent / bent_length), float3x3(lighting_data.inv_view))) : N;
			}

			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				int2 pixel = pos * ]] .. RATIO .. [[;
				in_uv = (float2(pixel) + 0.5) / float2(texture_size(TEXTURE(lighting_data.depth_tex), 0));
				float depth = gbuffer_depth(pixel);
				float alpha = gbuffer_alpha(pixel);

				if (depth == 0.0 || alpha == 0.0) {
					set_color(float3(0.0), 1.0, float3(0.0), 0.0);
					return;
				}

				float3 world_pos = get_world_pos(depth);
				float3 shading_normal = normalize(gbuffer_normal(pixel));
				float3 N = shading_normal;
				bool thin = gbuffer_is_thin(pixel);

				if (!thin) N = get_geometric_normal(pixel, world_pos, depth, normalize(lighting_data.camera_position.xyz - world_pos));

				float ao;
				float3 bounce;
				float3 bent;
				get_ambient_occlusion(in_uv, world_pos, N, ao, bounce, bent);

				if (thin) bent = N;
				else {
					bent = rotate_between(bent, N, shading_normal);

					float horizontal_face = smoothstep(0.5, 0.9, abs(shading_normal.y));
					float3 lean = bent - shading_normal;
					bent = normalize(shading_normal + float3(lean.x * horizontal_face, lean.y, lean.z * horizontal_face));
				}

				set_color(bounce, ao, bent, -(mul(float4(world_pos, 1.0), lighting_data.view)).z);
			}
		]],
		},
		{
			Name = "ambient_occlusion_temporal",
			ComputePass = true,
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"bounce_ao", "rgba"}},
				{"r16g16b16a16_sfloat", {"bent_normal", "rgba"}},
			},
			FramebufferCount = 2,
			Scale = SCALE,
			StorageImages = {
				{
					Name = "out_color",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "bounce_ao",
					DstStage = "compute",
				},
				{
					Name = "out_bent_normal",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "bent_normal",
					DstStage = "compute",
				},
			},
			UniformBuffers = {
				{
					Name = "temporal_data",
					Block = {
						gbuffer_layout.block,
						post_source.pre_exposure_block,
						{"raw_ao_tex", "int"},
						{"raw_bent_tex", "int"},
						{"history_ao_tex", "int"},
						{"history_bent_tex", "int"},
					},
					Write = function(self, block)
						local raw = render3d.pipelines.ambient_occlusion:GetFramebuffer(1)
						block.raw_ao_tex = self:GetTextureIndex(raw:GetAttachment("bounce_ao"))
						block.raw_bent_tex = self:GetTextureIndex(raw:GetAttachment("bent_normal"))
						local frame = system.GetFrameNumber()

						if self.history_framebuffers ~= self.framebuffers then
							self.history_framebuffers = self.framebuffers
							self.history_reset_frame = frame
						end

						if frame > self.history_reset_frame and render3d.ShouldUseLastFrameHistory() then
							local history = self:GetFramebuffer((frame + 1) % 2 + 1)
							block.history_ao_tex = self:GetTextureIndex(history:GetAttachment("bounce_ao"))
							block.history_bent_tex = self:GetTextureIndex(history:GetAttachment("bent_normal"))
						else
							block.history_ao_tex = -1
							block.history_bent_tex = -1
						end

						return block
					end,
				},
			},
			Shader = [[
			]] .. compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("temporal_data") .. post_source.GetPreExposureGLSL("temporal_data") .. [[

			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float4 current = fetch_texel(TEXTURE(temporal_data.raw_ao_tex), pos, 0);
				float4 current_bent = fetch_texel(TEXTURE(temporal_data.raw_bent_tex), pos, 0);

				if (temporal_data.history_ao_tex == -1 || temporal_data.velocity_tex == -1 || current_bent.w == 0.0) {
					out_color[pos] = current;
					out_bent_normal[pos] = current_bent;
					return;
				}

				float2 uv = get_screen_uv(pos, size);
				float4 motion = sample_texture(TEXTURE(temporal_data.velocity_tex), uv);
				float2 history_uv = uv - motion.xy;

				int2 history_texel = clamp(int2(history_uv * float2(size)), int2(0), size - 1);
				float depth_ratio = motion.z / max(current_bent.w, 1e-4);
				float depth_min = 1e9;
				float depth_max = 0.0;

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						float neighbor_depth = fetch_texel(TEXTURE(temporal_data.raw_bent_tex), clamp(pos + int2(x, y), int2(0), size - 1), 0).w;

						if (neighbor_depth > 0.0) {
							depth_min = min(depth_min, neighbor_depth);
							depth_max = max(depth_max, neighbor_depth);
						}
					}
				}

				float depth_spread = (depth_max - depth_min) * depth_ratio;
				int2 history_pick = history_texel;
				float history_depth = fetch_texel(TEXTURE(temporal_data.history_bent_tex), history_texel, 0).w;

				if (history_depth <= 0.0 || abs(history_depth - motion.z) > depth_spread + 0.05 * max(motion.z, 0.1)) {
					history_depth = 0.0;
					float history_pick_error = 1e9;

					for (int y = -1; y <= 1; y++) {
						for (int x = -1; x <= 1; x++) {
							int2 texel = clamp(history_texel + int2(x, y), int2(0), size - 1);
							float texel_depth = fetch_texel(TEXTURE(temporal_data.history_bent_tex), texel, 0).w;

							if (texel_depth > 0.0 && abs(texel_depth - motion.z) < history_pick_error) {
								history_pick_error = abs(texel_depth - motion.z);
								history_pick = texel;
								history_depth = texel_depth;
							}
						}
					}
				}

				bool history_exact = all(history_pick == history_texel);
				bool valid = history_uv.x > 0.0 && history_uv.x < 1.0 && history_uv.y > 0.0 && history_uv.y < 1.0 && history_depth > 0.0;
				float depth_error = max(abs(history_depth - motion.z) - depth_spread, 0.0) / max(motion.z, 0.1);
				float history_weight = 0.92 * (1.0 - smoothstep(0.05, 0.3, depth_error));

				if (!valid || history_weight <= 0.0) {
					out_color[pos] = current;
					out_bent_normal[pos] = current_bent;
					return;
				}

				float4 mean = float4(0.0);
				float4 mean_squared = float4(0.0);
				float4 wide_mean = float4(0.0);
				float4 wide_squared = float4(0.0);

				for (int y = -2; y <= 2; y++) {
					for (int x = -2; x <= 2; x++) {
						float4 neighbor = fetch_texel(TEXTURE(temporal_data.raw_ao_tex), clamp(pos + int2(x, y), int2(0), size - 1), 0);
						wide_mean += neighbor;
						wide_squared += neighbor * neighbor;

						if (abs(x) <= 1 && abs(y) <= 1) {
							mean += neighbor;
							mean_squared += neighbor * neighbor;
						}
					}
				}

				float4 around = (mean - current) / 8.0;
				current.rgb = min(current.rgb, around.rgb * 2.0 + float3(50.0 * get_pre_exposure()));
				mean /= 9.0;
				float4 sigma = sqrt(max(mean_squared / 9.0 - mean * mean, float4(0.0)));
				wide_mean /= 25.0;
				float wide_error = sqrt(max(wide_squared.a / 25.0 - wide_mean.a * wide_mean.a, 0.0));
				float4 history = history_exact ? sample_texture(TEXTURE(temporal_data.history_ao_tex), history_uv) : fetch_texel(TEXTURE(temporal_data.history_ao_tex), history_pick, 0);
				history.rgb *= get_pre_exposure() / get_previous_pre_exposure();
				history = clamp(history, mean - 2.0 * sigma, mean + 2.0 * sigma);
				history_weight *= 1.0 - smoothstep(wide_error, 3.0 * wide_error + 0.02, abs(history.a - wide_mean.a));
				float4 history_bent = history_exact ? sample_texture(TEXTURE(temporal_data.history_bent_tex), history_uv) : fetch_texel(TEXTURE(temporal_data.history_bent_tex), history_pick, 0);
				out_color[pos] = lerp(current, history, history_weight);
				out_bent_normal[pos] = float4(lerp(current_bent.xyz, history_bent.xyz, history_weight), current_bent.w);
			}
		]],
		},
		{
			Name = "ambient_occlusion_blur",
			ComputePass = true,
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"bounce_ao", "rgba"}},
				{"r16g16b16a16_sfloat", {"bent_normal", "rgba"}},
			},
			FramebufferCount = 1,
			StorageImages = {
				{
					Name = "out_color",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "bounce_ao",
					DstStage = "compute",
				},
				{
					Name = "out_bent_normal",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "bent_normal",
					DstStage = "compute",
				},
			},
			UniformBuffers = {
				{
					Name = "ao_blur_data",
					Block = {
						render3d.camera_block,
						gbuffer_layout.block,
						{"ao_tex", "int"},
						{"bent_tex", "int"},
					},
					Write = function(self, block)
						local framebuffer = render3d.pipelines.ambient_occlusion_temporal:GetFramebuffer(system.GetFrameNumber() % 2 + 1)
						block.ao_tex = self:GetTextureIndex(framebuffer:GetAttachment("bounce_ao"))
						block.bent_tex = self:GetTextureIndex(framebuffer:GetAttachment("bent_normal"))
						return block
					end,
				},
			},
			Shader = [[
			]] .. compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("ao_blur_data") .. [[

			void set_color(float4 bounce_ao, float3 bent) {
				out_color[get_screen_pos()] = bounce_ao;
				out_bent_normal[get_screen_pos()] = float4(bent, 1.0);
			}

			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float depth = gbuffer_depth(pos);

				if (depth == 0.0) {
					set_color(float4(0.0, 0.0, 0.0, 1.0), float3(0.0));
					return;
				}

				float4x4 inv_projection = ao_blur_data.inv_projection;
				float view_depth = -(inv_projection[2][2] * depth + inv_projection[3][2]) / (inv_projection[2][3] * depth + inv_projection[3][3]);
				float depth_sigma = max(]] .. BLUR_DEPTH_SIGMA .. [[ * view_depth, 0.005);
				int2 ao_size = texture_size(TEXTURE(ao_blur_data.ao_tex), 0);
				int2 base = pos / ]] .. RATIO .. [[;
				float3 center_normal = gbuffer_normal(pos);
				bool center_thin = gbuffer_is_thin(pos);
				float4 total = float4(0.0);
				float3 total_bent = float3(0.0);
				float weight_sum = 0.0;

				for (int y = -1; y <= 2; y++) {
					for (int x = -1; x <= 2; x++) {
						int2 texel = clamp(base + int2(x, y), int2(0), ao_size - 1);
						float4 bent = fetch_texel(TEXTURE(ao_blur_data.bent_tex), texel, 0);
						float texel_depth = bent.w;

						if (texel_depth <= 0.0) continue;

						float2 offset = float2(pos - texel * ]] .. RATIO .. [[);
						float depth_diff = texel_depth - view_depth;
						float depth_weight = exp(-(depth_diff * depth_diff) / (2.0 * depth_sigma * depth_sigma));
						float spatial_weight = exp(-dot(offset, offset) / (2.0 * ]] .. BLUR_DISTANCE_SIGMA .. [[.0 * ]] .. BLUR_DISTANCE_SIGMA .. [[.0));
						float normal_weight = center_thin ? 1.0 : pow(max(dot(center_normal, gbuffer_normal(texel * ]] .. RATIO .. [[)), 0.0), ]] .. BLUR_NORMAL_POWER .. [[.0);
						float weight = depth_weight * spatial_weight * normal_weight;
						total += fetch_texel(TEXTURE(ao_blur_data.ao_tex), texel, 0) * weight;
						total_bent += bent.xyz * weight;
						weight_sum += weight;
					}
				}

				if (weight_sum > 0.0001) {
					set_color(total / weight_sum, total_bent / weight_sum);
				} else {
					int2 texel = clamp(base + (pos & 1), int2(0), ao_size - 1);
					set_color(fetch_texel(TEXTURE(ao_blur_data.ao_tex), texel, 0), fetch_texel(TEXTURE(ao_blur_data.bent_tex), texel, 0).xyz);
				}
			}
		]],
		},
	},
}
