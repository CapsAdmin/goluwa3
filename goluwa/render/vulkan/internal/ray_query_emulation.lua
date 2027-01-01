local ray_query_emulation = {}
ray_query_emulation.BLAS_HEADER_BYTES = 192
ray_query_emulation.NODE_BYTES = 56
ray_query_emulation.TLAS_HEADER_BYTES = 32
ray_query_emulation.INSTANCE_BYTES = 136
-- the builder keeps trees within these depths, so the stack of a ray always has room
ray_query_emulation.BLAS_LEVELS = 28
ray_query_emulation.TLAS_LEVELS = 20
ray_query_emulation.BUILD_LANES = 256
ray_query_emulation.INDEX_UINT16 = 0
ray_query_emulation.INDEX_UINT32 = 1
ray_query_emulation.INDEX_NONE = 2
local BUILD_SCRATCH_WORDS = 15

local function get_nodes_size(count)
	return math.max(count - 1, 1) * ray_query_emulation.NODE_BYTES
end

function ray_query_emulation.GetTLASLayout(capacity)
	local node_offset = ray_query_emulation.TLAS_HEADER_BYTES + capacity * ray_query_emulation.INSTANCE_BYTES
	return node_offset, node_offset + get_nodes_size(capacity)
end

function ray_query_emulation.GetBLASSize(triangle_count)
	return ray_query_emulation.BLAS_HEADER_BYTES + get_nodes_size(triangle_count)
end

function ray_query_emulation.GetBuildScratchSize(count)
	return math.max(count, 1) * BUILD_SCRATCH_WORDS * 4
end

ray_query_emulation.TRIANGLE_GLSL = [[
	struct rq_vec3_ref_t { float3 v; }; typealias rq_vec3_ref = Ptr<rq_vec3_ref_t>;
	struct rq_uint_ref_t { uint v; }; typealias rq_uint_ref = Ptr<rq_uint_ref_t>;

	uint rq_index(uint64_t indices, uint kind, uint i) {
		if (kind == 2u) return i;

		if (kind == 1u) return rq_uint_ref(indices + uint64_t(i) * 4ul).v;

		uint64_t address = indices + uint64_t(i) * 2ul;
		uint word = rq_uint_ref(address & ~3ull).v;
		return (address & 2ul) != 0ul ? word >> 16u : word & 0xFFFFu;
	}

	void rq_triangle_vertices(uint64_t vertices, uint64_t indices, uint stride, uint kind, uint primitive, out float3 v0, out float3 v1, out float3 v2) {
		uint first = primitive * 3u;
		v0 = rq_vec3_ref(vertices + uint64_t(rq_index(indices, kind, first)) * uint64_t(stride)).v;
		v1 = rq_vec3_ref(vertices + uint64_t(rq_index(indices, kind, first + 1u)) * uint64_t(stride)).v;
		v2 = rq_vec3_ref(vertices + uint64_t(rq_index(indices, kind, first + 2u)) * uint64_t(stride)).v;
	}
]]
ray_query_emulation.STRUCTS_GLSL = [[
	struct rq_instance {
		float m[12];
		uint custom_and_mask;
		uint flags;
		uint64_t blas;
		float inverse[12];
		float3 box_min;
		float3 box_max;
	};

	struct rq_blas_ref_t {
		uint64_t vertices;
		uint64_t indices;
		uint stride;
		uint index_kind;
		uint triangle_count;
		uint level_count;
		float box[6];
		uint root;
		uint pad;
		uint levels[32];
		uint nodes[];
	}; typealias rq_blas_ref = Ptr<rq_blas_ref_t>;

	// a node has the boxes of its two children, min and max of each, and then what they are: a node, or a triangle or
	// instance with the top bit set
	static const uint RQ_NODE_WORDS = 14u;
	static const uint RQ_LEAF = 0x80000000u;
	static const uint RQ_NONE = 0xFFFFFFFFu;
	struct rq_words_ref_t { uint v[]; }; typealias rq_words_ref = Ptr<rq_words_ref_t>;
]]
-- builds a tree in one workgroup by parallel locally-ordered clustering, the merging of H-PLOC (Benthin et al. 2024): what
-- is in the tree is sorted along a morton curve, then neighbours on it that are each other's best match by the surface of
-- the box around both are merged until one is left. The nodes of a merging round only have nodes of earlier ones as
-- children, so a refit goes through the rounds in order. The shader has rq_get_leaf(i, lo, hi), which returns the index
-- of the triangle or instance
ray_query_emulation.BUILD_GLSL = [[
	#define RQ_LANES ]] .. ray_query_emulation.BUILD_LANES .. [[u
	#define RQ_CLUSTER_WORDS 7u
	groupshared uint rq_counts[16 * ]] .. ray_query_emulation.BUILD_LANES .. [[];
	groupshared uint2 rq_sums[]] .. ray_query_emulation.BUILD_LANES .. [[];
	groupshared float3 rq_lows[]] .. ray_query_emulation.BUILD_LANES .. [[];
	groupshared float3 rq_highs[]] .. ray_query_emulation.BUILD_LANES .. [[];

	void rq_sync() {
		DeviceMemoryBarrier();
		GroupMemoryBarrierWithGroupSync();
	}

	// rq_sums of all lanes before this one, rq_sums of the last lane includes its own afterwards
	uint2 rq_scan_sums(uint lane) {
		uint2 own = rq_sums[lane];
		GroupMemoryBarrierWithGroupSync();

		for (uint stride = 1u; stride < RQ_LANES; stride <<= 1u) {
			uint2 add = lane >= stride ? rq_sums[lane - stride] : uint2(0u);
			GroupMemoryBarrierWithGroupSync();
			rq_sums[lane] += add;
			GroupMemoryBarrierWithGroupSync();
		}

		return rq_sums[lane] - own;
	}

	uint rq_spread_bits(uint x) {
		x = (x | (x << 16u)) & 0x030000FFu;
		x = (x | (x << 8u)) & 0x0300F00Fu;
		x = (x | (x << 4u)) & 0x030C30C3u;
		return (x | (x << 2u)) & 0x09249249u;
	}

	void rq_store_box(rq_words_ref words, uint at, float3 lo, float3 hi) {
		words.v[at] = asuint(lo.x);
		words.v[at + 1u] = asuint(lo.y);
		words.v[at + 2u] = asuint(lo.z);
		words.v[at + 3u] = asuint(hi.x);
		words.v[at + 4u] = asuint(hi.y);
		words.v[at + 5u] = asuint(hi.z);
	}

	void rq_load_box(rq_words_ref words, uint at, out float3 lo, out float3 hi) {
		lo = asfloat(uint3(words.v[at], words.v[at + 1u], words.v[at + 2u]));
		hi = asfloat(uint3(words.v[at + 3u], words.v[at + 4u], words.v[at + 5u]));
	}

	// the node count is max(count - 1, 1) and the last node is the root. levels gets the end of the nodes of every round
	uint rq_build_tree(uint lane, uint count, uint max_levels, rq_words_ref nodes, rq_words_ref scratch, rq_words_ref levels, bool store_levels) {
		float3 lo, hi;

		if (count < 2u) {
			if (lane == 0u) {
				uint leaf = RQ_NONE;
				lo = float3(1e30);
				hi = float3(-1e30);

				if (count == 1u) leaf = rq_get_leaf(0u, lo, hi) | RQ_LEAF;

				rq_store_box(nodes, 0u, lo, hi);
				rq_store_box(nodes, 6u, float3(1e30), float3(-1e30));
				nodes.v[12] = leaf;
				nodes.v[13] = RQ_NONE;

				if (store_levels) levels.v[0] = 1u;
			}

			rq_sync();
			return 1u;
		}

		uint chunk = (count + RQ_LANES - 1u) / RQ_LANES;
		uint begin = min(count, lane * chunk);
		uint end = min(count, begin + chunk);
		float3 low = float3(1e30);
		float3 high = float3(-1e30);

		for (uint i = begin; i < end; i++) {
			rq_get_leaf(i, lo, hi);

			if (lo.x <= hi.x) {
				float3 center = (lo + hi) * 0.5;
				low = min(low, center);
				high = max(high, center);
			}
		}

		rq_lows[lane] = low;
		rq_highs[lane] = high;
		GroupMemoryBarrierWithGroupSync();

		for (uint i = 0u; i < RQ_LANES; i++) {
			low = min(low, rq_lows[i]);
			high = max(high, rq_highs[i]);
		}

		uint from = count * RQ_CLUSTER_WORDS;
		uint to = from + count * 2u;
		float3 scale = 1024.0 / max(high - low, float3(1e-20));

		for (uint i = begin; i < end; i++) {
			rq_get_leaf(i, lo, hi);
			uint key = 0x3FFFFFFFu;

			if (lo.x <= hi.x) {
				uint3 cell = uint3(clamp(((lo + hi) * 0.5 - low) * scale, float3(0.0), float3(1023.0)));
				key = rq_spread_bits(cell.x) | (rq_spread_bits(cell.y) << 1u) | (rq_spread_bits(cell.z) << 2u);
			}

			scratch.v[from + i] = key;
			scratch.v[from + count + i] = i;
		}

		// a stable radix sort of 4 bits at a time, every lane has a run of its own
		for (uint shift = 0u; shift < 32u; shift += 4u) {
			uint digits[16];

			for (uint d = 0u; d < 16u; d++) digits[d] = 0u;

			rq_sync();

			for (uint i = begin; i < end; i++) digits[(scratch.v[from + i] >> shift) & 15u]++;

			for (uint d = 0u; d < 16u; d++) rq_counts[d * RQ_LANES + lane] = digits[d];

			GroupMemoryBarrierWithGroupSync();
			uint sum = 0u;

			for (uint k = 0u; k < 16u; k++) sum += rq_counts[lane * 16u + k];

			rq_sums[lane] = uint2(sum, 0u);
			uint offset = rq_scan_sums(lane).x;

			for (uint k = 0u; k < 16u; k++) {
				uint amount = rq_counts[lane * 16u + k];
				rq_counts[lane * 16u + k] = offset;
				offset += amount;
			}

			GroupMemoryBarrierWithGroupSync();

			for (uint d = 0u; d < 16u; d++) digits[d] = rq_counts[d * RQ_LANES + lane];

			for (uint i = begin; i < end; i++) {
				uint key = scratch.v[from + i];
				uint slot = digits[(key >> shift) & 15u]++;
				scratch.v[to + slot] = key;
				scratch.v[to + count + slot] = scratch.v[from + count + i];
			}

			uint swap = from;
			from = to;
			to = swap;
		}

		rq_sync();

		for (uint i = begin; i < end; i++) {
			uint index = rq_get_leaf(scratch.v[from + count + i], lo, hi);
			scratch.v[i * RQ_CLUSTER_WORDS] = index | RQ_LEAF;
			rq_store_box(scratch, i * RQ_CLUSTER_WORDS + 1u, lo, hi);
		}

		rq_sync();
		from = 0u;
		to = count * RQ_CLUSTER_WORDS;
		uint matches = to * 2u;
		uint node_count = 0u;
		uint level = 0u;
		uint n = count;

		while (n > 1u && level < max_levels) {
			// pairs everything once merging best matches could take more rounds than there are levels left
			bool pair = n > (1u << (max_levels - level - 1u));
			chunk = (n + RQ_LANES - 1u) / RQ_LANES;
			begin = min(n, lane * chunk);
			end = min(n, begin + chunk);

			for (uint i = begin; i < end; i++) {
				uint match = (i ^ 1u) < n ? i ^ 1u : i;

				if (!pair) {
					rq_load_box(scratch, from + i * RQ_CLUSTER_WORDS + 1u, lo, hi);
					float best = 3.402823e38;
					uint best_order = RQ_NONE;
					uint last = min(n - 1u, i + 8u);

					for (uint j = i > 8u ? i - 8u : 0u; j <= last; j++) {
						if (j == i) continue;

						float3 other_lo, other_hi;
						rq_load_box(scratch, from + j * RQ_CLUSTER_WORDS + 1u, other_lo, other_hi);
						float3 extent = max(max(hi, other_hi) - min(lo, other_lo), float3(0.0));
						float area = extent.x * extent.y + extent.y * extent.z + extent.z * extent.x;
						// the same for both of a pair and different for all others of either, so even among equal boxes, as in
						// a grid, many are each other's best
						uint order = i ^ j;

						if (area < best || (area == best && order < best_order)) {
							best = area;
							best_order = order;
							match = j;
						}
					}
				}

				scratch.v[matches + i] = match;
			}

			rq_sync();
			uint2 amount = uint2(0u);

			for (uint i = begin; i < end; i++) {
				uint match = scratch.v[matches + i];
				bool merged = match != i && scratch.v[matches + match] == i;

				if (!merged || i < match) amount.x++;

				if (merged && i < match) amount.y++;
			}

			rq_sums[lane] = amount;
			uint2 offset = rq_scan_sums(lane);

			for (uint i = begin; i < end; i++) {
				uint match = scratch.v[matches + i];
				bool merged = match != i && scratch.v[matches + match] == i;

				if (merged && i > match) continue;

				uint source = from + i * RQ_CLUSTER_WORDS;
				uint target = to + offset.x * RQ_CLUSTER_WORDS;
				uint reference = scratch.v[source];
				rq_load_box(scratch, source + 1u, lo, hi);
				offset.x++;

				if (merged) {
					uint other = from + match * RQ_CLUSTER_WORDS;
					float3 other_lo, other_hi;
					rq_load_box(scratch, other + 1u, other_lo, other_hi);
					uint node = node_count + offset.y;
					uint at = node * RQ_NODE_WORDS;
					rq_store_box(nodes, at, lo, hi);
					rq_store_box(nodes, at + 6u, other_lo, other_hi);
					nodes.v[at + 12u] = reference;
					nodes.v[at + 13u] = scratch.v[other];
					reference = node;
					lo = min(lo, other_lo);
					hi = max(hi, other_hi);
					offset.y++;
				}

				scratch.v[target] = reference;
				rq_store_box(scratch, target + 1u, lo, hi);
			}

			rq_sync();
			uint2 total = rq_sums[RQ_LANES - 1u];
			n = total.x;
			node_count += total.y;

			if (store_levels && lane == 0u) levels.v[level] = node_count;

			level++;
			uint swap = from;
			from = to;
			to = swap;
			GroupMemoryBarrierWithGroupSync();
		}

		return level;
	}
]]
ray_query_emulation.PRELUDE = [[
]] .. ray_query_emulation.STRUCTS_GLSL .. [[

static const uint rq_flags_None = 0u;
static const uint rq_flags_Opaque = 1u;
static const uint rq_flags_NoOpaque = 2u;
static const uint rq_flags_TerminateOnFirstHit = 4u;
static const uint rq_flags_SkipClosestHitShader = 8u;
static const uint rq_flags_CullBackFacingTriangles = 16u;
static const uint rq_flags_CullFrontFacingTriangles = 32u;
static const uint rq_flags_CullOpaque = 64u;
static const uint rq_flags_CullNoOpaque = 128u;
static const uint rq_flags_SkipTriangles = 256u;
static const uint rq_flags_SkipAABB = 512u;
static const uint rq_flags_ForceOpacityMicromap2State = 1024u;
static const uint rq_CommittedIntersectionNone = 0u;
static const uint rq_CommittedIntersectionTriangle = 1u;
static const uint rq_CommittedIntersectionGenerated = 2u;
static const uint rq_CandidateIntersectionTriangle = 0u;
static const uint rq_CandidateIntersectionAABB = 1u;
static const uint RQ_STACK_SIZE = ]] .. ray_query_emulation.BLAS_LEVELS + ray_query_emulation.TLAS_LEVELS .. [[u;
static const uint RQ_INSTANCE_FACING_CULL_DISABLE = 1u;
static const uint RQ_INSTANCE_FLIP_FACING = 2u;
static const uint RQ_INSTANCE_FORCE_OPAQUE = 4u;
static const uint RQ_INSTANCE_FORCE_NO_OPAQUE = 8u;

struct rq_tlas_ref_t {
	uint64_t self;
	uint count;
	uint live;
	uint root;
	uint node_offset;
	uint2 pad;
	rq_instance instances[];
}; typealias rq_tlas_ref = Ptr<rq_tlas_ref_t>;

]] .. ray_query_emulation.TRIANGLE_GLSL .. [[

bool rq_slab(float3 lo, float3 hi, float3 origin, float3 inverse_direction, float tmin, float t_far, out float near) {
	float3 t0 = (lo - origin) * inverse_direction;
	float3 t1 = (hi - origin) * inverse_direction;
	float3 near3 = min(t0, t1);
	float3 far3 = max(t0, t1);
	near = max(max(near3.x, near3.y), max(near3.z, tmin));
	float far = min(min(far3.x, far3.y), min(far3.z, t_far));
	// conservative so rays along a box face or edge are not lost to rounding
	return near <= far * 1.0000004 + 1e-7;
}

float3 rq_inverse_direction(float3 d) {
	return 1.0 / select((abs(d) < float3(1e-30)), select((d < float3(0.0)), float3(-1e-30), float3(1e-30)), d);
}

struct rq_query {
	uint64_t tlas;
	uint flags;
	uint cull_mask;
	float3 origin;
	float3 direction;
	float tmin;
	float tmax;
	uint64_t tlas_nodes;
	uint64_t blas;
	// what is left to visit, first of the scene and above blas_stack of the mesh the ray is in
	uint stack[]] .. ray_query_emulation.BLAS_LEVELS + ray_query_emulation.TLAS_LEVELS .. [[];
	uint stack_count;
	uint blas_stack;
	uint node;
	uint instance;
	bool in_instance;
	uint instance_flags;
	float3 object_origin;
	float3 object_direction;
	float3 inverse_direction;
	float3 world_inverse_direction;
	uint3 axes;
	float3 shear;
	bool done;
	bool committed;
	float committed_t;
	float2 committed_barycentrics;
	uint committed_instance;
	uint committed_primitive;
	bool committed_front;
	float candidate_t;
	float2 candidate_barycentrics;
	uint candidate_instance;
	uint candidate_primitive;
	bool candidate_front;
};

void rq_Initialize(inout rq_query q, uint64_t tlas, uint flags, uint cull_mask, float3 origin, float tmin, float3 direction, float tmax) {
	q.tlas = tlas;
	q.flags = flags;
	q.cull_mask = cull_mask & 0xFFu;
	q.origin = origin;
	q.direction = direction;
	q.tmin = tmin;
	q.tmax = tmax;
	rq_tlas_ref scene = rq_tlas_ref(tlas);
	q.tlas_nodes = tlas + uint64_t(scene.node_offset);
	q.blas = 0ull;
	q.stack_count = 0u;
	q.blas_stack = 0u;
	// a ray with NaN misses in hardware. Here no box would turn it away, as min and max lose NaN, and it would visit the whole
	// scene. Testing the bits of the exponent did nothing in the real passes, this sum does
	bool finite = dot(origin, origin) + dot(direction, direction) < 1e30;
	q.node = finite && scene.live > 0u ? scene.root : RQ_NONE;
	q.instance = RQ_NONE;
	q.in_instance = false;
	q.instance_flags = 0u;
	q.object_origin = float3(0.0);
	q.object_direction = float3(0.0);
	q.inverse_direction = float3(0.0);
	q.world_inverse_direction = rq_inverse_direction(direction);
	q.axes = uint3(0u, 1u, 2u);
	q.shear = float3(0.0);
	q.done = false;
	q.committed = false;
	q.committed_t = tmax;
	q.committed_barycentrics = float2(0.0);
	q.committed_instance = 0u;
	q.committed_primitive = 0u;
	q.committed_front = false;
	q.candidate_t = tmax;
	q.candidate_barycentrics = float2(0.0);
	q.candidate_instance = 0u;
	q.candidate_primitive = 0u;
	q.candidate_front = false;
}

bool rq_enter_instance(inout rq_query q, float t_far) {
	rq_tlas_ref tlas = rq_tlas_ref(q.tlas);
	uint index = q.instance;

	if (((tlas.instances[index].custom_and_mask >> 24u) & q.cull_mask) == 0u) return false;

	float near;

	// what was hit since it was pushed can be in front of it
	if (!rq_slab(tlas.instances[index].box_min, tlas.instances[index].box_max, q.origin, q.world_inverse_direction, q.tmin, t_far, near)) return false;

	float inv[12] = tlas.instances[index].inverse;
	float3x3 to_object = float3x3(inv[0], inv[4], inv[8], inv[1], inv[5], inv[9], inv[2], inv[6], inv[10]);
	float3 d = mul(q.direction, to_object);
	q.object_origin = mul(q.origin, to_object) + float3(inv[3], inv[7], inv[11]);
	q.object_direction = d;
	q.instance_flags = tlas.instances[index].flags >> 24u;
	q.blas = tlas.instances[index].blas;
	q.node = rq_blas_ref(q.blas).root;
	q.blas_stack = q.stack_count;
	q.in_instance = true;
	q.inverse_direction = rq_inverse_direction(d);
	float3 a = abs(d);
	uint kz = a.x > a.y ? (a.x > a.z ? 0u : 2u) : (a.y > a.z ? 1u : 2u);
	uint kx = kz == 2u ? 0u : kz + 1u;
	uint ky = kx == 2u ? 0u : kx + 1u;

	if (d[kz] < 0.0) {
		uint swap = kx;
		kx = ky;
		ky = swap;
	}

	q.axes = uint3(kx, ky, kz);
	q.shear = float3(d[kx] / d[kz], d[ky] / d[kz], 1.0 / d[kz]);
	return true;
}

// goes on with the nearest child the ray goes through and leaves the other for later
void rq_visit_node(inout rq_query q, float t_far) {
	rq_words_ref nodes = rq_words_ref(q.in_instance ? q.blas + uint64_t(]] .. ray_query_emulation.BLAS_HEADER_BYTES .. [[u) : q.tlas_nodes);
	uint at = q.node * RQ_NODE_WORDS;
	float3 origin = q.in_instance ? q.object_origin : q.origin;
	float3 inverse_direction = q.in_instance ? q.inverse_direction : q.world_inverse_direction;
	float3 lo0 = asfloat(uint3(nodes.v[at], nodes.v[at + 1u], nodes.v[at + 2u]));
	float3 hi0 = asfloat(uint3(nodes.v[at + 3u], nodes.v[at + 4u], nodes.v[at + 5u]));
	float3 lo1 = asfloat(uint3(nodes.v[at + 6u], nodes.v[at + 7u], nodes.v[at + 8u]));
	float3 hi1 = asfloat(uint3(nodes.v[at + 9u], nodes.v[at + 10u], nodes.v[at + 11u]));
	float near0, near1;
	bool hit0 = rq_slab(lo0, hi0, origin, inverse_direction, q.tmin, t_far, near0) && lo0.x <= hi0.x;
	bool hit1 = rq_slab(lo1, hi1, origin, inverse_direction, q.tmin, t_far, near1) && lo1.x <= hi1.x;
	uint child0 = nodes.v[at + 12u];
	uint child1 = nodes.v[at + 13u];

	if (hit0 && hit1) {
		bool swap = near1 < near0;
		q.stack[q.stack_count] = swap ? child0 : child1;
		q.stack_count++;
		q.node = swap ? child1 : child0;
	} else {
		q.node = hit0 ? child0 : (hit1 ? child1 : RQ_NONE);
	}
}

bool rq_triangle(inout rq_query q, uint primitive, float t_far, out float t, out float2 barycentrics, out bool front) {
	t = 0.0;
	barycentrics = float2(0.0);
	front = false;
	rq_blas_ref blas = rq_blas_ref(q.blas);
	float3 v0, v1, v2;
	rq_triangle_vertices(blas.vertices, blas.indices, blas.stride, blas.index_kind, primitive, v0, v1, v2);
	float3 a = v0 - q.object_origin;
	float3 b = v1 - q.object_origin;
	float3 c = v2 - q.object_origin;
	uint kx = q.axes.x;
	uint ky = q.axes.y;
	uint kz = q.axes.z;
	float ax = a[kx] - q.shear.x * a[kz];
	float ay = a[ky] - q.shear.y * a[kz];
	float bx = b[kx] - q.shear.x * b[kz];
	float by = b[ky] - q.shear.y * b[kz];
	float cx = c[kx] - q.shear.x * c[kz];
	float cy = c[ky] - q.shear.y * c[kz];
	float u = cx * by - cy * bx;
	float v = ax * cy - ay * cx;
	float w = bx * ay - by * ax;

	if ((u < 0.0 || v < 0.0 || w < 0.0) && (u > 0.0 || v > 0.0 || w > 0.0)) return false;

	float det = u + v + w;

	if (det == 0.0) return false;

	float hit_t = (u * q.shear.z * a[kz] + v * q.shear.z * b[kz] + w * q.shear.z * c[kz]) / det;

	// both ends are exclusive for triangles, a ray that starts on one does not hit it
	if (!(hit_t > q.tmin && hit_t < t_far)) return false;

	t = hit_t;
	barycentrics = float2(v, w) / det;
	// vulkan's clockwise front face is in left handed terms: in object space the front is counterclockwise seen from the ray origin
	front = dot(cross(v1 - v0, v2 - v0), q.object_direction) < 0.0;
	return true;
}

bool rq_Proceed(inout rq_query q) {
	if (q.done) return false;

	if ((q.flags & rq_flags_SkipTriangles) != 0u) {
		q.done = true;
		return false;
	}

	while (true) {
		if (q.node == RQ_NONE) {
			if (q.in_instance && q.stack_count == q.blas_stack) q.in_instance = false;

			if (q.stack_count == 0u) {
				q.done = true;
				return false;
			}

			q.stack_count--;
			q.node = q.stack[q.stack_count];
		}

		float t_far = q.committed ? q.committed_t : q.tmax;

		if ((q.node & RQ_LEAF) == 0u) {
			rq_visit_node(q, t_far);
			continue;
		}

		uint primitive = q.node & ~RQ_LEAF;
		q.node = RQ_NONE;

		if (!q.in_instance) {
			q.instance = primitive;
			rq_enter_instance(q, t_far);
			continue;
		}

		float t;
		float2 barycentrics;
		bool front;

		if (!rq_triangle(q, primitive, t_far, t, barycentrics, front)) continue;

		if ((q.instance_flags & RQ_INSTANCE_FLIP_FACING) != 0u) front = !front;

		if ((q.instance_flags & RQ_INSTANCE_FACING_CULL_DISABLE) == 0u) {
			if ((q.flags & rq_flags_CullBackFacingTriangles) != 0u && !front) continue;

			if ((q.flags & rq_flags_CullFrontFacingTriangles) != 0u && front) continue;
		}

		// the geometry of every emulated bottom level is non opaque, like the hardware builds
		bool opaque = (q.instance_flags & RQ_INSTANCE_FORCE_OPAQUE) != 0u;

		if ((q.instance_flags & RQ_INSTANCE_FORCE_NO_OPAQUE) != 0u) opaque = false;

		if ((q.flags & rq_flags_Opaque) != 0u) opaque = true;

		if ((q.flags & rq_flags_NoOpaque) != 0u) opaque = false;

		if (opaque && (q.flags & rq_flags_CullOpaque) != 0u) continue;

		if (!opaque && (q.flags & rq_flags_CullNoOpaque) != 0u) continue;

		if (opaque) {
			q.committed = true;
			q.committed_t = t;
			q.committed_barycentrics = barycentrics;
			q.committed_instance = q.instance;
			q.committed_primitive = primitive;
			q.committed_front = front;

			if ((q.flags & rq_flags_TerminateOnFirstHit) != 0u) {
				q.done = true;
				return false;
			}

			continue;
		}

		q.candidate_t = t;
		q.candidate_barycentrics = barycentrics;
		q.candidate_instance = q.instance;
		q.candidate_primitive = primitive;
		q.candidate_front = front;
		return true;
	}

	return false;
}

extension rq_query {
	[mutating] void TraceRayInline(uint64_t scene, uint flags, uint mask, RayDesc ray) {
		rq_Initialize(this, scene, flags, mask, ray.Origin, ray.TMin, ray.Direction, ray.TMax);
	}

	[mutating] bool Proceed() {
		return rq_Proceed(this);
	}

	[mutating] void CommitNonOpaqueTriangleHit() {
		committed = true;
		committed_t = candidate_t;
		committed_barycentrics = candidate_barycentrics;
		committed_instance = candidate_instance;
		committed_primitive = candidate_primitive;
		committed_front = candidate_front;

		if ((flags & rq_flags_TerminateOnFirstHit) != 0u) done = true;
	}

	[mutating] void Abort() {
		done = true;
	}

	uint CommittedStatus() {
		return committed ? rq_CommittedIntersectionTriangle : rq_CommittedIntersectionNone;
	}

	uint CandidateType() {
		return rq_CandidateIntersectionTriangle;
	}

	float CommittedRayT() {
		return committed_t;
	}

	float CandidateTriangleRayT() {
		return candidate_t;
	}

	float2 CommittedTriangleBarycentrics() {
		return committed_barycentrics;
	}

	float2 CandidateTriangleBarycentrics() {
		return candidate_barycentrics;
	}

	bool CommittedTriangleFrontFace() {
		return committed_front;
	}

	bool CandidateTriangleFrontFace() {
		return candidate_front;
	}

	uint CommittedInstanceIndex() {
		return committed_instance;
	}

	uint CandidateInstanceIndex() {
		return candidate_instance;
	}

	uint CommittedInstanceID() {
		return rq_tlas_ref(tlas).instances[committed_instance].custom_and_mask & 0xFFFFFFu;
	}

	uint CandidateInstanceID() {
		return rq_tlas_ref(tlas).instances[candidate_instance].custom_and_mask & 0xFFFFFFu;
	}

	uint CommittedPrimitiveIndex() {
		return committed_primitive;
	}

	uint CandidatePrimitiveIndex() {
		return candidate_primitive;
	}

	float4x3 CommittedObjectToWorld4x3() {
		rq_instance inst = rq_tlas_ref(tlas).instances[committed_instance];
		return float4x3(
			float3(inst.m[0], inst.m[4], inst.m[8]),
			float3(inst.m[1], inst.m[5], inst.m[9]),
			float3(inst.m[2], inst.m[6], inst.m[10]),
			float3(inst.m[3], inst.m[7], inst.m[11])
		);
	}
}
]]

function ray_query_emulation.Rewrite(glsl)
	glsl = glsl:gsub("%[vk::binding%((%d+), (%d+)%)%]%s*RaytracingAccelerationStructure%s+([%w_]+)%s*;", function(binding, set, name)
		return "[vk::binding(" .. binding .. ", " .. set .. ")] StructuredBuffer<uint64_t> rq_scene_" .. name .. ";\n#define " .. name .. " rq_scene_" .. name .. "[0]\n"
	end)
	glsl = glsl:gsub("%f[%w_]RayQuery%b<>", "rq_query")
	return ray_query_emulation.PRELUDE .. glsl
end

return ray_query_emulation
