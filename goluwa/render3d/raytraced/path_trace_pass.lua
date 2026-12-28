local render3d = import("goluwa/render3d/render3d.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local light_occlusion = import("goluwa/render3d/lighting/light_occlusion.lua")
local light_grid = import("goluwa/render3d/lighting/light_grid.lua")
local surface_lighting = import("goluwa/render3d/lighting/surface_lighting.lua")
local surface_features = import("goluwa/render3d/gbuffer/surface_features.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local optical_rays = import("goluwa/render3d/raytraced/optical_rays.lua")
local path_trace = import("goluwa/render3d/raytraced/path_trace.lua")
local caustics = import("goluwa/render3d/raytraced/caustics.lua")

if not optical_rays.RAY_QUERY then
	return RenderPass.RegisterPass{
		Name = "path_trace",
		Optional = true,
		Requires = {"lighting"},
		After = {"lighting"},
		Pipelines = {},
	}
end

local BINDING_LIGHT_GRID = 5
local BINDING_PHOTONS = 10
local PHOTON_LOCAL_SIZE = {x = 64, y = 1, z = 1}
local PHOTON_ROW = 65536
local SCENE_BINDINGS = {scene = 6, hit = 30, materials = 8}
local VIEW_INDEX = {}

for i, name in ipairs(path_trace.VIEWS) do
	VIEW_INDEX[name] = i - 1
end

local function lighting_attachment(index)
	return render3d.pipelines.lighting:GetFramebuffer(1):GetAttachment(index)
end

local SUN_ONE_MINUS_COS = 2 * math.sin(atmosphere.SUN_ANGULAR_RADIUS / 2) ^ 2
local GLSL = render3d.GetEmissiveGLSL() .. glsl_common.GetHashGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. [[
			static float2 in_uv;
			static int2 in_pixel;
			static float in_view_depth;

			]] .. gbuffer_layout.GetDecodeGLSL("lighting_data") .. surface_weather.GetRainSurfaceGLSL("lighting_data") .. optical_rays.GetGLSL() .. surface_lighting.GetGLSL("lighting_data", true) .. ray_materials.GetMaterialGLSL() .. ray_materials.GetAlphaTestGLSL() .. surface_features.GetDecodeFunctionGLSL() .. [[

			]] .. screen_reconstruct.GetWorldPosGLSL("lighting_data") .. [[

			]] .. screen_reconstruct.GetWorldPosFromUVGLSL("lighting_data", {function_name = "get_world_pos_at"}) .. [[

			]] .. screen_reconstruct.GetGeometricNormalGLSL("lighting_data") .. caustics.GetGLSL("lighting_data") .. [[

			#define PT_PI 3.14159265359
			#define PT_MASK ]] .. string.format("0x%02X", scene_instances.MASK_SURFACES) .. [[

			#define PT_SUN_ONE_MINUS_COS ]] .. string.format("%.9e", SUN_ONE_MINUS_COS) .. [[

			#define PT_SUN_SOLID_ANGLE (2.0 * PT_PI * PT_SUN_ONE_MINUS_COS)

			static uint pt_rng;

			float pt_random() {
				pt_rng = pt_rng * 747796405u + 2891336453u;
				uint word = ((pt_rng >> ((pt_rng >> 28u) + 4u)) ^ pt_rng) * 277803737u;
				return float(((word >> 22u) ^ word) >> 8u) / 16777216.0;
			}

			void pt_basis(float3 n, out float3 t, out float3 b) {
				float s = n.z >= 0.0 ? 1.0 : -1.0;
				float a = -1.0 / (s + n.z);
				float c = n.x * n.y * a;
				t = float3(1.0 + s * n.x * n.x * a, s * c, -s * n.x);
				b = float3(c, s + n.y * n.y * a, -n.y);
			}

			#define PT_PROCEED(query) \
				while (query.Proceed()) { \
					uint candidate = uint(int(query.CandidateInstanceID())); \
					ray_material candidate_material = ray_materials[scene_instance_material(candidate)]; \
					if ((lighting_data.pt_caustics != 0 && candidate_material.caustic != 0) || (candidate_material.transparent == 0 && ray_alpha_passes(candidate, scene_query_primitive(query, false), query.CandidateTriangleBarycentrics()))) query.CommitNonOpaqueTriangleHit(); \
				}

			bool pt_trace(float3 origin, float3 dir, out float t, out uint instance, out uint primitive, out float2 barycentrics) {
				RayQuery<RAY_FLAG_NONE> query;
				query.TraceRayInline(scene_tlas, RAY_FLAG_NONE, PT_MASK, ray_desc(origin, 0.0, dir, lighting_data.hit_max_distance));

				PT_PROCEED(query)

				if (query.CommittedStatus() == COMMITTED_NOTHING) return false;

				t = query.CommittedRayT();
				instance = uint(int(query.CommittedInstanceID()));
				primitive = scene_query_primitive(query, true);
				barycentrics = query.CommittedTriangleBarycentrics();
				return true;
			}

			float3 pt_offset(float3 P, float3 Ng) {
				float3 magnitude = abs(P);
				return P + Ng * (0.0005 * lighting_data.view_scale + 4e-6 * max(max(magnitude.x, magnitude.y), magnitude.z));
			}

			struct pt_vertex {
				float3 P;
				float3 N;
				float3 Ng;
				float3 V;
				float3 albedo;
				float3 F0;
				float alpha;
				float perceptual_roughness;
				float diffuse_roughness;
				float metallic;
				float dielectric_f0;
				float NoV;
				float3 energy_compensation;
				float3 diffuse_view;
				float2 average_env_brdf;
				float specular_chance;
				float3 P_back;
				float transmission;
				float3 transmission_color;
				float transmission_scattering;
				float sheen;
				float sheen_roughness;
				float transmission_chance;
				float3 medium_extinction;
				// a point in the air where the path scattered: no surface, the phase functions of the fog droplets, the haze and the air in place of a bsdf
				bool fog;
				float3 fog_s;
				float3 mie_s;
				float3 rayleigh_s;
			};

			// how far a ray that hits nothing is followed through the fog
			static const float PT_FOG_FAR = 50000.0;

			// the air and the ground fog as the froxel fog has them, per meter
			void pt_fog_medium(float3 x, out float3 extinction, out float3 fog_s, out float3 mie_s, out float3 rayleigh_s) {
				float3 point = get_atmosphere_camera_origin(x);
				float per_meter = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
				float density_m = mie_density(point);
				float density_r = rayleigh_density(point);
				fog_s = get_ground_fog_lit_scatter(point, float3(per_meter));
				mie_s = MIE_BETA * density_m * per_meter;
				rayleigh_s = RAYLEIGH_BETA * density_r * per_meter;
				extinction = ground_fog_extinction(point) * per_meter * GROUND_FOG_TINT + (MIE_BETA_EXT * density_m + RAYLEIGH_BETA * density_r) * per_meter;
			}

			// bounds on the extinction for the collision sampling: x under the fog's top and in the rain, y in the air above. the air only thins with height, so the ground's bounds it
			float2 pt_fog_majorants(float3 camera) {
				float per_meter = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
				float3 ground = get_atmosphere_camera_origin(float3(camera.x, min(camera.y, 0.0) - 50.0, camera.z));
				float3 tint = GROUND_FOG_TINT;
				float fog = (ATMOSPHERE_GROUND_FOG_EXTINCTION * (1.0 + GROUND_FOG_NOISE_DENSITY) + ATMOSPHERE_PRECIPITATION_EXTINCTION) * per_meter * max(max(tint.r, tint.g), tint.b);
				float3 air_rgb = (MIE_BETA_EXT * mie_density(ground) + RAYLEIGH_BETA * rayleigh_density(ground)) * per_meter;
				float air = 1.05 * max(max(air_rgb.r, air_rgb.g), air_rgb.b) + 1e-9;
				return float2(1.05 * fog + air, air);
			}

			// where along the ray the fog's bound gives way to the air's or back: the fog layer ends at its top (its noise lifts it by up to GROUND_FOG_NOISE_HEIGHT scale heights), rain has no top here. the height is taken to rise evenly along the ray, which is under the real one over a curved ground, so the fog's bound is kept for longer than needed and never shorter
			float pt_fog_boundary(float3 origin, float3 dir, float t, out bool inside) {
				inside = true;

				if (ATMOSPHERE_PRECIPITATION_EXTINCTION > 0.0 || GROUND_FOG_ENABLED < 0.5) {
					inside = GROUND_FOG_ENABLED >= 0.5 || ATMOSPHERE_PRECIPITATION_EXTINCTION > 0.0;
					return 1e30;
				}

				float per_meter = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
				float top = GROUND_FOG_TOP_HEIGHT + GROUND_FOG_NOISE_HEIGHT * GROUND_FOG_SCALE_HEIGHT;
				float altitude = length(get_atmosphere_camera_origin(origin)) - PLANET_RADIUS + dir.y * t * per_meter;
				inside = altitude < top;
				float rise = dir.y * per_meter;

				if (inside ? rise <= 0.0 : rise >= 0.0) return 1e30;

				return t + max((top - altitude) / rise, 1e-3);
			}

			// the distance to where the path scatters in the air before reach, by delta tracking: steps drawn against the bound, each a real collision by the share the real extinction has of it. the colours are carried in the throughput. a ray on its way to the sky stops once it is over the fog for good: the sky it then takes already has the air's light in it
			bool pt_fog_collide(float3 origin, float3 dir, float reach, bool to_sky, inout float3 throughput, out float t, out float3 fog_s, out float3 mie_s, out float3 rayleigh_s) {
				float2 majorants = pt_fog_majorants(origin);
				t = 0.0;
				fog_s = float3(0.0);
				mie_s = float3(0.0);
				rayleigh_s = float3(0.0);
				bool inside;
				float boundary = pt_fog_boundary(origin, dir, 0.0, inside);

				for (int i = 0; i < 4096; i++) {
					if (to_sky && !inside && boundary >= 1e30) return false;

					float majorant = inside ? majorants.x : majorants.y;
					float step = -log(1.0 - pt_random()) / majorant;

					if (t + step >= boundary && boundary < reach) {
						t = boundary;
						boundary = pt_fog_boundary(origin, dir, t, inside);
						continue;
					}

					t += step;

					if (t >= reach) return false;

					float3 extinction;
					pt_fog_medium(origin + dir * t, extinction, fog_s, mie_s, rayleigh_s);
					float real = clamp(max(max(extinction.r, extinction.g), extinction.b) / majorant, 0.0, 1.0);

					if (pt_random() < real) {
						throughput /= majorant * real;
						return true;
					}

					throughput *= max(float3(majorant) - extinction, float3(0.0)) / (majorant * (1.0 - real));
				}

				return false;
			}

			// how much of a light's ray the air lets through, by ratio tracking against the same bounds
			float3 pt_fog_transmittance(float3 origin, float3 dir, float dist) {
				float2 majorants = pt_fog_majorants(origin);
				float3 transmittance = float3(1.0);
				float t = 0.0;
				bool inside;
				float boundary = pt_fog_boundary(origin, dir, 0.0, inside);

				for (int i = 0; i < 4096; i++) {
					float majorant = inside ? majorants.x : majorants.y;
					float step = -log(1.0 - pt_random()) / majorant;

					if (t + step >= boundary && boundary < dist) {
						t = boundary;
						boundary = pt_fog_boundary(origin, dir, t, inside);
						continue;
					}

					t += step;

					if (t >= dist) break;

					float3 extinction;
					float3 fog_s;
					float3 mie_s;
					float3 rayleigh_s;
					pt_fog_medium(origin + dir * t, extinction, fog_s, mie_s, rayleigh_s);
					transmittance *= max(1.0 - extinction / majorant, float3(0.0));

					if (max(max(transmittance.r, transmittance.g), transmittance.b) < 1e-4) return float3(0.0);
				}

				return transmittance;
			}

			pt_vertex pt_fog_vertex(float3 P, float3 dir, float3 fog_s, float3 mie_s, float3 rayleigh_s) {
				pt_vertex v;
				v.P = P;
				v.P_back = P;
				v.N = -dir;
				v.Ng = -dir;
				v.V = -dir;
				v.albedo = float3(0.0);
				v.F0 = float3(0.0);
				v.alpha = 1.0;
				v.perceptual_roughness = 1.0;
				v.diffuse_roughness = 0.0;
				v.metallic = 0.0;
				v.dielectric_f0 = 0.0;
				v.NoV = 1.0;
				v.energy_compensation = float3(1.0);
				v.diffuse_view = float3(0.0);
				v.average_env_brdf = float2(0.0);
				v.specular_chance = 0.0;
				v.transmission = 0.0;
				v.transmission_color = float3(0.0);
				v.transmission_scattering = 0.0;
				v.sheen = 0.0;
				v.sheen_roughness = 1.0;
				v.transmission_chance = 0.0;
				v.medium_extinction = float3(0.0);
				v.fog = true;
				v.fog_s = fog_s;
				v.mie_s = mie_s;
				v.rayleigh_s = rayleigh_s;
				return v;
			}

			float3 pt_sample_hg(float3 forward, float g) {
				float u = pt_random();
				float cos_theta;

				if (abs(g) < 1e-3) {
					cos_theta = 1.0 - 2.0 * u;
				} else {
					float square = (1.0 - g * g) / (1.0 - g + 2.0 * g * u);
					cos_theta = (1.0 + g * g - square * square) / (2.0 * g);
				}

				float sin_theta = sqrt(max(1.0 - cos_theta * cos_theta, 0.0));
				float phi = 2.0 * PT_PI * pt_random();
				float3 T = normalize(abs(forward.y) < 0.99 ? cross(forward, float3(0.0, 1.0, 0.0)) : cross(forward, float3(1.0, 0.0, 0.0)));
				float3 B = cross(forward, T);
				return normalize(T * (sin_theta * cos(phi)) + B * (sin_theta * sin(phi)) + forward * cos_theta);
			}

			// the cosine a surface takes its light by, none for a point in the air
			float pt_cos(pt_vertex v, float3 L) {
				return v.fog ? 1.0 : abs(dot(v.N, L));
			}

			void pt_prepare(inout pt_vertex v) {
				v.N = bend_normal_to_view(v.N, v.V);
				v.alpha = max(v.alpha, 0.0015);
				v.NoV = max(dot(v.N, v.V), 0.001);
				float4 brdf_lut = TEXTURE(lighting_data.brdf_lut_tex).SampleLevel(float2(v.NoV, v.perceptual_roughness), 0.0);
				float2 env_brdf = brdf_lut.rg;
				v.energy_compensation = GGXEnergyCompensation(v.F0, env_brdf);
				float3 specular_albedo = (v.F0 * env_brdf.x + F90(v.F0) * env_brdf.y) * v.energy_compensation;
				v.diffuse_view = max(1.0 - specular_albedo, float3(0.0)) * (1.0 - v.metallic);
				v.average_env_brdf = brdf_lut.ba;
				float specular = luminance(specular_albedo);
				float diffuse = luminance(v.albedo * v.diffuse_view) + (v.sheen > 0.0 ? v.sheen * get_sheen_albedo(v.NoV, v.sheen_roughness) : 0.0);
				float transmitted = v.transmission * luminance(v.transmission_color * v.albedo) * (1.0 - v.metallic);
				v.specular_chance = diffuse + transmitted <= 0.0 ? 1.0 : clamp(specular / max(specular + diffuse + transmitted, 1e-6), 0.1, 0.9);
				v.transmission_chance = v.transmission > 0.0 ? clamp(transmitted / max(transmitted + diffuse, 1e-6), 0.1, 0.9) : 0.0;
			}

			float3 pt_origin(pt_vertex v, float3 L) {
				if (v.fog) return v.P;

				return dot(L, v.Ng) < 0.0 ? v.P_back : pt_offset(v.P, v.Ng);
			}

			// light carried through a medium body leaves at its far side, the same exit the lighting takes
			bool pt_leave(pt_vertex v, float3 L, out float3 origin, out float3 tint) {
				tint = float3(1.0);
				origin = pt_origin(v, L);

				if (v.fog || dot(L, v.Ng) >= 0.0 || all(v.medium_extinction == float3(0.0))) return true;

				bool walled;
				float path = get_medium_exit(v.P_back, L, walled);

				if (walled) return false;

				origin = v.P + L * (path + 0.02);
				tint = optical_transmittance(v.medium_extinction, path);
				return true;
			}

			float3 pt_bsdf(pt_vertex v, float3 L, out float pdf) {
				pdf = 0.0;

				if (v.fog) {
					float mu = dot(-v.V, L);
					float fog_w = luminance(v.fog_s);
					float mie_w = luminance(v.mie_s);
					float rayleigh_w = luminance(v.rayleigh_s);
					pdf = (fog_w * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) + mie_w * phase_henyey_greenstein(mu, MIE_G) + rayleigh_w / (4.0 * PT_PI)) / max(fog_w + mie_w + rayleigh_w, 1e-30);
					return v.fog_s * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) + v.mie_s * mie_phase(mu) + v.rayleigh_s * phase_rayleigh(mu);
				}

				float NoL = dot(v.N, L);
				float NgoL = dot(v.Ng, L);

				if (NoL < 0.0 && NgoL < 0.0 && v.transmission > 0.0) {
					pdf = (1.0 - v.specular_chance) * v.transmission_chance * -NoL / PT_PI;
					return v.transmission * v.transmission_color * v.albedo * (1.0 - v.metallic) * transmission_phase(v.V, L, -NoL, v.transmission_scattering);
				}

				if (NoL <= 0.0 || NgoL <= 0.0) return float3(0.0);

				float3 H = normalize(v.V + L);
				float NoH = saturate(dot(v.N, H));
				float LoH = saturate(dot(L, H));
				float D = D_GGXAlpha(v.alpha, NoH);
				float a2 = v.alpha * v.alpha;
				float G1 = 2.0 * v.NoV / (v.NoV + sqrt(a2 + (1.0 - a2) * v.NoV * v.NoV));
				pdf = v.specular_chance * G1 * D / (4.0 * v.NoV) + (1.0 - v.specular_chance) * (1.0 - v.transmission_chance) * NoL / PT_PI;
				float3 Fr = D * V_SmithGGXCorrelated(v.alpha, v.NoV, NoL) * F_Surface(v.F0, v.dielectric_f0, v.metallic, LoH) * v.energy_compensation;
				float3 Fd = Fd_EON(v.albedo, v.diffuse_roughness, NoL, v.NoV, dot(L, v.V)) * v.diffuse_view * GGXDiffuseCoupling(v.F0, TEXTURE(lighting_data.brdf_lut_tex).SampleLevel(float2(NoL, v.perceptual_roughness), 0.0).rg, v.average_env_brdf);

				if (v.sheen <= 0.0) return Fr + Fd;

				float3 sheen_color = v.sheen * v.albedo / max(max(v.albedo.r, max(v.albedo.g, v.albedo.b)), 0.001);
				float below = 1.0 - v.sheen * max(get_sheen_albedo(v.NoV, v.sheen_roughness), get_sheen_albedo(NoL, v.sheen_roughness));
				return (Fr + Fd) * max(below, 0.0) + D_Charlie(v.sheen_roughness, NoH) * V_Neubelt(v.NoV, NoL) * sheen_color;
			}

			float3 pt_sample_direction(pt_vertex v) {
				if (v.fog) {
					float fog_w = luminance(v.fog_s);
					float mie_w = luminance(v.mie_s);
					float pick = pt_random() * (fog_w + mie_w + luminance(v.rayleigh_s));
					return pt_sample_hg(-v.V, pick < fog_w ? GROUND_FOG_MIE_G : pick < fog_w + mie_w ? MIE_G : 0.0);
				}

				float3 T;
				float3 B;
				pt_basis(v.N, T, B);
				float u = pt_random();
				float2 xi = float2(pt_random(), pt_random());

				if (u < v.specular_chance) {
					float3 H_local = ImportanceSampleGGXVNDF(float3(dot(v.V, T), dot(v.V, B), dot(v.V, v.N)), v.alpha, xi);
					return reflect(-v.V, normalize(T * H_local.x + B * H_local.y + v.N * H_local.z));
				}

				float r = sqrt(xi.x);
				float phi = 2.0 * PT_PI * xi.y;
				float side = (u - v.specular_chance) / (1.0 - v.specular_chance) < v.transmission_chance ? -1.0 : 1.0;
				return normalize(T * (r * cos(phi)) + B * (r * sin(phi)) + v.N * (side * sqrt(max(1.0 - xi.x, 0.0))));
			}

			float pt_power_heuristic(float a, float b) {
				float a2 = a * a;
				return a2 / max(a2 + b * b, 1e-30);
			}

			float3 pt_sun_irradiance(lights_t light, float3 P) {
				float3 axis = -get_light_direction(light);
				return light.color.rgb * light.color.a * get_ground_fog_sun_transmittance(get_atmosphere_camera_origin(P), axis) * get_cloud_shadow(P);
			}

			// for a path that got to the sun through the air by itself: the collision sampling already took the fog's share
			float3 pt_sun_irradiance_reached(lights_t light, float3 P) {
				if (lighting_data.pt_fog == 0) return pt_sun_irradiance(light, P);

				return light.color.rgb * light.color.a * get_cloud_shadow(P);
			}

			struct pt_sun_spread {
				float3 axis;
				float disc_share;
				float cone_one_minus_cos;
			};

			pt_sun_spread pt_get_sun_spread(lights_t light, float3 P) {
				pt_sun_spread spread;
				spread.axis = -get_light_direction(light);
				float cone_radius;
				get_sun_spread(get_sun_droplet_depth(P, spread.axis), spread.disc_share, cone_radius);
				spread.cone_one_minus_cos = 1.0 - cos(cone_radius);
				return spread;
			}

			float pt_sun_pdf(pt_sun_spread spread, float3 dir) {
				float one_minus_cos = 1.0 - dot(dir, spread.axis);
				return (one_minus_cos <= PT_SUN_ONE_MINUS_COS ? spread.disc_share / PT_SUN_SOLID_ANGLE : 0.0) +
					(one_minus_cos <= spread.cone_one_minus_cos ? (1.0 - spread.disc_share) / (2.0 * PT_PI * spread.cone_one_minus_cos) : 0.0);
			}

			float3 pt_sample_cone(float3 axis, float one_minus_cos_max) {
				float3 T;
				float3 B;
				pt_basis(axis, T, B);
				float one_minus_cos = pt_random() * one_minus_cos_max;
				float sin_theta = sqrt(max(one_minus_cos * (2.0 - one_minus_cos), 0.0));
				float phi = 2.0 * PT_PI * pt_random();
				return normalize(T * (sin_theta * cos(phi)) + B * (sin_theta * sin(phi)) + axis * (1.0 - one_minus_cos));
			}

			float pt_light_one_minus_cos(lights_t light, float dist) {
				float radius = light.direction.w;

				if (radius <= 0.0 || dist <= radius) return 0.0;

				float sin2 = radius * radius / (dist * dist);
				return sin2 / (1.0 + sqrt(1.0 - sin2));
			}

			float pt_light_weight(lights_t light, float3 N, float3 axis, float one_minus_cos, float attenuation) {
				float cos_axis = dot(N, axis);
				float cos_cone = 1.0 - one_minus_cos;
				float reach = cos_axis >= cos_cone ? 1.0 : cos_axis * cos_cone + sqrt(max(1.0 - cos_axis * cos_axis, 0.0)) * sqrt(max(one_minus_cos * (2.0 - one_minus_cos), 0.0));
				return luminance(light.color.rgb) * light.color.a * attenuation * max(reach, 0.0);
			}

			float pt_vertex_light_weight(pt_vertex v, lights_t light, float3 axis, float one_minus_cos, float attenuation) {
				if (v.fog) return luminance(light.color.rgb) * light.color.a * attenuation;

				float weight = pt_light_weight(light, v.N, axis, one_minus_cos, attenuation);
				return v.transmission > 0.0 ? max(weight, pt_light_weight(light, -v.N, axis, one_minus_cos, attenuation)) : weight;
			}

			float pt_sphere_distance(float3 origin, float3 dir, float3 center, float radius) {
				float3 to_center = center - origin;
				float along = dot(to_center, dir);
				return along - sqrt(max(along * along - dot(to_center, to_center) + radius * radius, 0.0));
			}

			float3 pt_direct(pt_vertex v, out float light_total) {
				float3 radiance = float3(0.0);
				light_total = 0.0;
				int picked = -1;
				float picked_weight = 0.0;
				float3 picked_axis = float3(0.0);
				float picked_attenuation = 0.0;
				float picked_one_minus_cos = 0.0;
				float u = pt_random();

				for (int i = 0; i < lighting_data.light_count; i++) {
					lights_t light = scene_light(lighting_data.lights, i);
					int type = get_light_type(light);

					if (type == 0) {
						pt_sun_spread spread = pt_get_sun_spread(light, v.P);
						float3 L = pt_sample_cone(spread.axis, pt_random() < spread.disc_share ? PT_SUN_ONE_MINUS_COS : spread.cone_one_minus_cos);
						float sun_pdf = pt_sun_pdf(spread, L);
						float bsdf_pdf;
						float3 f = pt_bsdf(v, L, bsdf_pdf);

						if (bsdf_pdf <= 0.0) continue;

						float3 contribution = f * pt_cos(v, L) * pt_sun_irradiance(light, v.P);
						float3 origin;
						float3 tint;

						if (max(max(contribution.r, contribution.g), contribution.b) <= 0.0 || !pt_leave(v, L, origin, tint) || !ray_shadow_visible(origin, L, lighting_data.hit_max_distance, 0u, false)) continue;

						contribution *= tint;

						if (lighting_data.light_transmittance != 0) contribution *= get_light_transmittance(origin, L, OPTICAL_SUN_DISTANCE, 0.0, false, lighting_data.pt_caustics != 0);

						radiance += contribution * pt_power_heuristic(sun_pdf, bsdf_pdf);
						continue;
					}

					float3 axis;
					float attenuation;

					if (!get_light_vector_and_attenuation(light, v.P, axis, attenuation)) continue;

					float one_minus_cos = type == 2 ? 0.0 : pt_light_one_minus_cos(light, distance(light.position.xyz, v.P));
					float weight = pt_vertex_light_weight(v, light, axis, one_minus_cos, attenuation);

					if (weight <= 0.0) continue;

					light_total += weight;
					float p = weight / light_total;

					if (u < p) {
						u /= p;
						picked = i;
						picked_weight = weight;
						picked_axis = axis;
						picked_attenuation = attenuation;
						picked_one_minus_cos = one_minus_cos;
					} else {
						u = (u - p) / (1.0 - p);
					}
				}

				if (picked < 0) return radiance;

				lights_t light = scene_light(lighting_data.lights, picked);
				float3 L = picked_one_minus_cos > 0.0 ? pt_sample_cone(picked_axis, picked_one_minus_cos) : picked_axis;
				float bsdf_pdf;
				float3 f = pt_bsdf(v, L, bsdf_pdf);

				if (bsdf_pdf <= 0.0) return radiance;

				float pick = picked_weight / light_total;
				float3 contribution = f * pt_cos(v, L) * light.color.rgb * light.color.a * picked_attenuation / pick;
				float3 origin;
				float3 tint;

				if (!pt_leave(v, L, origin, tint)) return radiance;

				contribution *= tint;
				float dist;

				if (get_light_type(light) == 2) {
					dist = light.params.x;
				} else if (picked_one_minus_cos > 0.0) {
					dist = pt_sphere_distance(origin, L, light.position.xyz, light.direction.w) - 0.05 * lighting_data.view_scale;
					contribution *= pt_power_heuristic(pick / (2.0 * PT_PI * picked_one_minus_cos), bsdf_pdf);
				} else {
					dist = dot(light.position.xyz - origin, L) - 0.05 * lighting_data.view_scale;
				}

				if (dist <= 0.0 || !ray_shadow_visible(origin, L, dist, ]] .. string.format("0x%02Xu", scene_instances.MASK_LIGHT_BODY) .. [[, false)) return radiance;

				if (lighting_data.light_transmittance != 0) contribution *= get_light_transmittance(origin, L, dist, 0.0, true, lighting_data.pt_caustics != 0);

				if (lighting_data.pt_fog != 0) contribution *= pt_fog_transmittance(origin, L, dist);

				return radiance + contribution;
			}

			float3 pt_light_hit(pt_vertex v, float3 origin, float3 dir, float bsdf_pdf, float scene_distance, float light_total) {
				float3 radiance = float3(0.0);

				for (int i = 0; i < lighting_data.light_count; i++) {
					lights_t light = scene_light(lighting_data.lights, i);
					int type = get_light_type(light);

					if (type != 1 && type != 3) continue;

					float3 axis;
					float attenuation;

					if (!get_light_vector_and_attenuation(light, v.P, axis, attenuation)) continue;

					float one_minus_cos = pt_light_one_minus_cos(light, distance(light.position.xyz, v.P));

					if (one_minus_cos <= 0.0 || 1.0 - dot(dir, axis) > one_minus_cos) continue;

					float dist = pt_sphere_distance(origin, dir, light.position.xyz, light.direction.w);

					if (dist <= 0.0 || dist > scene_distance) continue;

					float solid_angle = 2.0 * PT_PI * one_minus_cos;
					float pick = light_total > 0.0 ? pt_vertex_light_weight(v, light, axis, one_minus_cos, attenuation) / light_total : 0.0;
					float3 contribution = light.color.rgb * light.color.a * attenuation / solid_angle * pt_power_heuristic(bsdf_pdf, pick / solid_angle);

					if (lighting_data.optical_tint != 0) contribution *= get_optical_tint(origin, dir, dist, false);

					radiance += contribution;
				}

				return radiance;
			}

			float3 pt_light_hit_bent(float3 origin, float3 dir, float scene_distance, bool primary, float3 primary_P) {
				float3 radiance = float3(0.0);

				for (int i = 0; i < lighting_data.light_count; i++) {
					lights_t light = scene_light(lighting_data.lights, i);
					int type = get_light_type(light);

					if (type != 1 && type != 3) continue;

					float3 axis;
					float attenuation;

					if (!get_light_vector_and_attenuation(light, origin, axis, attenuation)) continue;

					float one_minus_cos = pt_light_one_minus_cos(light, distance(light.position.xyz, origin));

					if (one_minus_cos <= 0.0 || 1.0 - dot(dir, axis) > one_minus_cos) continue;

					float dist = pt_sphere_distance(origin, dir, light.position.xyz, light.direction.w);

					if (dist <= 0.0 || dist > scene_distance) continue;

					if (primary && caustic_covered(i, light.position.xyz, primary_P)) continue;

					float3 contribution = light.color.rgb * light.color.a * attenuation / (2.0 * PT_PI * one_minus_cos);

					if (lighting_data.optical_tint != 0) contribution *= get_optical_tint(origin, dir, dist, false);

					radiance += contribution;
				}

				return radiance;
			}

			// the sky over the fog, for a path that came up out of it: the environment texture is the sky seen from in the fog, with the fog's own light and loss already in it
			float3 pt_clear_sky(float3 dir) {
				float3 sky_color_output;
				]] .. atmosphere.GetGLSLMainCode(
		"dir",
		"ATMOSPHERE_SKY_SUN_DIRECTION",
		"lighting_data.camera_position.xyz",
		{include_sun_disc = false}
	) .. [[

				if (dir.y < 0.0 && ATMOSPHERE_ENVIRONMENT_TEXTURE_INDEX == -1) sky_color_output = get_ground_radiance(get_atmosphere_camera_origin(lighting_data.camera_position.xyz));

				return sky_color_output;
			}

			float3 pt_sky(float3 dir) {
				if (lighting_data.pt_fog != 0) return pt_clear_sky(dir);

				if (lighting_data.env_tex == -1) return float3(0.0);

				// mip 0 holds the sun disc, which pt_sun_hit adds
				float lod = dot(dir, ATMOSPHERE_SKY_SUN_DIRECTION) > 0.9998 ? 1.0 : 0.0;
				float4 stored = TEXTURE(lighting_data.env_tex).SampleLevel(dir_to_equirect_uv(correct_environment_lookup_dir(dir)), lod);
				return stored.rgb * stored.a;
			}

			float3 pt_sun_hit(float3 dir, float3 P, float bsdf_pdf, bool bent, bool primary) {
				float3 radiance = float3(0.0);

				for (int i = 0; i < lighting_data.light_count; i++) {
					lights_t light = scene_light(lighting_data.lights, i);

					if (get_light_type(light) != 0) continue;

					float sun_pdf = pt_sun_pdf(pt_get_sun_spread(light, P), dir);

					if (sun_pdf <= 0.0) continue;

					// the photons carry the sun through glass and water tops to the first surface
					float weight = bent ? (primary && caustic_covered(i, float3(0.0), P) ? 0.0 : 1.0) : pt_power_heuristic(bsdf_pdf, sun_pdf);
					radiance += pt_sun_irradiance_reached(light, P) * sun_pdf * weight;
				}

				return radiance;
			}

			float3 pt_decode_normal(float4 texel, bool ssbump) {
				if (!ssbump) {
					float2 xy = texel.xy * 2.0 - 1.0;
					return float3(xy, sqrt(max(1.0 - dot(xy, xy), 0.0)));
				}

				float3 w = sqrt(texel.rgb);
				return normalize(w.r * float3(0.81649661, 0.0, 0.57735026) + w.g * float3(-0.40824821, 0.70710677, 0.57735026) + w.b * float3(-0.40824821, -0.70710677, 0.57735026));
			}

			float3 pt_normal_map(ray_material material, uint instance, uint primitive, float2 barycentrics, float3 N, float2 coord, float blend) {
				float4 tangent = scene_hit_smooth_tangent(instance, primitive, barycentrics);

				if (dot(tangent.xyz, tangent.xyz) < 1e-12) return N;

				bool ssbump = material.normal_ssbump != 0;
				float2 bump_coord = float2(dot(material.bump_transform_u.xy, coord) + material.bump_transform_u.z, dot(material.bump_transform_v.xy, coord) + material.bump_transform_v.z);
				float3 n = pt_decode_normal(TEXTURE(material.normal_tex).SampleLevel(bump_coord, 0.0), ssbump);
				n = normalize(float3(n.xy * material.normal_scale, n.z));

				if (material.normal2_tex >= 0 && blend != 0.0) n = normalize(lerp(n, pt_decode_normal(TEXTURE(material.normal2_tex).SampleLevel(coord, 0.0), ssbump), blend));

				n = normalize(float3(n.xy * lighting_data.normal_map_strength, n.z));
				float3 T = normalize(tangent.xyz);
				float3 B = cross(N, T) * tangent.w;
				return normalize(T * n.x + B * n.y + N * n.z);
			}

			float3 pt_terrain_layer_normal(int tex, float3 P, float scale, float3 blend, float3 N) {
				float safe_scale = max(scale, 0.0001);
				float3 n = float3(0.0);

				for (int a = 0; a < 3; a++) {
					float w = a == 0 ? blend.y : (a == 1 ? blend.x : blend.z);

					if (w <= 0.001) continue;

					float3 t = TEXTURE(tex).SampleLevel((a == 0 ? P.xz : (a == 1 ? float2(-P.z, -P.y) : float2(P.x, -P.y))) / safe_scale, 0.0).xyz * 2.0 - 1.0;
					t.xy *= a == 1 ? float2(-1.0) : (a == 2 ? float2(1.0, -1.0) : float2(1.0));
					float3 tn = float3(t.xy + (a == 0 ? N.xz : (a == 1 ? N.zy : N.xy)), abs(t.z) * (a == 0 ? N.y : (a == 1 ? N.x : N.z)));
					n += (a == 0 ? tn.xzy : (a == 1 ? tn.zyx : tn.xyz)) * w;
				}

				return n;
			}

			float3 pt_terrain_normal(ray_material material, float2 coord, float3 P) {
				float3 N = float3(0.0, 1.0, 0.0);

				if (material.normal_tex >= 0) {
					float2 xz = TEXTURE(material.normal_tex).SampleLevel(coord, 0.0).xy * 2.0 - 1.0;
					N = normalize(float3(xz.x, sqrt(max(1.0 - dot(xz, xz), 0.0)), xz.y));
				}

				float4 weights = max(TEXTURE(material.terrain_tex).SampleLevel(coord, 0.0), float4(0.0));
				float4 weights2 = material.terrain_tex2 >= 0 ? max(TEXTURE(material.terrain_tex2).SampleLevel(coord, 0.0), float4(0.0)) : float4(0.0);
				float weight_sum = dot(weights, float4(1.0)) + dot(weights2, float4(1.0));

				if (weight_sum <= 0.0001) return N;

				weights /= weight_sum;
				weights2 /= weight_sum;
				float3 sharp = abs(N);
				sharp = pow(sharp / max(max(sharp.x, sharp.y), max(sharp.z, 0.0001)), float3(max(material.terrain_triplanar_sharpness, 1.0)));
				sharp /= max(sharp.x + sharp.y + sharp.z, 0.0001);
				float3 blend = max(sharp - 0.05, float3(0.0));
				blend /= max(blend.x + blend.y + blend.z, 0.0001);
				float3 n = float3(0.0);
				float normal_weight = 0.0;

				for (int k = 0; k < (material.terrain_tex2 >= 0 ? 8 : 4); k++) {
					int i = k & 3;
					bool second = k >= 4;
					int tex = second ? material.terrain_layer_normal_tex2[i] : material.terrain_layer_normal_tex[i];
					float weight = second ? weights2[i] : weights[i];

					if (tex < 0 || weight <= 0.001) continue;

					n += pt_terrain_layer_normal(tex, P, second ? material.terrain_scales2[i] : material.terrain_scales[i], blend, N) * weight;
					normal_weight += weight;
				}

				return normal_weight > 0.001 ? normalize(lerp(N, normalize(n), normal_weight)) : N;
			}

			bool pt_hit_vertex(float3 dir, uint instance, uint primitive, float2 barycentrics, out pt_vertex v, out float3 emission) {
				scene_triangle tri = scene_hit_tri(instance, primitive);
				ray_material material = ray_materials[tri.material];
				float3 Ng = -tri.normal;
				bool back = dot(dir, Ng) > 0.0;
				emission = float3(0.0);

				if (back && material.double_sided == 0) return false;

				float3 P = tri.v0 + tri.e1 * barycentrics.x + tri.e2 * barycentrics.y;
				scene_uv uv = scene_hit_uv(instance, primitive);
				float3 weights = float3(1.0 - barycentrics.x - barycentrics.y, barycentrics);
				float2 coord = uv.uv0 * weights.x + uv.uv1 * weights.y + uv.uv2 * weights.z;
				float blend = dot(uv.blend, weights);

				if (material.blend_tex >= 0) {
					float2 modulate = TEXTURE(material.blend_tex).SampleLevel(coord, 0.0).rg;
					blend = smoothstep(clamp(modulate.g - modulate.r, 0.0, 1.0), clamp(modulate.g + modulate.r, 0.0, 1.0), blend);
				}

				float3 N = scene_hit_smooth_normal(instance, primitive, barycentrics);
				float3 albedo = ray_material_albedo(material, P);
				float roughness = material.roughness;
				float metallic = material.metallic;

				if (material.terrain_tex >= 0) {
					N = pt_terrain_normal(material, coord, P);
				} else {
					if (material.normal_tex >= 0) N = pt_normal_map(material, instance, primitive, barycentrics, N, coord, blend);

					if (material.albedo_tex >= 0) {
						float3 rgb = TEXTURE(material.albedo_tex).SampleLevel(coord, 0.0).rgb;

						if (material.albedo2_tex >= 0) rgb = lerp(rgb, TEXTURE(material.albedo2_tex).SampleLevel(coord, 0.0).rgb, blend);

						albedo = material.albedo * rgb;
					}

					if (material.roughness_tex >= 0) roughness *= lerp(material.roughness_min, material.roughness_max, TEXTURE(material.roughness_tex).SampleLevel(coord, 0.0)[material.roughness_channel]);

					if (material.metallic_tex >= 0) metallic *= TEXTURE(material.metallic_tex).SampleLevel(coord, 0.0)[material.metallic_channel];
				}

				if (back) {
					Ng = -Ng;
					N = -N;
				}

				if (dot(N, Ng) <= 0.0) N = Ng;

				ProjectedDecalSurface decal_surface;
				decal_surface.albedo = albedo;
				decal_surface.N = N;
				decal_surface.roughness = roughness;
				decal_surface.metallic = metallic;

				if (ray_material_decals(material, P, Ng, 0.0, decal_surface)) {
					albedo = decal_surface.albedo;
					N = decal_surface.N;
					roughness = decal_surface.roughness;
					metallic = decal_surface.metallic;
				}

				emission = ray_hit_emission(tri, albedo, P, instance, primitive, dir) * get_emissive_light_factor(lighting_data.lights, material.emissive_light, -dir, Ng);
				albedo = ray_medium_albedo(material, albedo);
				metallic = clamp(metallic, 0.0, 1.0);
				bool medium_body = ray_material_has_medium(material) && material.medium_transmission > 0.0;
				v.transmission = medium_body ? material.medium_transmission : material.transmission;
				v.medium_extinction = medium_body ? material.medium_extinction : float3(0.0);

				if (material.transmission_tex >= 0) v.transmission *= luminance(TEXTURE(material.transmission_tex).SampleLevel(coord, 0.0).rgb);

				v.transmission = saturate(v.transmission);

				v.transmission_color = material.transmission_color;
				v.transmission_scattering = material.transmission_scattering;
				v.sheen = 0.0;
				v.sheen_roughness = 1.0;
				v.P = P;
				v.P_back = pt_offset(P, -Ng);
				v.N = N;
				v.fog = false;
				v.Ng = Ng;
				v.V = -dir;
				v.albedo = albedo;
				v.metallic = metallic;
				v.dielectric_f0 = 0.04 * material.specular;
				v.diffuse_roughness = material.diffuse_roughness;
				v.F0 = lerp(float3(v.dielectric_f0), albedo, metallic);
				v.alpha = clamp(roughness * roughness, 0.002, 1.0);
				v.perceptual_roughness = sqrt(v.alpha);
				pt_prepare(v);
				return true;
			}

			float3 pt_path(pt_vertex v) {
				float3 radiance = float3(0.0);
				float3 throughput = float3(1.0);
				float wavelength = 0.0;
				bool caustics = lighting_data.pt_caustics != 0;

				int depth = 0;

				for (int bounce = 0; ; bounce++) {
					float light_total;
					radiance += throughput * pt_direct(v, light_total);

					// only the surfaces count as bounces: daylight gets down through thick fog by scattering hundreds of times, and a path cut short there leaves the fog black
					if (v.fog ? bounce >= 4096 : depth >= lighting_data.pt_bounces) break;

					if (!v.fog) depth++;

					float3 L = pt_sample_direction(v);
					float pdf;
					float3 f = pt_bsdf(v, L, pdf);

					if (pdf <= 0.0) break;

					throughput *= f * pt_cos(v, L) / pdf;

					if (bounce >= 2) {
						float survive = clamp(max(max(throughput.r, throughput.g), throughput.b), 0.05, v.fog ? 1.0 : 0.95);

						if (pt_random() >= survive) break;

						throughput /= survive;
					}

					float3 origin;
					float3 tint;

					if (!pt_leave(v, L, origin, tint)) break;

					throughput *= tint;
					float3 dir = L;
					bool through_glass = false;
					bool through_water = false;
					bool surface = false;
					bool in_air = false;
					float t;
					uint instance;
					uint primitive;
					float2 barycentrics;

					for (int event = 0; event <= lighting_data.caustic_bounces; event++) {
						bool hit = pt_trace(origin, dir, t, instance, primitive, barycentrics);
						float reach = hit ? t : lighting_data.hit_max_distance;
						float fog_t;
						float3 fog_s;
						float3 mie_s;
						float3 rayleigh_s;
						bool scattered = lighting_data.pt_fog != 0 && pt_fog_collide(origin, dir, hit ? t : PT_FOG_FAR, !hit, throughput, fog_t, fog_s, mie_s, rayleigh_s);

						// the path ends in the air in front of whatever the ray hit: only the lights nearer than that are met
						if (scattered) reach = fog_t;

						float top_t;

						if (caustics && caustic_water_top(origin, dir, reach, top_t) >= 0) through_water = true;

						if (through_glass || through_water) {
							radiance += throughput * pt_light_hit_bent(origin, dir, reach, bounce == 0, v.P);
						} else if (light_total > 0.0) {
							radiance += throughput * pt_light_hit(v, origin, dir, pdf, reach, light_total);
						}

						if (scattered) {
							if (lighting_data.optical_tint != 0) throughput *= get_optical_tint(origin, dir, fog_t, false);

							v = pt_fog_vertex(origin + dir * fog_t, dir, fog_s, mie_s, rayleigh_s);
							in_air = true;
							break;
						}

						if (!hit) {
							if (lighting_data.optical_tint != 0) throughput *= get_optical_tint(origin, dir, OPTICAL_SUN_DISTANCE, false);

							radiance += throughput * (pt_sky(dir) + pt_sun_hit(dir, v.P, pdf, through_glass || through_water, bounce == 0));
							return radiance;
						}

						// stops short of the hit, a caster's own face is absorbed below
						if (lighting_data.optical_tint != 0) throughput *= get_optical_tint(origin, dir, t * 0.999, false);

						scene_triangle tri = scene_hit_tri(instance, primitive);
						ray_material material = ray_materials[tri.material];

						if (!caustics || material.caustic == 0) {
							surface = true;
							break;
						}

						float3 P = origin + dir * t;
						float3 Ng = -tri.normal;
						bool entering = dot(dir, Ng) < 0.0;

						if (!entering) throughput *= caustic_body_tint(material, t, instance, primitive, barycentrics);

						if (wavelength <= 0.0 && caustic_splits(material.medium_ior, material.abbe, lighting_data.caustic_dispersion_spread)) {
							wavelength = lerp(CAUSTIC_WAVELENGTH_MIN, CAUSTIC_WAVELENGTH_MAX, pt_random());
							throughput *= caustic_spectrum(wavelength);
						}

						float3 N = scene_hit_smooth_normal(instance, primitive, barycentrics);

						if (dot(N, Ng) <= 0.0) N = Ng;

						float ior = caustic_ior(material.medium_ior, material.abbe, wavelength);
						caustic_rng = pt_rng;
						bool refracted;
						dir = caustic_scatter(dir, entering ? N : -N, material.roughness * material.roughness, entering ? 1.0 / ior : ior, refracted);
						pt_rng = caustic_rng;
						origin = pt_offset(P, dot(dir, Ng) > 0.0 ? Ng : -Ng);
						through_glass = true;
					}

					if (in_air) continue;

					if (!surface) break;

					float3 emission;

					if (!pt_hit_vertex(dir, instance, primitive, barycentrics, v, emission)) break;

					// a light's own lens shows the light to the camera only: its light reaches every other surface through the light itself (pt_direct, pt_light_hit), and would count twice
					if (ray_materials[scene_hit_tri(instance, primitive).material].emissive_light < 0) radiance += throughput * emission;
				}

				return radiance;
			}

			bool pt_primary(int2 pos, int2 size, bool refine, out pt_vertex primary, out float3 emissive) {
				in_uv = get_screen_uv(pos, size);
				in_pixel = pos;
				float depth = gbuffer_depth(in_uv);
				emissive = float3(0.0);

				if (depth == 0.0 || gbuffer_alpha(in_uv) == 0.0) return false;

				in_view_depth = -(lighting_data.inv_projection[2][2] * depth + lighting_data.inv_projection[3][2]) / (lighting_data.inv_projection[2][3] * depth + lighting_data.inv_projection[3][3]);
				float3 world_pos = get_world_pos(depth);
				float3 V = normalize(lighting_data.camera_position.xyz - world_pos);
				float3 N = bend_normal_to_view(gbuffer_normal(in_uv), V);

				Surface surface;
				surface.NdotV = max(dot(N, V), 0.001);
				surface.world_pos = world_pos;
				surface.V = V;
				surface.N = N;
				surface.geometric_N = get_geometric_normal(int2(in_uv * float2(texture_size(TEXTURE(lighting_data.depth_tex), 0))), world_pos, depth, V);
				decode_surface_features(surface, in_uv, size);
				finish_surface_features(surface);

				float surface_offset = 0.001 * lighting_data.view_scale + 0.0005 * in_view_depth;
				primary.fog = false;
				primary.P = world_pos + surface.geometric_N * surface_offset;
				primary.P_back = world_pos - surface.geometric_N * surface_offset;
				primary.Ng = surface.geometric_N;

				if (refine) {
					float camera_distance = distance(world_pos, lighting_data.camera_position.xyz);
					float tolerance = 0.002 * camera_distance + 0.01 * lighting_data.view_scale;
					float t;
					uint instance;
					uint primitive;
					float2 barycentrics;

					if (pt_trace(lighting_data.camera_position.xyz, -V, t, instance, primitive, barycentrics) && abs(t - camera_distance) < tolerance) {
						float3 Ng = -scene_hit_tri(instance, primitive).normal;
						primary.Ng = dot(Ng, V) < 0.0 ? -Ng : Ng;
						primary.P = pt_offset(lighting_data.camera_position.xyz - V * t, primary.Ng);
						primary.P_back = pt_offset(lighting_data.camera_position.xyz - V * t, -primary.Ng);
					}
				}

				primary.N = surface.N;
				primary.V = V;
				primary.albedo = surface.albedo;
				primary.F0 = surface.F0;
				primary.alpha = surface.roughness_alpha;
				primary.perceptual_roughness = surface.perceptual_roughness;
				primary.metallic = surface.metallic;
				primary.dielectric_f0 = 0.04 * surface.specular;
				primary.diffuse_roughness = surface.diffuse_roughness;
				primary.transmission = surface.medium_transmission > 0.0 ? surface.medium_transmission : surface.transmission;
				primary.medium_extinction = surface.medium_transmission > 0.0 ? surface.medium_extinction : float3(0.0);
				primary.transmission_color = surface.transmission_color;
				primary.transmission_scattering = surface.transmission_scattering;
				primary.sheen = surface.sheen;
				primary.sheen_roughness = surface.sheen_roughness;
				pt_prepare(primary);
				emissive = surface.emissive;
				return true;
			}

]]
local uniform_block = {
	surface_lighting.block,
	gbuffer_layout.block,
	surface_weather.rain_surface_block,
	render3d.last_frame_block,
	caustics.block,
	{"hit_max_distance", "float"},
	{"pt_samples_before", "int"},
	{"pt_samples_per_frame", "int"},
	{"pt_trace", "int"},
	{"pt_bounces", "int"},
	{"pt_view", "int"},
	{"pt_split", "float"},
	{"pt_difference_stops", "float"},
	{"pt_caustics", "int"},
	{"pt_raw", "int"},
	{"pt_fog", "int"},
}

local function write_block(self, block, photons)
	surface_weather.WriteRainSurfaceBlock(self, block)

	if photons then path_trace.Update(render3d.GetLights()) end

	local before, trace = path_trace.GetFrame()
	local caustic = path_trace.caustics:Get() and optical_rays.IsEnabled()
	block.hit_max_distance = scene_hits.max_distance:Get()
	block.pt_samples_before = before
	block.pt_samples_per_frame = path_trace.samples_per_frame:Get()
	block.pt_trace = trace and 1 or 0
	block.pt_bounces = path_trace.bounces:Get()
	block.pt_view = VIEW_INDEX[path_trace.view:Get()]
	block.pt_split = path_trace.split:Get()
	block.pt_difference_stops = path_trace.difference_stops:Get()
	block.pt_caustics = caustic and 1 or 0
	block.pt_raw = render3d.IsAntiAliasingEnabled("dlss_rr") and 1 or 0
	block.pt_fog = path_trace.IsFogTraced() and 1 or 0
	return caustics.WriteBlock(
		self,
		block,
		photons and trace and caustic and path_trace.photons:Get() or 0,
		true
	)
end

local function bind_photons(self, cmd, desc)
	local size = render3d.GetRenderSize()
	local buffer = caustics.GetBuffer("path", cmd, size.x, size.y)
	self:UpdateDescriptorSet("storage_buffer", desc, BINDING_PHOTONS, 0, buffer, buffer:GetSize())
end

local occlusion_map = {
	Name = "light_oct_map",
	Type = "sampler2DArray",
	GetTexture = function()
		return light_occlusion.GetOcclusionTexture()
	end,
}
local declarations = light_grid.GetGLSL(BINDING_LIGHT_GRID) .. optical_rays.GetDeclarationGLSL(SCENE_BINDINGS) .. caustics.GetBufferDeclarationGLSL(BINDING_PHOTONS)
return RenderPass.RegisterPass{
	Name = "path_trace",
	Optional = true,
	Requires = {"lighting"},
	After = {"lighting"},
	Pipelines = {
		{
			Name = "path_trace_photons",
			ComputePass = true,
			LocalSize = PHOTON_LOCAL_SIZE,
			StorageBuffers = {{binding_index = BINDING_LIGHT_GRID}, {binding_index = BINDING_PHOTONS}},
			DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
			OnPreDraw = function(self, cmd, frame, desc)
				light_grid.Bind(self, cmd, desc, BINDING_LIGHT_GRID)
				scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
				bind_photons(self, cmd, desc)
			end,
			OnDraw = function(self, cmd, fb, frame, desc)
				caustics.Barrier(cmd, "path")
				self:UploadConstants()

				if self.photon_count > 0 then
					self.pipeline:DispatchForSize(
						cmd,
						PHOTON_ROW,
						math.ceil(self.photon_count / PHOTON_ROW),
						1,
						desc,
						self.dynamic_offsets
					)
				end

				caustics.Barrier(cmd, "path")
			end,
			SampledImages = {occlusion_map},
			UniformBuffers = {
				{
					-- the surface features' decode snippets read the block as lighting_data
					Name = "lighting_data",
					Block = uniform_block,
					Write = function(self, block)
						self.photon_count = write_block(self, block, true)
						return block
					end,
				},
			},
			CustomDeclarations = declarations,
			Shader = GLSL .. [[
			bool caustic_land(float3 P, float3 Ng, float3 incoming, float3 flux) {
				int2 pixel = caustic_screen_pixel(P, Ng);

				if (pixel.x < 0) return false;

				pt_vertex primary;
				float3 emissive;

				if (!pt_primary(pixel, int2(lighting_data.render_size), false, primary, emissive)) return false;

				float pdf;
				float3 f = pt_bsdf(primary, -incoming, pdf);
				caustic_add(uint(pixel.y) * uint(lighting_data.render_size.x) + uint(pixel.x), f * flux / caustic_pixel_area(P, Ng) * get_pre_exposure());
				return true;
			}

			void main() {
				uint id = thread_id.y * ]] .. PHOTON_ROW .. [[u + thread_id.x;

				uint4 seed = pcg4d(uint4(id, uint(lighting_data.pt_samples_before), 0x2545F491u, 0x68E31DA4u));
				caustic_rng = seed.x ^ seed.w;
				caustic_run(id, lighting_data.caustic_bounces, lighting_data.caustic_dispersion_spread, lighting_data.view_scale);
			}
		]],
		},
		{
			Name = "path_trace",
			ComputePass = true,
			ColorFormat = {
				{"r32g32b32a32_sfloat", {"path_trace", "rgba"}},
				{"r32g32b32a32_sfloat", {"path_trace_raster", "rgba"}},
				{"r16g16b16a16_sfloat", {"path_trace_view", "rgba"}},
			},
			FramebufferCount = 1,
			StorageImages = {
				{
					Name = "path_accum",
					Format = "rgba32f",
					Attachment = "path_trace",
					DstStage = "compute",
				},
				{
					Name = "path_raster",
					Format = "rgba32f",
					Access = "writeonly",
					Attachment = "path_trace_raster",
					DstStage = "compute",
				},
				{
					Name = "path_view",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "path_trace_view",
					DstStage = "compute",
				},
				{
					Name = "scene_color",
					Format = "rgba16f",
					DstStage = {"compute", "fragment"},
					GetTexture = function()
						return lighting_attachment(1)
					end,
				},
				{
					Name = "scene_subsurface_diffuse",
					Format = "rgba16f",
					Access = "writeonly",
					DstStage = "compute",
					GetTexture = function()
						return lighting_attachment(2)
					end,
				},
			},
			StorageBuffers = {{binding_index = BINDING_LIGHT_GRID}, {binding_index = BINDING_PHOTONS}},
			DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
			OnPreDraw = function(self, cmd, frame, desc)
				light_grid.Bind(self, cmd, desc, BINDING_LIGHT_GRID)
				scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
				bind_photons(self, cmd, desc)
			end,
			SampledImages = {occlusion_map},
			UniformBuffers = {
				{
					Name = "lighting_data",
					Block = uniform_block,
					Write = function(self, block)
						write_block(self, block, false)
						return block
					end,
				},
			},
			CustomDeclarations = [[
		]] .. declarations,
			Shader = GLSL .. [[
			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(path_accum);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float4 raster = scene_color[pos];
				float4 accum = lighting_data.pt_samples_before > 0 ? path_accum[pos] : float4(0.0);
				float3 caustic = float3(0.0);

				if (lighting_data.pt_trace != 0 && lighting_data.pt_caustics != 0) caustic = caustic_take(uint(pos.y * size.x + pos.x)) / get_pre_exposure();

				pt_vertex primary;
				float3 emissive;
				bool surface = pt_primary(pos, size, lighting_data.pt_trace != 0, primary, emissive);

				// without fog the sky is not the path tracer's: the pixel keeps what is drawn there
				if (!surface && lighting_data.pt_fog == 0) {
					path_accum[pos] = accum;
					path_raster[pos] = float4(0.0);
					path_view[pos] = float4(float3(0.02), 1.0);
					return;
				}

				float3 camera = lighting_data.camera_position.xyz;
				float3 camera_dir = surface ? -primary.V : normalize(get_world_pos_at(get_screen_uv(pos, size), 0.5) - camera);
				float camera_reach = surface ? distance(primary.P, camera) : PT_FOG_FAR;
				float3 frame_color = float3(0.0);

				if (lighting_data.pt_trace != 0) {
					float3 sum = float3(0.0);
					uint frame_sample = uint(lighting_data.pt_samples_before);

					for (int s = 0; s < lighting_data.pt_samples_per_frame; s++) {
						uint4 seed = pcg4d(uint4(uint(pos.x), uint(pos.y), frame_sample + uint(s), 0x9E3779B9u));
						pt_rng = seed.x ^ seed.y;
						float3 throughput = float3(1.0);
						float fog_t;
						float3 fog_s;
						float3 mie_s;
						float3 rayleigh_s;

						// the path may scatter in the air before it reaches what the camera sees. past the air the sky is taken as drawn
						if (lighting_data.pt_fog != 0 && pt_fog_collide(camera, camera_dir, camera_reach, !surface, throughput, fog_t, fog_s, mie_s, rayleigh_s)) {
							sum += throughput * pt_path(pt_fog_vertex(camera + camera_dir * fog_t, camera_dir, fog_s, mie_s, rayleigh_s));
						} else if (surface) {
							sum += throughput * (emissive + caustic + pt_path(primary));
						} else {
							sum += throughput * raster.rgb / get_pre_exposure();
						}
					}

					if (!any(isnan(sum)) && !any(isinf(sum))) {
						frame_color = sum / float(lighting_data.pt_samples_per_frame);
						float count = accum.a + float(lighting_data.pt_samples_per_frame);
						accum = float4(accum.rgb + (sum - accum.rgb * float(lighting_data.pt_samples_per_frame)) / count, count);
					}

					path_accum[pos] = accum;
				}

				float3 raster_radiance = raster.rgb / get_pre_exposure();
				path_raster[pos] = float4(raster_radiance, 1.0);

				int view = lighting_data.pt_view;

				if (view == 3) {
					float path_level = luminance(accum.rgb);
					float raster_level = luminance(raster_radiance);
					float shown = (accum.a > 0.0 ? path_level : raster_level) * get_exposure();
					float grey = shown / (1.0 + shown);
					float difference = accum.a > 0.0 ? clamp(log2(max(raster_level, 1e-9) / max(path_level, 1e-9)) / max(lighting_data.pt_difference_stops, 1e-3), -1.0, 1.0) : 0.0;
					float3 tint = difference > 0.0 ? float3(1.0, 0.1, 0.1) : float3(0.1, 0.35, 1.0);
					path_view[pos] = float4(lerp(float3(grey), tint * max(grey, 0.3), abs(difference)), 1.0);
					return;
				}

				if (accum.a <= 0.0) return;

				float3 color = lighting_data.pt_raw != 0 ? frame_color : accum.rgb;

				if (view == 1) return;

				if (view == 2) {
					float split = lighting_data.pt_split * float(size.x);

					if (float(pos.x) < split - 0.5) return;

					if (float(pos.x) < split + 0.5) color = float3(0.0);
				}

				scene_color[pos] = float4(min(color * get_pre_exposure(), float3(65504.0)), raster.a);
				scene_subsurface_diffuse[pos] = float4(0.0);
			}
		]],
		},
	},
}
