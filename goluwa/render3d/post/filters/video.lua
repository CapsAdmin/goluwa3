-- how digital and interlaced video hold a picture
local system = import("goluwa/system.lua")
local filters = import("goluwa/render3d/post/filters.lua")
local FIELD_RATE = 60

local function video_size(params, width, height)
	local lines = math.floor(params.lines / 2 + 0.5) * 2
	return math.floor(lines * width / height / 2 + 0.5) * 2, lines
end

-- scaled up to the picture's size without blurring one line into the next
local UPSCALE = [[
	float3 filter_pixel(float2 uv) {
		float2 size = float2(texture_size(TEXTURE(filter_data.previous_tex), 0));
		float row = uv.y * size.y - 0.5;
		float blend = saturate((frac(row) - 0.5) * (filter_data.output_size.y / size.y) + 0.5);

		return read_previous(float2(uv.x, (floor(row) + blend + 0.5) / size.y));
	}
]]
-- the four corners of the pixel of the smaller picture, so what is between its pixels is not lost
local DOWNSCALE = [[
	float3 filter_pixel(float2 uv) {
		float2 quarter = 0.25 / filter_data.output_size;
		float3 color = read_input(uv - quarter) + read_input(uv + quarter);
		color += read_input(uv + float2(quarter.x, -quarter.y)) + read_input(uv + float2(-quarter.x, quarter.y));

		return color * 0.25;
	}
]]
filters.Register{
	Name = "subsample",
	Label = "Chroma subsample",
	Category = "Signal",
	Help = "color is kept at a lower resolution than brightness",
	Params = {
		{key = "width", default = 4, min = 1, max = 8, help = "pixels sharing one color, 4 on NTSC DV tape"},
		{key = "lines", default = 540, min = 240, max = 1080, help = "lines of the video the pixels are of"},
	},
	Passes = {
		{
			Name = "share",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float texel = filter_data.output_size.x / filter_data.output_size.y / params.lines;
					int width = max(int(params.width + 0.5), 1);
					float2 chroma = float2(0.0);

					for (int i = 0; i < width; i++) {
						float x = uv.x + (float(i) - 0.5 * float(width - 1)) * texel * filter_data.output_size.y / filter_data.output_size.x;
						chroma += rgb_to_yiq(read_input(float2(x, uv.y))).yz;
					}

					return saturate(yiq_to_rgb(float3(rgb_to_yiq(read_input(uv)).x, chroma / float(width))));
				}
			]],
		},
	},
}
filters.Register{
	Name = "resolution",
	Label = "Resolution",
	Category = "Video",
	Help = "the picture at fewer lines",
	Params = {{key = "lines", default = 480, min = 120, max = 1080, help = "lines from top to bottom"}},
	Passes = {
		{Name = "small", Size = video_size, Shader = DOWNSCALE},
		{Name = "screen", Shader = [[float3 filter_pixel(float2 uv) { return read_previous(uv); }]]},
	},
}
filters.Register{
	Name = "interlace",
	Label = "Interlace",
	Category = "Video",
	Help = "odd and even lines filmed a sixtieth of a second apart, combs along whatever moves",
	Params = {
		{key = "lines", default = 540, min = 240, max = 1080, help = "lines of a video frame, 480 is standard definition"},
		{key = "blend", default = 0, min = 0, max = 1, help = "0 weaves the two fields into combs, 1 mixes them into a ghost"},
		{key = "bob", default = false, help = "show each field by itself at 60 a second, as a television does"},
	},
	Block = {{"field_parity", "int"}, {"fields_advanced", "int"}, {"new_frame", "int"}},
	Write = function(block, params, camera)
		local engine_frame = system.GetFrameNumber()

		if camera.engine_frame ~= engine_frame then
			camera.field = camera.field or -1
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
			Size = video_size,
			History = true,
			Shader = DOWNSCALE,
		},
		{
			-- the picture being recorded: a new field replaces every other line and leaves the rest
			Name = "fields",
			Size = video_size,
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
			Size = video_size,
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
		{Name = "screen", Shader = UPSCALE},
	},
}
