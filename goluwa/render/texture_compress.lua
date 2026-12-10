local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local dds = import("goluwa/codecs/dds.lua")
local codec = import("goluwa/codec.lua")
local Texture = import("goluwa/render/texture.lua")
local texture_compress = {}
local float_array = ffi.typeof("float[?]")
local KINDS = {linear = 0, srgb = 1, normal = 2}
local GROUP_SIZE = 64
local declarations = [[
	[vk::binding(0, 0)] RWStructuredBuffer<float4, Std430DataLayout> source;
	[vk::binding(1, 0)] RWStructuredBuffer<uint, Std430DataLayout> dest;
	[vk::binding(2, 0)] RWStructuredBuffer<uint, Std430DataLayout> params;
]]
local float_declarations = [[
	[vk::binding(0, 0)] RWStructuredBuffer<float4, Std430DataLayout> source;
	[vk::binding(1, 0)] RWStructuredBuffer<float4, Std430DataLayout> dest;
	[vk::binding(2, 0)] RWStructuredBuffer<uint, Std430DataLayout> params;
]]
local block_common = [[
	float4 load_texel(uint bx, uint by, uint i) {
		uint width = params[0];
		uint height = params[1];
		uint x = min(bx * 4u + (i & 3u), width - 1u);
		uint y = min(by * 4u + (i >> 2u), height - 1u);
		return source[y * width + x];
	}

	void put_bits(inout uint4 block, uint position, uint value, uint count) {
		uint word = position >> 5u;
		uint shift = position & 31u;
		block[word] |= value << shift;

		if (shift + count > 32u) block[word + 1u] |= value >> (32u - shift);
	}
]]
local single_channel_code = [[
	// encodes one channel of the block as bc4, returns the 8 bytes as two uints
	uint2 encode_channel(float values[16]) {
		float low = 1.0;
		float high = 0.0;

		for (int i = 0; i < 16; i++) {
			low = min(low, values[i]);
			high = max(high, values[i]);
		}

		float a0 = high;
		float a1 = low;
		int indices[16];
		int a0_byte = 0;
		int a1_byte = 0;

		for (int iteration = 0; iteration < 4; iteration++) {
			a0_byte = int(clamp(a0, 0.0, 1.0) * 255.0 + 0.5);
			a1_byte = int(clamp(a1, 0.0, 1.0) * 255.0 + 0.5);

			if (a0_byte < a1_byte) {
				int swap = a0_byte;
				a0_byte = a1_byte;
				a1_byte = swap;
			}

			float palette[8];
			palette[0] = float(a0_byte);
			palette[1] = float(a1_byte);

			if (a0_byte > a1_byte) {
				for (int i = 1; i <= 6; i++) palette[i + 1] = floor(float((7 - i) * a0_byte + i * a1_byte) / 7.0);
			} else {
				for (int i = 1; i <= 4; i++) palette[i + 1] = floor(float((5 - i) * a0_byte + i * a1_byte) / 5.0);
				palette[6] = 0.0;
				palette[7] = 255.0;
			}

			float a00 = 0.0;
			float a01 = 0.0;
			float a11 = 0.0;
			float b0 = 0.0;
			float b1 = 0.0;

			for (int i = 0; i < 16; i++) {
				float target = values[i] * 255.0;
				int best = 0;
				float best_error = 1e9;

				for (int k = 0; k < 8; k++) {
					float e = abs(palette[k] - target);

					if (e < best_error) {
						best_error = e;
						best = k;
					}
				}

				indices[i] = best;
				float t = best == 0 ? 0.0 : (best == 1 ? 1.0 : (a0_byte > a1_byte ? float(best - 1) / 7.0 : float(best - 1) / 5.0));
				a00 += (1.0 - t) * (1.0 - t);
				a01 += t * (1.0 - t);
				a11 += t * t;
				b0 += (1.0 - t) * values[i];
				b1 += t * values[i];
			}

			float det = a00 * a11 - a01 * a01;

			if (abs(det) < 1e-6) break;

			a0 = (a11 * b0 - a01 * b1) / det;
			a1 = (a00 * b1 - a01 * b0) / det;
		}

		a0_byte = int(clamp(a0, 0.0, 1.0) * 255.0 + 0.5);
		a1_byte = int(clamp(a1, 0.0, 1.0) * 255.0 + 0.5);

		if (a0_byte < a1_byte) {
			int swap = a0_byte;
			a0_byte = a1_byte;
			a1_byte = swap;
		}

		float palette[8];
		palette[0] = float(a0_byte);
		palette[1] = float(a1_byte);

		if (a0_byte > a1_byte) {
			for (int i = 1; i <= 6; i++) palette[i + 1] = floor(float((7 - i) * a0_byte + i * a1_byte) / 7.0);
		} else {
			for (int i = 1; i <= 4; i++) palette[i + 1] = floor(float((5 - i) * a0_byte + i * a1_byte) / 5.0);
			palette[6] = 0.0;
			palette[7] = 255.0;
		}

		uint low_bits = 0u;
		uint high_bits = 0u;

		for (int i = 0; i < 16; i++) {
			float target = values[i] * 255.0;
			int best = 0;
			float best_error = 1e9;

			for (int k = 0; k < 8; k++) {
				float e = abs(palette[k] - target);

				if (e < best_error) {
					best_error = e;
					best = k;
				}
			}

			if (i < 10) {
				low_bits |= uint(best) << uint(i * 3);
			} else {
				high_bits |= uint(best) << uint((i - 10) * 3);
			}
		}

		uint first = uint(a0_byte) | (uint(a1_byte) << 8u) | ((low_bits & 0xFFFFu) << 16u);
		uint second = (low_bits >> 16u) | (high_bits << 14u);
		return uint2(first, second);
	}
]]
local bc7_code = [[
	static const uint weights[16] = uint[16](0u, 4u, 9u, 13u, 17u, 21u, 26u, 30u, 34u, 38u, 43u, 47u, 51u, 55u, 60u, 64u);

	float4 interpolate(float4 e0, float4 e1, uint weight) {
		return floor((float(64u - weight) * e0 + float(weight) * e1 + 32.0) / 64.0);
	}

	// 7 bit endpoint with a shared p bit: returns the 8 bit reconstruction, the p bit in .w of pbit
	float4 quantize_endpoint(float4 target, out uint4 q, out uint pbit) {
		float best_error = 1e9;
		float4 best = float4(0.0);
		pbit = 0u;
		q = uint4(0u);

		for (uint p = 0u; p < 2u; p++) {
			float4 scaled = target * 255.0;
			float4 q7 = clamp(floor((scaled - float(p)) / 2.0 + 0.5), 0.0, 127.0);
			float4 recon = q7 * 2.0 + float(p);
			float4 diff = (recon - scaled) * float4(1.0, 1.0, 1.0, 4.0);
			float error = dot(diff, diff);

			if (error < best_error) {
				best_error = error;
				best = recon;
				q = uint4(q7);
				pbit = p;
			}
		}

		return best;
	}

	void main() {
		uint id = gl_GlobalInvocationID.x;
		uint blocks_x = params[2];
		uint blocks_y = params[3];

		if (id >= blocks_x * blocks_y) return;

		uint bx = id % blocks_x;
		uint by = id / blocks_x;
		float4 px[16];
		float4 mean = float4(0.0);
		float4 low = float4(1.0);
		float4 high = float4(0.0);

		for (uint i = 0u; i < 16u; i++) {
			px[i] = load_texel(bx, by, i);
			mean += px[i];
			low = min(low, px[i]);
			high = max(high, px[i]);
		}

		mean /= 16.0;
		mat4 covariance = mat4(0.0);

		for (int i = 0; i < 16; i++) {
			float4 d = px[i] - mean;
			covariance += mat4(d * d.x, d * d.y, d * d.z, d * d.w);
		}

		float4 axis = high - low;
		axis = dot(axis, axis) > 1e-12 ? normalize(axis) : float4(1.0, 0.0, 0.0, 0.0);

		for (int i = 0; i < 4; i++) {
			float4 next = covariance * axis;
			axis = dot(next, next) > 1e-12 ? normalize(next) : axis;
		}

		float t_low = 1e9;
		float t_high = -1e9;

		for (int i = 0; i < 16; i++) {
			float t = dot(px[i] - mean, axis);
			t_low = min(t_low, t);
			t_high = max(t_high, t);
		}

		float4 e0 = clamp(mean + axis * t_low, 0.0, 1.0);
		float4 e1 = clamp(mean + axis * t_high, 0.0, 1.0);
		uint indices[16];

		for (int iteration = 0; iteration < 4; iteration++) {
			float4 p0 = e0 * 255.0;
			float4 p1 = e1 * 255.0;
			float a00 = 0.0;
			float a01 = 0.0;
			float a11 = 0.0;
			float4 b0 = float4(0.0);
			float4 b1 = float4(0.0);

			for (int i = 0; i < 16; i++) {
				float4 target = px[i] * 255.0;
				uint best = 0u;
				float best_error = 1e9;

				for (uint k = 0u; k < 16u; k++) {
					float4 diff = interpolate(p0, p1, weights[k]) - target;
					float error = dot(diff, diff);

					if (error < best_error) {
						best_error = error;
						best = k;
					}
				}

				indices[i] = best;
				float t = float(weights[best]) / 64.0;
				a00 += (1.0 - t) * (1.0 - t);
				a01 += t * (1.0 - t);
				a11 += t * t;
				b0 += (1.0 - t) * px[i];
				b1 += t * px[i];
			}

			float det = a00 * a11 - a01 * a01;

			if (abs(det) < 1e-6) break;

			e0 = clamp((a11 * b0 - a01 * b1) / det, 0.0, 1.0);
			e1 = clamp((a00 * b1 - a01 * b0) / det, 0.0, 1.0);
		}

		uint4 q0;
		uint4 q1;
		uint pbit0;
		uint pbit1;
		float4 r0 = quantize_endpoint(e0, q0, pbit0);
		float4 r1 = quantize_endpoint(e1, q1, pbit1);

		for (int i = 0; i < 16; i++) {
			float4 target = px[i] * 255.0;
			uint best = 0u;
			float best_error = 1e9;

			for (uint k = 0u; k < 16u; k++) {
				float4 diff = interpolate(r0, r1, weights[k]) - target;
				float error = dot(diff, diff);

				if (error < best_error) {
					best_error = error;
					best = k;
				}
			}

			indices[i] = best;
		}

		if (indices[0] >= 8u) {
			uint4 swap_q = q0;
			q0 = q1;
			q1 = swap_q;
			uint swap_p = pbit0;
			pbit0 = pbit1;
			pbit1 = swap_p;

			for (int i = 0; i < 16; i++) indices[i] = 15u - indices[i];
		}

		uint4 block = uint4(0u);
		put_bits(block, 0u, 0x40u, 7u);
		uint position = 7u;

		for (int channel = 0; channel < 4; channel++) {
			put_bits(block, position, q0[channel], 7u);
			put_bits(block, position + 7u, q1[channel], 7u);
			position += 14u;
		}

		put_bits(block, position, pbit0, 1u);
		put_bits(block, position + 1u, pbit1, 1u);
		position += 2u;

		for (int i = 0; i < 16; i++) {
			uint count = i == 0 ? 3u : 4u;
			put_bits(block, position, indices[i], count);
			position += count;
		}

		dest[id * 4u] = block.x;
		dest[id * 4u + 1u] = block.y;
		dest[id * 4u + 2u] = block.z;
		dest[id * 4u + 3u] = block.w;
	}
]]
local downsample_code = [[
	float to_linear(float c) {
		return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4);
	}

	float from_linear(float c) {
		return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1.0 / 2.4) - 0.055;
	}

	void main() {
		uint src_width = params[0];
		uint src_height = params[1];
		uint dst_width = params[2];
		uint dst_height = params[3];
		uint kind = params[4];
		uint wrap = params[5];
		uint id = gl_GlobalInvocationID.x;

		if (id >= dst_width * dst_height) return;

		uint x = id % dst_width;
		uint y = id / dst_width;
		float4 sum = float4(0.0);

		for (uint i = 0u; i < 4u; i++) {
			uint sx = x * 2u + (i & 1u);
			uint sy = y * 2u + (i >> 1u);
			sx = wrap == 1u ? sx % src_width : min(sx, src_width - 1u);
			sy = wrap == 1u ? sy % src_height : min(sy, src_height - 1u);
			float4 texel = source[sy * src_width + sx];

			if (kind == 1u) {
				texel.rgb = float3(to_linear(texel.r), to_linear(texel.g), to_linear(texel.b));
			} else if (kind == 2u) {
				float2 xy = texel.xy * 2.0 - 1.0;
				texel.xyz = float3(xy, sqrt(max(1.0 - dot(xy, xy), 0.0)));
			}

			sum += texel;
		}

		float4 average = sum / 4.0;

		if (kind == 1u) {
			average.rgb = float3(from_linear(average.r), from_linear(average.g), from_linear(average.b));
		} else if (kind == 2u) {
			float3 n = normalize(average.xyz);
			average.xyz = float3(n.xy * 0.5 + 0.5, n.z * 0.5 + 0.5);
		}

		dest[id] = average;
	}
]]
local pipelines = {}
local MAX_LEVELS = 16

local function get_pipeline(name, declaration_code, shader)
	if not pipelines[name] then
		pipelines[name] = EasyPipelineCompute.New{
			Name = "texture_compress_" .. name,
			DescriptorSetCount = MAX_LEVELS,
			LocalSize = {x = GROUP_SIZE, y = 1, z = 1},
			StorageBuffers = {{binding_index = 0}, {binding_index = 1}, {binding_index = 2}},
			CustomDeclarations = declaration_code,
			Shader = shader,
		}
	end

	return pipelines[name]
end

local function create_buffer(size, mode)
	return render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"storage_buffer"},
		memory_property = (
				mode == "readback" and
				{"host_visible", "host_coherent", "host_cached"}
			)
			or
			(
				mode == "device" and
				{"device_local"}
			)
			or
			{"host_visible", "host_coherent"},
		label = "texture_compress",
	}
end

local function record(cmd, pipeline, set_index, source, dest, params, thread_count)
	local param_buffer = create_buffer(#params * 4)
	local mapped = ffi.cast("uint32_t*", param_buffer:Map())

	for i, value in ipairs(params) do
		mapped[i - 1] = value
	end

	pipeline:UpdateDescriptorSet("storage_buffer", set_index, 0, 0, source, source:GetSize())
	pipeline:UpdateDescriptorSet("storage_buffer", set_index, 1, 0, dest, dest:GetSize())
	pipeline:UpdateDescriptorSet("storage_buffer", set_index, 2, 0, param_buffer, param_buffer:GetSize())
	pipeline.pipeline:Dispatch(cmd, math.ceil(thread_count / GROUP_SIZE), 1, 1, set_index)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	return param_buffer
end

local function run(pipeline, source, dest, params, thread_count)
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	local param_buffer = record(cmd, pipeline, 1, source, dest, params, thread_count)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "host", memoryBarrier = true}
	cmd:End()
	render.SubmitAndWait(cmd)
	param_buffer:Remove()
end

local function get_encoder(format)
	if format == "bc7" then
		return get_pipeline("bc7", declarations, block_common .. bc7_code), 16
	elseif format == "bc5" then
		return get_pipeline(
			"bc5",
			declarations,
			block_common .. single_channel_code .. [[
				void main() {
					uint id = gl_GlobalInvocationID.x;
					uint blocks_x = params[2];

					if (id >= blocks_x * params[3]) return;

					uint bx = id % blocks_x;
					uint by = id / blocks_x;
					float red[16];
					float green[16];

					for (uint i = 0u; i < 16u; i++) {
						float4 texel = load_texel(bx, by, i);
						red[i] = texel.r;
						green[i] = texel.g;
					}

					uint2 r = encode_channel(red);
					uint2 g = encode_channel(green);
					dest[id * 4u] = r.x;
					dest[id * 4u + 1u] = r.y;
					dest[id * 4u + 2u] = g.x;
					dest[id * 4u + 3u] = g.y;
				}
			]]
		),
		16
	end

	return get_pipeline(
		"bc4",
		declarations,
		block_common .. single_channel_code .. [[
			void main() {
				uint id = gl_GlobalInvocationID.x;
				uint blocks_x = params[2];

				if (id >= blocks_x * params[3]) return;

				uint bx = id % blocks_x;
				uint by = id / blocks_x;
				uint channel = params[4];
				float values[16];

				for (uint i = 0u; i < 16u; i++) {
					values[i] = load_texel(bx, by, i)[channel];
				}

				uint2 packed_block = encode_channel(values);
				dest[id * 2u] = packed_block.x;
				dest[id * 2u + 1u] = packed_block.y;
			}
		]]
	),
	8
end

local function get_dds_name(format, kind)
	if format == "bc7" then
		return kind == "srgb" and "BC7_UNORM_SRGB" or "BC7_UNORM"
	end

	return format == "bc5" and "BC5_UNORM" or "BC4_UNORM"
end

local function encode_level(pipeline, block_bytes, current, level_width, level_height, channel)
	local blocks_x, blocks_y = math.ceil(level_width / 4), math.ceil(level_height / 4)
	local blocks = create_buffer(blocks_x * blocks_y * block_bytes, "readback")
	run(
		pipeline,
		current,
		blocks,
		{level_width, level_height, blocks_x, blocks_y, channel or 0},
		blocks_x * blocks_y
	)
	local encoded = ffi.string(blocks:Map(), blocks_x * blocks_y * block_bytes)
	blocks:Remove()
	return encoded
end

-- takes over `current`, a level 0 buffer of width * height rgba floats, builds the mips and encodes
-- every level in one submit, returns the dds. `cmd` is an open command buffer with work already
-- recorded that produced `current`, it is ended and submitted here
local function encode_chain(current, width, height, config, cmd)
	local format = config.format
	local kind = config.kind or "linear"
	local pipeline, block_bytes = get_encoder(format)
	local down_pipeline = get_pipeline("downsample", float_declarations, downsample_code)
	local level_count = config.mips == false and
		1 or
		math.floor(math.log(math.max(width, height)) / math.log(2)) + 1
	assert(level_count <= MAX_LEVELS, "texture has too many mip levels")

	if not cmd then
		cmd = render.GetCommandPool():AllocateCommandBuffer()
		cmd:Begin()
	end

	local blocks, params, temporary = {}, {}, {}
	local level_width, level_height = width, height

	for level = 1, level_count do
		local blocks_x, blocks_y = math.ceil(level_width / 4), math.ceil(level_height / 4)
		blocks[level] = create_buffer(blocks_x * blocks_y * block_bytes, "readback")
		params[#params + 1] = record(
			cmd,
			pipeline,
			level,
			current,
			blocks[level],
			{level_width, level_height, blocks_x, blocks_y, config.channel or 0},
			blocks_x * blocks_y
		)

		if level < level_count then
			local next_width = math.max(math.floor(level_width / 2), 1)
			local next_height = math.max(math.floor(level_height / 2), 1)
			local next_buffer = create_buffer(next_width * next_height * 16, "device")
			params[#params + 1] = record(
				cmd,
				down_pipeline,
				level,
				current,
				next_buffer,
				{
					level_width,
					level_height,
					next_width,
					next_height,
					KINDS[kind],
					config.wrap and
					1 or
					0,
				},
				next_width * next_height
			)
			temporary[#temporary + 1] = current
			current = next_buffer
			level_width, level_height = next_width, next_height
		end
	end

	temporary[#temporary + 1] = current
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "host", memoryBarrier = true}
	cmd:End()
	render.SubmitAndWait(cmd)
	local levels = {}
	level_width, level_height = width, height

	for level = 1, level_count do
		local size = math.ceil(level_width / 4) * math.ceil(level_height / 4) * block_bytes
		levels[level] = ffi.string(blocks[level]:Map(), size)
		blocks[level]:Remove()
		level_width, level_height = math.max(math.floor(level_width / 2), 1), math.max(math.floor(level_height / 2), 1)
	end

	for _, buffer in ipairs(params) do
		buffer:Remove()
	end

	for _, buffer in ipairs(temporary) do
		buffer:Remove()
	end

	return dds.Encode(get_dds_name(format, kind), width, height, levels)
end

function texture_compress.Compress(config)
	local width, height = config.width, config.height
	local current = create_buffer(width * height * 16)
	local floats = ffi.cast("float*", current:Map())

	for i = 0, width * height * 4 - 1 do
		floats[i] = config.pixels[i] / 255
	end

	return encode_chain(current, width, height, config)
end

function texture_compress.CompressLevels(config)
	local pipeline, block_bytes = get_encoder(config.format)
	local levels = {}

	for i, level in ipairs(config.levels) do
		local current = create_buffer(level.width * level.height * 16)
		local floats = ffi.cast("float*", current:Map())

		for j = 0, level.width * level.height * 4 - 1 do
			floats[j] = level.pixels[j] / 255
		end

		levels[i] = encode_level(pipeline, block_bytes, current, level.width, level.height, config.channel)
		current:Remove()
	end

	return dds.Encode(
		get_dds_name(config.format, config.kind),
		config.levels[1].width,
		config.levels[1].height,
		levels
	)
end

local MAX_SOURCES = 8
local EDIT_PARAM_COUNT = 16
local edit_header = [[
	[vk::binding(0, 0)] RWStructuredBuffer<float4, Std430DataLayout> dest;
	[vk::binding(1, 0)] RWStructuredBuffer<float, Std430DataLayout> edit_params;
]] .. "\t#define EDIT_PARAM_COUNT " .. EDIT_PARAM_COUNT .. "\n"
local edit_helpers

do
	local fetch_cases, size_cases = {}, {}

	for i = 1, MAX_SOURCES - 1 do
		fetch_cases[i] = string.format(
			"\t\tif (index == %d) return texelFetch(source_%d, clamp(position, int2(0), textureSize(source_%d, 0) - 1), 0);\n",
			i,
			i,
			i
		)
		size_cases[i] = string.format("\t\tif (index == %d) return textureSize(source_%d, 0);\n", i, i)
	end

	edit_helpers = "\tfloat4 fetch(int index, int2 position) {\n" .. table.concat(fetch_cases) .. "\t\treturn texelFetch(source_0, clamp(position, int2(0), textureSize(source_0, 0) - 1), 0);\n\t}\n\n" .. "\tint2 source_size(int index) {\n" .. table.concat(size_cases) .. "\t\treturn textureSize(source_0, 0);\n\t}\n\n" .. [[
	float to_linear(float c) {
		return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4);
	}

	float from_linear(float c) {
		return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1.0 / 2.4) - 0.055;
	}

	float3 to_linear(float3 c) {
		return float3(to_linear(c.r), to_linear(c.g), to_linear(c.b));
	}

	float3 from_linear(float3 c) {
		return float3(from_linear(c.r), from_linear(c.g), from_linear(c.b));
	}
]]
end

local edit_main = [[
	void main() {
		int2 size = int2(edit_params[EDIT_PARAM_COUNT], edit_params[EDIT_PARAM_COUNT + 1]);
		uint id = gl_GlobalInvocationID.x;

		if (id >= uint(size.x * size.y)) return;

		int2 position = int2(int(id % uint(size.x)), int(id / uint(size.x)));
		dest[id] = edit(position, size, fetch(0, position));
	}
]]
local default_edit = "float4 edit(int2 position, int2 size, float4 texel) { return texel; }"
local edit_pipelines = {}
local edit_pipeline_count = 0

local function get_edit_pipeline(edit)
	local pipeline = edit_pipelines[edit]

	if not pipeline then
		edit_pipeline_count = edit_pipeline_count + 1
		local sampled = {}

		for i = 1, MAX_SOURCES do
			sampled[i] = {Name = "source_" .. (i - 1)}
		end

		pipeline = EasyPipelineCompute.New{
			Name = "texture_compress_edit_" .. edit_pipeline_count,
			DescriptorSetCount = 1,
			LocalSize = {x = GROUP_SIZE, y = 1, z = 1},
			StorageBuffers = {{binding_index = 0}, {binding_index = 1}},
			SampledImages = sampled,
			CustomDeclarations = edit_header,
			Shader = edit_helpers .. edit .. "\n" .. edit_main,
		}
		edit_pipelines[edit] = pipeline
	end

	return pipeline
end

-- the gpu's own block decoder reads a source as a texture. Raw values are wanted, not the
-- srgb decoded ones, so an srgb format is read as its unorm twin
local function create_source_texture(source)
	if source.texture then
		return source.texture, source.texture:GetWidth(), source.texture:GetHeight()
	end

	if source.pixels then
		return Texture.New{
			buffer = source.pixels,
			width = source.width,
			height = source.height,
			format = "r8g8b8a8_unorm",
		},
		source.width,
		source.height
	end

	local info = assert(codec.DecodeData("source.dds", source.dds or source))
	info.vulkan_format = info.vulkan_format:gsub("_srgb", "_unorm")
	return Texture.New{decoded = info}, info.width, info.height
end

function texture_compress.Recompress(config)
	local sources = config.sources
	assert(#sources >= 1 and #sources <= MAX_SOURCES, "one to " .. MAX_SOURCES .. " sources")
	local pipeline = get_edit_pipeline(config.edit or default_edit)
	local source_textures = {}
	local width, height

	for i, source in ipairs(sources) do
		local texture, source_width, source_height = create_source_texture(source)
		source_textures[i] = texture

		if i == 1 then
			width, height = config.width or source_width, config.height or source_height
		end
	end

	local dest = create_buffer(width * height * 16, "device")
	local param_buffer = create_buffer((EDIT_PARAM_COUNT + 2) * 4)
	local mapped = ffi.cast("float*", param_buffer:Map())

	for i = 0, EDIT_PARAM_COUNT - 1 do
		mapped[i] = (config.params and config.params[i + 1]) or 0
	end

	mapped[EDIT_PARAM_COUNT], mapped[EDIT_PARAM_COUNT + 1] = width, height
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	pipeline:UpdateDescriptorSet("storage_buffer", 1, 0, 0, dest, dest:GetSize())
	pipeline:UpdateDescriptorSet("storage_buffer", 1, 1, 0, param_buffer, param_buffer:GetSize())

	for i = 1, MAX_SOURCES do
		pipeline:BindSampledImage(cmd, 1, "source_" .. (i - 1), source_textures[i] or source_textures[1])
	end

	pipeline.pipeline:Dispatch(cmd, math.ceil(width * height / GROUP_SIZE), 1, 1, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	local result = encode_chain(dest, width, height, config, cmd)
	param_buffer:Remove()
	return result
end

return texture_compress
