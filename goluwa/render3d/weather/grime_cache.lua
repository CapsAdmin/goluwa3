local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pvars = import("goluwa/cli/pvars.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local scene_rt = import("goluwa/render3d/scene/rt.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local bridge = import("goluwa/render3d/scene/bridge.lua")
local system = import("goluwa/system.lua")
local grime_cache = {}
grime_cache.CAPACITY = 2 ^ 21
grime_cache.MAX_REQUESTS = 131072
grime_cache.LEVELS = 10
local SWEEP = grime_cache.CAPACITY / 128
local DATA_STRIDE = ffi.sizeof(instances.InstanceData) / 4
local DATA_WEATHERING = ffi.offsetof(instances.InstanceData, "weathering") / 4
local GROUP = 64
local MAX_BOXES = 64
pvars.StartGroup("Rendering", "Grime", {store = false, prefix = "grime_"})
grime_cache.enabled = pvars.Setup2{
	key = "grime_cache",
	default = true,
	help = "trace where grime goes (cavity, convex edges, ledges above walls, shelter from the sky) per world cell against the whole ray traced scene, so seams between separate objects collect it; off leaves surfaces without grime placement",
}
local cell = pvars.Setup2{
	key = "grime_cache_cell",
	default = 0.05,
	help = "meters per cell near the camera, every level further out doubles it",
	callback = function(_, is_init)
		if not is_init then grime_cache.Reset() end
	end,
}
local near = pvars.Setup2{
	key = "grime_cache_near",
	default = 6,
	help = "meters from the camera the finest cells reach, every level further out reaches twice as far",
}
grime_cache.debug = pvars.Setup2{
	key = "grime_cache_debug",
	default = false,
	help = "show what the cache holds instead of the surface: red cavity, green ledge, blue shelter, white convex edges, magenta where nothing is cached yet",
}
grime_cache.age = pvars.Setup2{
	key = "grime_age",
	default = -1,
	help = "every object's weathering age at once (0 new to 1 old), for looking at grime; below 0 each object keeps its own",
}
local keep_frames = pvars.Setup2{
	key = "grime_cache_keep_frames",
	default = 600,
	help = "frames a cell nobody looked at stays in the cache",
}
pvars.EndGroup()
grime_cache.block = {
	{"grime_entries", "uint64_t"},
	{"grime_used", "uint64_t"},
	{"grime_requests", "uint64_t"},
	{"grime_cell", "float"},
	{"grime_near", "float"},
	{"grime_frame", "int"},
	{"grime_mask", "int"},
	{"grime_debug", "int"},
	{"grime_age", "float"},
	{"grime_detail_tex", "int"},
	{"grime_slope_tex", "int"},
	{"grime_grain_slope_tex", "int"},
	{"grime_noise_tex", "int"},
}
local state

function grime_cache.Reset()
	if state then
		state.pipeline:Remove()

		for _, buffer in ipairs(state.buffers) do
			buffer:Remove()
		end

		state.box_buffer:Remove()
	end

	state = nil
end

local function create_buffer(size, label)
	return render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
		memory_property = {"device_local"},
		label = label,
	}
end

-- the hash, its check and the cell key are shared by the gbuffer, which looks cells up and claims missing ones, and
-- the fill pass; a cell is a world cell of a level and the axis its surface faces; a slot is the key, the packed value
-- (ready once its lowest bit is set), how far below the cell's centre the ground is (low 16 bits, the lowest of them set
-- while the value is stale) and where the cell is (the rest, half metres, so a change in the scene only refills the
-- cells near it)
local COMMON_GLSL = [[
	#define GRIME_EMPTY 0u
	#define GRIME_TOMB 1u
	#define GRIME_LEVELS ]] .. grime_cache.LEVELS .. [[

	#define GRIME_MAX_REQUESTS ]] .. grime_cache.MAX_REQUESTS .. [[u
	#define GRIME_STALE 48u
	#define GRIME_STRIDE 4u
	layout(buffer_reference, scalar) buffer GrimeEntries { uint e[]; };
	layout(buffer_reference, scalar) buffer GrimeUsed { uint f[]; };
	layout(buffer_reference, scalar) buffer GrimeRequests { uint count; uint pad0; uint pad1; uint pad2; ivec4 r[]; };

	uint grime_mix(uint h) {
		h ^= h >> 16u;
		h *= 0x7feb352du;
		h ^= h >> 15u;
		h *= 0x846ca68bu;
		h ^= h >> 16u;
		return h;
	}

	uint grime_hash(ivec3 c, uint meta, uint seed) {
		return grime_mix(uint(c.x) * 73856093u ^ grime_mix(uint(c.y) * 19349663u ^ grime_mix(uint(c.z) * 83492791u ^ meta * 2654435761u ^ seed)));
	}

	// how far below a cell's centre the ground is, -1 to 8 metres in the low 16 bits; the lowest is the stale flag
	uint grime_pack_drop(float drop) {
		return packUnorm2x16(vec2((drop + 1.0) / 9.0, 0.0)) & 0xFFFEu;
	}

	// where a cell is to within half a metre, 16 bits per axis (32 km across), in the high half of the drop word and a
	// word of its own
	uvec2 grime_pack_place(vec3 p, uint drop) {
		uvec3 q = uvec3(clamp(round(p * 2.0) + 32768.0, 0.0, 65535.0));
		return uvec2(drop | (q.x << 16u), q.y | (q.z << 16u));
	}

	vec3 grime_unpack_place(uint a, uint b) {
		return (vec3(float(a >> 16u), float(b & 0xFFFFu), float(b >> 16u)) - 32768.0) * 0.5;
	}

	float grime_unpack_drop(uint packed) {
		return unpackUnorm2x16(packed).x * 9.0 - 1.0;
	}

	vec3 grime_axis(uint axis) {
		vec3 n = vec3(0.0);
		n[axis >> 1u] = (axis & 1u) == 0u ? 1.0 : -1.0;
		return n;
	}
]]

function grime_cache.GetGLSL(block_name)
	return (
		COMMON_GLSL .. [[
		// the cell holding a surface point at level, looked up and claimed (queued for the fill pass) when missing;
		// the packed value (x) is 0 until it is filled, y is the packed drop to the ground
		uvec2 grime_cache_cell(ivec3 c, uint meta) {
			uint mask = uint($B.grime_mask);
			uint h = grime_hash(c, meta, 0u);
			uint slot = h & mask;
			uint check = grime_mix(h ^ 0x9e3779b9u) | 2u;
			GrimeEntries entries = GrimeEntries($B.grime_entries);

			GrimeUsed used = GrimeUsed($B.grime_used);
			uvec2 pixel = uvec2(gl_FragCoord.xy) + uvec2($B.grime_frame, $B.grime_frame >> 2);
			bool refresh = (pixel.x & 3u) == 0u && (pixel.y & 3u) == 0u;
			int free_slot = -1;
			uint free_found = 0u;
			int stale_slot = -1;
			uint stale_found = 0u;
			uint stale_used = uint($B.grime_frame);

			for (uint i = 0u; i < 16u; i++) {
				uint s = (slot + i) & mask;
				uint found = entries.e[s * GRIME_STRIDE];

				if (found == check) {
					// a rotating sixteenth of the pixels stamps the frame without reading it first, so a cell in view is
					// stamped at least every 16 frames and no lookup waits on the read
					if (refresh) used.f[s] = uint($B.grime_frame);

					uvec2 v = uvec2(entries.e[s * GRIME_STRIDE + 1u], entries.e[s * GRIME_STRIDE + 2u]);

					// a cell near a change in the scene keeps showing its old value while the one pixel that clears the
					// stale flag queues it to be filled again
					if ((v.y & 1u) != 0u && v.x != 0u && (atomicAnd(entries.e[s * GRIME_STRIDE + 2u], ~1u) & 1u) != 0u) {
						GrimeRequests requests = GrimeRequests($B.grime_requests);
						uint index = atomicAdd(requests.count, 1u);

						if (index < GRIME_MAX_REQUESTS) {
							requests.r[index] = ivec4(c, int(s | (meta << 24u)));
						} else {
							atomicOr(entries.e[s * GRIME_STRIDE + 2u], 1u);
						}
					}

					return v;
				}

				if ((found == GRIME_EMPTY || found == GRIME_TOMB) && free_slot < 0) {
					free_slot = int(s);
					free_found = found;
				} else if (found > GRIME_TOMB && used.f[s] < stale_used) {
					stale_slot = int(s);
					stale_found = found;
					stale_used = used.f[s];
				}

				// past an empty slot nothing of this cell can follow; a freed one can still have it further on
				if (found == GRIME_EMPTY) break;
			}

			// a full chain gives up the cell it saw longest ago, so the cache follows the camera instead of waiting for
			// the sweep; a cell in view is stamped at least every 16 frames, so only ones out of view for a while go
			if (free_slot < 0) {
				if (stale_slot < 0 || stale_used + GRIME_STALE > uint($B.grime_frame)) return uvec2(0u);

				free_slot = stale_slot;
				free_found = stale_found;
			}

			uint s = uint(free_slot);
			uint claimed = atomicCompSwap(entries.e[s * GRIME_STRIDE], free_found, check);

			// every pixel that sees a new cell tries to claim it in the same frame; the losers wait for the winner,
			// and one that lost the slot to another cell tries again next frame rather than spreading copies
			if (claimed != free_found) return uvec2(0u);

			entries.e[s * GRIME_STRIDE + 1u] = 0u;
			used.f[s] = uint($B.grime_frame);
			GrimeRequests requests = GrimeRequests($B.grime_requests);
			uint index = atomicAdd(requests.count, 1u);

			if (index < GRIME_MAX_REQUESTS) {
				requests.r[index] = ivec4(c, int(s | (meta << 24u)));
			} else {
				entries.e[s * GRIME_STRIDE] = GRIME_TOMB;
			}

			return uvec2(0u);
		}

		// the cells of one level around a surface point, weighted by scale, added to ground and weight
		vec4 grime_cache_level(vec3 P, vec3 N, uint axis, int level, float scale, inout float ground, inout float weight) {
			float cs = $B.grime_cell * float(1 << level);
			uint meta = uint(level) | (axis << 4u);
			// the cells are pushed around along the surface by noise about their own size, and blended with smooth
			// weights, so the grid reads as ragged patches rather than soft squares
			vec3 q = P / cs;
			vec2 coarse = grime_noise2(q * 0.7 + 3.1);
			vec2 fine = grime_noise2(q * 2.3 + 7.9);
			vec2 last = grime_noise2(vec3(q.xy * 0.7, q.z * 2.3) + 41.7);
			vec3 warp = vec3(coarse, last.x) - 0.5 + (vec3(fine, last.y) - 0.5) * 0.5;
			warp -= N * dot(warp, N);
			vec3 g = (P + warp * cs * 1.6 + N * cs * 0.5) / cs - 0.5;
			ivec3 base = ivec3(floor(g));
			vec3 f = g - vec3(base);
			f = f * f * (3.0 - 2.0 * f);
			// along the axis the surface faces only the layer of cells it lies in: the fill finds the surface along that
			// axis anyway, so blending two layers would only double the cells a view needs
			uint along = axis >> 1u;
			base[along] = int(floor(g[along] + 0.5));
			f[along] = 0.0;
			vec4 sum = vec4(0.0);

			for (int k = 0; k < 4; k++) {
				ivec3 o = ivec3(0);
				o[(along + 1u) % 3u] = k & 1;
				o[(along + 2u) % 3u] = k >> 1;
				vec3 w3 = mix(1.0 - f, f, vec3(o));
				uvec2 v = grime_cache_cell(base + o, meta);

				if (v.x != 0u) {
					float w = w3.x * w3.y * w3.z * scale;
					sum += unpackUnorm4x8(v.x) * w;
					ground += ((float(base.y + o.y) + 0.5) * cs - grime_unpack_drop(v.y)) * w;
					weight += w;
				}
			}

			return sum;
		}

		// cavity (x), convexity (y), how close a ledge is above (z) and how much of the sky is blocked (w) at a surface
		// point, from the cells around it that are filled; ground_y becomes the height of the ground below the point
		// (what it stands on, whatever object that is), and is left alone without the cache
		vec4 grime_cache_sample(vec3 P, vec3 N, vec3 camera, inout float ground_y) {
			if ($B.grime_mask < 0) return vec4(0.0);

			// level 0 reaches grime_near and every level after it twice as far; over the outer half of a level's range
			// (in log2 distance) the next level fades in, so the coarser cells never start at a hard ring
			float level_f = log2(max(distance(P, camera) / $B.grime_near, 1e-6)) + 1.0;
			int level = clamp(int(floor(level_f)), 0, GRIME_LEVELS - 1);
			float blend = level < GRIME_LEVELS - 1 ? smoothstep(0.5, 1.0, level_f - float(level)) : 0.0;
			vec3 a = abs(N);
			uint axis = a.x > a.y && a.x > a.z ? (N.x > 0.0 ? 0u : 1u) : a.y > a.z ? (N.y > 0.0 ? 2u : 3u) : (N.z > 0.0 ? 4u : 5u);
			vec4 sum = vec4(0.0);
			float ground = 0.0;
			float weight = 0.0;

			if (blend < 1.0) sum += grime_cache_level(P, N, axis, level, 1.0 - blend, ground, weight);

			if (blend > 0.0) sum += grime_cache_level(P, N, axis, level + 1, blend, ground, weight);

			// until a cell is filled nothing knows where the ground is, so nothing grows from it
			ground_y = weight > 0.001 ? ground / weight : -1e9;
			return weight > 0.001 ? sum / weight : vec4(0.0);
		}
	]]
	):gsub("%$B", block_name)
end

local RAYS = 10
local LEDGE_RAYS = 5
local SKY_RAYS = 8

local function vec3_list(list)
	local out = {}

	for i, v in ipairs(list) do
		out[i] = ("vec3(%.8f, %.8f, %.8f)"):format(v[1], v[2], v[3])
	end

	return table.concat(out, ", ")
end

local function hemisphere(count, up_axis)
	local out = {}

	for i = 0, count - 1 do
		local u = (i + 0.5) / count
		local r, phi = math.sqrt(u), i * 2.39996323
		local a, b, c = r * math.cos(phi), r * math.sin(phi), math.sqrt(1 - u)
		out[#out + 1] = up_axis == "y" and {a, c, b} or {a, b, c}
	end

	return out
end

local ledge = {{0, 1, 0}}

for i = 0, LEDGE_RAYS - 2 do
	local angle = i / (LEDGE_RAYS - 1) * math.pi * 2
	local x, z = math.cos(angle) * 0.2, math.sin(angle) * 0.2
	local l = math.sqrt(x * x + 1 + z * z)
	ledge[#ledge + 1] = {x / l, 1 / l, z / l}
end

local function build_pipeline()
	return EasyPipelineCompute.New{
		Name = "grime_cache_fill",
		DescriptorSetCount = math.max(render.GetSwapchainImageCount() or 1, 1) + 1,
		LocalSize = {x = GROUP, y = 1, z = 1},
		DescriptorSets = {
			{type = "acceleration_structure_khr", binding_index = 0, stageFlags = "compute"},
		},
		Block = {
			{"entries", "uint64_t"},
			{"used", "uint64_t"},
			{"requests", "uint64_t"},
			{"clear", "uint64_t"},
			{"data", "uint64_t"},
			{"cell", "float"},
			{"frame", "int"},
			{"keep", "int"},
			{"sweep", "int"},
			{"age", "float"},
			{"boxes", "uint64_t"},
			{"box_count", "int"},
		},
		Write = function(self, block)
			for key, value in pairs(state.params) do
				block[key] = value
			end

			return block
		end,
		CustomDeclarations = [[
			#extension GL_EXT_ray_query : require
			layout(set = 0, binding = 0) uniform accelerationStructureEXT grime_tlas;
		]],
		Shader = COMMON_GLSL .. [[
			#define MASK ]] .. string.format("0x%02Xu", instances.MASK_GI_SOLID) .. [[

			#define CAPACITY ]] .. grime_cache.CAPACITY .. [[u
			layout(buffer_reference, scalar) readonly buffer GrimeInstanceData { float f[]; };
			layout(buffer_reference, scalar) readonly buffer GrimeBoxes { vec3 b[]; };
			#define SWEEP ]] .. SWEEP .. [[u
			const vec3 CAVITY[]] .. RAYS .. [[] = vec3[]] .. RAYS .. [[](]] .. vec3_list(hemisphere(RAYS, "z")) .. [[);
			const vec3 LEDGE[]] .. LEDGE_RAYS .. [[] = vec3[]] .. LEDGE_RAYS .. [[](]] .. vec3_list(ledge) .. [[);
			const vec3 SKY[]] .. SKY_RAYS .. [[] = vec3[]] .. SKY_RAYS .. [[](]] .. vec3_list(hemisphere(SKY_RAYS, "y")) .. [[);

			float hit_age;

			// distance to the first hit within reach, or reach; hit_age is how long what it hit has stood there (its
			// weathering age), so grime only gathers against things that have been in place a while
			float trace(vec3 origin, vec3 dir, float reach) {
				rayQueryEXT query;
				rayQueryInitializeEXT(query, grime_tlas, gl_RayFlagsOpaqueEXT, MASK, origin, 0.0, dir, reach);

				while (rayQueryProceedEXT(query)) {}

				if (rayQueryGetIntersectionTypeEXT(query, true) == gl_RayQueryCommittedIntersectionNoneEXT) {
					hit_age = 0.0;
					return reach;
				}

				uint id = uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, true));
				hit_age = compute.age >= 0.0 ? min(compute.age, 1.0) : clamp(GrimeInstanceData(compute.data).f[id * ]] .. DATA_STRIDE .. [[u + ]] .. DATA_WEATHERING .. [[u], 0.0, 1.0);
				return rayQueryGetIntersectionTEXT(query, true);
			}

			void main() {
				uint id = gl_GlobalInvocationID.x;

				// a slice of the table per frame: cells nobody looked at for a while make room
				if (id < SWEEP) {
					uint s = (uint(compute.sweep) + id) % CAPACITY;
					uint key = GrimeEntries(compute.entries).e[s * GRIME_STRIDE];

					if (key > GRIME_TOMB && uint(compute.frame) - GrimeUsed(compute.used).f[s] > uint(compute.keep)) {
						GrimeEntries(compute.entries).e[s * GRIME_STRIDE] = GRIME_TOMB;
						GrimeEntries(compute.entries).e[s * GRIME_STRIDE + 1u] = 0u;
					}
				}

				// after the scene changed in places, every cell within reach of a ray of a changed box (8 m, the sky rays)
				// is marked stale, so the rest of the cache stays; a stale cell keeps its value until it is seen and filled
				// again, or the surface would lose its grime for the frames in between
				if (compute.box_count > 0 && id < CAPACITY) {
					uint key = GrimeEntries(compute.entries).e[id * GRIME_STRIDE];

					if (key > GRIME_TOMB) {
						vec3 p = grime_unpack_place(GrimeEntries(compute.entries).e[id * GRIME_STRIDE + 2u], GrimeEntries(compute.entries).e[id * GRIME_STRIDE + 3u]);
						GrimeBoxes boxes = GrimeBoxes(compute.boxes);

						for (int k = 0; k < compute.box_count; k++) {
							if (all(greaterThan(p, boxes.b[k * 2] - 9.0)) && all(lessThan(p, boxes.b[k * 2 + 1] + 9.0))) {
								GrimeEntries(compute.entries).e[id * GRIME_STRIDE + 2u] |= 1u;
								break;
							}
						}
					}
				}

				if (id == 0u) GrimeRequests(compute.clear).count = 0u;

				GrimeRequests requests = GrimeRequests(compute.requests);

				if (id >= min(requests.count, GRIME_MAX_REQUESTS)) return;

				ivec4 request = requests.r[id];
				uint slot = uint(request.w) & 0xFFFFFFu;
				uint meta = uint(request.w) >> 24u;
				uint level = meta & 15u;
				vec3 n = grime_axis(meta >> 4u);
				float cs = compute.cell * float(1u << level);
				vec3 center = (vec3(request.xyz) + 0.5) * cs;
				// the surface the cell is about lies somewhere across it along its axis; the rays start just off it
				float found = trace(center + n * cs, -n, cs * 2.0);
				float eps = max(cs * 0.1, 0.004);
				vec3 origin = found < cs * 2.0 ? center + n * (cs - found + eps) : center;
				vec3 axis = abs(n.x) > 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
				vec3 t1 = normalize(cross(n, axis));
				vec3 t2 = cross(n, t1);
				// enclosed within a hand's width and within half a meter, so both a joint and a corner of a room count
				float near_occlusion = 0.0;
				float far_occlusion = 0.0;

				for (int k = 0; k < ]] .. RAYS .. [[; k++) {
					float t = trace(origin, t1 * CAVITY[k].x + t2 * CAVITY[k].y + n * CAVITY[k].z, 0.35);
					near_occlusion += (1.0 - min(t, 0.12) / 0.12) * hit_age;
					far_occlusion += (1.0 - t / 0.35) * hit_age;
				}

				float cavity = min(max(near_occlusion, far_occlusion) / float(]] .. RAYS .. [[) * 2.0, 1.0);
				float ledge = 0.0;

				for (int k = 0; k < ]] .. LEDGE_RAYS .. [[; k++) {
					vec3 dir = normalize(LEDGE[k] - n * dot(LEDGE[k], n) + n * 0.15);
					ledge = max(ledge, (1.0 - trace(origin, dir, 3.0) / 3.0) * hit_age);
				}

				float open = 0.0;
				float counted = 0.0;

				for (int k = 0; k < ]] .. SKY_RAYS .. [[; k++) {
					if (dot(SKY[k], n) > 0.0) {
						counted += 1.0;
						open += trace(origin, SKY[k], 8.0) >= 8.0 ? 1.0 : 0.0;
					}
				}

				float shelter = counted > 0.0 ? 1.0 - open / counted : 1.0;
				// a convex edge: beside the point, along the surface, the surface falls away under where it would continue
				float convex = 0.0;

				if (found < cs * 2.0) {
					float d = cs * 1.5;
					float misses = 0.0;

					for (int k = 0; k < 8; k++) {
						float angle = float(k) * 0.7853982;
						vec3 beside = origin + n * d + (t1 * cos(angle) + t2 * sin(angle)) * d;
						misses += trace(beside, -n, d * 2.0) >= d * 2.0 ? 1.0 : 0.0;
					}

					convex = clamp(misses / 8.0 * 2.5, 0.0, 1.0);
				}

				// the ground is the first thing straight down from the surface that also reaches 30 cm out in front of it: the
				// floor at the foot of a wall or a balcony slab, what an object stands on, the surface itself for a floor, but
				// not a narrow sill or trim, which the second ray falls past
				vec3 out_front = vec3(n.x, 0.0, n.z) * 0.3;
				float ground_y = origin.y - max(trace(origin, vec3(0.0, -1.0, 0.0), 7.0), trace(origin + out_front, vec3(0.0, -1.0, 0.0), 7.0));
				uvec2 place = grime_pack_place(center, grime_pack_drop(center.y - ground_y));
				GrimeEntries(compute.entries).e[slot * GRIME_STRIDE + 2u] = place.x;
				GrimeEntries(compute.entries).e[slot * GRIME_STRIDE + 3u] = place.y;
				// the lowest bit marks a filled value, 0 is a cell still waiting
				GrimeEntries(compute.entries).e[slot * GRIME_STRIDE + 1u] = packUnorm4x8(vec4(cavity, convex, ledge, shelter)) | 1u;
			}
		]],
	}
end

local function get_state()
	if state then return state end

	local entries = create_buffer(grime_cache.CAPACITY * 16, "grime_cache_entries")
	local used = create_buffer(grime_cache.CAPACITY * 4, "grime_cache_used")
	local requests = {
		create_buffer(16 + grime_cache.MAX_REQUESTS * 16, "grime_cache_requests_a"),
		create_buffer(16 + grime_cache.MAX_REQUESTS * 16, "grime_cache_requests_b"),
	}

	render.ExecuteCommand(function(cmd)
		for _, buffer in ipairs{entries, used, requests[1], requests[2]} do
			cmd:FillBuffer(buffer, 0, buffer.size, 0)
		end
	end)

	state = {
		buffers = {entries, used, requests[1], requests[2]},
		entries = entries:GetDeviceAddress(),
		used = used:GetDeviceAddress(),
		requests = {requests[1]:GetDeviceAddress(), requests[2]:GetDeviceAddress()},
		pipeline = build_pipeline(),
		dirty_queue = bridge.CreateDirtyQueue(true),
		params = {},
		pending_boxes = {},
		box_buffer = render.CreateBuffer{
			byte_size = MAX_BOXES * 24,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "grime_cache_boxes",
		},
		sweep = 0,
		frame = 1,
	}
	return state
end

local function available()
	return grime_cache.enabled:Get() and render.GetDevice().ray_query_supported
end

-- runs before the gbuffer: fills the cells the last frame asked for and empties the queue this frame's gbuffer writes
function grime_cache.Update(cmd)
	if not available() then return end

	local tlas = scene_rt.GetTLAS(cmd)

	if not tlas then return end

	local s = get_state()
	-- what a cell holds depends on everything static around it and how long it has stood there, so once the static
	-- scene or an age changed and has been still for a moment, the cells near what changed are marked stale, or all of
	-- them when the whole scene or an age changed
	local all, boxes = bridge.ConsumeDirty(s.dirty_queue)

	if
		all or
		s.weathering_serial ~= instances.weathering_serial or
		s.age ~= grime_cache.age:Get()
	then
		s.weathering_serial = instances.weathering_serial
		s.age = grime_cache.age:Get()
		s.wipe = true
		s.changed = system.GetElapsedTime()
	end

	if boxes[1] then
		for _, box in ipairs(boxes) do
			if #s.pending_boxes >= MAX_BOXES then
				s.wipe = true

				break
			end

			s.pending_boxes[#s.pending_boxes + 1] = box
		end

		s.changed = system.GetElapsedTime()
	end

	local box_count = 0

	if s.changed and system.GetElapsedTime() - s.changed > 0.5 then
		s.changed = nil
		local out = ffi.cast("float *", s.box_buffer:Map())

		if s.wipe then
			out[0], out[1], out[2], out[3], out[4], out[5] = -1e30, -1e30, -1e30, 1e30, 1e30, 1e30
			box_count = 1
		else
			for i, box in ipairs(s.pending_boxes) do
				for k = 1, 6 do
					out[(i - 1) * 6 + k - 1] = box[k]
				end
			end

			box_count = #s.pending_boxes
		end

		s.wipe = false
		table.clear(s.pending_boxes)
	end

	s.frame = s.frame + 1
	local params = s.params
	params.entries, params.used = s.entries, s.used
	params.requests = s.requests[(s.frame - 1) % 2 + 1]
	params.clear = s.requests[s.frame % 2 + 1]
	params.data = instances.GetDataTable():GetAddress()
	params.cell = cell:Get()
	params.frame = s.frame
	params.keep = keep_frames:Get()
	params.sweep = s.sweep
	params.age = s.age
	params.boxes = s.box_buffer:GetDeviceAddress()
	params.box_count = box_count
	s.sweep = (s.sweep + SWEEP) % grime_cache.CAPACITY
	local slot = (
			(
				render.GetCurrentFrame() or
				1
			) - 1
		) % math.max(render.GetSwapchainImageCount() or 1, 1) + 1
	s.pipeline:UpdateDescriptorSet("acceleration_structure_khr", slot, 0, 0, tlas)
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	gpu_timing.BeginScope(cmd, "grime_cache", "lighting")
	s.pipeline:Dispatch(
		cmd,
		math.max(grime_cache.MAX_REQUESTS, SWEEP, box_count > 0 and grime_cache.CAPACITY or 0) / GROUP,
		1,
		1,
		slot
	)
	gpu_timing.EndScope(cmd, "grime_cache")
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	s.ready = true
end

function grime_cache.WriteBlock(block)
	local s = state
	block.grime_age = grime_cache.age:Get()

	if not (s and s.ready and available()) then
		block.grime_mask = -1
		return block
	end

	block.grime_entries = s.entries
	block.grime_used = s.used
	block.grime_requests = s.requests[s.frame % 2 + 1]
	block.grime_cell = cell:Get()
	block.grime_near = near:Get()
	block.grime_frame = s.frame
	block.grime_mask = grime_cache.CAPACITY - 1
	block.grime_debug = grime_cache.debug:Get() and 1 or 0
	return block
end

return grime_cache
