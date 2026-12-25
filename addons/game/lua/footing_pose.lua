-- turns the body of a character in the air so its feet meet the surface it is about to land on. The footing is the normal of
-- that surface, up for the ground
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local UNIT = import("goluwa/static_world/units.lua").meters
local aim_pose = import("lua/aim_pose.lua")
local character_scale = import("lua/character_scale.lua")
local footing_pose = {}
-- how fast each of the two steps that smooth the turn follows, per second
local FOLLOW = 22
local LEVEL = 1e-6
local RADIUS = 16 * UNIT
local HEIGHT = 72 * UNIT
local CROUCH_HEIGHT = 36 * UNIT
local LOOK_YAW = 1.4
local UP = Vec3(0, 1, 0)
local target = Quat()
local inverse = Quat()
local turned = Quat()

function footing_pose.New()
	return {rotation = Quat(0, 0, 0, 1), lag = Quat(0, 0, 0, 1), tilted = false}
end

function footing_pose.Reset(state)
	state.rotation:Identity()
	state.lag:Identity()
	state.tilted = false
end

-- all of these turn away from up by less than half a circle, which keeps w above zero: from one wall to the opposite one
-- the body passes through upright, never through upside down
local function follow(out, to, alpha)
	out:Set(
		out.x + (to.x - out.x) * alpha,
		out.y + (to.y - out.y) * alpha,
		out.z + (to.z - out.z) * alpha,
		out.w + (to.w - out.w) * alpha
	)
	out:Normalize()
end

function footing_pose.Update(state, normal, dt)
	aim_pose.SetBetween(target, 0, 1, 0, normal.x, normal.y, normal.z)

	if not state.tilted and target.w > 1 - LEVEL then return end

	local alpha = 1 - math.exp(-FOLLOW * dt)
	follow(state.lag, target, alpha)
	follow(state.rotation, state.lag, alpha)
	state.tilted = true

	if
		target.w > 1 - LEVEL and
		state.lag.w > 1 - LEVEL and
		state.rotation.w > 1 - LEVEL
	then
		footing_pose.Reset(state)
	end
end

-- the feet are put where the hull ends in their direction, so they touch the surface when the hull does
function footing_pose.ApplyBody(state, pose, position, rotation)
	local scale = character_scale.Get(pose.Owner)
	local radius = RADIUS * scale
	local half = math.lerp(pose.crouch_base, HEIGHT, CROUCH_HEIGHT) * 0.5 * scale
	local up = state.rotation:VecMul(UP)
	local reach = radius + math.abs(up.y) * (half - radius)
	position:Set(
		position.x - up.x * reach,
		position.y + half - up.y * reach,
		position.z - up.z * reach
	)
	turned:SetMul(state.rotation, rotation)
	rotation:Set(turned.x, turned.y, turned.z, turned.w)
end

-- what a velocity is to the turned body: forward, right and away from what it lands on
function footing_pose.GetSpeeds(state, rotation, velocity)
	turned:SetMul(state.rotation, rotation)
	return velocity:Dot(turned:GetForward()),
	velocity:Dot(turned:GetRight()),
	velocity:Dot(turned:GetUp())
end

-- where the view looks from the turned body, as pitch and yaw
function footing_pose.GetLook(state, rotation, view)
	turned:SetMul(state.rotation, rotation)
	inverse:Set(-turned.x, -turned.y, -turned.z, turned.w)
	local forward = inverse:VecMul(view:GetForward())
	local flat = math.min(math.sqrt(forward.x * forward.x + forward.z * forward.z), 1)
	-- looking along the body there is no telling to which side
	local yaw = math.atan2(-forward.x, -forward.z) * flat * flat * (3 - 2 * flat)
	return math.asin(math.clamp(forward.y, -1, 1)),
	math.clamp(yaw, -LOOK_YAW, LOOK_YAW)
end

return footing_pose
