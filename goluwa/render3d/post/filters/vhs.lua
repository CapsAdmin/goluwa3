local render = import("goluwa/render/render.lua")
local filters = import("goluwa/render3d/post/filters.lua")
-- the visible lines of an NTSC picture, what the tape holds is made at this height
local LINES = 480
filters.Register{
	Name = "vhs",
	Label = "VHS",
	Stage = "tape",
	Help = "the picture as recorded on and played back from a VHS tape",
	Params = {
		{
			key = "softness",
			default = 0.5,
			min = 0,
			max = 1,
			help = "horizontal blur of the brightness",
		},
		{
			key = "chroma_bleed",
			default = 0.5,
			min = 0,
			max = 1,
			help = "how far color smears to the right",
		},
		{
			key = "noise",
			default = 0.3,
			min = 0,
			max = 1,
			help = "grain of the brightness and blotches of color",
		},
		{
			key = "jitter",
			default = 0.3,
			min = 0,
			max = 1,
			help = "lines that do not start where they should",
		},
		{
			key = "tracking",
			default = 0.2,
			min = 0,
			max = 1,
			help = "a rolling band of noise, dropouts and the torn lines at the bottom",
		},
		{
			key = "sharpen",
			default = 0.5,
			min = 0,
			max = 1,
			help = "the player's edge boost, halos beside edges",
		},
		{
			key = "fade",
			default = 0.3,
			min = 0,
			max = 1,
			help = "lifted blacks and washed out color",
		},
		{key = "pillarbox", default = false, help = "black bars for a 4:3 picture"},
	},
	Presets = {
		["fresh tape"] = {
			softness = 0.25,
			chroma_bleed = 0.3,
			noise = 0.12,
			jitter = 0.1,
			tracking = 0,
			fade = 0.1,
		},
		["worn tape"] = {
			softness = 0.8,
			chroma_bleed = 0.8,
			noise = 0.6,
			jitter = 0.6,
			tracking = 0.7,
			sharpen = 0.7,
			fade = 0.6,
		},
	},
	Passes = {
		{
			Name = "tape",
			Size = function()
				local size = render.GetRenderImageSize()
				return math.floor(LINES * size.x / size.y + 0.5), LINES
			end,
			-- outputs YIQ, the tape keeps brightness and color apart and loses far more of the color
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float2 size = filter_data.output_size;
					float line_index = floor(uv.y * size.y);
					float frame = floor(filter_data.time * 30.0);
					float offset = (filter_hash(float3(line_index, frame, 3.0)) - 0.5) * params.jitter * 0.005;
					offset += (filter_noise(float2(line_index * 0.06, filter_data.time * 4.0)) - 0.5) * params.jitter * 0.006;

					// the head switches just below the picture, its last lines are pulled sideways
					float switching = smoothstep(0.965, 1.0, uv.y) * params.tracking;
					offset += switching * (0.05 + 0.03 * filter_noise(float2(line_index * 0.5, frame)));

					float band_y = frac(filter_data.time * 0.07);
					float band = params.tracking * smoothstep(0.06, 0.0, abs(uv.y - band_y));
					offset += band * (filter_noise(float2(line_index * 0.4, frame * 7.0)) - 0.5) * 0.03;

					float2 at = float2(uv.x + offset, uv.y);
					float texel = 1.0 / size.x;
					float quarter_line = 0.25 / size.y;
					float luma = 0.0;
					float luma_weight = 0.0;
					float2 chroma = float2(0.0);
					float chroma_weight = 0.0;
					float luma_step = texel * (0.35 + 1.1 * params.softness);
					float chroma_step = texel * (1.0 + 3.5 * params.chroma_bleed);

					for (int i = -4; i <= 4; i++) {
						float weight = exp(-float(i * i) / 6.0);
						float2 luma_at = at + float2(float(i) * luma_step, 0.0);
						luma += weight * rgb_to_yiq(0.5 * (read_input(luma_at - float2(0.0, quarter_line)) + read_input(luma_at + float2(0.0, quarter_line)))).x;
						luma_weight += weight;
						// color lags behind the brightness
						float2 chroma_at = at + float2(float(i) * chroma_step - params.chroma_bleed * 5.0 * texel, 0.0);
						chroma += weight * rgb_to_yiq(read_input(chroma_at)).yz;
						chroma_weight += weight;
					}

					float3 yiq = float3(luma / luma_weight, chroma / chroma_weight);
					float2 pixel = floor(uv * size);
					yiq.x += (filter_hash(float3(pixel.x * 0.5, pixel.y, frame)) - 0.5) * params.noise * 0.16;
					float2 blotch = float2(pixel.x / 14.0, pixel.y / 2.0);
					yiq.y += (filter_noise(blotch + frame * 17.0) - 0.5) * params.noise * 0.12;
					yiq.z += (filter_noise(blotch + frame * 31.0) - 0.5) * params.noise * 0.12;

					float grain = filter_hash(float3(floor(pixel.x / 3.0), pixel.y, frame + 11.0));
					yiq.x = lerp(yiq.x, grain, saturate(band * 0.7 + switching * 0.5) * step(0.45, grain));

					// dropouts, short white streaks where the tape has lost its coating
					float segment = floor(uv.x * 12.0);

					if (filter_hash(float3(line_index, segment, frame + 5.0)) > 1.0 - 0.0015 * params.tracking) {
						float along = frac(uv.x * 12.0);
						yiq = lerp(yiq, float3(1.0, 0.0, 0.0), smoothstep(0.0, 0.05, along) * (1.0 - along));
					}

					// the torn lines run past the end of the picture
					if (switching > 0.0 && uv.x + offset > 1.0) yiq = float3(0.0);

					return yiq;
				}
			]],
		},
		{
			Name = "screen",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float texel = 1.0 / (480.0 * filter_data.input_size.x / filter_data.input_size.y);
					float3 yiq = read_previous(uv);
					float around = 0.5 * (read_previous(uv - float2(2.0 * texel, 0.0)).x + read_previous(uv + float2(2.0 * texel, 0.0)).x);
					yiq.x += (yiq.x - around) * params.sharpen * 0.9;
					yiq.yz *= 1.0 - 0.35 * params.fade;
					float3 color = saturate(yiq_to_rgb(yiq));
					color = color * (1.0 - 0.14 * params.fade) + float3(0.09, 0.085, 0.1) * params.fade;

					return params.pillarbox != 0 ? color * pillarbox_mask(uv) : color;
				}
			]],
		},
	},
}
