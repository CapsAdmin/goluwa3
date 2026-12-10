local noise = {}
noise.WORLD = [=[
static const float2x2 PN_ROT = float2x2(0.80, 0.60, -0.60, 0.80);

float2 pn_hash(float2 p) {
	p = float2(dot(p, float2(127.1, 311.7)), dot(p, float2(269.5, 183.3)));
	return -1.0 + 2.0 * frac(sin(p) * 43758.5453123);
}

float pn_noise(float2 p) {
	float2 i = floor(p);
	float2 f = frac(p);
	float2 u = f * f * (3.0 - 2.0 * f);
	return lerp(
		lerp(dot(pn_hash(i), f), dot(pn_hash(i + float2(1.0, 0.0)), f - float2(1.0, 0.0)), u.x),
		lerp(dot(pn_hash(i + float2(0.0, 1.0)), f - float2(0.0, 1.0)), dot(pn_hash(i + float2(1.0, 1.0)), f - float2(1.0, 1.0)), u.x),
		u.y
	) * 1.6;
}

float pn_fbm(float2 p, int octaves) {
	float sum = 0.0;
	float amp = 0.5;
	float norm = 0.0;

	for (int i = 0; i < octaves; i++) {
		sum += pn_noise(p) * amp;
		norm += amp;
		p = mul(p, PN_ROT) * 2.02 + float2(1.7, 9.2);
		amp *= 0.5;
	}

	return sum / norm;
}

float pn_ridged(float2 p, int octaves, float offset, float gain) {
	float sum = 0.0;
	float amp = 0.5;
	float weight = 1.0;
	float norm = 0.0;

	for (int i = 0; i < octaves; i++) {
		float n = offset - abs(pn_noise(p));
		n = n * n * weight;
		weight = clamp(n * gain, 0.0, 1.0);
		sum += n * amp;
		norm += amp;
		p = mul(p, PN_ROT) * 2.1 + float2(3.1, -4.7);
		amp *= 0.5;
	}

	return sum / norm;
}

float pn_octave_fade(float wavelength, float step) {
	return 1.0 - smoothstep(wavelength * 0.2, wavelength * 0.5, step);
}

float pn_fbm_lod(float2 p, int octaves, float wavelength, float step) {
	float sum = 0.0;
	float amp = 0.5;
	float norm = 0.0;

	for (int i = 0; i < octaves; i++) {
		sum += pn_noise(p) * amp * pn_octave_fade(wavelength, step);
		norm += amp;
		p = mul(p, PN_ROT) * 2.02 + float2(1.7, 9.2);
		amp *= 0.5;
		wavelength *= 0.5;
	}

	return sum / norm;
}

float pn_ridged_lod(float2 p, int octaves, float offset, float gain, float wavelength, float step) {
	float sum = 0.0;
	float amp = 0.5;
	float weight = 1.0;
	float norm = 0.0;

	for (int i = 0; i < octaves; i++) {
		float n = offset - abs(pn_noise(p));
		n = n * n * weight;
		weight = clamp(n * gain, 0.0, 1.0);
		sum += n * amp * pn_octave_fade(wavelength, step);
		norm += amp;
		p = mul(p, PN_ROT) * 2.1 + float2(3.1, -4.7);
		amp *= 0.5;
		wavelength *= 0.5;
	}

	return sum / norm;
}

float pn_cells(float2 p) {
	float2 i = floor(p);
	float2 f = frac(p);
	float best = 8.0;

	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			float2 cell = float2(float(x), float(y));
			float2 point = cell + pn_hash(i + cell) * 0.5 + 0.5;
			best = min(best, dot(point - f, point - f));
		}
	}

	return sqrt(best);
}
]=]
noise.TILE = [=[
float tile_hash(float2 p) {
	p = frac(p * float2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return frac(p.x * p.y);
}

float2 tile_hash2(float2 p) {
	return float2(tile_hash(p), tile_hash(p + 17.0));
}

float tile_noise(float2 p, float2 period) {
	float2 i = floor(p);
	float2 f = frac(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = tile_hash(floored_mod(i, period));
	float b = tile_hash(floored_mod(i + float2(1.0, 0.0), period));
	float c = tile_hash(floored_mod(i + float2(0.0, 1.0), period));
	float d = tile_hash(floored_mod(i + float2(1.0, 1.0), period));
	return lerp(lerp(a, b, f.x), lerp(c, d, f.x), f.y);
}

float tile_noise(float2 p, float period) {
	return tile_noise(p, float2(period));
}

float tile_gradient(float2 p, float period) {
	float2 i = floor(p);
	float2 f = frac(p);
	float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float2 ga = tile_hash2(floored_mod(i, period)) * 2.0 - 1.0;
	float2 gb = tile_hash2(floored_mod(i + float2(1.0, 0.0), period)) * 2.0 - 1.0;
	float2 gc = tile_hash2(floored_mod(i + float2(0.0, 1.0), period)) * 2.0 - 1.0;
	float2 gd = tile_hash2(floored_mod(i + float2(1.0, 1.0), period)) * 2.0 - 1.0;
	return lerp(
		lerp(dot(ga, f), dot(gb, f - float2(1.0, 0.0)), u.x),
		lerp(dot(gc, f - float2(0.0, 1.0)), dot(gd, f - float2(1.0, 1.0)), u.x),
		u.y
	) * 1.4;
}

float tile_fbm(float2 uv, float2 period, int octaves, float gain) {
	float sum = 0.0;
	float amp = 0.5;
	float norm = 0.0;
	float2 p = uv * period;

	for (int i = 0; i < octaves; i++) {
		sum += tile_noise(p, period) * amp;
		norm += amp;
		p *= 2.0;
		period *= 2.0;
		amp *= gain;
	}

	return sum / norm;
}

float tile_fbm(float2 uv, float period, int octaves, float gain) {
	return tile_fbm(uv, float2(period), octaves, gain);
}

float2 tile_warp(float2 uv, float period, float amount) {
	return uv + float2(tile_gradient(uv * period, period), tile_gradient(uv * period + float2(37.0, 11.0), period)) * amount;
}

float tile_gfbm(float2 uv, float period, int octaves, float gain) {
	float sum = 0.0;
	float amp = 0.5;
	float norm = 0.0;
	float2 p = uv * period;

	for (int i = 0; i < octaves; i++) {
		sum += tile_gradient(p, period) * amp;
		norm += amp;
		p *= 2.0;
		period *= 2.0;
		amp *= gain;
	}

	return sum / norm;
}

float tile_ridged(float2 uv, float period, int octaves, float gain) {
	float sum = 0.0;
	float amp = 0.5;
	float norm = 0.0;
	float weight = 1.0;
	float2 p = uv * period;

	for (int i = 0; i < octaves; i++) {
		float n = 1.0 - abs(tile_gradient(p, period));
		n = n * n * weight;
		weight = clamp(n * 2.0, 0.0, 1.0);
		sum += n * amp;
		norm += amp;
		p *= 2.0;
		period *= 2.0;
		amp *= gain;
	}

	return sum / norm;
}

float3 tile_cells(float2 uv, float period) {
	float2 p = uv * period;
	float2 i = floor(p);
	float2 f = frac(p);
	float best = 8.0;
	float2 best_id = float2(0.0);

	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			float2 cell = float2(float(x), float(y));
			float2 wrapped = floored_mod(i + cell, period);
			float2 point = cell + tile_hash2(wrapped);
			float d = dot(point - f, point - f);

			if (d < best) {
				best = d;
				best_id = wrapped;
			}
		}
	}

	return float3(sqrt(best), best_id);
}

float2 tile_cells2(float2 uv, float period) {
	float2 p = uv * period;
	float2 i = floor(p);
	float2 f = frac(p);
	float best = 8.0;
	float second = 8.0;

	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			float2 cell = float2(float(x), float(y));
			float2 point = cell + tile_hash2(floored_mod(i + cell, period));
			float d = dot(point - f, point - f);

			if (d < best) {
				second = best;
				best = d;
			} else if (d < second) {
				second = d;
			}
		}
	}

	return sqrt(float2(best, second));
}
]=]
return noise
