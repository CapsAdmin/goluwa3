local Texture = import("goluwa/render/texture.lua")
-- a grid of dots that shrink away from the corner, strongest in the top right corner and gone before the other two edges
return function(options)
	options = options or {}
	local width = options.width or 320
	local height = options.height or 200
	local texture = Texture.New{
		width = width,
		height = height,
		format = options.format or "r8g8b8a8_unorm",
		mip_map_levels = 1,
		sampler = options.sampler or
			{
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			},
	}
	texture:Shade(
		string.format(
			[[
		float2 px = float2(1.0 - uv.x, 1.0 - uv.y) * float2(%f, %f);
		float reach = %f;
		float spacing = %f;
		float2 cell = frac(px / spacing) * spacing - spacing * 0.5;
		float radius = lerp(1.5, 0.5, clamp(length(px) / reach, 0.0, 1.0));
		float a = clamp(radius - length(cell) + 0.5, 0.0, 1.0);
		float fade = pow(clamp(1.0 - length(px) / reach, 0.0, 1.0), 0.8) * smoothstep(0.0, 0.25, min(uv.x, uv.y));
		return float4(1.0, 1.0, 1.0, clamp(a, 0.0, 1.0) * fade);
	]],
			width,
			height,
			options.reach or 270,
			options.spacing or 7
		)
	)
	return texture
end
