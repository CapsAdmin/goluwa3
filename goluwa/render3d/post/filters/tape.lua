-- the faults of an analog tape
local filters = import("goluwa/render3d/post/filters.lua")
filters.Register{
	Name = "bleed",
	Label = "Chroma bleed",
	Category = "Tape",
	Help = "color lags behind the brightness and smears to the right",
	Params = {{key = "distance", default = 16, min = 0, max = 40, help = "pixels of a 1080 line picture"}},
	Passes = {
		{
			Name = "smear",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float2 reach = float2(params.distance * filter_data.output_size.y / 1080.0 / filter_data.output_size.x, 0.0);
					float2 chroma = float2(0.0);

					for (int i = 0; i < 8; i++) {
						chroma += rgb_to_yiq(read_input(uv - reach * float(i) / 7.0)).yz;
					}

					return saturate(yiq_to_rgb(float3(rgb_to_yiq(read_input(uv)).x, chroma / 8.0)));
				}
			]],
		},
	},
}
filters.Register{
	Name = "jitter",
	Label = "Line jitter",
	Category = "Tape",
	Help = "lines that do not start where they should",
	Params = {
		{key = "amount", default = 0.3, min = 0, max = 1, help = "how far lines are off"},
		{key = "lines", default = 480, min = 120, max = 720, help = "lines of the tape's picture"},
	},
	Passes = {
		{
			Name = "shift",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float line_index = floor(uv.y * params.lines);
					float frame = floor(filter_data.time * 30.0);
					float offset = (filter_hash(float3(line_index, frame, 3.0)) - 0.5) * params.amount * 0.005;
					offset += (filter_noise(float2(line_index * 0.06, filter_data.time * 4.0)) - 0.5) * params.amount * 0.006;

					return read_input(uv + float2(offset, 0.0));
				}
			]],
		},
	},
}
filters.Register{
	Name = "tracking",
	Label = "Tracking",
	Category = "Tape",
	Help = "a rolling band of noise, dropouts and the torn lines at the bottom",
	Params = {
		{key = "amount", default = 0.3, min = 0, max = 1, help = "how badly the tape is read"},
		{key = "lines", default = 480, min = 120, max = 720, help = "lines of the tape's picture"},
	},
	Passes = {
		{
			Name = "tear",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float line_index = floor(uv.y * params.lines);
					float frame = floor(filter_data.time * 30.0);
					// the head switches just below the picture, its last lines are pulled sideways
					float switching = smoothstep(0.965, 1.0, uv.y) * params.amount;
					float offset = switching * (0.05 + 0.03 * filter_noise(float2(line_index * 0.5, frame)));
					float band = params.amount * smoothstep(0.06, 0.0, abs(uv.y - frac(filter_data.time * 0.07)));
					offset += band * (filter_noise(float2(line_index * 0.4, frame * 7.0)) - 0.5) * 0.03;
					float3 yiq = rgb_to_yiq(read_input(uv + float2(offset, 0.0)));
					float2 pixel = floor(uv * float2(params.lines * 1.333, params.lines));
					float grain = filter_hash(float3(floor(pixel.x / 3.0), pixel.y, frame + 11.0));
					yiq.x = lerp(yiq.x, grain, saturate(band * 0.7 + switching * 0.5) * step(0.45, grain));

					// dropouts, short white streaks where the tape has lost its coating
					if (filter_hash(float3(line_index, floor(uv.x * 12.0), frame + 5.0)) > 1.0 - 0.0015 * params.amount) {
						float along = frac(uv.x * 12.0);
						yiq = lerp(yiq, float3(1.0, 0.0, 0.0), smoothstep(0.0, 0.05, along) * (1.0 - along));
					}

					// the torn lines run past the end of the picture
					if (switching > 0.0 && uv.x + offset > 1.0) return float3(0.0);

					return saturate(yiq_to_rgb(yiq));
				}
			]],
		},
	},
}
filters.Register{
	Name = "washout",
	Label = "Washed out",
	Category = "Tape",
	Help = "lifted blacks and weak color",
	Params = {{key = "amount", default = 0.3, min = 0, max = 1, help = "how faded"}},
	Passes = {
		{
			Name = "fade",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float3 yiq = rgb_to_yiq(read_input(uv));
					yiq.yz *= 1.0 - 0.35 * params.amount;

					return saturate(yiq_to_rgb(yiq)) * (1.0 - 0.14 * params.amount) + float3(0.09, 0.085, 0.1) * params.amount;
				}
			]],
		},
	},
}
