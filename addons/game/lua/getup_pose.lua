local Matrix44 = import("goluwa/structs/matrix44.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local biped = import("lua/biped.lua")
local joint_range = import("lua/joint_range.lua")
local knockout_pose = import("lua/knockout_pose.lua")
local getup_pose = {}
getup_pose.Duration = 0.7
-- the body is off the ground with its limbs drawn in before it turns upright
local HOP = 0.22
local TURN_START, TURN_END = 0.06, 0.78
local LIMB_DELAY = 0.15
-- legs are drawn up during the hop and land bent, how far each joint is turned forwards at most
local TUCK = {thigh = 1.15, calf = -2, foot = 0.85}
local TUCK_START, TUCK_PEAK = 0.05, 0.5
local PLANT_START, PLANT_END = 0.4, 0.6
local SIDE = Vec3(1, 0, 0)
local matrix = Matrix44()
local from_rotation, to_rotation, rotation = Quat(), Quat(), Quat()
local offset = Vec3()

-- a joint of a person goes from one pose to the other by its angles, which keeps it in its range, and is drawn up around its own axis
local function turn_joint(joint, from, to, k, bend)
	local a, b, c = joint_range.GetAngles(joint, from)
	local x, y, z = joint_range.GetAngles(joint, to)
	x, y, z = a + (x - a) * k, b + (y - b) * k, c + (z - c) * k
	bend = math.abs(bend)

	if joint.hinge then
		x = math.min(x + bend, math.max(x, joint.limits[1][2]))
	else
		y = math.min(y + bend, math.max(y, joint.limits[2][2]))
	end

	return joint_range.GetRotation(joint, x, y, z, Quat())
end

local function smooth(t)
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function get_legs(rig)
	local bends, feet = {}, {}

	for _, side in ipairs{"l", "r"} do
		for joint, bend in pairs(TUCK) do
			local name = joint .. "_" .. side

			if biped.HasBone(rig, name) then
				local index = rig.bone_indices[biped.GetBoneName(rig, name):lower()]
				bends[index] = bend

				if joint == "foot" then feet[#feet + 1] = index end
			end
		end
	end

	return bends, feet
end

function getup_pose.New(rig, position, entity_rotation, scale)
	local bends, feet = get_legs(rig)
	return {
		bends = bends,
		feet = feet,
		rig = rig,
		time = 0,
		locals = knockout_pose.ReadLocals(rig, rig.skeleton:CreatePose()),
		target = rig.skeleton:CreatePose(),
		position = position:Copy(),
		rotation = entity_rotation:Copy(),
		scale = scale,
		core = knockout_pose.GetCore(rig),
		masses = knockout_pose.GetMasses(rig),
		rotations = {},
		positions = {},
	}
end

local function get_core_position(self, locals)
	local parents = self.rig.skeleton.parents
	local index = self.core
	local x, y, z = 0, 0, 0

	while index >= 0 do
		local p = index * 7
		rotation:Set(locals[p + 3], locals[p + 4], locals[p + 5], locals[p + 6])
		offset:Set(x, y, z)
		Quat.SetVecMul(offset, rotation, offset)
		x, y, z = offset.x + locals[p], offset.y + locals[p + 1], offset.z + locals[p + 2]
		index = parents[index]
	end

	return Vec3(x, y, z)
end

-- each bone turns in its parent from how it lay to how it is animated, so no limb goes through the body and any skeleton can
-- do it, while the body as a whole hops around its middle until it is upright
function getup_pose.Apply(self, position, entity_rotation, dt)
	self.time = self.time + dt
	local t = self.time / getup_pose.Duration

	if t >= 1 then return false end

	local rig = self.rig
	local skeleton = rig.skeleton
	local names, parents, masses = skeleton.BoneNames, skeleton.parents, self.masses
	local from, to = self.locals, knockout_pose.ReadLocals(rig, self.target)
	local inverse = entity_rotation:GetConjugated()
	local turn = inverse * self.rotation
	local shift = inverse:VecMul(self.position - position) / self.scale
	local up = inverse:VecMul(Vec3(0, 1, 0))
	local start = turn:VecMul(get_core_position(self, from)) + shift
	local stop = get_core_position(self, to)
	local along = smooth((t - TURN_START) / (TURN_END - TURN_START))
	local height = math.sin(math.pi * math.clamp(t / TURN_END, 0, 1))
	local core = start + (
			stop - start
		) * along + up * (
			height * HOP * math.abs((stop - start):Dot(up))
		)
	local rotations, positions = self.rotations, self.positions
	local bends, feet = self.bends, self.feet
	local tuck = smooth((t - TUCK_START) / (TUCK_PEAK - TUCK_START)) * (
			1 - smooth((t - TUCK_PEAK) / (1 - TUCK_PEAK))
		)
	local side = Quat():Identity():Interpolate(turn, 1 - along):VecMul(SIDE)
	local ground = math.huge

	for _, index in ipairs(feet) do
		ground = math.min(ground, rig.world[index * 12 + 7])
	end

	for index = 0, skeleton.BoneCount - 1 do
		local p = index * 7
		local parent = parents[index]
		from_rotation:Set(from[p + 3], from[p + 4], from[p + 5], from[p + 6])
		to_rotation:Set(to[p + 3], to[p + 4], to[p + 5], to[p + 6])
		local k = along

		if parent >= 0 then
			k = smooth((t - LIMB_DELAY * (1 - masses[index])) / (1 - LIMB_DELAY))
		else
			Quat.SetMul(from_rotation, turn, from_rotation)
		end

		local joint = joint_range.GetOfBone(skeleton, index)
		local bend = bends[index]
		local bone_rotation = joint and
			turn_joint(joint, from_rotation, to_rotation, k, (bend or 0) * tuck) or
			from_rotation:Interpolate(to_rotation, k)
		local bone_position = Vec3(
			from[p] + (to[p] - from[p]) * k,
			from[p + 1] + (to[p + 1] - from[p + 1]) * k,
			from[p + 2] + (to[p + 2] - from[p + 2]) * k
		)

		if parent >= 0 then
			bone_position = positions[parent] + rotations[parent]:VecMul(bone_position)
			bone_rotation = rotations[parent] * bone_rotation
		end

		if bend and not joint then
			bone_rotation = QuatFromAxis(bend * tuck, side) * bone_rotation
		end

		rotations[index], positions[index] = bone_rotation, bone_position
	end

	local move = core - positions[self.core]

	-- the feet stay where they came down while the legs straighten under the body
	if feet[1] then
		local lowest = math.huge

		for _, index in ipairs(feet) do
			lowest = math.min(lowest, positions[index].y + move.y)
		end

		move.y = move.y + (
				ground - lowest
			) * smooth((t - PLANT_START) / (PLANT_END - PLANT_START))
	end

	for index = 0, skeleton.BoneCount - 1 do
		local bone_position = positions[index]
		matrix:Identity()
		matrix:SetRotation(rotations[index])
		matrix:SetTranslation(bone_position.x + move.x, bone_position.y + move.y, bone_position.z + move.z)
		rig:SetBone(names[index + 1], matrix, "model")
	end

	rig:Compute()
	return true
end

function getup_pose.Release(self)
	local rig = self.rig

	for _, name in ipairs(rig.skeleton.BoneNames) do
		rig:ClearBone(name)
	end
end

return getup_pose
