local engine = import("goluwa/render3d/post/filters/engine.lua")
local filters = import("goluwa/render3d/post/filters.lua")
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
local focus_distance = FAR_FOCUS

local function is_not_ignored(entity, ignored)
	return not ignored or (entity ~= ignored and not entity:ContainsParent(ignored))
end

local function update_focus()
	local scale = render3d.GetViewScale()
	local distance = engine.dof:Get("distance")

	if distance > 0 then
		focus_distance = distance * scale
		return focus_distance
	end

	local view = View.GetActive()
	local hit = raycast.CastClosestFromCamera(render3d.GetCamera(), is_not_ignored, view and view.Ignore)
	local target = hit and math.max(hit.distance, MIN_FOCUS * scale) or FAR_FOCUS * scale
	focus_distance = math.lerp(
		1 - math.exp(-system.GetUnscaledFrameTime() / FOCUS_SECONDS),
		focus_distance,
		target
	)
	return focus_distance
end

return {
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
					{"f_number", "float"},
				},
				Write = function(self, block)
					block.source_tex = self:GetTextureIndex(filters.GetPassInput())
					block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
					exposure_model.WriteCameraBlock(block)
					local focus = update_focus()
					local size = render.GetRenderImageSize()
					local built = lens.GetBuilt()
					local sensor_height = built and 2 * lens.GetFrameHalfHeight(built, size.x, size.y) or SENSOR_HEIGHT_MM
					local focal_mm = sensor_height / 2 / math.tan(render3d.GetCamera():GetFOV() / 2)
					block.focus = focus
					-- the model the world is taken for is that much closer to the camera
					local focus_mm = focus / render3d.GetViewScale() * 1000 / engine.dof:Get("scale")
					block.coc_k = 0.5 * focal_mm * focal_mm / math.max(focus_mm - focal_mm, focal_mm) * size.y / sensor_height
					block.f_number = engine.dof:Get("aperture")
					block.max_radius = engine.dof:Get("max")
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

				if (dof_data.f_number > 0.0) aperture = dof_data.f_number;
				pixels_per_mm = 0.5 * length(float2(size)) / max(dof_data.lens_image_radius, 1e-3);
				coc_scale = dof_data.coc_k / aperture;
				float3 shift = abs(dof_data.focus_shift.rgb) / aperture;
				float radius = min(coc_scale * max(dof_data.focus, 4.0) + max(shift.r, max(shift.g, shift.b)), dof_data.max_radius);

				// nothing to do where even a fifth of the way to the focus would not blur, which is the camera as it usually is
				if (coc_scale * 4.0 + max(shift.r, max(shift.g, shift.b)) < 0.75) {
					set_color(center);
					return;
				}

				float center_z;
				float3 center_signed = signed_coc_at(pixel, center_z);
				float3 center_coc = min(abs(center_signed), float3(dof_data.max_radius));
				// only as wide as what can reach this pixel: its own blur, or that of something blurrier in front of it.
				// Samples spread further than that are wasted, and the picture is grain
				float needed = max(center_coc.r, max(center_coc.g, center_coc.b));
				// the share of a round disc the lens lets through here, which its vignetting cuts down towards the corners
				float2 field_mm = (float2(pixel) + 0.5 - 0.5 * float2(size)) / pixels_per_mm;
				float open = 0.0;

				for (int i = 0; i < 24; i++) {
					float dist = sqrt((float(i) + 0.5) / 24.0) * radius;
					float angle = float(i) * 2.39996323;
					if (dof_data.lens_on == 0 || lens_bokeh_distance(float2(cos(angle), sin(angle)) * sqrt((float(i) + 0.5) / 24.0), field_mm, aperture) <= 0.0) open += 1.0 / 24.0;
					float z;
					float3 coc = abs(signed_coc_at(pixel + int2(round(float2(cos(angle), sin(angle)) * dist)), z));
					float spread = min(max(coc.r, max(coc.g, coc.b)), dof_data.max_radius);

					if (z < center_z && spread > dist * 0.5) needed = max(needed, spread);
					// and what is behind and blurrier has to be taken in as widely as it is blurred
					if (z > center_z * 1.1 && center_coc.g > 1.0) needed = max(needed, spread);
				}

				radius = min(radius, needed + 1.0);
				float angle_offset = frac(52.9829189 * frac(dot(pass_coord, float2(0.06711056, 0.00583715)) + float(dof_data.frame % 8) * 0.618034)) * 6.2831853;
				float3 total = 1.0 / max(center_coc * center_coc, float3(1.0));
				float3 sum = compress_rgb(center.rgb) * total;

				// more for a wide blur, which would otherwise be grain
				int samples = clamp(int(radius * radius / 6.0), SAMPLES, 5 * SAMPLES);

				// what is in front and blurrier than this pixel is laid over it, as opaque as the share of its own blur disc
				// that lands here, which is how its edge spreads over sharp things behind it
				float3 front_sum = float3(0.0);
				float3 front_total = float3(0.0);
				// everything around that is not in front, evenly: what stands for the background an edge hides
				float3 around_sum = float3(0.0);
				float around_total = 0.0;
				// what is behind and blurrier than this pixel, evenly and as wide as that is blurred
				float3 beyond_sum = float3(0.0);
				float beyond_total = 0.0;
				float3 hidden = float3(0.0);
				float sample_area = radius * radius / float(samples);

				for (int i = 0; i < samples; i++) {
					float dist = sqrt((float(i) + 0.5) / float(samples)) * radius;
					float angle = float(i) * 2.39996323 + angle_offset;
					int2 p = pixel + int2(round(float2(cos(angle), sin(angle)) * dist));
					float z;
					float3 signed_coc = signed_coc_at(p, z);
					bool nearer = z < center_z;
					float3 chosen = nearer ? signed_coc : center_signed;
					float3 spread = min(abs(chosen), float3(dof_data.max_radius));
					int2 source = nearer ? p : pixel;
					float2 offset = float2(pixel - p);
					float3 coverage = float3(
						bokeh_coverage(source, offset, dist, spread.r, chosen.r >= 0.0 ? 1.0 : -1.0),
						bokeh_coverage(source, offset, dist, spread.g, chosen.g >= 0.0 ? 1.0 : -1.0),
						bokeh_coverage(source, offset, dist, spread.b, chosen.b >= 0.0 ? 1.0 : -1.0)
					);
					float3 color = compress_rgb(fetch_texel(TEXTURE(dof_data.source_tex), clamp(p, int2(0), size - 1), 0).rgb);
					// by depth, whether it is blurred more or less than this pixel, and by degrees so that a slanted surface does not split in two.
					// Where both are blurred alike one layer is right, and two would show the outline
					float3 front = smoothstep(0.08, 0.25, (center_z - z) / center_z) * smoothstep(float3(1.0), float3(6.0), abs(spread - center_coc));
					float3 front_weight = front * coverage * sample_area / max(spread * spread, float3(1.0));
					float around = 1.0 - saturate(front.g * 4.0);
					around_sum += color * around;
					around_total += around;
					front_sum += color * front_weight;
					front_total += front_weight;
					float3 weight = (1.0 - front) * coverage / max(spread * spread, float3(1.0));
					// where this pixel's own disc reaches past an edge it sees the background, which is blurred as wide as the
					// background is, not as wide as this pixel: taken as it is there, it shows as a crisp ghost inside the outline
					float behind_coc = min(abs(signed_coc.g), dof_data.max_radius);
					float beyond = smoothstep(0.08, 0.25, (z - center_z) / center_z) * smoothstep(1.0, 6.0, behind_coc - center_coc.g);
					beyond_sum += color * beyond * saturate(behind_coc - dist + 1.0);
					beyond_total += beyond * saturate(behind_coc - dist + 1.0);
					hidden += weight * beyond;
					sum += color * weight * (1.0 - beyond);
					total += weight;
				}

				if (beyond_total > 0.0) sum += hidden * (beyond_sum / beyond_total);

				float3 behind = sum / total;
				float3 over = front_sum / max(front_total, float3(1e-6));
				float3 alpha = saturate(front_total / max(open, 0.1));
				// inside an edge the background can only be guessed from its surroundings, so just outside it fades to the same
				// guess, or the detail stops dead at the outline
				if (around_total > 0.0) behind = lerp(behind, around_sum / around_total, saturate(alpha * 3.0));
				set_color(float4(decompress_rgb(lerp(behind, over, alpha)), center.a));
			}
		]],
	},
}
