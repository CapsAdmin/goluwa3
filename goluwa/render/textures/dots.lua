local Texture = import("goluwa/render/texture.lua")
-- the dots of dot_fade.lua without the fade, repeated in every direction
return function(options)
	options = options or {}
	local spacing = options.spacing or 7
	local size = spacing * (options.cells or 8)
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
	texture:Shade(
		string.format(
			[[
		float spacing = %f;
		float2 px = float2(1.0 - uv.x, 1.0 - uv.y) * %f;
		float2 cell = frac(px / spacing) * spacing - spacing * 0.5;
		return float4(1.0, 1.0, 1.0, clamp(%f - length(cell) + 0.5, 0.0, 1.0));
	]],
			spacing,
			size,
			options.radius or 1
		)
	)
	return texture
end
