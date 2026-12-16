-- the parts of a CRT television
local filters = import("goluwa/render3d/post/filters.lua")
filters.Register{
	Name = "scanlines",
	Label = "Scanlines",
	Category = "Screen",
	Help = "dark gaps between the lines of the beam",
	Params = {
		{key = "amount", default = 0.6, min = 0, max = 1, help = "how dark the gaps are"},
		{key = "lines", default = 360, min = 120, max = 720, help = "lines from top to bottom"},
	},
	Passes = {
		{
			Name = "beam",
			Shader = [[
				float3 beam_line(float x, float line_index) {
					return SRGBToLinear(read_input(float2(x, (line_index + 0.5) / params.lines)));
				}

				float3 filter_pixel(float2 uv) {
					float3 color = SRGBToLinear(read_input(uv));
					// lines thinner than a few pixels cannot be drawn without moire, they fade out
					float visible = params.amount * saturate(filter_data.output_size.y / params.lines - 1.5);

					if (visible > 0.0) {
						float position = uv.y * params.lines - 0.5;
						float first = floor(position);
						float3 beam = float3(0.0);

						for (int i = 0; i < 2; i++) {
							float3 light = beam_line(uv.x, first + float(i));
							float distance_to = position - (first + float(i));
							// a brighter beam is wider
							float3 width = 0.22 + 0.16 * sqrt(light);
							beam += light * exp(-distance_to * distance_to / (2.0 * width * width)) / (width * 2.5066);
						}

						color = lerp(color, beam, visible);
					}

					return LinearToSRGB(saturate(color));
				}
			]],
		},
	},
}
filters.Register{
	Name = "mask",
	Label = "Phosphor mask",
	Category = "Screen",
	Help = "the red, green and blue stripes",
	Params = {
		{key = "amount", default = 0.4, min = 0, max = 1, help = "how distinct the stripes are"},
		{key = "size", default = 1, min = 1, max = 4, help = "width of one stripe in pixels"},
	},
	Passes = {
		{
			Name = "stripes",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					int stripe = int(uv.x * filter_data.output_size.x / max(round(params.size), 1.0)) % 3;
					float3 phosphor = float3(stripe == 0 ? 1.0 : 0.0, stripe == 1 ? 1.0 : 0.0, stripe == 2 ? 1.0 : 0.0);
					float3 color = SRGBToLinear(read_input(uv)) * lerp(float3(1.0), phosphor, params.amount);
					// make up most of the light the stripes take
					return LinearToSRGB(saturate(color / (1.0 - params.amount * 0.5)));
				}
			]],
		},
	},
}
filters.Register{
	Name = "glow",
	Label = "Screen glow",
	Category = "Screen",
	Help = "light scattered around bright parts",
	Params = {{key = "amount", default = 0.3, min = 0, max = 1, help = "how much"}},
	Passes = {
		{
			Name = "scatter",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float2 pixel = 1.0 / filter_data.output_size;
					float3 glow = float3(0.0);

					for (int i = 0; i < 16; i++) {
						float angle = 2.39996323 * float(i);
						float radius = sqrt((float(i) + 0.5) / 16.0) * filter_data.output_size.y * 0.012;
						glow += SRGBToLinear(read_input(uv + float2(cos(angle), sin(angle)) * radius * pixel));
					}

					return LinearToSRGB(saturate(SRGBToLinear(read_input(uv)) + glow / 16.0 * params.amount * 0.25));
				}
			]],
		},
	},
}
filters.Register{
	Name = "persistence",
	Label = "Persistence",
	Category = "Screen",
	Help = "phosphors that keep glowing, trails behind what moves",
	Params = {{key = "amount", default = 0.4, min = 0, max = 1, help = "how long they glow"}},
	Passes = {
		{
			Name = "phosphor",
			History = true,
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float3 color = read_input(uv);

					if (filter_data.has_history == 0 || params.amount <= 0.0) return color;

					// what is left after a sixtieth of a second, the same fade at any frame rate
					float keep = pow(0.85 * params.amount, max(filter_data.frame_time, 0.001) * 60.0);

					return max(color, read_history(uv) * keep);
				}
			]],
		},
	},
}
filters.Register{
	Name = "bars",
	Label = "Side bars",
	Category = "Screen",
	Help = "black bars beside a narrower picture",
	Params = {{key = "aspect", default = 1.333, min = 1, max = 2.4, help = "width over height of the picture"}},
	Passes = {
		{
			Name = "crop",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float aspect = filter_data.input_size.x / filter_data.input_size.y;

					return abs(uv.x - 0.5) * aspect <= 0.5 * params.aspect ? read_input(uv) : float3(0.0);
				}
			]],
		},
	},
}
