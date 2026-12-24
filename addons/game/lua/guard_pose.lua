local animations = import("lua/animations.lua")
local body_pose = import("lua/body_pose.lua")
-- how a character stands behind a raised shield, and how a hit on any guard goes through whoever holds it. The
-- numbers are those of body_pose
local guard_pose = {}
guard_pose.Duration = 0.5
-- the left shoulder is turned to the hit, the knees are bent and the head is behind the rim
guard_pose.Pelvis = {0, -0.11, 0.03, -0.06, -0.5, 0}
guard_pose.Spine = {-0.45, -0.12, 0}
guard_pose.Head = {0.25, 0.55, 0}
guard_pose.ArmRight = {-0.15, 0.25, 0.7}
guard_pose.FootLeft = {0.02, 0, -0.2, 0}
guard_pose.FootRight = {0.07, 0, 0.17, 0}
-- the feet walk as they do without a shield from this speed on
guard_pose.WalkSpeed = 1.2
-- how far a hit moves the hips, how much it bends the body and how far the shield is pushed in, in lengths of the arm
guard_pose.HitShift = 0.07
guard_pose.HitSink = 0.04
guard_pose.HitLean = 0.09
guard_pose.HitBend = 0.22
guard_pose.HitShield = 0.13
local ATTACK = 0.045
local HOLD = 0.04
local DAMP = 9
local SPRING = 11
local stance = body_pose.NewFrame()
local hit = body_pose.NewFrame()

local function set(out, from, scale)
	for i = 1, #out do
		out[i] = from[i] * scale
	end
end

-- a move has a stance of its own, and there is none in the air
local function get_stance(pose)
	local weight = animations.GetWeight(pose, "block") * (1 - animations.GetWeight(pose, "air"))

	for i = 1, #pose.anims do
		local inst = pose.anims[i]
		local def = inst.def

		if def.Kind == "action" and not def.Passive and def.Group == "melee" then
			weight = weight * (1 - math.min(inst.weight, 1))
		end
	end

	return weight
end

function guard_pose.ApplyStance(bones, pose, weight)
	weight = weight * get_stance(pose)

	if weight < 0.001 then return end

	local speed = math.sqrt(pose.forward_speed ^ 2 + pose.right_speed ^ 2)
	local planted = math.max(1 - speed / guard_pose.WalkSpeed, 0)
	set(stance.pelvis, guard_pose.Pelvis, 1)
	set(stance.spine, guard_pose.Spine, 1)
	set(stance.head, guard_pose.Head, 1)
	set(stance.arm_r, guard_pose.ArmRight, 1)
	set(stance.foot_l, guard_pose.FootLeft, planted)
	set(stance.foot_r, guard_pose.FootRight, planted)
	body_pose.Apply(bones, stance, weight, pose)
end

local function envelope(t)
	if t < ATTACK then return 1 - (1 - t / ATTACK) ^ 3 end

	local h = t - ATTACK - HOLD

	if h < 0 then return 1 end

	return math.exp(-DAMP * h) * math.cos(SPRING * h)
end

-- how far a hit on the guard has pushed it in, 1 at most, a little under 0 as it springs back
function guard_pose.GetHit(pose)
	local amount = 0

	for i = 1, #pose.anims do
		local inst = pose.anims[i]

		if inst.def.GuardHit then amount = amount + envelope(inst.time) * inst.weight end
	end

	return amount
end

function guard_pose.ApplyHit(bones, inst, pose)
	local amount = envelope(inst.time)
	local x, z = inst.push_x * amount, inst.push_z * amount
	local pelvis, spine, head = hit.pelvis, hit.spine, hit.head
	pelvis[1], pelvis[2], pelvis[3] = x * guard_pose.HitShift,
	-math.abs(amount) * guard_pose.HitSink,
	z * guard_pose.HitShift
	pelvis[4], pelvis[6] = z * guard_pose.HitLean, -x * guard_pose.HitLean
	spine[1], spine[3] = z * guard_pose.HitBend, -x * guard_pose.HitBend
	head[1], head[3] = -z * guard_pose.HitBend, x * guard_pose.HitBend
	body_pose.Apply(bones, hit, inst.weight, pose)
end

return guard_pose
