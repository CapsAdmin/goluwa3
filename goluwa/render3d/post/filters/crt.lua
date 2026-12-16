local filters = import("goluwa/render3d/post/filters.lua")
filters.Register{
	Name = "crt",
	Label = "CRT",
	Stage = "display",
	Help = "the picture shown on a CRT television or monitor",
	Params = {
		{key = "curvature", default = 0.4, min = 0, max = 1, help = "bulge of the glass"},
		{
			key = "scanlines",
			default = 0.6,
			min = 0,
			max = 1,
			help = "dark gaps between the lines of the beam",
		},
		{
			key = "lines",
			default = 360,
			min = 120,
			max = 720,
			help = "lines of the picture from top to bottom",
		},
		{
			key = "mask",
			default = 0.4,
			min = 0,
			max = 1,
			help = "the red, green and blue phosphor stripes",
		},
		{
			key = "mask_size",
			default = 1,
			min = 1,
			max = 4,
			help = "width of one phosphor stripe in pixels",
		},
		{
			key = "glow",
			default = 0.3,
			min = 0,
			max = 1,
			help = "light scattered around bright parts",
		},
		{
			key = "persistence",
			default = 0.3,
			min = 0,
			max = 1,
			help = "how long the phosphors keep glowing",
		},
		{key = "vignette", default = 0.3, min = 0, max = 1, help = "darker corners"},
		{key = "pillarbox", default = false, help = "black bars for a 4:3 picture"},
	},
	Presets = {
		["studio monitor"] = {
			curvature = 0.1,
			scanlines = 0.9,
			lines = 240,
			mask = 0.25,
			glow = 0.15,
			persistence = 0.1,
			vignette = 0.1,
		},
		["living room tv"] = {
			curvature = 0.8,
			scanlines = 0.45,
			mask = 0.5,
			mask_size = 2,
			glow = 0.6,
			persistence = 0.45,
			vignette = 0.6,
			pillarbox = true,
		},
	},
	Passes = {
		{
			Name = "phosphor",
			History = true,
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float3 color = read_input(uv);

					if (filter_data.has_history == 0 || params.persistence <= 0.0) return color;

					// what is left after a sixtieth of a second, the same fade at any frame rate
					float keep = pow(0.85 * params.persistence, max(filter_data.frame_time, 0.001) * 60.0);

					return max(color, read_history(uv) * keep);
				}
			]],
		},
		{
			Name = "screen",
			Shader = [[
				float3 beam_line(float x, float line_index) {
					return SRGBToLinear(read_previous(float2(x, (line_index + 0.5) / params.lines)));
				}

				float3 filter_pixel(float2 uv) {
					float2 p = uv * 2.0 - 1.0;
					p *= 1.0 + params.curvature * float2(0.05 * p.y * p.y, 0.08 * p.x * p.x);
					p *= 1.0 - params.curvature * 0.02;
					float2 at = p * 0.5 + 0.5;
					float2 size = filter_data.output_size;
					float2 edge = saturate((1.0 - abs(p)) * size * 0.5);
					float inside = edge.x * edge.y;

					if (params.pillarbox != 0) inside *= pillarbox_mask(at);

					if (inside <= 0.0) return float3(0.0);

					// lines thinner than a few pixels cannot be drawn without moire, they fade out
					float visible = params.scanlines * saturate(size.y / params.lines - 1.5);
					float3 color = SRGBToLinear(read_previous(at));

					if (visible > 0.0) {
						float position = at.y * params.lines - 0.5;
						float first = floor(position);
						float3 beam = float3(0.0);

						for (int i = 0; i < 2; i++) {
							float3 light = beam_line(at.x, first + float(i));
							float distance_to = position - (first + float(i));
							// a brighter beam is wider
							float3 width = 0.22 + 0.16 * sqrt(light);
							beam += light * exp(-distance_to * distance_to / (2.0 * width * width)) / (width * 2.5066);
						}

						color = lerp(color, beam, visible);
					}

					if (params.glow > 0.0) {
						float3 glow = float3(0.0);
						float2 pixel = 1.0 / size;

						for (int i = 0; i < 16; i++) {
							float angle = 2.39996323 * float(i);
							float radius = sqrt((float(i) + 0.5) / 16.0) * size.y * 0.012;
							glow += SRGBToLinear(read_previous(at + float2(cos(angle), sin(angle)) * radius * pixel));
						}

						color += glow / 16.0 * params.glow * 0.25;
					}

					float2 screen = uv * size;
					int stripe = int(screen.x / max(round(params.mask_size), 1.0)) % 3;
					float3 phosphor = float3(stripe == 0 ? 1.0 : 0.0, stripe == 1 ? 1.0 : 0.0, stripe == 2 ? 1.0 : 0.0);
					color *= lerp(float3(1.0), phosphor, params.mask);
					// make up most of the light the stripes take
					color *= 1.0 / (1.0 - params.mask * 0.5);
					color *= 1.0 - params.vignette * 0.45 * pow(saturate(dot(p, p) * 0.5), 1.5);

					return LinearToSRGB(saturate(color * inside));
				}
			]],
		},
	},
}
