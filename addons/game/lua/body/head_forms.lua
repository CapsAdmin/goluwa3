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
	{"corner of the mouth", 57, 554, 8, 9, 0.45},
	{"peak of the upper lip", 9, 520, 6, 4, 0.2},
	{"middle of the upper lip", 0, 530, 7, 4.5, 0.25},
	{"side of the lower lip", 11, 573, 9, 6, 0.3},
	{"end of the lower lip", 30, 573, 8, 5, -0.3},
	-- they do not quite touch next to the corners, where the teeth were seen between them
	{"below the end of the upper lip", 32, 546, 10, 4, 0.2},
	{"above the end of the lower lip", 32, 557, 10, 3.5, 0.2},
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
-- the ones that are only there with their slider, whatever there is of the others
local OWN = {
	{"ridge of the nose", 0, 440, 6, 34, 0, slider = "nose_bridge_sharp", by = 1.7},
	{"side of the ridge", 17, 440, 9, 34, 0, slider = "nose_bridge_sharp", by = -2.2},
	{"tip of the nose", 0, 469, 6, 7, 0, slider = "nose_bridge_sharp", by = 1.7},
	{"side of the tip", 15, 471, 7, 9, 0, slider = "nose_bridge_sharp", by = -1.8},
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
	local strength = STRENGTH * (
			1 + face_shapes.Get(build, "head_forms") * 0.8
		) * (
			1 - face_shapes.Get(build, "head_smooth") * 0.75
		)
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

	for _, form in ipairs(OWN) do
		local amount = face_shapes.Get(build, form.slider) * form.by

		if amount ~= 0 then table.insert(out, {form, amount, 1, 0}) end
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

-- the lips of makehuman are flat where they lie on each other: the upper one goes on down towards the teeth and ends in a corner there, and
-- the lower one is a shelf up behind it. They are round here, which is how far up each place of them goes, by how far down it is on the
-- texture, in millimeters
local LIPS_ROUND = {
	{530.5, 0},
	{533.5, 0.5},
	{537.5, 1.6},
	{541.5, 2.7},
	{544.8, 3.4},
	{547, 3.4},
	{551, 0},
	{553, -2.2},
	{555, -1.8},
	{559.3, -0.6},
	{561.8, -0.2},
	{564.8, 0},
}
-- it fades out towards the corners of the mouth
local LIPS_ROUND_TO = {6, 24}

local function smoothstep(from, to, x)
	local t = math.max(math.min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

function head_forms.RoundLips(positions, places)
	for vertex, place in pairs(places) do
		local off, down = place[1], place[2]

		if off < LIPS_ROUND_TO[2] then
			for i = 2, #LIPS_ROUND do
				local a, b = LIPS_ROUND[i - 1], LIPS_ROUND[i]

				if down >= a[1] and down < b[1] then
					local up = a[2] + (b[2] - a[2]) * (down - a[1]) / (b[1] - a[1])
					up = up * (1 - smoothstep(LIPS_ROUND_TO[1], LIPS_ROUND_TO[2], off))
					positions[vertex] = positions[vertex] + Vec3(0, up * 0.001, 0)
				end
			end
		end
	end
end

-- the edges of the lips next to the corner of the mouth as places like those of FORMS, from the middle outwards
local LIP_EDGES = {
	upper = {{30.4, 546.4}, {33, 548.3}, {34, 549.9}, {35.1, 548.9}},
	lower = {{31.2, 556.8}, {31.5, 553.9}, {33.7, 554.2}, {35.1, 551.7}},
}
-- in meters
local LIPS_OVERLAP = 0.0002
local lip_edges = setmetatable({}, {__mode = "k"})

-- the vertices of both edges on both sides of the face, and what goes along when they are moved: {{vertex, by}, ...}
local function get_lip_edges(positions, places)
	if lip_edges[places] then return lip_edges[places] end

	local out = {}

	for side = -1, 1, 2 do
		local found = {upper = {}, lower = {}, moved = {}}

		for name, edge in pairs(LIP_EDGES) do
			for i, place in ipairs(edge) do
				local best = math.huge

				for vertex, at in pairs(places) do
					local d = (at[1] - place[1]) ^ 2 + (at[2] - place[2]) ^ 2

					if d < best and positions[vertex].z * side > 0 then
						best, found[name][i] = d, vertex
					end
				end
			end
		end

		for vertex, at in pairs(places) do
			if positions[vertex].z * side > 0 then
				local across = (at[1] - 33.5) / 3.5
				local down = (at[2] - 551) / 6
				local by = math.exp(-across * across - down * down)

				if by > 0.02 then
					table.insert(found.moved, {vertex, at[2] < 551 and -by or by})
				end
			end
		end

		table.insert(out, found)
	end

	lip_edges[places] = out
	return out
end

-- shapes that come together pull the lips apart next to the corners of the mouth, where the teeth are seen then
function head_forms.CloseLips(positions, places)
	for _, edges in ipairs(get_lip_edges(positions, places)) do
		local gap = 0

		for _, vertex in ipairs(edges.upper) do
			local p = positions[vertex]

			for i = 1, #edges.lower - 1 do
				local a, b = positions[edges.lower[i]], positions[edges.lower[i + 1]]
				local t = (p.z - a.z) / (b.z - a.z)

				if t >= 0 and t <= 1 then
					gap = math.max(gap, p.y - (a.y + (b.y - a.y) * t) + LIPS_OVERLAP)
				end
			end
		end

		if gap > 0 then
			for _, entry in ipairs(edges.moved) do
				local p = positions[entry[1]]
				positions[entry[1]] = Vec3(p.x, p.y + entry[2] * gap * 0.55, p.z)
			end
		end
	end
end

-- the fold above the upper lid, where the skin above it hangs over what slides below it when the eye opens. Where it is from the inner
-- to the outer corner, as places like those of FORMS: it is at the same place of the skin on all faces
local FOLD = {
	{44, 402.5},
	{50, 396.6},
	{55, 391.9},
	{60, 388.3},
	{65, 386},
	{70, 384.8},
	{75, 384.5},
	{80, 385.2},
	{85, 386.7},
	{90, 389},
	{95, 391.8},
	{101, 395.4},
	{110, 401},
	{118, 406},
	{126, 411},
}
-- from where to where it is, off the middle
head_forms.FoldFrom, head_forms.FoldTo = FOLD[1][1], FOLD[#FOLD][1]
-- the same as a round line: how far down it is every so many pixels
local FOLD_LINE, FOLD_STEP = {}, 2

for x = head_forms.FoldFrom, head_forms.FoldTo, FOLD_STEP do
	local i = 1

	while i < #FOLD - 1 and FOLD[i + 1][1] <= x do
		i = i + 1
	end

	local a, b = FOLD[i], FOLD[i + 1]
	local before, after = FOLD[i - 1] or a, FOLD[i + 2] or b
	local width = b[1] - a[1]
	local t = (x - a[1]) / width
	local from = (b[2] - before[2]) / (b[1] - before[1]) * width
	local to = (after[2] - a[2]) / (after[1] - a[1]) * width
	table.insert(
		FOLD_LINE,
		(
				2 * t ^ 3 - 3 * t ^ 2 + 1
			) * a[2] + (
				t ^ 3 - 2 * t ^ 2 + t
			) * from + (
				3 * t ^ 2 - 2 * t ^ 3
			) * b[2] + (
				t ^ 3 - t ^ 2
			) * to
	)
end

-- the edge of the upper lid, which stays where it is: lashes grow there and it lies on the eye
local LID_EDGE = {
	{44, 406},
	{50, 402},
	{54, 399.6},
	{59.5, 396.9},
	{65.7, 395},
	{71.8, 394.4},
	{77.4, 395},
	{82, 396.6},
	{85.5, 398.1},
	{89.2, 401.5},
	{94, 404},
	{110, 404},
}
-- the edges of both lids are a flat band in makehuman, which is round here. It goes from where the lashes grow to where the lids touch the
-- eyeball, two rings from the inner corner over the upper lid that stay where they are
local RIM_OUTSIDE = {
	{46.3, 409.7},
	{45.6, 407.9},
	{45.7, 405.6},
	{47.5, 404.1},
	{50.1, 401.9},
	{54.0, 399.6},
	{59.5, 396.9},
	{65.7, 395.0},
	{71.8, 394.4},
	{77.4, 395.0},
	{82.0, 396.6},
	{85.5, 398.1},
	{87.7, 399.8},
	{89.2, 401.5},
	{90.0, 403.7},
	{89.7, 405.7},
	{88.9, 407.8},
	{87.9, 409.9},
	{86.3, 411.9},
	{83.8, 414.2},
	{80.2, 416.0},
	{74.1, 417.4},
	{68.3, 417.4},
	{62.9, 416.9},
	{57.7, 415.9},
	{54.4, 414.7},
	{51.5, 413.4},
	{47.1, 411.2},
}
local RIM_INSIDE = {
	{52.9, 409.2},
	{52.6, 408.2},
	{53.0, 407.2},
	{53.4, 406.2},
	{54.1, 405.4},
	{56.5, 405.0},
	{61.1, 402.9},
	{66.7, 402.2},
	{72.0, 402.2},
	{77.5, 402.7},
	{80.9, 403.7},
	{83.0, 404.8},
	{84.0, 405.2},
	{84.6, 405.7},
	{84.7, 406.1},
	{84.7, 406.4},
	{84.7, 407.1},
	{84.5, 407.9},
	{83.5, 409.0},
	{80.9, 410.2},
	{77.6, 410.7},
	{73.1, 410.9},
	{68.1, 411.0},
	{63.9, 410.9},
	{59.8, 411.2},
	{57.3, 411.2},
	{55.4, 411.0},
	{54.2, 410.2},
}
-- how far it is from the band to the faces that are divided for it once more, in pixels
local RIM_REACH = 2.5
-- how often it is smoothed, and how far it stands out then, in millimeters
local RIM_ROUNDS, RIM_FULL = 4, 0.55
-- the same in meters, for the tears that stand on them (animation/tear_line.lua)
head_forms.Rim = RIM_FULL * 0.001
-- how many times the faces next to it are divided again, and how far above and below it that is each time
local FOLD_LEVELS = {{15, 9}, {8.5, 5}}
-- the texture of the head (HEAD_SIZE of makehuman.lua) and its middle
local SIZE, MIDDLE = 1372, 685.5

-- how far down a line is at x
local function get_line(points, x)
	for i = 2, #points do
		local a, b = points[i - 1], points[i]

		if x <= b[1] then
			return a[2] + (b[2] - a[2]) * (x - a[1]) / (b[1] - a[1])
		end
	end

	return points[#points][2]
end

-- how far down it is at x, and how much further with each pixel along it
local function get_fold_line(x)
	local at = math.min(math.max((x - head_forms.FoldFrom) / FOLD_STEP, 0), #FOLD_LINE - 1.001)
	local i = math.floor(at)
	local a, b = FOLD_LINE[i + 1], FOLD_LINE[i + 2]
	return a + (b - a) * (at - i), (b - a) / FOLD_STEP
end

head_forms.GetFoldLine = get_fold_line

-- how far off the middle a vertex is and how far above the fold, nothing if that is not next to it
local function get_fold_place(vertex)
	local x, y = math.abs(vertex.v * SIZE - MIDDLE), vertex.u * SIZE

	if x < FOLD[1][1] or x > FOLD[#FOLD][1] or y < 350 or y > 415 then return end

	local line, slope = get_fold_line(x)
	-- across it, where it goes down
	return x, (line - y) / math.sqrt(1 + slope * slope)
end

head_forms.GetFoldPlace = get_fold_place

-- how far a place is from a ring, less than 0 outside of it
local function get_depth(ring, x, y)
	local nearest, is_inside = math.huge, false

	for i, a in ipairs(ring) do
		local b = ring[i % #ring + 1]
		local ex, ey, px, py = b[1] - a[1], b[2] - a[2], x - a[1], y - a[2]

		if (a[2] > y) ~= (b[2] > y) and x < ex * (y - a[2]) / ey + a[1] then
			is_inside = not is_inside
		end

		local t = math.min(math.max((px * ex + py * ey) / math.max(ex * ex + ey * ey, 1e-9), 0), 1)
		px, py = px - ex * t, py - ey * t
		nearest = math.min(nearest, math.sqrt(px * px + py * py))
	end

	return is_inside and nearest or -nearest
end

-- how far across the edge of the lids a vertex is, from 0 at the lashes to 1 at the eyeball, and how far off its middle. Without the first
-- if it is only next to that
local function get_rim_place(vertex)
	local x, y = math.abs(vertex.v * SIZE - MIDDLE), vertex.u * SIZE

	if x < 40 or x > 96 or y < 388 or y > 424 then return end

	local outside, inside = get_depth(RIM_OUTSIDE, x, y), get_depth(RIM_INSIDE, x, y)

	if outside < -RIM_REACH or inside > 0 then return end

	-- the two eyes are not quite the same on the texture, and those of the mesh on the rings have to stay
	local near = vertex.mix and 0.4 or 1.2

	if outside < near or inside > -near then return x end

	return x, outside / (outside - inside)
end

-- how far a fold makes the skin stand out and go up, in meters
local function get_fold_way(x, above, looks)
	local there = smoothstep(46, 60, x) * (1 - smoothstep(86, 124, x))

	if there == 0 or above > 16 or above < -5 then return 0, 0 end

	local out, up

	if above > 0 then
		-- round at its lower edge, which is in front of the bottom and below it
		local round = smoothstep(0, 2.6, above)
		out = looks.full * round * (1 - smoothstep(3, 16, above)) - looks.deep * (1 - round)
		up = looks.deep * 0.5 * (
				1 - smoothstep(0, 1.2, above)
			) - looks.hang * smoothstep(0, 1.6, above) * (
				1 - smoothstep(2.2, 13, above)
			) * (
				1 + looks.outer * smoothstep(72, 92, x)
			)
	else
		local room = get_line(LID_EDGE, x) - (get_fold_line(x))
		local near = 1 - smoothstep(0, math.min(4.5, room * 0.6), -above)
		out, up = -looks.deep * near, looks.deep * 0.5 * near
	end

	return out * there * 0.001, up * there * 0.001
end

local function get_fold_looks(build)
	local old = face_shapes.Get(build, "age")
	local amount = (
			1 + face_shapes.Get(build, "eyes_fold") * 0.6
		) * (
			1 + face_shapes.GetVariation(build, "fold of the lid") * VARIATION
		)
	return {
		full = (0.6 + 0.7 * old) * amount,
		deep = 0.8 + 0.3 * old,
		hang = (0.8 + 1.6 * old) * amount,
		outer = old * 0.3,
	}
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

-- the vertices of the layout that one is between, and how much of each: {[vertex] = share}
local function get_shares(vertex)
	if not vertex.mix then return {[vertex] = 1} end

	local out = {}

	for i, other in ipairs(vertex.mix) do
		out[other] = vertex.parts and vertex.parts[i] or 1 / #vertex.mix
	end

	return out
end

-- a vertex in the middle of others that can be between some themselves. parts is how much there is of each in mix
local function mix_again(...)
	local vertex, sums, count = {mix = {}, parts = {}, u = 0, v = 0}, {}, select("#", ...)

	for _, other in ipairs{...} do
		vertex.u, vertex.v = vertex.u + other.u / count, vertex.v + other.v / count

		-- in the same order each time
		for _, base in ipairs(other.mix or {other}) do
			if not sums[base] then table.insert(vertex.mix, base) end

			sums[base] = (sums[base] or 0) + get_shares(other)[base] / count
		end
	end

	for i, base in ipairs(vertex.mix) do
		vertex.parts[i] = sums[base]
	end

	return vertex
end

-- how often what the lips lie on each other with is smoothed, and from where to where that is, as in LIPS_ROUND: from nothing to all of it
-- and back
local LIP_ROUNDS = 5
local LIP_RIMS = {{522, 530, 541, 545}, {555, 558.5, 568, 576}}

-- how much of the smoothing there is at a vertex, nothing if it is not on the lips
local function get_lip_share(vertex)
	local down, off = vertex.u * SIZE, math.abs(vertex.v * SIZE - MIDDLE)

	if off > 34 then return end

	for _, rim in ipairs(LIP_RIMS) do
		if down > rim[1] and down < rim[4] then
			return smoothstep(rim[1], rim[2], down) * (
					1 - smoothstep(rim[3], rim[4], down)
				) * (
					1 - smoothstep(26, 34, off)
				)
		end
	end
end

-- the nostrils of makehuman are pits of two millimeters. They go up into the nose here. Where their edge is on the texture, as in FORMS
head_forms.Nostril = {16, 487, 5.6, 5}
-- how deep they are, in millimeters, which way that is (forward, up, away from the middle), and how much narrower they are at the end
local NOSTRIL_DEEP, NOSTRIL_WAY, NOSTRIL_NARROW = 8, Vec3(-0.3, 0.93, -0.12), 0.4
-- where the wings of the nose meet the cheek, in the same way
head_forms.Wing = {20, 478, 15.5, 16}
-- makehuman has a wide hollow there. How far back and to the middle its bottom goes, how wide that is towards the nose and towards the
-- cheek, how far the wing stands out next to it, all in millimeters
local WING_BACK, WING_IN, WING_NEAR, WING_FAR, WING_FULL = 2.4, 0.9, 1, 3, 0.5
-- how many millimeters a pixel is
local PIXEL = 0.45

-- how far from the middle of a nostril a vertex is, 1 at its edge
local function get_nostril_place(vertex)
	local x, y, at = math.abs(vertex.v * SIZE - MIDDLE), vertex.u * SIZE, head_forms.Nostril
	local across, down = (x - at[1]) / at[3], (y - at[2]) / at[4]
	return math.sqrt(across * across + down * down)
end

-- how far outside of the wing of the nose a vertex is, in millimeters, and how much of the crease there is
local function get_wing_place(vertex)
	local x, y, at = math.abs(vertex.v * SIZE - MIDDLE), vertex.u * SIZE, head_forms.Wing
	local across, down = (x - at[1]) / at[3], (y - at[2]) / at[4]

	if across < 0.1 or across > 2 or math.abs(down) > 2 then return end

	local length = math.sqrt(across * across + down * down)
	-- it runs out into the upper lip
	return (length - 1) * at[4] * PIXEL,
	smoothstep(0.2, 0.75, across / length) * (
			1 - 0.85 * smoothstep(0.25, 0.8, down / length)
		)
end

-- if the faces at a vertex are divided at a level for the nose
local function is_on_nose(vertex, level)
	local off, there = get_wing_place(vertex)

	if off and there > 0 and off > -2.6 / level and off < 3.2 / level then
		return true
	end

	return level == 1 and get_nostril_place(vertex) < 1.4
end

-- divides the faces of a plan that are next to the fold of the lids, on the lips or on the nose
local function divide_fold(plan)
	plan.steps, plan.folded, plan.rim, plan.lips, plan.nose = {}, {}, {}, {}, {}

	for level, reach in ipairs(FOLD_LEVELS) do
		local step, faces, chosen, middles = {edges = {}, centers = {}}, {}, {}, {}

		for i, face in ipairs(plan.faces) do
			for _, vertex in ipairs(face) do
				local x, above = get_fold_place(vertex)

				if
					#face == 4 and
					(
						x and
						above < reach[1] and
						above > -reach[2] or
						level == 1 and
						(
							get_rim_place(vertex) or
							get_lip_share(vertex)
						)
						or
						is_on_nose(vertex, level)
					)
				then
					chosen[i] = true

					break
				end
			end
		end

		local function get_middle(a, b, is_new)
			local vertex = middles[a] and middles[a][b] or middles[b] and middles[b][a]

			if not vertex and is_new then
				vertex = mix_again(a, b)
				middles[a] = middles[a] or {}
				middles[a][b] = vertex
				table.insert(step.edges, {vertex = vertex, a = a, b = b})
			end

			return vertex
		end

		for i, face in ipairs(plan.faces) do
			if chosen[i] then
				local edges = {}

				for k, a in ipairs(face) do
					edges[k] = get_middle(a, face[k % 4 + 1], true)
				end

				local center = mix_again(unpack(face))
				table.insert(step.centers, {vertex = center, edges = edges, corners = face})

				for k, a in ipairs(face) do
					table.insert(faces, {a, edges[k], center, edges[(k - 2) % 4 + 1]})
				end
			end
		end

		-- those beside them go through the new vertices too. Their triangles start at one, or it would be on the side of a flat one
		for i, face in ipairs(plan.faces) do
			if not chosen[i] then
				local whole, first = {}, 1

				for k, a in ipairs(face) do
					local between = get_middle(a, face[k % #face + 1])
					whole[#whole + 1] = a

					if between then
						whole[#whole + 1] = between
						first = #whole
					end
				end

				if whole[#face + 1] then
					face = {}

					for k = 1, #whole do
						face[k] = whole[(first + k - 2) % #whole + 1]
					end
				end

				table.insert(faces, face)
			end
		end

		plan.faces = faces
		table.insert(plan.steps, step)
	end

	for _, face in ipairs(plan.faces) do
		for _, vertex in ipairs(face) do
			local x, above = get_fold_place(vertex)

			if
				x and
				above < 20 and
				above > -9 or
				get_rim_place(vertex) or
				get_lip_share(vertex) or
				get_nostril_place(vertex) < 1.4 or
				get_wing_place(vertex)
			then
				table.insert(plan.folded, face)

				break
			end
		end
	end

	local is_known = {}

	for _, face in ipairs(plan.folded) do
		for i, vertex in ipairs(face) do
			local entry = is_known[vertex]

			if entry == nil then
				local x, across = get_rim_place(vertex)
				local share = not across and get_lip_share(vertex)

				if across then
					entry = {vertex = vertex, near = {}, x = x, across = across}
					table.insert(plan.rim, entry)
				elseif share then
					entry = {vertex = vertex, near = {}, share = share}
					table.insert(plan.lips, entry)
				else
					entry = false
				end

				is_known[vertex] = entry
				local nostril = get_nostril_place(vertex)
				local off, there = get_wing_place(vertex)

				if nostril < 1 or there and there > 0 then
					table.insert(plan.nose, {vertex = vertex, nostril = nostril, off = off, there = there})
				end
			end

			if entry then
				-- each edge is in two faces, which go around it the other way
				table.insert(entry.near, face[i % #face + 1])
			end
		end
	end
end

-- the normals of the vertices of faces, as long as those are large
local function get_sums(faces, made)
	local sums = {}

	for _, face in ipairs(faces) do
		for i = 3, #face do
			local a, b, c = made[face[1]][1], made[face[i - 1]][1], made[face[i]][1]
			local normal = (b - a):GetCross(c - a)

			for _, vertex in ipairs{face[1], face[i - 1], face[i]} do
				sums[vertex] = (sums[vertex] or Vec3()) + normal
			end
		end
	end

	return sums
end

-- where the vertices of entries are after they became the middle of themselves and those next to them so many times: {[vertex] = place}
local function get_smooth(entries, made, rounds)
	local places = {}

	for _ = 1, rounds do
		local new = {}

		for i, entry in ipairs(entries) do
			local sum = Vec3()

			for _, vertex in ipairs(entry.near) do
				sum = sum + (places[vertex] or made[vertex][1])
			end

			new[i] = (places[entry.vertex] or made[entry.vertex][1]) * 0.5 + sum * (0.5 / #entry.near)
		end

		for i, entry in ipairs(entries) do
			places[entry.vertex] = new[i]
		end
	end

	return places
end

-- how far each vertex of the edges of the lids and of the lips goes to make them round: {[vertex] = way}
local function get_rim_ways(plan, made, build)
	-- thin lids are less round
	local round = RIM_FULL * (1 + face_shapes.Get(build, "eyes_lid_thickness") * 0.7)
	local sharp = math.max(face_shapes.Get(build, "eyes_corner_sharp"), 0)
	local places, ways = get_smooth(plan.rim, made, RIM_ROUNDS), {}

	for _, entry in ipairs(plan.rim) do
		local place, vertex = made[entry.vertex], entry.vertex
		-- the corners are thin, and the inner one has a shape of its own
		local there = smoothstep(49, 57, entry.x) * (
				1 - 0.7 * smoothstep(80, 88, entry.x)
			) * (
				1 - sharp * smoothstep(72, 82, entry.x)
			)
		local full = math.sin(entry.across * math.pi) * round * 0.001
		ways[vertex] = ((places[vertex] - place[1]) + place[2] * full) * there
	end

	places = get_smooth(plan.lips, made, LIP_ROUNDS)

	for _, entry in ipairs(plan.lips) do
		ways[entry.vertex] = (places[entry.vertex] - made[entry.vertex][1]) * entry.share
	end

	return ways
end

-- how far each vertex of the nostrils and next to the wings of the nose goes, added to ways
local function add_nose(plan, made, ways)
	local middles = {}

	for side = -1, 1, 2 do
		local sum, count = Vec3(), 0

		for _, entry in ipairs(plan.nose) do
			local place = made[entry.vertex][1]

			if entry.nostril < 0.5 and place.z * side > 0 then
				sum, count = sum + place, count + 1
			end
		end

		middles[side] = sum * (1 / math.max(count, 1))
	end

	for _, entry in ipairs(plan.nose) do
		local vertex = entry.vertex
		local place, side = made[vertex][1], made[vertex][1].z > 0 and 1 or -1
		local way = Vec3()

		if entry.nostril < 1 then
			-- steep at the edge and round at the end
			local deep = (1 - entry.nostril ^ 2) ^ 0.8
			local along = Vec3(NOSTRIL_WAY.x, NOSTRIL_WAY.y, NOSTRIL_WAY.z * side)
			local across = middles[side] - place
			across = across - along * across:GetDot(along)
			way = along * (deep * NOSTRIL_DEEP * 0.001) + across * (deep * NOSTRIL_NARROW)
		end

		if entry.there and entry.there > 0 then
			local off = entry.off / (entry.off < 0 and WING_NEAR or WING_FAR)
			local deep = math.exp(-off * off) * entry.there * 0.001
			local full = math.exp(-((entry.off + 2.4) / 1.3) ^ 2) * entry.there * WING_FULL * 0.001
			way = way + Vec3(-WING_BACK * deep, 0, side * (full - WING_IN * deep))
		end

		ways[vertex] = (ways[vertex] or Vec3()) + way
	end
end

-- made[vertex] gets a third and a fourth value where there is a fold or an edge of a lid: how far it moved the vertex and turned its normal
local function add_fold(plan, made, build)
	local looks = get_fold_looks(build)
	local before, ways = get_sums(plan.folded, made), get_rim_ways(plan, made, build)
	add_nose(plan, made, ways)

	for vertex in pairs(before) do
		local x, above = get_fold_place(vertex)

		if x then
			local out, up = get_fold_way(x, above, looks)

			if out ~= 0 or up ~= 0 then
				local normal = made[vertex][2]
				-- up along the skin
				local along = (Vec3(0, 1, 0) - normal * normal.y):GetNormalized()
				ways[vertex] = (ways[vertex] or Vec3()) + normal * out + along * up
			end
		end
	end

	for vertex, way in pairs(ways) do
		made[vertex] = {made[vertex][1] + way, made[vertex][2], way}
	end

	for vertex, sum in pairs(get_sums(plan.folded, made)) do
		local place = made[vertex]
		local turn = sum:GetNormalized() - before[vertex]:GetNormalized()

		if turn:GetLength() > 1e-4 then
			local normal = (place[2] + turn):GetNormalized()
			made[vertex] = {place[1], normal, place[3] or Vec3(), normal - place[2]}
		end
	end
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

	divide_fold(plan)
	plans[faces] = plan
	return plan
end

-- faces with four for each corner of theirs. What was there stays where it is. New vertices have mix, the ones they are between. Returns
-- the faces and {[vertex] = {position, normal, how far the fold and the edge of a lid moved it, how that turned the normal}}, the last two only where
-- there is one. Next to that they are divided further, where vertices have parts too: how much there is of each one in mix
function head_forms.Refine(faces, get_place, build)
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

	for _, step in ipairs(plan.steps) do
		for _, edge in ipairs(step.edges) do
			local a, b = made[edge.a], made[edge.b]
			made[edge.vertex] = {
				(
					a[1] + b[1]
				) * 0.5 + get_bulge(a[1], b[1], a[2], b[2]),
				(
					a[2] + b[2]
				):GetNormalized(),
			}
		end

		for _, center in ipairs(step.centers) do
			local p, n = Vec3(), Vec3()

			for i = 1, 4 do
				p = p + made[center.edges[i]][1] * 0.5 - made[center.corners[i]][1] * 0.25
				n = n + made[center.edges[i]][2]
			end

			made[center.vertex] = {p, n:GetNormalized()}
		end
	end

	add_fold(plan, made, build)
	return plan.faces, made
end

return head_forms
