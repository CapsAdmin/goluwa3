local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local aim_pose = import("lua/aim_pose.lua")
local aim_follow = import("lua/aim_follow.lua")
local body_pose = import("lua/body_pose.lua")
local leg_pose = import("lua/leg_pose.lua")
local animations = import("lua/animations.lua")
-- what is hit is pushed the way the blow went and springs back, over whatever the character is doing: the chest turns
-- around the side that was hit, the head snaps, a leg gives in and what is in the hands is knocked off its line. Only what
-- is seen is, the aim and what can be hit are not from here. Hits that take somebody off balance are in stumble_pose.lua
local hit_pose = {}
-- Frequency = how fast it goes there and comes back, in radians per second
-- Damping = 1 does not swing past where it was, less does
-- Limit = the furthest it goes, however many hits there are
hit_pose.Layers = {
	head = {Frequency = 20, Damping = 0.5, Limit = math.rad(40)},
	-- only half of the aim is in the back, so this is twice of what is seen
	torso = {Frequency = 15, Damping = 0.45, Limit = math.rad(56)},
	gun = {Frequency = 14, Damping = 0.45, Limit = math.rad(24)},
	-- no two of the limbs swing at the same rate
	arm_r = {Frequency = 12, Damping = 0.38, Limit = 1.2},
	arm_l = {Frequency = 9.5, Damping = 0.35, Limit = 1.2},
	elbow_r = {Frequency = 10.5, Damping = 0.4, Limit = 1.2},
	elbow_l = {Frequency = 13.5, Damping = 0.4, Limit = 1.2},
	leg_r = {Frequency = 12, Damping = 0.6, Limit = 0.6},
	leg_l = {Frequency = 12, Damping = 0.6, Limit = 0.6},
	knee_r = {Frequency = 11, Damping = 0.7, Limit = 1.2},
	knee_l = {Frequency = 11, Damping = 0.7, Limit = 1.2},
	-- in meters
	hips = {Frequency = 10, Damping = 0.7, Limit = 0.08},
}
-- how far the strongest hit pushes each of them, by what it hits. A turn is around the side it hits, negative goes against
-- the blow: somebody hit in the belly folds over it. Drop is how far the hips sink. Only what is hit below the chest moves the
-- hips, as the feet are held where they are then, which shows in the knees
hit_pose.Zones = {
	head = {
		head = {Push = math.rad(32), Turn = math.rad(20)},
		torso = {Push = math.rad(14), Turn = math.rad(10)},
		gun = {Push = math.rad(5), Turn = math.rad(4)},
	},
	torso = {
		-- it is left behind for a moment
		head = {Push = math.rad(-9), Turn = math.rad(-5)},
		torso = {Push = math.rad(34), Turn = math.rad(32)},
		gun = {Push = math.rad(12), Turn = math.rad(12)},
	},
	pelvis = {
		head = {Push = math.rad(-8), Turn = 0},
		torso = {Push = math.rad(-26), Turn = math.rad(14)},
		gun = {Push = math.rad(-7), Turn = math.rad(6)},
		hips = {Push = 0.045, Drop = 0.02},
	},
	arm = {
		head = {Push = math.rad(-4), Turn = math.rad(-4)},
		torso = {Push = math.rad(16), Turn = math.rad(36)},
		gun = {Push = math.rad(9), Turn = math.rad(18)},
		arm = 0.9,
	},
	leg = {
		torso = {Push = math.rad(-14), Turn = math.rad(8)},
		gun = {Push = math.rad(-6), Turn = math.rad(4)},
		hips = {Push = 0, Drop = 0.035},
		-- how far the leg swings, and how far its knee bends
		leg = 0.3,
		knee = 1,
	},
}
-- how far from the middle of the body a blow lands that turns it the most
hit_pose.TurnReach = 0.22
local MAX_REACH = 1.2
-- an arm that is thrown about falls a little as well
local ARM_DROP = 0.25
-- an arm that hangs stays behind the shoulder it hangs from, by this much of how far the chest goes, and the elbow bends
local ARM_LAG = 0.7
local ELBOW_LAG = 0.8
local ZERO_HIPS = {Push = 0, Drop = 0}
local FADE = 12
local MAX_STEP = 1 / 240
local MAX_TIME = 0.1
local REST = 1e-4
local ARM_WORDS = {"arm", "hand", "clavicle"}
local LEG_WORDS = {"thigh", "calf", "leg", "foot", "toe"}

local function has_word(name, words)
	for _, word in ipairs(words) do
		if name:find(word, 1, true) then return true end
	end

	return false
end

-- the parts of a model are named by whoever made it, like ValveBiped.Bip01_R_UpperArm
function hit_pose.GetZone(part)
	local name = part:lower()
	local side

	if name:find("_r_", 1, true) or name:sub(-2) == "_r" or name:find("right", 1, true) then
		side = "r"
	elseif name:find("_l_", 1, true) or name:sub(-2) == "_l" or name:find("left", 1, true) then
		side = "l"
	end

	if name:find("head", 1, true) or name:find("neck", 1, true) then
		return "head"
	end

	if name:find("pelvis", 1, true) then return "pelvis" end

	if side and has_word(name, ARM_WORDS) then
		local lower = name:find("forearm", 1, true) or name:find("hand", 1, true)
		return "arm", side, lower ~= nil
	end

	if side and has_word(name, LEG_WORDS) then return "leg", side end

	return "torso"
end

-- which way a blow turns whoever it hits, -1 to 1: one on the right side that goes back turns it to the right
function hit_pose.GetTurn(position, direction, center, scale)
	local x, z = position.x - center.x, position.z - center.z

	-- a blow that does not say where it was
	if x * x + z * z > (MAX_REACH * scale) ^ 2 then return 0 end

	local length = direction:GetLength()

	if length < 1e-3 then return 0 end

	return math.clamp((z * direction.x - x * direction.z) / length / (hit_pose.TurnReach * scale), -1, 1)
end

function hit_pose.New()
	local state = {amount = 0, active = false, lower_r = false, lower_l = false}

	for name in pairs(hit_pose.Layers) do
		-- where it is from where it should be, and how fast that changes
		state[name] = {0, 0, 0, 0, 0, 0}
	end

	return state
end

-- the speed that has a spring go as far as 1 before it turns around
local function get_kick(layer)
	local d = layer.Damping
	return layer.Frequency * math.exp(d / math.sqrt(1 - d * d) * math.acos(d))
end

local function kick(state, name, x, y, z)
	local spring, speed = state[name], get_kick(hit_pose.Layers[name])
	spring[4] = spring[4] + x * speed
	spring[5] = spring[5] + y * speed
	spring[6] = spring[6] + z * speed
end

-- the push is where the blow went in the frame of the body, x is right and z is back, no longer than 1
function hit_pose.Push(state, part, x, y, z, turn, strength)
	local zone, side, lower = hit_pose.GetZone(part)
	local shares = hit_pose.Zones[zone]
	state.active = true

	for _, name in ipairs{"head", "torso", "gun"} do
		local share = shares[name]

		if share then
			local push = share.Push * strength
			kick(state, name, z * push, turn * share.Turn * strength, -x * push)
		end
	end

	local hips = shares.hips or ZERO_HIPS
	-- one from above goes into the legs
	kick(
		state,
		"hips",
		x * hips.Push * strength,
		-(hips.Drop + math.abs(y) * 0.05) * strength,
		z * hips.Push * strength
	)
	local chest = shares.torso
	local push, twist = math.abs(chest.Push) * ARM_LAG * strength, turn * chest.Turn * ARM_LAG * strength

	for _, name in ipairs{"r", "l"} do
		if shares.arm and side == name then
			local throw = shares.arm * strength
			state["lower_" .. name] = lower
			kick(state, "arm_" .. name, x * throw, -ARM_DROP * throw, z * throw)
		else
			-- a turn takes one of the shoulders forward and the other one back
			local loose = math.randomf(0.5, 1.4)
			state["lower_" .. name] = false
			kick(
				state,
				"arm_" .. name,
				-x * push * loose,
				0,
				(-z * push + (name == "r" and twist or -twist)) * loose
			)
		end

		kick(
			state,
			"elbow_" .. name,
			(push + math.abs(twist)) * ELBOW_LAG * math.randomf(0.3, 1.3),
			0,
			0
		)
	end

	if shares.leg then
		local swing = shares.leg * strength
		kick(state, "leg_" .. side, x * swing, 0, z * swing)
		kick(state, "knee_" .. side, shares.knee * strength, 0, 0)
	end
end

local function update_layer(spring, layer, dt)
	local w, limit = layer.Frequency, layer.Limit
	local count = math.ceil(dt / MAX_STEP)
	local step = dt / count
	local moving = false

	for i = 1, 3 do
		local offset, velocity = spring[i], spring[i + 3]

		for _ = 1, count do
			velocity = velocity - (offset * w * w + velocity * 2 * layer.Damping * w) * step
			offset = offset + velocity * step

			if offset > limit then
				offset, velocity = limit, math.min(velocity, 0)
			elseif offset < -limit then
				offset, velocity = -limit, math.max(velocity, 0)
			end
		end

		if math.abs(offset) < REST and math.abs(velocity) < REST * w then
			offset, velocity = 0, 0
		else
			moving = true
		end

		spring[i], spring[i + 3] = offset, velocity
	end

	return moving
end

function hit_pose.Update(state, pose, dt)
	if not state.active then
		state.amount = 1
		return
	end

	local target = aim_follow.HasAim(pose) and 1 or 0
	state.amount = state.amount + (target - state.amount) * (1 - math.exp(-FADE * dt))

	if dt <= 0 then return end

	local time = math.min(dt, MAX_TIME)
	local active = false

	for name, layer in pairs(hit_pose.Layers) do
		if update_layer(state[name], layer, time) then active = true end
	end

	state.active = active
end

local turned = Quat()
local source = Quat()

-- turns a rotation in the frame of the body around x, y, z, by as much as that is long
function hit_pose.Turn(rotation, x, y, z)
	local angle = math.sqrt(x * x + y * y + z * z)

	if angle < REST then return end

	local s = math.sin(angle / 2) / angle
	turned:Set(x * s, y * s, z * s, math.cos(angle / 2))
	source:Set(rotation.x, rotation.y, rotation.z, rotation.w)
	rotation:SetMul(turned, source)
end

-- the same by how far that layer was pushed
function hit_pose.Apply(state, name, rotation, first_person)
	if not state.active then return end

	local amount = state.amount

	if first_person then
		amount = name == "gun" and amount * aim_follow.FirstPerson or 0
	end

	local spring = state[name]
	hit_pose.Turn(rotation, spring[1] * amount, spring[2] * amount, spring[3] * amount)
end

local ARMS = {}

for _, side in ipairs{"r", "l"} do
	ARMS[side] = {
		layer = "arm_" .. side,
		lower = "lower_" .. side,
		hand = "hand_" .. side,
		upper_chain = {"upperarm_" .. side, "forearm_" .. side, "hand_" .. side},
		lower_chain = {"forearm_" .. side, "hand_" .. side},
	}
end

local LEGS = {}

for i, side in ipairs{"r", "l"} do
	LEGS[i] = {
		layer = "leg_" .. side,
		knee = "knee_" .. side,
		foot = "foot_" .. side,
		upper_chain = {"thigh_" .. side, "calf_" .. side, "foot_" .. side},
		lower_chain = {"calf_" .. side, "foot_" .. side},
	}
	ARMS[side].elbow = "elbow_" .. side
end

local axis = Quat()
local matrix = Matrix44():Identity()

-- turns a limb about its joint so that its tip goes along x, y, z, which is as long as the angle
local function swing(bones, chain, x, y, z, weight)
	local angle = math.sqrt(x * x + y * y + z * z) * weight

	if angle < REST then return end

	local pivot, tip = bones[chain[1]], bones[chain[#chain]]
	local vx, vy, vz = tip.m30 - pivot.m30, tip.m31 - pivot.m31, tip.m32 - pivot.m32
	matrix:SetRotation(axis:Identity():Rotate(angle, vy * z - vz * y, vz * x - vx * z, vx * y - vy * x))
	aim_pose.RotateChain(bones, chain, #chain, pivot, matrix)
end

-- a positive angle brings what hangs from the joint forward
local function bend(bones, chain, angle)
	matrix:SetRotation(axis:Identity():RotatePitch(angle))
	aim_pose.RotateChain(bones, chain, #chain, bones[chain[1]], matrix)
end

local function throw_arm(bones, state, arm, weight)
	if weight < 0.001 then return end

	local elbow = math.max(state[arm.elbow][1], 0) * weight

	if elbow > REST then bend(bones, arm.lower_chain, elbow) end

	local spring = state[arm.layer]
	swing(
		bones,
		state[arm.lower] and arm.lower_chain or arm.upper_chain,
		spring[1],
		spring[2],
		spring[3],
		weight
	)
end

-- a leg that was hit gives in with its foot going along, the ground is only looked for where the foot is then
local function throw_leg(bones, state, index, weight)
	local leg = LEGS[index]
	local spring, knee = state[leg.layer], math.max(state[leg.knee][1], 0) * weight

	if knee < REST and math.abs(spring[1]) + math.abs(spring[3]) < REST then
		return
	end

	local foot = bones[leg.foot]
	local height = foot.m31
	swing(bones, leg.upper_chain, spring[1], 0, spring[3], weight)
	bend(bones, leg.upper_chain, knee * 0.5)
	bend(bones, leg.lower_chain, -knee)

	if foot.m31 < height then
		leg_pose.SolveFoot(bones, index, foot.m30, height, foot.m32)
	end
end

local frame = body_pose.NewFrame()
frame.reach = false

-- the limbs that hang free. The chest and the head of who has nothing that aims them, like a zombie, are turned here as well
function hit_pose.ApplyBones(state, bones, pose, whole)
	if not state.active or pose:IsFirstPerson() then return end

	local amount = state.amount

	if whole then
		for i = 1, 3 do
			-- half of it is what somebody who aims has in the back
			frame.spine[i] = state.torso[i] / 2
			frame.head[i] = state.head[i]
		end

		body_pose.Apply(bones, frame, amount, pose)
	end

	-- arms that hold something go where it goes
	local free = amount * (1 - animations.GetWeight(pose, "hold"))
	throw_arm(bones, state, ARMS.r, free)
	throw_arm(bones, state, ARMS.l, free)
	local legs = amount * (1 - animations.GetWeight(pose, "seat")) * (1 - pose.leg_block)
	throw_leg(bones, state, 1, legs)
	throw_leg(bones, state, 2, legs)
end

local shifted = {0, 0, 0, 0, 0, 0}

-- what moves the hips, with how far they were pushed on top
function hit_pose.GetPelvis(state, pose, shift)
	if not state.active or pose:IsFirstPerson() then return shift end

	local amount = state.amount * (1 - animations.GetWeight(pose, "air"))

	for i = 1, 6 do
		shifted[i] = (shift and shift[i] or 0) + (i <= 3 and state.hips[i] * amount or 0)
	end

	return shifted
end

return hit_pose
