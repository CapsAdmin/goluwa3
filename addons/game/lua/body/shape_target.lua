-- for drag_tool.lua: drags the face of a dressed_body or a head_shape to change its shape, which is the sliders of its build, see face_drag.lua. An eyeball holds the
-- eye with its lids. Control: only the slider that gets the closest
local Vec3 = import("goluwa/structs/vec3.lua")
local face_drag = import("lua/body/face_drag.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local heads = import("lua/body/heads.lua")
local face_places = import("lua/face_places.lua")
local shape_target = {}
local NAMED = 4
local Target, Grab, Hover = {Name = "face", Property = "Build"}, {}, {}
Target.__index, Grab.__index, Hover.__index = Target, Grab, Hover

local function get_label(key)
	return (key:gsub("_", " "))
end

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
	if self.component.Owner.animator:GetRig() then
		self.component:PrepareLiveFace()
	end

	local resetting = self.resetting

	if not resetting then return end

	-- it takes a moment until it is known which sliders they are
	if not resetting.place:IsValid() then
		self.resetting = nil
	elseif resetting.place.sliders then
		self.resetting = nil
		local values = {}

		for _, slider in ipairs(resetting.place.sliders) do
			values[slider.key] = self:GetPlain(slider.key)
		end

		self.component:ChangeBuilds(values)

		if resetting.place.sliders[1] then
			resetting.done(get_label(resetting.place.sliders[1].key))
		end
	end
end

-- how much there is of a slider without what was changed
function Target:GetPlain(key)
	local look = self.component.look
	return look.plain_build[key] or face_shapes.GetDefault(key, look.build.body)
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

function Target:Find(ray)
	local hit, _, is_eye = face_places.Find(self.component.Owner, ray, is_head)
	return hit, is_eye
end

function Target:GetPlace(ray)
	local hit, is_eye = self:Find(ray)

	if not hit then return end

	if is_eye then return face_drag.FromEye(self.component, hit, ray.origin), hit end

	return face_drag.FromHit(self.component, hit), hit
end

function Target:Press(ray, options)
	local place, hit = self:GetPlace(ray)

	if not place then return end

	self.component:SetHeld(true)
	local at = hit.position

	-- it is held in the middle, wherever it was taken
	if place.is_eye then
		at = self.component.Owner.transform:GetWorldMatrix():TransformVector(Vec3(place:Get()))
	end

	return setmetatable({target = self, place = place, at = at, is_single = options.Single}, Grab)
end

function Target:ResetAt(ray, _, done)
	local place = self:GetPlace(ray)
	self.resetting = place and {place = place, done = done} or nil
end

function Target:Hover(ray, last)
	local hit, is_eye = self:Find(ray)

	if not hit then return end

	local corner = hit.corners[1]

	-- the same triangle does the same
	if last and last.corner == corner and last.poly == hit.poly then
		last.at = hit.position
		return last
	end

	local place = not is_eye and face_drag.FromHit(self.component, hit) or nil
	return setmetatable(
		{
			at = hit.position,
			corner = corner,
			poly = hit.poly,
			place = place,
			target = self,
			text = is_eye and "eye" or "...",
		},
		Hover
	)
end

function Hover:Cancel()
	if self.place then self.place:Cancel() end
end

-- the ways are there once it is known what the sliders do
function Hover:Update()
	if self.ways or not (self.place and self.place.sliders) then return end

	self.text, self.ways = nil, {}

	for i = 1, math.min(NAMED, #self.place.sliders) do
		local slider = self.place.sliders[i]
		local way = face_places.GetWay(self.target.component.Owner, slider.way)
		self.ways[i] = {
			way = way,
			text = get_label(slider.key) .. (" %.1f mm"):format(way:GetLength() * 1000),
		}
	end
end

function Grab:IsValid()
	return self.place:IsValid()
end

function Grab:Turn(angle, origin)
	return self.place:Turn(angle, origin)
end

function Grab:Move(goal, ray)
	local owner = self.target.component.Owner
	local to, along = face_places.ToModel(owner, goal, ray.origin)
	local x, y, z = self.place:Pull(to.x, to.y, to.z, along.x, along.y, along.z, self.is_single)

	if not x then return end

	local world = owner.transform:GetWorldMatrix()
	self.at = world:TransformVector(Vec3(x, y, z))
	self.ring = {}

	for i, pair in ipairs(self.place:GetRing(x, y, z, along.x, along.y, along.z)) do
		self.ring[i] = {world:TransformVector(pair[1]), world:TransformVector(pair[2])}
	end
end

function Grab:Release()
	self.place:Cancel()

	if self.target.component:IsValid() then self.target.component:SetHeld(false) end
end

-- those that changed the most first
function Grab:GetChanged()
	local out = {}

	for _, slider in ipairs(self.place.sliders or {}) do
		local change = (slider.now or slider.value) - slider.value

		if math.abs(change) > 0.01 then
			out[#out + 1] = {text = get_label(slider.key), change = change}
		end
	end

	table.sort(out, function(a, b)
		return math.abs(a.change) > math.abs(b.change)
	end)

	return out
end

function Grab:GetName()
	local changed = self:GetChanged()
	return changed[2] and
		changed[1].text .. ", " .. changed[2].text or
		changed[1] and
		changed[1].text or
		"face"
end

function Grab:GetTexts()
	local out = {}

	for i, entry in ipairs(self:GetChanged()) do
		out[i] = entry.text .. (" %+.2f"):format(entry.change)
	end

	return out
end

return shape_target
