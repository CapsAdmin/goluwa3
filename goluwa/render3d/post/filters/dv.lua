-- An interlaced video camera of the tape era. It exposes half of the lines every sixtieth of a second, the odd ones
-- then the even ones, and a video frame holds one of each. Played on a screen that shows whole frames, what moved in
-- between stands apart line by line: the combing along the edges of anything moving.
local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local filters = import("goluwa/render3d/post/filters.lua")
local FIELD_RATE = 60
local camera = {engine_frame = -1, field = -1, parity = 0, advanced = 2, new_frame = 1}

local function get_size()
	local size = render.GetRenderImageSize()
	local lines = math.floor(pvars.Get("r_filter_dv_lines") / 2 + 0.5) * 2
	return math.floor(lines * size.x / size.y / 2 + 0.5) * 2, lines
end

filters.Register{
	Name = "dv",
	Label = "Interlaced camcorder",
	Stage = "camera",
	Help = "filmed with an interlaced video camera, as around the year 2000 and in HD until about 2010",
	Params = {
		{
			key = "lines",
			default = 540,
			min = 240,
			max = 1080,
			help = "lines of a video frame, 480 is standard definition",
		},
		{
			key = "blend",
			default = 0,
			min = 0,
			max = 1,
			help = "0 weaves the two fields into combs, 1 mixes them into a ghost",
		},
		{
			key = "bob",
			default = false,
			help = "show each field by itself at 60 a second, as a television does",
		},
		{
			key = "softness",
			default = 0.4,
			min = 0,
			max = 1,
			help = "horizontal blur of the lens and the recording",
		},
		{
			key = "sharpen",
			default = 0.6,
			min = 0,
			max = 1,
			help = "the camera's edge boost, halos beside edges",
		},
		{
			key = "color_width",
			default = 4,
			min = 1,
			max = 8,
			help = "pixels sharing one color, 4 on NTSC DV tape",
		},
		{
			key = "exposure",
			default = 1.6,
			min = -1,
			max = 3,
			help = "stops above the engine's exposure, the sky and other bright parts clip to white",
		},
		{
			key = "saturation",
			default = 0.7,
			min = 0,
			max = 1.5,
			help = "how much color the camera records",
		},
		{
			key = "star",
			default = 0.4,
			min = 0,
			max = 1,
			help = "rays around small bright lights",
		},
		{
			key = "smear",
			default = 0,
			min = 0,
			max = 1,
			help = "vertical streak through bright lights, a CCD sensor's fault",
		},
		{key = "noise", default = 0.2, min = 0, max = 1, help = "grain of the sensor"},
	},
	Presets = {
		["minidv 2000"] = {
			lines = 480,
			softness = 0.55,
			sharpen = 0.7,
			color_width = 4,
			noise = 0.35,
			smear = 0.4,
		},
		["hd 2006"] = {
			lines = 1080,
			softness = 0.2,
			sharpen = 0.45,
			color_width = 2,
			noise = 0.12,
			star = 0.3,
		},
	},
	Camera = function()
		return pvars.Get("r_filter_dv_exposure"), pvars.Get("r_filter_dv_saturation")
	end,
	Block = {{"field_parity", "int"}, {"fields_advanced", "int"}, {"new_frame", "int"}},
	Write = function(block)
		local engine_frame = system.GetFrameNumber()

		if camera.engine_frame ~= engine_frame then
			camera.engine_frame = engine_frame
			local field = math.floor(system.GetElapsedTime() * FIELD_RATE)
			camera.advanced = math.min(field - camera.field, 2)
			-- a video frame is complete once both its fields are in
			camera.new_frame = math.floor(field / 2) ~= math.floor(camera.field / 2) and 1 or 0
			camera.field = field
			camera.parity = field % 2
		end

		block.field_parity = camera.parity
		block.fields_advanced = camera.advanced
		block.new_frame = camera.new_frame
	end,
	Passes = {
		{
			-- what the sensor sees now, at the video's size
			Name = "sensor",
			Size = get_size,
			History = true,
			Shader = [[
				float luma_of(float3 c) {
					return dot(c, float3(0.299, 0.587, 0.114));
				}

				// a light small enough to throw rays, not a bright sky
				float point_light(float2 uv, float2 texel) {
					float center = smoothstep(0.9, 0.99, luma_of(read_input(uv)));

					if (center <= 0.0) return 0.0;

					float around = 0.0;

					for (int i = 0; i < 4; i++) {
						float2 offset = float2(i < 2 ? (i == 0 ? -1.0 : 1.0) : 0.0, i < 2 ? 0.0 : (i == 2 ? -1.0 : 1.0));
						around += luma_of(read_input(uv + offset * texel * 9.0));
					}

					return center * saturate((0.6 - around * 0.25) * 4.0);
				}

				float3 filter_pixel(float2 uv) {
					float2 texel = 1.0 / filter_data.output_size;
					float3 color = float3(0.0);
					float weight_sum = 0.0;

					for (int i = -3; i <= 3; i++) {
						float x = float(i) * 0.5;
						float weight = exp(-x * x / (0.08 + 1.4 * params.softness * params.softness));
						color += weight * read_input(uv + float2(x * texel.x, 0.0));
						weight_sum += weight;
					}

					color /= weight_sum;

					if (params.star > 0.0) {
						float rays = 0.0;

						for (int i = 0; i < 6; i++) {
							float angle = 0.5236 + 1.0472 * float(i);
							float2 direction = float2(cos(angle), sin(angle)) * texel;

							for (int n = 1; n <= 10; n++) {
								rays += point_light(uv + direction * float(n) * 3.0, texel) * (1.0 - float(n) / 11.0);
							}
						}

						color += rays * params.star * 0.3;
					}

					if (params.smear > 0.0) {
						float streak = 0.0;

						for (int n = 0; n < 24; n++) {
							streak = max(streak, point_light(float2(uv.x, (float(n) + 0.5) / 24.0), texel));
						}

						color += float3(0.75, 0.7, 0.85) * streak * params.smear * 0.35;
					}

					float2 pixel = floor(uv * filter_data.output_size);
					float frame = floor(filter_data.time * 60.0);
					color += (filter_hash(float3(pixel, frame)) - 0.5) * params.noise * 0.09;

					return saturate(color);
				}
			]],
		},
		{
			-- the picture being recorded: a new field replaces every other line and leaves the rest
			Name = "fields",
			Size = get_size,
			History = true,
			Reads = {{Name = "last_sensor", Pass = "sensor", LastFrame = true}},
			Shader = [[
				float3 filter_pixel(float2 uv) {
					int2 pixel = int2(uv * filter_data.output_size);
					float3 now = load_previous(pixel);

					if (filter_data.has_history == 0) return now;

					if (filter_data.fields_advanced == 0) return load_history(pixel);

					if (pixel.y % 2 == filter_data.field_parity) return now;

					// rendering slower than the fields come, the other field is what the last rendered frame saw
					if (filter_data.fields_advanced > 1) {
						return filter_data.last_sensor_valid != 0 ? load_last_sensor(pixel) : now;
					}

					return load_history(pixel);
				}
			]],
		},
		{
			-- the video frame on screen, which changes when both fields of the next one are in
			Name = "frame",
			Size = get_size,
			History = true,
			Shader = [[
				float3 filter_pixel(float2 uv) {
					int2 pixel = int2(uv * filter_data.output_size);
					int2 size = int2(filter_data.output_size);

					if (params.bob != 0) {
						// only the newest field's lines, the others filled in from those above and below
						if (pixel.y % 2 == filter_data.field_parity) return load_previous(pixel);

						return 0.5 * (load_previous(pixel - int2(0, 1)) + load_previous(pixel + int2(0, 1)));
					}

					if (filter_data.has_history != 0 && filter_data.new_frame == 0) return load_history(pixel);

					float3 woven = load_previous(pixel);
					int other = (pixel.y ^ 1) < size.y ? (pixel.y ^ 1) : pixel.y;

					return lerp(woven, 0.5 * (woven + load_previous(int2(pixel.x, other))), params.blend);
				}
			]],
		},
		{
			Name = "screen",
			Shader = [[
				float3 video(float2 uv) {
					float2 size = float2(texture_size(TEXTURE(filter_data.previous_tex), 0));
					// scaled up without blurring one line into the next, which would wash the combs out
					float row = uv.y * size.y - 0.5;
					float blend = saturate((frac(row) - 0.5) * (filter_data.output_size.y / size.y) + 0.5);

					return read_previous(float2(uv.x, (floor(row) + blend + 0.5) / size.y));
				}

				float3 filter_pixel(float2 uv) {
					float texel = 1.0 / float(texture_size(TEXTURE(filter_data.previous_tex), 0).x);
					float3 yiq = rgb_to_yiq(video(uv));
					float2 chroma = float2(0.0);
					int width = max(int(params.color_width + 0.5), 1);

					for (int i = 0; i < width; i++) {
						float x = uv.x + (float(i) - 0.5 * float(width - 1)) * texel;
						chroma += rgb_to_yiq(video(float2(x, uv.y))).yz;
					}

					float around = 0.5 * (
						rgb_to_yiq(video(uv - float2(2.0 * texel, 0.0))).x + rgb_to_yiq(video(uv + float2(2.0 * texel, 0.0))).x
					);
					yiq.x += (yiq.x - around) * params.sharpen;
					yiq.yz = chroma / float(width);

					return saturate(yiq_to_rgb(yiq));
				}
			]],
		},
	},
}
