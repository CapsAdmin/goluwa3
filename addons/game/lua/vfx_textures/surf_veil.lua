-- water torn off a breaker: a scrap of it that goes milky, opens into holes and threads and leaves drops that last a
-- little longer. Eight steps of that along each row, the long way of the scrap up the tile; three rows of different
-- scraps, and a row of single drops for what is thrown clear. After the veil of local_stuff/swash (src/render/spray)
return {
	Columns = 8,
	Rows = 4,
	TileSize = 128,
	Source = [[
float veil_sum(float2 p, int octaves, float salt) {
	float sum = 0.0;
	float amplitude = 0.56;

	for (int i = 0; i < octaves; i++) {
		sum += amplitude * (value_noise3(float3(p, salt + float(i) * 17.0)) * 2.0 - 1.0);
		p *= 2.0;
		amplitude *= 0.55;
	}

	return sum * 0.8;
}

// drops as cones: cut them at a height and they shrink
float veil_drops(float2 p, float salt) {
	float2 i = floor(p);
	float best = 0.0;

	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			float2 c = i + float2(float(x), float(y));
			float3 h = pcg3d_unorm(uint3(int3(int(c.x) + 4096, int(c.y) + 4096, int(salt))));
			float3 k = pcg3d_unorm(uint3(int3(int(c.x) + 4096, int(c.y) + 4096, int(salt) + 5)));
			float size = lerp(0.16, 0.62, pow(k.x, 2.5));
			best = max(best, (1.0 - length(p - c - h.xy) / size) * lerp(0.55, 1.0, k.y));
		}
	}

	return best;
}

float4 flipbook_frame(float2 local, float phase, float frame) {
	float2 r = local * 2.0 - 1.0;
	float ends = 1.0 - dot(r, r);

	if (ends <= 0.0) return float4(0.0);

	float row = floor(frame / 8.0);

	// what is thrown clear: a drop, solid in the middle with a soft rim so that it stays crisp when small
	if (row > 2.5) return float4(float3(1.0), 1.0 - smoothstep(0.55, 1.0, length(r)));

	// how far it has fallen apart
	float tear = (frame - row * 8.0 + 0.5) / 8.0;
	// the pattern is drawn out together with the water, along the scrap
	float2 uv = float2(r.x * 0.19, r.y * 0.3) + float2(3.7, 9.1) * (row + 1.0);
	float2 warp = float2(veil_sum(uv * 5.0, 2, 3.0), veil_sum(uv * 5.0, 2, 41.0)) * 0.05;
	float lumps = 0.5 + 0.62 * veil_sum((uv + warp) * float2(8.0, 6.0), 4, 71.0);
	float a = 1.0 - abs(veil_sum((uv + warp * 1.4) * float2(20.0, 5.0), 3, 113.0)) * 2.6;
	float b = 1.0 - abs(veil_sum((uv - warp) * float2(34.0, 9.0), 2, 157.0)) * 2.6;
	float threads = 0.5 + 0.5 * (0.62 * a + 0.38 * b - 0.35);
	float drops = max(max(veil_drops(uv * 16.0, 201.0), veil_drops(uv * 27.0, 233.0) * 0.9), max(veil_drops(uv * 44.0, 277.0) * 0.75, 0.0));
	float fine = 0.5 + 0.55 * veil_sum((uv + warp * 0.6) * float2(28.0, 20.0), 3, 311.0);
	float body = ends * 0.80 + (lumps - 0.5) * 1.25 + (threads - 0.5) * 0.65 + (fine - 0.5) * 0.35;
	// ragged from the start: it was torn off, not poured
	float wear = tear * 0.95 + 0.14;
	float soft = 0.1;
	float film = smoothstep(wear, wear + 2.0 * soft, body);
	// where the film is gone, drops remain for a while
	float loose = smoothstep(wear - 0.55, wear - 0.05, body) * smoothstep(0.1, 0.35, tear);
	float gone = lerp(0.30, 1.02, tear);
	float beads = smoothstep(gone, gone + 0.16, drops) * loose;
	// water just torn off is still clear, it turns white as it fills with air
	float thick = clamp((body - wear) * 1.5, 0.0, 1.0);
	float froth = clamp(0.9 * (0.25 + 2.2 * tear) + 0.55 * thick - 0.12, 0.08, 1.0);
	float cover = max(film * lerp(0.6, 0.97, max(froth, thick * 0.6)), beads * 0.85);
	float alpha = cover * (1.0 - smoothstep(0.85, 1.0, tear)) * smoothstep(0.0, 0.25, ends);
	// milky lumps, darker in their dents, lighter where thin
	float dent = clamp(0.80 + (lumps - 0.5) * 1.1 + (threads - 0.5) * 0.4, 0.4, 1.15);
	float shade = lerp(0.72, 1.0, max(froth, beads)) * dent / 1.15;
	return float4(float3(shade), alpha);
}
]],
}
