local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local fs = import("goluwa/filesystem/fs.lua")
local crypto = import("goluwa/crypto.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local tonemappers = import("goluwa/render3d/post/tonemappers.lua")
local lut_bake = {}
lut_bake.CacheDirectory = "storage/cache/luts/"
local VERSION = 1
local GROUP_SIZE = 64
local DECLARATIONS = [[
	[vk::binding(0, 0)] RWStructuredBuffer<float4, Std430DataLayout> dest;
	[vk::binding(1, 0)] RWStructuredBuffer<float, Std430DataLayout> params;
]]
local MAIN = [[
	void main() {
		uint id = gl_GlobalInvocationID.x;
		int size = int(params[0]);

		if (id >= uint(size * size * size)) return;

		int r = int(id) % size;
		int g = (int(id) / size) % size;
		int b = int(id) / (size * size);
		float3 encoded = float3(r, g, b) / float(size - 1);
		float3 display = bake_transform(log_decode(encoded, int(params[1])));
		dest[id] = float4(LinearToSRGB(clamp(display, 0.0, 1.0)), 1.0);
	}
]]

local function to_hex(raw)
	return (raw:gsub(".", function(c)
		return string.format("%02x", c:byte())
	end))
end

local function check(config)
	assert(
		type(config.name) == "string" and config.name ~= "",
		"lut_bake: a table needs a name"
	)
	assert(
		type(config.glsl) == "string",
		"lut_bake: glsl must define float3 bake_transform(float3 x)"
	)
	local encoding = tonemappers.indices[config.encoding]
	assert(encoding and encoding >= 5, "lut_bake: encoding must be slog3, logc or cineon")
	assert(
		type(config.size) == "number" and config.size >= 2,
		"lut_bake: size must be at least 2"
	)
	return encoding
end

function lut_bake.GetPath(config)
	check(config)
	local key = table.concat(
		{
			VERSION,
			config.encoding,
			config.size,
			config.glsl,
			compute_helpers.GetColorHelpersGLSL(),
		},
		"\n"
	)
	return lut_bake.CacheDirectory .. config.name:gsub("[^%w]+", "_") .. "_" .. config.encoding .. "_" .. config.size .. "_" .. to_hex(crypto.SHA1(key)):sub(1, 16) .. ".cube"
end

local function create_buffer(byte_size, readback)
	return render.CreateBuffer{
		byte_size = byte_size,
		buffer_usage = {"storage_buffer"},
		memory_property = readback and
			{"host_visible", "host_coherent", "host_cached"} or
			{"host_visible", "host_coherent"},
		label = "lut_bake",
	}
end

function lut_bake.Bake(config)
	local encoding = check(config)
	local path = lut_bake.GetPath(config)

	if fs.is_file(path) then return path, true end

	local size = config.size
	local count = size * size * size
	local pipeline = EasyPipelineCompute.New{
		Name = "lut_bake_" .. config.name,
		DescriptorSetCount = 1,
		LocalSize = {x = GROUP_SIZE, y = 1, z = 1},
		StorageBuffers = {{binding_index = 0}, {binding_index = 1}},
		CustomDeclarations = DECLARATIONS,
		Shader = compute_helpers.GetColorHelpersGLSL() .. config.glsl .. MAIN,
	}
	local out = create_buffer(count * 16, true)
	local params = create_buffer(16 * 4)
	local mapped = ffi.cast("float*", params:Map())
	mapped[0] = size
	mapped[1] = encoding
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	pipeline:UpdateDescriptorSet("storage_buffer", 1, 0, 0, out, out:GetSize())
	pipeline:UpdateDescriptorSet("storage_buffer", 1, 1, 0, params, params:GetSize())
	pipeline.pipeline:Dispatch(cmd, math.ceil(count / GROUP_SIZE), 1, 1, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "host", memoryBarrier = true}
	cmd:End()
	render.SubmitAndWait(cmd)
	local values = ffi.cast("float*", out:Map())
	local lines = {
		"# baked by goluwa render3d/lut_bake: " .. config.name,
		"TITLE \"" .. config.name .. "\"",
		"LUT_3D_SIZE " .. size,
		"DOMAIN_MIN 0.0 0.0 0.0",
		"DOMAIN_MAX 1.0 1.0 1.0",
	}

	for i = 0, count - 1 do
		lines[#lines + 1] = string.format("%.6f %.6f %.6f", values[i * 4], values[i * 4 + 1], values[i * 4 + 2])
	end

	out:Remove()
	params:Remove()
	pipeline:Remove()
	assert(fs.create_directory_recursive(lut_bake.CacheDirectory))
	assert(fs.write_file(path, table.concat(lines, "\n") .. "\n"))
	return path, false
end

return lut_bake
