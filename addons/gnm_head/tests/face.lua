local T = import("test/environment.lua")
local ffi = require("ffi")
local body_model = import("lua/gnm/body_model.lua")
local face = import("lua/gnm/face.lua")

local function load()
	return body_model.Get("male")
end

-- how high the eyes are
local function get_eyes(person)
	return person.points[person.model.left_eye * 3 + 1]
end

-- the tip of the nose, from the front
local function hit_nose(person)
	return assert(person:Cast(0, get_eyes(person) - 0.045, 1, 0, 0, -1))
end

T.Test("a place that is dragged goes along, both sides the same, and the rest less", function()
	local person = face.New(load())
	local hit = assert(person:Cast(0.045, get_eyes(person) - 0.05, 1, 0, 0, -1))
	T(hit.is_eye)["=="](false)
	local x, y, z = person:GetPosition(hit.corners, hit.shares)
	local before = ffi.new("float[?]", person.model.point_count * 3)
	ffi.copy(before, person.points, ffi.sizeof(before))
	local grab = person:Grab(hit, {0, 0, -1})
	local to_x, to_y = grab:Pull(0.002, 0.001, 0)
	T(math.abs(to_x - x - 0.002))["<"](0.0003)
	T(math.abs(to_y - y - 0.001))["<"](0.0003)
	local mirrored = {}

	for i, corner in ipairs(hit.corners) do
		mirrored[i] = person.model.mirror[corner]
	end

	local other = 0

	for i, corner in ipairs(mirrored) do
		other = other + (person.points[corner * 3] - before[corner * 3]) * hit.shares[i]
	end

	T(math.abs(other + 0.002))["<"](0.0003)
	local moved = 0

	for i = 0, person.model.skin_count * 3 - 1 do
		moved = moved + (person.points[i] - before[i]) ^ 2
	end

	T(math.sqrt(moved / person.model.skin_count))["<"](0.0015)
	-- back where it was taken it is the same face
	grab:Pull(0, 0, 0)
	T(person:GetLength())["<"](1e-6)
end)

T.Test("a body that is dragged keeps its face", function()
	local person = face.New(body_model.Get("female"))
	person.is_body = true
	-- the side of the waist, from the front
	local hit = assert(person:Cast(0.1, 1.15, 1, 0, 0, -1))
	local x = person:GetPosition(hit.corners, hit.shares)
	local before = ffi.new("float[?]", person.model.point_count * 3)
	ffi.copy(before, person.points, ffi.sizeof(before))
	T(math.abs(person:Grab(hit, {0, 0, -1}):Pull(-0.01, 0, 0) - x + 0.01))["<"](0.001)
	local moved = 0

	for i = 0, person.model.skin_count - 1 do
		if before[i * 3 + 1] > person:GetNeck() then
			for axis = 0, 2 do
				moved = math.max(moved, math.abs(person.points[i * 3 + axis] - before[i * 3 + axis]))
			end
		end
	end

	T(moved)["<"](0.001)
end)

T.Test("dragging again and again stays among people", function()
	local person = face.New(load())

	for _, way in ipairs{{0, 0, 1}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, 1}} do
		for _ = 1, 3 do
			local grab = person:Grab(hit_nose(person), {-1, 0, 0})
			grab:Pull(way[1], way[2], way[3])
			-- what other drags came to together may be further along this one, and then it goes no further
			T(grab.along_way <= person.limit + 1e-6 or grab.share == 0)["=="](true)
			T(person:GetLength())["<="](person:GetMostLength() + 1e-6)
		end
	end
end)

T.Test("a random face is about as unusual as people are", function()
	local person, random = face.New(load()), import("goluwa/math/random.lua").New(1)
	local sum = 0

	for _ = 1, 20 do
		person:Randomize(random)
		sum = sum + person:GetUnusual() / 20
	end

	T(sum)[">"](0.25)
	T(sum)["<"](0.75)
end)

T.Test3D("brows and lashes go along with a face", function()
	local model = load()
	local person = face.New(model)
	local hair = import("lua/gnm/head_hair.lua").New(person, {body = "male"}, function(vertices, count, indices, index_count, name)
		local mesh = {vertices = vertices, polygon = {}}

		function mesh:Update(fill)
			fill(self.vertices)
		end

		return mesh
	end)

	-- how far the first vertices, those of a lash, are from the edge of the lids
	local function get_distance(vertex)
		local least = math.huge

		for _, point in ipairs(model.lids[1].edge) do
			local o, p = point * 3, vertex.position
			least = math.min(
				least,
				math.sqrt(
					(
							p[0] - person.points[o]
						) ^ 2 + (
							p[1] - person.points[o + 1]
						) ^ 2 + (
							p[2] - person.points[o + 2]
						) ^ 2
				)
			)
		end

		return least
	end

	local lashes = hair.parts[#hair.parts].mesh
	T(get_distance(lashes.vertices[0]))["<"](0.002)
	person:Randomize(import("goluwa/math/random.lua").New(4))
	T(get_distance(lashes.vertices[0]))[">"](0.002)
	hair:Update()
	T(get_distance(lashes.vertices[0]))["<"](0.002)
end)
