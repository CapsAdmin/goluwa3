-- chromatic adaptation from the light the camera takes for white to the display's
local white_balance = {}
white_balance.GLSL = [[

	float2 illuminant_xy(float t) {
		t = clamp(t, 2000.0, 25000.0);
		float x;
		float y;

		if (t < 4000.0) {
			x = -0.2661239e9 / (t * t * t) - 0.2343589e6 / (t * t) + 0.8776956e3 / t + 0.179910;
			y = t < 2222.0 ?
				-1.1063814 * x * x * x - 1.34811020 * x * x + 2.18555832 * x - 0.20219683 :
				-0.9549476 * x * x * x - 1.37418593 * x * x + 2.09137015 * x - 0.16748867;
		} else {
			x = t < 7000.0 ?
				-4.6070e9 / (t * t * t) + 2.9678e6 / (t * t) + 0.09911e3 / t + 0.244063 :
				-2.0064e9 / (t * t * t) + 1.9018e6 / (t * t) + 0.24748e3 / t + 0.237040;
			y = -3.0 * x * x + 2.87 * x - 0.275;
		}

		return float2(x, y);
	}

	static const float3x3 SRGB_TO_XYZ = float3x3(
		0.4124564, 0.2126729, 0.0193339,
		0.3575761, 0.7151522, 0.1191920,
		0.1804375, 0.0721750, 0.9503041
	);
	static const float3x3 XYZ_TO_SRGB = float3x3(
		3.2404542, -0.9692660, 0.0556434,
		-1.5371385, 1.8760108, -0.2040259,
		-0.4985314, 0.0415560, 1.0572252
	);

	float3x3 white_balance_matrix(float2 xy) {
		const float3x3 bradford = float3x3(
			0.8951, -0.7502, 0.0389,
			0.2664, 1.7135, -0.0685,
			-0.1614, 0.0367, 1.0296
		);
		const float3x3 bradford_inverse = float3x3(
			0.9869929, 0.4323053, -0.0085287,
			-0.1470543, 0.5183603, 0.0400428,
			0.1599627, 0.0492912, 0.9684867
		);
		float3 source = mul(float3(xy.x / xy.y, 1.0, (1.0 - xy.x - xy.y) / xy.y), bradford);
		float3 target = mul(float3(0.95047, 1.0, 1.08883), bradford);
		float3 gain = target / source;
		float3x3 adapt = mul(bradford, mul(float3x3(gain.x, 0.0, 0.0, 0.0, gain.y, 0.0, 0.0, 0.0, gain.z), bradford_inverse));
		return mul(SRGB_TO_XYZ, mul(adapt, XYZ_TO_SRGB));
	}

	float2 rgb_to_xy(float3 rgb) {
		float3 xyz = mul(rgb, SRGB_TO_XYZ);
		return xyz.xy / max(xyz.x + xyz.y + xyz.z, 1e-6);
	}
]]
return white_balance
