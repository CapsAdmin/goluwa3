-- for drag_tool.lua: drags the joints of a character to change the pose it is held in on the stage (stage.lua). A hand and a foot take the whole
-- limb along, an elbow, a knee and a shoulder what is above them, the chest bends the back. The wheel turns what is held. Shift: both
-- sides. Nothing of it is on the character, config.Get() returns how the bones are turned (Adjust in stage_pose.lua) and config.Set(turns) changes it
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local biped = import("lua/biped.lua")
local pose_target = {}
-- how near to a joint a ray is taken to be at it, in meters and for each meter it is away
local NEAR, NEAR_FAR = 0.05, 0.015
-- how much of its length a limb is stretched to at most, so that it does not snap straight
local STRETCH = 0.999
local ROUNDS = 8
-- chain are the bones that turn to take the joint along. A limb has two, and way is where its middle goes when it was straight
local JOINTS = {
	{name = "head", text = "head", chain = {"neck", "head"}, is_head = true},
	{name = "back", text = "chest", chain = {"waist", "spine", "chest"}},
}

for _, side in ipairs{"l", "r"} do
	local who = side == "l" and "left " or "right "

	for _, info in ipairs{
		{"hand", "hand", {"upperarm", "forearm"}, Vec3(0, -0.2, 1)},
		{"forearm", "elbow", {"upperarm"}},
		{"upperarm", "shoulder", {"clavicle"}},
		{"foot", "foot", {"thigh", "calf"}, Vec3(0, 0, -1)},
		{"calf", "knee", {"thigh"}},
	} do
		local chain = {}

		for i, name in ipairs(info[3]) do
			chain[i] = name .. "_" .. side
		end

		JOINTS[#JOINTS + 1] = {
			name = info[1] .. "_" .. side,
			text = who .. info[2],
			chain = chain,
			way = info[4],
			other = info[1] .. "_" .. (side == "l" and "r" or "l"),
		}
	end
end

local by_name = {}

for _, joint in ipairs(JOINTS) do
	by_name[joint.name] = joint
end

local Target, Grab = {Name = "pose", AnySelection = true}, {}
Target.__index, Grab.__index = Target, Grab

-- driver is the source_pose of the model
function pose_target.New(driver, config)
	return setmetatable({component = driver, config = config}, Target)
end

function Target:GetRig()
	local animator = self.component.Owner.animator
	return animator and animator:GetRig()
end

function Target:IsValid()
	return self.component:IsValid() and self.component.Owner:IsValid()
end

function Target:Update() end

-- the camera stays where it is
function Target:GetFocus() end

function Target:Snapshot()
	return table.shallow_copy(self.config.Get())
end

function Target:Restore(turns)
	self.config.Set(table.shallow_copy(turns))
end

function Target:IsSame()
	return false
end

local function get_position(rig, name)
	return Vec3(rig:GetBonePosition(biped.GetBoneName(rig, name)))
end

-- where a joint is in the model. The head is taken between the eyes
local function get_place(rig, joint)
	local eyes = joint.is_head and rig.skeleton.Eyes

	if eyes and eyes[1] then
		local at = Vec3()

		for _, eye in ipairs(eyes) do
			at = at + Vec3(rig:GetBonePosition(eye.name)) / #eyes
		end

		return at
	end

	return get_position(rig, joint.name)
end

local function to_world(self, at)
	return Vec3(self.component.Owner.transform:GetWorldMatrix():TransformVectorUnpacked(at.x, at.y, at.z))
end

local function to_model(self, at)
	return Vec3(self.component.Owner.transform:GetWorldMatrixInverse():TransformVectorUnpacked(at.x, at.y, at.z))
end

local function has_joint(rig, joint)
	if not biped.HasBone(rig, joint.name) then return false end

	for _, name in ipairs(joint.chain) do
		if not biped.HasBone(rig, name) then return false end
	end

	return true
end

-- calls draw with each joint and where it is in the world
function Target:EachJoint(draw)
	local rig = self:GetRig()

	if not rig then return end

	for _, joint in ipairs(JOINTS) do
		if has_joint(rig, joint) then
			draw(joint, to_world(self, get_place(rig, joint)))
		end
	end
end

function Target:Find(ray)
	local best, best_at, least = nil, nil, 1

	self:EachJoint(function(joint, at)
		local along = (at - ray.origin):Dot(ray.direction)

		if along <= 0 then return end

		local far = (at - ray.origin - ray.direction * along):GetLength() / (NEAR + NEAR_FAR * along)

		if far < least then best, best_at, least = joint, at, far end
	end)

	return best, best_at
end

function Target:Hover(ray, last)
	local joint, at = self:Find(ray)

	if not joint then return end

	if last and last.joint == joint then
		last.at = at
		return last
	end

	return {joint = joint, at = at, text = joint.text}
end

-- the turn from one way to another, or only a share of it
local function get_turn(from, to, share)
	from, to = from:GetNormalized(), to:GetNormalized()
	local axis = from:GetCross(to)
	local length = axis:GetLength()

	if length < 1e-6 then return Quat(0, 0, 0, 1) end

	return QuatFromAxis(math.atan2(length, from:Dot(to)) * (share or 1), axis / length)
end

-- how the bones of a joint are turned in the model so that it gets to a place: a list for the chain
local function solve_limb(places, goal, way)
	local a, b, c = places[1], places[2], places[3]
	local upper, lower = (b - a):GetLength(), (c - b):GetLength()
	local to = goal - a
	local far = math.clamp(to:GetLength(), math.abs(upper - lower) * 1.05 + 0.01, (upper + lower) * STRETCH)

	if to:GetLength() < 1e-4 then to = c - a end

	to = to:GetNormalized()
	local straight = (c - a):GetNormalized()
	local swing = get_turn(straight, to)
	local out = b - a - straight * (b - a):Dot(straight)

	if way or out:GetLength() < upper * 0.03 then
		out = way or out
	else
		out = swing:VecMul(out)
	end

	out = out - to * out:Dot(to)

	if out:GetLength() < 1e-5 then out = Vec3(0, 0, 1) - to * to.z end

	out = out:GetNormalized()
	local along = (upper * upper + far * far - lower * lower) / (2 * upper * far)
	along = math.clamp(along, -1, 1)
	local middle = to * (along * upper) + out * (math.sqrt(1 - along * along) * upper)
	local first = get_turn(swing:VecMul(b - a), middle) * swing
	local second = get_turn(first:VecMul(c - b), to * far - middle) * first
	return {first, second}, middle
end

local function solve_chain(places, goal)
	local count = #places - 1
	local at, turns = {}, {}

	for i, place in ipairs(places) do
		at[i], turns[i] = place, Quat(0, 0, 0, 1)
	end

	for _ = 1, ROUNDS do
		for i = 1, count do
			local turn = get_turn(at[count + 1] - at[i], goal - at[i], 1 / (count - i + 1))

			for j = i, count do
				turns[j] = turn * turns[j]
			end

			for j = i + 1, count + 1 do
				at[j] = at[i] + turn:VecMul(at[j] - at[i])
			end
		end
	end

	turns[count + 1] = nil
	return turns
end

-- how one joint and what takes it along are when it is taken
local function take(self, joint)
	local rig = self:GetRig()
	local side = {joint = joint, places = {}, rotations = {}, names = {}}

	for i, name in ipairs(joint.chain) do
		side.places[i] = get_position(rig, name)
		side.names[i] = biped.GetBoneName(rig, name)
		side.rotations[i] = rig:GetBone(side.names[i]):GetRotation()
	end

	side.places[#side.places + 1] = get_place(rig, joint)
	side.own = biped.GetBoneName(rig, joint.name)
	side.own_rotation = rig:GetBone(side.own):GetRotation()
	return side
end

-- adds to turns what gets a joint to a place, with what is held turned around an axis
local function pull(side, turns, goal, way, axis, angle)
	local joint = side.joint
	local whole, middle

	if joint.way then
		-- one that was straight bends as an elbow and a knee do
		local a, b, c = side.places[1], side.places[2], side.places[3]
		local straight = (c - a):GetNormalized()
		local out = b - a - straight * (b - a):Dot(straight)

		if not way and out:GetLength() < (b - a):GetLength() * 0.03 then
			way = joint.way
		end

		whole, middle = solve_limb(side.places, goal, way)
	else
		whole = solve_chain(side.places, goal)
	end

	local before

	for i, name in ipairs(side.names) do
		local rotation = side.rotations[i]
		local own = before and before:GetConjugated() * whole[i] or whole[i]
		turns[name] = (
			(
				turns[name] or
				Quat(0, 0, 0, 1)
			) * (
				rotation:GetConjugated() * own * rotation
			)
		):GetNormalized()
		before = whole[i]
	end

	if axis and angle ~= 0 then
		local rotation = before * side.own_rotation
		turns[side.own] = (
			(
				turns[side.own] or
				Quat(0, 0, 0, 1)
			) * (
				rotation:GetConjugated() * QuatFromAxis(angle, axis) * rotation
			)
		):GetNormalized()
	end

	return middle
end

function Target:Press(ray, options)
	local joint, at = self:Find(ray)

	if not joint then return end

	local other = options.Split and joint.other and by_name[joint.other]
	return setmetatable(
		{
			target = self,
			rig = self:GetRig(),
			at = at,
			joint = joint,
			side = take(self, joint),
			other = other and has_joint(self:GetRig(), other) and take(self, other) or nil,
			start = self:Snapshot(),
			goal_model = to_model(self, at),
			angle = 0,
		},
		Grab
	)
end

function Target:ResetAt(ray, options, done)
	local joint = self:Find(ray)

	if not joint then return end

	local rig, turns = self:GetRig(), self:Snapshot()

	for _, joint in ipairs{joint, options.Split and joint.other and by_name[joint.other] or nil} do
		turns[biped.GetBoneName(rig, joint.name)] = nil

		for _, name in ipairs(joint.chain) do
			turns[biped.GetBoneName(rig, name)] = nil
		end
	end

	self:Restore(turns)
	done(joint.text)
end

function Grab:IsValid()
	return self.target:IsValid() and self.target:GetRig() == self.rig
end

function Grab:Apply()
	local turns, goal, axis = table.shallow_copy(self.start), self.goal_model, self.axis
	local middle = pull(self.side, turns, goal, nil, axis, self.angle)

	if self.other then
		pull(
			self.other,
			turns,
			Vec3(-goal.x, goal.y, goal.z),
			middle and Vec3(-middle.x, middle.y, middle.z),
			axis and Vec3(axis.x, -axis.y, -axis.z),
			self.angle
		)
	end

	self.target.config.Set(turns)
end

function Grab:Move(goal)
	local goal_model = to_model(self.target, goal)
	-- it is posed in the next frame
	self.at = to_world(self.target, get_place(self.rig, self.joint))

	if (goal_model - self.goal_model):GetLength() < 1e-5 then return end

	self.goal_model = goal_model
	self:Apply()
end

function Grab:Turn(radians, origin)
	-- around the way it is seen
	self.axis = (to_model(self.target, origin) - to_model(self.target, self.at)):GetNormalized()
	self.angle = -radians
	self:Apply()
	return true
end

function Grab:Release() end

function Grab:GetName()
	return self.joint.text
end

function Grab:GetTexts()
	return {self.other and "both sides" or self.joint.text}
end

return pose_target
