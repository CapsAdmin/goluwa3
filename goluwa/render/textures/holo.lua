local Texture = import("goluwa/render/texture.lua")
-- slanted, wavy bands between cyan and violet like the coating of a lens, repeated in every direction. it is smooth
-- enough to be drawn much larger than it is
return function(options)
	options = options or {}
	local size = options.size or 256
	local texture = Texture.New{
		width = size,
		height = size,
		format = options.format or "r8g8b8a8_unorm",
		mip_map_levels = 1,
		sampler = options.sampler or
			{
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "repeat",
				wrap_t = "repeat",
			},
	}
	texture:Shade([[
		const float turn = 6.2831853;
		// only whole numbers of waves, so that it repeats
		float t = uv.x + uv.y + 0.09 * sin(turn * (2.0 * uv.x - uv.y)) + 0.05 * sin(turn * (uv.x + 3.0 * uv.y));
		float violet = 0.5 - 0.5 * cos(turn * t);
		float rose = pow(0.5 + 0.5 * cos(turn * (t - 0.68)), 6.0);
		float3 color = lerp(float3(0.10, 0.85, 1.00), float3(0.52, 0.28, 1.00), violet);
		color = lerp(color, float3(1.00, 0.35, 0.75), rose * 0.5);
		// weaker between the bands
		return float4(color, 0.45 + 0.55 * (0.5 - 0.5 * cos(turn * 2.0 * t)));
	]])
	return texture
end
