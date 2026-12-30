local pvars = import("goluwa/cli/pvars.lua")
local hold_pose = import("lua/hold_pose.lua")
local animations = import("lua/animations.lua")
-- the body goes after the aim instead of being on it at once: the eyes first, then the chest, then what is in the hands,
-- which swings past it when it is heavy. Where the character looks and what it hits is not from here, only what is seen is.
-- The legs are in turn_pose.lua
local aim_follow = {}
-- Frequency = how fast it gets there, in radians per second
-- Damping = 1 does not go past it, less does
-- Limit = the furthest it can be behind
aim_follow.Head = {Frequency = 45, Damping = 1, Limit = math.rad(8)}
-- only half of the aim is in the back, the rest is in the neck, so this is twice of what is seen
aim_follow.Torso = {Frequency = 18, Damping = 1, Limit = math.rad(30)}
aim_follow.GunLimit = math.rad(15)
-- of a gun that weighs 1, what is heavier is slower
aim_follow.GunFrequency = 24
-- who does not say what it weighs
aim_follow.DefaultWeight = 2.5
-- heavier than that gets onto the aim no slower
aim_follow.MaxWeight = 12
-- a shot brings the gun onto the aim
aim_follow.ShotTime = 0.25
aim_follow.ShotFrequency = 45
-- the part of it whoever looks out of the body sees
aim_follow.FirstPerson = 0.35
local FADE = 12
local MAX_STEP = 1 / 240
local MAX_TIME = 0.1
-- how much of the speed it is dragged along with is left when it is let go, over what would bring it back by itself
local DRAG = 1
local enabled = true
pvars.Setup2{
	key = "cl_aim_follow",
	default = true,
	category = "Game",
	group = "Animation",
	friendly = "body follows the aim",
	help = "the chest, the gun and the legs of characters go after where they look with some weight, off has them on it at once",
	callback = function(value)
		enabled = value
	end,
}
local forced_weight = 0
pvars.Setup2{
	key = "cl_weapon_weight",
	default = 0,
	min = 0,
	max = 100,
	category = "Game",
	group = "Animation",
	friendly = "weight of what is held",
	help = "how heavy everything in the hands looks, 1 is a pistol, 7 a rocket launcher, 0 is what each of them weighs by itself",
	callback = function(value)
		forced_weight = value
	end,
}

function aim_follow.IsEnabled()
	return enabled
end

-- offset: from where it should be to where it is. velocity: how fast it turns itself
local function new_spring()
	return {offset = 0, velocity = 0, seen = nil}
end

local function new_layer()
	return {yaw = new_spring(), pitch = new_spring()}
end

function aim_follow.New()
	return {
		head = new_layer(),
		torso = new_layer(),
		gun = new_layer(),
		amount = 0,
		seen_shots = nil,
		shot = 0,
	}
end

local function wrap(angle)
	return (angle + math.pi) % (math.pi * 2) - math.pi
end

local function update_spring(spring, target, w, damping, limit, dt)
	local moved = spring.seen and wrap(target - spring.seen) or 0
	spring.seen = target

	if dt <= 0 then
		spring.offset = math.clamp(spring.offset - moved, -limit, limit)
		return
	end

	local time = math.min(dt, MAX_TIME)
	local count = math.ceil(time / MAX_STEP)
	local step = time / count
	local most = limit * w * DRAG
	local speed = math.clamp(moved / dt, -most, most)
	local offset, velocity = spring.offset, spring.velocity
	moved = moved / count

	for _ = 1, count do
		velocity = velocity - (offset * w * w + velocity * 2 * damping * w) * step
		offset = offset + velocity * step - moved

		-- dragged along at the end of it
		if offset < -limit then
			offset, velocity = -limit, math.max(velocity, speed)
		elseif offset > limit then
			offset, velocity = limit, math.min(velocity, speed)
		end
	end

	spring.offset, spring.velocity = offset, velocity
end

local function update_layer(layer, yaw, pitch, w, damping, limit, dt)
	update_spring(layer.yaw, yaw, w, damping, limit, dt)
	update_spring(layer.pitch, pitch, w, damping, limit, dt)
end

-- what is in the right hand weighs, nothing when nobody said how much
function aim_follow.GetWeight(pose)
	local holder = pose.Owner.weapon_holder
	local right = holder and holder:GetWeapon("right")

	if not right then return end

	if forced_weight > 0 then return forced_weight end

	if right.weapon.Weight > 0 then return right.weapon.Weight end

	local hold = hold_pose.Get(right.weapon)
	return hold and hold.Weight
end

-- an attack, a guard and a roll have the arms and the aim to themselves
function aim_follow.HasAim(pose)
	return pose.state_args.roll == nil and
		not animations.PosesWeapon(pose)
		and
		not animations.IsTumbling(pose)
		and
		animations.GetWeight(pose, "block") < 0.001
end

-- yaw and pitch are where it looks, aim_yaw and aim_pitch where it points what it holds.
-- allowed is false for what does not have this besides those that have no aim
function aim_follow.Update(state, pose, yaw, pitch, aim_yaw, aim_pitch, allowed, dt)
	allowed = allowed and enabled and aim_follow.HasAim(pose)
	state.amount = state.amount + ((allowed and 1 or 0) - state.amount) * (1 - math.exp(-FADE * dt))

	if pose.Shots ~= state.seen_shots then
		if state.seen_shots then state.shot = aim_follow.ShotTime end

		state.seen_shots = pose.Shots
	end

	local head, torso = aim_follow.Head, aim_follow.Torso
	local weight = math.min(aim_follow.GetWeight(pose) or aim_follow.DefaultWeight, aim_follow.MaxWeight)
	local w, damping = aim_follow.GunFrequency / math.sqrt(weight), math.max(0.8 - 0.04 * weight, 0.4)

	if state.shot > 0 then
		state.shot = state.shot - dt
		w, damping = aim_follow.ShotFrequency, 1
	end

	update_layer(state.head, yaw, pitch, head.Frequency, head.Damping, head.Limit, dt)
	update_layer(state.torso, yaw, pitch, torso.Frequency, torso.Damping, torso.Limit, dt)
	update_layer(state.gun, aim_yaw, aim_pitch, w, damping, aim_follow.GunLimit, dt)
end

-- turns a rotation in the frame of the body by how far that layer is behind
function aim_follow.Apply(state, name, rotation, out, first_person)
	local amount = state.amount

	if first_person then
		amount = name == "gun" and amount * aim_follow.FirstPerson or 0
	end

	out:Set(rotation.x, rotation.y, rotation.z, rotation.w)

	if amount < 0.001 then return out end

	local layer = state[name]
	local half = layer.yaw.offset * amount / 2
	local s, c = math.sin(half), math.cos(half)
	-- around the up of the body, then around the right of what is turned
	out:Set(
		c * rotation.x + s * rotation.z,
		c * rotation.y + s * rotation.w,
		c * rotation.z - s * rotation.x,
		c * rotation.w - s * rotation.y
	)
	return out:RotatePitch(layer.pitch.offset * amount)
end

return aim_follow
