local T = import("test/environment.lua")
local Random = import("goluwa/math/random.lua")
local body_model = import("lua/gnm/body_model.lua")
local face = import("lua/gnm/face.lua")

local load = body_model.Get

T.Test("everybody stands on the floor", function()
	for _, body in ipairs{"male", "female"} do
		local person = face.New(load(body))

		for seed = 1, 4 do
			person:Randomize(Random.New(seed), 1)
			local lowest = math.huge

			for i = 0, person.model.skin_count - 1 do
				lowest = math.min(lowest, person.points[i * 3 + 1])
			end

			T(math.abs(lowest))["<"](0.02)
		end
	end
end)

T.Test("a place of a body that is dragged goes along", function()
	local person = face.New(load("male"))
	local hit = assert(person:Cast(0.05, 1.1, 2, 0, 0, -1))
	local x, y, z = person:GetPosition(hit.corners, hit.shares)
	local grab = person:Grab(hit, {0, 0, -1})
	grab:Pull(0.004, 0, 0)
	local to_x, to_y = person:GetPosition(hit.corners, hit.shares)
	T(math.abs(to_x - x - 0.004))["<"](0.0005)
	T(math.abs(to_y - y))["<"](0.0005)
end)

T.Test("a build always makes the same person, and one that is saved is the same again", function()
	local figure = import("lua/gnm/figure.lua")
	local model = load("male")
	local a = figure.GetWeights{body = "male", face_seed = 3, weight = 0.9}
	local b = figure.GetWeights{body = "male", face_seed = 3, weight = 0.9}
	local other = figure.GetWeights{body = "male", face_seed = 4, weight = 0.9}
	local saved = figure.GetWeights{body = "male", shape = figure.Encode(a, model.count)}
	local differs = 0

	for k = 0, model.count - 1 do
		T(a[k])["=="](b[k])
		T(math.abs(a[k] - saved[k]))["<"](0.003)
		differs = differs + math.abs(a[k] - other[k])
	end

	T(differs)[">"](1)
end)
