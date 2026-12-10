local T = import("test/environment.lua")
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")

-- what the shaders' GLSL style matrix code means: a matrix is columns, m[c][r]
local function column_major(values, size)
	local m = {}

	for c = 0, size - 1 do
		m[c] = {}

		for r = 0, size - 1 do
			m[c][r] = values[c * size + r + 1]
		end
	end

	return m
end

local function mul_matrix_vector(m, v, size)
	local out = {}

	for r = 0, size - 1 do
		local sum = 0

		for c = 0, size - 1 do
			sum = sum + m[c][r] * v[c + 1]
		end

		out[r + 1] = sum
	end

	return out
end

local function mul_vector_matrix(v, m, size)
	local out = {}

	for c = 0, size - 1 do
		local sum = 0

		for r = 0, size - 1 do
			sum = sum + v[r + 1] * m[c][r]
		end

		out[c + 1] = sum
	end

	return out
end

T.Test2D("Graphics shader matrices keep glsl meaning", function()
	local values = {}

	for i = 1, 16 do
		values[i] = i * 0.5 + (i % 3)
	end

	local results = render.CreateBuffer{
		byte_size = 64 * 4,
		buffer_usage = {"storage_buffer"},
		memory_property = {"host_visible", "host_coherent"},
		label = "shader_matrices_results",
	}
	local pipeline = EasyPipelineCompute.New{
		Name = "shader_matrices_test",
		DescriptorSetCount = 1,
		LocalSize = {x = 1, y = 1, z = 1},
		StorageBuffers = {{binding_index = 0}},
		Block = {{"m", "mat4"}},
		Write = function(self, block)
			for i = 1, 16 do
				block.m[i - 1] = values[i]
			end

			return block
		end,
		CustomDeclarations = [[
			[vk::binding(0, 0)] RWStructuredBuffer<float> results;

			void put(int at, float4 v) {
				for (int i = 0; i < 4; i++) results[at + i] = v[i];
			}
		]],
		Shader = [[
			void main() {
				float4x4 m = compute.m;
				float4 v = float4(1.0, -2.0, 3.0, 0.5);
				put(0, mul(v, m));
				put(4, mul(m, v));
				put(8, m[1]);
				results[12] = m[2][3];
				float3x3 n = float3x3(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0);
				put(16, float4(n[0], n[1].x));
				put(20, float4(mul(float3(1.0, 10.0, 100.0), n), 0.0));
				put(24, float4(outer_product(float3(1.0, 2.0, 3.0), float3(4.0, 5.0, 6.0))[1], 0.0));
				put(28, float4(float3x3(m)[2], 0.0));
				put(32, (mul(m, m))[0]);
				put(36, transpose(m)[1]);
				put(40, float4(mul(float2(1.0, 10.0), float2x2(1.0, 2.0, 3.0, 4.0)), 0.0, 0.0));
				put(44, mul(mul(v, m), matrix_inverse(m)));
				float4x4 widened = float4x4(float3x3(m));
				put(48, widened[0]);
				put(52, widened[3]);
				float4x3 skin = float4x3(float3(1.0, 2.0, 3.0), float3(4.0, 5.0, 6.0), float3(7.0, 8.0, 9.0), float3(10.0, 11.0, 12.0));
				put(56, float4(mul(v, skin), 0.0));
			}
		]],
	}
	pipeline:UpdateDescriptorSet("storage_buffer", 1, 0, 0, results, results:GetSize())
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	pipeline:Dispatch(cmd, 1, 1, 1, 1)
	cmd:End()
	render.SubmitAndWait(cmd)
	local out = ffi.cast("float*", results:Map())
	local m = column_major(values, 4)
	local v = {1, -2, 3, 0.5}

	local function check(at, expected)
		for i, value in ipairs(expected) do
			T(math.abs(out[at + i - 1] - value) < 1e-3)["=="](true)
		end
	end

	check(0, mul_matrix_vector(m, v, 4))
	check(4, mul_vector_matrix(v, m, 4))
	check(8, {m[1][0], m[1][1], m[1][2], m[1][3]})
	check(12, {m[2][3]})
	check(16, {1, 2, 3, 4})
	check(20, {1 + 40 + 700, 2 + 50 + 800, 3 + 60 + 900})
	check(24, {5, 10, 15})
	check(28, {m[2][0], m[2][1], m[2][2]})
	check(32, mul_matrix_vector(m, {m[0][0], m[0][1], m[0][2], m[0][3]}, 4))
	check(36, {m[0][1], m[1][1], m[2][1], m[3][1]})
	check(40, {1 + 30, 2 + 40})
	check(44, v)
	check(48, {m[0][0], m[0][1], m[0][2], 0})
	check(52, {0, 0, 0, 1})
	check(
		56,
		{
			v[1] + 4 * v[2] + 7 * v[3] + 10 * v[4],
			2 * v[1] + 5 * v[2] + 8 * v[3] + 11 * v[4],
			3 * v[1] + 6 * v[2] + 9 * v[3] + 12 * v[4],
		}
	)
	results:Remove()
end)
