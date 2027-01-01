local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local caustics = import("goluwa/render3d/raytraced/caustics.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local light_occlusion = import("goluwa/render3d/lighting/light_occlusion.lua")
local light_grid = import("goluwa/render3d/lighting/light_grid.lua")
local surface_lighting = import("goluwa/render3d/lighting/surface_lighting.lua")
local surface_features = import("goluwa/render3d/gbuffer/surface_features.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local gi = import("goluwa/render3d/lighting/gi.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local optical_rays = import("goluwa/render3d/raytraced/optical_rays.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local fluid_volumes = import("goluwa/render3d/media/fluid_volumes.lua")
local fluid_volume_passes = import("goluwa/render3d/media/fluid_volume_passes.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local pvars = import("goluwa/cli/pvars.lua")
local air_grid = import("goluwa/render3d/media/air_grid.lua")
local rare_tiles = import("goluwa/render3d/lighting/rare_tiles.lua")
local BINDING_LIGHT_GRID = 5
local BINDING_RARE_TILES = 17
local SCENE_BINDINGS = {scene = 6, hit = 30, materials = 8}
local SCREEN_SHADOW_MAX_STEPS = 64
local SCREEN_SHADOW_STRIDE = 1.5
pvars.StartGroup("Lighting", "Lighting", {store = false, prefix = "lighting_"})
local debug_direct = pvars.Setup2{
	key = "lighting_debug_direct",
	default = false,
	help = "show only the direct light",
}
local debug_indirect = pvars.Setup2{
	key = "lighting_debug_indirect",
	default = false,
	help = "show only the indirect light as the lighting composes it: the gi times the diffuse response plus the reflection times the specular albedo (with r_aa dlss_rr this is what ray reconstruction denoises, see r_dlss_show_input for the input)",
}
local debug_reflections = pvars.Setup2{
	key = "lighting_debug_reflections",
	default = false,
	help = "shows the traced reflection the lighting reads (after the reflection pass's filter and history) instead of the lit scene, black where nothing was traced",
}
pvars.StartGroup(
	"Lighting",
	"Screen space shadows",
	{store = false, prefix = "screen_space_shadow_"}
)
local screen_shadows = pvars.Setup2{
	key = "screen_space_shadows",
	friendly = "enabled",
	default = true,
	help = "march the depth buffer towards each light for contact shadows",
}
local screen_shadow_length = pvars.Setup2{
	key = "screen_space_shadow_length",
	default = 4,
	min = 0.1,
	max = 50,
	help = "farthest a screen space shadow ray reaches, in meters",
}
local screen_shadow_steps = pvars.Setup2{
	key = "screen_space_shadow_steps",
	default = 16,
	integer = true,
	min = 2,
	max = SCREEN_SHADOW_MAX_STEPS,
	help = "most depth samples a screen space shadow ray takes",
}
local screen_shadows_debug = pvars.Setup2{
	key = "screen_space_shadows_debug",
	friendly = "debug",
	default = false,
	help = "show only what the screen space shadows darken, white is untouched",
}
pvars.EndGroup()
pvars.StartGroup("Lighting", "Reflections", {store = false, prefix = "reflection_"})
local rough_sky = pvars.Setup2{
	key = "reflection_rough_sky",
	default = 0.6,
	min = 0.3,
	max = 1.5,
	help = "perceptual roughness above which a surface's ambient reflection is the probes' light and no raw sky (the sky fades out from 0.25), a rough surface's reflection is a blur of the gi, which already holds the sky. raise it to push the fade out towards rough surfaces only",
}
pvars.EndGroup()
pvars.StartGroup("Lighting", "Lighting", {store = false, prefix = "lighting_"})
local thin_specular = pvars.Setup2{
	key = "thin_specular",
	default = 1,
	min = 0,
	max = 1,
	help = "share of the ambient reflection a pixel less than two pixels wide keeps (1 is off). such a pixel, a glossy step seen at a grazing angle for one, is a bright line that appears and vanishes with the jitter",
}
pvars.EndGroup()
local light_declarations = light_grid.GetGLSL(BINDING_LIGHT_GRID) .. fluid_volume_passes.GetDeclarationGLSL() .. (
		optical_rays.RAY_QUERY and
		optical_rays.GetDeclarationGLSL(SCENE_BINDINGS) or
		""
	)
local screen_shadow_glsl = [[
			#define SHADOW_SCREEN_SPACE

			static float screen_shadow_term = 1.0;

			float screen_space_shadow_visibility(float3 world_pos, float3 normal, float3 light_dir, float reach, bool reach_is_light) {
				float view_scale = lighting_data.view_scale;
				float3 start_vs = (mul(float4(world_pos, 1.0), lighting_data.view)).xyz;
				float view_fade = 1.0 - smoothstep(60.0 * view_scale, 120.0 * view_scale, -start_vs.z);

				if (view_fade <= 0.0) return 1.0;

				start_vs += mul(normal, float3x3(lighting_data.view)) * (0.004 * view_scale + 0.001 * -start_vs.z);
				float3 dir_vs = mul(light_dir, float3x3(lighting_data.view));
				float ray_len = reach;
				float end_fade_start = reach_is_light ? 1.0 : 0.7;

				if (start_vs.z + dir_vs.z * ray_len > -0.05 * view_scale) {
					ray_len = (-0.05 * view_scale - start_vs.z) / dir_vs.z;
					end_fade_start = 1.0;
				}

				if (ray_len <= 1e-4) return 1.0;

				float3 end_vs = start_vs + dir_vs * ray_len;
				float4 h0 = mul(float4(start_vs, 1.0), lighting_data.projection);
				float4 h1 = mul(float4(end_vs, 1.0), lighting_data.projection);
				float k0 = 1.0 / h0.w;
				float k1 = 1.0 / h1.w;
				float2 p0 = h0.xy * k0 * 0.5 + 0.5;
				float2 p1 = h1.xy * k1 * 0.5 + 0.5;
				float q0 = start_vs.z * k0;
				float q1 = end_vs.z * k1;
				int2 depth_size = texture_size(TEXTURE(lighting_data.depth_tex), 0);
				float2 delta_px = (p1 - p0) * float2(depth_size);
				int steps = clamp(int(max(abs(delta_px.x), abs(delta_px.y)) / ]] .. string.format("%.2f", SCREEN_SHADOW_STRIDE) .. [[), 2, lighting_data.screen_shadow_steps);
				float dt = 1.0 / float(steps);
				float jitter = frac(52.9829189 * frac(dot(thread_id.xy, float2(0.06711056, 0.00583715))) + lighting_data.noise_phase);
				float step_z = abs(dir_vs.z) * ray_len * dt;
				float depth_a = lighting_data.inv_projection[2][2];
				float depth_b = lighting_data.inv_projection[3][2];
				float depth_c = lighting_data.inv_projection[2][3];
				float depth_d = lighting_data.inv_projection[3][3];
				float occlusion = 0.0;

				for (int i = 0; i < steps; i++) {
					float t = (float(i) + jitter) * dt;
					float2 uv = lerp(p0, p1, t);

					if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) break;

					float depth = fetch_texel(TEXTURE(lighting_data.depth_tex), min(int2(uv * float2(depth_size)), depth_size - 1), 0).r;

					if (depth <= 0.0) continue;

					float z_surf = (depth_a * depth + depth_b) / (depth_c * depth + depth_d);
					float z_ray = lerp(q0, q1, t) / lerp(k0, k1, t);
					float diff = z_surf - z_ray;
					float bias = 0.005 * view_scale + 0.002 * -z_surf;
					float thickness = 0.05 * view_scale + 0.005 * -z_surf + step_z;
					float coverage = smoothstep(bias, bias * 3.0 + step_z * 0.25, diff) * (1.0 - smoothstep(thickness * 0.6, thickness, diff));

					if (coverage > 0.0) {
						occlusion = max(occlusion, coverage * (1.0 - smoothstep(end_fade_start, 1.0001, t)));

						if (occlusion >= 0.99) break;
					}
				}

				return 1.0 - occlusion * view_fade;
			}
]]
local light_glsl = (
		optical_rays.RAY_QUERY and
		optical_rays.GetGLSL() .. ray_materials.GetAlphaTestGLSL()
		or
		""
	) .. "#define FLUID_SHADOWS 1\n" .. fluid_volumes.GetGLSL() .. air_grid.GetGLSL("gi_data") .. surface_lighting.GetGLSL("lighting_data", optical_rays.RAY_QUERY) .. gi.GetScreenSampleGLSL("lighting_data") .. gi.GetCommonGLSL()
local uniform_buffers = {
	{
		Name = "lighting_data",
		Block = {
			surface_lighting.block,
			gbuffer_layout.block,
			surface_weather.rain_surface_block,
			render3d.last_frame_block,
			{"gi_debug", "int"},
			{"direct_debug", "int"},
			{"indirect_debug", "int"},
			{"reflection_debug", "int"},
			{"ambient_occlusion_tex", "int"},
			{"sky_clouds", "int"},
			{"sky_air", "int"},
			{"sky_alpha", "float"},
			{"sky_from_environment", "int"},
			{"background", "vec4"},
			{"screen_shadows", "int"},
			{"screen_shadows_debug", "int"},
			{"screen_shadow_length", "float"},
			{"screen_shadow_steps", "int"},
			{"thin_specular", "float"},
			{"rough_sky", "float"},
			{"gi_per_pixel", "int"},
			{"caustics_tex", "int"},
			{"direct_diffuse_tex", "int"},
			{"direct_specular_tex", "int"},
		},
		Write = function(self, block)
			surface_weather.WriteRainSurfaceBlock(self, block)
			block.gi_debug = gi.IsDebugGI() and 1 or 0
			block.direct_debug = debug_direct:Get() and 1 or 0
			block.indirect_debug = debug_indirect:Get() and 1 or 0
			block.reflection_debug = debug_reflections:Get() and 1 or 0
			block.sky_clouds = render3d.GetActiveRenderContext() and 1 or 0
			block.sky_air = (
					render3d.GetActiveRenderContext() or
					not render3d.IsPassEnabled("volumetric_fog")
				)
				and
				1 or
				0
			block.sky_alpha = render3d.IsSkyTransparent() and 0 or 1
			block.sky_from_environment = render3d.IsSkyFromProbe() and 1 or 0
			local background = not render3d.GetActiveRenderContext() and atmosphere.GetBackground()
			block.background[0] = background and background.r or 0
			block.background[1] = background and background.g or 0
			block.background[2] = background and background.b or 0
			block.background[3] = background and 1 or 0
			block.screen_shadows = screen_shadows:Get() and 1 or 0
			block.screen_shadows_debug = screen_shadows_debug:Get() and 1 or 0
			block.screen_shadow_length = screen_shadow_length:Get() * render3d.GetViewScale()
			block.screen_shadow_steps = screen_shadow_steps:Get()
			block.thin_specular = thin_specular:Get()
			block.rough_sky = rough_sky:Get()
			block.gi_per_pixel = gi.IsPerPixel() and 1 or 0

			if render3d.IsPassEnabled("ambient_occlusion") then
				block.ambient_occlusion_tex = self:GetTextureIndex(render3d.pipelines.ambient_occlusion_blur:GetFramebuffer(1):GetAttachment("bounce_ao"))
			else
				block.ambient_occlusion_tex = -1
			end

			if caustics.IsLit() then
				block.caustics = 1
				block.caustics_tex = self:GetTextureIndex(
					render3d.pipelines.caustics:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("caustics")
				)
			else
				block.caustics_tex = -1
			end

			if render3d.IsPassEnabled("ray_shadows") and not render3d.IsDenoisingBypassed() then
				block.ray_shadow_tex = self:GetTextureIndex(render3d.pipelines.ray_shadow_filter:GetFramebuffer(1):GetAttachment("ray_shadow_filter"))
			end

			local direct = render3d.pipelines.lighting_direct:GetFramebuffer(1)
			block.direct_diffuse_tex = self:GetTextureIndex(direct:GetAttachment("direct_diffuse"))
			block.direct_specular_tex = self:GetTextureIndex(direct:GetAttachment("direct_specular"))
			return block
		end,
	},
	scene_hits.GetGIUniformBuffer(),
}
local storage_buffers = {
	{binding_index = BINDING_LIGHT_GRID},
	{binding_index = fluid_volume_passes.BINDING_RECORDS},
}
local descriptor_sets = optical_rays.RAY_QUERY and
	scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute") or
	nil
local sampled_images = {
	{
		Name = "light_oct_map",
		Type = "sampler2DArray",
		GetTexture = function()
			return light_occlusion.GetOcclusionTexture()
		end,
	},
	unpack(fluid_volume_passes.GetSampledImages()),
}

local function bind_lights(self, cmd, desc)
	light_grid.Bind(self, cmd, desc, BINDING_LIGHT_GRID)
	fluid_volume_passes.BindRecords(self, desc)

	if optical_rays.RAY_QUERY then
		scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
	end
end

-- Few surfaces are hair, eyes, cloth with sheen or media, but what each of them does with every light is half of the
-- shader, and the registers it takes are taken from every pixel: more than an Apple gpu has, which then goes through
-- memory. So there these surfaces have a pass of their own, and both passes leave the pixels of the other alone
local SPLIT_RARE_SURFACES = not optical_rays.RAY_QUERY and surface_features.HasRareFeatures()

local function get_rare_surfaces_glsl(rare, mark)
	if not SPLIT_RARE_SURFACES then return "" end

	local expression = surface_features.GetRareExpressionGLSL()

	if rare then
		return "{ Surface s = surface; if (!(" .. expression .. ")) return; }"
	end

	return "{ Surface s = surface; if (" .. expression .. ") { " .. (
			mark and
			"mark_rare_tile(pos, size); " or
			""
		) .. "return; } " .. surface_features.GetRemoveRareGLSL() .. " surface = s; }"
end

local function get_direct_shader(rare)
	return compute_helpers.GetScreenHelpersGLSL() .. [[
			static float2 in_uv;
			static int2 in_pixel;
			static float in_view_depth;

			]] .. gbuffer_layout.GetDecodeGLSL("lighting_data") .. surface_weather.GetRainSurfaceGLSL("lighting_data") .. screen_shadow_glsl .. light_glsl .. surface_features.GetDecodeFunctionGLSL() .. screen_reconstruct.GetWorldPosGLSL("lighting_data") .. screen_reconstruct.GetWorldPosFromUVGLSL("lighting_data", {function_name = "get_world_pos_at"}) .. screen_reconstruct.GetGeometricNormalGLSL("lighting_data") .. [[

			void main() {
				int2 pos = ]] .. (
			rare and
			"get_rare_tile_pos(int2(thread_id.xy))" or
			"get_screen_pos()"
		) .. [[;
				int2 size = image_size(out_direct_diffuse);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				in_uv = get_screen_uv(pos, size);
				in_pixel = pos;
				]] .. (
			optical_rays.RAY_QUERY and
			"ray_shadow_pixel = pos;" or
			""
		) .. [[

				float depth = gbuffer_depth(in_uv);

				if (depth == 0.0 || gbuffer_alpha(in_uv) == 0.0) return;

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
				surface.vertex_N = normalize(gbuffer_geometric_normal(int2(in_uv * float2(texture_size(TEXTURE(lighting_data.depth_tex), 0)))));
				decode_surface_features(surface, in_uv, size);
				]] .. get_rare_surfaces_glsl(rare, true) .. [[
				finish_surface_features(surface);
				float3 direct_specular;
				float3 direct_diffuse = get_direct_light(surface, direct_specular);
				out_direct_diffuse[pos] = float4(min(direct_diffuse * get_pre_exposure(), float3(65504.0)), screen_shadow_term);
				// alpha: the direct diffuse light without the albedo, which the next frame's gi weighs emitters against
				out_direct_specular[pos] = float4(min(direct_specular * get_pre_exposure(), float3(65504.0)), min(luminance(direct_diffuse) / max(luminance(surface.albedo), 0.04) * get_pre_exposure(), 65504.0));
			}
		]]
end

local function get_lighting_shader(rare)
	return compute_helpers.GetScreenHelpersGLSL() .. [[
			static int2 in_pixel;

			float2 get_compute_uv() {
				return get_screen_uv(in_pixel, image_size(out_color));
			}

			static float2 in_uv;
			static float in_view_depth;

			static float4 subsurface_diffuse_out = float4(0.0);
			static float3 indirect_diffuse_light = float3(0.0);

			void set_color(float4 value) {
				out_color[in_pixel] = value;
				out_subsurface_diffuse[in_pixel] = subsurface_diffuse_out;
			}

			]] .. gbuffer_layout.GetDecodeGLSL("lighting_data") .. surface_features.GetReflectionRoughnessGLSL() .. surface_weather.GetRainSurfaceGLSL("lighting_data") .. screen_shadow_glsl .. light_glsl .. [[




			]] .. ibl.GetReflectionGLSLCode("lighting_data") .. [[

			// the radiance pass's traced specular already holds the sky and the occluders, without it a reflection is the environment and the probes' light
			float3 get_reflection(float3 normal, float roughness, float3 V, float3 world_pos, float sky_visibility, float3 gi_reflection, float specular_occlusion) {
				if (lighting_data.gi_screen_specular_tex >= 0) return gi_reflection;

				float3 raw_R = reflect(-V, normal);
				float3 R = get_specular_dominant_direction(raw_R, normal, roughness);
				float3 sky_reflection = sample_environment_specular(lighting_data.env_tex, raw_R, normal, roughness);
				float sky_weight = sky_visibility * (1.0 - smoothstep(0.25, max(lighting_data.rough_sky, 0.26), roughness));
				float3 global_reflection = lerp(gi_reflection, sky_reflection, sky_weight);
				return blend_probe_reflections(global_reflection, R, roughness, world_pos) * specular_occlusion;
			}

			float3 get_gi_irradiance(float3 P, float3 N, out float sky_visibility) {
				if (lighting_data.gi_screen_tex < 0) {
					if (sky_occlusion_available()) {
						float weight;
						float4 sky = gi_sample_irradiance(P, N, N, weight);
						// a place half below a roof mirrors more of the roof than of the sky
						sky_visibility = smoothstep(0.25, 1.0, sky.a);
						return sky.rgb;
					}

					sky_visibility = 1.0;
					return sample_environment_irradiance(lighting_data.env_irradiance_tex, N);
				}

				float4 gi = gi_screen_sample(in_uv, N, in_view_depth);
				sky_visibility = gi.a;
				return gi.rgb;
			}

			float3 grade_indirect_diffuse(float3 irradiance) {
				float grey = luminance(irradiance);

				if (grey <= 0.0) return irradiance;

				irradiance = max(float3(grey) + (irradiance - grey) * lighting_data.gi_saturation, float3(0.0));
				float level = grey * get_exposure() / lighting_data.gi_contrast_pivot;

				// pow(0, y) is undefined (nan here) for y <= 0, and a grey too faint for the exposure flushes to 0: gi upsampled from texels that barely match a surface seen edge on
				if (!(level > 0.0)) return irradiance * lighting_data.gi_gain;

				return irradiance * lighting_data.gi_gain * pow(level, lighting_data.gi_contrast - 1.0);
			}

			float4 get_ambient_occlusion(float2 uv) {
				if (lighting_data.ambient_occlusion_tex < 0) return float4(0.0, 0.0, 0.0, 1.0);
				return sample_texture(TEXTURE(lighting_data.ambient_occlusion_tex), uv);
			}

			float3 get_sky_dir(float2 uv) {
				float4 view_pos = mul(float4(uv * 2.0 - 1.0, 1.0, 1.0), lighting_data.inv_projection);
				return normalize(mul((view_pos.xyz / view_pos.w), float3x3(lighting_data.inv_view)));
			}

			static const float BACKGROUND_HEADROOM = ]] .. (
			"%.1f"
		):format(post_source.PRE_EXPOSURE_HEADROOM) .. [[;

			float3 get_sky() {
				float3 sky_dir = get_sky_dir(in_uv);
				float2 sky_texel = 1.0 / float2(image_size(out_color));
				float3 sky_dir_dx = get_sky_dir(in_uv + float2(sky_texel.x, 0.0)) - sky_dir;
				float3 sky_dir_dy = get_sky_dir(in_uv + float2(0.0, sky_texel.y)) - sky_dir;
				float3 sun_dir = get_primary_sun_direction();
				float3 sky_color_output = float3(0.0);

				if (lighting_data.sky_from_environment != 0) {
					return sample_environment_specular(lighting_data.env_tex, sky_dir, sky_dir, 0.0);
				}

				]] .. atmosphere.GetGLSLMainCode(
			"sky_dir",
			"sun_dir",
			"lighting_data.camera_position.xyz",
			{
				clouds = "lighting_data.sky_clouds != 0",
				air = "lighting_data.sky_air != 0",
				dir_dx = "sky_dir_dx",
				dir_dy = "sky_dir_dy",
			}
		) .. [[

				return max(sky_color_output, float3(0.0));
			}

			]] .. surface_features.GetDecodeFunctionGLSL() .. [[

			float get_thin_feature(float view_depth, float3 N) {
				int2 size = texture_size(TEXTURE(lighting_data.depth_tex), 0);
				float thin = 0.0;

				for (int axis = 0; axis < 2; axis++) {
					int2 step_pixel = axis == 0 ? int2(1, 0) : int2(0, 1);
					bool differs[2];

					for (int side = 0; side < 2; side++) {
						int2 p = clamp(in_pixel + step_pixel * (side == 0 ? -1 : 1), int2(0), size - 1);
						float d = gbuffer_depth(p);
						float neighbour_depth = d <= 0.0 ? 1e6 : -(lighting_data.inv_projection[2][2] * d + lighting_data.inv_projection[3][2]) / (lighting_data.inv_projection[2][3] * d + lighting_data.inv_projection[3][3]);
						differs[side] = abs(neighbour_depth - view_depth) > view_depth * 0.03 || dot(N, gbuffer_normal(p)) < 0.9;
					}

					if (differs[0] && differs[1]) thin = 1.0;
				}

				return thin;
			}

			float3 get_caustic_light_direction(float3 P, float3 N) {
				float3 sum = float3(0.0);
				float2 uv = float2(dot(P, lighting_data.caustic_sun_u.xyz), dot(P, lighting_data.caustic_sun_v.xyz));

				for (int k = 0; k < lighting_data.caustic_caster_count; k++) {
					float4 meta = lighting_data.caustic_rects[k * 2 + 1];
					float4 rect = lighting_data.caustic_rects[k * 2];
					lights_t light = scene_light(lighting_data.lights, int(meta.z));
					float3 L;
					float attenuation;

					float inside;

					if (meta.w > 0.5) {
						float angle = acos(clamp(rect.w, -1.0, 1.0));
						inside = smoothstep(cos(min(angle * 2.0 + 0.3, 3.14159265359)), rect.w, dot(normalize(P - light.position.xyz), rect.xyz));
					} else {
						float2 outside = max(max(rect.xy - uv, uv - rect.zw), float2(0.0));
						inside = 1.0 - smoothstep(0.0, 0.5 * max(rect.z - rect.x, rect.w - rect.y), length(outside));
					}

					if (inside <= 0.0 || !get_light_vector_and_attenuation(light, P, L, attenuation) || dot(L, N) <= 0.0) continue;

					sum += L * luminance(light.color.rgb) * light.color.a * attenuation * inside;
				}

				return dot(sum, sum) > 0.0 ? normalize(sum) : N;
			}

			float3 get_indirect_light(in Surface s)
			{
				float sky_visibility;
				float3 irradiance = get_gi_irradiance(s.world_pos, s.N, sky_visibility);
				float3 reflection_gi = irradiance;

				if (lighting_data.gi_screen_specular_tex >= 0) reflection_gi = gi_screen_specular_sample(in_uv, s.N, in_view_depth, gbuffer_reflection_roughness(in_pixel)).rgb / get_pre_exposure();
				
				float4 screen_gi = get_ambient_occlusion(in_uv);
				float open = 1.0 - s.occlusion;
				// what the screen sees may be the same pit
				float ambient_occlusion = min(screen_gi.a, open);
				float3 reflection = get_reflection(s.N, s.perceptual_roughness, s.V, s.world_pos, sky_visibility, reflection_gi, SpecularOcclusion(s.NdotV, ambient_occlusion, s.perceptual_roughness));
				float3 sky_light = get_sky_light_from(s.world_pos, lighting_data.env_position.xyz);
				irradiance *= sky_light;
				reflection *= sky_light;
				float3 bounce = screen_gi.rgb / get_pre_exposure();

				float4 brdf_lut = sample_texture(TEXTURE(lighting_data.brdf_lut_tex), float2(s.NdotV, s.perceptual_roughness));
				float2 envBRDF = brdf_lut.rg;
				float3 specular_albedo = (s.F0 * envBRDF.x + F90(s.F0) * envBRDF.y) * GGXEnergyCompensation(s.F0, envBRDF);
				float3 kD_ambient = max(1.0 - specular_albedo, float3(0.0)) * (1.0 - s.metallic);
				float3 ambient_diffuse = kD_ambient * grade_indirect_diffuse(lighting_data.gi_per_pixel != 0 ? irradiance : irradiance * screen_gi.a + bounce) * EON_directional_albedo(s.albedo, s.diffuse_roughness, s.NdotV);

				if (s.occlusion > 0.0) ambient_diffuse *= occluded_ambient(lighting_data.gi_per_pixel != 0 ? open : saturate(open / max(screen_gi.a, 1e-3)), s.albedo);

				float3 caustic_specular = float3(0.0);

				if (lighting_data.caustics_tex >= 0) {
					float3 caustic = fetch_texel(TEXTURE(lighting_data.caustics_tex), in_pixel, 0).rgb / get_pre_exposure();

					if (caustic.r + caustic.g + caustic.b > 0.0) {
						// photons keep no direction, they shade as light from about the lights whose photons cover the pixel
						float3 L = get_caustic_light_direction(s.world_pos, s.N);
						L = normalize(L + s.N * max(0.1 - dot(s.N, L), 0.0));
						float NoL = saturate(dot(s.N, L));
						float3 H = normalize(s.V + L);
						ambient_diffuse += Fd_EON(s.albedo, s.diffuse_roughness, NoL, s.NdotV, dot(L, s.V)) * kD_ambient * GGXDiffuseCoupling(s.F0, sample_texture(TEXTURE(lighting_data.brdf_lut_tex), float2(NoL, s.perceptual_roughness)).rg, brdf_lut.ba) * caustic;
						caustic_specular = D_GGXAlpha(s.roughness_alpha, saturate(dot(s.N, H))) * V_SmithGGXCorrelated(s.roughness_alpha, s.NdotV, NoL) * F_Surface(s.F0, 0.04 * s.specular, s.metallic, saturate(dot(L, H))) * GGXEnergyCompensation(s.F0, envBRDF) * caustic;
					}
				}

				float3 ambient_specular = reflection * specular_albedo + caustic_specular;
				ambient_specular *= lerp(1.0, lighting_data.thin_specular, get_thin_feature(in_view_depth, s.geometric_N));

				]] .. surface_features.GetIndirectGLSL() .. [[

				// a coat lies over the pits of a surface
				ambient_occlusion = screen_gi.a;
				]] .. surface_features.GetIndirectLayerGLSL() .. [[

				indirect_diffuse_light = ambient_diffuse;

				return ambient_diffuse + ambient_specular;
			}


			]] .. screen_reconstruct.GetWorldPosGLSL("lighting_data") .. [[

			]] .. screen_reconstruct.GetWorldPosFromUVGLSL("lighting_data", {function_name = "get_world_pos_at"}) .. [[

			]] .. screen_reconstruct.GetGeometricNormalGLSL("lighting_data") .. [[

			float3 get_view_normal(float3 world_pos) {
				return normalize(lighting_data.camera_position.xyz - world_pos);
			}

			void main() {
				int2 pos = ]] .. (
			rare and
			"get_rare_tile_pos(int2(thread_id.xy))" or
			"get_screen_pos()"
		) .. [[;
				int2 size = image_size(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;
				in_pixel = pos;
				in_uv = get_compute_uv();

				float depth = gbuffer_depth(in_uv);

				if (depth == 0.0) {
					if (lighting_data.background.a != 0.0) {
						set_color(float4(lighting_data.background.rgb / BACKGROUND_HEADROOM, 1.0));
						return;
					}

					set_color(float4(min(get_sky() * get_pre_exposure(), float3(65504.0)), lighting_data.sky_alpha));
					return;
				}

				float alpha = gbuffer_alpha(in_uv);

				if (alpha == 0.0) {
					set_color(float4(0.0, 0.0, 0.0, 0.0));
					return;
				}

				in_view_depth = -(lighting_data.inv_projection[2][2] * depth + lighting_data.inv_projection[3][2]) / (lighting_data.inv_projection[2][3] * depth + lighting_data.inv_projection[3][3]);
				float3 world_pos = get_world_pos(depth);
				float3 V = get_view_normal(world_pos);
				float3 N = bend_normal_to_view(gbuffer_normal(in_uv), V);


				float NdotV = max(dot(N, V), 0.001);
				float3 geometric_N = get_geometric_normal(int2(in_uv * float2(texture_size(TEXTURE(lighting_data.depth_tex), 0))), world_pos, depth, V);

				Surface surface;
				surface.NdotV = NdotV;
				surface.world_pos = world_pos;
				surface.V = V;
				surface.N = N;
				surface.geometric_N = geometric_N;
				decode_surface_features(surface, in_uv, size);
				]] .. get_rare_surfaces_glsl(rare) .. [[
				finish_surface_features(surface);

				float4 direct_diffuse_term = fetch_texel(TEXTURE(lighting_data.direct_diffuse_tex), pos, 0);
				float3 direct_diffuse = direct_diffuse_term.rgb / get_pre_exposure();
				float3 direct_specular = fetch_texel(TEXTURE(lighting_data.direct_specular_tex), pos, 0).rgb / get_pre_exposure();
				screen_shadow_term = direct_diffuse_term.a;
				float3 direct = direct_diffuse + direct_specular;

				if (lighting_data.screen_shadows_debug != 0) {
					set_color(float4(float3(screen_shadow_term * 0.1 * lighting_data.primary_sun_illuminance * get_pre_exposure()), 1.0));
					return;
				}

				if (lighting_data.direct_debug != 0) {
					set_color(float4(min(direct * get_pre_exposure(), float3(65504.0)), 1.0));
					return;
				}

				float3 indirect = get_indirect_light(surface);

				if (lighting_data.indirect_debug != 0) {
					set_color(float4(min(indirect * get_pre_exposure(), float3(65504.0)), 1.0));
					return;
				}
				float3 color = direct + indirect + surface.emissive;

				{
					Surface s = surface;
					float3 compose_color = color;
					]] .. surface_features.GetComposeGLSL() .. [[
					color = compose_color;
				}

				// what is occluded is smaller than the way light goes below the skin, which would blur it away: it keeps its own light
				if (surface.subsurface > 0.0) {
					float3 diffuse_albedo = max(surface.albedo, float3(]] .. string.format("%.3f", render3d.SUBSURFACE_MIN_ALBEDO) .. [[));
					subsurface_diffuse_out = float4(min((direct_diffuse + indirect_diffuse_light) * get_pre_exposure() / diffuse_albedo, float3(65504.0)), surface.subsurface * (1.0 - surface.occlusion * (surface.eye > 0.0 ? 0.7 : 1.0)));
				}

				if (lighting_data.gi_debug != 0) {
					float debug_sky_visibility;
					color = get_gi_irradiance(world_pos, N, debug_sky_visibility);
				}

				if (lighting_data.reflection_debug != 0) {
					color = gi_screen_specular_sample(in_uv, N, in_view_depth, surface.perceptual_roughness).rgb / get_pre_exposure();
				}

				set_color(float4(min(color * get_pre_exposure(), float3(65504.0)), alpha));
			}
		]]
end

local function get_direct_framebuffer()
	return render3d.pipelines.lighting_direct:GetFramebuffer(1)
end

local tiled_storage_buffers = table.copy(storage_buffers)
local tiled_declarations = light_declarations

if SPLIT_RARE_SURFACES then
	table.insert(tiled_storage_buffers, {binding_index = BINDING_RARE_TILES})
	tiled_declarations = tiled_declarations .. rare_tiles.GetGLSL(BINDING_RARE_TILES)
end

local pipelines = {
	{
		Name = "lighting_direct",
		ComputePass = true,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"direct_diffuse", "rgba"}},
			{"r16g16b16a16_sfloat", {"direct_specular", "rgba"}},
		},
		FramebufferCount = 1,
		StorageImages = {
			{
				Name = "out_direct_diffuse",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "direct_diffuse",
				-- also for the pass of the rare surfaces to write it again
				DstStage = SPLIT_RARE_SURFACES and "all_commands" or "compute",
			},
			{
				Name = "out_direct_specular",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "direct_specular",
				-- also for the pass of the rare surfaces to write it again
				DstStage = SPLIT_RARE_SURFACES and "all_commands" or "compute",
			},
		},
		StorageBuffers = tiled_storage_buffers,
		DescriptorSets = descriptor_sets,
		OnPreDraw = function(self, cmd, frame, desc)
			if not render3d.AreLightsOverridden() then light_occlusion.Draw(cmd) end

			bind_lights(self, cmd, desc)

			if SPLIT_RARE_SURFACES then
				local size = get_direct_framebuffer()
				rare_tiles.Clear(cmd, size.width, size.height)
				rare_tiles.Bind(self, desc, BINDING_RARE_TILES)
			end
		end,
		SampledImages = sampled_images,
		UniformBuffers = uniform_buffers,
		CustomDeclarations = [[
			]] .. tiled_declarations,
		Shader = get_direct_shader(false),
	},
	{
		Name = "lighting",
		ComputePass = true,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
			{"r16g16b16a16_sfloat", {"subsurface_diffuse", "rgba"}},
		},
		FramebufferCount = 1,
		StorageImages = {
			{
				Name = "out_color",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "color",
				DstStage = "fragment",
			},
			{
				Name = "out_subsurface_diffuse",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "subsurface_diffuse",
				DstStage = "compute",
			},
		},
		StorageBuffers = storage_buffers,
		DescriptorSets = descriptor_sets,
		OnPreDraw = function(self, cmd, frame, desc)
			bind_lights(self, cmd, desc)
		end,
		SampledImages = sampled_images,
		UniformBuffers = uniform_buffers,
		CustomDeclarations = [[
			]] .. light_declarations,
		Shader = get_lighting_shader(false),
	},
	{
		Name = "lighting_albedo",
		Fallback = true,
		ComputePass = true,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
		},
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
		UniformBuffers = {
			{
				Name = "fallback_data",
				Block = {
					gbuffer_layout.block,
					post_source.pre_exposure_block,
					{"unexposed_scale", "float"},
				},
				Write = function(self, block)
					block.unexposed_scale = post_source.UNEXPOSED_SDR_WHITE
					return block
				end,
			},
		},
		Shader = compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("fallback_data") .. post_source.GetPreExposureGLSL("fallback_data") .. [[
			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float2 uv = get_screen_uv(pos, size);

				float scale = fallback_data.pre_exposure_tex == -1 ? fallback_data.unexposed_scale : ]] .. string.format("%.1f", render3d.EMISSIVE_REFERENCE_LUMINANCE) .. [[ * get_pre_exposure();

				if (gbuffer_depth(uv) == 0.0) {
					out_color[pos] = float4(float3(0.5 * scale), 1.0);
					return;
				}

				float alpha = gbuffer_alpha(uv);
				float3 color = (gbuffer_albedo(uv) + gbuffer_emissive(uv)) * scale;
				out_color[pos] = float4(min(color, float3(65504.0)), alpha);
			}
		]],
	},
}

if SPLIT_RARE_SURFACES then
	-- draws into what the pass of the other surfaces drew into
	local function insert_rare_pipeline(index, shader)
		local config = pipelines[index]
		local storage_images = {}

		for i, image in ipairs(config.StorageImages) do
			storage_images[i] = {
				Name = image.Name,
				Format = image.Format,
				Access = image.Access,
				GetTexture = function()
					return render3d.pipelines[config.Name]:GetFramebuffer(1):GetAttachment(image.Attachment)
				end,
				DstStage = image.DstStage,
			}
		end

		table.insert(
			pipelines,
			index + 1,
			{
				Name = config.Name .. "_rare",
				ComputePass = true,
				StorageImages = storage_images,
				StorageBuffers = tiled_storage_buffers,
				OnPreDraw = function(self, cmd, frame, desc)
					bind_lights(self, cmd, desc)
					rare_tiles.Bind(self, desc, BINDING_RARE_TILES)
					rare_tiles.Finish(cmd)
				end,
				OnDraw = function(self, cmd, fb, frame, desc)
					rare_tiles.Dispatch(self, cmd, desc)
				end,
				SampledImages = sampled_images,
				UniformBuffers = uniform_buffers,
				CustomDeclarations = tiled_declarations,
				Shader = shader,
			}
		)
	end

	insert_rare_pipeline(2, get_lighting_shader(true))
	insert_rare_pipeline(1, get_direct_shader(true))
end

return RenderPass.RegisterPass{
	Name = "lighting",
	Group = "lighting",
	Requires = {"gbuffer"},
	After = {"gbuffer"},
	SceneColorFramebuffer = function()
		if not render3d.IsPassEnabled("lighting") then
			return render3d.pipelines.lighting_albedo:GetFramebuffer(1)
		end

		return render3d.pipelines.lighting:GetFramebuffer(1)
	end,
	Pipelines = pipelines,
}
