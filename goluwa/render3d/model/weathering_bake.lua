local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local crypto = import("goluwa/crypto.lua")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local weathering_bake = {}
local sqrt, floor, min, max, abs, cos, sin = math.sqrt, math.floor, math.min, math.max, math.abs, math.cos, math.sin
local RAYS = 10
local GROUP_SIZE = 64
local CACHE_DIRECTORY = "storage/cache/weathering/"
local Floats = ffi.typeof("float[?]")
local Ints = ffi.typeof("int32_t[?]")
local FloatPointer = ffi.typeof("float *")
local U32Pointer = ffi.typeof("const uint32_t *")
local Index16 = ffi.typeof("uint16_t[?]")
local Index32 = ffi.typeof("uint32_t[?]")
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

local function bounds(meshes)
	local x0, y0, z0, x1, y1, z1 = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge

	for _, mesh in ipairs(meshes) do
		local vertices = mesh.vertices

		for i = 0, mesh.vertex_count - 1 do
			local p = vertices[i].position
			x0, y0, z0 = min(x0, p[0]), min(y0, p[1]), min(z0, p[2])
			x1, y1, z1 = max(x1, p[0]), max(y1, p[1]), max(z1, p[2])
		end
	end

	return sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2 + (z1 - z0) ^ 2)
end

local function reach_of(diagonal, radius)
	return radius or min(max(diagonal * 0.06, 0.02), 0.5)
end

local refine

-- a seam where one part meets another (a parapet on a slab, a wall behind a cornice) often runs across the middle of a
-- big face, which has no vertices there to carry its cavity; flat faces with a triangle touching another part's surface
-- that it does not share a corner with and does not lie along are split evenly at their edges (neighbours split with
-- them, so no T junctions open) until they are small next to the cavity reach
do
	local QUANT = 1e-4
	local CELL_SPAN = 65536
	local WELD_SPAN = 67108864

	local function triangle_normal(pa, pb, pc)
		local e1x, e1y, e1z = pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]
		local e2x, e2y, e2z = pc[0] - pa[0], pc[1] - pa[1], pc[2] - pa[2]
		local nx, ny, nz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
		local l = sqrt(nx * nx + ny * ny + nz * nz)

		if l == 0 then return 0, 0, 0 end

		return nx / l, ny / l, nz / l
	end

	local function midpoint(vertices, a, b, out)
		local fa = ffi.cast(FloatPointer, vertices + a)
		local fb = ffi.cast(FloatPointer, vertices + b)
		local fo = ffi.cast(FloatPointer, vertices + out)

		for k = 0, vertex_layout.FloatStride - 1 do
			fo[k] = (fa[k] + fb[k]) * 0.5
		end

		local v = vertices[out]

		for _, field in ipairs{v.normal, v.tangent} do
			local l = sqrt(field[0] ^ 2 + field[1] ^ 2 + field[2] ^ 2)

			if l > 0 then
				field[0], field[1], field[2] = field[0] / l, field[1] / l, field[2] / l
			end
		end
	end

	function refine(meshes, reach)
		local limit = reach
		local contact = min(reach * 0.2, 0.05)
		local cell = max(reach, 0.1)
		local weld_ids, weld_count = {}, 0

		local function weld(p)
			local key = floor(p[0] / QUANT + 0.5) .. "," .. floor(p[1] / QUANT + 0.5) .. "," .. floor(p[2] / QUANT + 0.5)
			local id = weld_ids[key]

			if not id then
				weld_count = weld_count + 1
				id = weld_count
				weld_ids[key] = id
			end

			return id
		end

		local function cell_key(gx, gy, gz)
			return (
					(
						gx + CELL_SPAN / 2
					) * CELL_SPAN + gy + CELL_SPAN / 2
				) * CELL_SPAN + gz + CELL_SPAN / 2
		end

		local grid = {}
		local welds_of = {}

		for m, mesh in ipairs(meshes) do
			local vertices, indices = mesh.vertices, mesh.indices
			local welds = {}

			for i = 0, mesh.vertex_count - 1 do
				welds[i] = weld(vertices[i].position)
			end

			welds_of[m] = welds

			for t = 0, floor(mesh.index_count / 3) - 1 do
				local a, b, c = indices[t * 3], indices[t * 3 + 1], indices[t * 3 + 2]
				local pa, pb, pc = vertices[a].position, vertices[b].position, vertices[c].position
				local nx, ny, nz = triangle_normal(pa, pb, pc)
				local record = {
					mesh = m,
					lo = {min(pa[0], pb[0], pc[0]), min(pa[1], pb[1], pc[1]), min(pa[2], pb[2], pc[2])},
					hi = {max(pa[0], pb[0], pc[0]), max(pa[1], pb[1], pc[1]), max(pa[2], pb[2], pc[2])},
					n = {nx, ny, nz},
					d = nx * pa[0] + ny * pa[1] + nz * pa[2],
					points = {{pa[0], pa[1], pa[2]}, {pb[0], pb[1], pb[2]}, {pc[0], pc[1], pc[2]}},
					a = welds[a],
					b = welds[b],
					c = welds[c],
				}

				for gx = floor(record.lo[1] / cell), floor(record.hi[1] / cell) do
					for gy = floor(record.lo[2] / cell), floor(record.hi[2] / cell) do
						for gz = floor(record.lo[3] / cell), floor(record.hi[3] / cell) do
							local key = cell_key(gx, gy, gz)
							local list = grid[key]

							if not list then
								list = {}
								grid[key] = list
							end

							list[#list + 1] = record
						end
					end
				end
			end
		end

		-- touching means another part's triangle comes within contact of this one: boxes overlap, each reaches the
		-- other's plane, they are not parallel and share no corner
		local function near(m, pa, pb, pc, wa, wb, wc)
			local nx, ny, nz = triangle_normal(pa, pb, pc)
			local lx, ly, lz = min(pa[0], pb[0], pc[0]) - contact,
			min(pa[1], pb[1], pc[1]) - contact,
			min(pa[2], pb[2], pc[2]) - contact
			local hx, hy, hz = max(pa[0], pb[0], pc[0]) + contact,
			max(pa[1], pb[1], pc[1]) + contact,
			max(pa[2], pb[2], pc[2]) + contact
			local d = nx * pa[0] + ny * pa[1] + nz * pa[2]

			for gx = floor(lx / cell), floor(hx / cell) do
				for gy = floor(ly / cell), floor(hy / cell) do
					for gz = floor(lz / cell), floor(hz / cell) do
						local list = grid[cell_key(gx, gy, gz)]

						if list then
							for _, r in ipairs(list) do
								if
									r.mesh ~= m and
									r.a ~= wa and
									r.a ~= wb and
									r.a ~= wc and
									r.b ~= wa and
									r.b ~= wb and
									r.b ~= wc and
									r.c ~= wa and
									r.c ~= wb and
									r.c ~= wc and
									abs(r.n[1] * nx + r.n[2] * ny + r.n[3] * nz) < 0.95 and
									r.lo[1] <= hx and
									r.hi[1] >= lx and
									r.lo[2] <= hy and
									r.hi[2] >= ly and
									r.lo[3] <= hz and
									r.hi[3] >= lz
								then
									local a0 = r.n[1] * pa[0] + r.n[2] * pa[1] + r.n[3] * pa[2] - r.d
									local a1 = r.n[1] * pb[0] + r.n[2] * pb[1] + r.n[3] * pb[2] - r.d
									local a2 = r.n[1] * pc[0] + r.n[2] * pc[1] + r.n[3] * pc[2] - r.d
									local q = r.points
									local b0 = nx * q[1][1] + ny * q[1][2] + nz * q[1][3] - d
									local b1 = nx * q[2][1] + ny * q[2][2] + nz * q[2][3] - d
									local b2 = nx * q[3][1] + ny * q[3][2] + nz * q[3][3] - d

									if
										min(a0, a1, a2) < contact and
										max(a0, a1, a2) > -contact and
										min(b0, b1, b2) < contact and
										max(b0, b1, b2) > -contact
									then
										return true
									end
								end
							end
						end
					end
				end
			end

			return false
		end

		for m, mesh in ipairs(meshes) do
			local capacity = mesh.vertex_count * 2 + 64
			local vertices = vertex_math.VertexType(capacity)
			ffi.copy(vertices, mesh.vertices, ffi.sizeof(vertex_layout.Type) * mesh.vertex_count)
			local welds = welds_of[m]
			local count = mesh.vertex_count
			local tris, marked = {}, {}
			local planes, by_edge = {}, {}

			for t = 0, floor(mesh.index_count / 3) - 1 do
				local a, b, c = mesh.indices[t * 3], mesh.indices[t * 3 + 1], mesh.indices[t * 3 + 2]
				tris[#tris + 1] = {a, b, c}
				local pa, pb, pc = vertices[a].position, vertices[b].position, vertices[c].position
				marked[#tris] = near(m, pa, pb, pc, welds[a], welds[b], welds[c])
				local nx, ny, nz = triangle_normal(pa, pb, pc)
				planes[#tris] = {nx, ny, nz, nx * pa[0] + ny * pa[1] + nz * pa[2]}

				for k = 1, 3 do
					local wa, wb = welds[tris[#tris][k]], welds[tris[#tris][k % 3 + 1]]
					local key = wa < wb and wa * WELD_SPAN + wb or wb * WELD_SPAN + wa
					local list = by_edge[key]

					if not list then
						list = {}
						by_edge[key] = list
					end

					list[#list + 1] = #tris
				end
			end

			-- the whole flat face around a seam is refined evenly, since splitting only the triangles at the seam leaves
			-- slivers fanning out to the face's far corners, and the masks blend along them in diagonal streaks
			local stack = {}

			for i in ipairs(tris) do
				if marked[i] then stack[#stack + 1] = i end
			end

			while stack[1] do
				local i = table.remove(stack)
				local t, plane = tris[i], planes[i]

				for k = 1, 3 do
					local wa, wb = welds[t[k]], welds[t[k % 3 + 1]]

					for _, j in ipairs(by_edge[wa < wb and wa * WELD_SPAN + wb or wb * WELD_SPAN + wa]) do
						local other = planes[j]

						if
							not marked[j] and
							plane[1] * other[1] + plane[2] * other[2] + plane[3] * other[3] > 0.999 and
							abs(plane[4] - other[4]) < 1e-3
						then
							marked[j] = true
							stack[#stack + 1] = j
						end
					end
				end
			end

			for _ = 1, 12 do
				local split = {}
				local any = false

				for i, t in ipairs(tris) do
					if marked[i] then
						for k = 1, 3 do
							local a, b = t[k], t[k % 3 + 1]
							local pa, pb = vertices[a].position, vertices[b].position

							if (pa[0] - pb[0]) ^ 2 + (pa[1] - pb[1]) ^ 2 + (pa[2] - pb[2]) ^ 2 > limit * limit then
								local wa, wb = welds[a], welds[b]
								split[wa < wb and wa * WELD_SPAN + wb or wb * WELD_SPAN + wa] = true
								any = true
							end
						end
					end
				end

				if not any then break end

				local made = {}
				local next_tris, next_marked = {}, {}

				for i, t in ipairs(tris) do
					local m1, m2, m3

					for k = 1, 3 do
						local a, b = t[k], t[k % 3 + 1]
						local wa, wb = welds[a], welds[b]

						if split[wa < wb and wa * WELD_SPAN + wb or wb * WELD_SPAN + wa] then
							local key = a < b and a * WELD_SPAN + b or b * WELD_SPAN + a
							local index = made[key]

							if not index then
								if count == capacity then
									capacity = capacity * 2
									local grown = vertex_math.VertexType(capacity)
									ffi.copy(grown, vertices, ffi.sizeof(vertex_layout.Type) * count)
									vertices = grown
								end

								index = count
								count = count + 1
								midpoint(vertices, a, b, index)
								welds[index] = weld(vertices[index].position)
								made[key] = index
							end

							if k == 1 then m1 = index elseif k == 2 then m2 = index else m3 = index end
						end
					end

					local mids = {m1, m2, m3}
					local pieces

					if not (m1 or m2 or m3) then
						pieces = {t}
					elseif m1 and m2 and m3 then
						pieces = {{t[1], m1, m3}, {m1, t[2], m2}, {m3, m2, t[3]}, {m1, m2, m3}}
					else
						local split_count = (m1 and 1 or 0) + (m2 and 1 or 0) + (m3 and 1 or 0)

						for k = 1, 3 do
							local k1, k2 = k % 3 + 1, (k + 1) % 3 + 1

							if split_count == 1 and mids[k] then
								pieces = {{t[k], mids[k], t[k2]}, {mids[k], t[k1], t[k2]}}
							elseif split_count == 2 and not mids[k] then
								local s1, s2 = mids[k1], mids[k2]
								pieces = {{t[k], t[k1], s1}, {t[k], s1, s2}, {s1, t[k2], s2}}
							end
						end
					end

					for _, piece in ipairs(pieces) do
						next_tris[#next_tris + 1] = piece
						next_marked[#next_tris] = marked[i]
					end
				end

				tris, marked = next_tris, next_marked
			end

			if count ~= mesh.vertex_count then
				local indices = count > 65535 and Index32(#tris * 3) or Index16(#tris * 3)

				for i, t in ipairs(tris) do
					indices[i * 3 - 3], indices[i * 3 - 2], indices[i * 3 - 1] = t[1], t[2], t[3]
				end

				local exact = vertex_math.VertexType(count)
				ffi.copy(exact, vertices, ffi.sizeof(vertex_layout.Type) * count)
				mesh.vertices, mesh.vertex_count, mesh.indices, mesh.index_count = exact, count, indices, #tris * 3
			end
		end
	end
end

-- weathering.x is how enclosed a vertex is (short rays against every part of its model, so seams between parts count),
-- weathering.y how convex the surface around it is (its welded neighbours fall below its tangent plane), so grime
-- settles in corners and seams and edges wear
local function bake(meshes, radius)
	local tri_count, vertex_total = 0, 0

	for _, mesh in ipairs(meshes) do
		tri_count = tri_count + floor(mesh.index_count / 3)
		vertex_total = vertex_total + mesh.vertex_count
	end

	local diagonal = bounds(meshes)

	if diagonal <= 0 or tri_count == 0 then return end

	local R = reach_of(diagonal, radius)
	local eps = diagonal * 1e-5 + 1e-5
	local wx, wy, wz = {}, {}, {}
	local step = diagonal * 1e-5
	local weld_of = {}
	local tris = Floats(tri_count * 12)
	local neighbours, spread = {}, {}
	local t_offset = 0

	-- each part welds on its own, so a triangle of another part touching a point still occludes it
	for m, mesh in ipairs(meshes) do
		local vertices, indices = mesh.vertices, mesh.indices
		local weld, welds = {}, Ints(mesh.vertex_count)

		for i = 0, mesh.vertex_count - 1 do
			local p = vertices[i].position
			local key = floor(p[0] / step) .. "," .. floor(p[1] / step) .. "," .. floor(p[2] / step)
			local id = weld[key]

			if not id then
				id = #wx + 1
				weld[key] = id
				wx[id], wy[id], wz[id] = p[0], p[1], p[2]
			end

			welds[i] = id
		end

		weld_of[m] = welds

		for t = 0, floor(mesh.index_count / 3) - 1 do
			local a, b, c = indices[t * 3], indices[t * 3 + 1], indices[t * 3 + 2]
			local pa, pb, pc = vertices[a].position, vertices[b].position, vertices[c].position
			local e1x, e1y, e1z = pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]
			local e2x, e2y, e2z = pc[0] - pa[0], pc[1] - pa[1], pc[2] - pa[2]
			local o = (t_offset + t) * 12
			tris[o], tris[o + 1], tris[o + 2], tris[o + 3] = pa[0], pa[1], pa[2], welds[a]
			tris[o + 4], tris[o + 5], tris[o + 6], tris[o + 7] = e1x, e1y, e1z, welds[b]
			tris[o + 8], tris[o + 9], tris[o + 10], tris[o + 11] = e2x, e2y, e2z, welds[c]
			local cx, cy, cz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
			local area = sqrt(cx * cx + cy * cy + cz * cz) * 0.5

			for k = 0, 2 do
				local p, q = welds[indices[t * 3 + k]], welds[indices[t * 3 + (k + 1) % 3]]
				spread[p] = max(spread[p] or 0, area)

				if p ~= q then
					neighbours[p] = neighbours[p] or {}
					neighbours[q] = neighbours[q] or {}
					neighbours[p][q] = true
					neighbours[q][p] = true
				end
			end
		end

		t_offset = t_offset + floor(mesh.index_count / 3)
	end

	-- split vertices with the same position and normal ask the same question once
	local query_of, keys = {}, {}
	local queries = Floats(vertex_total * 8)
	local query_count = 0

	for m, mesh in ipairs(meshes) do
		local vertices, welds = mesh.vertices, weld_of[m]
		local of = Ints(mesh.vertex_count)
		query_of[m] = of

		for i = 0, mesh.vertex_count - 1 do
			local n = vertices[i].normal
			local nx, ny, nz = n[0], n[1], n[2]
			of[i] = -1

			if nx * nx + ny * ny + nz * nz > 0.5 then
				local key = welds[i] .. "," .. floor(nx * 64 + 0.5) .. "," .. floor(ny * 64 + 0.5) .. "," .. floor(nz * 64 + 0.5)
				local q = keys[key]

				if not q then
					q = query_count
					query_count = query_count + 1
					keys[key] = q
					local p = vertices[i].position
					local o = q * 8
					queries[o], queries[o + 1], queries[o + 2], queries[o + 3] = p[0], p[1], p[2], welds[i]
					queries[o + 4], queries[o + 5], queries[o + 6] = nx, ny, nz
				end

				of[i] = q
			end
		end
	end

	-- a ledge counts up to a few meters above a wall, the sky further out, both capped by the size of the model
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

	for m, mesh in ipairs(meshes) do
		local vertices, welds, of = mesh.vertices, weld_of[m], query_of[m]

		for i = 0, mesh.vertex_count - 1 do
			local w = vertices[i].weathering
			w[0], w[1], w[2], w[3] = 0, 0, 0, 0

			if of[i] >= 0 then
				local q = of[i] * 4
				w[0], w[2], w[3] = traced[q], traced[q + 1], traced[q + 2]
				local id = welds[i]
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
end

-- the masks only depend on positions, normals and triangles, so they are cached on disk under a hash of those and of
-- this file (editing the bake rebuilds every entry once)
local function cache_key(meshes, radius)
	SOURCE_HASH = SOURCE_HASH or
		crypto.CRC32(fs.read_file("goluwa/render3d/model/weathering_bake.lua"))
	local h = 14695981039346656037ULL
	local total = 0

	for _, mesh in ipairs(meshes) do
		local vertices = mesh.vertices

		for i = 0, mesh.vertex_count - 1 do
			local p = ffi.cast(U32Pointer, vertices[i].position)
			local n = ffi.cast(U32Pointer, vertices[i].normal)

			for k = 0, 2 do
				h = bit.bxor(h, p[k]) * FNV_PRIME
				h = bit.bxor(h, n[k]) * FNV_PRIME
			end
		end

		for i = 0, mesh.index_count - 1 do
			h = bit.bxor(h, mesh.indices[i]) * FNV_PRIME
		end

		h = bit.bxor(h, mesh.vertex_count) * FNV_PRIME
		total = total + mesh.vertex_count
	end

	return SOURCE_HASH .. "_" .. bit.tohex(h) .. "_" .. total .. "_" .. tostring(radius or 0)
end

-- bakes the parts of one model ({vertices, vertex_count, indices, index_count} each, the shape of a polygon's packed
-- data) against each other; parts near another part's surface are refined first, which replaces their arrays
function weathering_bake.BakeModel(meshes, radius)
	refine(meshes, reach_of(bounds(meshes), radius))
	local total = 0

	for _, mesh in ipairs(meshes) do
		total = total + mesh.vertex_count
	end

	local path = CACHE_DIRECTORY .. cache_key(meshes, radius) .. ".bin"
	local data = fs.read_file(path)

	if data and #data == total * 16 then
		local values = ffi.cast("const float *", data)
		local o = 0

		for _, mesh in ipairs(meshes) do
			for i = 0, mesh.vertex_count - 1 do
				local w = mesh.vertices[i].weathering
				w[0], w[1], w[2], w[3] = values[o], values[o + 1], values[o + 2], values[o + 3]
				o = o + 4
			end
		end

		return
	end

	bake(meshes, radius)
	local values = Floats(total * 4)
	local o = 0

	for _, mesh in ipairs(meshes) do
		for i = 0, mesh.vertex_count - 1 do
			local w = mesh.vertices[i].weathering
			values[o], values[o + 1], values[o + 2], values[o + 3] = w[0], w[1], w[2], w[3]
			o = o + 4
		end
	end

	assert(fs.create_directory_recursive(CACHE_DIRECTORY))
	assert(fs.write_file(path, ffi.string(values, total * 16)))
end

return weathering_bake
