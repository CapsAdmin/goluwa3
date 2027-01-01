local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local lua_program = import("goluwa/render/lua_program.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pvars = import("goluwa/cli/pvars.lua")
-- runs a Lua function of a place on the gpu for many places at once (see lua_program.lua for what it can be).
-- One shader does all of them, going through the program of the function
local lua_compute = {}
local GROUP_SIZE = 64
local BINDINGS = {places = 0, results = 1, numbers = 2, program = 3, grids = 4}
local floats = ffi.typeof("float*")
local buffers, translated = {}, setmetatable({}, {__mode = "k"})
local pipeline
local enabled = pvars.Setup2{
	key = "r_lua_compute",
	default = true,
	category = "rendering",
	group = "procedural",
	friendly = "make procedural meshes on the gpu",
}

-- a thread has the device of the game with a queue of its own (thread_lane.lua), so that neither waits for the other. One more device would stop
-- the game for as long as the driver makes it. It is only set up when something needs it
local function adopt(shared)
	_G.thread_gpu = false
	render.Adopt(shared)
	_G.on_thread_exit = render.Shutdown
end

function lua_compute.IsAvailable()
	if not enabled:Get() or RENDER_NOOP then return false end

	if _G.thread_gpu then adopt(_G.thread_gpu) end

	return render.IsInitialized()
end

local function get_buffer(name, count)
	local found = buffers[name]

	if not found or found.count < count then
		if found then found.buffer:Remove() end

		count = math.max(count, 65536)
		local buffer = render.CreateBuffer{
			byte_size = count * 4,
			buffer_usage = {"storage_buffer"},
			memory_property = name == "results" and
				{"host_visible", "host_coherent", "host_cached"} or
				{"host_visible", "host_coherent"},
			label = "lua_compute " .. name,
		}
		found = {count = count, buffer = buffer, data = ffi.cast(floats, buffer:Map())}
		buffers[name] = found
	end

	return found
end

local HELPERS = [[
	[vk::binding(0, 0)] RWStructuredBuffer<float, Std430DataLayout> places;
	[vk::binding(1, 0)] RWStructuredBuffer<float, Std430DataLayout> results;
	[vk::binding(2, 0)] RWStructuredBuffer<float, Std430DataLayout> numbers;
	[vk::binding(3, 0)] RWStructuredBuffer<uint, Std430DataLayout> program;
	[vk::binding(4, 0)] RWStructuredBuffer<float, Std430DataLayout> grids;
	static float registers[REGISTERS];

	float hash(int3 p) {
		uint3 q = uint3(p) & 0xffffu;
		uint h = q.x * 26699u + q.y * 17321u + q.z * 7919u;
		h ^= h >> 13;
		h = (h & 0xffffu) * 24631u + (h >> 16) * 12889u + 40503u;
		h ^= h >> 11;
		h = (h & 0xffffu) * 31153u + (h >> 16) * 6701u;
		// the low 16 bits of h ^ (h >> 15). Apple's metal compiler loses the mask in
		// (h ^ (h >> 15)) & 0xffff when the top bit of h is set, in most ways of writing
		// it, so the high bits are shifted out instead
		return float(((h << 16) ^ (h << 1)) >> 16) / 65535.0;
	}

	float noise(float3 p) {
		int3 i = int3(floor(p));
		float3 f = p - floor(p);
		f = f * f * (3.0 - 2.0 * f);
		float4 a = float4(hash(i), hash(i + int3(0, 1, 0)), hash(i + int3(0, 0, 1)), hash(i + int3(0, 1, 1)));
		float4 b = float4(hash(i + int3(1, 0, 0)), hash(i + int3(1, 1, 0)), hash(i + int3(1, 0, 1)), hash(i + int3(1, 1, 1)));
		a = lerp(a, b, f.x);
		float2 c = lerp(a.xz, a.yw, f.y);
		return lerp(c.x, c.y, f.z) * 2.0 - 1.0;
	}

	float smooth_union(float a, float b, float k) {
		float h = max(k - abs(a - b), 0.0) / k;
		return min(a, b) - h * h * k * 0.25;
	}

	float ellipsoid(float3 p, float3 r) {
		float k0 = length(p / r);
		float k1 = length(p / (r * r));
		return k1 < 1e-9 ? -min(r.x, min(r.y, r.z)) : k0 * (k0 - 1.0) / k1;
	}

	float cone(float3 p, float3 a, float3 b, float ra, float rb) {
		float3 d = b - a;
		float t = saturate(dot(p - a, d) / dot(d, d));
		return length(p - a - d * t) - (ra + (rb - ra) * t);
	}

	// the same as in distance_grid.lua
	float read_grid(float3 p, uint start) {
		float cell = grids[start + 3];
		int3 size = int3(grids[start + 4], grids[start + 5], grids[start + 6]);
		p = (p - float3(grids[start], grids[start + 1], grids[start + 2])) / cell;
		float3 q = clamp(p, float3(1.0), float3(size - 2));
		int3 i = int3(floor(q + 0.5));
		float3 f = q - float3(i);
		float3 low = 0.5 * (0.5 - f) * (0.5 - f);
		float3 middle = 0.75 - f * f;
		float3 high = 1.0 - low - middle;
		int row = size.x;
		int slice = size.x * size.y;
		int at = int(start) + 7 + (i.z - 1) * slice + (i.y - 1) * row + i.x;
		float3 sums;

		[unroll] for (int z = 0; z < 3; z++) {
			float3 rows;

			[unroll] for (int y = 0; y < 3; y++) {
				int o = at + z * slice + y * row;
				rows[y] = dot(float3(grids[o - 1], grids[o], grids[o + 1]), float3(low.x, middle.x, high.x));
			}

			sums[z] = dot(rows, float3(low.y, middle.y, high.y));
		}

		return dot(sums, float3(low.z, middle.z, high.z)) + length(p - q) * cell;
	}

	float read_operand(uint word, uint half) {
		uint operand = (word >> (half * 16u)) & 0xffffu;
		return (operand & 0x8000u) != 0u ? numbers[operand & 0x7fffu] : registers[operand];
	}
]]

local function get_pipeline()
	if pipeline then return pipeline end

	local cases = {}

	for code, info in ipairs(lua_program.Operations) do
		local name, count, result = info[1], info[2], info[3]

		if result then
			local lines = {("case %d: {"):format(code - 1)}

			for i = 1, count do
				lines[#lines + 1] = (
					"float %s = read_operand(%s, %d);"
				):format(
					("abcdefghijk"):sub(i, i),
					i == 1 and "word" or "program[at + " .. math.floor(i / 2) .. "]",
					i == 1 and 1 or i % 2
				)
			end

			lines[#lines + 1] = "registers[(word >> 8) & 0xffu] = " .. result .. ";"
			lines[#lines + 1] = ("at += %d; break; }"):format(1 + math.floor(count / 2))
			cases[code] = table.concat(lines, " ")
		elseif name == "return" then
			cases[code] = ("case %d: results[id] = read_operand(word, 1); return;"):format(code - 1)
		else
			local condition = name == "jump" and
				"true" or
				"(read_operand(word, 1) != 0.0) == " .. (
					name == "jump_if" and
					"true" or
					"false"
				)
			cases[code] = (
				"case %d: at = %s ? program[at + 1] : at + 2; break;"
			):format(code - 1, condition)
		end
	end

	pipeline = EasyPipelineCompute.New{
		Name = "lua_compute",
		Bindless = false,
		DescriptorSetCount = 1,
		LocalSize = {x = GROUP_SIZE, y = 1, z = 1},
		StorageBuffers = {
			{binding_index = BINDINGS.places},
			{binding_index = BINDINGS.results},
			{binding_index = BINDINGS.numbers},
			{binding_index = BINDINGS.program},
			{binding_index = BINDINGS.grids},
		},
		CustomDeclarations = HELPERS:gsub("REGISTERS", lua_program.REGISTERS),
		-- all jumps go forward, so it always ends
		Shader = [[
			void main() {
				uint id = thread_id.x;

				if (id >= (program[0] & 0x7fffffffu)) return;

				if ((program[0] & 0x80000000u) != 0u) {
					// the places of a grid: where it starts, how large a cell is and how many there are along x and y
					uint row = uint(places[4]);
					uint slice = row * uint(places[5]);
					registers[0] = places[0] + float(id % row) * places[3];
					registers[1] = places[1] + float(id % slice / row) * places[3];
					registers[2] = places[2] + float(id / slice) * places[3];
				} else {
					registers[0] = places[id * 3];
					registers[1] = places[id * 3 + 1];
					registers[2] = places[id * 3 + 2];
				}

				uint at = 1;

				while (true) {
					uint word = program[at];

					switch (word & 0xffu) {
						]] .. table.concat(cases, "\n") .. [[

						default: return;
					}
				}
			}
		]],
	}
	return pipeline
end

-- they are long and stay the same
local function update_grids()
	local grids = lua_program.Grids
	local held = get_buffer("grids", grids and grids.count or 1)

	if grids and held.grids ~= grids then
		for _, grid in ipairs(grids.list) do
			ffi.copy(held.data + grid.start, grid.data, grid.count * 4)
		end

		held.grids = grids
	end
end

-- runs f for count places, which put(floats) writes. Returns the results, until the next time
local function run(f, count, numbers_put, put, is_grid)
	local info = translated[f]

	if not info then
		local words, numbers = lua_program.Translate(f)
		info = {words = words, numbers = numbers}
		translated[f] = info
	end

	put(get_buffer("places", numbers_put).data)
	local output = get_buffer("results", count)
	local numbers = get_buffer("numbers", #info.numbers)
	local program = ffi.cast("uint32_t*", get_buffer("program", #info.words + 1).data)
	program[0] = count + (is_grid and 0x80000000 or 0)
	update_grids()

	for i, word in ipairs(info.words) do
		program[i] = word
	end

	for i, value in ipairs(info.numbers) do
		numbers.data[i - 1] = value
	end

	local pipeline = get_pipeline()
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()

	for name, binding in pairs(BINDINGS) do
		local buffer = buffers[name].buffer
		pipeline:UpdateDescriptorSet("storage_buffer", 1, binding, 0, buffer, buffer:GetSize())
	end

	pipeline.pipeline:Dispatch(cmd, math.ceil(count / GROUP_SIZE), 1, 1, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "host", memoryBarrier = true}
	cmd:End()
	render.SubmitAndWait(cmd)
	return output.data
end

-- writes what f(x, y, z) gives at places {x, y, z, x, ...} (doubles from 1) into values (doubles from 1). True is 1 and
-- false is 0
function lua_compute.Run(f, places, count, values)
	local results = run(
		f,
		count,
		count * 3,
		function(data)
			for i = 0, count * 3 - 1 do
				data[i] = places[i + 1]
			end
		end
	)

	for i = 0, count - 1 do
		values[i + 1] = results[i]
	end
end

-- the same for the places of a grid that starts at low, into the floats of data, first along x, then y and then z
function lua_compute.RunGrid(f, low, cell, nx, ny, nz, data)
	local results = run(
		f,
		nx * ny * nz,
		6,
		function(numbers)
			numbers[0], numbers[1], numbers[2], numbers[3], numbers[4], numbers[5] = low[1], low[2], low[3], cell, nx, ny
		end,
		true
	)
	ffi.copy(data, results, nx * ny * nz * 4)
end

-- Run as the batch of iso_surface.Build. A function that can not be translated is an error, or it would only be slow
function lua_compute.Batch(f, places, count, values)
	lua_compute.Run(f, places, count, values)
	return true
end

return lua_compute
