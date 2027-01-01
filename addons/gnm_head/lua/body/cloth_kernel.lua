local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local lua_compute = import("goluwa/render/lua_compute.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local Fence = import("goluwa/render/vulkan/internal/fence.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local tasks = import("goluwa/tasks.lua")
local cloth_solver = import("lua/body/cloth_solver.lua")
-- cloth_solver.lua on the gpu, for draping.lua. What holds the cloth together is split into groups that have no point in common, and
-- each is worked out at once. Where it touches itself each point looks at those that are close to it and moves by itself. Nothing
-- depends on what comes first, so the same comes out of it each time
local cloth_kernel = {}
local GROUP_SIZE = 64
local HASH = 2 ^ 16
-- how many other points a point looks at where the cloth touches itself
local CLOSE = 12
-- numbers that are known for each round, see the shader
local ROUND = 24
-- how many rounds the gpu gets at once, and how many when the game goes on meanwhile
local ROUNDS, ROUNDS_IN_GAME = 64, 6
local OPERATIONS = {
	move = 0,
	edges = 1,
	bends = 2,
	touch = 3,
	contact = 4,
	planes = 5,
	clear = 6,
	link = 7,
	find = 8,
	next = 9,
}
-- the same as Job in the shader, the arrays are addresses
local ARRAYS = {
	"x",
	"last",
	"speed",
	"plane",
	"pushed",
	"info",
	"edges",
	"bends",
	"near_first",
	"near",
	"rounds",
	"holds",
	"pins",
	"trunk",
	"arm",
	"round",
	"first",
	"after",
	"close",
}
local NUMBERS = {
	"trunk_x",
	"trunk_y",
	"trunk_z",
	"arm_x",
	"arm_y",
	"arm_z",
	"cell",
	"shoulder_y",
	"shoulder_z",
	"gap",
	"dt",
	"fall",
	"keep",
	"rub",
	"fastest",
	"thickness",
	"stretch",
	"soft",
	"upper",
}
local COUNTS = {
	"trunk_nx",
	"trunk_ny",
	"trunk_nz",
	"arm_nx",
	"arm_ny",
	"arm_nz",
	"touch",
}
local Job = ffi.typeof(
	"struct { uint64_t " .. table.concat(ARRAYS, ", ") .. "; float " .. table.concat(NUMBERS, ", ") .. "; int32_t " .. table.concat(COUNTS, ", ") .. "; }"
)
local JobPointer = ffi.typeof("$*", Job)
local Push = ffi.typeof("struct { uint32_t low, high; int32_t operation, first, count; }")
local Copies = ffi.typeof("$[?]", vulkan.vk.VkBufferCopy)
local pipeline

function cloth_kernel.IsAvailable()
	return lua_compute.IsAvailable()
end

local function get_pipeline()
	if pipeline then return pipeline end

	local defines = {}

	for name, number in pairs(OPERATIONS) do
		defines[#defines + 1] = ("#define OP_%s %d"):format(name:upper(), number)
	end

	table.sort(defines)
	pipeline = EasyPipelineCompute.New{
		Name = "cloth_kernel",
		Bindless = false,
		DescriptorSetCount = 1,
		LocalSize = {x = GROUP_SIZE, y = 1, z = 1},
		Block = {
			{"job_low", "int"},
			{"job_high", "int"},
			{"operation", "int"},
			{"first", "int"},
			{"count", "int"},
		},
		CustomDeclarations = table.concat(defines, "\n") .. [[

			#define HASH ]] .. HASH .. [[u
			#define CLOSE ]] .. CLOSE .. [[u
			#define ROUND ]] .. ROUND .. [[u
			#define NONE 0xffffffffu
			#define SOFT ]] .. cloth_solver.Soft .. [[

			#define SNUG ]] .. (
				"%.6f"
			):format(cloth_solver.Snug) .. [[

			#define REACH ]] .. cloth_solver.Reach .. [[

			struct Job {
				uint2 ]] .. table.concat(ARRAYS, ", ") .. [[;
				float ]] .. table.concat(NUMBERS, ", ") .. [[;
				int ]] .. table.concat(COUNTS, ", ") .. [[;
			};
			struct Job_t { Job v; };
			struct Vectors_t { float4 v[]; }; typealias Vectors = Ptr<Vectors_t>;
			struct Floats_t { float v[]; }; typealias Floats = Ptr<Floats_t>;
			struct Words_t { uint v[]; }; typealias Words = Ptr<Words_t>;
			struct WordVectors_t { uint4 v[]; }; typealias WordVectors = Ptr<WordVectors_t>;

			Vectors vectors(uint2 address) { return Vectors(packUint2x32(address)); }
			Floats floats(uint2 address) { return Floats(packUint2x32(address)); }
			Words words(uint2 address) { return Words(packUint2x32(address)); }
			WordVectors word_vectors(uint2 address) { return WordVectors(packUint2x32(address)); }

			// which way the distance gets larger, and the distance
			float4 read_grid(uint2 address, float3 low, int3 size, float cell, float3 p) {
				p = (p - low) / cell;
				int3 i = int3(floor(p));

				if (any(i < int3(0)) || any(i > size - 2)) return float4(0.0, 0.0, 0.0, 1.0);

				Floats grid = floats(address);
				float3 f = p - float3(i);
				int o = (i.z * size.y + i.y) * size.x + i.x;
				int up = o + size.x * size.y;
				float4 below = float4(grid.v[o], grid.v[o + 1], grid.v[o + size.x], grid.v[o + size.x + 1]);
				float4 above = float4(grid.v[up], grid.v[up + 1], grid.v[up + size.x], grid.v[up + size.x + 1]);
				float2 a = lerp(below.xz, below.yw, f.x);
				float2 b = lerp(above.xz, above.yw, f.x);
				float low_z = lerp(a.x, a.y, f.y);
				float high_z = lerp(b.x, b.y, f.y);
				float gx = lerp(lerp(below.y - below.x, below.w - below.z, f.y), lerp(above.y - above.x, above.w - above.z, f.y), f.z);
				float gy = lerp(a.y - a.x, b.y - b.x, f.z);
				return float4(float3(gx, gy, high_z - low_z) / cell, lerp(low_z, high_z, f.z));
			}

			// see get_contact of cloth_solver.lua
			float4 get_contact(Job job, float c, float s, float3 p) {
				float turn = p.z < 0.0 ? -1.0 : 1.0;
				float side = abs(p.z);
				float4 trunk = read_grid(job.trunk, float3(job.trunk_x, job.trunk_y, job.trunk_z), int3(job.trunk_nx, job.trunk_ny, job.trunk_nz), job.cell, float3(p.x, p.y, side));
				float dy = p.y - job.shoulder_y;
				float dz = side - job.shoulder_z;
				float4 arm = read_grid(job.arm, float3(job.arm_x, job.arm_y, job.arm_z), int3(job.arm_nx, job.arm_ny, job.arm_nz), job.cell, float3(p.x, job.shoulder_y + dy * c - dz * s, job.shoulder_z + dz * c + dy * s));
				arm.yz = float2(arm.y * c + arm.z * s, arm.z * c - arm.y * s);
				float h = max(SOFT - abs(trunk.w - arm.w), 0.0) / SOFT;
				float share = trunk.w < arm.w ? h * 0.5 : 1.0 - h * 0.5;
				float3 n = lerp(trunk.xyz, arm.xyz, share);
				n /= max(length(n), 1e-6);
				return float4(n.xy, n.z * turn, min(trunk.w, arm.w) - h * h * SOFT * 0.25);
			}

			uint get_slot(int3 cell) {
				return uint(cell.x * 7919 + cell.y * 104729 + cell.z * 1299709) & (HASH - 1u);
			}
		]],
		Shader = [[
			void main() {
				if (thread_id.x >= uint(compute.count)) return;

				Job job = Ptr<Job_t>(packUint2x32(uint2(uint(compute.job_low), uint(compute.job_high)))).v;
				uint i = thread_id.x + uint(compute.first);
				Vectors x = vectors(job.x);

				switch (compute.operation) {
					case OP_MOVE: {
						Vectors last = vectors(job.last);
						Vectors speed = vectors(job.speed);
						float4 p = x.v[i];
						float4 before = last.v[i];
						float3 v = speed.v[i].xyz;
						// how heavy it is
						v.y -= job.fall * before.w;
						v *= job.keep;
						last.v[i] = float4(p.xyz, before.w);
						x.v[i] = float4(p.xyz + v * job.dt, p.w);
						break;
					}

					case OP_EDGES: {
						uint4 edge = word_vectors(job.edges).v[i];
						float4 a = x.v[edge.x];
						float4 b = x.v[edge.y];
						float3 d = a.xyz - b.xyz;
						float far = length(d) + 1e-12;
						float over = far - asfloat(edge.z);
						float give = over > 0.0 ? job.stretch : asfloat(edge.w);
						d *= -over / ((a.w + b.w + give) * far);
						x.v[edge.x] = float4(a.xyz + d * a.w, a.w);
						x.v[edge.y] = float4(b.xyz - d * b.w, b.w);
						break;
					}

					case OP_BENDS: {
						WordVectors bends = word_vectors(job.bends);
						uint4 bend = bends.v[i * 2u];
						float4 weights = asfloat(bends.v[i * 2u + 1u]);
						uint4 at = uint4(bend.x & 0xffffu, bend.x >> 16, bend.y & 0xffffu, bend.y >> 16);
						float4 a = x.v[at.x];
						float4 b = x.v[at.y];
						float4 c = x.v[at.z];
						float4 d = x.v[at.w];
						float4 moves = float4(a.w, b.w, c.w, d.w) * weights;
						// from the first of them, as the weights add up to 0 and far from the middle there are fewer digits
						float3 bent = (b.xyz - a.xyz) * weights.y + (c.xyz - a.xyz) * weights.z + (d.xyz - a.xyz) * weights.w;
						bent /= -(asfloat(bend.z) * job.soft + dot(moves, weights));
						x.v[at.x] = float4(a.xyz + bent * moves.x, a.w);
						x.v[at.y] = float4(b.xyz + bent * moves.y, b.w);
						x.v[at.z] = float4(c.xyz + bent * moves.z, c.w);
						x.v[at.w] = float4(d.xyz + bent * moves.w, d.w);
						break;
					}

					case OP_TOUCH: {
						Words close = words(job.close);
						float3 p = x.v[i].xyz;
						float3 sum = float3(0.0);

						for (uint k = 0u; k < CLOSE; k++) {
							uint other = close.v[i * CLOSE + k];

							if (other == NONE) break;

							float3 d = p - x.v[other].xyz;
							float far = length(d) + 1e-9;

							if (far < job.thickness) sum += d * ((job.thickness - far) / far * 0.25);
						}

						vectors(job.pushed).v[i] = float4(sum, 0.0);
						break;
					}

					case OP_CONTACT: {
						Vectors speed = vectors(job.speed);
						float4 kept = x.v[i];
						float3 p = kept.xyz;
						float3 last = vectors(job.last).v[i].xyz;
						float4 plane = vectors(job.plane).v[i];
						uint4 info = word_vectors(job.info).v[i];
						float snug = speed.v[i].w;

						if (job.touch != 0) p += vectors(job.pushed).v[i].xyz;

						float deep = plane.w - dot(p, plane.xyz);

						if (deep > 0.0) {
							// not all at once
							p += plane.xyz * min(deep, 0.004);
							float3 t = p - last;
							t -= plane.xyz * dot(t, plane.xyz);
							p -= t * min(job.rub * deep / (length(t) + 1e-12), 1.0);
						} else if (snug > 0.0) {
							p += plane.xyz * max(deep, -SNUG) * snug;
						}

						p.y = max(p.y, asfloat(info.z));
						float3 v = (p - last) / job.dt;
						v *= min(job.fastest / (length(v) + 1e-12), 1.0);

						if (info.x != 0u) {
							// see solve_holds
							Vectors holds = vectors(job.holds);
							Floats rounds = floats(job.rounds);
							uint o = words(job.round).v[0] * ROUND;
							float4 hold = holds.v[(info.x - 1u) * 2u];
							float2 more = holds.v[(info.x - 1u) * 2u + 1u].xy;
							float far = hold.x + hold.y * rounds.v[o + 2u];
							uint a = o + 3u + uint(more.y) * 9u;
							float3 upper = float3(rounds.v[a], rounds.v[a + 1u], rounds.v[a + 2u]);
							float3 lower = float3(rounds.v[a + 3u], rounds.v[a + 4u], rounds.v[a + 5u]);
							float3 start = float3(rounds.v[a + 6u], rounds.v[a + 7u], rounds.v[a + 8u]);
							float3 along = upper * hold.w + lower * more.x;
							float off = dot(start + upper * min(far, job.upper) + lower * max(far - job.upper, 0.0) - p, along);
							p += along * (off > 0.0 ? max(off - hold.z, 0.0) : min(off + hold.z, 0.0));
						}

						if (info.y != 0u) {
							p = vectors(job.pins).v[info.y - 1u].xyz;
							v = float3(0.0);
						}

						x.v[i] = float4(p, kept.w);
						speed.v[i] = float4(v, snug);
						break;
					}

					case OP_PLANES: {
						Floats rounds = floats(job.rounds);
						uint o = words(job.round).v[0] * ROUND;
						float3 p = x.v[i].xyz;
						float4 found = get_contact(job, rounds.v[o], rounds.v[o + 1u], p);
						vectors(job.plane).v[i] = float4(found.xyz, dot(p, found.xyz) - found.w + job.gap);
						break;
					}

					case OP_CLEAR: {
						words(job.first).v[i] = NONE;
						break;
					}

					case OP_LINK: {
						uint slot = get_slot(int3(floor(x.v[i].xyz / (job.thickness * REACH))));
						uint before;
						InterlockedExchange(words(job.first).v[slot], i, before);
						words(job.after).v[i] = before;
						break;
					}

					case OP_FIND: {
						Words first = words(job.first);
						Words after = words(job.after);
						Words near = words(job.near);
						Words close = words(job.close);
						float reach = job.thickness * REACH;
						float3 p = x.v[i].xyz;
						int3 middle = int3(floor(p / reach));
						uint near_from = words(job.near_first).v[i];
						uint near_to = words(job.near_first).v[i + 1u];
						uint found[CLOSE];
						uint found_count = 0u;

						for (int n = 0; n < 27; n++) {
							uint other = first.v[get_slot(middle + int3(n % 3, (n / 3) % 3, n / 9) - 1)];

							while (other != NONE) {
								float3 d = p - x.v[other].xyz;

								if (other != i && dot(d, d) < reach * reach) {
									bool is_near = false;

									for (uint k = near_from; k < near_to && !is_near; k++) is_near = near.v[k] == other;

									// they come in any order, but are kept in one
									uint at = 0u;

									while (at < found_count && found[at] < other) at++;

									if (!is_near && at < CLOSE && (at == found_count || found[at] != other)) {
										found_count = min(found_count + 1u, CLOSE);

										for (uint k = found_count - 1u; k > at; k--) found[k] = found[k - 1u];

										found[at] = other;
									}
								}

								other = after.v[other];
							}
						}

						for (uint k = 0u; k < CLOSE; k++) close.v[i * CLOSE + k] = k < found_count ? found[k] : NONE;

						break;
					}

					case OP_NEXT: {
						words(job.round).v[0] += 1u;
						break;
					}
				}
			}
		]],
	}
	return pipeline
end

-- puts what holds on to points into groups that have none of them in common, points has the corners of each. Returns where each group
-- starts, the order, and how many groups there are
local function get_groups(size, corners, points, count)
	local used, more = ffi.new("uint32_t[?]", count), ffi.new("uint32_t[?]", count)
	local group_of, sizes, groups = ffi.new("uint8_t[?]", size), ffi.new("int32_t[64]"), 0

	for i = 0, size - 1 do
		local low, high = 0, 0

		for k = i * corners, i * corners + corners - 1 do
			low, high = bit.bor(low, used[points[k]]), bit.bor(high, more[points[k]])
		end

		local group = 0

		while bit.band(group < 32 and low or high, bit.lshift(1, group % 32)) ~= 0 do
			group = group + 1

			if group > 63 then error("too much holds on to one point of the cloth", 0) end
		end

		local own = bit.lshift(1, group % 32)

		for k = i * corners, i * corners + corners - 1 do
			local point = points[k]

			if group < 32 then
				used[point] = bit.bor(used[point], own)
			else
				more[point] = bit.bor(more[point], own)
			end
		end

		group_of[i] = group
		sizes[group] = sizes[group] + 1
		groups = math.max(groups, group + 1)
	end

	local first, at, order = {[0] = 0}, {}, ffi.new("int32_t[?]", size)

	for group = 0, groups - 1 do
		at[group] = first[group]
		first[group + 1] = first[group] + sizes[group]
	end

	for i = 0, size - 1 do
		local group = group_of[i]
		order[at[group]] = i
		at[group] = at[group] + 1
	end

	return first, order, groups
end

-- the constraints of draping.lua in groups, which stay the same as long as the cloth does
local function get_constraints(made)
	local edge_first, edge_order, edge_groups = get_groups(made.edge_count, 2, made.edges, made.count)
	local bend_first, bend_order, bend_groups = get_groups(made.bend_count, 4, made.bends, made.count)
	return {
		edge_first = edge_first,
		edge_order = edge_order,
		edge_groups = edge_groups,
		bend_first = bend_first,
		bend_order = bend_order,
		bend_groups = bend_groups,
	}
end

local BARRIER = {srcStage = "compute", dstStage = "compute", memoryBarrier = true}
local STAGES = {"compute"}

-- the same as cloth_solver.lua, but with where it starts and ends in x and v. What is in settings is explained at run in draping.lua
function cloth_kernel.Run(settings, made, x, v)
	local count, rounds = made.count, settings.rounds
	assert(count < 65536, "a cloth has too many points")
	made.kernel = made.kernel or get_constraints(made)
	local groups = made.kernel
	local trunk, arm = settings.trunk, settings.arm
	local trunk_size, arm_size = trunk.nx * trunk.ny * trunk.nz, arm.nx * arm.ny * arm.nz
	local holds, pins = settings.holds, settings.pins
	local words = {
		x = count * 4,
		last = count * 4,
		speed = count * 4,
		plane = count * 4,
		pushed = count * 4,
		info = count * 4,
		edges = made.edge_count * 4,
		bends = made.bend_count * 8,
		near_first = count + 1,
		near = made.near_first[count],
		rounds = rounds * ROUND,
		holds = (holds and holds.count or 0) * 8,
		pins = (pins and pins.count or 0) * 4,
		trunk = trunk_size,
		arm = arm_size,
		round = 4,
		first = HASH,
		after = count,
		close = count * CLOSE,
	}
	local starts, size = {}, math.ceil(ffi.sizeof(Job) / 16) * 4

	for _, name in ipairs(ARRAYS) do
		starts[name] = size
		size = size + math.ceil(math.max(words[name], 1) / 4) * 4
	end

	local memory = render.CreateBuffer{
		byte_size = size * 4,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst", "transfer_src"},
		memory_property = {"device_local"},
		label = "cloth_kernel",
	}
	local staging = render.CreateBuffer{
		byte_size = size * 4,
		buffer_usage = {"transfer_dst", "transfer_src"},
		memory_property = {"host_visible", "host_coherent", "host_cached"},
		label = "cloth_kernel staging",
	}
	local bytes = staging:Map()
	ffi.fill(bytes, size * 4)
	local floats, integers = ffi.cast("float *", bytes), ffi.cast("uint32_t *", bytes)
	local address = memory:GetDeviceAddress()

	do
		local job = ffi.cast(JobPointer, bytes)

		for _, name in ipairs(ARRAYS) do
			job[0][name] = address + starts[name] * 4
		end

		job.trunk_x, job.trunk_y, job.trunk_z = trunk.x, trunk.y, trunk.z
		job.trunk_nx, job.trunk_ny, job.trunk_nz = trunk.nx, trunk.ny, trunk.nz
		job.arm_x, job.arm_y, job.arm_z = arm.x, arm.y, arm.z
		job.arm_nx, job.arm_ny, job.arm_nz = arm.nx, arm.ny, arm.nz
		job.cell, job.shoulder_y, job.shoulder_z = trunk.cell, settings.shoulder_y, settings.shoulder_z
		job.gap, job.dt, job.fall, job.keep = settings.gap, settings.dt, settings.gravity * settings.dt, settings.keep
		job.rub, job.fastest, job.thickness = settings.rub, settings.fastest, settings.thickness
		job.stretch, job.soft, job.upper = settings.stretch, settings.soft, holds and holds.upper or 0
		job.touch = settings.touch and 1 or 0
	end

	ffi.copy(floats + starts.trunk, trunk.data, trunk_size * 4)
	ffi.copy(floats + starts.arm, arm.data, arm_size * 4)
	ffi.copy(integers + starts.near_first, made.near_first, (count + 1) * 4)
	ffi.copy(integers + starts.near, made.near, made.near_first[count] * 4)
	ffi.fill(integers + starts.close, count * CLOSE * 4, 0xff)

	do
		local place, last, speed, info = starts.x, starts.last, starts.speed, starts.info
		local heavy, snug, lowest, inverse = settings.heavy, settings.snug, settings.lowest, made.inverse

		for i = 0, count - 1 do
			local o, p = i * 4, i * 3
			floats[place + o], floats[place + o + 1], floats[place + o + 2] = x[p], x[p + 1], x[p + 2]
			floats[place + o + 3], floats[last + o + 3], floats[speed + o + 3] = inverse[i], heavy[i], snug[i]
			floats[speed + o], floats[speed + o + 1], floats[speed + o + 2] = v[p], v[p + 1], v[p + 2]
			floats[info + o + 2] = lowest and lowest[i] or -1e9
		end
	end

	do
		local edges, order, lengths, squash, start, soft = made.edges, groups.edge_order, made.lengths, made.squash, starts.edges, settings.soft

		for i = 0, made.edge_count - 1 do
			local o, from = start + i * 4, order[i]
			integers[o], integers[o + 1] = edges[from * 2], edges[from * 2 + 1]
			floats[o + 2], floats[o + 3] = lengths[from], squash[from] * soft
		end
	end

	do
		local bends, order, weights, softness, start = made.bends, groups.bend_order, made.weights, made.softness, starts.bends

		for i = 0, made.bend_count - 1 do
			local o, from = start + i * 8, order[i]
			local n = from * 4
			integers[o] = bends[n] + bends[n + 1] * 65536
			integers[o + 1] = bends[n + 2] + bends[n + 3] * 65536
			floats[o + 2] = softness[from]
			floats[o + 4], floats[o + 5], floats[o + 6], floats[o + 7] = weights[n], weights[n + 1], weights[n + 2], weights[n + 3]
		end
	end

	for round = 0, rounds - 1 do
		local o = starts.rounds + round * ROUND
		floats[o], floats[o + 1] = settings.turn[round * 2], settings.turn[round * 2 + 1]

		if holds then
			floats[o + 2] = settings.slack[round]

			for k = 0, 17 do
				floats[o + 3 + k] = settings.axes[round * 18 + k]
			end
		end
	end

	for i = 0, (holds and holds.count or 0) - 1 do
		local o = starts.holds + i * 8

		-- how far, its slack, how loose it is, and how much of the upper and the lower arm
		for k = 0, 4 do
			floats[o + k] = holds.along[i * 5 + k]
		end

		floats[o + 5] = holds.sides[i]
		integers[starts.info + holds.points[i] * 4] = i + 1
	end

	for i = 0, (pins and pins.count or 0) - 1 do
		for k = 0, 2 do
			floats[starts.pins + i * 4 + k] = pins.places[i * 3 + k]
		end

		integers[starts.info + pins.points[i] * 4 + 1] = i + 1
	end

	local pipeline = get_pipeline()
	local push = Push()
	push.low, push.high = tonumber(address % 2 ^ 32), tonumber(address / 2 ^ 32)

	local function begin()
		local cmd = render.GetCommandPool():AllocateCommandBuffer()
		cmd:Begin("simultaneous")
		return cmd
	end

	local function record(is_touching)
		local cmd = begin()
		pipeline.pipeline:Bind(cmd, 1)

		local function dispatch(operation, first, size)
			push.operation, push.first, push.count = OPERATIONS[operation], first, size
			pipeline.pipeline:PushConstants(cmd, STAGES, 0, push, ffi.sizeof(Push))
			cmd:Dispatch(math.ceil(size / GROUP_SIZE), 1, 1)
			cmd:PipelineBarrier(BARRIER)
		end

		dispatch("planes", 0, count)

		if is_touching then
			dispatch("clear", 0, HASH)
			dispatch("link", 0, count)
			dispatch("find", 0, count)
		end

		for _ = 1, settings.every do
			dispatch("move", 0, count)

			for group = 0, groups.edge_groups - 1 do
				dispatch(
					"edges",
					groups.edge_first[group],
					groups.edge_first[group + 1] - groups.edge_first[group]
				)
			end

			for group = 0, groups.bend_groups - 1 do
				dispatch(
					"bends",
					groups.bend_first[group],
					groups.bend_first[group + 1] - groups.bend_first[group]
				)
			end

			if settings.touch then dispatch("touch", 0, count) end

			dispatch("contact", 0, count)
		end

		dispatch("next", 0, 1)
		cmd:End()
		return cmd
	end

	local plain, touching = record(false), settings.touch and record(true)
	local copy = Copies(1)
	copy[0].srcOffset, copy[0].dstOffset, copy[0].size = 0, 0, size * 4
	local upload = begin()
	upload:PipelineBarrier{srcStage = "host", dstStage = "transfer", memoryBarrier = true}
	upload:CopyBuffer(staging, memory, copy, 1)
	upload:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
	upload:End()
	-- where it ends, how fast that is, and nothing else
	local back = begin()
	local results = Copies(2)

	for i, name in ipairs{"x", "speed"} do
		results[i - 1].srcOffset, results[i - 1].dstOffset, results[i - 1].size = starts[name] * 4, starts[name] * 4, count * 16
	end

	back:PipelineBarrier{srcStage = "compute", dstStage = "transfer", memoryBarrier = true}
	back:CopyBuffer(memory, staging, results, 2)
	back:PipelineBarrier{srcStage = "transfer", dstStage = "host", memoryBarrier = true}
	back:End()
	local fence, queue = Fence.New(render.GetDevice()), render.GetQueue()
	local task = tasks.GetActiveTask()
	local at_once = (task or thread_pool_job) and ROUNDS_IN_GAME or ROUNDS

	for from = 0, rounds - 1, at_once do
		local list = {}

		if from == 0 then list[1] = upload end

		for round = from, math.min(from + at_once, rounds) - 1 do
			list[#list + 1] = settings.touch and round % 3 == 0 and touching or plain
		end

		if from + at_once >= rounds then list[#list + 1] = back end

		fence:Reset()
		queue:SubmitMany(list, fence)

		if task then
			while not fence:IsSignaled() do
				tasks.Wait()
			end
		else
			fence:Wait()
		end

		queue:RetireFence(fence)
	end

	do
		local place, speed = starts.x, starts.speed

		for i = 0, count - 1 do
			for k = 0, 2 do
				x[i * 3 + k], v[i * 3 + k] = floats[place + i * 4 + k], floats[speed + i * 4 + k]
			end
		end
	end

	for _, cmd in ipairs{upload, back, plain, touching or nil} do
		cmd:Remove()
	end

	fence:Remove()
	memory:Remove()
	staging:Remove()
end

return cloth_kernel
