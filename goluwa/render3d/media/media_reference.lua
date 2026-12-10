local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local pvars = import("goluwa/cli/pvars.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local scene_emitters = import("goluwa/render3d/scene/emitters.lua")
local froxel_lights = import("goluwa/render3d/media/froxel_lights.lua")
-- a volumetric path tracer to judge the lit media by: the light local lights and emitters scatter in the air and the ground fog toward the camera, any number of times, per pixel at half resolution, as a progressive mean. surfaces only block it; no sun or sky
local media_reference = {}
pvars.StartGroup("Environment", "Fog", {store = false, prefix = "fog_"})
media_reference.mode = pvars.Setup2{
	key = "fog_reference",
	default = "off",
	enums = {"off", "compare", "show"},
	help = "path traces the light local lights and emitters scatter in the fog toward the camera (spectral delta tracking through the real media, light samples with ratio tracked shadows; surfaces only block it, no sun or sky), as a progressive mean per pixel to judge the froxel lights by. compare accumulates it and shows the froxel lights, show draws it in their place. restarts when the view, the lights or the emitters change. a slow debugging tool",
}
media_reference.bounces = pvars.Setup2{
	key = "fog_reference_bounces",
	default = 32,
	integer = true,
	help = "most scattering events in the media a reference path takes, 1 is single scattering",
	callback = function(value)
		assert(value > 0, "fog_reference_bounces must be more than 0")
	end,
}
media_reference.samples = pvars.Setup2{
	key = "fog_reference_samples",
	default = 4,
	integer = true,
	help = "reference paths per pixel per frame",
	callback = function(value)
		assert(value > 0, "fog_reference_samples must be more than 0")
	end,
}
pvars.EndGroup()
media_reference.FAR = 10000
local state = {width = 0, height = 0, count = 0}
media_reference.state = state

function media_reference.IsActive()
	return media_reference.mode:Get() ~= "off" and froxel_lights.IsActive()
end

function media_reference.IsShown()
	return media_reference.IsActive() and media_reference.mode:Get() == "show"
end

local function ensure_resources()
	local size = render.GetRenderImageSize()
	local width = math.ceil(size.x / 2)
	local height = math.ceil(size.y / 2)

	if state.width == width and state.height == height then return end

	for _, info in ipairs{{"accum", "r32g32b32a32_sfloat"}, {"color", "r16g16b16a16_sfloat"}} do
		if state[info[1]] then state[info[1]]:Remove() end

		state[info[1]] = Texture.New{
			width = width,
			height = height,
			format = info[2],
			image = {usage = {"storage", "sampled"}},
			sampler = {
				min_filter = "nearest",
				mag_filter = "nearest",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			},
		}
		state[info[1]]:SetDebugName("media reference " .. info[1])
	end

	state.width = width
	state.height = height
	state.count = 0
end

local view_changed

do
	local last = {}

	function view_changed()
		local camera = render3d.GetCamera()
		local p, r = camera:GetPosition(), camera:GetRotation()
		local key = {
			p.x,
			p.y,
			p.z,
			r.x,
			r.y,
			r.z,
			r.w,
			media_reference.bounces:Get(),
			state.width,
			state.height,
			#render3d.GetLights(),
			scene_emitters.GetActiveCount(),
		}
		local changed = false

		for i, v in ipairs(key) do
			if last[i] ~= v then changed = true end

			last[i] = v
		end

		return changed
	end
end

function media_reference.Reset()
	state.count = 0
end

local function image(name, format, key)
	return {
		Name = name,
		Format = format,
		Type = "image2D",
		DstStage = "fragment",
		GetTexture = function()
			return state[key]
		end,
	}
end

local shared = froxel_lights.shared
media_reference.pass = {
	Name = "media_reference",
	ComputePass = true,
	IsEnabled = media_reference.IsActive,
	StorageImages = {image("accum", "rgba32f", "accum"), image("out_color", "rgba16f", "color")},
	UniformBuffers = {
		shared.uniform(scene_emitters.GetActiveCount),
		scene_hits.GetRadianceCacheUniformBuffer(),
		{
			Name = "media_reference_data",
			Block = {
				render3d.camera_block,
				gbuffer_layout.block,
				{"size", "vec2"},
				{"count", "int"},
				{"bounces", "int"},
				{"samples", "int"},
			},
			Write = function(self, block)
				block.size[0] = state.width
				block.size[1] = state.height
				block.count = state.count
				block.bounces = media_reference.bounces:Get()
				block.samples = media_reference.samples:Get()
				return block
			end,
		},
	},
	DescriptorSets = shared.descriptor_sets(),
	StorageBuffers = {{binding_index = shared.emitters_binding}},
	OnPreDraw = function(self, cmd, frame, desc)
		ensure_resources()
		shared.pre_draw(self, cmd, frame, desc)

		if view_changed() then state.count = 0 end
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, state.width, state.height, 1, desc, self.dynamic_offsets)
		state.count = state.count + media_reference.samples:Get()
	end,
	CustomDeclarations = shared.declarations,
	Shader = shared.glsl .. gbuffer_layout.GetDecodeGLSL("media_reference_data") .. screen_reconstruct.GetViewDepthGLSL("media_reference_data") .. string.format("#define MEDIA_REFERENCE_FAR %.1f\n", media_reference.FAR) .. [[
			void fog_reference_medium(float3 x, out float3 extinction, out float3 fog_s, out float3 mie_s, out float3 rayleigh_s) {
				float3 air_extinction;
				fog_media(x, fog_s, mie_s, rayleigh_s, air_extinction);
				extinction = ground_fog_extinction(get_atmosphere_camera_origin(x)) * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER * GROUND_FOG_TINT + air_extinction;
			}

			float fog_reference_majorant(float3 camera) {
				float per_meter = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
				float3 ground = get_atmosphere_camera_origin(float3(camera.x, min(camera.y, 0.0) - 50.0, camera.z));
				float3 tint = GROUND_FOG_TINT;
				float fog = (ATMOSPHERE_GROUND_FOG_EXTINCTION * (1.0 + GROUND_FOG_NOISE_DENSITY) + ATMOSPHERE_PRECIPITATION_EXTINCTION) * per_meter * max(max(tint.r, tint.g), tint.b);
				float3 air = (MIE_BETA_EXT * mie_density(ground) + RAYLEIGH_BETA * rayleigh_density(ground)) * per_meter;
				return 1.05 * (fog + max(max(air.r, air.g), air.b)) + 1e-9;
			}

			float3 fog_reference_transmittance(float3 origin, float3 dir, float dist, float majorant) {
				float3 transmittance = float3(1.0);
				float t = 0.0;

				for (int i = 0; i < 4096; i++) {
					t -= log(1.0 - fog_random()) / majorant;

					if (t >= dist) break;

					float3 extinction;
					float3 fog_s;
					float3 mie_s;
					float3 rayleigh_s;
					fog_reference_medium(origin + dir * t, extinction, fog_s, mie_s, rayleigh_s);
					transmittance *= max(1.0 - extinction / majorant, float3(0.0));

					if (max(max(transmittance.r, transmittance.g), transmittance.b) < 1e-4) return float3(0.0);
				}

				return transmittance;
			}

			float3 fog_reference_phase(float mu, float3 fog_s, float3 mie_s, float3 rayleigh_s) {
				return fog_s * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) + mie_s * mie_phase(mu) + rayleigh_s * phase_rayleigh(mu);
			}

			float3 fog_reference_sample_hg(float3 forward, float g) {
				float u = fog_random();
				float cos_theta;

				if (abs(g) < 1e-3) {
					cos_theta = 1.0 - 2.0 * u;
				} else {
					float square = (1.0 - g * g) / (1.0 - g + 2.0 * g * u);
					cos_theta = (1.0 + g * g - square * square) / (2.0 * g);
				}

				float sin_theta = sqrt(max(1.0 - cos_theta * cos_theta, 0.0));
				float phi = 6.28318530718 * fog_random();
				float3 t = normalize(abs(forward.y) < 0.99 ? cross(forward, float3(0.0, 1.0, 0.0)) : cross(forward, float3(1.0, 0.0, 0.0)));
				float3 b = cross(forward, t);
				return normalize(t * (sin_theta * cos(phi)) + b * (sin_theta * sin(phi)) + forward * cos_theta);
			}

			float3 fog_reference_light(float3 x, float3 dir, float3 fog_s, float3 mie_s, float3 rayleigh_s, float majorant) {
				float scatter = luminance(fog_s + mie_s + rayleigh_s);
				float local_sum = 0.0;
				uint local_pick = FROXEL_LIGHTS_EMPTY;
				float local_weight = 0.0;
				int light_cell = light_grid_cell(x);

				for (int word = 0; word < light_grid_words(froxel_lights_data.light_count); word++) {
					uint bits = light_grid_word(light_cell, word, froxel_lights_data.light_count);

					while (bits != 0u) {
						int i = word * 32 + firstbitlow(bits);
						bits &= bits - 1u;
						float3 radiance;
						float3 L;
						float dist;
						float3 shadow_target;

						if (!fog_light(fog_sample(0.0, uint(i), float2(0.5)), x, radiance, L, dist, shadow_target)) continue;

						float w = luminance(radiance * fog_reference_phase(dot(dir, L), fog_s, mie_s, rayleigh_s));

						if (!(w > 0.0)) continue;

						local_sum += w;

						if (fog_random() * local_sum < w) {
							local_pick = uint(i);
							local_weight = w;
						}
					}
				}

				float emitter_estimate = froxel_lights_data.emitter_count > 0 ? emitter_bound(x, float3(0.0), FROXEL_LIGHTS_EMITTER_RADIUS) * scatter / (4.0 * PI) : 0.0;

				if (!(emitter_estimate + local_sum > 0.0)) return float3(0.0);

				float emitter_share = emitter_estimate / (emitter_estimate + local_sum);
				fog_sample s;
				s.t = 0.0;
				s.uv = float2(fog_random(), fog_random());
				float pdf;

				if (fog_random() < emitter_share) {
					float tree_pdf;
					int e = emitter_tree_pick(fog_random(), fog_rng, fog_random() < 0.5, x, float3(0.0), FROXEL_LIGHTS_EMITTER_RADIUS, tree_pdf);

					if (e < 0 || !(tree_pdf > 0.0)) return float3(0.0);

					if (s.uv.x + s.uv.y > 1.0) s.uv = 1.0 - s.uv;

					s.code = uint(e) | FROXEL_LIGHTS_EMITTER;
					scene_triangle tri = scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED);
					pdf = emitter_share * tree_pdf / max(0.5 * length(cross(tri.e1, tri.e2)), 1e-12);
				} else {
					if (local_pick == FROXEL_LIGHTS_EMPTY) return float3(0.0);

					s.code = local_pick;
					pdf = (1.0 - emitter_share) * local_weight / local_sum;
				}

				float3 radiance;
				float3 L;
				float dist;
				float3 shadow_target;

				if (!fog_light(s, x, radiance, L, dist, shadow_target)) return float3(0.0);

				float3 to_target = shadow_target - x;
				float target_dist = length(to_target);

				if (target_dist > 1e-4 && !scene_hit_visible(x, to_target / target_dist, max(target_dist - max(0.01, target_dist * 0.002), 0.0))) return float3(0.0);

				return radiance * fog_reference_phase(dot(dir, L), fog_s, mie_s, rayleigh_s) * fog_reference_transmittance(x, L, dist, majorant) / pdf;
			}

			float3 fog_reference_path(float3 camera_origin, float3 camera_dir, float t_max, float majorant) {
				float3 radiance = float3(0.0);
				float3 throughput = float3(1.0);
				float3 origin = camera_origin;
				float3 dir = camera_dir;
				float segment = t_max;

				for (int bounce = 0; bounce < media_reference_data.bounces; bounce++) {
					float t = 0.0;
					bool collided = false;
					float3 x;
					float3 fog_s;
					float3 mie_s;
					float3 rayleigh_s;

					for (int i = 0; i < 4096; i++) {
						t -= log(1.0 - fog_random()) / majorant;

						if (t >= segment) break;

						x = origin + dir * t;
						float3 extinction;
						fog_reference_medium(x, extinction, fog_s, mie_s, rayleigh_s);
						float real = clamp(max(max(extinction.r, extinction.g), extinction.b) / majorant, 0.0, 1.0);

						if (fog_random() < real) {
							throughput /= majorant * real;
							collided = true;
							break;
						}

						throughput *= max(float3(majorant) - extinction, float3(0.0)) / (majorant * (1.0 - real));
					}

					if (!collided) break;

					radiance += throughput * fog_reference_light(x, dir, fog_s, mie_s, rayleigh_s, majorant);
					float fog_w = luminance(fog_s);
					float mie_w = luminance(mie_s);
					float rayleigh_w = luminance(rayleigh_s);
					float total = fog_w + mie_w + rayleigh_w;

					if (!(total > 0.0)) break;

					float pick = fog_random() * total;
					float3 next = pick < fog_w ? fog_reference_sample_hg(dir, GROUND_FOG_MIE_G) : (pick < fog_w + mie_w ? fog_reference_sample_hg(dir, MIE_G) : fog_reference_sample_hg(dir, 0.0));
					float mu = dot(dir, next);
					float pdf = (fog_w * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) + mie_w * phase_henyey_greenstein(mu, MIE_G) + rayleigh_w / (4.0 * PI)) / total;

					if (!(pdf > 0.0)) break;

					throughput *= fog_reference_phase(mu, fog_s, mie_s, rayleigh_s) / pdf;

					if (bounce >= 3) {
						float survive = clamp(max(max(throughput.r, throughput.g), throughput.b), 0.05, 0.95);

						if (fog_random() >= survive) break;

						throughput /= survive;
					}

					origin = x;
					dir = next;
					segment = scene_hit_distance(origin, dir, MEDIA_REFERENCE_FAR);
				}

				return radiance;
			}

			void main() {
				int2 pos = int2(gl_GlobalInvocationID.xy);

				if (any((pos >= int2(media_reference_data.size)))) return;

				float2 uv = (float2(pos) + 0.5) / media_reference_data.size;
				float3 view_dir = get_view_dir(uv);
				float3 origin = froxel_lights_data.camera_position.xyz;
				float3 dir = normalize(mat3(froxel_lights_data.inv_view) * view_dir);
				int2 depth_size = textureSize(TEXTURE(media_reference_data.depth_tex), 0);
				float depth = gbuffer_depth(clamp(int2(uv * float2(depth_size)), int2(0), depth_size - 1));
				float t_max = depth > 0.0 ? min(get_view_depth(uv, depth) * length(view_dir), MEDIA_REFERENCE_FAR) : MEDIA_REFERENCE_FAR;
				float majorant = fog_reference_majorant(origin);
				float3 sum = float3(0.0);

				for (int k = 0; k < media_reference_data.samples; k++) {
					uint3 h = pcg3d(uint3(uint2(pos), uint(media_reference_data.count + k) * 7919u + 13u));
					fog_rng = h.x ^ h.y ^ h.z;
					sum += fog_reference_path(origin, dir, t_max, majorant);
				}

				if (any(isnan(sum)) || any(isinf(sum))) sum = float3(0.0);

				float4 mean = media_reference_data.count > 0 ? imageLoad(accum, pos) : float4(0.0);
				float count = mean.a + float(media_reference_data.samples);
				mean = float4(mean.rgb + (sum - mean.rgb * float(media_reference_data.samples)) / count, count);
				imageStore(accum, pos, mean);
				imageStore(out_color, pos, float4(min(mean.rgb * get_pre_exposure(), float3(65000.0)), t_max));
			}
		]],
}

-- for the fog composite: the reference's light at a pixel, upsampled by its depth, or nothing unless it is shown
function media_reference.GetCompositeGLSL(block)
	return (
		(
			[[
		float3 media_reference_inscatter(float2 uv, float hit_distance) {
			if (@B.media_reference_tex < 0) return float3(0.0);

			float target = hit_distance < 0.0 ? @FAR : min(hit_distance, @FAR);
			float2 size = float2(textureSize(TEXTURE(@B.media_reference_tex), 0));
			float2 p = uv * size - 0.5;
			float2 base = floor(p);
			float2 f = p - base;
			float3 sum = float3(0.0);
			float total = 0.0;

			for (int i = 0; i < 4; i++) {
				float2 corner = float2(i & 1, i >> 1);
				float4 v = texelFetch(TEXTURE(@B.media_reference_tex), int2(clamp(base + corner, float2(0.0), size - 1.0)), 0);
				float2 w2 = lerp(1.0 - f, f, corner);
				float w = w2.x * w2.y * exp(-abs(v.a - target) / max(0.05 * target, 0.05)) + 1e-6;
				sum += v.rgb * w;
				total += w;
			}

			return sum / total;
		}
	]]
		):gsub("@B", block):gsub("@FAR", string.format("%.1f", media_reference.FAR))
	)
end

function media_reference.WriteCompositeBlock(self, block, key)
	block[key] = media_reference.IsShown() and
		state.color and
		self:GetTextureIndex(state.color) or
		-1
end

return media_reference
