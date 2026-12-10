local tonemappers = {}
tonemappers.names = {"agx", "agx_punchy", "aces", "gt7", "neutral", "slog3", "logc", "cineon"}
tonemappers.indices = {
	agx = 0,
	agx_punchy = 1,
	aces = 2,
	gt7 = 3,
	neutral = 4,
	slog3 = 5,
	logc = 6,
	cineon = 7,
}
local GLSL = [[
		float3 agx_contrast(float3 x) {
			float3 x2 = x * x;
			float3 x4 = x2 * x2;
			return 15.5 * x4 * x2 - 40.14 * x4 * x + 31.96 * x4 - 6.868 * x2 * x + 0.4298 * x2 + 0.1191 * x - 0.00232;
		}

		float3 agx(float3 x, bool punchy) {
			const float3x3 inset = float3x3(
				0.842479062253094, 0.0423282422610123, 0.0423756549057051,
				0.0784335999999992, 0.878468636469772, 0.0784336,
				0.0792237451477643, 0.0791661274605434, 0.879142973793104
			);
			const float3x3 outset = float3x3(
				1.19687900512017, -0.0528968517574562, -0.0529716355144438,
				-0.0980208811401368, 1.15190312990417, -0.0980434501171241,
				-0.0990297440797205, -0.0989611768448433, 1.15107367264116
			);
			const float min_ev = -12.47393;
			const float max_ev = 4.026069;
			x = clamp(log2(max(mul(x, inset), float3(1e-10))), min_ev, max_ev);
			x = agx_contrast((x - min_ev) / (max_ev - min_ev));

			float saturation = 1.2;

			if (punchy) {
				x = pow(max(x, float3(0.0)), float3(1.35));
				saturation = 1.4;
			}

			float luma = luminance(x);
			x = luma + saturation * (x - luma);

			return pow(max(mul(x, outset), float3(0.0)), float3(2.2));
		}

		float3 aces_fitted(float3 x) {
			return (x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14);
		}

		float3 gt7_curve(float3 x, float peak) {
			const float alpha = 0.25;
			const float mid = 0.538;
			const float linear_section = 0.444;
			const float toe_strength = 1.28;
			const float k = (linear_section - 1.0) / (alpha - 1.0);
			float ka = peak * linear_section + peak * k;
			float kb = -peak * k * exp(linear_section / k);
			float kc = -1.0 / (k * peak);
			float3 t = clamp(x / mid, 0.0, 1.0);
			float3 weight_linear = t * t * (3.0 - 2.0 * t);
			float3 toe = mid * pow(x / mid, float3(toe_strength));
			float3 shoulder = ka + kb * exp(x * kc);
			return lerp(lerp(toe, x, weight_linear), shoulder, step(linear_section * peak, x));
		}

		float3 gt7_rgb_to_ictcp(float3 rgb) {
			const float3x3 rgb_to_lms = float3x3(
				1688.0, 683.0, 99.0,
				2146.0, 2951.0, 309.0,
				262.0, 462.0, 3688.0
			) / 4096.0;
			const float3x3 lms_to_ictcp = float3x3(
				2048.0, 6610.0, 17933.0,
				2048.0, -13613.0, -17390.0,
				0.0, 7003.0, -543.0
			) / 4096.0;
			return mul(pq_encode(mul(rgb, rgb_to_lms) * 100.0), lms_to_ictcp);
		}

		float3 gt7_ictcp_to_rgb(float3 ictcp) {
			const float3x3 ictcp_to_lms = float3x3(
				1.0, 1.0, 1.0,
				0.00860904, -0.00860904, 0.560031,
				0.11103, -0.11103, -0.320627
			);
			const float3x3 lms_to_rgb = float3x3(
				3.43661, -0.79133, -0.0259499,
				-2.50645, 1.9836, -0.0989137,
				0.0698454, -0.192271, 1.12486
			);
			return max(mul(pq_decode(mul(ictcp, ictcp_to_lms)), lms_to_rgb) * 0.01, float3(0.0));
		}

		float3 gt7(float3 x, float peak) {
			const float3x3 bt709_to_bt2020 = float3x3(
				0.6274, 0.0691, 0.0164,
				0.3293, 0.9195, 0.0880,
				0.0433, 0.0114, 0.8956
			);
			const float3x3 bt2020_to_bt709 = float3x3(
				1.6605, -0.1246, -0.0182,
				-0.5876, 1.1329, -0.1006,
				-0.0728, -0.0083, 1.1187
			);
			const float blend_ratio = 0.6;
			const float fade_start = 0.98;
			const float fade_end = 1.16;

			float3 rgb = mul(x, bt709_to_bt2020);
			float3 ucs = gt7_rgb_to_ictcp(rgb);
			float3 skewed = gt7_curve(rgb, peak);
			float chroma_scale = 1.0 - smoothstep(fade_start, fade_end, ucs.x / gt7_rgb_to_ictcp(float3(peak)).x);
			float3 scaled = gt7_ictcp_to_rgb(float3(ucs.x, ucs.yz * chroma_scale));
			return max(mul(min(lerp(skewed, scaled, blend_ratio), float3(peak)), bt2020_to_bt709), float3(0.0));
		}

		float3 neutral(float3 x, float peak) {
			const float start = 0.76;
			const float desaturation = 0.15;
			float m = max(x.r, max(x.g, x.b));

			if (m <= start) return x;

			float d = peak - start;
			float new_peak = peak - d * d / (m + d - start);
			x *= new_peak / m;
			float g = 1.0 - 1.0 / (desaturation * (m - new_peak) + 1.0);
			return lerp(x, float3(new_peak), g);
		}

		float3 tonemap(float3 x, int tonemapper) {
			x = max(x, float3(0.0));

			if (tonemapper >= 5) return neutral(x, 1.0);

			if (tonemapper == 3) return gt7(x * 2.5, 2.5) / 2.5;

			if (tonemapper == 2) return aces_fitted(x);

			if (tonemapper == 4) return neutral(x, 1.0);

			return agx(x, tonemapper == 1);
		}
	]]

function tonemappers.GetGLSL()
	return GLSL
end

return tonemappers
