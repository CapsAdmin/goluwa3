local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local crypto = import("goluwa/crypto.lua")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local weathering_bake = {}
local sqrt, floor, min, max, abs, cos, sin = math.sqrt, math.floor, math.min, math.max, math.abs, math.cos, math.sin
local RAYS = 10
local GROUP_SIZE = 64
local CACHE_DIRECTORY = "storage/cache/weathering/"
local Floats = ffi.typeof("float[?]")
local Ints = ffi.typeof("int32_t[?]")
local FloatPointer = ffi.typeof("float *")
local U32Pointer = ffi.typeof("const uint32_t *")
local FNV_PRIME = 1099511628211ULL
local SOURCE_HASH
local SKY_RAYS = 8
local LEDGE_RAYS = 5

local function vec3_list(list)
	local out = {}

	for i, v in ipairs(list) do
		out[i] = ("vec3(%.8f, %.8f, %.8f)"):format(v[1], v[2], v[3])
	end

	return table.concat(out, ", ")
end

-- cosine weighted around +z (turned onto the normal for cavity) and around +y for the sky
local function hemisphere(count, up_axis)
	local out = {}

	for i = 0, count - 1 do
		local u = (i + 0.5) / count
		local r, phi = sqrt(u), i * 2.39996323
		local a, b, c = r * cos(phi), r * sin(phi), sqrt(1 - u)
		out[#out + 1] = up_axis == "y" and {a, c, b} or {a, b, c}
	end

	return out
end

local ledge = {{0, 1, 0}}

for i = 0, LEDGE_RAYS - 2 do
	local angle = i / (LEDGE_RAYS - 1) * math.pi * 2
	ledge[#ledge + 1] = {cos(angle) * 0.2, 1, sin(angle) * 0.2}
end

for _, d in ipairs(ledge) do
	local l = sqrt(d[1] ^ 2 + d[2] ^ 2 + d[3] ^ 2)
	d[1], d[2], d[3] = d[1] / l, d[2] / l, d[3] / l
end

-- one thread per query point (a welded position with one normal) against every triangle of the mesh, with three ray
-- sets of their own reach: cavity rays into its hemisphere, a narrow cone straight up that finds a ledge above a
-- wall, and rays over the sky; a triangle further than a set's reach from the point is skipped for that set
local SHADER = [[
	const vec3 CAVITY[]] .. RAYS .. [[] = vec3[]] .. RAYS .. [[](]] .. vec3_list(hemisphere(RAYS, "z")) .. [[);
	const vec3 LEDGE[]] .. LEDGE_RAYS .. [[] = vec3[]] .. LEDGE_RAYS .. [[](]] .. vec3_list(ledge) .. [[);
	const vec3 SKY[]] .. SKY_RAYS .. [[] = vec3[]] .. SKY_RAYS .. [[](]] .. vec3_list(hemisphere(SKY_RAYS, "y")) .. [[);

	float ray_hit(vec3 r, vec3 w, vec3 e1, vec3 e2, vec3 d) {
		vec3 q = cross(d, e2);
		float det = dot(e1, q);

		if (abs(det) < 1e-20) return 1e30;

		float inv = 1.0 / det;
		float u = dot(r, q) * inv;
		float v = dot(d, w) * inv;

		if (u < 0.0 || v < 0.0 || u + v > 1.0) return 1e30;

		return dot(e2, w) * inv;
	}

	void main() {
		uint id = gl_GlobalInvocationID.x;
		uint tri_count = uint(params[0]);
		uint query_count = uint(params[1]);
		float reach = params[2];
		float eps = params[3];
		float ledge_reach = params[4];
		float sky_reach = params[5];

		if (id >= query_count) return;

		vec4 point = queries[id * 2u];
		vec3 n = queries[id * 2u + 1u].xyz;
		float own = point.w;
		vec3 axis = abs(n.x) > 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
		vec3 t1 = normalize(cross(n, axis));
		vec3 t2 = cross(n, t1);
		vec3 origin = point.xyz + n * eps * 4.0;
		float cavity_best[]] .. RAYS .. [[];
		float ledge_best[]] .. LEDGE_RAYS .. [[];
		float sky_best[]] .. SKY_RAYS .. [[];

		for (int k = 0; k < ]] .. RAYS .. [[; k++) cavity_best[k] = reach;

		for (int k = 0; k < ]] .. LEDGE_RAYS .. [[; k++) ledge_best[k] = ledge_reach;

		for (int k = 0; k < ]] .. SKY_RAYS .. [[; k++) sky_best[k] = sky_reach;

		for (uint t = 0u; t < tri_count; t++) {
			vec4 a4 = tris[t * 3u];
			vec4 b4 = tris[t * 3u + 1u];
			vec4 c4 = tris[t * 3u + 2u];

			// triangles touching the point are its own surface; anything else in its plane is a surface it rests on
			if (a4.w == own || b4.w == own || c4.w == own) continue;

			vec3 a = a4.xyz;
			vec3 e1 = b4.xyz;
			vec3 e2 = c4.xyz;
			vec3 lo = min(a, min(a + e1, a + e2));
			vec3 hi = max(a, max(a + e1, a + e2));
			vec3 gap = max(max(lo - origin, origin - hi), vec3(0.0));
			float gap2 = dot(gap, gap);

			if (gap2 > sky_reach * sky_reach && gap2 > ledge_reach * ledge_reach && gap2 > reach * reach) continue;

			vec3 r = origin - a;
			vec3 w = cross(r, e1);

			if (gap2 <= reach * reach) {
				for (int k = 0; k < ]] .. RAYS .. [[; k++) {
					float dist = ray_hit(r, w, e1, e2, t1 * CAVITY[k].x + t2 * CAVITY[k].y + n * CAVITY[k].z);

					if (dist > -eps && dist < cavity_best[k]) cavity_best[k] = max(dist, 0.0);
				}
			}

			if (gap2 <= ledge_reach * ledge_reach) {
				for (int k = 0; k < ]] .. LEDGE_RAYS .. [[; k++) {
					float dist = ray_hit(r, w, e1, e2, normalize(LEDGE[k] - n * dot(LEDGE[k], n) + n * 0.15));

					if (dist > -eps && dist < ledge_best[k]) ledge_best[k] = max(dist, 0.0);
				}
			}

			if (gap2 <= sky_reach * sky_reach) {
				for (int k = 0; k < ]] .. SKY_RAYS .. [[; k++) {
					float dist = ray_hit(r, w, e1, e2, SKY[k]);

					if (dist > -eps && dist < sky_best[k]) sky_best[k] = max(dist, 0.0);
				}
			}
		}

		float occlusion = 0.0;

		for (int k = 0; k < ]] .. RAYS .. [[; k++) occlusion += 1.0 - cavity_best[k] / reach;

		float ledge = 0.0;

		for (int k = 0; k < ]] .. LEDGE_RAYS .. [[; k++) ledge = max(ledge, 1.0 - ledge_best[k] / ledge_reach);

		// only sky rays leaving the surface count, a wall sees half the sky
		float open = 0.0;
		float counted = 0.0;

		for (int k = 0; k < ]] .. SKY_RAYS .. [[; k++) {
			if (dot(SKY[k], n) > 0.0) {
				counted += 1.0;
				open += sky_best[k] >= sky_reach ? 1.0 : 0.0;
			}
		}

		result[id] = vec4(min(occlusion / float(]] .. RAYS .. [[) * 2.0, 1.0), ledge, counted > 0.0 ? 1.0 - open / counted : 1.0, 0.0);
	}
]]
local pipeline, param_buffer

local function create_buffer(size, readback)
	return render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"storage_buffer"},
		memory_property = readback and
			{"host_visible", "host_coherent", "host_cached"} or
			{"host_visible", "host_coherent"},
		label = "weathering_bake",
	}
end

local function upload(values, count)
	local buffer = create_buffer(max(count, 4) * 4)
	ffi.copy(buffer:Map(), values, count * 4)
	return buffer
end

local function trace_occlusion(tris, tri_count, queries, query_count, reach, eps, ledge_reach, sky_reach)
	pipeline = pipeline or
		EasyPipelineCompute.New{
			Name = "weathering_bake",
			DescriptorSetCount = 1,
			LocalSize = {x = GROUP_SIZE, y = 1, z = 1},
			StorageBuffers = {
				{binding_index = 0},
				{binding_index = 1},
				{binding_index = 2},
				{binding_index = 3},
			},
			CustomDeclarations = [[
				layout(set = 0, binding = 0, std430) buffer Tris { vec4 tris[]; };
				layout(set = 0, binding = 1, std430) buffer Queries { vec4 queries[]; };
				layout(set = 0, binding = 2, std430) buffer Result { vec4 result[]; };
				layout(set = 0, binding = 3, std430) buffer Params { float params[]; };
			]],
			Shader = SHADER,
		}
	param_buffer = param_buffer or create_buffer(32)
	local params = ffi.cast(FloatPointer, param_buffer:Map())
	params[0], params[1], params[2], params[3] = tri_count, query_count, reach, eps
	params[4], params[5] = ledge_reach, sky_reach
	local buffers = {
		upload(tris, tri_count * 12),
		upload(queries, query_count * 8),
		create_buffer(max(query_count, 4) * 16, true),
		param_buffer,
	}
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()

	for binding, buffer in ipairs(buffers) do
		pipeline:UpdateDescriptorSet("storage_buffer", 1, binding - 1, 0, buffer, buffer:GetSize())
	end

	pipeline.pipeline:Dispatch(cmd, math.ceil(query_count / GROUP_SIZE), 1, 1, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "host", memoryBarrier = true}
	cmd:End()
	render.SubmitAndWait(cmd)
	local out = Floats(query_count * 4)
	ffi.copy(out, buffers[3]:Map(), query_count * 16)

	for i = 1, 3 do
		buffers[i]:Remove()
	end

	return out
end

-- weathering.x is how enclosed a vertex is (short rays against its own mesh), weathering.y how convex the surface
-- around it is (its welded neighbours fall below its tangent plane), so grime settles in corners and edges wear
local function bake(vertices, vertex_count, indices, index_count, radius)
	local tri_count = floor(index_count / 3)
	local x0, y0, z0, x1, y1, z1 = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge

	for i = 0, vertex_count - 1 do
		local p = vertices[i].position
		x0, y0, z0 = min(x0, p[0]), min(y0, p[1]), min(z0, p[2])
		x1, y1, z1 = max(x1, p[0]), max(y1, p[1]), max(z1, p[2])
	end

	local diagonal = sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2 + (z1 - z0) ^ 2)

	if diagonal <= 0 or tri_count == 0 then return end

	local R = radius or min(max(diagonal * 0.06, 0.02), 0.5)
	local eps = diagonal * 1e-5 + 1e-5
	local weld, weld_of, wx, wy, wz = {}, Ints(vertex_count), {}, {}, {}
	local step = diagonal * 1e-5

	for i = 0, vertex_count - 1 do
		local p = vertices[i].position
		local key = floor(p[0] / step) .. "," .. floor(p[1] / step) .. "," .. floor(p[2] / step)
		local id = weld[key]

		if not id then
			id = #wx + 1
			weld[key] = id
			wx[id], wy[id], wz[id] = p[0], p[1], p[2]
		end

		weld_of[i] = id
	end

	local tris = Floats(tri_count * 12)
	local neighbours, spread = {}, {}

	for t = 0, tri_count - 1 do
		local a, b, c = indices[t * 3], indices[t * 3 + 1], indices[t * 3 + 2]
		local pa, pb, pc = vertices[a].position, vertices[b].position, vertices[c].position
		local e1x, e1y, e1z = pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]
		local e2x, e2y, e2z = pc[0] - pa[0], pc[1] - pa[1], pc[2] - pa[2]
		local o = t * 12
		tris[o], tris[o + 1], tris[o + 2], tris[o + 3] = pa[0], pa[1], pa[2], weld_of[a]
		tris[o + 4], tris[o + 5], tris[o + 6], tris[o + 7] = e1x, e1y, e1z, weld_of[b]
		tris[o + 8], tris[o + 9], tris[o + 10], tris[o + 11] = e2x, e2y, e2z, weld_of[c]
		local cx, cy, cz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
		local area = sqrt(cx * cx + cy * cy + cz * cz) * 0.5

		for k = 0, 2 do
			local p, q = weld_of[indices[t * 3 + k]], weld_of[indices[t * 3 + (k + 1) % 3]]
			spread[p] = max(spread[p] or 0, area)

			if p ~= q then
				neighbours[p] = neighbours[p] or {}
				neighbours[q] = neighbours[q] or {}
				neighbours[p][q] = true
				neighbours[q][p] = true
			end
		end
	end

	-- split vertices with the same position and normal ask the same question once
	local query_of, keys = Ints(vertex_count), {}
	local queries = Floats(vertex_count * 8)
	local query_count = 0

	for i = 0, vertex_count - 1 do
		local n = vertices[i].normal
		local nx, ny, nz = n[0], n[1], n[2]
		query_of[i] = -1

		if nx * nx + ny * ny + nz * nz > 0.5 then
			local key = weld_of[i] .. "," .. floor(nx * 64 + 0.5) .. "," .. floor(ny * 64 + 0.5) .. "," .. floor(nz * 64 + 0.5)
			local q = keys[key]

			if not q then
				q = query_count
				query_count = query_count + 1
				keys[key] = q
				local p = vertices[i].position
				local o = q * 8
				queries[o], queries[o + 1], queries[o + 2], queries[o + 3] = p[0], p[1], p[2], weld_of[i]
				queries[o + 4], queries[o + 5], queries[o + 6] = nx, ny, nz
			end

			query_of[i] = q
		end
	end

	-- a ledge counts up to a few meters above a wall, the sky further out, both capped by the size of the mesh
	local traced = query_count > 0 and
		trace_occlusion(
			tris,
			tri_count,
			queries,
			query_count,
			R,
			eps,
			min(3, diagonal * 0.5),
			min(8, diagonal)
		)
	-- a vertex of a triangle spanning a wide face would paint the whole face with its edge
	local local_area = (max(R, 0.1) * 1.5) ^ 2

	for i = 0, vertex_count - 1 do
		local w = vertices[i].weathering
		w[0], w[1], w[2], w[3] = 0, 0, 0, 0

		if query_of[i] >= 0 then
			local q = query_of[i] * 4
			w[0], w[2], w[3] = traced[q], traced[q + 1], traced[q + 2]
			local id = weld_of[i]
			local around = neighbours[id]

			if around and spread[id] <= local_area then
				local n = vertices[i].normal
				local sum, count = 0, 0

				for q in pairs(around) do
					local dx, dy, dz = wx[q] - wx[id], wy[q] - wy[id], wz[q] - wz[id]
					local l = sqrt(dx * dx + dy * dy + dz * dz)

					if l > 0 then
						sum = sum + (dx * n[0] + dy * n[1] + dz * n[2]) / l
						count = count + 1
					end
				end

				if count > 0 then
					local mean = -sum / count
					w[1] = mean <= 0.12 and 0 or min((mean - 0.12) / 0.3, 1)
				end
			end
		end
	end
end

-- the masks only depend on positions, normals and triangles, so they are cached on disk under a hash of those and of
-- this file (editing the bake rebuilds every entry once)
local function cache_key(vertices, vertex_count, indices, index_count, radius)
	SOURCE_HASH = SOURCE_HASH or
		crypto.CRC32(fs.read_file("goluwa/render3d/model/weathering_bake.lua"))
	local h = 14695981039346656037ULL

	for i = 0, vertex_count - 1 do
		local p = ffi.cast(U32Pointer, vertices[i].position)
		local n = ffi.cast(U32Pointer, vertices[i].normal)

		for k = 0, 2 do
			h = bit.bxor(h, p[k]) * FNV_PRIME
			h = bit.bxor(h, n[k]) * FNV_PRIME
		end
	end

	for i = 0, index_count - 1 do
		h = bit.bxor(h, indices[i]) * FNV_PRIME
	end

	return SOURCE_HASH .. "_" .. bit.tohex(h) .. "_" .. vertex_count .. "_" .. tostring(radius or 0)
end

function weathering_bake.Bake(vertices, vertex_count, indices, index_count, radius)
	local path = CACHE_DIRECTORY .. cache_key(vertices, vertex_count, indices, index_count, radius) .. ".bin"
	local data = fs.read_file(path)

	if data and #data == vertex_count * 16 then
		local values = ffi.cast("const float *", data)

		for i = 0, vertex_count - 1 do
			local w, o = vertices[i].weathering, i * 4
			w[0], w[1], w[2], w[3] = values[o], values[o + 1], values[o + 2], values[o + 3]
		end

		return
	end

	bake(vertices, vertex_count, indices, index_count, radius)
	local values = Floats(vertex_count * 4)

	for i = 0, vertex_count - 1 do
		local w, o = vertices[i].weathering, i * 4
		values[o], values[o + 1], values[o + 2], values[o + 3] = w[0], w[1], w[2], w[3]
	end

	assert(fs.create_directory_recursive(CACHE_DIRECTORY))
	assert(fs.write_file(path, ffi.string(values, vertex_count * 16)))
end

return weathering_bake
