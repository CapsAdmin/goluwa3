local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local assets = import("goluwa/assets.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local dlss = import("goluwa/render3d/aa/dlss.lua")
local ngx = import("goluwa/bindings/ngx.lua")
local rcas = import("goluwa/render3d/aa/rcas.lua")
local inputs = {}

local function is_enabled()
	return render3d.IsAntiAliasingEnabled("dlss") or
		render3d.IsAntiAliasingEnabled("dlss_rr")
end

local function is_ray_reconstruction()
	return render3d.IsAntiAliasingEnabled("dlss_rr")
end

local function get_hit_distance_texture()
	if not render3d.IsPassEnabled("radiance") then return nil end

	local candidates = render3d.pipelines.radiance_candidates

	if not candidates.framebuffers then return nil end

	return candidates:GetFramebuffer(1):GetAttachment("restir_candidate_distance")
end

local function get_specular_motion_texture()
	if not render3d.IsPassEnabled("radiance") then return nil end

	local candidates = render3d.pipelines.radiance_candidates

	if not candidates.framebuffers then return nil end

	return candidates:GetFramebuffer(1):GetAttachment("restir_candidate_specular_motion")
end

local function guide_attachment(index)
	return render3d.pipelines.dlss_guides:GetFramebuffer():GetAttachment(index)
end

return RenderPass.RegisterPass{
	Name = "dlss",
	Group = "anti aliasing",
	ShouldDraw = is_enabled,
	SceneColorFramebuffer = function()
		if not is_enabled() or dlss.show_input:Get() then return nil end

		if render3d.pipelines.dlss_sharpen.is_enabled() then
			return render3d.pipelines.dlss_sharpen:GetFramebuffer()
		end

		return render3d.pipelines.dlss:GetFramebuffer()
	end,
	Pipelines = {
		{
			Name = "dlss_guides",
			ComputePass = true,
			StorageImages = {
				{Attachment = "diffuse_albedo"},
				{Attachment = "specular_albedo"},
				{Attachment = "normal_roughness"},
				{Attachment = "specular_motion"},
				{Attachment = "specular_hit_distance"},
				{Attachment = "diffuse_hit_distance"},
				{Attachment = "emissive"},
			},
			Resolution = "internal",
			IsEnabled = is_ray_reconstruction,
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"diffuse_albedo", "rgba"}},
				{"r16g16b16a16_sfloat", {"specular_albedo", "rgba"}},
				{"r16g16b16a16_sfloat", {"normal_roughness", "rgba"}},
				{"r16g16_sfloat", {"specular_motion", "rg"}},
				{"r32_sfloat", {"specular_hit_distance", "r"}},
				{"r32_sfloat", {"diffuse_hit_distance", "r"}},
				{"r16g16b16a16_sfloat", {"emissive", "rgba", post_source.PRE_EXPOSURE_HEADROOM}},
			},
			UniformBuffers = {
				{
					Name = "guide_data",
					Block = {
						render3d.camera_block,
						render3d.prev_camera_block,
						gbuffer_layout.block,
						post_source.pre_exposure_block,
						{"brdf_lut_tex", "int"},
						{"hit_distance_tex", "int"},
						{"specular_motion_tex", "int"},
					},
					Write = function(self, block)
						local hit_distance = get_hit_distance_texture()
						block.hit_distance_tex = hit_distance and self:GetTextureIndex(hit_distance) or -1
						local specular_motion = get_specular_motion_texture()
						block.specular_motion_tex = specular_motion and self:GetTextureIndex(specular_motion) or -1
						block.brdf_lut_tex = self:GetTextureIndex(assert(assets.GetTexture("textures/render/brdf_lut.lua")))
						return post_source.WritePreExposureBlock(self, block)
					end,
				},
			},
			Shader = glsl_common.GetLuminanceGLSL() .. ibl.GetBRDFGLSLCode() .. gbuffer_layout.GetDecodeGLSL("guide_data") .. post_source.GetPreExposureGLSL("guide_data") .. [[
			void main() {
				if (!pass_init()) return;
				int2 pixel = pass_pixel;
				float depth = gbuffer_depth(pixel);

				if (depth == 0.0) {
					set_diffuse_albedo(float4(0.0));
					set_specular_albedo(float4(0.0));
					set_normal_roughness(float4(0.0, 0.0, 1.0, 1.0));
					set_specular_motion(float2(0.0));
					set_specular_hit_distance(0.0);
					set_diffuse_hit_distance(0.0);
					set_emissive(float4(0.0));
					return;
				}

				float2 uv = (float2(pixel) + 0.5) / guide_data.render_size;
				float4 view_position = mul(float4(uv * 2.0 - 1.0, depth, 1.0), guide_data.inv_projection);
				float3 V = normalize(-view_position.xyz / view_position.w);
				float3 N = gbuffer_normal(pixel);
				float3 albedo = gbuffer_albedo(pixel);
				float metallic = gbuffer_metallic(pixel);
				float perceptual_roughness = sqrt(gbuffer_roughness(pixel));
				float NoV = clamp(dot(mul(N, float3x3(guide_data.view)), V), 0.001, 1.0);
				float3 F0 = lerp(float3(0.04), albedo, metallic);
				float2 env_brdf = sample_texture(TEXTURE(guide_data.brdf_lut_tex), float2(NoV, perceptual_roughness)).rg;
				float3 specular = (F0 * env_brdf.x + float3(F90(F0)) * env_brdf.y) * GGXEnergyCompensation(F0, env_brdf);
				set_diffuse_albedo(float4(albedo * max(1.0 - specular, float3(0.0)) * (1.0 - metallic), 1.0));
				set_specular_albedo(float4(specular, 1.0));
				set_emissive(float4(gbuffer_emissive(pixel) * get_pre_exposure(), 1.0));
				set_normal_roughness(float4(N, perceptual_roughness));
				float2 hit_distances = guide_data.hit_distance_tex != -1 ? fetch_texel(TEXTURE(guide_data.hit_distance_tex), int2(uv * float2(texture_size(TEXTURE(guide_data.hit_distance_tex), 0))), 0).rg : float2(0.0);
				set_specular_hit_distance(hit_distances.x);
				set_diffuse_hit_distance(hit_distances.y);
				float hit_distance = hit_distances.x;

				if (hit_distance <= 0.0) hit_distance = 1000.0;

				float3 view_position_3d = view_position.xyz / view_position.w;
				float view_distance = length(view_position_3d);
				float3 image_position = (mul(float4(view_position_3d / view_distance * (view_distance + hit_distance), 1.0), guide_data.inv_view)).xyz;

				if (guide_data.specular_motion_tex != -1) {
					float3 hit_motion = fetch_texel(TEXTURE(guide_data.specular_motion_tex), int2(uv * float2(texture_size(TEXTURE(guide_data.specular_motion_tex), 0))), 0).xyz;
					image_position -= hit_motion - 2.0 * dot(hit_motion, N) * N;
				}

				float4 previous_clip = mul((mul(float4(image_position, 1.0), guide_data.prev_view)), guide_data.prev_projection);
				set_specular_motion(uv - (previous_clip.xy / previous_clip.w * 0.5 + 0.5));
			}
		]],
		},
		{
			Name = "dlss_motion",
			ComputePass = true,
			StorageImages = {{Attachment = "motion"}},
			Resolution = "internal",
			IsEnabled = is_enabled,
			ColorFormat = {{"r16g16_sfloat", {"motion", "rg"}}},
			UniformBuffers = {
				{
					Name = "motion_data",
					Block = {
						render3d.camera_block,
						render3d.prev_camera_block,
						gbuffer_layout.block,
					},
				},
			},
			-- the gbuffer writes no velocity where nothing was drawn, so the sky is reprojected here as a direction, like taa does
			Shader = gbuffer_layout.GetDecodeGLSL("motion_data") .. [[
			void main() {
				if (!pass_init()) return;
				int2 pixel = pass_pixel;

				if (gbuffer_depth(pixel) > 0.0) {
					set_motion(fetch_texel(TEXTURE(motion_data.velocity_tex), pixel, 0).xy);
					return;
				}

				float2 uv = (float2(pixel) + 0.5) / motion_data.render_size;
				float4 view_position = mul(float4(uv * 2.0 - 1.0, 0.5, 1.0), motion_data.inv_projection);
				float3 direction = mul(float4(view_position.xyz / view_position.w, 0.0), motion_data.inv_view).xyz;
				float4 previous_clip = mul(mul(float4(direction, 0.0), motion_data.prev_view), motion_data.prev_projection);
				set_motion(uv - (previous_clip.xy / previous_clip.w * 0.5 + 0.5));
			}
		]],
		},
		{
			Name = "dlss",
			ComputePass = true,
			IsEnabled = is_enabled,
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			FramebufferCount = 1,
			StorageImages = {
				{
					Name = "dlss_output",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "color",
					DstStage = {"compute", "fragment"},
				},
			},
			Shader = [[
			void main() {
			}
		]],
			OnDraw = function(self, cmd, fb, frame, desc)
				local camera = render3d.GetCamera()
				local viewport = camera:GetViewport()
				local jitter = camera:GetJitter()
				local color = render3d.GetSceneColor("dlss")
				local output = fb:GetAttachment("color")
				local ray_reconstruction = is_ray_reconstruction()
				inputs.render_width = color:GetWidth()
				inputs.render_height = color:GetHeight()
				inputs.output_width = output:GetWidth()
				inputs.output_height = output:GetHeight()
				inputs.color = color
				inputs.depth = gbuffer_layout.GetDepthTexture()
				inputs.motion = render3d.pipelines.dlss_motion:GetFramebuffer():GetAttachment("motion")
				inputs.output = output
				inputs.jitter_x = jitter.x * inputs.render_width / viewport.w
				inputs.jitter_y = jitter.y * inputs.render_height / viewport.h
				inputs.reset = render3d.IsAAHistoryDropped()
				inputs.motion_scale_x = -inputs.render_width
				inputs.motion_scale_y = -inputs.render_height

				if ray_reconstruction then
					inputs.diffuse_albedo = guide_attachment(1)
					inputs.specular_albedo = guide_attachment(2)
					inputs.normals = guide_attachment(3)
					inputs.specular_motion = guide_attachment(4)
					inputs.specular_hit_distance = guide_attachment(5)
					inputs.diffuse_hit_distance = guide_attachment(6)
					inputs.emissive = guide_attachment(7)
					inputs.color_before_transparency = render3d.pipelines.dlss_layers:GetFramebuffer():GetAttachment("color")
				end

				dlss.Evaluate(
					cmd,
					ray_reconstruction and ngx.Feature.RayReconstruction or ngx.Feature.SuperSampling,
					inputs
				)
			end,
		},
		rcas.BuildPass{
			name = "dlss_sharpen",
			get_source_texture = function()
				return render3d.pipelines.dlss:GetFramebuffer():GetAttachment("color")
			end,
		},
	},
}
