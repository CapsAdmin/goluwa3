local ray_query_emulation = {}
ray_query_emulation.LEAF_TRIANGLES = 4
ray_query_emulation.BLAS_HEADER_BYTES = 32
ray_query_emulation.NODE_BYTES = 24
ray_query_emulation.TLAS_HEADER_BYTES = 32
ray_query_emulation.INSTANCE_BYTES = 136
ray_query_emulation.LEAF_INSTANCES = 4
ray_query_emulation.MORTON_BITS = 5
ray_query_emulation.INDEX_UINT16 = 0
ray_query_emulation.INDEX_UINT32 = 1
ray_query_emulation.INDEX_NONE = 2

function ray_query_emulation.GetLeafCount(triangle_count)
	local leaves = 1

	while leaves * ray_query_emulation.LEAF_TRIANGLES < triangle_count do
		leaves = leaves * 2
	end

	return leaves
end

function ray_query_emulation.GetTLASLayout(capacity)
	local leaves = 1

	while leaves * ray_query_emulation.LEAF_INSTANCES < capacity do
		leaves = leaves * 2
	end

	local order_offset = ray_query_emulation.TLAS_HEADER_BYTES + capacity * ray_query_emulation.INSTANCE_BYTES
	local node_offset = order_offset + capacity * 4
	return order_offset,
	node_offset,
	node_offset + (2 * leaves - 1) * ray_query_emulation.NODE_BYTES
end

function ray_query_emulation.GetBLASSize(triangle_count)
	return ray_query_emulation.BLAS_HEADER_BYTES + (
			2 * ray_query_emulation.GetLeafCount(triangle_count) - 1
		) * ray_query_emulation.NODE_BYTES
end

ray_query_emulation.TRIANGLE_GLSL = [[
	struct rq_vec3_ref_t { float3 v; }; typealias rq_vec3_ref = Ptr<rq_vec3_ref_t>;
	struct rq_uint_ref_t { uint v; }; typealias rq_uint_ref = Ptr<rq_uint_ref_t>;

	uint rq_index(uint64_t indices, uint kind, uint i) {
		if (kind == 2u) return i;

		if (kind == 1u) return rq_uint_ref(indices + uint64_t(i) * 4ul).v;

		uint64_t address = indices + uint64_t(i) * 2ul;
		uint word = rq_uint_ref(address & ~3ul).v;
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
		uint leaf_count;
		float nodes[];
	}; typealias rq_blas_ref = Ptr<rq_blas_ref_t>;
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
static const uint RQ_NONE = 0xFFFFFFFFu;
static const uint RQ_INSTANCE_FACING_CULL_DISABLE = 1u;
static const uint RQ_INSTANCE_FLIP_FACING = 2u;
static const uint RQ_INSTANCE_FORCE_OPAQUE = 4u;
static const uint RQ_INSTANCE_FORCE_NO_OPAQUE = 8u;

struct rq_tlas_ref_t {
	uint64_t self;
	uint count;
	uint live;
	uint leaf_count;
	uint order_offset;
	uint node_offset;
	uint pad;
	rq_instance instances[];
}; typealias rq_tlas_ref = Ptr<rq_tlas_ref_t>;

struct rq_uints_ref_t { uint v[]; }; typealias rq_uints_ref = Ptr<rq_uints_ref_t>;
struct rq_floats_ref_t { float v[]; }; typealias rq_floats_ref = Ptr<rq_floats_ref_t>;

]] .. ray_query_emulation.TRIANGLE_GLSL .. [[

bool rq_slab(float3 lo, float3 hi, float3 origin, float3 inverse_direction, float tmin, float t_far) {
	float3 t0 = (lo - origin) * inverse_direction;
	float3 t1 = (hi - origin) * inverse_direction;
	float3 near3 = min(t0, t1);
	float3 far3 = max(t0, t1);
	float near = max(max(near3.x, near3.y), max(near3.z, tmin));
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
	uint64_t order;
	uint64_t tlas_nodes;
	uint live;
	uint tlas_first_leaf;
	uint tlas_node;
	uint leaf_item;
	uint instance;
	uint node;
	uint triangle;
	uint instance_flags;
	uint64_t blas;
	uint first_leaf;
	uint triangle_count;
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
	q.live = scene.live;
	q.tlas_first_leaf = scene.leaf_count - 1u;
	q.order = tlas + uint64_t(scene.order_offset);
	q.tlas_nodes = tlas + uint64_t(scene.node_offset);
	q.tlas_node = q.live > 0u ? 0u : RQ_NONE;
	q.leaf_item = RQ_NONE;
	q.instance = RQ_NONE;
	q.node = RQ_NONE;
	q.triangle = RQ_NONE;
	q.instance_flags = 0u;
	q.blas = 0ul;
	q.first_leaf = 0u;
	q.triangle_count = 0u;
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

	if (!rq_slab(tlas.instances[index].box_min, tlas.instances[index].box_max, q.origin, q.world_inverse_direction, q.tmin, t_far)) return false;

	float inv[12] = tlas.instances[index].inverse;
	mat3 to_object = mat3(inv[0], inv[4], inv[8], inv[1], inv[5], inv[9], inv[2], inv[6], inv[10]);
	float3 d = to_object * q.direction;
	q.object_origin = to_object * q.origin + float3(inv[3], inv[7], inv[11]);
	q.object_direction = d;
	q.instance_flags = tlas.instances[index].flags >> 24u;
	q.blas = tlas.instances[index].blas;
	rq_blas_ref blas = rq_blas_ref(q.blas);
	q.first_leaf = blas.leaf_count - 1u;
	q.triangle_count = blas.triangle_count;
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

bool rq_box(rq_query q, float t_far) {
	rq_blas_ref blas = rq_blas_ref(q.blas);
	uint at = q.node * 6u;
	float3 lo = float3(blas.nodes[at], blas.nodes[at + 1u], blas.nodes[at + 2u]);
	float3 hi = float3(blas.nodes[at + 3u], blas.nodes[at + 4u], blas.nodes[at + 5u]);

	if (lo.x > hi.x) return false;

	return rq_slab(lo, hi, q.object_origin, q.inverse_direction, q.tmin, t_far);
}

bool rq_triangle(rq_query q, uint primitive, float t_far, out float t, out float2 barycentrics, out bool front) {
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

	if (!(hit_t >= q.tmin && hit_t <= t_far)) return false;

	t = hit_t;
	barycentrics = float2(v, w) / det;
	// vulkan's clockwise front face is in left handed terms: in object space the front is counterclockwise seen from the ray origin
	front = dot(cross(v1 - v0, v2 - v0), q.object_direction) < 0.0;
	return true;
}

uint rq_next_in_tree(uint node) {
	while (node != 0u && (node & 1u) == 0u) {
		node = (node - 1u) >> 1u;
	}

	return node == 0u ? RQ_NONE : node + 1u;
}

void rq_next_node(inout rq_query q) {
	q.node = rq_next_in_tree(q.node);
}

bool rq_next_instance(inout rq_query q, float t_far) {
	while (q.tlas_node != RQ_NONE) {
		if (q.leaf_item == RQ_NONE) {
			rq_floats_ref nodes = rq_floats_ref(q.tlas_nodes);
			uint at = q.tlas_node * 6u;
			float3 lo = float3(nodes.v[at], nodes.v[at + 1u], nodes.v[at + 2u]);
			float3 hi = float3(nodes.v[at + 3u], nodes.v[at + 4u], nodes.v[at + 5u]);

			if (lo.x > hi.x || !rq_slab(lo, hi, q.origin, q.world_inverse_direction, q.tmin, t_far)) {
				q.tlas_node = rq_next_in_tree(q.tlas_node);
				continue;
			}

			if (q.tlas_node < q.tlas_first_leaf) {
				q.tlas_node = q.tlas_node * 2u + 1u;
				continue;
			}

			q.leaf_item = (q.tlas_node - q.tlas_first_leaf) * ]] .. ray_query_emulation.LEAF_INSTANCES .. [[u;
		}

		uint end = min(q.live, (q.tlas_node - q.tlas_first_leaf + 1u) * ]] .. ray_query_emulation.LEAF_INSTANCES .. [[u);

		while (q.leaf_item < end) {
			q.instance = rq_uints_ref(q.order).v[q.leaf_item];
			q.leaf_item += 1u;

			if (rq_enter_instance(q, t_far)) return true;
		}

		q.leaf_item = RQ_NONE;
		q.tlas_node = rq_next_in_tree(q.tlas_node);
	}

	return false;
}

bool rq_Proceed(inout rq_query q) {
	if (q.done) return false;

	if ((q.flags & rq_flags_SkipTriangles) != 0u) {
		q.done = true;
		return false;
	}

	while (true) {
		if (q.node == RQ_NONE) {
			if (!rq_next_instance(q, q.committed ? q.committed_t : q.tmax)) {
				q.done = true;
				return false;
			}

			q.node = 0u;
			q.triangle = RQ_NONE;
		}

		float t_far = q.committed ? q.committed_t : q.tmax;

		if (q.triangle == RQ_NONE) {
			if (!rq_box(q, t_far)) {
				rq_next_node(q);
				continue;
			}

			if (q.node < q.first_leaf) {
				q.node = q.node * 2u + 1u;
				continue;
			}

			q.triangle = (q.node - q.first_leaf) * ]] .. ray_query_emulation.LEAF_TRIANGLES .. [[u;
		}

		uint end = min(q.triangle_count, ((q.node - q.first_leaf) + 1u) * ]] .. ray_query_emulation.LEAF_TRIANGLES .. [[u);

		while (q.triangle < end) {
			uint primitive = q.triangle;
			q.triangle += 1u;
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

				t_far = t;
				continue;
			}

			q.candidate_t = t;
			q.candidate_barycentrics = barycentrics;
			q.candidate_instance = q.instance;
			q.candidate_primitive = primitive;
			q.candidate_front = front;
			return true;
		}

		q.triangle = RQ_NONE;
		rq_next_node(q);
	}

	return false;
}

void rq_ConfirmIntersection(inout rq_query q) {
	q.committed = true;
	q.committed_t = q.candidate_t;
	q.committed_barycentrics = q.candidate_barycentrics;
	q.committed_instance = q.candidate_instance;
	q.committed_primitive = q.candidate_primitive;
	q.committed_front = q.candidate_front;

	if ((q.flags & rq_flags_TerminateOnFirstHit) != 0u) q.done = true;
}

void rq_Terminate(inout rq_query q) {
	q.done = true;
}

uint rq_GetIntersectionType(rq_query q, bool committed) {
	if (committed) return q.committed ? rq_CommittedIntersectionTriangle : rq_CommittedIntersectionNone;

	return rq_CandidateIntersectionTriangle;
}

float rq_GetIntersectionT(rq_query q, bool committed) {
	return committed ? q.committed_t : q.candidate_t;
}

float2 rq_GetIntersectionBarycentrics(rq_query q, bool committed) {
	return committed ? q.committed_barycentrics : q.candidate_barycentrics;
}

bool rq_GetIntersectionFrontFace(rq_query q, bool committed) {
	return committed ? q.committed_front : q.candidate_front;
}

int rq_GetIntersectionInstanceId(rq_query q, bool committed) {
	return int(committed ? q.committed_instance : q.candidate_instance);
}

int rq_GetIntersectionInstanceCustomIndex(rq_query q, bool committed) {
	return int(rq_tlas_ref(q.tlas).instances[committed ? q.committed_instance : q.candidate_instance].custom_and_mask & 0xFFFFFFu);
}

uint rq_GetIntersectionInstanceShaderBindingTableRecordOffset(rq_query q, bool committed) {
	return rq_tlas_ref(q.tlas).instances[committed ? q.committed_instance : q.candidate_instance].flags & 0xFFFFFFu;
}

int rq_GetIntersectionPrimitiveIndex(rq_query q, bool committed) {
	return int(committed ? q.committed_primitive : q.candidate_primitive);
}

int rq_GetIntersectionGeometryIndex(rq_query q, bool committed) {
	return 0;
}

bool rq_GetIntersectionCandidateAABBOpaque(rq_query q) {
	return false;
}

mat4x3 rq_GetIntersectionObjectToWorld(rq_query q, bool committed) {
	rq_instance inst = rq_tlas_ref(q.tlas).instances[committed ? q.committed_instance : q.candidate_instance];
	return mat4x3(
		inst.m[0], inst.m[4], inst.m[8],
		inst.m[1], inst.m[5], inst.m[9],
		inst.m[2], inst.m[6], inst.m[10],
		inst.m[3], inst.m[7], inst.m[11]
	);
}

mat4x3 rq_GetIntersectionWorldToObject(rq_query q, bool committed) {
	float inv[12] = rq_tlas_ref(q.tlas).instances[committed ? q.committed_instance : q.candidate_instance].inverse;
	return mat4x3(
		inv[0], inv[4], inv[8],
		inv[1], inv[5], inv[9],
		inv[2], inv[6], inv[10],
		inv[3], inv[7], inv[11]
	);
}

float3 rq_GetIntersectionObjectRayOrigin(rq_query q, bool committed) {
	return rq_GetIntersectionWorldToObject(q, committed) * float4(q.origin, 1.0);
}

float3 rq_GetIntersectionObjectRayDirection(rq_query q, bool committed) {
	return rq_GetIntersectionWorldToObject(q, committed) * float4(q.direction, 0.0);
}

float rq_GetRayTMin(rq_query q) {
	return q.tmin;
}

uint rq_GetRayFlags(rq_query q) {
	return q.flags;
}

float3 rq_GetWorldRayOrigin(rq_query q) {
	return q.origin;
}

float3 rq_GetWorldRayDirection(rq_query q) {
	return q.direction;
}
]]

function ray_query_emulation.Rewrite(glsl)
	glsl = glsl:gsub("layout%s*%(%s*set%s*=%s*(%d+)%s*,%s*binding%s*=%s*(%d+)%s*%)%s*uniform%s+accelerationStructureEXT%s+([%w_]+)%s*;", function(set, binding, name)
		return "[vk::binding(" .. binding .. ", " .. set .. ")] StructuredBuffer<uint64_t> rq_scene_" .. name .. ";\n#define " .. name .. " rq_scene_" .. name .. "[0]\n"
	end)
	glsl = glsl:gsub("%f[%w_]rayQueryEXT%f[^%w_]", "rq_query")
	glsl = glsl:gsub("%f[%w_]rayQuery(%w+)EXT%f[^%w_]", "rq_%1")
	glsl = glsl:gsub("%f[%w_]gl_RayFlags(%w+)EXT%f[^%w_]", "rq_flags_%1")
	glsl = glsl:gsub("%f[%w_]gl_RayQuery(%w+)EXT%f[^%w_]", "rq_%1")
	local import_end = select(2, glsl:find("import glsl;[^\n]*\n"))
	assert(import_end, "ray query emulation needs an import glsl line")
	return glsl:sub(1, import_end) .. ray_query_emulation.PRELUDE .. glsl:sub(import_end + 1)
end

return ray_query_emulation
