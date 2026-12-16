-- what happens to the light before it is tonemapped
local filters = import("goluwa/render3d/post/filters.lua")
-- a light small enough to throw rays or streaks: far brighter than what is around it, whatever the exposure
local POINT_LIGHT = [[
	float luma_of(float3 c) {
		return dot(c, float3(0.299, 0.587, 0.114));
	}

	float point_light(float2 uv, float2 texel) {
		float center = luma_of(read_input(uv));
		float around = 0.0;

		for (int i = 0; i < 4; i++) {
			float2 offset = float2(i < 2 ? (i == 0 ? -1.0 : 1.0) : 0.0, i < 2 ? 0.0 : (i == 2 ? -1.0 : 1.0));
			around += luma_of(read_input(uv + offset * texel * 14.0));
		}

		return saturate(center / max(around * 0.25, 1e-4) * 0.25 - 0.75);
	}
]]
filters.Register{
	Name = "gain",
	Label = "Gain",
	Category = "Camera",
	Domain = "pre",
	Help = "more or less light, on top of the camera's metering",
	Params = {{key = "stops", default = 1, min = -3, max = 4, help = "stops of light added"}},
	Passes = {
		{Name = "expose", Shader = [[float3 filter_pixel(float2 uv) { return read_input(uv) * exp2(params.stops); }]]},
	},
}
filters.Register{
	Name = "star",
	Label = "Star rays",
	Category = "Lens",
	Domain = "pre",
	Help = "rays around small bright lights",
	Params = {
		{key = "amount", default = 0.4, min = 0, max = 1, help = "brightness of the rays"},
		{key = "length", default = 30, min = 8, max = 80, help = "length in pixels of a 1080 line picture"},
	},
	Passes = {
		{
			Name = "rays",
			Shader = POINT_LIGHT .. [[
				float3 filter_pixel(float2 uv) {
					float2 texel = 1.0 / filter_data.output_size;
					float reach = params.length * filter_data.output_size.y / 1080.0 / 10.0;
					float3 rays = float3(0.0);

					for (int i = 0; i < 6; i++) {
						float angle = 0.5236 + 1.0472 * float(i);
						float2 direction = float2(cos(angle), sin(angle)) * texel * reach;

						for (int n = 1; n <= 10; n++) {
							float2 at = uv + direction * float(n);
							float light = point_light(at, texel);

							if (light > 0.0) rays += read_input(at) * light * (1.0 - float(n) / 11.0);
						}
					}

					return read_input(uv) + rays * params.amount * 0.15;
				}
			]],
		},
	},
}
filters.Register{
	Name = "smear",
	Label = "CCD smear",
	Category = "Camera",
	Domain = "pre",
	Help = "a vertical streak through bright lights, a CCD sensor's fault",
	Params = {{key = "amount", default = 0.4, min = 0, max = 1, help = "brightness of the streak"}},
	Passes = {
		{
			Name = "streak",
			Shader = POINT_LIGHT .. [[
				float3 filter_pixel(float2 uv) {
					float2 texel = 1.0 / filter_data.output_size;
					float3 streak = float3(0.0);

					for (int n = 0; n < 32; n++) {
						float2 at = float2(uv.x, (float(n) + 0.5) / 32.0);
						float light = point_light(at, texel);

						if (light > 0.0) streak = max(streak, read_input(at) * light);
					}

					return read_input(uv) + luma_of(streak) * float3(0.8, 0.75, 1.0) * params.amount * 0.25;
				}
			]],
		},
	},
}
