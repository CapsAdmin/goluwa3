local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local tonemappers = import("goluwa/render3d/post/tonemappers.lua")
local compute_helpers = {}

function compute_helpers.GetCatmullRomGLSL()
	return [[
		float2 catmull_clamp(float2 uv, int2 texture_size) {
			float2 half_texel = float2(0.5) / float2(texture_size);
			return clamp(uv, half_texel, float2(1.0) - half_texel);
		}

		float4 texture_catmull_rom(Sampler2D tex, float2 uv) {
			int2 texture_size = texture_size(tex, 0);
			float2 size = float2(texture_size);
			float2 position = uv * size;
			float2 center = floor(position - 0.5) + 0.5;
			float2 f = position - center;
			float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
			float2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
			float2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
			float2 w3 = f * f * (-0.5 + 0.5 * f);
			float2 w12 = w1 + w2;
			float2 tc0 = catmull_clamp((center - 1.0) / size, texture_size);
			float2 tc3 = catmull_clamp((center + 2.0) / size, texture_size);
			float2 tc12 = catmull_clamp((center + w2 / w12) / size, texture_size);
			float4 result =
				tex.SampleLevel(float2(tc12.x, tc0.y), 0.0) * (w12.x * w0.y) +
				tex.SampleLevel(float2(tc0.x, tc12.y), 0.0) * (w0.x * w12.y) +
				tex.SampleLevel(float2(tc12.x, tc12.y), 0.0) * (w12.x * w12.y) +
				tex.SampleLevel(float2(tc3.x, tc12.y), 0.0) * (w3.x * w12.y) +
				tex.SampleLevel(float2(tc12.x, tc3.y), 0.0) * (w12.x * w3.y);
			float total = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
			return max(result / total, float4(0.0));
		}
	]]
end

function compute_helpers.GetScreenHelpersGLSL()
	return glsl_common.GetLuminanceGLSL() .. [[
		int2 get_screen_pos() {
			return int2(thread_id.xy);
		}

		bool is_screen_pos_in_bounds(int2 pos, int2 size) {
			return pos.x < size.x && pos.y < size.y;
		}

		float2 get_screen_uv(int2 pos, int2 size) {
			return (float2(pos) + float2(0.5)) / float2(size);
		}

		float2 edge_clamp_uv(float2 uv, int2 texture_size) {
			float2 half_texel = float2(0.5) / float2(texture_size);
			return clamp(uv, half_texel, float2(1.0) - half_texel);
		}

]] .. compute_helpers.GetCatmullRomGLSL() .. [[
	]]
end

function compute_helpers.GetColorHelpersGLSL()
	return glsl_common.GetLuminanceGLSL() .. glsl_common.GetPQGLSL() .. [[
		float3 LinearToSRGB(float3 col) {
			float3 low = col * 12.92;
			float3 high = 1.055 * pow(max(col, float3(0.0)), float3(1.0 / 2.4)) - 0.055;
			return lerp(low, high, step(0.0031308, col));
		}

		float3 SRGBToLinear(float3 col) {
			float3 low = col / 12.92;
			float3 high = pow(max((col + 0.055) / 1.055, float3(0.0)), float3(2.4));
			return lerp(low, high, step(0.04045, col));
		}

		float3 dither(float3 encoded, float3 noise, float steps) {
			if (steps == 0.0) return encoded;

			float3 r = noise * 2.0 - 1.0;
			r = sign(r) * (1.0 - sqrt(1.0 - abs(r)));
			float3 amplitude = lerp(float3(0.5), float3(1.0), clamp(min(encoded, 1.0 - encoded) * steps, 0.0, 1.0));
			return clamp(encoded + r * amplitude / steps, 0.0, 1.0);
		}

	]] .. tonemappers.GetGLSL() .. [[

		float3 rows_mul(float3 r0, float3 r1, float3 r2, float3 x) {
			return float3(dot(r0, x), dot(r1, x), dot(r2, x));
		}

		float3 slog3_curve(float3 x) {
			float3 high = (420.0 + log(max(x + 0.01, float3(1e-6)) / 0.19) / 2.302585093 * 261.5) / 1023.0;
			float3 low = (x * (171.2102946929 - 95.0) / 0.01125 + 95.0) / 1023.0;
			return lerp(low, high, step(0.01125, x));
		}

		float3 logc_curve(float3 x) {
			float3 high = 0.247190 * log(max(5.555556 * x + 0.052272, float3(1e-6))) / 2.302585093 + 0.385537;
			float3 low = 5.367655 * x + 0.092809;
			return lerp(low, high, step(0.010591, x));
		}

		float3x3 rows_matrix(float3 r0, float3 r1, float3 r2) {
			return transpose(float3x3(r0, r1, r2));
		}

		float3 slog3_inverse(float3 y) {
			float3 high = pow(float3(10.0), (y * 1023.0 - 420.0) / 261.5) * 0.19 - 0.01;
			float3 low = (y * 1023.0 - 95.0) * 0.01125 / (171.2102946929 - 95.0);
			return lerp(low, high, step(171.2102946929 / 1023.0, y));
		}

		float3 logc_inverse(float3 y) {
			float3 high = (pow(float3(10.0), (y - 0.385537) / 0.247190) - 0.052272) / 5.555556;
			float3 low = (y - 0.092809) / 5.367655;
			return lerp(low, high, step(5.367655 * 0.010591 + 0.092809, y));
		}

		float3 cineon_curve(float3 x) {
			return (685.0 + 300.0 * log(max(x * (1.0 - 0.010797751623277) + 0.010797751623277, float3(1e-6))) / 2.302585093) / 1023.0;
		}

		float3 cineon_inverse(float3 y) {
			return (pow(float3(10.0), (y * 1023.0 - 685.0) * 0.002 / 0.6) - 0.010797751623277) / (1.0 - 0.010797751623277);
		}

		float3 log_decode(float3 y, int tonemapper) {
			if (tonemapper == 7) return cineon_inverse(y);

			if (tonemapper == 5) {
				return mul(slog3_inverse(y), matrix_inverse(rows_matrix(float3(0.6456795, 0.2591145, 0.0952060), float3(0.0875300, 0.7596996, 0.1527704), float3(0.0369574, 0.1292809, 0.8337617))));
			}

			return mul(logc_inverse(y), matrix_inverse(rows_matrix(float3(0.6313210, 0.2708007, 0.0978783), float3(0.0368199, 0.7930370, 0.1701431), float3(0.0173697, 0.1487892, 0.8338411))));
		}

		float3 log_encode(float3 x, int tonemapper) {
			x = max(x, float3(0.0));

			if (tonemapper == 7) return cineon_curve(x);

			if (tonemapper == 5) {
				return slog3_curve(rows_mul(float3(0.6456795, 0.2591145, 0.0952060), float3(0.0875300, 0.7596996, 0.1527704), float3(0.0369574, 0.1292809, 0.8337617), x));
			}

			return logc_curve(rows_mul(float3(0.6313210, 0.2708007, 0.0978783), float3(0.0368199, 0.7930370, 0.1701431), float3(0.0173697, 0.1487892, 0.8338411), x));
		}

	]]
end

return compute_helpers
