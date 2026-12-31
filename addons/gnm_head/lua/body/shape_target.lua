-- for drag_tool.lua: drags the face of a dressed_body or a head_shape to change its shape, which is `shape` of its build (lua/gnm/figure.lua). What is pulled gets there
-- by the smallest change that is one between people (lua/gnm/face.lua). Both sides go along, with shift only that one. An eyeball holds the eye.
-- Right click: what is there becomes average
local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local flex_drag = import("goluwa/render3d/animation/flex_drag.lua")
local body_model = import("lua/gnm/body_model.lua")
local face = import("lua/gnm/face.lua")
local figure = import("lua/gnm/figure.lua")
local dressing = import("lua/body/dressing.lua")
local heads = import("lua/body/heads.lua")
local face_places = import("lua/face_places.lua")
local shape_target = {}
local Target, Grab = {Name = "face", Property = "Build"}, {}
Target.__index, Grab.__index = Target, Grab
-- how far in front of the skin it is looked for, in meters of a person
local BEFORE = 0.03
-- for body_target.lua, which is the same for a body
shape_target.Target = Target

-- the heads of other models have the face they have
function shape_target.CanEdit(dressed)
	return dressed.look ~= nil and not heads.List[dressed.look.head]
end

function shape_target.New(dressed)
	return setmetatable({component = dressed}, Target)
end

function Target:IsValid()
	return self.component:IsValid() and
		self.component.Owner:IsValid() and
		shape_target.CanEdit(self.component)
end

function Target:GetFocus()
	return face_places.GetFocus(self.component.Owner)
end

function Target:Update()
	-- so that it is there when the first place is dragged
	if self:GetRig() then
		self.component:PrepareLiveFace()

		if not self.person then self:GetPerson() end
	end
end

function Target:GetRig()
	return self.component.Owner.animator:GetRig()
end

function Target:Snapshot()
	return table.copy(self.component:GetBuild() or {})
end

function Target:Restore(build, component)
	component:SetBuild(table.copy(build))
end

function Target:IsSame(a, b)
	for key, value in pairs(a) do
		if value ~= b[key] then return false end
	end

	for key in pairs(b) do
		if a[key] == nil then return false end
	end

	return true
end

-- the hair and what is worn on the face are not in the way
local function is_head(hit)
	local material = hit.primitive.material
	return material and material.Name == "body/head_skin"
end

-- the bone that a place goes along with the most, as it turns what is bound: its rows and where it moves it
local function get_turn(place)
	local most, bone = 0, 0

	for _, corner in ipairs(place.corners) do
		for _, info in ipairs(corner.bones) do
			if info[2] > most then most, bone = info[2], info[1] end
		end
	end

	local m, out = place.rig.matrices, {}

	for i = 0, 11 do
		out[i] = m[bone + i]
	end

	return out
end

-- a way in the posed model as one of the person as it is made (face.lua)
local function to_person(m, x, y, z)
	local bx, by, bz = m[0] * x + m[4] * y + m[8] * z,
	m[1] * x + m[5] * y + m[9] * z,
	m[2] * x + m[6] * y + m[10] * z
	return -bz, by, bx
end

-- the person that is seen, and the weights without what was dragged
function Target:GetPerson()
	local build = self.component.look.build
	local model = body_model.Get(build.body)
	local key = table.serialize_sorted(build)

	if self.key ~= key or self.person.model ~= model then
		self.key = key
		self.person = self.person and
			self.person.model == model and
			self.person or
			face.New(model)
		self.person.is_body = self.is_body == true
		figure.Apply(self.person, build)
		local plain = table.copy(build)
		plain[figure.Shape] = nil
		self.plain = figure.GetWeights(plain)
	end

	return self.person
end

-- the build with the weights that the person has now
function Target:Show()
	local count = self.person.model.count
	local own = ffi.new("double[?]", count)

	for k = 0, count - 1 do
		own[k] = self.person.weights[k] - self.plain[k]
	end

	local shape = figure.Encode(own, count)
	self.component:ChangeBuilds{[figure.Shape] = shape}
	-- it is a bit rounded there, what is held goes on from how it is here
	self.key = table.serialize_sorted(self.component.look.build)
end

-- the first thing of a face that a ray hits, and whether it is an eye
function Target:FindHit(ray)
	local hit, _, is_eye = face_places.Find(self.component.Owner, ray, is_head)
	return hit, is_eye
end

-- the place of the person at x, y, z, as it is seen from a way
function Target:FindPlace(person, x, y, z, vx, vy, vz)
	return person:Cast(x - vx * BEFORE, y - vy * BEFORE, z - vz * BEFORE, vx, vy, vz)
end

-- the first thing a ray hits: {hit, is_eye, person's hit, view, turn, place}
function Target:Find(ray)
	local owner = self.component.Owner
	local hit, is_eye = self:FindHit(ray)
	local place = hit and hit.corners and flex_drag.FromHit(hit, true)

	if not place then return end

	local x, y, z = 0, 0, 0

	for _, corner in ipairs(place.corners) do
		x, y, z = x + corner.x * corner.share,
		y + corner.y * corner.share,
		z + corner.z * corner.share
	end

	-- a head without a body
	if not self.component.look.outfit then
		local origin = dressing.GetHeadOrigin(self.component.look.build.body)
		x, y, z = x + origin.x, y + origin.y, z + origin.z
	end

	local person, turn = self:GetPerson(), get_turn(place)
	local scale = person.model.Scale
	x, y, z = -z / scale, y / scale, x / scale
	local _, along = face_places.ToModel(owner, hit.position, ray.origin)
	local vx, vy, vz = to_person(turn, along.x, along.y, along.z)
	local found = self:FindPlace(person, x, y, z, vx, vy, vz)

	if not found then return end

	return {
		hit = hit,
		is_eye = is_eye,
		found = found,
		view = {vx, vy, vz},
		turn = turn,
		place = place,
	}
end

function Target:Press(ray, options)
	local at = self:Find(ray)

	if not at then return end

	self.component:SetHeld(true)
	return setmetatable(
		{
			target = self,
			rig = at.place.rig,
			at = at.hit.position,
			from = face_places.ToModel(self.component.Owner, at.hit.position, ray.origin),
			turn = at.turn,
			is_eye = at.is_eye,
			grab = self:GetPerson():Grab(at.found, at.view, options.Split),
		},
		Grab
	)
end

function Target:Hover(ray)
	local hit, is_eye = self:FindHit(ray)

	if not hit then return end

	return {at = hit.position, text = is_eye and "eye" or nil}
end

function Target:ResetAt(ray, options, done)
	local at = self:Find(ray)

	if not at then return end

	self:GetPerson():ResetAt(at.found, options.Split, self.is_body and self.plain or nil)
	self:Show()
	done(self.Name)
end

function Grab:IsValid()
	local target = self.target
	return target:IsValid() and target:GetRig() == self.rig
end

function Grab:Move(goal, ray)
	local target, turn = self.target, self.turn
	local owner = target.component.Owner
	local to = face_places.ToModel(owner, goal, ray.origin)
	local scale = target.person.model.Scale
	local x, y, z = to_person(turn, to.x - self.from.x, to.y - self.from.y, to.z - self.from.z)
	local held = self.grab.held[1]
	local px, py, pz = self.grab:Pull(x / scale, y / scale, z / scale, true)
	-- how far it came, in the posed model again
	local bx, by, bz = (pz - held[3]) * scale, (py - held[2]) * scale, -(px - held[1]) * scale
	self.at = owner.transform:GetWorldMatrix():TransformVector(
		self.from + Vec3(
				turn[0] * bx + turn[1] * by + turn[2] * bz,
				turn[4] * bx + turn[5] * by + turn[6] * bz,
				turn[8] * bx + turn[9] * by + turn[10] * bz
			)
	)
	target:Show()
end

function Grab:Release()
	self.target.person:Update()

	if self.target.component:IsValid() then self.target.component:SetHeld(false) end
end

function Grab:GetName()
	return self.is_eye and "eye" or self.target.Name
end

function Grab:GetTexts()
	local along, limit = self.grab.along_way or 0, self.target.person.limit
	return {
		(
			"%.1f of %.1f"
		):format(along, limit) .. (
			along > limit * 0.97 and
			", few people go further" or
			""
		),
	}
end

return shape_target
