local ray_query_emulation = {}
ray_query_emulation.BLAS_HEADER_BYTES = 192
ray_query_emulation.TLAS_HEADER_BYTES = 32
ray_query_emulation.NODE_BYTES = 128
ray_query_emulation.TRIANGLE_BYTES = 48
ray_query_emulation.LEAF_BYTES = 64
ray_query_emulation.INSTANCE_BYTES = 64
-- the builder keeps trees within these depths with two children per node, and only gives a node more where a ray still
-- needs no more than this much stack
ray_query_emulation.BLAS_LEVELS = 28
ray_query_emulation.TLAS_LEVELS = 34
-- one and a half times the height is enough to always give a node four children while there are any to take in, which
-- GetBLASSize relies on
ray_query_emulation.BLAS_STACK = ray_query_emulation.BLAS_LEVELS * 1.5
ray_query_emulation.TLAS_STACK = 40
-- the leaves of a scene are merged by workgroups that each take a chunk of them until only so many are left of it
ray_query_emulation.BUILD_CHUNK = 512
ray_query_emulation.BUILD_CHUNK_LEFT = 32
ray_query_emulation.BUILD_LANES = 256
ray_query_emulation.INDEX_UINT16 = 0
ray_query_emulation.INDEX_UINT32 = 1
ray_query_emulation.INDEX_NONE = 2
local BUILD_SCRATCH_WORDS = 34

local function get_nodes_size(count)
	return math.max(count - 1, 1) * ray_query_emulation.NODE_BYTES
end

-- nodes, leaves and instance rows
function ray_query_emulation.GetTLASLayout(capacity, leaf_capacity)
	local leaf_offset = ray_query_emulation.TLAS_HEADER_BYTES + get_nodes_size(leaf_capacity)
	local row_offset = leaf_offset + leaf_capacity * ray_query_emulation.LEAF_BYTES
	return leaf_offset,
	row_offset,
	row_offset + capacity * ray_query_emulation.INSTANCE_BYTES
end

-- Nodes and triangles. Only nodes above nothing but leaves have less than four children, so at worst half as many nodes as
-- triangles have two, and the nodes above those are a sixth
function ray_query_emulation.GetBLASSize(triangle_count)
	return ray_query_emulation.BLAS_HEADER_BYTES + math.max(math.ceil(triangle_count * 2 / 3), 1) * ray_query_emulation.NODE_BYTES + triangle_count * ray_query_emulation.TRIANGLE_BYTES
end

function ray_query_emulation.GetBuildScratchSize(count)
	return (
			math.max(count, 1) * BUILD_SCRATCH_WORDS + ray_query_emulation.BUILD_CHUNK_LEFT * 16
		) * 4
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
	// what is only read of an instance that was hit
	struct rq_instance {
		float m[12];
		uint custom_and_mask;
		uint pad[3];
	};

	struct rq_blas_ref_t {
		uint64_t vertices;
		uint64_t indices;
		uint stride;
		uint index_kind;
		uint triangle_count;
		uint level_count;
		float box[6];
		uint pad[2];
		// the end of the nodes of every depth, in nodes
		uint levels[32];
	}; typealias rq_blas_ref = Ptr<rq_blas_ref_t>;

	struct rq_tlas_ref_t {
		uint64_t self;
		uint count;
		uint live;
		uint row_offset;
		uint pad[3];
	}; typealias rq_tlas_ref = Ptr<rq_tlas_ref_t>;
	typealias rq_instance_ref = Ptr<rq_instance>;

	// Everything a ray reads is in rows of 16 bytes, and references are in those from the start of the tree they are in, with
	// the top bit set for a leaf.
	// node: four references, the instance mask of each in a byte, and the low and then the high planes of their boxes on x, y and z
	// leaf of a mesh: three vertices, the first with the index of the triangle
	// leaf of the scene: world to object, address of the mesh, node to start at, instance index and flags
	static const uint RQ_NODE_ROWS = 8u;
	static const uint RQ_BLAS_NODES = ]] .. ray_query_emulation.BLAS_HEADER_BYTES / 16 .. [[u;
	static const uint RQ_TLAS_NODES = ]] .. ray_query_emulation.TLAS_HEADER_BYTES / 16 .. [[u;
	static const uint RQ_LEAF = 0x80000000u;
	static const uint RQ_NONE = 0xFFFFFFFFu;
	struct rq_words_ref_t { uint v[]; }; typealias rq_words_ref = Ptr<rq_words_ref_t>;

	uint4 rq_load_row(uint64_t address) {
		return loadAligned<16>(Ptr<uint4>(address));
	}

	void rq_store_row(uint64_t address, uint4 row) {
		storeAligned<16>(Ptr<uint4>(address), row);
	}
]]
-- builds a tree in one workgroup by parallel locally-ordered clustering, the merging of H-PLOC (Benthin et al. 2024): what
-- is in the tree is sorted along a morton curve, then neighbours on it that are each other's best match by the surface of
-- the box around both are merged until one is left. Then nodes take in the children of their largest children, from the
-- root down, until they have four. That leaves the nodes of a depth next to each other, so a refit goes through the depths
-- from the last one up.
-- The shader has rq_get_leaf(i, lo, hi), which returns the instance mask of what is in the tree, 0 for what no ray can hit,
-- rq_put_leaf(i, position), which writes its leaf and returns the reference to it, rq_put_bounds(lo, hi), and
-- rq_get_weight(lo, hi), how likely a ray is to enter a box
ray_query_emulation.NODE_GLSL = [[
	struct rq_children {
		uint count;
		uint references[4];
		uint masks[4];
		float3 lows[4];
		float3 highs[4];
	};

	void rq_store_node(uint64_t address, rq_children children, out float3 low, out float3 high) {
		low = float3(1e30);
		high = float3(-1e30);
		uint4 references = uint4(RQ_NONE);
		uint masks = 0u;
		float4 lows[3];
		float4 highs[3];

		for (uint a = 0u; a < 3u; a++) {
			lows[a] = float4(1e30);
			highs[a] = float4(-1e30);
		}

		for (uint c = 0u; c < children.count; c++) {
			if (children.masks[c] == 0u) continue;

			references[c] = children.references[c];
			masks |= children.masks[c] << (c * 8u);
			low = min(low, children.lows[c]);
			high = max(high, children.highs[c]);

			for (uint a = 0u; a < 3u; a++) {
				lows[a][c] = children.lows[c][a];
				highs[a][c] = children.highs[c][a];
			}
		}

		rq_store_row(address, references);
		rq_store_row(address + 16ul, uint4(masks, 0u, 0u, 0u));

		for (uint a = 0u; a < 3u; a++) {
			rq_store_row(address + 32ul + uint64_t(a) * 32ul, asuint(lows[a]));
			rq_store_row(address + 48ul + uint64_t(a) * 32ul, asuint(highs[a]));
		}
	}

	// the children a ray can hit
	void rq_load_node(uint64_t address, out rq_children children) {
		uint4 references = rq_load_row(address);
		uint masks = rq_load_row(address + 16ul).x;
		float4 lows[3];
		float4 highs[3];

		for (uint a = 0u; a < 3u; a++) {
			lows[a] = asfloat(rq_load_row(address + 32ul + uint64_t(a) * 32ul));
			highs[a] = asfloat(rq_load_row(address + 48ul + uint64_t(a) * 32ul));
		}

		children.count = 0u;

		for (uint c = 0u; c < 4u; c++) {
			uint mask = (masks >> (c * 8u)) & 255u;

			if (mask == 0u) continue;

			children.references[children.count] = references[c];
			children.masks[children.count] = mask;
			children.lows[children.count] = float3(lows[0][c], lows[1][c], lows[2][c]);
			children.highs[children.count] = float3(highs[0][c], highs[1][c], highs[2][c]);
			children.count++;
		}
	}
]]
ray_query_emulation.BUILD_GLSL = ray_query_emulation.NODE_GLSL .. [[
	#define RQ_LANES ]] .. ray_query_emulation.BUILD_LANES .. [[u
	// what it is, the box, instance mask and height
	#define RQ_CLUSTER_WORDS 8u
	#define RQ_PAIR_WORDS 16u
	groupshared uint rq_counts[16 * ]] .. ray_query_emulation.BUILD_LANES .. [[];
	groupshared uint2 rq_sums[]] .. ray_query_emulation.BUILD_LANES .. [[];
	groupshared float3 rq_lows[]] .. ray_query_emulation.BUILD_LANES .. [[];
	groupshared float3 rq_highs[]] .. ray_query_emulation.BUILD_LANES .. [[];
	groupshared uint rq_height;

	float rq_get_area(float3 lo, float3 hi) {
		float3 extent = max(hi - lo, float3(0.0));
		return extent.x * extent.y + extent.y * extent.z + extent.z * extent.x;
	}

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

	// Gives the children of a pair to the node that takes its place, and those of the largest ones until there are four. used is
	// how much stack a ray has in use when it comes here at most. Opening the two tallest takes two off the height for three
	// more on the stack, so where there is less room than that leaves for another choice it is those that are opened
	uint rq_open_pair(rq_words_ref scratch, uint pairs, uint pair, uint used, uint room, out uint rows[4]) {
		rows[0] = pairs + pair * RQ_PAIR_WORDS;
		rows[1] = rows[0] + RQ_CLUSTER_WORDS;
		rows[2] = 0u;
		rows[3] = 0u;
		uint count = 2u;

		while (count < 4u) {
			uint opened = RQ_NONE;
			float largest = 0.0;
			uint tallest = 0u;
			uint height = 0u;
			uint second_height = 0u;

			for (uint c = 0u; c < count; c++) {
				uint row = rows[c];
				uint child_height = scratch.v[row + 7u] >> 8u;

				if (child_height > height) {
					second_height = height;
					height = child_height;
					tallest = c;
				} else {
					second_height = max(second_height, child_height);
				}

				if ((scratch.v[row] & RQ_LEAF) != 0u) continue;

				float3 lo, hi;
				rq_load_box(scratch, row + 1u, lo, hi);
				float weight = rq_get_weight(lo, hi);

				if (opened == RQ_NONE || weight > largest) {
					largest = weight;
					opened = c;
				}
			}

			if (opened == RQ_NONE) break;

			if (used + 3u + (height * 3u + 1u) / 2u > room) {
				if (used + count + max(second_height, height - 1u) > room) break;

				opened = tallest;
			}

			uint row = rows[opened];
			rows[opened] = pairs + scratch.v[row] * RQ_PAIR_WORDS;
			rows[count] = rows[opened] + RQ_CLUSTER_WORDS;
			count++;
		}

		return count;
	}

	// sorts by a digit of 4 bits of the keys, stable, every lane has a run of its own. digits gets where in the chunk the first
	// of every digit of the lane goes
	void rq_sort_digits(uint lane, uint begin, uint end, uint keys, uint shift, rq_words_ref scratch, out uint digits[16]) {
		for (uint d = 0u; d < 16u; d++) digits[d] = 0u;

		for (uint i = begin; i < end; i++) digits[(scratch.v[keys + i] >> shift) & 15u]++;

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
	}

	uint rq_get_key(float3 cell) {
		uint3 c = uint3(clamp(cell, float3(0.0), float3(1023.0)));
		return rq_spread_bits(c.x) | (rq_spread_bits(c.y) << 1u) | (rq_spread_bits(c.z) << 2u);
	}

	void rq_store_cluster(rq_words_ref scratch, uint at, uint index) {
		float3 lo, hi;
		scratch.v[at + 7u] = rq_get_leaf(index, lo, hi);
		scratch.v[at] = index | RQ_LEAF;
		rq_store_box(scratch, at + 1u, lo, hi);
	}

	// merges the n clusters at from into pairs until there are no more than stop. from, n and pair_count change, height is how
	// high the trees in the clusters are
	void rq_merge(uint lane, inout uint n, uint stop, uint max_height, inout uint height, rq_words_ref scratch, inout uint from, uint to, uint matches, uint pairs, inout uint pair_count) {
		uint round = 0u;

		while (n > stop) {
			// pairs everything once the best matches could make the tree higher than it can be, or when they hardly find each other
			bool pair = height + firstbithigh(n - 1u) + 2u > max_height || round >= 96u;
			uint chunk = (n + RQ_LANES - 1u) / RQ_LANES;
			uint begin = min(n, lane * chunk);
			uint end = min(n, begin + chunk);
			float3 lo, hi;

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
						float weight = rq_get_weight(min(lo, other_lo), max(hi, other_hi));
						// the same for both of a pair and different for all others of either, so even among equal boxes, as in
						// a grid, many are each other's best
						uint order = i ^ j;

						if (weight < best || (weight == best && order < best_order)) {
							best = weight;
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

			if (lane == 0u) rq_height = 0u;

			rq_sums[lane] = amount;
			uint2 offset = rq_scan_sums(lane);

			for (uint i = begin; i < end; i++) {
				uint match = scratch.v[matches + i];
				bool merged = match != i && scratch.v[matches + match] == i;

				if (merged && i > match) continue;

				uint source = from + i * RQ_CLUSTER_WORDS;
				uint target = to + offset.x * RQ_CLUSTER_WORDS;
				uint reference = scratch.v[source];
				uint info = scratch.v[source + 7u];
				rq_load_box(scratch, source + 1u, lo, hi);
				offset.x++;

				if (merged) {
					uint other = from + match * RQ_CLUSTER_WORDS;
					uint pair = pair_count + offset.y;
					uint at = pairs + pair * RQ_PAIR_WORDS;

					for (uint k = 0u; k < RQ_CLUSTER_WORDS; k++) {
						scratch.v[at + k] = scratch.v[source + k];
						scratch.v[at + RQ_CLUSTER_WORDS + k] = scratch.v[other + k];
					}

					float3 other_lo, other_hi;
					rq_load_box(scratch, other + 1u, other_lo, other_hi);
					uint other_info = scratch.v[other + 7u];
					reference = pair;
					uint pair_height = max(info >> 8u, other_info >> 8u) + 1u;
					info = ((info | other_info) & 255u) | (pair_height << 8u);
					InterlockedMax(rq_height, pair_height);
					lo = min(lo, other_lo);
					hi = max(hi, other_hi);
					offset.y++;
				}

				scratch.v[target] = reference;
				scratch.v[target + 7u] = info;
				rq_store_box(scratch, target + 1u, lo, hi);
			}

			rq_sync();
			uint2 total = rq_sums[RQ_LANES - 1u];
			n = total.x;
			pair_count += total.y;
			height = max(height, rq_height);
			round++;
			uint swap = from;
			from = to;
			to = swap;
			GroupMemoryBarrierWithGroupSync();
		}
	}

	// the nodes of a tree with less than two leaves
	void rq_store_small_tree(uint lane, uint count, uint64_t nodes) {
		if (lane == 0u) {
			rq_children children;
			children.count = count;
			children.masks[0] = 0u;

			if (count == 1u) {
				children.masks[0] = rq_get_leaf(0u, children.lows[0], children.highs[0]);
				children.references[0] = rq_put_leaf(0u, 0u) | RQ_LEAF;
			}

			float3 lo, hi;
			rq_store_node(nodes, children, lo, hi);
			rq_put_bounds(lo, hi);
		}

		rq_sync();
	}

	// writes the nodes of the tree of a pair, one depth after the other. node_base is where the nodes start in the tree, in rows.
	// Returns the depth, levels gets the end of the nodes of every depth. The first words of scratch are used as a queue
	uint rq_store_tree(uint lane, uint root, uint pairs, uint room, rq_words_ref scratch, uint64_t nodes, uint node_base, rq_words_ref levels, bool store_levels) {
		// the pairs that become nodes, in the order of the nodes, and how much of the stack is in use there
		if (lane == 0u) {
			scratch.v[0] = root;
			scratch.v[1] = 0u;
		}

		rq_sync();
		uint head = 0u;
		uint tail = 1u;
		uint leaf_count = 0u;
		uint depth = 0u;

		while (head < tail) {
			uint amount = tail - head;
			uint chunk = (amount + RQ_LANES - 1u) / RQ_LANES;
			uint begin = head + min(amount, lane * chunk);
			uint end = head + min(amount, (lane + 1u) * chunk);
			float3 lo, hi;
			uint rows[4];
			uint2 found = uint2(0u);

			for (uint i = begin; i < end; i++) {
				uint child_count = rq_open_pair(scratch, pairs, scratch.v[i * 2u], scratch.v[i * 2u + 1u], room, rows);

				for (uint c = 0u; c < child_count; c++) {
					uint row = rows[c];
					found += (scratch.v[row] & RQ_LEAF) != 0u ? uint2(0u, 1u) : uint2(1u, 0u);
				}
			}

			rq_sums[lane] = found;
			uint2 offset = rq_scan_sums(lane) + uint2(tail, leaf_count);

			for (uint i = begin; i < end; i++) {
				uint used = scratch.v[i * 2u + 1u];
				rq_children children;
				children.count = rq_open_pair(scratch, pairs, scratch.v[i * 2u], used, room, rows);

				for (uint c = 0u; c < children.count; c++) {
					uint row = rows[c];
					uint reference = scratch.v[row];
					rq_load_box(scratch, row + 1u, children.lows[c], children.highs[c]);
					children.masks[c] = scratch.v[row + 7u] & 255u;

					if ((reference & RQ_LEAF) != 0u) {
						children.references[c] = rq_put_leaf(reference & ~RQ_LEAF, offset.y) | RQ_LEAF;
						offset.y++;
					} else {
						scratch.v[offset.x * 2u] = reference;
						scratch.v[offset.x * 2u + 1u] = used + children.count - 1u;
						children.references[c] = node_base + offset.x * RQ_NODE_ROWS;
						offset.x++;
					}
				}

				rq_store_node(nodes + uint64_t(i) * ]] .. ray_query_emulation.NODE_BYTES .. [[ul, children, lo, hi);

				if (i == 0u) rq_put_bounds(lo, hi);
			}

			rq_sync();
			uint2 total = rq_sums[RQ_LANES - 1u];
			head = tail;
			tail += total.x;
			leaf_count += total.y;

			if (store_levels && lane == 0u) levels.v[depth] = head;

			depth++;
			GroupMemoryBarrierWithGroupSync();
		}

		return depth;
	}

	uint rq_build_tree(uint lane, uint count, uint max_levels, uint room, rq_words_ref scratch, uint64_t nodes, uint node_base, rq_words_ref levels) {
		if (count < 2u) {
			rq_store_small_tree(lane, count, nodes);

			if (lane == 0u) levels.v[0] = 1u;

			rq_sync();
			return 1u;
		}

		uint chunk = (count + RQ_LANES - 1u) / RQ_LANES;
		uint begin = min(count, lane * chunk);
		uint end = min(count, begin + chunk);
		float3 lo, hi;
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
		float3 extent = high - low;
		float scale = 1024.0 / max(max(extent.x, max(extent.y, extent.z)), 1e-20);

		for (uint i = begin; i < end; i++) {
			rq_get_leaf(i, lo, hi);
			scratch.v[from + i] = lo.x <= hi.x ? rq_get_key(((lo + hi) * 0.5 - low) * scale) : 0x3FFFFFFFu;
			scratch.v[from + count + i] = i;
		}

		for (uint shift = 0u; shift < 32u; shift += 4u) {
			uint digits[16];
			rq_sync();
			rq_sort_digits(lane, begin, end, from, shift, scratch, digits);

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

		for (uint i = begin; i < end; i++) rq_store_cluster(scratch, i * RQ_CLUSTER_WORDS, scratch.v[from + count + i]);

		rq_sync();
		from = 0u;
		to = count * RQ_CLUSTER_WORDS;
		uint matches = to * 2u;
		uint pairs = matches + count;
		uint pair_count = 0u;
		uint height = 0u;
		uint n = count;
		rq_merge(lane, n, 1u, max_levels, height, scratch, from, to, matches, pairs, pair_count);
		return rq_store_tree(lane, pair_count - 1u, pairs, room, scratch, nodes, node_base, levels, true);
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
static const uint RQ_STACK_SIZE = ]] .. ray_query_emulation.BLAS_STACK + ray_query_emulation.TLAS_STACK .. [[u;
static const uint RQ_INSTANCE_FACING_CULL_DISABLE = 1u;
static const uint RQ_INSTANCE_FLIP_FACING = 2u;
static const uint RQ_INSTANCE_FORCE_OPAQUE = 4u;
static const uint RQ_INSTANCE_FORCE_NO_OPAQUE = 8u;

float3 rq_inverse_direction(float3 d) {
	return 1.0 / select((abs(d) < float3(1e-30)), select((d < float3(0.0)), float3(-1e-30), float3(1e-30)), d);
}

// What is left to visit. All queries share it, with one in each of them the compiler kept a copy for every place that traces,
// 15 KB a thread in the path tracer, and somewhere below 22 KB the driver faults. So nothing may trace a ray in the Proceed loop
// of another
static uint rq_stack[RQ_STACK_SIZE];

struct rq_query {
	uint64_t tlas;
	uint flags;
	// one byte per child of a node
	uint cull_masks;
	float3 origin;
	float3 direction;
	float tmin;
	// the scene or the mesh the ray is in, and the ray in there
	uint64_t base;
	float3 local_origin;
	float3 inverse_direction;
	// how much of rq_stack is in use, first by the scene and above mesh_stack by the mesh the ray is in
	uint stack_count;
	uint mesh_stack;
	uint node;
	bool in_instance;
	uint instance;
	uint instance_flags;
	// these take a vertex to a plane across the ray, with the ray at zero, and to how far along the ray it is
	float3 project_x;
	float3 project_y;
	float3 project_t;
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

void rq_enter_scene(inout rq_query q) {
	q.base = q.tlas;
	q.local_origin = q.origin;
	q.inverse_direction = rq_inverse_direction(q.direction);
	q.in_instance = false;
	q.mesh_stack = 0u;
}

void rq_Initialize(inout rq_query q, uint64_t tlas, uint flags, uint cull_mask, float3 origin, float tmin, float3 direction, float tmax) {
	q.tlas = tlas;
	q.flags = flags;
	q.cull_masks = (cull_mask & 0xFFu) * 0x01010101u;
	q.origin = origin;
	q.direction = direction;
	q.tmin = tmin;
	rq_enter_scene(q);
	q.stack_count = 0u;
	// a ray with NaN misses in hardware. Here no box would turn it away, as min and max lose NaN, and it would visit the whole
	// scene. Testing the bits of the exponent did nothing in the real passes, this sum does
	bool finite = dot(origin, origin) + dot(direction, direction) < 1e30;
	q.node = finite ? RQ_TLAS_NODES : RQ_NONE;
	q.instance = 0u;
	q.instance_flags = 0u;
	q.project_x = float3(0.0);
	q.project_y = float3(0.0);
	q.project_t = float3(0.0);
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

void rq_enter_instance(inout rq_query q, uint64_t leaf) {
	float4 to_x = asfloat(rq_load_row(leaf));
	float4 to_y = asfloat(rq_load_row(leaf + 16ul));
	float4 to_z = asfloat(rq_load_row(leaf + 32ul));
	uint4 mesh = rq_load_row(leaf + 48ul);
	float3 d = float3(dot(to_x.xyz, q.direction), dot(to_y.xyz, q.direction), dot(to_z.xyz, q.direction));
	q.local_origin = float3(dot(to_x.xyz, q.origin) + to_x.w, dot(to_y.xyz, q.origin) + to_y.w, dot(to_z.xyz, q.origin) + to_z.w);
	q.inverse_direction = rq_inverse_direction(d);
	q.base = uint64_t(mesh.x) | (uint64_t(mesh.y) << 32u);
	q.node = mesh.z;
	q.instance = mesh.w & 0xFFFFFFu;
	q.instance_flags = mesh.w >> 24u;
	q.mesh_stack = q.stack_count;
	q.in_instance = true;
	float3 a = abs(d);
	float3 x, y;

	// without the axis the ray mostly goes along. Together with the ray these two are right handed, so which way around a
	// triangle is on the plane is the side the ray hits
	if (a.x > a.y && a.x > a.z) {
		float s = 1.0 / d.x;
		x = float3(-d.y * s, 1.0, 0.0);
		y = float3(-d.z * s, 0.0, 1.0);
		q.project_t = float3(s, 0.0, 0.0);
	} else if (a.y > a.z) {
		float s = 1.0 / d.y;
		x = float3(0.0, -d.z * s, 1.0);
		y = float3(1.0, -d.x * s, 0.0);
		q.project_t = float3(0.0, s, 0.0);
	} else {
		float s = 1.0 / d.z;
		x = float3(1.0, 0.0, -d.x * s);
		y = float3(0.0, 1.0, -d.y * s);
		q.project_t = float3(0.0, 0.0, s);
	}

	bool back = q.project_t.x + q.project_t.y + q.project_t.z < 0.0;
	q.project_x = back ? y : x;
	q.project_y = back ? x : y;
}

// goes on with the nearest child the ray goes through and leaves the others for later, the farthest one for last
void rq_visit_node(inout rq_query q) {
	uint64_t address = q.base + uint64_t(q.node) * 16ul;
	uint3 near_planes = uint3(32u, 64u, 96u) + select(q.inverse_direction < float3(0.0), uint3(16u), uint3(0u));
	uint3 far_planes = near_planes ^ 16u;
	// conservative, so rays along a box face or edge are not lost to rounding, which is as large as the distance to zero
	float3 start = -q.local_origin * q.inverse_direction;
	float3 slack = abs(start) * 3e-7;
	float3 near_start = start - slack;
	float3 far_start = start + slack;
	float4 near = max(
		max(
			asfloat(rq_load_row(address + uint64_t(near_planes.x))) * q.inverse_direction.x + near_start.x,
			asfloat(rq_load_row(address + uint64_t(near_planes.y))) * q.inverse_direction.y + near_start.y
		),
		max(asfloat(rq_load_row(address + uint64_t(near_planes.z))) * q.inverse_direction.z + near_start.z, float4(q.tmin))
	);
	float4 far = min(
		min(
			asfloat(rq_load_row(address + uint64_t(far_planes.x))) * q.inverse_direction.x + far_start.x,
			asfloat(rq_load_row(address + uint64_t(far_planes.y))) * q.inverse_direction.y + far_start.y
		),
		min(asfloat(rq_load_row(address + uint64_t(far_planes.z))) * q.inverse_direction.z + far_start.z, float4(q.committed_t))
	);
	uint4 references = rq_load_row(address);
	uint masks = rq_load_row(address + 16ul).x & q.cull_masks;
	bool4 allowed = (uint4(masks) & uint4(0xFFu, 0xFF00u, 0xFF0000u, 0xFF000000u)) != uint4(0u);
	bool4 hit = near <= far * 1.0000004 + 1e-7 && allowed;
	// sorted by distance, with the child in the lowest bits
	uint4 keys = select(hit, (asuint(near) & uint4(~3u)) | uint4(0u, 1u, 2u, 3u), uint4(RQ_NONE));
	keys = uint4(min(keys.xz, keys.yw), max(keys.xz, keys.yw));
	keys = uint4(min(keys.x, keys.y), max(keys.x, keys.y), min(keys.z, keys.w), max(keys.z, keys.w));
	uint middle = min(keys.y, keys.z);
	keys.z = max(keys.y, keys.z);
	keys.y = middle;
	q.node = keys.x != RQ_NONE ? references[keys.x & 3u] : RQ_NONE;

	if (keys.y == RQ_NONE) return;

	if (keys.z != RQ_NONE) {
		if (keys.w != RQ_NONE) {
			rq_stack[q.stack_count] = references[keys.w & 3u];
			q.stack_count++;
		}

		rq_stack[q.stack_count] = references[keys.z & 3u];
		q.stack_count++;
	}

	rq_stack[q.stack_count] = references[keys.y & 3u];
	q.stack_count++;
}

// watertight, after Woop et al. 2013: two triangles that share an edge have the same numbers for its ends
bool rq_triangle(inout rq_query q, uint64_t leaf, out uint primitive, out float t, out float2 barycentrics, out bool front) {
	uint4 row = rq_load_row(leaf);
	primitive = row.w;
	float3 a = asfloat(row.xyz) - q.local_origin;
	float3 b = asfloat(rq_load_row(leaf + 16ul).xyz) - q.local_origin;
	float3 c = asfloat(rq_load_row(leaf + 32ul).xyz) - q.local_origin;
	float ax = dot(a, q.project_x);
	float ay = dot(a, q.project_y);
	float bx = dot(b, q.project_x);
	float by = dot(b, q.project_y);
	float cx = dot(c, q.project_x);
	float cy = dot(c, q.project_y);
	float u = cx * by - cy * bx;
	float v = ax * cy - ay * cx;
	float w = bx * ay - by * ax;
	float det = u + v + w;
	t = (u * dot(a, q.project_t) + v * dot(b, q.project_t) + w * dot(c, q.project_t)) / det;
	barycentrics = float2(v, w) / det;
	front = det > 0.0;

	if ((u < 0.0 || v < 0.0 || w < 0.0) && (u > 0.0 || v > 0.0 || w > 0.0)) return false;

	// both ends are exclusive for triangles, a ray that starts on one does not hit it
	return det != 0.0 && t > q.tmin && t < q.committed_t;
}

bool rq_Proceed(inout rq_query q) {
	if (q.done) return false;

	if ((q.flags & rq_flags_SkipTriangles) != 0u) {
		q.done = true;
		return false;
	}

	while (true) {
		if ((q.node & RQ_LEAF) == 0u) {
			rq_visit_node(q);
			if (q.node != RQ_NONE) continue;
		}

		if (q.node == RQ_NONE) {
			if (q.stack_count > q.mesh_stack) {
				q.stack_count--;
				q.node = rq_stack[q.stack_count];
				continue;
			}

			if (!q.in_instance) {
				q.done = true;
				return false;
			}

			rq_enter_scene(q);
			continue;
		}

		uint64_t leaf = q.base + uint64_t(q.node & ~RQ_LEAF) * 16ul;
		q.node = RQ_NONE;

		if (!q.in_instance) {
			rq_enter_instance(q, leaf);
			continue;
		}

		uint primitive;
		float t;
		float2 barycentrics;
		bool front;

		if (!rq_triangle(q, leaf, primitive, t, barycentrics, front)) continue;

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

rq_instance_ref rq_get_instance(uint64_t tlas, uint index) {
	return rq_instance_ref(tlas + uint64_t(rq_tlas_ref(tlas).row_offset) + uint64_t(index) * ]] .. ray_query_emulation.INSTANCE_BYTES .. [[ul);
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
		return rq_get_instance(tlas, committed_instance).custom_and_mask & 0xFFFFFFu;
	}

	uint CandidateInstanceID() {
		return rq_get_instance(tlas, candidate_instance).custom_and_mask & 0xFFFFFFu;
	}

	uint CommittedPrimitiveIndex() {
		return committed_primitive;
	}

	uint CandidatePrimitiveIndex() {
		return candidate_primitive;
	}

	float4x3 CommittedObjectToWorld4x3() {
		float m[12] = rq_get_instance(tlas, committed_instance).m;
		return float4x3(
			float3(m[0], m[4], m[8]),
			float3(m[1], m[5], m[9]),
			float3(m[2], m[6], m[10]),
			float3(m[3], m[7], m[11])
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
