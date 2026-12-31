local Quat = import("goluwa/structs/quat.lua")
local stumble_pose = import("lua/stumble_pose.lua")
local guard_pose = import("lua/guard_pose.lua")
local hit_pose = import("lua/hit_pose.lua")
local reel_pose = import("lua/reel_pose.lua")
local weakened_pose = import("lua/weakened_pose.lua")
local turn_rotation = Quat()
local CREATURE_SEQUENCES = {
	"physflinch1",
	"physflinch2",
	"flinch1",
	"flinchheavy",
	"flinch_head",
	"flinch",
	"pain",
}

local function set_push(inst, pose)
	local push = pose.Owner.transform:GetRotation():GetConjugated():VecMul(pose.ActionDirection)
	inst.push_x, inst.push_z = push.x, push.z
	return math.sqrt(push.x ^ 2 + push.z ^ 2)
end

local function set_push_direction(inst, pose)
	local length = set_push(inst, pose)

	if length > 1e-3 then
		inst.push_x, inst.push_z = inst.push_x / length, inst.push_z / length
	else
		inst.push_x, inst.push_z = 0, 1
	end
end

local function push_springs(inst, pose)
	local push = pose.ActionDirection
	local length = push:GetLength()

	if length > 1e-3 then push = push / length end

	-- the bones are in the frame of the legs
	push = pose.Owner.transform:GetRotation():GetConjugated():VecMul(push)
	push = turn_rotation:Identity():RotateYaw(-pose.turn.offset):VecMul(push)
	hit_pose.Push(
		pose.hits,
		inst.part or "",
		push.x,
		push.y,
		push.z,
		pose.ActionTurn,
		inst.strength
	)
	return push
end

return {
	-- the length of the direction is how far the character is pushed, which the feet step along with
	stagger = {
		Kind = "action",
		Group = "melee",
		Exit = 0.2,
		Stun = true,
		Locomotion = false,
		CreatureSequences = CREATURE_SEQUENCES,
		Init = function(inst, pose)
			set_push(inst, pose)
			inst.stumble = stumble_pose.GetDirection(inst.push_x, inst.push_z)
			reel_pose.Init(inst, inst.push_x, 0, inst.push_z, 0)
			reel_pose.Throw(pose, inst)
		end,
		Bones = stumble_pose.Apply,
	},
	-- on the knees and helpless for as long as the state is on
	weakened = {
		Kind = "state",
		Enter = 0.35,
		Exit = 0.6,
		Stun = true,
		Locomotion = false,
		CreatureUpsideDown = true,
		Body = weakened_pose.ApplyBody,
		Bones = weakened_pose.Apply,
	},
	-- a hit on somebody who is, the weakened state poses it
	weakened_hit = {
		Kind = "action",
		Group = "flinch",
		Passive = true,
		Exit = 0.2,
		Init = function(inst, pose)
			set_push_direction(inst, pose)
			inst.stumble = stumble_pose.GetDirection(inst.push_x, inst.push_z)
		end,
	},
	-- only pushes the springs of hit_pose.lua, which go on after it
	flinch = {
		Kind = "action",
		Group = "flinch",
		Passive = true,
		Exit = 0.15,
		Init = push_springs,
	},
	-- a blade that does not stagger, see reel_pose.lua
	reel = {
		Kind = "action",
		Group = "flinch",
		Passive = true,
		Exit = 0.2,
		Init = function(inst, pose)
			local cut = push_springs(inst, pose)
			reel_pose.Init(inst, cut.x, cut.y, cut.z, pose.ActionTurn)
			reel_pose.Throw(pose, inst)
		end,
		Bones = reel_pose.Apply,
	},
	-- thrown through the air by one
	thrown = {
		Kind = "state",
		Enter = 0.08,
		Exit = 0.3,
		Locomotion = false,
		Body = reel_pose.ApplyThrowBody,
		Bones = reel_pose.ApplyThrow,
	},
	-- a hit that a guard took
	guard_hit = {
		Kind = "action",
		Group = "flinch",
		Passive = true,
		GuardHit = true,
		Exit = 0.2,
		Blend = 0.08,
		Init = set_push_direction,
		Bones = guard_pose.ApplyHit,
	},
}
