local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local pvars = import("goluwa/cli/pvars.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local exposure_model = import("goluwa/render3d/post/exposure.lua")
local afterimage = {}
local HALF_BLEACH_LUMINANCE = 4000
local RECOVERY_SECONDS = 16
local CYCLE_SECONDS = 8
local POSITIVE_LEVEL = 0.5
local SOURCE_LEVEL = 0.8
local HALF_SOURCE_LUMINANCE = 3000
local MAX_PATH_STEPS = 32
local MAX_MOTION = 0.2
local BLUR_SPACING = 1.2
pvars.StartGroup("Post", "Eye effects", {store = false})
render3d.afterimage_enabled = pvars.Setup2{
	key = "r_eye_afterimage",
	default = false,
	help = "in eye mode bright lights leave an afterimage on the retina: a coloured glow that changes hue over time (green, blue, purple, then red, as the three cone types fall silent at different speeds) with a darker, complementary tinted patch under it. It sits on the screen like a real afterimage, so it follows the view, and a light sweeping across it leaves a streak",
}
pvars.EndGroup()

function afterimage.IsEnabled()
	return exposure_model.IsEye() and
		render3d.afterimage_enabled:Get() and
		exposure_model.Get("eye.afterimage_intensity") > 0
end

local function multiply(a, b)
	local out = {}

	for i = 1, 3 do
		out[i] = {}

		for j = 1, 3 do
			out[i][j] = a[i][1] * b[1][j] + a[i][2] * b[2][j] + a[i][3] * b[3][j]
		end
	end

	return out
end

local function invert(m)
	local a, b, c, d, e, f, g, h, i = m[1][1], m[1][2], m[1][3], m[2][1], m[2][2], m[2][3], m[3][1], m[3][2], m[3][3]
	local det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
	return {
		{
			(
				e * i - f * h
			) / det,
			(
				c * h - b * i
			) / det,
			(
				b * f - c * e
			) / det,
		},
		{
			(
				f * g - d * i
			) / det,
			(
				a * i - c * g
			) / det,
			(
				c * d - a * f
			) / det,
		},
		{
			(
				d * h - e * g
			) / det,
			(
				b * g - a * h
			) / det,
			(
				a * e - b * d
			) / det,
		},
	}
end

local function glsl_matrix(name, m)
	local values = {}

	for column = 1, 3 do
		for row = 1, 3 do
			values[#values + 1] = string.format("%.7f", m[row][column])
		end
	end

	return string.format("static const float3x3 %s = float3x3(%s);\n", name, table.concat(values, ", "))
end

local srgb_to_xyz = {
	{0.4124564, 0.3575761, 0.1804375},
	{0.2126729, 0.7151522, 0.0721750},
	{0.0193339, 0.1191920, 0.9503041},
}
local xyz_to_cones = {
	{0.38971, 0.68898, -0.07868},
	{-0.22981, 1.18340, 0.04641},
	{0, 0, 1},
}
local rgb_to_cones = multiply(xyz_to_cones, srgb_to_xyz)

function afterimage.GetApplyGLSL()
	return glsl_matrix("RGB_TO_CONES", rgb_to_cones) .. glsl_matrix("CONES_TO_RGB", invert(rgb_to_cones)) .. [[
		float3 afterimage_ramp(float age) {
			const float3 colors[6] = float3[6](
				float3(1.0, 1.0, 1.0),
				float3(1.0, 0.85, 0.1),
				float3(0.1, 1.0, 0.2),
				float3(0.1, 0.35, 1.0),
				float3(0.8, 0.15, 1.0),
				float3(1.0, 0.08, 0.05)
			);
			const float stops[6] = float[6](0.0, 0.1, 0.22, 0.36, 0.5, 0.66);
			float3 color = colors[0];

			for (int i = 1; i < 6; i++) color = lerp(color, colors[i], smoothstep(stops[i - 1], stops[i], age));

			return color;
		}

		float3 apply_afterimage(float3 col, float3 excitation, float3 bleach, float4 source, float exposure, float intensity) {
			float level = clamp(excitation.r, 0.0, 1.0);
			float3 negative = max(mul((mul(col, RGB_TO_CONES) * (1.0 - clamp(bleach * intensity, float3(0.0), float3(1.0)))), CONES_TO_RGB), float3(0.0));
			float3 source_glow = max(mul(source.rgb, CONES_TO_RGB), float3(0.0)) * ]] .. string.format("%.4f", SOURCE_LEVEL / POSITIVE_LEVEL) .. [[;
			float3 cycle_glow = afterimage_ramp(1.0 - level) * (0.25 + 0.75 * level) * smoothstep(0.0, 0.1, level) * (1.0 - clamp(source.a, 0.0, 1.0));
			return negative + (source_glow + cycle_glow) * intensity * ]] .. POSITIVE_LEVEL .. [[ / max(exposure, 1e-6);
		}
	]]
end

local last_frame, last_width, last_height = -1, 0, 0

local function get_current(attachment)
	return function()
		return render3d.pipelines.afterimage:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment(attachment)
	end
end

local function get_history(attachment)
	return function()
		return render3d.pipelines.afterimage:GetFramebuffer((system.GetFrameNumber() + 1) % 2 + 1):GetAttachment(attachment)
	end
end

afterimage.passes = {
	{
		Name = "afterimage",
		IsEnabled = afterimage.IsEnabled,
		ComputePass = true,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"afterimage", "rgba"}},
			{"r16g16b16a16_sfloat", {"afterimage_bleach", "rgba"}},
			{"r16g16b16a16_sfloat", {"afterimage_source", "rgba"}},
		},
		FramebufferCount = 2,
		Scale = 0.125,
		StorageImages = {
			{
				Name = "out_excitation",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "afterimage",
				DstStage = "compute",
			},
			{
				Name = "out_bleach",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "afterimage_bleach",
				DstStage = "compute",
			},
			{
				Name = "out_source",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "afterimage_source",
				DstStage = "compute",
			},
		},
		SampledImages = {
			{Name = "history_source_tex", GetTexture = get_history(3)},
			{
				Name = "scene_tex",
				GetDescriptor = function()
					return render3d.GetBloomLevelDescriptor(3)
				end,
			},
			{
				Name = "glare_tex",
				GetTexture = function()
					return render3d.pipelines.glare:GetFramebuffer():GetAttachment("glare")
				end,
			},
			{Name = "history_excitation_tex", GetTexture = get_history(1)},
			{Name = "history_bleach_tex", GetTexture = get_history(2)},
			{
				Name = "exposure_tex",
				GetTexture = function()
					return post_source.GetExposureTexture()
				end,
			},
			{
				Name = "prev_exposure_tex",
				GetTexture = function()
					return post_source.GetExposureTexture(true)
				end,
			},
		},
		UniformBuffers = {
			{
				Name = "afterimage_data",
				Block = {
					render3d.camera_block,
					render3d.prev_camera_block,
					{"dt", "float"},
					{"history_valid", "int"},
					{"depth_tex", "int"},
					{"velocity_tex", "int"},
					{"time_scale", "float"},
					{"adaptation_ratio", "float"},
					{"falloff", "float"},
					{"persistence_seconds", "float"},
				},
				Write = function(self, block)
					local frame = system.GetFrameNumber()
					local size = render.GetRenderImageSize()
					block.dt = math.clamp(system.GetUnscaledFrameTime(), 0, 0.1)
					block.history_valid = last_frame == frame - 1 and
						last_width == size.x and
						last_height == size.y and
						1 or
						0
					block.time_scale = exposure_model.Get("eye.afterimage_time_scale")
					block.adaptation_ratio = exposure_model.Get("eye.afterimage_adaptation_ratio")
					block.falloff = exposure_model.Get("eye.afterimage_falloff")
					block.persistence_seconds = exposure_model.Get("eye.afterimage_source_seconds")
					block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
					block.velocity_tex = render3d.velocity_enabled:Get() and
						self:GetTextureIndex(gbuffer_layout.GetTexture("velocity")) or
						-1
					last_frame, last_width, last_height = frame, size.x, size.y
					return block
				end,
			},
		},
		Shader = [[
																																	static const float HALF_SOURCE_LUMINANCE = ]] .. string.format("%.3f", HALF_SOURCE_LUMINANCE) .. [[;
			static const float CYCLE_SECONDS = ]] .. string.format("%.3f", CYCLE_SECONDS) .. [[;
			static const float HALF_BLEACH_LUMINANCE = ]] .. string.format("%.3f", HALF_BLEACH_LUMINANCE) .. [[;
			static const float RECOVERY_SECONDS = ]] .. string.format("%.3f", RECOVERY_SECONDS) .. [[;
			static const int MAX_PATH_STEPS = ]] .. MAX_PATH_STEPS .. [[;
			static const float MAX_MOTION = ]] .. string.format("%.3f", MAX_MOTION) .. [[;
		]] .. post_source.GetPreExposureFromExposureGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. afterimage.GetApplyGLSL() .. screen_reconstruct.GetViewRayFromUVGLSL("afterimage_data") .. [[
			float3 fetch_retinal(float2 at, float exposure, float pre_exposure) {
				return max(sample_texture(scene_tex, edge_clamp_uv(at, texture_size(scene_tex, 0))).rgb + sample_texture(glare_tex, edge_clamp_uv(at, texture_size(glare_tex, 0))).rgb / exposure, float3(0.0)) / pre_exposure;
			}

			void add_stimulus(float3 retinal, float weight, float half_source, inout float3 brightest, inout float3 source, inout float source_level) {
				float3 cones = mul(retinal, RGB_TO_CONES);
				float lum = luminance(retinal);
				float level = lum * lum / (lum * lum + half_source * half_source) * weight;
				brightest = max(brightest, cones * weight);
				source = max(source, cones / max(max(cones.x, max(cones.y, cones.z)), 1e-6) * level);
				source_level = max(source_level, level);
			}

			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_excitation);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float2 uv = get_screen_uv(pos, size);
				float pre_exposure = pre_exposure_from_exposure(sample_texture(prev_exposure_tex, float2(0.5)).r);
				float exposure = sample_texture(exposure_tex, float2(0.5)).r / pre_exposure;
				float adapting_luminance = exp2(sample_texture(exposure_tex, float2(0.5)).b - 3.0);
				float half_bleach = max(HALF_BLEACH_LUMINANCE, afterimage_data.adaptation_ratio * adapting_luminance);
				float half_source = max(HALF_SOURCE_LUMINANCE, afterimage_data.adaptation_ratio * adapting_luminance);
				float depth = fetch_texel(TEXTURE(afterimage_data.depth_tex), int2(uv * float2(texture_size(TEXTURE(afterimage_data.depth_tex), 0))), 0).r;
				float2 motion = float2(0.0);

				if (afterimage_data.velocity_tex != -1 && depth > 0.0) {
					motion = fetch_texel(TEXTURE(afterimage_data.velocity_tex), int2(uv * float2(texture_size(TEXTURE(afterimage_data.velocity_tex), 0))), 0).xy;
				} else {
					float4 previous_clip = mul(float4(get_view_ray(uv), 1.0), mul(float4x4(float3x3(afterimage_data.prev_view)), afterimage_data.prev_projection));

					if (previous_clip.w > 0.0) motion = uv - (previous_clip.xy / previous_clip.w * 0.5 + 0.5);
				}

				if (length(motion) > MAX_MOTION) motion = float2(0.0);

				int steps = int(clamp(ceil(length(motion * float2(size))), 1.0, float(MAX_PATH_STEPS)));
				float3 brightest = float3(0.0);
				float3 source = float3(0.0);
				float source_level = 0.0;

				for (int i = 0; i < steps; i++) {
					float2 at = uv + motion * (steps > 1 ? float(i) / float(steps - 1) : 0.0);
					if (any((at < float2(0.0))) || any((at > float2(1.0)))) continue;

					add_stimulus(fetch_retinal(at, exposure, pre_exposure), 1.0, half_source, brightest, source, source_level);
				}

				bool valid = afterimage_data.history_valid != 0;
				float excitation = valid ? fetch_texel(history_excitation_tex, pos, 0).r : 0.0;
				float3 bleach = valid ? fetch_texel(history_bleach_tex, pos, 0).rgb : float3(0.0);
				float4 source_state = valid ? fetch_texel(history_source_tex, pos, 0) : float4(0.0);
				float cycle_rate = pow(clamp(excitation, 1e-3, 1.0), afterimage_data.falloff) / (CYCLE_SECONDS * afterimage_data.time_scale) * (1.0 - clamp(source_state.a, 0.0, 1.0));
				excitation = max(excitation * exp(-afterimage_data.dt * cycle_rate), source_level);
				float source_rate = pow(clamp(source_state.a, 1e-3, 1.0), afterimage_data.falloff) / afterimage_data.persistence_seconds;
				source_state = float4(max(source_state.rgb * exp(-afterimage_data.dt * source_rate), source), max(source_state.a * exp(-afterimage_data.dt * source_rate), source_level));
				float3 rate = brightest / half_bleach;
				bleach = (bleach + afterimage_data.dt * rate) / (1.0 + afterimage_data.dt * (rate + 1.0 / (RECOVERY_SECONDS * afterimage_data.time_scale)));
				out_excitation[pos] = float4(float3(excitation), 1.0);
				out_bleach[pos] = float4(clamp(bleach, float3(0.0), float3(1.0)), 1.0);
				out_source[pos] = source_state;
			}
		]],
	},
	{
		Name = "afterimage_blur",
		IsEnabled = afterimage.IsEnabled,
		ComputePass = true,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"afterimage_blurred", "rgba"}},
			{"r16g16b16a16_sfloat", {"afterimage_bleach_blurred", "rgba"}},
			{"r16g16b16a16_sfloat", {"afterimage_source_blurred", "rgba"}},
		},
		FramebufferCount = 1,
		Scale = 0.125,
		StorageImages = {
			{
				Name = "out_excitation",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "afterimage_blurred",
				DstStage = "compute",
			},
			{
				Name = "out_bleach",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "afterimage_bleach_blurred",
				DstStage = "compute",
			},
			{
				Name = "out_source",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "afterimage_source_blurred",
				DstStage = "compute",
			},
		},
		SampledImages = {
			{Name = "excitation_tex", GetTexture = get_current(1)},
			{Name = "bleach_tex", GetTexture = get_current(2)},
			{Name = "source_tex", GetTexture = get_current(3)},
		},
		Block = {{"unused", "int"}},
		Shader = [[
																				]] .. compute_helpers.GetScreenHelpersGLSL() .. [[
			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_excitation);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float2 uv = get_screen_uv(pos, size);
				float3 excitation = float3(0.0);
				float3 bleach = float3(0.0);
				float4 source = float4(0.0);

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						float weight = float((2 - abs(x)) * (2 - abs(y))) / 16.0;
						float2 at = edge_clamp_uv(uv + float2(x, y) * ]] .. string.format("%.3f", BLUR_SPACING) .. [[ / float2(size), size);
						excitation += sample_texture(excitation_tex, at).rgb * weight;
						bleach += sample_texture(bleach_tex, at).rgb * weight;
						source += sample_texture(source_tex, at) * weight;
					}
				}

				out_excitation[pos] = float4(excitation, 1.0);
				out_bleach[pos] = float4(bleach, 1.0);
				out_source[pos] = source;
			}
		]],
	},
}

function afterimage.GetTexture(attachment)
	if not afterimage.IsEnabled() then return nil end

	local pipeline = render3d.pipelines.afterimage_blur

	if not pipeline or not pipeline.framebuffers then return nil end

	return pipeline:GetFramebuffer():GetAttachment(attachment)
end

return afterimage
