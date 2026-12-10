local ffi = require("ffi")
local bit = require("bit")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local Texture = import("goluwa/render/texture.lua")
local height_from_normals = {}
local GROUP_SIZE = 64
local TWO_PI = 2 * math.pi
local pipelines = {}
local complex_buffers = [[
	[vk::binding(0, 0)] RWStructuredBuffer<float2, Std430DataLayout> source;
	[vk::binding(1, 0)] RWStructuredBuffer<float2, Std430DataLayout> dest;
	[vk::binding(2, 0)] RWStructuredBuffer<float, Std430DataLayout> params;
]]
local shaders = {}
shaders.gradient = {
	StorageBuffers = {{binding_index = 0}, {binding_index = 1}},
	SampledImages = {{Name = "normals"}},
	declarations = [[
		[vk::binding(0, 0)] RWStructuredBuffer<float2, Std430DataLayout> dest;
		[vk::binding(1, 0)] RWStructuredBuffer<float, Std430DataLayout> params;
	]],
	Shader = [[
		void main() {
			uint id = gl_GlobalInvocationID.x;
			int n = int(params[0]);

			if (id >= uint(n * n)) return;

			float2 xy = texelFetch(normals, int2(int(id) % n, int(id) / n), 0).xy * 2.0 - 1.0;
			float nz = sqrt(max(1.0 - dot(xy, xy), 0.0025));
			dest[id] = float2(-xy.x / nz, -xy.y / nz * params[1]);
		}
	]],
}
shaders.fft = {
	StorageBuffers = {{binding_index = 0}, {binding_index = 1}, {binding_index = 2}},
	declarations = complex_buffers,
	Shader = [[
		void main() {
			uint id = gl_GlobalInvocationID.x;
			uint n = uint(params[0]);
			uint ns = uint(params[1]);
			uint stride = uint(params[2]);
			uint line_stride = uint(params[3]);
			float direction = params[4];
			uint half_n = n / 2u;

			if (id >= half_n * n) return;

			uint base = (id / half_n) * line_stride;
			uint j = id % half_n;
			float2 in0 = source[base + j * stride];
			float2 in1 = source[base + (j + half_n) * stride];
			uint k = j % ns;
			float angle = direction * 6.28318530718 * float(k) / float(2u * ns);
			float2 twiddle = float2(cos(angle), sin(angle));
			float2 t = float2(in1.x * twiddle.x - in1.y * twiddle.y, in1.x * twiddle.y + in1.y * twiddle.x);
			uint out0 = (j / ns) * 2u * ns + k;
			dest[base + out0 * stride] = in0 + t;
			dest[base + (out0 + ns) * stride] = in0 - t;
		}
	]],
}
shaders.solve = {
	StorageBuffers = {{binding_index = 0}, {binding_index = 1}, {binding_index = 2}},
	declarations = complex_buffers,
	Shader = [[
		void main() {
			uint id = gl_GlobalInvocationID.x;
			uint n = uint(params[0]);
			float cutoff = params[1];
			float height_cut = params[2];

			if (id >= n * n) return;

			uint u = id % n;
			uint v = id / n;

			if (u == 0u && v == 0u) {
				dest[id] = float2(0.0);
				return;
			}

			float2 f_k = source[id];
			float2 f_mirror = source[((n - v) % n) * n + (n - u) % n];
			f_mirror.y = -f_mirror.y;
			float2 p_k = 0.5 * (f_k + f_mirror);
			float2 difference = 0.5 * (f_k - f_mirror);
			float2 q_k = float2(difference.y, -difference.x);
			float fu = (u <= n / 2u ? float(u) : float(u) - float(n)) * 6.28318530718 / float(n);
			float fv = (v <= n / 2u ? float(v) : float(v) - float(n)) * 6.28318530718 / float(n);
			float2 s = fu * p_k + fv * q_k;
			float cycles = length(float2(fu, fv)) * float(n) / 6.28318530718;
			float weight = cutoff > 0.0 ? smoothstep(cutoff * 0.5, cutoff, cycles) : 1.0;

			if (height_cut > 0.0) weight *= 1.0 - smoothstep(height_cut, height_cut * 2.0, cycles);
			dest[id] = float2(s.y, -s.x) / (fu * fu + fv * fv) * weight;
		}
	]],
}
shaders.finalize = {
	StorageBuffers = {{binding_index = 0}, {binding_index = 1}, {binding_index = 2}},
	declarations = [[
		[vk::binding(0, 0)] RWStructuredBuffer<float2, Std430DataLayout> source;
		[vk::binding(1, 0)] RWStructuredBuffer<float, Std430DataLayout> dest;
		[vk::binding(2, 0)] RWStructuredBuffer<float, Std430DataLayout> params;
	]],
	Shader = [[
		void main() {
			uint id = gl_GlobalInvocationID.x;
			uint n = uint(params[0]);

			if (id >= n * n) return;

			dest[id] = source[id].x / float(n * n);
		}
	]],
}

local function get_pipeline(name)
	if not pipelines[name] then
		local info = shaders[name]
		pipelines[name] = EasyPipelineCompute.New{
			Name = "height_from_normals_" .. name,
			DescriptorSetCount = 1,
			LocalSize = {x = GROUP_SIZE, y = 1, z = 1},
			StorageBuffers = info.StorageBuffers,
			SampledImages = info.SampledImages,
			CustomDeclarations = info.declarations,
			Shader = info.Shader,
		}
	end

	return pipelines[name]
end

local function create_buffer(size, readback)
	return render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"storage_buffer"},
		memory_property = readback and
			{"host_visible", "host_coherent", "host_cached"} or
			{"host_visible", "host_coherent"},
		label = "height_from_normals",
	}
end

do
	local param_buffer

	local function run(name, buffers, params, thread_count, texture)
		param_buffer = param_buffer or create_buffer(16 * 4)
		local mapped = ffi.cast("float*", param_buffer:Map())

		for i, value in ipairs(params) do
			mapped[i - 1] = value
		end

		local pipeline = get_pipeline(name)
		local cmd = render.GetCommandPool():AllocateCommandBuffer()
		cmd:Begin()

		for binding, buffer in ipairs(buffers) do
			pipeline:UpdateDescriptorSet("storage_buffer", 1, binding - 1, 0, buffer, buffer:GetSize())
		end

		pipeline:UpdateDescriptorSet("storage_buffer", 1, #buffers, 0, param_buffer, param_buffer:GetSize())

		if texture then pipeline:BindSampledImage(cmd, 1, "normals", texture) end

		pipeline.pipeline:Dispatch(cmd, math.ceil(thread_count / GROUP_SIZE), 1, 1, 1)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "host", memoryBarrier = true}
		cmd:End()
		render.SubmitAndWait(cmd)
	end

	local function transform_2d(a, b, n, inverse)
		local direction = inverse and 1 or -1
		local stages = math.log(n) / math.log(2)

		for _, pass in ipairs{{1, n}, {n, 1}} do
			for stage = 0, stages - 1 do
				run("fft", {a, b}, {n, 2 ^ stage, pass[1], pass[2], direction}, n * n / 2)
				a, b = b, a
			end
		end

		return a, b
	end

	function height_from_normals.Solve(normals, cutoff, height_cut, flip_green)
		local n = normals:GetWidth()
		assert(
			n == normals:GetHeight() and bit.band(n, n - 1) == 0,
			"normals must be a square power of two texture"
		)
		local a, b = create_buffer(n * n * 8), create_buffer(n * n * 8)
		run("gradient", {a}, {n, flip_green and -1 or 1}, n * n, normals)
		a, b = transform_2d(a, b, n, false)
		run("solve", {a, b}, {n, cutoff or 2, height_cut or 0}, n * n)
		a, b = transform_2d(b, a, n, true)
		local height = create_buffer(n * n * 4, true)
		run("finalize", {a, height}, {n}, n * n)
		a:Remove()
		b:Remove()
		return height
	end
end

function height_from_normals.CreateHeightTexture(normals, height_cut, cache_key, flip_green)
	local size = normals:GetWidth()
	local buffer = height_from_normals.Solve(normals, 2, size * height_cut, flip_green)
	local heights = ffi.cast("float*", buffer:Map())
	local count = size * size
	local lo, hi = math.huge, -math.huge

	for i = 0, count - 1 do
		lo, hi = math.min(lo, heights[i]), math.max(hi, heights[i])
	end

	local bins = {}

	for i = 1, 256 do
		bins[i] = 0
	end

	for i = 0, count - 1 do
		local bin = math.min(256, math.floor((heights[i] - lo) / (hi - lo) * 255) + 1)
		bins[bin] = bins[bin] + 1
	end

	local sum, low_bin, high_bin = 0, 1, 256

	for i = 1, 256 do
		sum = sum + bins[i]

		if sum < count * 0.01 then low_bin = i end

		if sum <= count * 0.99 then high_bin = i end
	end

	local p_lo = lo + (hi - lo) * low_bin / 256
	local p_hi = lo + (hi - lo) * (high_bin + 1) / 256
	local relief = ffi.new("uint8_t[?]", count)

	for i = 0, count - 1 do
		relief[i] = math.floor(math.min(math.max((heights[i] - p_lo) / (p_hi - p_lo), 0), 1) * 255 + 0.5)
	end

	buffer:Remove()
	return Texture.New{
		buffer = relief,
		width = size,
		height = size,
		format = "r8_unorm",
		mip_map_levels = "auto",
		cache_key = cache_key,
	},
	(p_hi - p_lo) / size
end

return height_from_normals
