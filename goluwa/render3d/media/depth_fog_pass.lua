local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local depth_fog = import("goluwa/render3d/media/depth_fog.lua")

local function is_needed()
	return not render3d.IsPassEnabled("volumetric_fog")
end

return RenderPass.RegisterPass{
	Name = "depth_fog",
	Group = "volumetrics",
	ShouldDraw = is_needed,
	SceneColorFramebuffer = function()
		return is_needed() and
			render3d.IsPassEnabled("depth_fog") and
			render3d.pipelines.depth_fog:GetFramebuffer() or
			nil
	end,
	Pipelines = {
		{
			Name = "depth_fog",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			UniformBuffers = {
				{
					Name = "fog_data",
					Block = {
						render3d.camera_block,
						gbuffer_layout.block,
						atmosphere.GetBlockLayout(),
						post_source.pre_exposure_block,
						{"source_tex", "int"},
						{"water_distance_tex", "int"},
						{"primary_sun_illuminance", "float"},
						{"background", "int"},
					},
					Write = function(self, block)
						local lights = render3d.GetLights()
						atmosphere.WriteBlock(
							self,
							block,
							render3d.GetCamera():GetPosition(),
							directional_shadows.GetPrimarySunDirection(lights)
						)
						block.primary_sun_illuminance = directional_shadows.GetPrimarySunIlluminance(lights)
						block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("depth_fog"))
						block.background = atmosphere.GetBackground() and 1 or 0
						block.water_distance_tex = -1

						if
							render3d.IsWaterEnabled() and
							render3d.IsPassEnabled("water") and
							render3d.pipelines.water.framebuffers
						then
							block.water_distance_tex = self:GetTextureIndex(
								render3d.pipelines.water:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("water_distance")
							)
						end

						return block
					end,
				},
			},
			Shader = atmosphere.GetGLSLDefines("fog_data", "fog_data.primary_sun_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. post_source.GetPreExposureGLSL("fog_data") .. depth_fog.GetGLSL() .. [[
				void main() {
					if (!pass_init()) return;

					float4 scene = sample_texture(TEXTURE(fog_data.source_tex), in_uv);
					float depth = sample_texture(TEXTURE(fog_data.depth_tex), in_uv).r;

					if (fog_data.background != 0 && depth <= 0.0) {
						set_color(scene);
						return;
					}

					float4 view = mul(float4(in_uv * 2.0 - 1.0, max(depth, 1e-7), 1.0), fog_data.inv_projection);
					float3 to_surface = mul(view.xyz / view.w, float3x3(fog_data.inv_view));
					float water = fog_data.water_distance_tex != -1 ? sample_texture(TEXTURE(fog_data.water_distance_tex), in_uv).b : -1.0;
					bool is_sky = depth <= 0.0 && water < 0.0;

					if (water >= 0.0 && (depth <= 0.0 || water < length(to_surface))) to_surface = normalize(to_surface) * water;

					if (is_sky) to_surface = normalize(to_surface) * 1e9;

					float3 transmittance;
					float3 scattered = get_depth_fog(fog_data.camera_position.xyz, to_surface, is_sky, transmittance);
					set_color(float4(min(scene.rgb * transmittance + scattered * get_pre_exposure(), float3(65504.0)), scene.a));
				}
			]],
		},
	},
}
