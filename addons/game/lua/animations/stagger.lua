local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local aim_pose = import("lua/aim_pose.lua")
local stumble_pose = import("lua/stumble_pose.lua")
local guard_pose = import("lua/guard_pose.lua")
local weakened_pose = import("lua/weakened_pose.lua")
local LIMB_ANGLE = 0.9
local LIMB_ATTACK = 0.06
local LIMB_HOLD = 0.05
local LIMB_DAMP = 5
local LIMB_SPRING = 8
local LIMB_DROP = 0.25
local PARTS = {head = {pivot = "neck", reach = "head", chain = {"head"}}}

for _, side in ipairs{"r", "l"} do
	PARTS["upperarm_" .. side] = {
		pivot = "upperarm_" .. side,
		reach = "hand_" .. side,
		chain = {"upperarm_" .. side, "forearm_" .. side, "hand_" .. side},
	}
	PARTS["forearm_" .. side] = {
		pivot = "forearm_" .. side,
		reach = "hand_" .. side,
		chain = {"forearm_" .. side, "hand_" .. side},
	}
end

local axis = Quat()
local matrix = Matrix44():Identity()

local function limb_envelope(t)
	if t < LIMB_ATTACK then return 1 - (1 - t / LIMB_ATTACK) ^ 3 end

	local h = t - LIMB_ATTACK - LIMB_HOLD

	if h < 0 then return 1 end

	return math.exp(-LIMB_DAMP * h) * math.cos(LIMB_SPRING * h)
end

local function apply_limb(bones, inst)
	local limb = inst.limb

	if not limb then return end

	local pivot = bones[limb.pivot]
	local reach = bones[limb.reach]
	local vx, vy, vz = reach.m30 - pivot.m30, reach.m31 - pivot.m31, reach.m32 - pivot.m32
	local dx, dy, dz = inst.push_x, -LIMB_DROP, inst.push_z
	matrix:SetRotation(
		axis:Identity():Rotate(
			LIMB_ANGLE * limb_envelope(inst.time) * inst.weight,
			vy * dz - vz * dy,
			vz * dx - vx * dz,
			vx * dy - vy * dx
		)
	)
	aim_pose.RotateChain(bones, limb.chain, #limb.chain, pivot, matrix)
end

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
	flinch = {
		Kind = "action",
		Group = "flinch",
		Passive = true,
		Exit = 0.15,
		Init = function(inst, pose)
			inst.limb = PARTS[inst.part]
			set_push_direction(inst, pose)
		end,
		Bones = apply_limb,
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
