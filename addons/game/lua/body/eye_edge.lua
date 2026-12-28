local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local face = import("goluwa/render3d/animation/face.lua")
local add, dot, cross, normalize = face.Add, face.Dot, face.Cross, face.Normalize
local sin, min, max, pi = math.sin, math.min, math.max, math.pi
-- the flesh between the inner corner of an eye, which is a part of the head (skin_corner of head_skin.lua), and the white, so that
-- the head does not just end there. One mesh for both eyes, held by the lids
local eye_edge = {}
eye_edge.Material = "eye_edge"
-- in shares of the width of the eye, and how far it stands out from the eyeball in shares of that
local WIDTH = 0.045
local SWELL = 0.006
-- how far it goes on below the skin of the head and the lids, in shares of the width of the eye, and how far off the eyeball all of it is
local BELOW = 0.05
local LIFT = 0.012
local COLUMNS, ROWS = 8, 10

-- balls has the radius of each eyeball
function eye_edge.BuildOn(found, balls)
	local mesh = MeshBuilder.New()
	local held = {}

	for _, eye in ipairs(found.eyes) do
		local center, ball = eye.position, balls[eye.index]
		local upper, lower = face.GetLidPaths(eye)

		local function get_side(p)
			return dot(add(p, center, -1), eye.side)
		end

		-- the place of a lid that is this far to the side, `share` of the way across its thickness, and what it is held by
		local function get_place(path, side, share)
			local k = 1

			while k < #path - 1 and get_side(path[k + 1].position) < side do
				k = k + 1
			end

			local a, b = path[k], path[k + 1]
			local from, to = get_side(a.position), get_side(b.position)
			local t = min(max((side - from) / max(to - from, 1e-9), 0), 1)
			local inner = add(add({0, 0, 0}, a.position, 1 - t), b.position, t)
			local lip = add(add({0, 0, 0}, a.lip.position, 1 - t), b.lip.position, t)
			return add(add({0, 0, 0}, inner, 1 - share), lip, share),
			{
				{a.vertices[1], (
					1 - t
				) * (
					1 - share
				)},
				{b.vertices[1], t * (
					1 - share
				)},
				{a.lip.vertices[1], (
					1 - t
				) * share},
				{b.lip.vertices[1], t * share},
			}
		end

		local first, last = get_side(lower[1].position), get_side(lower[#lower].position)
		local rows = {}
		local rise = normalize(add(eye.up, eye.out, -dot(eye.up, eye.out)))

		for i = 0, COLUMNS do
			-- not all the way into the corner, where triangles would have no size
			local s = max(i / COLUMNS, 0.06)
			rows[i] = {}

			for j = 0, ROWS do
				local t = j / ROWS
				local across = sin(t * pi)
				-- its edge is hollow toward the eye
				local side = first + (last - first) * WIDTH * s * (1 - 0.25 * across * s)
				local low, by_low = get_place(lower, side, 0)
				local high, by_high = get_place(upper, side, 0)
				local p = add(add({0, 0, 0}, low, 1 - t), high, t)
				p = add(p, eye.side, -(last - first) * BELOW * 2.6 * max(1 - s * 2.5, 0))
				p = add(p, rise, (last - first) * BELOW * (t * 2 - 1))
				local out = add(p, center, -1)
				-- close to the eyeball, so that it comes out from below the edge of the head, and goes into it at its end
				-- slowly, so that no edge is seen there
				local distance = ball * (
						1 + (
							LIFT * min(0.3 + s * 2.5, 1) + SWELL * sin(s * pi) * across
						) * (
							1 - s * s
						) - 0.012 * s ^ 4
					)
				local point = {position = add(center, normalize(out), distance), uv = {s, t}, by = {}}
				rows[i][j] = point

				for k = 1, 4 do
					table.insert(point.by, {by_low[k][1], by_low[k][2] * (1 - t)})
					table.insert(point.by, {by_high[k][1], by_high[k][2] * t})
				end
			end
		end

		local vertices = {}

		for i = 0, COLUMNS do
			vertices[i] = {}

			for j = 0, ROWS do
				local point = rows[i][j]
				local a = add(rows[min(i + 1, COLUMNS)][j].position, rows[max(i - 1, 0)][j].position, -1)
				local b = add(rows[i][min(j + 1, ROWS)].position, rows[i][max(j - 1, 0)].position, -1)
				local normal = cross(a, b)
				local length = math.sqrt(dot(normal, normal))
				normal = length > 1e-12 and add({0, 0, 0}, normal, 1 / length) or eye.out

				if dot(normal, eye.out) < 0 then normal = add({0, 0, 0}, normal, -1) end

				local p = point.position
				vertices[i][j] = mesh:Vertex(p[1], p[2], p[3], normal[1], normal[2], normal[3], point.uv[1], point.uv[2])
				point.normal = normal
				point.by.normal = normal
				held[#held + 1] = point.by
			end
		end

		for i = 0, COLUMNS - 1 do
			for j = 0, ROWS - 1 do
				local n = rows[i][j].normal
				local a, b, c, d = vertices[i][j], vertices[i + 1][j], vertices[i + 1][j + 1], vertices[i][j + 1]
				mesh:OrientedTriangle(a, b, c, n[1], n[2], n[3])
				mesh:OrientedTriangle(a, c, d, n[1], n[2], n[3])
			end
		end
	end

	return face.BuildPolygon("eye_edge", mesh, found.skin, held)
end

return eye_edge
