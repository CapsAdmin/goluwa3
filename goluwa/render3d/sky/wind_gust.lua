return [[
	float wind_gust(vec2 position_xz, vec2 direction_xz, float time) {
		float gust_time = time - dot(position_xz, direction_xz) / 6.0;
		return 0.5 * sin(gust_time * 0.71) + 0.3 * sin(gust_time * 1.63 + 1.7) + 0.2 * sin(gust_time * 2.87 + 4.1);
	}
]]
