local render3d = import("goluwa/render3d/render3d.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local screen_refraction = import("goluwa/render3d/translucent/screen_refraction.lua")
local mirage = import("goluwa/render3d/media/mirage.lua")
local GROUND_TAPS = 8
local GROUND_SEARCH_START = 0.25
local SKY_DISTANCE = 5000
local CELL_PIXELS = 4
return RenderPass.RegisterPass{
	Name = "mirage_shimmer",
	Group = "mirage",
	ShouldDraw = post_source.IsMirageActive,
	SceneColorFramebuffer = function()
		return post_source.IsMirageActive() and
			render3d.IsPassEnabled("mirage_shimmer") and
			render3d.pipelines.mirage_shimmer:GetFramebuffer() or
			nil
	end,
	Pipelines = {
		{
			Name = "mirage_shimmer",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			UniformBuffers = {
				{
					Name = "shimmer_data",
					Block = {
						render3d.camera_block,
						gbuffer_layout.block,
						mirage.block,
						{"source_tex", "int"},
						{"heat_tex", "int"},
					},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("mirage_shimmer"))
						block.heat_tex = self:GetTextureIndex(post_source.GetMirageHeatTexture())
						return block
					end,
				},
			},
			Shader = glsl_common.GetNoiseGLSL() .. gbuffer_layout.GetDecodeGLSL("shimmer_data") .. screen_reconstruct.GetWorldPosFromUVGLSL("shimmer_data") .. screen_reconstruct.GetViewRayFromUVGLSL("shimmer_data") .. screen_refraction.GetGLSL("shimmer_data") .. mirage.GetGLSL("shimmer_data") .. [[
				int2 render_pixel(float2 uv) {
					int2 size = texture_size(TEXTURE(shimmer_data.depth_tex), 0);
					return clamp(int2(uv * float2(size)), int2(0), size - 1);
				}

				void main() {
				if (!pass_init()) return;
					float2 uv = in_uv;
					float4 scene = sample_texture(TEXTURE(shimmer_data.source_tex), uv);
					int2 pixel = render_pixel(uv);
					float depth = gbuffer_depth(pixel);
					float3 camera = shimmer_data.camera_position;
					float3 target = depth > 0.0 ? get_world_pos(uv, depth) : camera + get_view_ray(uv) * (]] .. SKY_DISTANCE .. [[.0 * shimmer_data.view_scale);
					float heat = fetch_texel(TEXTURE(shimmer_data.heat_tex), pixel, 0).r;
					float3 ground = target;
					float3 normal = heat > 0.0 ? gbuffer_geometric_normal(pixel) : float3(0.0, 1.0, 0.0);

					if (heat <= 0.0) {
						for (int i = 0; i < ]] .. GROUND_TAPS .. [[; i++) {
							float3 below = screen_refraction_project(target - float3(0.0, ]] .. GROUND_SEARCH_START .. [[ * exp2(float(i)) * shimmer_data.view_scale, 0.0));

							if (!screen_refraction_on_screen(below.xy)) break;

							int2 tap = render_pixel(below.xy);
							float tap_heat = fetch_texel(TEXTURE(shimmer_data.heat_tex), tap, 0).r;

							if (tap_heat <= 0.0) continue;

							heat = tap_heat;
							ground = get_world_pos(below.xy, gbuffer_depth(tap));
							normal = gbuffer_geometric_normal(tap);
							break;
						}
					}

					float camera_height = dot(camera - ground, normal);

					if (heat <= 0.0 || camera_height <= 0.0) {
						set_color(scene);
						return;
					}

					float range = distance(camera, target);
					float meters = 1.0 / shimmer_data.view_scale;
					float angle = mirage_arrival_angle(mirage_path_cn2(heat, camera_height * meters, max(dot(target - ground, normal), 0.0) * meters, range * meters));
					float footprint = range * 2.0 / (abs(shimmer_data.projection[1][1]) * float(texture_size(TEXTURE(shimmer_data.source_tex), 0).y));
					float eddy_size = ]] .. string.format("%.9g", mirage.EDDY_SIZE) .. [[ * shimmer_data.view_scale;
					float3 eddy = (camera + (target - camera) * (distance(camera, ground) / range) - mirage_drift(mirage_convective_velocity(heat))) / max(eddy_size, ]] .. CELL_PIXELS .. [[.0 * footprint);
					float2 wobble = float2(mirage_noise(eddy), mirage_noise(eddy + float3(17.3, 41.1, 7.7))) * angle * min(eddy_size / footprint, 1.0);
					set_color(sample_texture(TEXTURE(shimmer_data.source_tex), uv + wobble * float2(shimmer_data.projection[0][0], shimmer_data.projection[1][1]) * 0.5));
				}
			]],
		},
	},
}
