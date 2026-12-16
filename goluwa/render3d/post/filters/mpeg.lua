-- A small MPEG-like codec run on the picture: 4:2:0, 16x16 macroblocks with a motion vector each, the 8x8 DCT of
-- what the vector does not predict, quantized, and each frame built on the last decoded one. Blocks, ringing, smears
-- that follow the motion and the pulse of the key frames are what comes out, none of them are drawn.
local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local filters = import("goluwa/render3d/post/filters.lua")
local video = {frame = -1, index = 0, engine_frame = -1, new = true}

local function get_size()
	local size = render.GetRenderImageSize()
	local lines = pvars.Get("r_filter_mpeg_lines")
	return math.max(16, math.floor(lines * size.x / size.y / 16 + 0.5) * 16),
	math.max(16, math.floor(lines / 16 + 0.5) * 16)
end

local function get_macroblocks()
	local width, height = get_size()
	return width / 16, height / 16
end

local DCT = [[
	// the orthonormal basis of the 8 point transform
	float dct_basis(int u, int n) {
		return (u == 0 ? 0.353553391 : 0.5) * cos((2.0 * float(n) + 1.0) * float(u) * 0.196349541);
	}

	// luma transforms neighbouring pixels, color has half the resolution and takes every other one of twice the block
	int block_start(int x, int step) {
		return x - x % (8 * step);
	}
]]
filters.Register{
	Name = "mpeg",
	Label = "Video compression",
	Stage = "encode",
	Help = "the picture through a low bitrate MPEG encoder and back",
	Params = {
		{
			key = "compression",
			default = 0.45,
			min = 0,
			max = 1,
			help = "how coarsely the encoder rounds, the lower the bitrate the higher",
		},
		{
			key = "lines",
			default = 360,
			min = 144,
			max = 720,
			help = "height of the encoded video",
		},
		{
			key = "fps",
			default = 24,
			min = 5,
			max = 60,
			help = "frames a second of the encoded video",
		},
		{
			key = "keyframe",
			default = 24,
			min = 1,
			max = 300,
			help = "frames between whole pictures, smears build up in between",
		},
		{
			key = "starve",
			default = 0.5,
			min = 0,
			max = 1,
			help = "how much worse blocks get that move in ways the encoder cannot follow",
		},
		{
			key = "errors",
			default = 0,
			min = 0,
			max = 1,
			help = "lost data, blocks that stay behind and drag",
		},
	},
	Presets = {
		dvd = {compression = 0.12, lines = 480, fps = 30, keyframe = 15, starve = 0.2},
		["early web"] = {compression = 0.65, lines = 240, fps = 15, keyframe = 75, starve = 0.7},
		["video call"] = {
			compression = 0.75,
			lines = 192,
			fps = 12,
			keyframe = 150,
			starve = 0.9,
			errors = 0.2,
		},
	},
	Block = {{"video_frame", "int"}, {"new_frame", "int"}},
	-- decided once per rendered frame: whether it is one the video has a frame for, the others show the last
	Write = function(block)
		local engine_frame = system.GetFrameNumber()

		if video.engine_frame ~= engine_frame then
			video.engine_frame = engine_frame
			local index = math.floor(system.GetElapsedTime() * pvars.Get("r_filter_mpeg_fps"))
			video.new = index ~= video.index

			if video.new then
				video.index = index
				video.frame = video.frame + 1
			end
		end

		block.video_frame = video.frame
		block.new_frame = video.new and 1 or 0
	end,
	Passes = {
		{
			Name = "source",
			Size = get_size,
			-- Y, Cb and Cr around zero, color averaged over 2x2
			Shader = [[
				float3 to_ycbcr(float3 c) {
					float y = dot(c, float3(0.299, 0.587, 0.114));

					return float3(y - 0.5, (c.b - y) * 0.564, (c.r - y) * 0.713);
				}

				float3 sample_area(float2 uv, float2 texel) {
					float3 sum = float3(0.0);

					for (int y = -1; y <= 1; y++) {
						for (int x = -1; x <= 1; x++) sum += read_input(uv + float2(float(x), float(y)) * texel / 3.0);
					}

					return sum / 9.0;
				}

				float3 filter_pixel(float2 uv) {
					float2 texel = 1.0 / filter_data.output_size;
					int2 pixel = int2(uv * filter_data.output_size);
					float2 chroma_uv = float2((pixel / 2) * 2 + 1) * texel;

					return float3(to_ycbcr(sample_area(uv, texel)).x, to_ycbcr(sample_area(chroma_uv, texel * 2.0)).yz);
				}
			]],
		},
		{
			Name = "motion",
			Size = get_macroblocks,
			Reads = {
				{Name = "source", Pass = "source"},
				{Name = "reference", Pass = "decode", LastFrame = true},
			},
			-- one texel per macroblock: the vector in pixels, and how much it gets wrong or -1 for a block coded on its own
			Shader = [[
				float block_error(int2 origin, int2 vector) {
					float sum = 0.0;

					for (int y = 0; y < 16; y += 2) {
						for (int x = 0; x < 16; x += 2) {
							int2 p = origin + int2(x, y);
							sum += abs(load_source(p).x - load_reference(p + vector).x);
						}
					}

					return sum / 64.0;
				}

				float3 filter_pixel(float2 uv) {
					int2 macroblock = int2(uv * filter_data.output_size);
					int2 origin = macroblock * 16;
					int key = max(int(params.keyframe + 0.5), 1);

					if (filter_data.reference_valid == 0 || filter_data.video_frame % key == 0) return float3(0.0, 0.0, -1.0);

					int2 best = int2(0);
					float best_error = block_error(origin, best);
					// a vector costs bits, the encoder only takes one that earns them
					float best_cost = best_error;

					for (int step = 16; step >= 1; step /= 2) {
						int2 centre = best;

						for (int i = 0; i < 9; i++) {
							if (i == 4) continue;

							int2 vector = centre + int2(i % 3 - 1, i / 3 - 1) * step;
							float error = block_error(origin, vector);
							float cost = error + length(float2(vector)) * 0.0002;

							if (cost < best_cost) {
								best = vector;
								best_cost = cost;
								best_error = error;
							}
						}
					}

					// nothing in the last picture looks like it
					if (best_error > 0.16) return float3(0.0, 0.0, -1.0);

					return float3(float2(best), best_error);
				}
			]],
		},
		{
			Name = "dct_x",
			Size = get_size,
			Reads = {
				{Name = "source", Pass = "source"},
				{Name = "motion", Pass = "motion"},
				{Name = "reference", Pass = "decode", LastFrame = true},
			},
			Shader = DCT .. [[
				float3 residual(int2 p) {
					float3 motion = load_motion(p / 16);
					float3 value = load_source(p);

					return motion.z < 0.0 ? value : value - load_reference(p + int2(motion.xy));
				}

				float3 filter_pixel(float2 uv) {
					int2 pixel = int2(uv * filter_data.output_size);
					float3 result = float3(0.0);

					for (int c = 0; c < 3; c++) {
						int step = c == 0 ? 1 : 2;
						int start = block_start(pixel.x, step);
						int u = (pixel.x - start) / step;

						for (int n = 0; n < 8; n++) result[c] += residual(int2(start + n * step, pixel.y))[c] * dct_basis(u, n);
					}

					return result;
				}
			]],
		},
		{
			Name = "quantize",
			Size = get_size,
			Reads = {{Name = "motion", Pass = "motion"}},
			Shader = DCT .. [[
				float3 filter_pixel(float2 uv) {
					int2 pixel = int2(uv * filter_data.output_size);
					float3 motion = load_motion(pixel / 16);
					bool intra = motion.z < 0.0;
					float qscale = 1.0 + 45.0 * pow(params.compression, 1.6);
					qscale *= 1.0 + params.starve * 5.0 * smoothstep(0.015, 0.1, motion.z);
					float3 result = float3(0.0);

					for (int c = 0; c < 3; c++) {
						int step = c == 0 ? 1 : 2;
						int start = block_start(pixel.y, step);
						int v = (pixel.y - start) / step;
						int u = (pixel.x - block_start(pixel.x, step)) / step;
						float value = 0.0;

						for (int n = 0; n < 8; n++) value += load_previous(int2(pixel.x, start + n * step))[c] * dct_basis(v, n);

						// finer detail is rounded harder, the mean of a key block is kept nearly whole
						float weight = intra ? 16.0 + 4.5 * float(u + v) : 16.0 + 1.5 * float(u + v);
						float size = weight / 16.0 * qscale / 255.0 * (c == 0 ? 1.0 : 1.4);

						if (intra && u + v == 0) size = (4.0 + qscale * 0.5) / 255.0;

						// predicted blocks drop what is nearly nothing
						float level = floor(abs(value) / size + (intra ? 0.5 : 0.3));
						result[c] = sign(value) * level * size;
					}

					return result;
				}
			]],
		},
		{
			Name = "idct_y",
			Size = get_size,
			Shader = DCT .. [[
				float3 filter_pixel(float2 uv) {
					int2 pixel = int2(uv * filter_data.output_size);
					float3 result = float3(0.0);

					for (int c = 0; c < 3; c++) {
						int step = c == 0 ? 1 : 2;
						int start = block_start(pixel.y, step);
						int n = (pixel.y - start) / step;

						for (int v = 0; v < 8; v++) result[c] += load_previous(int2(pixel.x, start + v * step))[c] * dct_basis(v, n);
					}

					return result;
				}
			]],
		},
		{
			Name = "decode",
			Size = get_size,
			History = true,
			Reads = {
				{Name = "motion", Pass = "motion"},
			},
			Shader = DCT .. [[
				float3 filter_pixel(float2 uv) {
					int2 pixel = int2(uv * filter_data.output_size);
					bool has_last = filter_data.has_history != 0;

					if (has_last && filter_data.new_frame == 0) return load_history(pixel);

					float3 residual = float3(0.0);

					for (int c = 0; c < 3; c++) {
						int step = c == 0 ? 1 : 2;
						int start = block_start(pixel.x, step);
						int n = (pixel.x - start) / step;

						for (int u = 0; u < 8; u++) residual[c] += load_previous(int2(start + u * step, pixel.y))[c] * dct_basis(u, n);
					}

					int2 macroblock = pixel / 16;
					float3 motion = load_motion(macroblock);
					float3 predicted = motion.z < 0.0 || !has_last ? float3(0.0) : load_history(pixel + int2(motion.xy));

					// data lost on the way, in runs of blocks: the decoder moves the old picture and gets no correction
					float run = float(macroblock.x / 5);

					if (has_last && filter_hash(float3(run, macroblock.y, filter_data.video_frame % 997)) < params.errors * 0.06) {
						return load_history(pixel + int2(motion.xy) * 2);
					}

					float3 value = predicted + residual;

					return float3(clamp(value.x, -0.5, 0.5), clamp(value.yz, -0.5, 0.5));
				}
			]],
		},
		{
			Name = "display",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float3 c = read_previous(uv);
					float y = c.x + 0.5;

					return saturate(float3(y + 1.403 * c.z, y - 0.344 * c.y - 0.714 * c.z, y + 1.773 * c.y));
				}
			]],
		},
	},
}
