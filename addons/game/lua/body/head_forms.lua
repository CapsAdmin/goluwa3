-- what the heads of makehuman lack: the forms between those of its few points and the pores of the skin, and a round outline
local Vec3 = import("goluwa/structs/vec3.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local head_forms = {}
-- on the texture of the head (head_skin.lua), whose pixels are 0.45 millimeters: how far off the middle of the face, how far down it, how
-- wide and how high it is, and how far it stands out in millimeters. What
-- adds to it: male, weight (of what is above the middle), old, and by for its slider
local FORMS = {
	{"brow", 44, 366, 34, 11, 0.5, male = 1.1, slider = "brows_ridge", by = 0.9},
	{
		"between the brows",
		0,
		372,
		13,
		13,
		0.2,
		male = 0.5,
		slider = "brows_ridge",
		by = 0.4,
	},
	{"root of the nose", 0, 398, 9, 12, -0.6, slider = "brows_ridge", by = -0.4},
	{"forehead", 42, 300, 32, 26, 0.7},
	{"temple", 128, 372, 24, 34, -1.3, weight = 1},
	{"below the eye", 48, 430, 17, 7, -0.9, turn = 0.35, old = -0.8},
	{"cheekbone", 98, 446, 34, 17, 1.5, turn = -0.25},
	{
		"below the cheekbone",
		100,
		512,
		25,
		30,
		-1.7,
		weight = 2.6,
		old = -0.8,
		slider = "cheeks_hollow",
		by = -1.4,
	},
	{"cheek next to the nose", 56, 480, 15, 24, 0.8, weight = 0.6},
	{"fold of the cheek", 38, 520, 5.5, 26, -0.8, turn = -0.45, old = -0.7},
	{"corner of the mouth", 51, 553, 7, 9, 0.7},
	{"below the corner of the mouth", 39, 582, 8, 14, -0.8, turn = 0.2, old = -0.5},
	{"groove of the upper lip", 0, 508, 4.5, 11, -0.7},
	{"next to the groove", 9, 508, 4, 12, 0.35},
	{"above the chin", 0, 596, 22, 6, -0.9},
	{"chin", 0, 624, 21, 17, 0.8, male = 0.45},
	{
		"muscle of the jaw",
		142,
		556,
		22,
		38,
		0.6,
		male = 1.1,
		slider = "chin_jaw_muscle",
		by = 1.2,
	},
	{
		"before the muscle of the jaw",
		100,
		585,
		18,
		26,
		-0.7,
		weight = 1.2,
		slider = "cheeks_hollow",
		by = -0.5,
	},
}
-- how much of them there is
local STRENGTH = 2.5
-- how much each differs between people, on top of its slider
local VARIATION = 0.4

-- the forms of a build: {form, how far it stands out}
local function get_forms(build)
	local more = {
		male = build.body == "male" and 1 or 0,
		weight = math.max((build.weight or 0.5) - 0.5, 0) * 2,
		old = face_shapes.Get(build, "age"),
	}
	local strength = STRENGTH * (1 + face_shapes.Get(build, "head_forms") * 0.8)
	local out = {}

	for i, form in ipairs(FORMS) do
		local amount = form[6]

		for key, by in pairs(more) do
			amount = amount + (form[key] or 0) * by
		end

		if form.slider then
			amount = amount + face_shapes.Get(build, form.slider) * form.by
		end

		amount = amount * (1 + face_shapes.GetVariation(build, form[1]) * VARIATION)
		out[i] = {form, amount * strength, math.cos(form.turn or 0), math.sin(form.turn or 0)}
	end

	return out
end

-- how far each of places stands out, in meters: {[vertex] = height}. places has {how far off the middle, how far down} of those on the
-- face
function head_forms.GetHeights(places, build)
	local forms, out = get_forms(build), {}

	for i, place in pairs(places) do
		local height = 0

		for _, entry in ipairs(forms) do
			local form, c, s = entry[1], entry[3], entry[4]
			local x, y = place[1] - form[2], place[2] - form[3]
			local across, down = (x * c + y * s) / form[4], (y * c - x * s) / form[5]
			local d = across * across + down * down

			if d < 9 then height = height + entry[2] * math.exp(-d) end
		end

		if height ~= 0 then out[i] = height * 0.001 end
	end

	return out
end

-- moves the points of a shape
function head_forms.Sculpt(positions, normals, places, build)
	for i, height in pairs(head_forms.GetHeights(places, build)) do
		positions[i] = positions[i] + normals[i] * height
	end
end

-- how far the middle of an edge is off the line between its ends when the surface goes through both as their normals say
local function get_bulge(a, b, na, nb)
	local way = b - a
	local bulge = (na * way:GetDot(na) - nb * way:GetDot(nb)) * (-0.125)
	local most, length = way:GetLength() * 0.12, bulge:GetLength()
	return length > most and bulge * (most / length) or bulge
end

-- what does not depend on where the vertices are, by the faces, which are those of all builds
local plans = setmetatable({}, {__mode = "k"})

local function get_name(vertex)
	return vertex.b and vertex.a .. ":" .. vertex.b .. ":" .. vertex.t or tostring(vertex.a)
end

local function get_edge(a, b)
	local x, y = get_name(a), get_name(b)
	return x < y and x .. "|" .. y or y .. "|" .. x
end

local function mix(...)
	local vertex = {mix = {...}, u = 0, v = 0}

	for _, other in ipairs(vertex.mix) do
		vertex.u, vertex.v = vertex.u + other.u / #vertex.mix, vertex.v + other.v / #vertex.mix
	end

	return vertex
end

-- olds: the vertices that were there, edges: those in the middle of an edge, centers: those of the faces with the ones around them,
-- faces: four for each corner of theirs. is_rim is true for the edges where another mesh goes on
local function get_plan(faces)
	if plans[faces] then return plans[faces] end

	local plan = {faces = {}, olds = {}, edges = {}, centers = {}, is_rim = {}}
	local uses, is_known, middles = {}, {}, {}

	for _, face in ipairs(faces) do
		for i, vertex in ipairs(face) do
			local edge = get_edge(vertex, face[i % #face + 1])
			uses[edge] = (uses[edge] or 0) + 1

			if not is_known[vertex] then
				is_known[vertex] = true
				table.insert(plan.olds, vertex)
			end
		end
	end

	for _, face in ipairs(faces) do
		local edges = {}

		for i, a in ipairs(face) do
			local b = face[i % #face + 1]
			local vertex = middles[a] and middles[a][b] or middles[b] and middles[b][a]

			if not vertex then
				vertex = mix(a, b)
				middles[a] = middles[a] or {}
				middles[a][b] = vertex
				table.insert(plan.edges, vertex)
				plan.is_rim[vertex] = uses[get_edge(a, b)] == 1
			end

			edges[i] = vertex
		end

		local center = mix(unpack(face))
		table.insert(plan.centers, {vertex = center, edges = edges})

		for i, a in ipairs(face) do
			table.insert(plan.faces, {a, edges[i], center, edges[(i - 2) % #face + 1]})
		end
	end

	plans[faces] = plan
	return plan
end

-- faces with four for each corner of theirs. What was there stays where it is. New vertices have mix, the ones they are between. Returns
-- the faces and {[vertex] = {position, normal}}
function head_forms.Refine(faces, get_place)
	local plan = get_plan(faces)
	local made = {}

	for _, vertex in ipairs(plan.olds) do
		made[vertex] = {get_place(vertex)}
	end

	for _, vertex in ipairs(plan.edges) do
		local a, b = made[vertex.mix[1]], made[vertex.mix[2]]
		local p = (a[1] + b[1]) * 0.5

		-- another mesh goes on at the rim
		if not plan.is_rim[vertex] then
			p = p + get_bulge(a[1], b[1], a[2], b[2])
		end

		made[vertex] = {p, (a[2] + b[2]):GetNormalized()}
	end

	for _, center in ipairs(plan.centers) do
		local count, p, n = #center.edges, Vec3(), Vec3()

		for i, edge in ipairs(center.edges) do
			p = p + made[edge][1] * (2 / count) - made[center.vertex.mix[i]][1] * (1 / count)
			n = n + made[edge][2]
		end

		made[center.vertex] = {p, n:GetNormalized()}
	end

	return plan.faces, made
end

return head_forms
