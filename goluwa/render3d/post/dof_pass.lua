local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local system = import("goluwa/system.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local pvars = import("goluwa/cli/pvars.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local exposure_model = import("goluwa/render3d/post/exposure.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local View = import("goluwa/render3d/core/view.lua")
local lens = import("goluwa/render3d/post/lens.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local lens_flare = import("goluwa/render3d/post/lens_flare.lua")
local SAMPLES = 32
local SENSOR_HEIGHT_MM = 24
local MIN_FOCUS = 0.3
local FAR_FOCUS = 1000
local FOCUS_SECONDS = 0.15
pvars.StartGroup("Post", "Camera effects", {store = false, prefix = "dof_"})
local enabled = pvars.Setup2{
	key = "r_dof",
	default = false,
	help = "depth of field from the aperture the camera would pick for the exposure, focused on what the centre of the screen looks at",
}
local max_radius = pvars.Setup2{
	key = "r_dof_max",
	default = 24,
	min = 2,
	max = 64,
	help = "the largest blur radius in pixels",
}
pvars.EndGroup()
local focus_distance = FAR_FOCUS

local function is_not_ignored(entity, ignored)
	return not ignored or (entity ~= ignored and not entity:ContainsParent(ignored))
end

local function update_focus()
	local view = View.GetActive()
	local hit = raycast.CastClosestFromCamera(render3d.GetCamera(), is_not_ignored, view and view.Ignore)
	local scale = render3d.GetViewScale()
	local target = hit and math.max(hit.distance, MIN_FOCUS * scale) or FAR_FOCUS * scale
	focus_distance = math.lerp(
		1 - math.exp(-system.GetUnscaledFrameTime() / FOCUS_SECONDS),
		focus_distance,
		target
	)
	return focus_distance
end

return RenderPass.RegisterPass{
	Name = "dof",
	Group = "post processing",
	EnabledVar = enabled,
	SceneColorFramebuffer = function()
		return render3d.IsPassEnabled("dof") and
			render3d.pipelines.dof:GetFramebuffer() or
			nil
	end,
	Pipelines = {
		{
			Name = "dof",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			UniformBuffers = {
				{
					Name = "dof_data",
					Block = {
						render3d.camera_block,
						{"source_tex", "int"},
						{"depth_tex", "int"},
						post_source.pre_exposure_block,
						exposure_model.camera_block,
						{"focus", "float"},
						{"coc_k", "float"},
						{"max_radius", "float"},
						{"frame", "int"},
						lens.block,
						{"lens_on", "int"},
						{"focus_shift", "vec4"},
					},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("dof"))
						block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
						exposure_model.WriteCameraBlock(block)
						local focus = update_focus()
						local size = render.GetRenderImageSize()
						local built = not exposure_model.IsEye() and lens.GetBuilt()
						local sensor_height = built and 2 * lens.GetFrameHalfHeight(built, size.x, size.y) or SENSOR_HEIGHT_MM
						local focal_mm = sensor_height / 2 / math.tan(render3d.GetCamera():GetFOV() / 2)
						block.focus = focus
						block.coc_k = 0.5 * focal_mm * focal_mm / math.max(focus / render3d.GetViewScale() * 1000 - focal_mm, 1) * size.y / sensor_height
						block.max_radius = max_radius:Get()
						block.frame = system.GetFrameNumber()
						block.lens_on = built and 1 or 0

						if built then
							lens_flare.WriteLensBlock(self, block, built)
							local amount = lens.Get("lens.longitudinal_color")

							for channel = 1, 3 do
								block.focus_shift[channel - 1] = 0.5 * built.focus_shift[channel] * amount * focal_mm / built.focal_length * size.y / sensor_height
							end
						else
							block.focus_shift[0], block.focus_shift[1], block.focus_shift[2] = 0, 0, 0
						end

						return block
					end,
				},
			},
			Shader = [[
]] .. glsl_common.GetLuminanceGLSL() .. post_source.GetPreExposureGLSL("dof_data") .. exposure_model.GetCameraSettingsGLSL("dof_data") .. lens.GetGLSL("dof_data") .. screen_reconstruct.GetViewDepthGLSL("dof_data") .. [[

			static const int SAMPLES = ]] .. SAMPLES .. [[;

			static int2 size;
			static float2 depth_scale;
			static float coc_scale;
			static float aperture;
			static float pixels_per_mm;
			static float exposure;

			float3 compress_rgb(float3 c) {
				c *= exposure;
				return c / (1.0 + luminance(c));
			}

			float3 decompress_rgb(float3 c) {
				c = max(c, float3(0.0));
				return c / max(1.0 - luminance(c), 1e-6) / exposure;
			}

			float bokeh_coverage(int2 source, float2 offset, float dist, float spread, float side) {
				if (dof_data.lens_on == 0) return clamp(spread - dist + 1.0, 0.0, 1.0);

				float2 q = side * offset / max(spread, 0.5);
				float2 field_mm = (float2(source) + 0.5 - 0.5 * float2(size)) / pixels_per_mm;
				return clamp(1.0 - lens_bokeh_distance(q, field_mm, aperture) * spread, 0.0, 1.0);
			}

			float3 signed_coc_at(int2 pixel, out float z) {
				pixel = clamp(pixel, int2(0), size - 1);
				float depth = fetch_texel(TEXTURE(dof_data.depth_tex), int2((float2(pixel) + 0.5) * depth_scale), 0).r;
				z = depth > 0.0 ? get_view_depth((float2(pixel) + 0.5) / float2(size), depth) : 1e4;
				return (dof_data.coc_k * (dof_data.focus - z) / z + dof_data.focus_shift.rgb) / aperture;
			}

			void main() {
				if (!pass_init()) return;
				size = texture_size(TEXTURE(dof_data.source_tex), 0);
				depth_scale = float2(texture_size(TEXTURE(dof_data.depth_tex), 0)) / float2(size);
				int2 pixel = pass_pixel;
				exposure = dof_data.pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
				float4 center = fetch_texel(TEXTURE(dof_data.source_tex), pixel, 0);
				aperture = dof_data.pre_exposure_tex != -1 ? camera_settings(get_exposure()).y : 64.0;
				pixels_per_mm = 0.5 * length(float2(size)) / max(dof_data.lens_image_radius, 1e-3);
				coc_scale = dof_data.coc_k / aperture;
				float3 shift = abs(dof_data.focus_shift.rgb) / aperture;
				float radius = min(coc_scale * 4.0 + max(shift.r, max(shift.g, shift.b)), dof_data.max_radius);

				if (radius < 0.75) {
					set_color(center);
					return;
				}

				float center_z;
				float3 center_signed = signed_coc_at(pixel, center_z);
				float3 center_coc = min(abs(center_signed), float3(dof_data.max_radius));
				float angle_offset = frac(52.9829189 * frac(dot(pass_coord, float2(0.06711056, 0.00583715)) + float(dof_data.frame % 8) * 0.618034)) * 6.2831853;
				float3 total = 1.0 / max(center_coc * center_coc, float3(1.0));
				float3 sum = compress_rgb(center.rgb) * total;

				for (int i = 0; i < SAMPLES; i++) {
					float dist = sqrt((float(i) + 0.5) / float(SAMPLES)) * radius;
					float angle = float(i) * 2.39996323 + angle_offset;
					int2 p = pixel + int2(round(float2(cos(angle), sin(angle)) * dist));
					float z;
					float3 signed_coc = signed_coc_at(p, z);
					bool nearer = z < center_z;
					float3 chosen = nearer ? signed_coc : center_signed;
					float3 spread = min(abs(chosen), float3(dof_data.max_radius));
					int2 source = nearer ? p : pixel;
					float2 offset = float2(pixel - p);
					float3 weight = float3(
						bokeh_coverage(source, offset, dist, spread.r, chosen.r >= 0.0 ? 1.0 : -1.0),
						bokeh_coverage(source, offset, dist, spread.g, chosen.g >= 0.0 ? 1.0 : -1.0),
						bokeh_coverage(source, offset, dist, spread.b, chosen.b >= 0.0 ? 1.0 : -1.0)
					) / max(spread * spread, float3(1.0));
					sum += compress_rgb(fetch_texel(TEXTURE(dof_data.source_tex), clamp(p, int2(0), size - 1), 0).rgb) * weight;
					total += weight;
				}

				set_color(float4(decompress_rgb(sum / total), center.a));
			}
		]],
		},
	},
}
