local Texture = import("goluwa/render/texture.lua")
-- soft specks of different sizes at random places, repeated in every direction. it is large so that a window does not
-- show the same ones twice
return function(options)
	options = options or {}
	local size = options.size or 1024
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
		float size = %f;
		float sum = 0.0;

		for (int i = 1; i <= %d; i++) {
			// pcg3d
			uint3 v = uint3(uint(i), uint(i) * 7u + 3u, 11u) * 1664525u + 1013904223u;
			v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
			v ^= v >> 16u;
			v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
			float3 rnd = float3(v) / 4294967296.0;
			// a few large ones among many small ones
			rnd.z *= rnd.z;
			// the shortest way to the speck, over the edge of the texture too
			float2 to = abs(uv - rnd.xy);
			float dist = length(min(to, 1.0 - to)) * size;
			float radius = lerp(0.6, 1.7, rnd.z);
			float core = clamp(radius - dist + 0.5, 0.0, 1.0);
			float halo = pow(clamp(1.0 - dist / (radius * 6.0), 0.0, 1.0), 3.0) * 0.35;
			sum += (core + halo) * lerp(0.4, 1.0, rnd.z);
		}

		return float4(1.0, 1.0, 1.0, clamp(sum, 0.0, 1.0));
	]],
			size,
			options.count or 90
		)
	)
	return texture
end
