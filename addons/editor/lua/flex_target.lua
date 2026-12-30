-- for drag_tool.lua: drags the skin of a face to change its expression, which is what the flex component has by hand. An eyeball turns the gaze if
-- config has Gaze. Drag: both sides. Shift: only that side. Control: only the flex that gets the closest
local Vec3 = import("goluwa/structs/vec3.lua")
local event = import("goluwa/event.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local flex_drag = import("goluwa/render3d/animation/flex_drag.lua")
local face_places = import("lua/face_places.lua")
local drag_tool = import("lua/drag_tool.lua")
local flex_target = {}
-- those that move both sides the same way, which is not what pulling at one of them means. In the middle of the face it is
local SKIP_SIDES = {jawLeft = true, jawRight = true, mouthLeft = true, mouthRight = true}
local MIDDLE_WIDTH = 0.012
local NAMED = 4
-- how far the gaze turns, in degrees, and how far the front of a ball is from its middle in meters
local MOST_YAW, MOST_PITCH, BALL = 35, 25, 0.016
local Target, Grab, Gaze = {Name = "expression", Property = "Flexes"}, {}, {}
Target.__index, Grab.__index, Gaze.__index = Target, Grab, Gaze

-- mouthUpperUp is mouth upper up, and so is mouth_upper_up
function flex_target.GetLabel(name)
	return (
		name:gsub("_", " "):gsub("%u", function(letter)
			return " " .. letter:lower()
		end)
	)
end

-- config can have Gaze, and SetFlex(name, value) in place of that of the component
function flex_target.New(component, config)
	return setmetatable({component = component, config = config or {}}, Target)
end

function Target:IsValid()
	return self.component:IsValid() and self.component.Owner:IsValid()
end

function Target:Update() end

function Target:GetFocus()
	return face_places.GetFocus(self.component.Owner)
end

function Target:Snapshot()
	return table.copy(self.component.values)
end

function Target:Restore(values, component)
	component:SetFlexes(table.copy(values))
end

function Target:IsSame(a, b)
	for name, value in pairs(a) do
		if value ~= b[name] then return false end
	end

	for name in pairs(b) do
		if not a[name] then return false end
	end

	return true
end

function Target:Find(ray)
	return face_places.Find(self.component.Owner, ray, flex_drag.FromHit)
end

function Target:GetSkip(hit, is_split)
	if
		is_split or
		face_places.GetSideways(self.component.Owner, hit.position) < MIDDLE_WIDTH
	then
		return
	end

	return SKIP_SIDES
end

function Target:SetFlex(name, value)
	if self.config.SetFlex then return self.config.SetFlex(name, value) end

	self.component:SetShownFlex(name, value)
end

function Target:Press(ray, options)
	local hit, place, is_eye = self:Find(ray)

	if not hit then return end

	if is_eye then
		local eyes = self.component.Owner.eyes

		if not (self.config.Gaze and eyes) then return end

		return setmetatable(
			{
				at = hit.position,
				from = hit.position,
				eyes = eyes,
				yaw = eyes:GetLookYaw(),
				pitch = eyes:GetLookPitch(),
			},
			Gaze
		)
	end

	return setmetatable(
		{
			target = self,
			at = hit.position,
			rig = place.rig,
			-- the flexes start where they are, and the mouse stays where it took hold
			pull = flex_drag.New(
				place,
				{
					Split = options.Split,
					Single = options.Single,
					Skip = self:GetSkip(hit, options.Split),
				}
			),
		},
		Grab
	)
end

function Target:ResetAt(ray, options, done)
	local hit, place, is_eye = self:Find(ray)

	if is_eye and self.config.Gaze then
		self.component.Owner.eyes:SetLookYaw(0)
		self.component.Owner.eyes:SetLookPitch(0)
	elseif place then
		local groups = place:GetGroups(options.Split)

		for _, group in ipairs(groups) do
			for _, name in ipairs(group.controllers) do
				self.component:SetFlexByName(name, 0)
			end
		end

		if groups[1] then done(flex_target.GetLabel(groups[1].name)) end
	end
end

function Target:Hover(ray, last)
	local hit, place, is_eye = self:Find(ray)

	if not hit or is_eye and not self.config.Gaze then return end

	local corner = hit.corners[1]

	-- the same triangle does the same
	if last and last.corner == corner and last.poly == hit.poly then
		last.at = hit.position
		return last
	end

	local ways

	if place then
		ways = {}

		for i, group in ipairs(place:GetGroups(false, self:GetSkip(hit))) do
			if i > NAMED then break end

			local way = face_places.GetWay(self.component.Owner, group.way)
			ways[i] = {
				way = way,
				text = flex_target.GetLabel(group.name) .. (" %.1f mm"):format(way:GetLength() * 1000),
			}
		end
	end

	return {
		at = hit.position,
		corner = corner,
		poly = hit.poly,
		text = is_eye and "gaze" or nil,
		ways = ways,
	}
end

function Grab:IsValid()
	return self.target.component.Owner.animator:GetRig() == self.rig
end

function Grab:Move(goal, ray)
	local owner = self.target.component.Owner
	local to, along = face_places.ToModel(owner, goal, ray.origin)
	local values, x, y, z = self.pull:Pull(to.x, to.y, to.z, along.x, along.y, along.z)

	for name, value in pairs(values) do
		if math.abs(value - self.target.component:GetShownFlex(name)) > 1e-4 then
			self.target:SetFlex(name, math.abs(value) < 1e-3 and 0 or value)
		end
	end

	self.at = owner.transform:GetWorldMatrix():TransformVector(Vec3(x, y, z))
end

function Grab:Release() end

function Grab:GetName()
	local names = {}

	for _, group in ipairs(self.pull.groups) do
		if
			math.abs(self.target.component:GetShownFlex(group.controllers[1])) > 0.01 and
			#names < 2
		then
			names[#names + 1] = flex_target.GetLabel(group.name)
		end
	end

	return names[1] and table.concat(names, ", ") or "expression"
end

function Grab:GetTexts()
	local out = {}

	for _, group in ipairs(self.pull.groups) do
		local value = self.target.component:GetShownFlex(group.controllers[1])

		if math.abs(value) > 0.01 then
			out[#out + 1] = flex_target.GetLabel(group.name) .. (" %.2f"):format(value)
		end
	end

	return out
end

function Gaze:IsValid()
	return self.eyes:IsValid()
end

-- as far as the front of the ball would go
function Gaze:Move(goal)
	local cam = render3d.GetMainCamera():GetRotation()
	local moved = (goal - self.from) * math.deg(1 / BALL)
	self.at = goal
	self.eyes:SetLookYaw(math.clamp(self.yaw + moved:Dot(cam:GetRight()), -MOST_YAW, MOST_YAW))
	self.eyes:SetLookPitch(math.clamp(self.pitch + moved:Dot(cam:GetUp()), -MOST_PITCH, MOST_PITCH))
end

function Gaze:Release() end

function Gaze:GetName()
	return "gaze"
end

function Gaze:GetTexts()
	return {"gaze"}
end

event.AddListener("FlexProperties", "flex_target", function(component, out)
	if not component:GetFlexNames()[1] then return end

	drag_tool.AddRows(
		out,
		component,
		{
			text = "drag the face",
			button = "Edit expression",
			key = "Expression",
			new = flex_target.New,
		}
	)
end)

return flex_target
