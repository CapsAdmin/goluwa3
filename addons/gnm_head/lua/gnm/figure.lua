local ffi = require("ffi")
local Random = import("goluwa/math/random.lua")
local body_model = import("lua/gnm/body_model.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local face = import("lua/gnm/face.lua")
local looks = import("lua/gnm/looks.lua")
local eyes = import("lua/gnm/eyes.lua")
local ways = import("lua/gnm/build_ways.lua")
-- the shape of somebody by the settings of a build: its `body`, how much `muscle` and `weight` there is (0 to 1, 0.5 is typical), `age`, `african` and `asian`,
-- somebody random (`face_seed`), and on top of that `shape`, which is what somebody dragged.
-- `style_amount` of a style that nobody could have is added to who that is, from the masculine to the feminine one with `style_feminine`
local figure = {}
figure.Shape = "shape"
-- one that changes nothing
figure.None = ""
-- what these settings do to it, all others only change how it looks
figure.Settings = {
	"muscle",
	"weight",
	"age",
	"african",
	"asian",
	"style_amount",
	"style_feminine",
	"bulk",
}
-- `bulk` is the muscles of a bodybuilder on top of that, which nobody has whom GNM is made of: `muscle` only goes as far as those do
-- somebody random is this far from typical, 1 for people as they are. The build has its own muscle and weight
local RANDOM = 0.75
-- a weight as three digits: STEPS for each standard deviation, up to 8 of them
local DIGITS, STEPS, MIDDLE = 3, 256, 2048

-- weights as a string that can be saved and sent
function figure.Encode(weights, count)
	local out = {}

	for i = 0, count - 1 do
		local value = math.floor(weights[i] * STEPS + 0.5) + MIDDLE
		out[i + 1] = ("%03x"):format(math.max(math.min(value, 4095), 0))
	end

	return table.concat(out)
end

local function is_shape(text)
	return type(text) == "string" and
		#text <= DIGITS * 512 and
		#text % DIGITS == 0 and
		not text:find("[^0-9a-f]")
end

figure.IsShape = is_shape

-- adds a share of them to weights
function figure.Add(text, share, weights, count)
	for i = 0, math.min(#text / DIGITS, count) - 1 do
		weights[i] = weights[i] + (
				tonumber(text:sub(i * DIGITS + 1, i * DIGITS + DIGITS), 16) - MIDDLE
			) / STEPS * share
	end
end

local function clamp(x, low, high)
	return math.max(math.min(x, high), low)
end

-- one that has no `shape` of its own is what dragging starts from
function figure.GetWeights(build)
	local model = body_model.Get(build.body)
	local count, own = model.count, ways[build.body]
	local out = ffi.new("double[?]", count)
	local seed = math.floor(tonumber(build[looks.Seed]) or 0)

	if seed > 0 then
		local random = Random.New(seed)

		for i = 0, count - 1 do
			local value

			repeat
				value = random:Gaussian()			
			until math.abs(value) <= face.Limit

			out[i] = value * RANDOM
		end
	end

	for _, name in ipairs{"muscle", "weight"} do
		local amount = clamp(build[name] or 0.5, 0, 1) * 2 - 1

		if amount ~= 0 then
			figure.Add(own[name .. (amount > 0 and "_high" or "_low")], math.abs(amount), out, count)
		end
	end

	for _, name in ipairs{"age", "african", "asian"} do
		local amount = clamp(build[name] or 0, 0, 1)

		if amount > 0 then figure.Add(own[name], amount, out, count) end
	end

	if is_shape(build[figure.Shape]) then
		figure.Add(build[figure.Shape], 1, out, count)
	end

	return out
end

-- how much of each style of body_model.lua there is: all of it is between the masculine and the feminine one, with both sides the same
local function get_style(build)
	local amount, bulk = looks.Get(build, "style_amount"), looks.Get(build, "bulk")

	if amount == 0 and bulk == 0 then return end

	local feminine = (looks.Get(build, "style_feminine") + 1) / 2
	return {
		masculine = amount * (1 - feminine),
		feminine = amount * feminine,
		even = amount,
		[build.body] = bulk,
	}
end

-- makes a person of face.lua the one of a build
function figure.Apply(person, build)
	person:SetStyle(get_style(build))
	person:SetWeights(figure.GetWeights(build))
end

-- the bones of each point: {{bone, share}, ...}
local function get_skins(model)
	if model.point_skins then return model.point_skins end

	local count = model.skin_count
	local corners = ffi.new("uint16_t[?]", count)

	for i = 0, count - 1 do
		corners[i] = i
	end

	local skin, out = model:GetSkin(corners, count, body_skeleton.GetIndices()), {}

	for i = 0, count - 1 do
		local own = {}

		for k = i * 4, i * 4 + 3 do
			if skin.BoneWeights[k] > 0 then
				own[#own + 1] = {skin.BoneIndices[k], tonumber(skin.BoneWeights[k])}
			end
		end

		out[i] = own
	end

	model.point_skins = out
	return out
end

local PointArray = ffi.typeof("struct { double x, y, z; }[?]")

-- in the axes of lua/body/shape.lua: x is forward, y up and z their right
local function turn(from, count, out)
	out = out or PointArray(count)

	for i = 0, count - 1 do
		out[i].x, out[i].y, out[i].z = from[i * 3 + 2], from[i * 3 + 1], -from[i * 3]
	end

	return out
end

-- one of face.lua with these points, for what makes and moves meshes: `body`, `positions`, `normals` and `skins` of its points as clothes know them, the
-- `person`, and the size of the `iris`
local function new_shape(person, build)
	local model = person.model
	return {
		body = model.body,
		person = person,
		positions = turn(person.points, model.skin_count),
		normals = turn(person.normals, model.skin_count),
		skins = get_skins(model),
		iris = build and eyes.GetIrisSize(build) or eyes.IrisSize,
	}
end

function figure.New(build)
	local person = face.New(body_model.Get(build.body))
	figure.Apply(person, build)
	return new_shape(person, build)
end

-- makes one of New that of another build of the same body
function figure.Update(shape, build)
	local person = shape.person
	figure.Apply(person, build)
	turn(person.points, person.model.skin_count, shape.positions)
	turn(person.normals, person.model.skin_count, shape.normals)
	-- for who keeps something about it
	shape.version = (shape.version or 0) + 1
end

local typical = {}

-- the typical man or woman with both sides the same, as clothes are made for one of them and mirrored
function figure.GetTypical(body)
	if typical[body] then return typical[body] end

	local model = body_model.Get(body)
	local person = face.New(model)
	local mean, mirror, points = model.mean, model.mirror, person.points

	for i = 0, model.skin_count - 1 do
		local o, other = i * 3, mirror[i] * 3
		points[o] = (mean[o] - mean[other]) / 2
		points[o + 1] = (mean[o + 1] + mean[other + 1]) / 2
		points[o + 2] = (mean[o + 2] + mean[other + 2]) / 2
	end

	model:GetNormals(points, person.normals)
	typical[body] = new_shape(person)
	return typical[body]
end

-- nothing that is worn on a body goes by what is higher than this over the bone of the head
local TOP = 0.08

-- the faces of a body that clothes are made on, without the top of the head, for bodies.lua and fitting.lua
function figure.GetSource(body)
	local model = body_model.Get(body)
	local positions, top = figure.GetTypical(body).positions, nil

	for _, bone in ipairs(body_skeleton.GetModelBones(body)) do
		if bone[1]:find("Head1$") then top = bone[4] / model.Scale + TOP end
	end

	local faces, used = ffi.new("uint16_t[?]", model.header.quads * 4), 0

	for first = 0, model.header.quads * 4 - 1, 4 do
		local lowest = math.huge

		for k = 0, 3 do
			local point = model.corners[model.quads[first + k]]
			faces[used * 4 + k] = point
			lowest = math.min(lowest, positions[point].y)
		end

		if lowest < top then used = used + 1 end
	end

	return {header = {vertices = model.skin_count, faces = {body = used}}, faces = faces}
end

return figure
