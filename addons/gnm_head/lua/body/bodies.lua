local ffi = require("ffi")
local distance_grid = import("goluwa/render3d/model/distance_grid.lua")
local fitting = import("lua/body/fitting.lua")
local body_model = import("lua/gnm/body_model.lua")
local figure = import("lua/gnm/figure.lua")
local shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local abs, sqrt, max, min = math.abs, math.sqrt, math.max, math.min
-- the bodies that clothes are made on: the typical man and woman (figure.lua), cut into a trunk, a neck, an arm and a leg, each
-- a distance field of its own. What is worn is moved from there to any build (fitting.lua)
local bodies = {}
-- that of an outfit that names none
bodies.Default = "male"
local CELL = 0.009
-- how much room there is around a part in its grid
local MARGIN = 0.05
-- a smooth union of two parts is thicker where they meet, so each gets thinner towards there. That is for the softness
-- that clothes join their own parts with
local SOFT = 0.032
local made = {}

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

bodies.IsAvailable = body_model.IsAvailable

local function mix(a, b, t)
	local out = {}

	for i = 1, 6 do
		out[i] = a[i] + (b[i] - a[i]) * t
	end

	return out
end

-- cuts faces, lists of vertices {x, y, z, and the normal}, where distance(x, y, z) is 0. Returns those above and below, and the new
-- vertices there as keys
local function cut(faces, distance)
	local distances, between, fresh = {}, {}, {}

	local function get_distance(v)
		distances[v] = distances[v] or distance(v[1], v[2], v[3])
		return distances[v]
	end

	-- the same vertex for both faces at an edge
	local function get_between(a, b)
		if between[b] and between[b][a] then return between[b][a] end

		between[a] = between[a] or {}

		if not between[a][b] then
			local from, to = get_distance(a), get_distance(b)
			between[a][b] = mix(a, b, from / (from - to))
			fresh[between[a][b]] = true
		end

		return between[a][b]
	end

	local above, below = {}, {}

	for _, face in ipairs(faces) do
		local inside, outside = {}, {}

		for i, v in ipairs(face) do
			local other = face[i % #face + 1]
			local is_inside = get_distance(v) > 0
			table.insert(is_inside and inside or outside, v)

			if is_inside ~= (get_distance(other) > 0) then
				local v = get_between(v, other)
				table.insert(inside, v)
				table.insert(outside, v)
			end
		end

		if inside[3] then above[#above + 1] = inside end

		if outside[3] then below[#below + 1] = outside end
	end

	return above, below, fresh
end

-- the faces that hang together with the one nearest to a place, and the others
local function take_connected(faces, place)
	local by_vertex, nearest, distance = {}, nil, math.huge

	for _, face in ipairs(faces) do
		for _, v in ipairs(face) do
			by_vertex[v] = by_vertex[v] or {}
			table.insert(by_vertex[v], face)
			local d = (v[1] - place[1]) ^ 2 + (v[2] - place[2]) ^ 2 + (v[3] - place[3]) ^ 2

			if d < distance then nearest, distance = v, d end
		end
	end

	local seen, todo = {}, {unpack(by_vertex[nearest])}

	while todo[1] do
		local face = table.remove(todo)

		if not seen[face] then
			seen[face] = true

			for _, v in ipairs(face) do
				for _, other in ipairs(by_vertex[v]) do
					if not seen[other] then todo[#todo + 1] = other end
				end
			end
		end
	end

	local own, rest = {}, {}

	for _, face in ipairs(faces) do
		table.insert(seen[face] and own or rest, face)
	end

	return own, rest
end

-- the edges of each hole: lists of {vertex, vertex}
local function get_loops(open)
	local after, loops, seen = {}, {}, {}

	for _, edge in ipairs(open) do
		after[edge[1]] = edge
	end

	for _, edge in ipairs(open) do
		local loop = {}

		while not seen[edge[1]] do
			seen[edge[1]] = true
			loop[#loop + 1] = edge
			edge = after[edge[2]]
		end

		if loop[1] then loops[#loops + 1] = loop end
	end

	return loops
end

-- the distance from a part with holes where it was cut. Each cut has the vertices there and what closes the holes: it goes
-- on in the direction out through rings of {how far, how wide}
local function make_field(faces, cuts)
	local ids, positions, triangles = {}, {}, {}

	local function add(x, y, z)
		positions[#positions + 1] = {x, y, z}
		return #positions - 1
	end

	local function add_triangle(a, b, c)
		triangles[#triangles + 1] = {a, b, c}
	end

	local edges = {}

	for _, face in ipairs(faces) do
		for i, v in ipairs(face) do
			edges[v] = edges[v] or {}
			edges[v][face[i % #face + 1]] = true
		end
	end

	-- an edge with a face on one side only
	local open = {}

	for _, face in ipairs(faces) do
		for i, a in ipairs(face) do
			local b = face[i % #face + 1]

			if not (edges[b] and edges[b][a]) then open[#open + 1] = {a, b} end
		end
	end

	for _, face in ipairs(faces) do
		for _, v in ipairs(face) do
			if not ids[v] then
				local nearest = math.huge

				for _, edge in ipairs(open) do
					local o = edge[1]
					nearest = min(nearest, (v[1] - o[1]) ^ 2 + (v[2] - o[2]) ^ 2 + (v[3] - o[3]) ^ 2)
				end

				local thinner = SOFT / 4 * (1 - smoothstep(0, SOFT, sqrt(nearest)))
				ids[v] = add(v[1] - v[4] * thinner, v[2] - v[5] * thinner, v[3] - v[6] * thinner)
			end
		end

		for i = 3, #face do
			add_triangle(ids[face[1]], ids[face[i - 1]], ids[face[i]])
		end
	end

	for _, own in ipairs(get_loops(open)) do
		local cut
		local middle = {0, 0, 0}

		for _, other in ipairs(cuts) do
			if other.vertices[own[1][1]] then cut = other end
		end

		for _, edge in ipairs(own) do
			local p = positions[ids[edge[1]] + 1]

			for k = 1, 3 do
				middle[k] = middle[k] + p[k] / #own
			end
		end

		local last = ids

		for _, ring in ipairs(cut.rings) do
			local next_ids = {}

			for _, edge in ipairs(own) do
				local p = positions[ids[edge[1]] + 1]
				local at = {}

				for k = 1, 3 do
					at[k] = middle[k] + (p[k] - middle[k]) * ring[2] + cut.out[k] * ring[1]
				end

				next_ids[edge[1]] = add(unpack(at))
			end

			for _, edge in ipairs(own) do
				local a, b = edge[1], edge[2]
				add_triangle(last[b], last[a], next_ids[a])
				add_triangle(last[b], next_ids[a], next_ids[b])
			end

			last = next_ids
		end

		local far = cut.rings[#cut.rings][1] * 1.1
		local tip = add(
			middle[1] + cut.out[1] * far,
			middle[2] + cut.out[2] * far,
			middle[3] + cut.out[3] * far
		)

		for _, edge in ipairs(own) do
			add_triangle(last[edge[2]], last[edge[1]], tip)
		end
	end

	local low, high = {math.huge, math.huge, math.huge}, {-math.huge, -math.huge, -math.huge}
	local p = ffi.new("double[?]", #positions * 3)

	for i, position in ipairs(positions) do
		for k = 1, 3 do
			p[(i - 1) * 3 + k - 1] = position[k]
			low[k], high[k] = min(low[k], position[k]), max(high[k], position[k])
		end
	end

	local corners = ffi.new("int32_t[?]", #triangles * 3)

	for i, triangle in ipairs(triangles) do
		for k = 1, 3 do
			corners[(i - 1) * 3 + k - 1] = triangle[k]
		end
	end

	-- the left is the same as the right
	low[3] = max(low[3], 0)
	return distance_grid.New{
		positions = p,
		triangles = corners,
		count = #triangles,
		min = {low[1] - MARGIN, low[2] - MARGIN, low[3] - MARGIN},
		max = {high[1] + MARGIN, high[2] + MARGIN, high[3] + MARGIN},
		cell = CELL,
	}
end

-- the distance from a plane through a place, and which way it gets larger
local function plane(at, x, y, z)
	local length = sqrt(x * x + y * y + z * z)
	x, y, z = x / length, y / length, z / length
	return function(px, py, pz)
		return (px - at[1]) * x + (py - at[2]) * y + (pz - at[3]) * z
	end,
	{x, y, z}
end

local function reversed(direction)
	return {-direction[1], -direction[2], -direction[3]}
end

local function get_faces(source, base)
	local vertices, faces = {}, {}

	for corner = 0, source.header.faces.body * 4 - 1, 4 do
		local face = {}

		for k = 0, 3 do
			local i = source.faces[corner + k]

			if not vertices[i] then
				local p, n = base.positions[i], base.normals[i]
				vertices[i] = {p.x, p.y, p.z, n.x, n.y, n.z}
			end

			face[k + 1] = vertices[i]
		end

		faces[#faces + 1] = face
	end

	return faces, vertices
end

-- the lowest place that goes about as much with the arm as with the chest
local function get_armpit(base)
	local indices, armpit = body_skeleton.GetIndices(), {0, math.huge, 0}

	for i, skin in pairs(base.skins) do
		local arm, elbow = 0, false

		for _, entry in ipairs(skin) do
			if entry[1] == indices.R_UpperArm then arm = entry[2] end

			elbow = elbow or entry[1] == indices.R_Forearm
		end

		local p = base.positions[i]

		if p.z > 0 and arm > 0.35 and arm < 0.65 and not elbow and p.y < armpit[2] then
			armpit = {p.x, p.y, p.z}
		end
	end

	return armpit
end

-- the lowest place in the middle that faces down, the insides of the legs can touch there too
local function get_crotch(vertices)
	local crotch = math.huge

	for _, v in pairs(vertices) do
		if abs(v[3]) < 1e-3 and v[5] < -0.6 then crotch = min(crotch, v[2]) end
	end

	return crotch
end

local function make_parts(self, source, base)
	local faces, vertices = get_faces(source, base)
	local J, parts = self.Joints, {}
	local trunk_cuts = {}
	self.Crotch, self.Armpit = get_crotch(vertices), get_armpit(base)
	-- from the top of the shoulder to the armpit, through the upper legs under the crotch, and across the wrist and the ankle
	local along = {J.wrist[1] - J.elbow[1], J.wrist[2] - J.elbow[2], J.wrist[3] - J.elbow[3]}
	local lower = {-0.05, J.neck[2] - 0.042, 0}
	local upper = {-0.05, J.head[2] + 0.004, 0}

	for _, side in ipairs{1, -1} do
		local armpit = {self.Armpit[1], self.Armpit[2], self.Armpit[3] * side}
		local top = {0, J.shoulder[2] + 0.05, J.shoulder[3] - 0.01}
		local above_it, out = plane(armpit, 0, armpit[3] * side - top[3], (top[2] - armpit[2]) * side)
		local below_it = plane(armpit, 0, 0.41, 0.91 * side)

		local function distance(x, y, z)
			return min(above_it(x, y, z), below_it(x, y, z))
		end

		local above, below, fresh = cut(faces, distance)
		local arm, rest = take_connected(above, {J.elbow[1], J.elbow[2], J.elbow[3] * side})

		for _, face in ipairs(rest) do
			below[#below + 1] = face
		end

		faces = below
		trunk_cuts[#trunk_cuts + 1] = {vertices = fresh, out = out, rings = {{0.012, 0.8}, {0.02, 0.4}}}

		if side == 1 then
			local wrist, wrist_out = plane(J.wrist, unpack(along))
			local _, inner, ends = cut(arm, wrist)
			parts.Arm = make_field(
				inner,
				{
					{vertices = fresh, out = reversed(out), rings = {{0.02, 0.85}, {0.045, 0.5}}},
					{vertices = ends, out = wrist_out, rings = {{0.06, 1}, {0.075, 0.5}}},
				}
			)
		end
	end

	do
		local distance, out = plane({0, self.Crotch - 0.05, 0}, 0, -1, 0)
		local above, below, fresh = cut(faces, distance)
		local leg, rest = take_connected(above, J.knee)
		local _, others = take_connected(rest, {J.knee[1], J.knee[2], -J.knee[3]})

		for _, face in ipairs(others) do
			below[#below + 1] = face
		end

		faces = below
		trunk_cuts[#trunk_cuts + 1] = {vertices = fresh, out = out, rings = {{0.012, 0.8}, {0.02, 0.4}}}
		local ankle, ankle_out = plane({0, J.ankle[2] + 0.01, 0}, 0, -1, 0)
		local _, inner, ends = cut(leg, ankle)
		parts.Leg = make_field(
			inner,
			{
				{vertices = fresh, out = reversed(out), rings = {{0.02, 0.85}, {0.045, 0.5}}},
				{vertices = ends, out = ankle_out, rings = {{0.05, 1}, {0.065, 0.5}}},
			}
		)
	end

	do
		local above_it, out = plane(lower, 0.5, 1, 0)

		-- higher at the sides, where it goes over into the shoulders
		local function distance(x, y, z)
			return above_it(x, y, z) - max(abs(z) - 0.03, 0) * 0.9
		end

		local above, below, fresh = cut(faces, distance)
		trunk_cuts[#trunk_cuts + 1] = {vertices = fresh, out = out, rings = {{0.012, 0.8}, {0.02, 0.4}}}
		parts.Trunk = make_field(below, trunk_cuts)
		local top, top_out = plane(upper, 0.42, 1, 0)
		local _, neck, ends = cut(above, top)
		parts.Neck = make_field(
			neck,
			{
				{vertices = fresh, out = reversed(out), rings = {{0.03, 0.95}, {0.07, 0.7}}},
				{vertices = ends, out = top_out, rings = {{0.08, 1}, {0.095, 0.5}}},
			}
		)
	end

	return parts
end

-- a body by its name: what shape.Get has, but Name and Figure are that of the body, the parts Trunk, Neck, Arm and Leg as functions(x, y, side) that are how far a place is from them, and
-- Places (fitting.lua), which cloth is attached to
function bodies.Get(name)
	name = name or bodies.Default

	if made[name] then return made[name] end

	local figure_shape = shape.Get(name)
	local source, base = figure.GetSource(name), figure.GetTypical(name)
	local self = setmetatable(
		{
			Name = name,
			Figure = figure_shape.Name,
			Base = base,
			Places = fitting.New(source, base),
		},
		{__index = figure_shape}
	)

	for part, distance in pairs(make_parts(self, source, base)) do
		self[part] = distance
	end

	self.Places.crotch = self.Crotch
	local names = {}

	for bone, index in pairs(body_skeleton.GetIndices()) do
		names[index] = bone
	end

	local function get_arm(x, y, z)
		local side = abs(z)

		if side <= 0.08 or y <= 0.7 then return 0 end

		local rest = min(self.Trunk(x, y, side), self.Leg(x, y, side))
		return smoothstep(-0.015, 0.015, rest - self.Arm(x, y, side))
	end

	-- calls add(name of a bone, how much) for a place on the body or on what it wears
	function self.AddWeights(add, x, y, z)
		fitting.AddWeights(self.Places, names, get_arm(x, y, z), add, x, y, z)
	end

	-- an AddWeights for who asks for up to so many places in the same order as ask(add_weights) does, which may be quicker
	function self.PrepareWeights(most, ask)
		local places, count = ffi.new("float[?]", most * 4), 0

		ask(function(_, x, y, z)
			local o = count * 4
			assert(count < most)
			places[o], places[o + 1], places[o + 2], places[o + 3] = x, y, z, get_arm(x, y, z)
			count = count + 1
		end)

		local add_weights, at = fitting.GetWeights(self.Places, names, places, count), -1
		return add_weights and
			function(add)
				at = at + 1
				add_weights(add, at)
			end or
			self.AddWeights
	end

	made[name] = self
	return self
end

return bodies
