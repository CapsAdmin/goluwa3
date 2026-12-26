local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local hair = import("lua/hair/hair.lua")
local face = import("goluwa/render3d/animation/face.lua")
local add, dot, cross, normalize = face.Add, face.Dot, face.Cross, face.Normalize
local sin, rad, floor, min, max, sqrt = math.sin, math.rad, math.floor, math.min, math.max, math.sqrt
local beard = {}
-- a beard is laid out on the texture of the face, where it is painted. The uv is stretched so that a step is as long in
-- both directions, `aspect` is width by height. `areas` are the outlines hair grows in, with the density of
-- each. `guides` say how it grows around them, for one half of the face, the other half is mirrored at `middle`:
-- {u, v, the way it goes on the texture, length and how far it stands off in millimeters}. `brown` are spots with
-- hair that has kept its color: {u, v, radius, amount}. `layers` grow over each other in every area: a dense short one
-- that hides the skin and is darker, as little light gets there, below the longer hair. The densities are multiplied
-- to tufts per square centimeter
beard.Styles = {
	breen = {
		material = "beard_breen",
		aspect = 2,
		middle = 0.535,
		layers = {
			{density = 1.2, length = 0.65, lift = 0.4, light = 0.6},
			{density = 1.3, length = 1, lift = 1.5, light = 1.1},
		},
		width = 4,
		wild = 13,
		gather = 15,
		areas = {
			{
				density = 20,
				edge = 0.009,
				-- the moustache, down to the lip and around the corner of the mouth
				{0.500, 0.618},
				{0.535, 0.626},
				{0.570, 0.618},
				{0.605, 0.638},
				{0.626, 0.680},
				{0.640, 0.740},
				{0.624, 0.735},
				{0.612, 0.702},
				{0.580, 0.680},
				{0.535, 0.672},
				{0.490, 0.680},
				{0.458, 0.702},
				{0.446, 0.735},
				{0.430, 0.740},
				{0.444, 0.680},
				{0.465, 0.638},
			},
			{
				density = 21,
				edge = 0.03,
				-- below the lip
				{0.446, 0.738},
				{0.475, 0.735},
				{0.505, 0.722},
				{0.535, 0.718},
				{0.565, 0.722},
				{0.595, 0.735},
				{0.624, 0.738},
				-- along the cheek up to the ear
				{0.642, 0.745},
				{0.660, 0.768},
				{0.695, 0.755},
				{0.725, 0.728},
				{0.745, 0.690},
				{0.755, 0.620},
				{0.752, 0.540},
				{0.735, 0.440},
				{0.728, 0.380},
				{0.775, 0.380},
				{0.785, 0.460},
				{0.790, 0.560},
				{0.805, 0.620},
				{0.818, 0.680},
				{0.812, 0.730},
				-- below the jaw to the other ear
				{0.760, 0.790},
				{0.700, 0.860},
				{0.630, 0.905},
				{0.535, 0.925},
				{0.440, 0.905},
				{0.370, 0.860},
				{0.310, 0.800},
				{0.258, 0.740},
				{0.248, 0.690},
				{0.262, 0.620},
				{0.275, 0.560},
				{0.280, 0.460},
				{0.290, 0.380},
				{0.335, 0.380},
				{0.328, 0.440},
				{0.310, 0.540},
				{0.308, 0.620},
				{0.318, 0.690},
				{0.342, 0.728},
				{0.375, 0.755},
				{0.410, 0.768},
				{0.428, 0.745},
			},
			{
				density = 24,
				edge = 0.006,
				-- right below the lip from corner to corner, short and dense
				{0.448, 0.722},
				{0.462, 0.706},
				{0.485, 0.700},
				{0.510, 0.703},
				{0.535, 0.707},
				{0.560, 0.703},
				{0.585, 0.700},
				{0.608, 0.706},
				{0.622, 0.722},
				{0.620, 0.775},
				{0.535, 0.765},
				{0.450, 0.775},
			},
		},
		guides = {
			{0.535, 0.640, 0, 1, 6, 1.6},
			{0.560, 0.645, 0.45, 1, 7, 1.8},
			{0.590, 0.665, 0.8, 1, 8, 1.8},
			{0.620, 0.700, 0.35, 1, 8, 1.6},
			{0.535, 0.672, 0, 1, 3, 1.4},
			{0.580, 0.680, 0.35, 1, 3, 1.4},
			{0.632, 0.740, -0.05, 1, 9, 1.8},
			{0.535, 0.725, 0, 1, 4, 1},
			{0.590, 0.740, -0.1, 1, 5, 1.2},
			{0.535, 0.800, 0, 1, 15, 4},
			{0.610, 0.800, -0.05, 1, 14, 3.6},
			{0.535, 0.880, 0, 1, 15, 3.6},
			{0.660, 0.810, 0.25, 1, 10, 2.4},
			{0.720, 0.780, 0.4, 1, 9, 2.2},
			{0.780, 0.700, 0.35, 1, 8, 1.9},
			{0.770, 0.580, 0.12, 1, 7, 1.5},
			{0.755, 0.420, 0.05, 1, 7, 1.2},
		},
		brown = {
			{0.535, 0.632, 0.045, 0.75},
			{0.500, 0.632, 0.035, 0.6},
			{0.570, 0.632, 0.035, 0.6},
		},
	},
}
local CELLS, ROWS = 8, 4
-- the triangles of the face are looked up by where they are on its texture
local GRID = 64
local BROWN = {0.42, 0.29, 0.2}
hair.AddMaterial(
	"beard_breen",
	{
		textures = {
			albedo = {"beard_tufts", {}},
			normal = {"beard_tufts", {}},
			roughness = {"beard_tufts", {}},
		},
		material = {
			MetallicMultiplier = 0,
			SpecularMultiplier = 0.4,
			AlphaTest = true,
			AlphaCoverage = true,
			DoubleSided = true,
			BentNormals = true,
			VertexTint = true,
		},
	}
)

local function mix(a, b, t)
	return a + (b - a) * t
end

-- whether a place is in an outline and how far it is from its edge
local function look_up_area(area, u, v, aspect)
	local inside, distance = false, math.huge

	for i, a in ipairs(area) do
		local b = area[i % #area + 1]

		if (a[2] > v) ~= (b[2] > v) and u < (b[1] - a[1]) * (v - a[2]) / (b[2] - a[2]) + a[1] then
			inside = not inside
		end

		local ex, ey = (b[1] - a[1]) * aspect, b[2] - a[2]
		local px, py = (u - a[1]) * aspect, v - a[2]
		local t = min(max((px * ex + py * ey) / (ex * ex + ey * ey), 0), 1)
		distance = min(distance, sqrt((px - ex * t) ^ 2 + (py - ey * t) ^ 2))
	end

	return inside, distance
end

local function get_growth(style, u, v)
	local side = u < style.middle and -1 or 1
	u = style.middle + (u - style.middle) * side
	local x, y, length, lift, total = 0, 0, 0, 0, 0

	for _, guide in ipairs(style.guides) do
		local dx, dy = (u - guide[1]) * style.aspect, v - guide[2]
		local weight = 1 / (dx * dx + dy * dy + 1e-4) ^ 1.5
		local size = sqrt(guide[3] ^ 2 + guide[4] ^ 2)
		x, y = x + guide[3] / size * weight, y + guide[4] / size * weight
		length, lift = length + guide[5] * weight, lift + guide[6] * weight
		total = total + weight
	end

	-- the halves meet in the middle
	x = x * min((u - style.middle) / 0.012, 1)
	local size = sqrt(x * x + y * y)
	return x / size * side, y / size, length / total, lift / total
end

local function get_brown(style, u, v)
	local amount = 0

	for _, spot in ipairs(style.brown) do
		local d = sqrt(((u - spot[1]) * style.aspect) ^ 2 + (v - spot[2]) ^ 2) / spot[3]
		amount = max(amount, spot[4] * max(1 - d * d, 0))
	end

	return amount
end

-- the triangles of the face that are on its texture near an outline
local function get_surface(geometry, areas)
	local surface = {triangles = {}}
	local low_u, high_u, low_v, high_v = 1, 0, 1, 0

	for _, area in ipairs(areas) do
		for _, point in ipairs(area) do
			low_u, high_u = min(low_u, point[1]), max(high_u, point[1])
			low_v, high_v = min(low_v, point[2]), max(high_v, point[2])
		end
	end

	for i = 0, geometry.index_count - 3, 3 do
		local triangle = {}

		for k = 0, 2 do
			local index = geometry.indices[i + k]
			local v = geometry.vertices[index]
			triangle[k + 1] = {
				index = index,
				u = v.uv[0],
				v = v.uv[1],
				position = {v.position[0], v.position[1], v.position[2]},
				normal = {v.normal[0], v.normal[1], v.normal[2]},
			}
		end

		local a, b, c = triangle[1], triangle[2], triangle[3]
		triangle.low_u, triangle.high_u = min(a.u, b.u, c.u), max(a.u, b.u, c.u)
		triangle.low_v, triangle.high_v = min(a.v, b.v, c.v), max(a.v, b.v, c.v)
		triangle.area = (b.u - a.u) * (c.v - a.v) - (c.u - a.u) * (b.v - a.v)

		if
			triangle.high_u > low_u and
			triangle.low_u < high_u and
			triangle.high_v > low_v and
			triangle.low_v < high_v and
			math.abs(triangle.area) > 1e-9
		then
			-- square centimeters
			local side = cross(add(b.position, a.position, -1), add(c.position, a.position, -1))
			triangle.skin = sqrt(dot(side, side)) / 2 * 10000
			list.insert(surface.triangles, triangle)

			for y = floor(triangle.low_v * GRID), floor(triangle.high_v * GRID) do
				for x = floor(triangle.low_u * GRID), floor(triangle.high_u * GRID) do
					local key = y * GRID + x
					surface[key] = surface[key] or {}
					list.insert(surface[key], triangle)
				end
			end
		end
	end

	return surface
end

-- the place on the face at u, v of its texture. The inside of the mouth can share it, the outermost is taken
local function find_place(surface, u, v)
	local best, b1, b2, b3
	local best_distance = -1

	for _, triangle in ipairs(surface[floor(v * GRID) * GRID + floor(u * GRID)] or {}) do
		if
			u >= triangle.low_u and
			u <= triangle.high_u and
			v >= triangle.low_v and
			v <= triangle.high_v
		then
			local a, b, c = triangle[1], triangle[2], triangle[3]
			local w1 = ((b.u - u) * (c.v - v) - (c.u - u) * (b.v - v)) / triangle.area
			local w2 = ((c.u - u) * (a.v - v) - (a.u - u) * (c.v - v)) / triangle.area
			local w3 = 1 - w1 - w2

			if w1 >= -1e-6 and w2 >= -1e-6 and w3 >= -1e-6 then
				local distance = a.position[1] ^ 2 + a.position[3] ^ 2

				if distance > best_distance then
					best, best_distance, b1, b2, b3 = triangle, distance, w1, w2, w3
				end
			end
		end
	end

	if not best then return end

	local a, b, c = best[1], best[2], best[3]
	return {
		position = add(add(add({0, 0, 0}, a.position, b1), b.position, b2), c.position, b3),
		normal = normalize(add(add(add({0, 0, 0}, a.normal, b1), b.normal, b2), c.normal, b3)),
		triangle = best,
		by = {{a.index, b1}, {b.index, b2}, {c.index, b3}},
	}
end

-- returns a mesh for the model of a visual with the skin and the flexes of the face: a tuft is held by the
-- place it grows from
function beard.Build(visual, skeleton, style)
	local found = face.Find(visual, skeleton)

	if not found then return end

	style = beard.Styles[style]
	local surface = get_surface(found.geometry, style.areas)
	local mesh = MeshBuilder.New()
	local held = {}
	local seed = 7

	local function random(low, high)
		seed = (seed * 16807) % 2147483647
		return low + (high - low) * seed / 2147483647
	end

	local function add_tuft(place, u, v, near, layer)
		local x, y, length, lift = get_growth(style, u, v)
		local step = 0.004
		local ahead = find_place(surface, u + x * step / style.aspect, v + y * step)

		if not ahead then return end

		local n = place.normal
		local way = add(ahead.position, place.position, -1)
		way = normalize(add(way, n, -dot(way, n)))
		-- turned a bit at random
		local across = cross(n, way)
		-- and neighbors gather, those of a clump have a tone of their own
		local a, b = u * style.aspect * 95, v * 95
		local clump = sin(a + 1.7 * sin(b * 0.55 + 0.8)) * math.cos(b * 0.7 + 1.3 * sin(a * 0.6))
		local gather = math.cos(a + 1.7 * sin(b * 0.55 + 0.8)) * math.cos(b * 0.7 + 1.3 * sin(a * 0.6))
		local turn = rad(random(-1, 1) * style.wild + gather * style.gather)
		way = normalize(add(add({0, 0, 0}, way, math.cos(turn)), across, sin(turn)))
		across = cross(n, way)
		-- short at the edges
		local size = mix(0.45, 1, near) * random(0.7, 1.12)
		length = length * size * layer.length
		lift = lift * size * random(0.5, 1.15) * layer.lift
		local width = style.width * mix(0.7, 1, near) * random(0.8, 1.2)
		local roll = random(-0.3, 0.3)
		local side_bend = random(-0.12, 0.12) * length
		local cell = floor(random(0, CELLS - 0.001))
		local brown = random(0, 1) < get_brown(style, u, v) and random(0.7, 1) or 0
		local bright = random(0.8, 1.05) * mix(1, layer.light, near) * (1 + 0.16 * clump)
		lift = lift * (1 + 0.3 * clump)
		local vertices = {}

		for j = 0, ROWS do
			local t = j / ROWS
			-- it leaves the skin and lies down again toward the tip
			local height = 0.1 + lift * sin(t * 1.9)
			local center = add(place.position, way, (length * t - 0.6) / 1000)
			center = add(center, across, side_bend * t * t / 1000)
			-- less light gets to the roots, where the beard is dense
			local light = bright * mix(mix(0.95, 0.5, near), 1, min(t * 1.7, 1))
			mesh:SetColor(
				light * mix(1, BROWN[1], brown),
				light * mix(1, BROWN[2], brown),
				light * mix(1, BROWN[3], brown)
			)

			for k = 0, 1 do
				local s = k - 0.5
				local p = add(center, across, s * width / 1000)
				p = add(p, n, (height + roll * s * width * t) / 1000)
				-- rounded, so that a tuft is not lit like a flat card
				local normal = normalize(add(add(n, across, s * 0.7), way, 0.15))
				vertices[#vertices + 1] = mesh:Vertex(
					p[1],
					p[2],
					p[3],
					normal[1],
					normal[2],
					normal[3],
					(cell + 0.03 + 0.94 * k) / CELLS,
					0.01 + 0.98 * t
				)
				held[#held + 1] = place.by
			end
		end

		for j = 0, ROWS - 1 do
			local a, b, c, d = vertices[j * 2 + 1], vertices[j * 2 + 2], vertices[j * 2 + 3], vertices[j * 2 + 4]
			mesh:OrientedTriangle(a, b, d, n[1], n[2], n[3])
			mesh:OrientedTriangle(a, d, c, n[1], n[2], n[3])
		end
	end

	-- as many as there is skin, not by the size on the texture, which is stretched over the chin
	for _, area in ipairs(style.areas) do
		for _, layer in ipairs(style.layers) do
			local left = 0

			for _, triangle in ipairs(surface.triangles) do
				local a, b, c = triangle[1], triangle[2], triangle[3]
				left = left + triangle.skin * area.density * layer.density

				while left > 0 do
					left = left - 1
					local x, y = sqrt(random(0, 1)), random(0, 1)
					local w1, w2, w3 = 1 - x, x * (1 - y), x * y
					local u = a.u * w1 + b.u * w2 + c.u * w3
					local v = a.v * w1 + b.v * w2 + c.v * w3
					local inside, distance = look_up_area(area, u, v, style.aspect)

					if inside then
						local place = find_place(surface, u, v)
						local near = min(distance / area.edge, 1)

						-- and thinner at the edges
						if
							place and
							place.triangle == triangle and
							random(0, 1) < 0.12 + 0.88 * near
						then
							add_tuft(place, u, v, near, layer)
						end
					end
				end
			end
		end
	end

	return face.BuildPolygon("beard", mesh, found.skin, held),
	hair.GetMaterial(style.material)
end

return beard
