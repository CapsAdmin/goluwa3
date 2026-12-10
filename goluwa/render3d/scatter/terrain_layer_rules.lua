return [[

	float4 get_terrain_slope_mask(float steepness, float4 slope_min, float4 slope_max, float4 blend) {
		float4 b = max(blend, float4(0.0001));
		return smoothstep(slope_min, slope_min + b, float4(steepness)) * (float4(1.0) - smoothstep(slope_max - b, slope_max, float4(steepness)));
	}

	float4 get_terrain_cover(float steepness, float height, float4 cover_slope, float4 start, float4 range, float4 power, float4 blend) {
		float4 amount = pow(clamp((float4(height) - start) / max(range, float4(0.001)), float4(0.0), float4(1.0)), power);
		float4 cover = clamp((cover_slope * amount - float4(steepness)) / max(blend, float4(0.0001)), float4(0.0), float4(1.0));
		return cover * float4((cover_slope > float4(0.0)));
	}

	float4 apply_terrain_layer_rules(float4 weights, float steepness, float height, float4 slope_min, float4 slope_max, float4 slope_blend, float4 cover_slope, float4 cover_start, float4 cover_range, float4 cover_power, float4 cover_blend) {
		weights *= get_terrain_slope_mask(steepness, slope_min, slope_max, slope_blend);
		float4 cover = get_terrain_cover(steepness, height, cover_slope, cover_start, cover_range, cover_power, cover_blend);
		weights *= float4((cover_slope <= float4(0.0)));
		float sum = dot(weights, float4(1.0));
		weights = sum > 0.0001 ? weights / sum : float4(0.0);
		float cover_sum = dot(cover, float4(1.0));

		if (cover_sum > 0.0001) {
			float covered = max(max(cover.x, cover.y), max(cover.z, cover.w));
			weights = weights * (1.0 - covered) + cover * (covered / cover_sum);
		}

		return weights;
	}
]]
