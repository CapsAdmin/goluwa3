local Texture = import("goluwa/render/texture.lua")
-- rings with ticks and broken arcs like an instrument, strongest in the top right corner and gone before the other two edges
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
		float2 from_center = px - float2(46.0, 6.0);
		float r = length(from_center);
		float turn = atan2(from_center.y, from_center.x) / 6.2831853 + 0.5;
		float a = 0.0;
		// rings
		a += clamp(1.0 - abs(r - 58.0), 0.0, 1.0) * 0.7;
		a += clamp(1.0 - abs(r - 84.0), 0.0, 1.0) * 0.9;
		a += clamp(1.0 - abs(r - 122.0), 0.0, 1.0) * 0.6;
		a += clamp(1.0 - abs(r - 178.0), 0.0, 1.0) * 0.5;
		// 72 short ticks, 12 long ones
		float small_tick = abs(frac(turn * 72.0) - 0.5) * r * 6.2831853 / 72.0;
		float large_tick = abs(frac(turn * 12.0) - 0.5) * r * 6.2831853 / 12.0;
		a += clamp(r - 86.0 + 0.5, 0.0, 1.0) * clamp(91.0 - r + 0.5, 0.0, 1.0) * clamp(1.0 - small_tick, 0.0, 1.0) * 0.9;
		a += clamp(r - 116.0 + 0.5, 0.0, 1.0) * clamp(128.0 - r + 0.5, 0.0, 1.0) * clamp(1.0 - large_tick, 0.0, 1.0);
		// broken arcs
		a += clamp(r - 98.0 + 0.5, 0.0, 1.0) * clamp(103.0 - r + 0.5, 0.0, 1.0) * step(frac(turn * 3.0 + 0.12), 0.42) * 0.5;
		a += clamp(r - 150.0 + 0.5, 0.0, 1.0) * clamp(152.0 - r + 0.5, 0.0, 1.0) * step(frac(turn * 5.0), 0.6) * 0.7;
		float fade = pow(clamp(1.0 - length(px) / reach, 0.0, 1.0), 0.8) * smoothstep(0.0, 0.25, min(uv.x, uv.y));
		return float4(1.0, 1.0, 1.0, clamp(a, 0.0, 1.0) * fade);
	]],
			width,
			height,
			options.reach or 215
		)
	)
	return texture
end
