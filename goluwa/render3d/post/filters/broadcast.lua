-- how analog television carried a picture: color and brightness on one wire, through the air, to a set that has to
-- keep in step with it
local filters = import("goluwa/render3d/post/filters.lua")
-- samples across a 4:3 line at four times the color carrier, and the lines that show, NTSC and PAL
local SYSTEMS = {{754, 480}, {948, 576}}

local function signal_size(params, width, height)
	local system = SYSTEMS[params.system == "pal" and 2 or 1]
	local samples = math.floor(system[1] * (width / height) / (4 / 3) / 2 + 0.5) * 2
	return samples, system[2]
end

-- the phase of the color carrier at a sample. Four samples a cycle, half a cycle (PAL a quarter) further each line
local CARRIER = [[
	float carrier_phase(int2 pixel) {
		float frame = fmod(floor(filter_data.time * 30.0), 4.0);
		float per_line = params.system == 0 ? 2.0 : 1.0;

		return 1.5707963 * (float(pixel.x) + per_line * float(pixel.y) + 2.0 * frame);
	}

	// PAL turns one of the two color signals over every other line
	float carrier_switch(int2 pixel) {
		return params.system == 1 && (pixel.y & 1) != 0 ? -1.0 : 1.0;
	}
]]
filters.Register{
	Name = "composite",
	Label = "Composite signal",
	Category = "Broadcast",
	Help = "color and brightness encoded into one signal and taken apart again: crawling dots, rainbows, smeared color",
	Params = {
		{
			key = "system",
			default = "ntsc",
			enums = {"ntsc", "pal"},
			help = "the color standard",
		},
		{
			key = "bandwidth",
			default = 0.4,
			min = 0,
			max = 1,
			help = "how sharp the color stays",
		},
		{key = "color", default = 1, min = 0, max = 2, help = "the set's color control"},
		{
			key = "drift",
			default = 0.3,
			min = 0,
			max = 1,
			help = "errors in the carrier's phase: NTSC changes hue, PAL averages it away into paler color",
		},
		{
			key = "comb",
			default = false,
			help = "a better set, which compares neighbouring lines to pull color and brightness apart",
		},
	},
	Presets = {pal = {system = "pal"}},
	Passes = {
		{
			-- what the transmitter sends: one number a sample
			Name = "encode",
			Size = signal_size,
			Shader = CARRIER .. [[
				float3 filter_pixel(float2 uv) {
					int2 pixel = int2(uv * filter_data.output_size);
					float2 step_size = float2(1.0 / filter_data.output_size.x, 0.0);
					float y = rgb_to_yiq(read_input(uv)).x * 0.5;
					y += (rgb_to_yiq(read_input(uv - step_size * 0.5)).x + rgb_to_yiq(read_input(uv + step_size * 0.5)).x) * 0.25;
					// color is sent much coarser than brightness
					float2 chroma = float2(0.0);
					float total = 0.0;
					int radius = int(round(lerp(6.0, 2.0, params.bandwidth)));

					for (int i = -radius; i <= radius; i++) {
						float weight = 1.0 - abs(float(i)) / float(radius + 1);
						chroma += rgb_to_yiq(read_input(uv + step_size * float(i))).yz * weight;
						total += weight;
					}

					chroma /= total;
					float error = params.drift * 1.4 * (filter_noise(float2(filter_data.time * 0.6, float(pixel.y) * 0.015)) - 0.5);
					float phase = carrier_phase(pixel) + error * carrier_switch(pixel);

					return float3(y + chroma.x * cos(phase) + chroma.y * sin(phase) * carrier_switch(pixel), 0.0, 0.0);
				}
			]],
		},
		{
			Name = "decode",
			Size = signal_size,
			Shader = CARRIER .. [[
				// the color carried around a sample, everything that changes at the carrier's rate being taken for color
				float2 demodulate(int2 pixel, int radius) {
					float2 sum = float2(0.0);
					float total = 0.0;

					for (int i = -radius; i <= radius; i++) {
						int2 p = pixel + int2(i, 0);
						float weight = 0.5 + 0.5 * cos(3.1415926 * float(i) / float(radius + 1));
						float phase = carrier_phase(p);
						sum += float2(cos(phase), sin(phase) * carrier_switch(p)) * load_previous(p).x * weight;
						total += weight;
					}

					return 2.0 * sum / total;
				}

				float3 filter_pixel(float2 uv) {
					int2 pixel = int2(uv * filter_data.output_size);
					int2 above = pixel - int2(0, 1);
					float signal = load_previous(pixel).x;
					int radius = int(round(lerp(11.0, 5.0, params.bandwidth)));
					float2 chroma = demodulate(pixel, radius);
					// PAL's delay line: the line above, whose phase error is the other way round
					if (params.system == 1) chroma = 0.5 * (chroma + demodulate(above, radius));

					float y;

					if (params.comb != 0 && params.system == 0) {
						// the carrier is upside down on the line above, what differs is color
						y = signal - 0.5 * (signal - load_previous(above).x);
					} else {
						float2 narrow = demodulate(pixel, 3);
						float phase = carrier_phase(pixel);
						y = signal - (narrow.x * cos(phase) + narrow.y * sin(phase) * carrier_switch(pixel));
					}

					return saturate(yiq_to_rgb(float3(y, chroma * params.color)));
				}
			]],
		},
		{
			Name = "screen",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float2 size = float2(texture_size(TEXTURE(filter_data.previous_tex), 0));
					float row = uv.y * size.y - 0.5;
					float blend = saturate((frac(row) - 0.5) * (filter_data.output_size.y / size.y) + 0.5);

					return read_previous(float2(uv.x, (floor(row) + blend + 0.5) / size.y));
				}
			]],
		},
	},
}
filters.Register{
	Name = "reception",
	Label = "Antenna reception",
	Category = "Broadcast",
	Help = "what the air does to a broadcast: snow, double images, interference and a rolling hum band",
	Params = {
		{
			key = "signal",
			default = 0.75,
			min = 0,
			max = 1,
			help = "how strong the signal is, 1 is clean",
		},
		{
			key = "ghost",
			default = 0.25,
			min = 0,
			max = 1,
			help = "strength of the echo off a hill or a building",
		},
		{
			key = "ghost_distance",
			default = 0.02,
			min = 0,
			max = 0.15,
			help = "how far right of the picture the echo lands, as a share of its width",
		},
		{
			key = "interference",
			default = 0.1,
			min = 0,
			max = 1,
			help = "diagonal lines of another transmitter",
		},
		{
			key = "hum",
			default = 0.2,
			min = 0,
			max = 1,
			help = "a dark band rolling up, mains in the signal",
		},
	},
	Passes = {
		{
			Name = "air",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float2 echo = float2(params.ghost_distance, 0.0);
					float3 color = read_input(uv);
					color += (read_input(uv - echo) - color * 0.5) * params.ghost * 0.5;
					float3 yiq = rgb_to_yiq(color);
					// a set that loses the color carrier turns the color off
					// a weak one wavers, and the color comes and goes with it
					float waver = (filter_noise(float2(filter_data.time * 0.9, 5.0)) - 0.5) * 0.7 * (1.0 - params.signal);
					yiq.yz *= smoothstep(0.25, 0.6, params.signal + waver);
					float frame = floor(filter_data.time * 60.0);
					float line_index = floor(uv.y * 480.0);
					float snow = filter_noise(float2(uv.x * 420.0 + filter_hash(float3(line_index, frame, 3.0)) * 97.0, line_index * 17.0 + frame * 31.0));
					snow = saturate((snow - 0.5) * 1.8 + 0.5);
					float weight = pow(1.0 - params.signal, 1.5);
					yiq.x = lerp(yiq.x, snow, weight);
					yiq.x += params.interference * 0.12 * sin(uv.x * 520.0 + uv.y * 900.0 + filter_data.time * 37.0);
					yiq.x *= 1.0 - params.hum * 0.3 * pow(0.5 + 0.5 * sin(6.2831853 * (uv.y + filter_data.time * 0.11)), 3.0);

					return saturate(yiq_to_rgb(yiq));
				}
			]],
		},
	},
}
filters.Register{
	Name = "sync",
	Label = "Picture sync",
	Category = "Broadcast",
	Help = "a set losing step with the signal: the picture rolls, tears, or bends after bright parts",
	Params = {
		{
			key = "roll",
			default = 0,
			min = 0,
			max = 1,
			help = "share of the time the picture is rolling",
		},
		{
			key = "tear",
			default = 0.25,
			min = 0,
			max = 1,
			help = "bands of lines pulled sideways",
		},
		{
			key = "bend",
			default = 0.35,
			min = 0,
			max = 1,
			help = "lines starting late after bright ones",
		},
	},
	Passes = {
		{
			Name = "hold",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float2 at = uv;
					float bar = 1.0;
					float cycle = frac(filter_data.time / 6.0);

					if (cycle < params.roll) {
						// it slips, runs and catches again
						float travel = smoothstep(0.0, 1.0, cycle / params.roll) * 3.0;
						at.y = frac(at.y + travel);
						if (frac(travel) > 0.001) bar = smoothstep(0.02, 0.035, min(at.y, 1.0 - at.y));
					}

					float line_index = floor(at.y * 480.0);
					float frame = floor(filter_data.time * 30.0);
					float brightness = 0.0;

					for (int i = 0; i < 6; i++) {
						brightness += rgb_to_yiq(read_input(float2((float(i) + 0.5) / 6.0, at.y - 3.0 / 480.0))).x / 6.0;
					}

					float offset = params.bend * 0.025 * (brightness - 0.5);
					// the top of the picture, before the set has caught up
					offset += params.bend * 0.03 * exp(-at.y * 14.0) * sin(filter_data.time * 1.7 + at.y * 20.0);
					float band = smoothstep(0.62, 0.9, filter_noise(float2(at.y * 9.0, filter_data.time * 2.3)));
					offset += params.tear * band * (0.04 + 0.03 * (filter_noise(float2(line_index * 0.7, frame * 5.0)) - 0.5));
					at.x += offset;

					return at.x < 0.0 || at.x > 1.0 ? float3(0.0) : read_input(at) * bar;
				}
			]],
		},
	},
}
