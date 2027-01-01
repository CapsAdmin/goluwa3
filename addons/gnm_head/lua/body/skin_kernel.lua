local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local lua_compute = import("goluwa/render/lua_compute.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
-- what fitting.lua looks for on the skin around places, on the gpu for many at once. It has the same loops for when there is none
local skin_kernel = {}
local GROUP_SIZE = 64
-- places that the gpu does without a break, as it also has a game to draw
local AT_ONCE = 4096
local OPERATIONS = {near = 0, weights = 1}
-- the same as Job in the shader, the arrays are addresses
local ARRAYS = {
	"skin",
	"shares",
	"bones",
	"starts",
	"vertices",
	"places",
	"own",
	"own_shares",
	"found",
	"squares",
}
local NUMBERS = {"cell", "crotch", "apart", "bend_reach", "loose_bend_reach"}
local COUNTS = {
	"grid_x",
	"grid_y",
	"grid_z",
	"grid_nx",
	"grid_ny",
	"grid_nz",
	"rings",
	"most_rings",
}
local Job = ffi.typeof(
	"struct { uint64_t " .. table.concat(ARRAYS, ", ") .. "; float " .. table.concat(NUMBERS, ", ") .. "; int32_t " .. table.concat(COUNTS, ", ") .. "; }"
)
local JobPointer = ffi.typeof("$*", Job)
local Push = ffi.typeof("struct { uint32_t low, high; int32_t operation, first, count; }")
local Copies = ffi.typeof("$[?]", vulkan.vk.VkBufferCopy)
local pipelines, buffers = {}, {}

function skin_kernel.IsAvailable()
	return lua_compute.IsAvailable()
end

-- near: how many vertices are found for a place, bones: how many the body has
local function get_pipeline(near, bones)
	local key = near .. " " .. bones

	if pipelines[key] then return pipelines[key] end

	pipelines[key] = EasyPipelineCompute.New{
		Name = "skin_kernel",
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
		CustomDeclarations = [[
			#define OP_NEAR ]] .. OPERATIONS.near .. [[

			#define NEAR ]] .. near .. [[

			#define BONES ]] .. bones .. [[

			#define FAR 1e30

			struct Job {
				uint2 ]] .. table.concat(ARRAYS, ", ") .. [[;
				float ]] .. table.concat(NUMBERS, ", ") .. [[;
				int ]] .. table.concat(COUNTS, ", ") .. [[;
			};
			struct Job_t { Job v; };
			struct Vectors_t { float4 v[]; }; typealias Vectors = Ptr<Vectors_t>;
			struct Floats_t { float v[]; }; typealias Floats = Ptr<Floats_t>;
			struct Words_t { uint v[]; }; typealias Words = Ptr<Words_t>;
			struct Pairs_t { uint2 v[]; }; typealias Pairs = Ptr<Pairs_t>;

			Vectors vectors(uint2 address) { return Vectors(packUint2x32(address)); }
			Floats floats(uint2 address) { return Floats(packUint2x32(address)); }
			Words words(uint2 address) { return Words(packUint2x32(address)); }
			Pairs pairs(uint2 address) { return Pairs(packUint2x32(address)); }

			uint4 unpack_bones(uint packed) {
				return uint4(packed & 0xffu, (packed >> 8) & 0xffu, (packed >> 16) & 0xffu, packed >> 24);
			}

			// see get_other_side of fitting.lua
			float get_other_side(Job job, float4 skin, float below, float z) {
				float apart = z * skin.z < 0.0 ? min(min(abs(z), abs(skin.z)), job.apart) * (1.0 - below) : 0.0;

				if (below > 0.0 && skin.w * z < 0.0) apart = max(apart, job.apart * below * abs(skin.w));

				return apart * apart * 9.0;
			}

			// the cells up to so many away from a place
			void get_range(Job job, int rings, float3 p, out int3 from, out int3 to) {
				int3 cell = int3(floor(p / job.cell)) - int3(job.grid_x, job.grid_y, job.grid_z);
				from = max(cell - rings, int3(0));
				to = min(cell + rings, int3(job.grid_nx, job.grid_ny, job.grid_nz) - 1);
			}
		]],
		Shader = [[
			void main() {
				if (thread_id.x >= uint(compute.count)) return;

				uint i = uint(compute.first) + thread_id.x;
				Job job = Ptr<Job_t>(packUint2x32(uint2(uint(compute.job_low), uint(compute.job_high)))).v;
				Vectors skin = vectors(job.skin);
				Vectors shares = vectors(job.shares);
				Pairs bones = pairs(job.bones);
				Words starts = words(job.starts);
				Words vertices = words(job.vertices);
				float4 place = vectors(job.places).v[i];
				float3 p = place.xyz;
				float below = smoothstep(0.0, 0.03, job.crotch - p.y);
				int3 from;
				int3 to;

				if (compute.operation == OP_NEAR) {
					uint own = words(job.own).v[i];
					// it is none that is looked for
					if (place.w < 0.0) return;

					uint4 own_bones = unpack_bones(own);
					float4 own_shares = vectors(job.own_shares).v[i];
					int found[NEAR];
					float squares[NEAR];
					int kept = 0;

					for (int rings = 1; rings <= job.most_rings; rings++) {
						get_range(job, rings, p, from, to);
						kept = 0;

						for (int x = from.x; x <= to.x; x++) for (int y = from.y; y <= to.y; y++) {
							if (from.z > to.z) break;

							int row = (x * job.grid_ny + y) * job.grid_nz;
							uint last = starts.v[row + to.z + 1];

							for (uint n = starts.v[row + from.z]; n < last; n++) {
								int vertex = int(vertices.v[n]);
								float4 other = skin.v[vertex];
								float3 d = p - other.xyz;
								float squared = dot(d, d);

								if (kept == NEAR && squared > squares[NEAR - 1]) continue;

								uint4 its = unpack_bones(bones.v[vertex].x);
								float4 its_shares = shares.v[vertex];
								float alike = 0.0;

								[unroll] for (int k = 0; k < 4; k++) {
									float share = 0.0;

									[unroll] for (int slot = 0; slot < 4; slot++) {
										if (own_shares[slot] > 0.0 && own_bones[slot] == its[k]) share = own_shares[slot];
									}

									alike += min(its_shares[k], share);
								}

								squared *= 1.0 + 8.0 * (1.0 - alike) * (1.0 - alike);

								if (below > 0.0) squared += get_other_side(job, other, below, p.z);

								int at = kept;

								while (at > 0 && (squares[at - 1] > squared || (squares[at - 1] == squared && found[at - 1] > vertex))) at--;

								if (at < NEAR) {
									kept = min(kept + 1, NEAR);

									for (int k = kept - 1; k > at; k--) {
										found[k] = found[k - 1];
										squares[k] = squares[k - 1];
									}

									found[at] = vertex;
									squares[at] = squared;
								}
							}
						}

						if (kept == NEAR || (kept > 0 && rings >= job.rings)) break;
					}

					Words out_found = words(job.found);
					Floats out_squares = floats(job.squares);

					for (int k = 0; k < NEAR; k++) {
						out_found.v[i * NEAR + k] = k < kept ? uint(found[k]) : 0xffffffffu;
						out_squares.v[i * NEAR + k] = k < kept ? squares[k] : FAR;
					}

					return;
				}

				float closest = FAR;
				int rings = 1;

				for (; rings <= job.rings; rings++) {
					get_range(job, rings, p, from, to);
					closest = FAR;

					for (int x = from.x; x <= to.x; x++) for (int y = from.y; y <= to.y; y++) {
						if (from.z > to.z) break;

						int row = (x * job.grid_ny + y) * job.grid_nz;
						uint last = starts.v[row + to.z + 1];

						for (uint n = starts.v[row + from.z]; n < last; n++) {
							uint vertex = vertices.v[n];
							float4 other = skin.v[vertex];
							float3 d = p - other.xyz;
							float apart = abs(place.w - asfloat(bones.v[vertex].y)) * job.apart;
							closest = min(closest, dot(d, d) + apart * apart + get_other_side(job, other, below, p.z));
						}
					}

					if (closest < float(rings * rings) * job.cell * job.cell) break;
				}

				float reach = job.bend_reach + sqrt(closest) * job.loose_bend_reach;
				float total = 0.0;
				float sums[BONES];

				for (int bone = 0; bone < BONES; bone++) sums[bone] = 0.0;

				for (int x = from.x; x <= to.x; x++) for (int y = from.y; y <= to.y; y++) {
					if (from.z > to.z) break;

					int row = (x * job.grid_ny + y) * job.grid_nz;
					uint last = starts.v[row + to.z + 1];

					for (uint n = starts.v[row + from.z]; n < last; n++) {
						uint vertex = vertices.v[n];
						float4 other = skin.v[vertex];
						float3 d = p - other.xyz;
						float apart = abs(place.w - asfloat(bones.v[vertex].y)) * job.apart;
						float squared = dot(d, d) + apart * apart + get_other_side(job, other, below, p.z);
						float share = exp((closest - squared) / (reach * reach));

						if (share <= 0.01) continue;

						total += share;
						uint4 its = unpack_bones(bones.v[vertex].x);
						float4 its_shares = shares.v[vertex];

						for (int k = 0; k < 4; k++) {
							uint bone = its[k];

							if (its_shares[k] > 0.0) sums[bone] += its_shares[k] * share;
						}
					}
				}

				Floats out_sums = floats(job.squares);

				for (int bone = 0; bone < BONES; bone++) out_sums.v[i * BONES + bone] = total > 0.0 ? sums[bone] / total : 0.0;
			}
		]],
	}
	return pipelines[key]
end

local function get_buffer(name, size, config)
	local held = buffers[name]

	if not held or held.size < size then
		if held then held.buffer:Remove() end

		config.byte_size = math.ceil(size * 1.25 / 65536) * 65536
		config.label = "skin_kernel " .. name
		held = {buffer = render.CreateBuffer(config), size = config.byte_size}
		buffers[name] = held
	end

	return held.buffer
end

-- the skin as the shader has it, which stays the same
local function get_skin(under, grid)
	if grid.for_kernel then return grid.for_kernel end

	local count = under.count
	local skin, shares, bones = ffi.new("float[?]", count * 4),
	ffi.new("float[?]", count * 4),
	ffi.new("uint32_t[?]", count * 2)
	local arms = ffi.cast("float *", bones)

	for i = 0, count - 1 do
		local o = i * 4
		skin[o], skin[o + 1], skin[o + 2], skin[o + 3] = under.places[i * 3], under.places[i * 3 + 1], under.places[i * 3 + 2], under.legs[i]
		local packed = 0

		for k = 0, 3 do
			shares[o + k] = under.bone_shares[o + k]
			packed = packed + under.bones[o + k] * 256 ^ k
		end

		bones[i * 2], arms[i * 2 + 1] = packed, under.arms[i]
	end

	grid.for_kernel = {skin = skin, shares = shares, bones = bones}
	return grid.for_kernel
end

local BARRIER = {srcStage = "compute", dstStage = "compute", memoryBarrier = true}
local STAGES = {"compute"}

-- fill(arrays) writes the places, settings has the numbers of Job, near and bones. Returns where what was found is, until the next time
local function run(operation, under, grid, count, settings, row, fill)
	local skin = get_skin(under, grid)
	local cells = grid.nx * grid.ny * grid.nz + 1
	local is_near = operation == "near"
	-- in words of four bytes
	local sizes = {
		skin = under.count * 4,
		shares = under.count * 4,
		bones = under.count * 2,
		starts = cells,
		vertices = grid.starts[cells - 1],
		places = count * 4,
		own = is_near and count or 0,
		own_shares = is_near and count * 4 or 0,
		found = is_near and count * row or 0,
		squares = count * row,
	}
	local starts, size = {}, math.ceil(ffi.sizeof(Job) / 16) * 4

	for _, name in ipairs(ARRAYS) do
		starts[name] = size
		size = size + math.ceil(math.max(sizes[name], 1) / 4) * 4
	end

	local memory = get_buffer(
		"memory",
		size * 4,
		{
			buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst", "transfer_src"},
			memory_property = {"device_local"},
		}
	)
	local staging = get_buffer(
		"staging",
		size * 4,
		{
			buffer_usage = {"transfer_dst", "transfer_src"},
			memory_property = {"host_visible", "host_coherent", "host_cached"},
		}
	)
	local bytes = staging:Map()
	local floats, integers = ffi.cast("float *", bytes), ffi.cast("uint32_t *", bytes)
	local address = memory:GetDeviceAddress()
	local job = ffi.cast(JobPointer, bytes)

	for _, name in ipairs(ARRAYS) do
		job[0][name] = address + starts[name] * 4
	end

	for _, name in ipairs(NUMBERS) do
		job[0][name] = settings[name]
	end

	job.grid_x, job.grid_y, job.grid_z = grid.x, grid.y, grid.z
	job.grid_nx, job.grid_ny, job.grid_nz = grid.nx, grid.ny, grid.nz
	job.rings, job.most_rings = settings.rings, settings.most_rings or settings.rings

	for name, data in pairs(skin) do
		ffi.copy(floats + starts[name], data, sizes[name] * 4)
	end

	ffi.copy(integers + starts.starts, grid.starts, sizes.starts * 4)
	ffi.copy(integers + starts.vertices, grid.vertices, sizes.vertices * 4)
	fill(floats + starts.places, integers + starts.own, floats + starts.own_shares)
	local pipeline, push = get_pipeline(settings.near, settings.bones), Push()
	push.low, push.high = tonumber(address % 2 ^ 32), tonumber(address / 2 ^ 32)
	push.operation = OPERATIONS[operation]
	local copy = Copies(1)
	copy[0].srcOffset, copy[0].dstOffset, copy[0].size = 0, 0, starts.found * 4
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	cmd:PipelineBarrier{srcStage = "host", dstStage = "transfer", memoryBarrier = true}
	cmd:CopyBuffer(staging, memory, copy, 1)
	cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
	pipeline.pipeline:Bind(cmd, 1)

	for first = 0, count - 1, AT_ONCE do
		push.first, push.count = first, math.min(count - first, AT_ONCE)
		pipeline.pipeline:PushConstants(cmd, STAGES, 0, push, ffi.sizeof(Push))
		cmd:Dispatch(math.ceil(push.count / GROUP_SIZE), 1, 1)
		cmd:PipelineBarrier(BARRIER)
	end

	local back = Copies(1)
	back[0].srcOffset, back[0].dstOffset, back[0].size = starts.found * 4, starts.found * 4, (size - starts.found) * 4
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "transfer", memoryBarrier = true}
	cmd:CopyBuffer(memory, staging, back, 1)
	cmd:PipelineBarrier{srcStage = "transfer", dstStage = "host", memoryBarrier = true}
	cmd:End()
	render.SubmitAndWait(cmd)
	cmd:Remove()
	return ffi.cast("int32_t *", integers + starts.found), floats + starts.squares
end

-- the vertices that are the nearest to each place, the closest first and -1 after the last, and how far away they are, squared. Those of a place that
-- is not the first of its kind in same are not looked for. indices and weights are the four bones of each
function skin_kernel.FindNear(under, grid, positions, same, indices, weights, count, settings)
	return run(
		"near",
		under,
		grid,
		count,
		settings,
		settings.near,
		function(places, own, own_shares)
			for i = 0, count - 1 do
				local o = i * 4
				places[o], places[o + 1], places[o + 2] = positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2]
				places[o + 3] = same[i] == i and 1 or -1
				own[i] = indices[o] + indices[o + 1] * 256 + indices[o + 2] * 65536 + indices[o + 3] * 16777216

				for k = o, o + 3 do
					own_shares[k] = weights[k]
				end
			end
		end
	)
end

-- how much of each bone of the body the skin around places goes with, in rows. places has four numbers for each, the last is how much of it is an arm
function skin_kernel.GetWeights(under, grid, places, count, settings)
	local _, sums = run(
		"weights",
		under,
		grid,
		count,
		settings,
		settings.bones,
		function(to)
			ffi.copy(to, places, count * 16)
		end
	)
	return sums
end

return skin_kernel
