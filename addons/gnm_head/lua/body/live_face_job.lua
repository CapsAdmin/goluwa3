local ffi = require("ffi")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local body_shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local dressing = import("lua/body/dressing.lua")
local heads = import("lua/body/heads.lua")
local figure = import("lua/gnm/figure.lua")
local looks = import("lua/gnm/looks.lua")
-- the side of live_face.lua on its thread: makes the meshes of another build, whose vertices take the place of those of the model that is there, as all with
-- the same outfit have the same ones somewhere else
local live_face_job = {}
local STRIDE = vertex_layout.CoreStride
-- hair is fitted to the skull this far above the eyes, where there are no ears. Meters of a person
local ABOVE_EARS = 0.045
local state

-- the points of a shape that are on the skull, and the box that they are in
local function get_skull(shape, list)
	local positions, model = shape.positions, shape.person.model

	if not list then
		list = {}
		local lowest = shape.person.points[model.left_eye * 3 + 1] + ABOVE_EARS

		for i = 0, model.skin_count - 1 do
			if positions[i].y > lowest then list[#list + 1] = i end
		end
	end

	local low, high = {math.huge, math.huge, math.huge}, {-math.huge, -math.huge, -math.huge}

	for _, i in ipairs(list) do
		local p = positions[i]
		low[1], high[1] = math.min(low[1], p.x), math.max(high[1], p.x)
		low[2], high[2] = math.min(low[2], p.y), math.max(high[2], p.y)
		low[3], high[3] = math.min(low[3], p.z), math.max(high[3], p.z)
	end

	return {list = list, low = low, high = high}
end

-- the hair as it is on the model, made larger along its axes and moved so that it is on the skull as it was
local function fit_hair(before, after, build)
	local origin = heads.GetBone(body_skeleton.GetModelBones(build.body)).position
	local size, by = {}, {}

	for axis = 1, 3 do
		size[axis] = (after.high[axis] - after.low[axis]) / (before.high[axis] - before.low[axis])
		by[axis] = (
				after.low[axis] - before.low[axis] * size[axis]
			) * body_shape.Scale + (
				size[axis] - 1
			) * origin[axis]
	end

	local style = dressing.HairStyles[build.hair]

	if style and style.is_grown then return size, by end

	-- the others face -z
	return {size[3], size[2], size[1]}, {by[3], by[2], -by[1]}
end

-- what the meshes of a build are made by besides its shape: those that have the same one are the same vertices somewhere else
local function get_form(build)
	local out = looks.RemoveMaterials(build)
	out[figure.Shape] = nil

	for _, key in ipairs(figure.Settings) do
		out[key] = nil
	end

	return table.serialize_sorted(out)
end

-- of how many points one is looked at for whether a body was moved, and how far one has to be for the clothes to go along, in meters: dragging the face
-- moves the body by less
local EVERY, FAR = 7, 0.0007

-- where the points of a body are
local function get_places(shape)
	local out, positions = {}, shape.positions
	local neck = shape.person:GetNeck()

	for i = 0, shape.person.model.skin_count - 1, EVERY do
		local p = positions[i]

		if p.y < neck then out[#out + 1] = {i, p.x, p.y, p.z} end
	end

	return out
end

local function is_moved(shape, places)
	for _, place in ipairs(places) do
		local p = shape.positions[place[1]]

		if (p.x - place[2]) ^ 2 + (p.y - place[3]) ^ 2 + (p.z - place[4]) ^ 2 > FAR * FAR then
			return true
		end
	end

	return false
end

-- what the clothes go by, besides `shape`
local function get_body(build)
	local out = {}

	for i, key in ipairs(figure.Settings) do
		out[i] = build[key] or false
	end

	return table.serialize_sorted(out)
end

local function make(self, input, build)
	self.parts, self.extra, self.cloth = dressing.Build(
		build,
		input.data and dressing.Resolve(input.data) or nil,
		{is_still = true, is_head = not input.data}
	)
	self.cores = {}
	self.form = get_form(build)
	self.body, self.shape = get_body(build), build[figure.Shape]
	self.places = get_places(self.parts.shape)
end

-- counts has how many vertices each mesh of the model has
local function start(input)
	if import("lua/body/body.lua").GetVersion(input.generator) ~= input.version then
		return
	end

	local build = dressing.GetBuild(input.build)
	local self = {key = input.key, counts = {}, skull = get_skull(figure.New(build))}
	make(self, input, build)

	for i, part in ipairs(self.parts) do
		self.counts[i] = part.mesh.packed.vertex_count
	end

	return self
end

-- input: key, version and build are of the model that this starts from, data is the outfit, nil for a head without a body, and `to` the build that it is to look like.
-- The clothes are fitted to it with has_clothes, otherwise they are only about there and the result has is_behind if that makes a difference
function live_face_job.Run(input)
	if not state or state.key ~= input.key then
		state = nil
		state = start(input)
	end

	if not state then return {is_old = true} end

	local self, build = state, dressing.GetBuild(input.to)
	local is_behind = false

	if self.form ~= get_form(build) then
		make(self, input, build)
	else
		self.parts.Move(build)
		local first, last = 1, #self.parts

		if input.has_clothes then
			self.cloth = self.parts.MoveClothes(build)
			self.body, self.shape = get_body(build), build[figure.Shape]
			self.places = get_places(self.parts.shape)
			self.is_following = false
		else
			is_behind = #self.parts > self.parts.own_count and
				(
					self.shape ~= build[figure.Shape] or
					self.body ~= get_body(build)
				)

			if is_moved(self.parts.shape, self.places) then
				self.parts.FollowClothes()
				self.is_following = true
			elseif self.is_following then
				self.parts.FollowClothes()
				self.is_following = false
			else
				last = self.parts.own_count
			end
		end

		for i = first, last do
			self.cores[i] = nil
		end
	end

	local parts, size, is_cloth = {}, 0, {}

	-- those are moved by what they hang from
	for _, index in ipairs(self.cloth and self.cloth.sheets or {}) do
		is_cloth[index] = true
	end

	for i, part in ipairs(self.parts) do
		local count = part.mesh.packed.vertex_count

		-- brows can have more hairs, which are only there once the model is made again
		if not is_cloth[i] and count == self.counts[i] then
			self.cores[i] = self.cores[i] or vertex_layout.Split(part.mesh.packed.vertices, count)
			parts[#parts + 1] = {index = i, count = count, offset = size}
			size = size + count * STRIDE
		end
	end

	local out = ffi.new("uint8_t[?]", size)

	for _, part in ipairs(parts) do
		ffi.copy(out + part.offset, self.cores[part.index], part.count * STRIDE)
	end

	local hair_size, hair_offset = fit_hair(self.skull, get_skull(self.parts.shape, self.skull.list), build)
	return {
		parts = parts,
		is_behind = is_behind,
		worn = self.cloth and {pins = self.cloth.pins, capsules = self.cloth.capsules} or nil,
		hair_size = hair_size,
		hair_offset = hair_offset,
	},
	out
end

return live_face_job
