local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local hair = import("lua/hair/hair.lua")
local face = import("goluwa/render3d/animation/face.lua")
local add, dot, cross, normalize = face.Add, face.Dot, face.Cross, face.Normalize
local sin, cos, rad, floor, min, max = math.sin, math.cos, math.rad, math.floor, math.min, math.max
local eyebrows = {}
-- `shape` is where the brow is painted on the face, per eye: {side, lower edge, upper edge} in millimeters from the
-- middle of the eyeball seen from the front, from the inner end to the outer. Tufts of hair lie on it, `length` long,
-- and go `angles` degrees up from the way to the outer end at the inner end, the middle and the outer end, turned
-- `gather` degrees more toward the middle line at the edges, `loose` if the inner end fades out. `lift` is how far their tips stand off the skin
local MAN = {
	{-15.5, 6.8, 11.5},
	{-12, 7.2, 14.8},
	{-6, 8, 16.2},
	{0, 9, 16.6},
	{6, 9.6, 16.4},
	{12, 9.4, 14.8},
	{17, 8, 11.6},
	{20.5, 6.4, 8.2},
}
local WOMAN = {
	{-14.5, 9.6, 12.4},
	{-10, 10, 14.8},
	{-5, 11, 16.2},
	{0, 12.2, 17.2},
	{6, 13.2, 17.6},
	{12, 12.8, 16.4},
	{17, 11, 13.6},
	{20.5, 8.8, 10.2},
}
eyebrows.Styles = {
	-- on the heads of makehuman, whose two sides are the same
	man = {
		material = "eyebrows_man",
		shape = {MAN, MAN},
		loose = true,
		tufts = 230,
		length = 5.6,
		width = 1.7,
		lift = 0.8,
		angles = {72, 24, -22},
		gather = 22,
		wild = 11,
	},
	woman = {
		material = "eyebrows_woman",
		shape = {WOMAN, WOMAN},
		loose = true,
		tufts = 210,
		length = 4.4,
		width = 1.4,
		lift = 0.45,
		angles = {62, 20, -30},
		gather = 20,
		wild = 6,
	},
	breen = {
		material = "eyebrows_breen",
		shape = {
			{
				{-13.5, 11, 16},
				{-10, 11.5, 18.5},
				{-5, 11.5, 19.6},
				{0, 11.5, 19},
				{5, 11.5, 18},
				{10, 11.7, 17},
				{15, 11.2, 13.8},
				{16.5, 11.2, 12.2},
			},
			{
				{-16.5, 10.2, 13.5},
				{-13, 11, 18},
				{-8, 11.3, 19.2},
				{0, 10.8, 19},
				{8, 10.6, 18.2},
				{12, 11, 16},
				{17, 10.4, 11.6},
			},
		},
		tufts = 76,
		length = 6.2,
		width = 2.9,
		lift = 1.5,
		angles = {74, 30, -14},
		gather = 24,
		wild = 16,
	},
	mossman = {
		material = "eyebrows_mossman",
		shape = {
			{
				{-14, 9.9, 11.6},
				{-10, 10.3, 14.1},
				{-5, 11.3, 15.8},
				{0, 12.5, 16.8},
				{5, 13.4, 17.3},
				{10, 13.7, 17.7},
				{15, 12.9, 16.2},
				{18, 10.6, 13},
				{19, 9.9, 10.9},
			},
			{
				{-12.6, 9.9, 11.2},
				{-10, 10, 13.3},
				{-5, 10.7, 15.3},
				{0, 11.7, 16.3},
				{5, 13.4, 16.6},
				{10, 13.6, 16.8},
				{15, 13.1, 14.9},
				{18.5, 11.3, 12.1},
			},
		},
		tufts = 78,
		length = 4,
		width = 2,
		lift = 0.45,
		angles = {62, 20, -30},
		gather = 20,
		wild = 6,
	},
}
local CELLS, ROWS = 8, 5
local GOLDEN = 0.6180339887
-- by name, also for the models that have them in them
eyebrows.Materials = {}

local function add_material(name, config)
	eyebrows.Materials[name] = {
		textures = {
			albedo = {"eyebrow_tufts", config},
			normal = {"eyebrow_tufts", config},
			roughness = {"eyebrow_tufts", config},
		},
		material = {
			MetallicMultiplier = 0,
			SpecularMultiplier = 0.4,
			AlphaTest = true,
			AlphaCoverage = true,
			DoubleSided = true,
			BentNormals = true,
		},
	}
	hair.AddMaterial(name, eyebrows.Materials[name])
end

add_material(
	"eyebrows_breen",
	{color = {0.25, 0.19, 0.155}, hairs = 6, thickness = 0.6, grey = 0.05}
)
-- in the color of the hair, see colors.lua
add_material(
	"eyebrows_man",
	{color = {0.9, 0.9, 0.9}, hairs = 4, thickness = 0.95, uneven = 1}
)
add_material(
	"eyebrows_woman",
	{color = {0.9, 0.9, 0.9}, hairs = 4, thickness = 0.95, uneven = 1}
)
add_material("eyebrows_mossman", {color = {0.4, 0.215, 0.14}, hairs = 5, thickness = 0.62})

local function mix(a, b, t)
	return a + (b - a) * t
end

local function sample(shape, side)
	local k = 1

	while k < #shape - 1 and shape[k + 1][1] < side do
		k = k + 1
	end

	local a, b = shape[k], shape[k + 1]
	local t = min(max((side - a[1]) / (b[1] - a[1]), 0), 1)
	return mix(a[2], b[2], t), mix(a[3], b[3], t)
end

-- the triangles of the face around an eye as they are seen from the front
local function get_surface(geometry, eye)
	local side = {eye.side[1], 0, eye.side[3]}
	side = normalize(side)
	local up = {0, 1, 0}
	local forward = cross(side, up)

	if dot(forward, eye.out) < 0 then
		forward = {-forward[1], -forward[2], -forward[3]}
	end

	local surface = {}
	local points = {}

	local function get_point(i)
		local point = points[i]

		if not point then
			local v = geometry.vertices[i]
			local p = {v.position[0], v.position[1], v.position[2]}
			local d = add(p, eye.position, -1)
			point = {
				index = i,
				position = p,
				normal = {v.normal[0], v.normal[1], v.normal[2]},
				x = dot(d, side) * 1000,
				y = dot(d, up) * 1000,
				z = dot(d, forward) * 1000,
			}
			points[i] = point
		end

		return point
	end

	for i = 0, geometry.index_count - 3, 3 do
		local a = get_point(geometry.indices[i])
		local b = get_point(geometry.indices[i + 1])
		local c = get_point(geometry.indices[i + 2])

		if
			max(a.x, b.x, c.x) > -30 and
			min(a.x, b.x, c.x) < 30 and
			max(a.y, b.y, c.y) > 0 and
			min(a.y, b.y, c.y) < 35 and
			max(a.z, b.z, c.z) > -20
		then
			local area = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)

			if math.abs(area) > 1e-6 then surface[#surface + 1] = {a, b, c, area = area} end
		end
	end

	return surface
end

-- the place on the face at x, y seen from the front: its position, its normal and what holds it, nil off the face
local function project(surface, x, y)
	local best, best_z, b1, b2, b3

	for _, triangle in ipairs(surface) do
		local a, b, c = triangle[1], triangle[2], triangle[3]
		local w1 = ((b.x - x) * (c.y - y) - (c.x - x) * (b.y - y)) / triangle.area
		local w2 = ((c.x - x) * (a.y - y) - (a.x - x) * (c.y - y)) / triangle.area
		local w3 = 1 - w1 - w2

		if w1 >= -1e-6 and w2 >= -1e-6 and w3 >= -1e-6 then
			local z = a.z * w1 + b.z * w2 + c.z * w3

			if not best or z > best_z then
				best, best_z, b1, b2, b3 = triangle, z, w1, w2, w3
			end
		end
	end

	if not best then return end

	local a, b, c = best[1], best[2], best[3]
	local position = add(add(add({0, 0, 0}, a.position, b1), b.position, b2), c.position, b3)
	local normal = normalize(add(add(add({0, 0, 0}, a.normal, b1), b.normal, b2), c.normal, b3))
	return position, normal, {{a.index, b1}, {b.index, b2}, {c.index, b3}}
end

-- returns a mesh for a face (face.Find) with the skin and the flexes of what it lies on: each
-- of its vertices is held by the place on the face it is above
-- With a reference, the same face with another shape, the style is made for that one and its places are taken over
function eyebrows.BuildOn(found, style, reference)
	style = eyebrows.Styles[style]
	local mesh = MeshBuilder.New()
	local held = {}
	local seed = 1

	local function random(low, high)
		seed = (seed * 16807) % 2147483647
		return low + (high - low) * seed / 2147483647
	end

	local vertices_of_face = found.geometry.vertices

	-- the same place on this face as on the reference
	local function move(by)
		local position, normal = {0, 0, 0}, {0, 0, 0}

		for _, entry in ipairs(by) do
			local v = vertices_of_face[entry[1]]
			position = add(position, {v.position[0], v.position[1], v.position[2]}, entry[2])
			normal = add(normal, {v.normal[0], v.normal[1], v.normal[2]}, entry[2])
		end

		return position, normalize(normal)
	end

	for k, eye in ipairs(found.eyes) do
		local surface = get_surface((reference or found).geometry, reference and reference.eyes[k] or eye)
		local shape = style.shape[eye.index]
		local first, last = shape[1][1], shape[#shape][1]

		for i = 1, style.tufts do
			-- thinner toward the inner end
			local along = min(max((i - 0.5 + random(-0.5, 0.5)) / style.tufts, 0), 1) ^ 0.86
			-- and at the upper and lower edges
			local across = (i * GOLDEN) % 1
			across = mix(across, 0.5 + 4 * (across - 0.5) ^ 3, 0.4) + random(-0.08, 0.08)
			-- the inner end has no edge: fewer hairs, that are shorter and less in order
			local loose = style.loose and max(1 - along / 0.25, 0) or 0
			local x = mix(first, last, along) + (style.loose and random(-1, 1) * 1.5 * loose or 0)
			local low, high = sample(shape, x)
			-- hair that goes up starts lower
			local y = mix(low, high, 0.04 + 0.78 * across)
			local inner, middle, outer = style.angles[1], style.angles[2], style.angles[3]
			local angle = along < 0.4 and
				mix(inner, middle, (along / 0.4) ^ 0.7) or
				mix(middle, outer, (along - 0.4) / 0.6)
			angle = rad(
				angle + (
						0.5 - across
					) * 2 * style.gather + random(-1, 1) * style.wild * (
						1 + 1.2 * loose
					)
			)
			local thin = min(1, (high - low) / 4)
			local length = style.length * mix(0.55, 1, thin) * random(0.7, 1.1) * (1 - 0.35 * loose)
			local width = style.width * mix(0.6, 1, thin) * random(0.8, 1.15)
			local bend = rad(random(-10, 22))
			local lift = style.lift * random(0.35, 1)
			local roll = random(-0.18, 0.18)
			local cell = floor(random(0, CELLS - 0.001))
			local vertices = {}
			local px, py = x, y

			for j = 0, ROWS do
				local v = j / ROWS
				-- it bends down toward the outer end as it goes
				local a = angle - bend * v
				local dx, dy = cos(a), sin(a)

				if j > 0 then px, py = px + dx * length / ROWS, py + dy * length / ROWS end

				for k = 0, 1 do
					local s = k - 0.5
					local position, normal, by = project(surface, px - dy * s * width, py + dx * s * width)

					if not position then
						vertices = nil

						break
					end

					if reference then position, normal = move(by) end

					local height = 0.12 + lift * sin(v * 2.1) + roll * s * width * v
					local p = add(position, normal, max(height, 0.08) / 1000)
					vertices[#vertices + 1] = mesh:Vertex(
						p[1],
						p[2],
						p[3],
						normal[1],
						normal[2],
						normal[3],
						(cell + 0.03 + 0.94 * k) / CELLS,
						0.01 + 0.98 * v
					)
					held[#held + 1] = by
					held[#held].normal = normal
				end

				if not vertices then break end
			end

			if vertices and (i * GOLDEN * 7) % 1 >= loose * 0.45 then
				local n = held[#held].normal

				for j = 0, ROWS - 1 do
					local a, b, c, d = vertices[j * 2 + 1], vertices[j * 2 + 2], vertices[j * 2 + 3], vertices[j * 2 + 4]
					mesh:OrientedTriangle(a, b, d, n[1], n[2], n[3])
					mesh:OrientedTriangle(a, d, c, n[1], n[2], n[3])
				end
			end
		end
	end

	return face.BuildPolygon("eyebrows", mesh, found.skin, held)
end

-- the same for the model of a visual, and the material
function eyebrows.Build(visual, skeleton, style)
	local found = face.Find(visual, skeleton)

	if not found then return end

	return eyebrows.BuildOn(found, style),
	hair.GetMaterial(eyebrows.Styles[style].material)
end

return eyebrows
