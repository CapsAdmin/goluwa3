local ffi = require("ffi")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local optical_rays = import("goluwa/render3d/raytraced/optical_rays.lua")
local screen_refraction = import("goluwa/render3d/translucent/screen_refraction.lua")
local medium_surface = import("goluwa/render3d/media/medium_surface.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local medium_common = import("goluwa/render3d/media/medium_common.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local pvars = import("goluwa/cli/pvars.lua")
local SCENE_BINDINGS = {scene = 6, hit = 30, materials = 8, light_grid = 9}
local SCREEN_EDGE_BLEND = 0.03
local MAX_BOUNCES = 3
local MIN_REFLECTED = 0.08
pvars.StartGroup("Lighting", "Camera medium", {store = false})
local enabled = pvars.Setup2{
	key = "r_camera_medium",
	default = true,
	friendly = "camera inside a medium",
	help = "when the camera is inside a closed body with a medium, every pixel is dimmed and lit by the medium over the path to its wall, as under water. while the scene has bodies a single ray probe finds out whether the camera is inside one, the pass only runs (a few frames late) while it is",
}
pvars.EndGroup()
local BINDING_PROBE = 4
local probe_buffers = {}
local state = RenderPass.GetState("camera_medium", {camera_inside = false})

local function probe_enabled()
	return optical_rays.RAY_QUERY and
		optical_rays.IsEnabled() and
		ray_materials.HasBodies()
end

return RenderPass.RegisterPass{
	Name = "camera_medium",
	EnabledVar = enabled,
	SceneColorFramebuffer = function()
		return render3d.IsPassEnabled("camera_medium") and
			render3d.pipelines.camera_medium.is_enabled() and
			render3d.pipelines.camera_medium:GetFramebuffer() or
			nil
	end,
	Pipelines = {
		{
			Name = "camera_medium_probe",
			ComputePass = true,
			IsEnabled = function()
				if probe_enabled() then return true end

				state.camera_inside = false
				return false
			end,
			LocalSize = {x = 1, y = 1, z = 1},
			DescriptorSets = optical_rays.RAY_QUERY and
				scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute") or
				nil,
			StorageBuffers = {{binding_index = BINDING_PROBE}},
			UniformBuffers = {
				{
					Name = "probe_data",
					Block = {render3d.camera_block},
				},
			},
			OnPreDraw = function(self, cmd, frame, desc)
				scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
				local slot = (
						(
							render.GetCurrentFrame() or
							1
						) - 1
					) % math.max(render.GetSwapchainImageCount() or 1, 1) + 1
				local buffer = probe_buffers[slot]

				if buffer then
					state.camera_inside = ffi.cast("uint32_t*", buffer:Map(0, 4))[0] ~= 0
				else
					buffer = render.CreateBuffer{
						byte_size = 16,
						buffer_usage = {"storage_buffer"},
						memory_property = {"host_visible", "host_coherent"},
						label = "camera_medium_probe",
						data = ffi.new("uint8_t[16]"),
					}
					probe_buffers[slot] = buffer
				end

				self:UpdateDescriptorSet("storage_buffer", desc, BINDING_PROBE, 0, buffer, buffer:GetSize())
			end,
			OnDraw = function(self, cmd, fb, frame, desc)
				self:UploadConstants()
				self.pipeline:Dispatch(cmd, 1, 1, 1, desc, self.dynamic_offsets)
			end,
			CustomDeclarations = [[
			struct CameraMediumProbe {
				uint m_probe_inside;
			};
[vk::binding(]] .. BINDING_PROBE .. [[, 0)] GLSLShaderStorageBuffer<CameraMediumProbe, Std430DataLayout> CameraMediumProbe_block;
#define probe_inside CameraMediumProbe_block.m_probe_inside

		]] .. (
					optical_rays.RAY_QUERY and
					scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) or
					""
				),
			Shader = optical_rays.RAY_QUERY and
				[[
			void main() {
				uint inside = 1u;

				for (int k = 0; k < 2; k++) {
					float nearest = 0.0;
					bool front = false;
					rayQueryEXT query;
					rayQueryInitializeEXT(query, scene_tlas, gl_RayFlagsNoneEXT, ]] .. string.format("0x%02X", scene_instances.MASK_GLASS) .. [[, probe_data.camera_position, 0.0, float3(0.0, k == 0 ? 1.0 : -1.0, 0.0), ]] .. string.format("%.1f", optical_rays.GetMaxDistance()) .. [[);

					while (rayQueryProceedEXT(query)) {
						ray_material material = ray_materials[scene_instance_material(uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, false)))];

						if ((material.glass == 0 && !ray_material_has_medium(material)) || material.double_sided != 0) continue;

						float t = rayQueryGetIntersectionTEXT(query, false);

						if (nearest == 0.0 || t < nearest) {
							nearest = t;
							front = rayQueryGetIntersectionFrontFaceEXT(query, false);
						}
					}

					if (!front) inside = 0u;
				}

				probe_inside = inside;
			}
		]] or
				[[
			void main() {}
		]],
		},
		{
			Name = "camera_medium",
			ComputePass = true,
			IsEnabled = function()
				return state.camera_inside and probe_enabled()
			end,
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			FramebufferCount = 1,
			StorageImages = {
				{
					Name = "out_color",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "color",
					DstStage = "fragment",
				},
			},
			DescriptorSets = optical_rays.RAY_QUERY and
				scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute") or
				nil,
			OnPreDraw = function(self, cmd, frame, desc)
				if optical_rays.RAY_QUERY then
					scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
				end
			end,
			UniformBuffers = {
				{
					Name = "camera_medium_data",
					Block = {
						render3d.camera_block,
						render3d.common_block,
						gbuffer_layout.block,
						post_source.pre_exposure_block,
						medium_surface.block,
						{"source_tex", "int"},
						{"env_irradiance_tex", "int"},
						{"env_tex", "int"},
						{"sun_direction", "vec3"},
						{"sun_radiance", "vec3"},
						scene_hits.block,
						atmosphere.GetBlockLayout(),
						{"primary_sun_illuminance", "float"},
					},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("camera_medium"))
						block.env_irradiance_tex = self:GetTextureIndex(render3d.GetEnvironmentIrradianceTexture())
						block.env_tex = self:GetTextureIndex(render3d.GetEnvironmentTexture())
						local lights = render3d.GetLights()
						directional_shadows.GetPrimarySunDirection(lights):CopyToFloatPointer(block.sun_direction)
						local color = directional_shadows.GetPrimarySunColor(lights) * directional_shadows.GetPrimarySunIlluminance(lights)
						color:CopyToFloatPointer(block.sun_radiance)
						atmosphere.WriteBlock(
							self,
							block,
							render3d.GetCamera():GetPosition(),
							directional_shadows.GetPrimarySunDirection(lights)
						)
						block.primary_sun_illuminance = directional_shadows.GetPrimarySunIlluminance(lights)
						return block
					end,
				},
				scene_hits.GetRadianceCacheUniformBuffer(),
			},
			CustomDeclarations = [[
			]] .. (
					optical_rays.RAY_QUERY and
					scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) or
					""
				) .. [[
		]],
			Shader = glsl_common.GetConstantsGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("camera_medium_data") .. post_source.GetPreExposureGLSL("camera_medium_data") .. screen_refraction.GetGLSL("camera_medium_data") .. ibl.GetEnvironmentGLSLCode() .. medium_common.GetGLSL() .. (
					optical_rays.RAY_QUERY and
					render3d.GetEmissiveGLSL() .. atmosphere.GetGLSLDefines("camera_medium_data", "camera_medium_data.primary_sun_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. scene_hits.GetGLSL("camera_medium_data") .. medium_surface.GetGLSL("camera_medium_data") .. medium_surface.GetCausticGLSL(
						"camera_medium_data",
						{
							name = "body_caustic",
							params = "ray_material body",
							gradient = "medium_surface_gradient(float4(body.medium_wave_height, body.medium_wave_length, 0.0, 0.0), float2(0.0), xz, filter_size, grad, hess);",
						}
					) .. [[
			float get_pixel_footprint(float t) {
				return t * 2.0 / (abs(camera_medium_data.projection[1][1]) * camera_medium_data.render_size.y);
			}

			float3 camera_body_shaft_sample(ray_material body, float3 sun_dir, float3 attenuation, float mu, float3 p) {
				float3 wall_normal;
				float sun_path = get_body_exit(p, sun_dir, ]] .. string.format("%.1f", optical_rays.GetMaxDistance()) .. [[, wall_normal);

				if (sun_path <= 0.0) return float3(0.0);

				float3 sun_depth = attenuation * sun_path;
				float3 phase = medium_multiple_scattering(sun_depth, mu, body.medium_g, 0.0, 0.0, 1.0 - dot(exp(-sun_depth), float3(1.0 / 3.0)));
				float lit = scene_occluded(p + sun_dir * (sun_path + 0.02), sun_dir, 0.01, 1.0e4) ? 0.0 : 1.0;

				if (body.medium_wave_height > 0.0 && wall_normal.y > 0.5 && sun_dir.y > 0.0) {
					float3 travel = normalize(float3(-sun_dir.x / body.medium_ior, -medium_refracted_cosine(sun_dir.y, body.medium_ior), -sun_dir.z / body.medium_ior));
					float footprint = get_pixel_footprint(distance(p, camera_medium_data.camera_position));
					lit *= body_caustic(body, p, footprint, 0, 3.0, false, sun_dir.y * sun_path, travel, body.medium_ior, 0.0, body.medium_caustics).g;
				}

				return phase * lit;
			}

			]] .. medium_common.GetShaftGLSL{
						name = "camera_body_shaft",
						params = "ray_material body, float3 sun_dir, float3 attenuation, float mu",
						sample = "camera_body_shaft_sample(body, sun_dir, attenuation, mu, p)",
					} .. [[

		struct camera_body_view {
			bool inside;
			float3 transmittance;
			float3 inscatter;
			float3 inside_color;
			float exit_distance;
			float3 exit_normal;
			float ior;
			float3 attenuation;
		};

		camera_body_view get_camera_body_view(float3 origin, float3 dir, float distance, float3 ambient, float3 sun_dir, float3 sun_radiance, float jitter) {
			camera_body_view view;
			view.inside = false;
			view.transmittance = float3(1.0);
			view.inscatter = float3(0.0);
			view.inside_color = float3(0.0);
			view.exit_distance = 0.0;
			view.exit_normal = float3(0.0);
			view.ior = 1.0;

			if (get_optical_header().x + get_optical_header().y == 0) return view;

			float nearest = 0.0;
			uint nearest_instance = 0u;
			uint nearest_primitive = 0u;
			float2 nearest_barycentrics = float2(0.0);
			ray_material body;
			rayQueryEXT query;
			rayQueryInitializeEXT(query, scene_tlas, gl_RayFlagsNoneEXT, ]] .. string.format("0x%02X", scene_instances.MASK_GLASS) .. [[, origin, 0.0, dir, min(distance, ]] .. string.format("%.1f", optical_rays.GetMaxDistance()) .. [[));

			while (rayQueryProceedEXT(query)) {
				ray_material material = ray_materials[scene_instance_material(uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, false)))];

				if ((material.glass == 0 && !ray_material_has_medium(material)) || material.double_sided != 0) continue;

				float t = rayQueryGetIntersectionTEXT(query, false);

				if (nearest == 0.0 || t < nearest) {
					nearest = t;
					view.inside = rayQueryGetIntersectionFrontFaceEXT(query, false);
					nearest_instance = uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, false));
					nearest_primitive = scene_query_primitive(query, false);
					nearest_barycentrics = rayQueryGetIntersectionBarycentricsEXT(query, false);
					body = material;
				}
			}

			if (!view.inside) return view;

			float3 absorption = body.medium_extinction;
			float3 scattering = float3(0.0);
			float3 wall_light = ambient;

			if (ray_material_has_medium(body)) {
				scattering = medium_scattering_at(body.medium_scattering, body.medium_porous_scattering, body.medium_porosity);
				wall_light *= get_material_medium_transmittance(body);
			} else {
				float3 through = optical_glass_through(body, nearest_instance, nearest_primitive, nearest_barycentrics);
				through = clamp(body.glass_refraction * through + (1.0 - body.glass_refraction) * (1.0 - body.glass_covering), float3(0.001), float3(1.0));
				absorption = -log(through) / max(body.medium_thickness, 0.01);
			}

			float3 attenuation = absorption + scattering * (1.0 - body.medium_g);
			float3 reflectance = medium_body_reflectance(absorption, scattering, body.medium_g);
			view.transmittance = optical_transmittance(attenuation, nearest);
			view.inscatter = wall_light * reflectance * (float3(1.0) - view.transmittance);
			view.inside_color = wall_light * reflectance;
			view.exit_distance = nearest;
			view.ior = body.medium_ior;
			view.attenuation = attenuation;
			float3 normal = scene_hit_smooth_normal(nearest_instance, nearest_primitive, nearest_barycentrics);
			view.exit_normal = dot(normal, dir) < 0.0 ? -normal : normal;

			if (body.medium_wave_height > 0.0 && view.exit_normal.y > 0.5) {
				float2 grad;
				float3 hess = float3(0.0);
				medium_surface_gradient(float4(body.medium_wave_height, body.medium_wave_length, 0.0, 0.0), float2(0.0), (origin + dir * nearest).xz, get_pixel_footprint(nearest), grad, hess);
				view.exit_normal = normalize(view.exit_normal + float3(-grad.x, 0.0, -grad.y));
			}

			if (dot(sun_radiance, sun_radiance) > 0.0 && dot(scattering, scattering) > 0.0) {
				view.inscatter += sun_radiance * scattering * camera_body_shaft(body, sun_dir, attenuation, dot(dir, sun_dir), origin, dir, nearest, 8, jitter, attenuation);
			}

			return view;
		}

			float3 camera_body_outside(float3 wall_pos, float3 outward, float3 exit_dir) {
				float3 exit_pos = wall_pos + outward * (0.01 * camera_medium_data.view_scale);
				rayQueryEXT beyond;
				rayQueryInitializeEXT(beyond, scene_tlas, gl_RayFlagsOpaqueEXT, ]] .. string.format("0x%02X", scene_instances.MASK_SOLID) .. [[, exit_pos, 0.0, exit_dir, 2000.0);

				while (rayQueryProceedEXT(beyond)) {}

				bool hit = rayQueryGetIntersectionTypeEXT(beyond, true) != gl_RayQueryCommittedIntersectionNoneEXT;
				float hit_t = hit ? rayQueryGetIntersectionTEXT(beyond, true) : 2000.0;
				float3 target = screen_refraction_project(exit_pos + exit_dir * hit_t);
				float screen_weight = 0.0;
				float3 screen_seen = float3(0.0);

				if (hit && target.z > -1.0 && screen_refraction_on_screen(target.xy) && textureLod(TEXTURE(camera_medium_data.depth_tex), target.xy, 0.0).r <= target.z * 1.02 + 1e-6) {
					float2 edge = min(target.xy, 1.0 - target.xy);
					screen_weight = smoothstep(0.0, ]] .. SCREEN_EDGE_BLEND .. [[, min(edge.x, edge.y));
					screen_seen = texture(TEXTURE(camera_medium_data.source_tex), target.xy).rgb;

					if (camera_medium_data.optical_tint != 0) screen_seen *= get_optical_tint(exit_pos, exit_dir, hit_t, false);
				}

				if (screen_weight >= 1.0) return screen_seen;

				if (camera_medium_data.refraction_rays == 0) {
					if (!hit || target.z <= -1.0) return sample_environment_specular(camera_medium_data.env_tex, exit_dir, exit_dir, 0.0) * get_pre_exposure();

					return texture(TEXTURE(camera_medium_data.source_tex), clamp(target.xy, float2(0.0), float2(1.0))).rgb;
				}

				float traced_t;
				return lerp(trace_scene_radiance(exit_pos, exit_dir, exit_dir, 0.0, SCENE_HIT_MAX_DISTANCE, traced_t) * get_pre_exposure(), screen_seen, screen_weight);
			}

			void main() {
				int2 pos = get_screen_pos();
				int2 size = imageSize(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float2 uv = get_screen_uv(pos, size);
				float4 scene = texelFetch(TEXTURE(camera_medium_data.source_tex), pos, 0);
				float depth = gbuffer_depth(pos);
				float4 far_view = camera_medium_data.inv_projection * float4(uv * 2.0 - 1.0, 1.0, 1.0);
				float3 view_dir = normalize((camera_medium_data.inv_view * (far_view / far_view.w)).xyz - camera_medium_data.camera_position);
				float distance = 1.0e9;

				if (depth != 0.0) {
					float4 hit_view = camera_medium_data.inv_projection * float4(uv * 2.0 - 1.0, depth, 1.0);
					distance = length((camera_medium_data.inv_view * (hit_view / hit_view.w)).xyz - camera_medium_data.camera_position);
				}

				// the mean radiance over all directions, from the environment's irradiance which is stored over pi
				float3 ambient = 0.5 * (sample_environment_irradiance(camera_medium_data.env_irradiance_tex, float3(0.0, 1.0, 0.0)) + sample_environment_irradiance(camera_medium_data.env_irradiance_tex, float3(0.0, -1.0, 0.0))) * get_pre_exposure();
				camera_body_view view = get_camera_body_view(camera_medium_data.camera_position, view_dir, distance, ambient, normalize(camera_medium_data.sun_direction), camera_medium_data.sun_radiance * get_pre_exposure(), frac(52.9829189 * frac(dot(float2(pos), float2(0.06711056, 0.00583715))) + camera_medium_data.noise_phase * 0.618034));
				float3 seen = scene.rgb;

				if (view.inside) {
					if (view.exit_distance < distance) {
						float offset = 0.002 * camera_medium_data.view_scale;
						float3 p = camera_medium_data.camera_position + view_dir * view.exit_distance;
						float3 d = view_dir;
						float3 n = view.exit_normal;
						float3 throughput = float3(1.0);
						seen = float3(0.0);

						for (int bounce = 0; bounce <= ]] .. MAX_BOUNCES .. [[; bounce++) {
							float3 refracted = refract(d, -n, view.ior);
							bool total = dot(refracted, refracted) < 1e-6;
							float transmitted = total ? 0.0 : 1.0 - fresnel_dielectric(dot(d, n), view.ior);

							if (transmitted > 0.0) seen += throughput * transmitted * camera_body_outside(p, n, normalize(refracted));

							float3 reflected_throughput = throughput * (1.0 - transmitted);

							if (1.0 - transmitted < ]] .. MIN_REFLECTED .. [[) {
								seen += reflected_throughput * view.inside_color;
								break;
							}

							throughput = reflected_throughput;
							float incidence = abs(dot(d, n));
							float3 wall_normal;
							d = reflect(d, n);
							float3 inside_pos = p - n * offset;
							float wall = bounce < ]] .. MAX_BOUNCES .. [[ ? get_body_exit(inside_pos, d, ]] .. string.format("%.1f", optical_rays.GetMaxDistance()) .. [[, wall_normal) : 0.0;

							if (wall <= 0.0) {
								seen += throughput * view.inside_color;
								break;
							}

							float object_t;
							uint object_instance;
							uint object_primitive;
							float2 object_barycentrics;
							bool object = trace_scene_hit(inside_pos, d, 0.0, wall - offset, object_t, object_instance, object_primitive, object_barycentrics);
							float segment = object ? object_t : wall;
							float3 segment_transmittance = optical_transmittance(view.attenuation, segment);
							seen += throughput * view.inside_color * (1.0 - segment_transmittance);
							throughput *= segment_transmittance;

							if (object) {
								seen += throughput * shade_scene_hit(inside_pos, d, 0.0, object_t, object_instance, object_primitive, object_barycentrics) * get_pre_exposure();
								break;
							}

							p = inside_pos + d * wall;
							n = wall_normal;

							if (total && abs(abs(dot(d, n)) - incidence) < 1e-3) {
								seen += throughput * view.inside_color;
								break;
							}
						}
					}

					seen = seen * view.transmittance + view.inscatter;
				}

				imageStore(out_color, pos, float4(seen, scene.a));
			}
		]] or
					[[
			void main() {
				int2 pos = get_screen_pos();

				if (!is_screen_pos_in_bounds(pos, imageSize(out_color))) return;

				imageStore(out_color, pos, texelFetch(TEXTURE(camera_medium_data.source_tex), pos, 0));
			}
		]]
				),
		},
	},
}
