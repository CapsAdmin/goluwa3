local objects = import("goluwa/objects/objects.lua")
local system = import("goluwa/system.lua")
local steam = import("goluwa/steam/steam.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local CapsuleShape = import("goluwa/physics/shapes/capsule.lua")
local physics_world = import("goluwa/physics.lua")
local event = import("goluwa/event.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local pvars = import("goluwa/cli/pvars.lua")
local network = import("goluwa/network/network.lua")
local Entity = import("goluwa/entities/entity.lua")
local damage = import("lua/damage.lua")
local grab = import("lua/grab.lua")
local pose_variation = import("lua/pose_variation.lua")
local META = objects.CreateTemplate("character_movement")
local UNIT = import("goluwa/static_world/units.lua").meters
META.BodyMass = 85
META.RagdollFriction = 0.6
META:IsSet("Crouching", false)
META:GetSet("GroundSpeed", 200 * UNIT)
META:GetSet("AirSpeed", 30 * UNIT)
META:GetSet("Acceleration", 10)
META:GetSet("AirAcceleration", 10)
META:GetSet("Friction", 6)
META:GetSet("StopSpeed", 100 * UNIT)
META:GetSet("JumpSpeed", 215.5 * UNIT)
META:GetSet("Gravity", 600 * UNIT)
META:GetSet("RiseGravity", 1.2)
META:GetSet("FallGravity", 1.6)
META:GetSet("StepHeight", 18 * UNIT)
META:GetSet("GroundReach", 2 * UNIT)
META:IsSet("StickToGround", true)
META:GetSet("LeaveGroundSpeed", 250 * UNIT)
META:GetSet("MinGroundNormalY", 0.7)
META:GetSet("Radius", 16 * UNIT)
META:GetSet("Height", 72 * UNIT)
META:GetSet("EyeHeight", 64 * UNIT)
META:GetSet("CrouchHeight", 36 * UNIT)
META:GetSet("CrouchEyeHeight", 28 * UNIT)
META:GetSet("CrouchTransitionTime", 0.05)
META:GetSet("FlySpeed", 30)
META:GetSet("FlySpeedRamp", 1)
META:GetSet("FlyAccelerate", 4)
META:GetSet("FlyBrake", 5)
META:GetSet("FlySlowStart", 0.005)
META:GetSet("FlySlowTime", 2)
META:GetSet("FlySpeedMaxMultiplier", 500)
META:GetSet("WalkMaxLinearSpeed", 240)
META:GetSet("SprintMultiplier", 2)
META:GetSet("CrouchMultiplier", 1 / 3)
META:GetSet("RollSpeed", 220 * UNIT)
META:GetSet("WalkMultiplier", 0.5)
META:GetSet("SuperMultiplier", 3)
META:GetSet("Scale", 1)
META:GetSet("Mode", "fly")
META:GetSet("SwimSpeed", 3)
META:GetSet("SwimSprintMultiplier", 1.6)
META:GetSet("SwimAcceleration", 30)
META:GetSet("SwimEnterFraction", 0.75)
META:GetSet("SwimExitFraction", 0.5)
META:IsSet("Swimming", false)
META:GetSet("BodyDensity", 1060)
META:GetSet("SafeFallSpeed", 7)
META:GetSet("FatalFallSpeed", 20)
META:GetSet("RespawnDelay", 1)
META:GetSet("DeadFriction", 0.5)
META:GetSet("DeadRollingFriction", 8)
META:GetSet("DeadTipSpeed", 1.2)

do
	local scaled_lengths = {
		"Radius",
		"Height",
		"EyeHeight",
		"CrouchHeight",
		"CrouchEyeHeight",
		"StepHeight",
		"GroundReach",
		"GroundSpeed",
		"AirSpeed",
		"StopSpeed",
		"JumpSpeed",
		"LeaveGroundSpeed",
		"RollSpeed",
		"FlySpeed",
		"Gravity",
		"SwimSpeed",
	}

	function META:SetScale(scale)
		assert(scale > 0, "character scale must be above zero")
		local ratio = scale / self.Scale

		for _, name in ipairs(scaled_lengths) do
			self[name] = self[name] * ratio
		end

		self.BodyMass = self.BodyMass * ratio ^ 3
		self.Scale = scale

		if self.mode ~= nil then self:ApplyMode(self.mode) end

		local avatar = self.Owner.player_avatar

		if avatar and avatar.Scale ~= scale then avatar:SetScale(scale) end

		if self.Owner.ragdoll then self.Owner.ragdoll:ResetParts() end

		for _, child in ipairs(self.Owner:GetChildren()) do
			if child.weapon then child.weapon:RefreshWorldState() end
		end
	end
end

local fall_damage_exponent = pvars.Setup2{
	key = "sv_fall_damage_exponent",
	category = "Game",
	group = "Server",
	prefix = "sv_",
	default = 1,
	help = "how the speeds that hurt and kill follow the character scale, 1 is the same fall relative to the body at every scale (small characters are hurt by small drops), 0 is the same speed at every scale (small characters shrug off falls, large ones are fragile), 0.5 is in between",
}
local level_scale = 1
local player_scale

local function apply_player_scale()
	local scale = player_scale:Get() * level_scale

	for _, movement in ipairs(META.Instances or {}) do
		if movement.Owner.player_controller then movement:SetScale(scale) end
	end
end

player_scale = pvars.Setup2{
	key = "sv_player_scale",
	category = "Game",
	group = "Server",
	prefix = "sv_",
	default = 1,
	help = "scale of players: body, eyes, speeds and the outfit (1 is a 1.37 m Source player, 1.31 is 1.8 m), multiplied by the scale the loaded map asks for",
	callback = apply_player_scale,
}
META.PlayerScale = player_scale

function META.GetPlayerScale()
	return player_scale:Get() * level_scale
end

function META.SetLevelScale(scale)
	assert(scale > 0, "level scale must be above zero")
	level_scale = scale
	apply_player_scale()
end

local ROLL_ENTRY = 0.9
local ROLL_HOLD = 0.3
local ROLL_TIME = 0.4
-- how long the character has to be off the ground to roll out of a landing, so steps and curbs do not count
local LANDING_AIR_TIME = 0.12
-- skids and slides are in roll speeds, which follow the size of a character but not its pace, so one that
-- strolls never skids
local SKID_SPEED = 0.73
local SKID_SPRINT = 1.8
local SKID_END = 0.23
local SKID_BRAKE = 6.4
local SKID_TURN = 0.5
local SKID_COS_RUN = -0.3
local SKID_COS_SPRINT = 0.1
local SKID_REGRET = 0.5
-- a character that is shoved brakes with its feet from this speed on and is knocked over from the other one, in m/s
-- at scale 1
local SHOVE_SPEED = 1.8
local SHOVE_KNOCKDOWN = 20
local SHOVE_LIFT = 2.5
local SHOVE_BRAKE = 2
-- on top of that per second, by the speed, so a hard shove does not slide on forever
local SHOVE_DRAG = 1.5
-- what comes from below less steep than this keeps a character on its feet
local SHOVE_RISE = 0.5
-- how long after something touched it a character that gains speed got it from that, a hit can take more than a tick
local STRUCK_MEMORY = 0.1
local SLIDE_SPEED = 0.65
local SLIDE_MIN = 1.2
local SLIDE_END = 0.3
local SLIDE_BRAKE = 2
local ROLL_DECAY = 0.6
local ROLL_EXIT = 0.25
local ROLL_FLOOR = 0.3
-- a quick step to a side, upright. It starts at this many roll speeds and ends at a walk
local STEP_TIME = 0.24
local STEP_SPEED = 2.7
local STEP_END = 0.6
-- until the feet are ready for another one
local STEP_REST = 0.18
local HANG_RISE_SPEED = 1
local HANG_HOLD = 0.9

local function classify_roll(direction, rotation)
	local forward = rotation:GetForward()
	local right = rotation:GetRight()
	local f = direction.x * forward.x + direction.z * forward.z
	local r = direction.x * right.x + direction.z * right.z

	if math.abs(f) >= math.abs(r) then return f >= 0 and "forward" or "back" end

	return r >= 0 and "right" or "left"
end

function META:IsRolling()
	return self.roll ~= nil and not self.roll.leaving
end

function META:IsStepping()
	return self.step ~= nil
end

function META:CanStep()
	return self.step == nil and
		self.step_rest <= 0 and
		self.roll == nil and
		self.drive == nil and
		self.lunge == nil and
		self.was_grounded
end

-- a direction on the ground in the world, of length 1
function META:StartStep(x, z)
	self.skid = nil
	self.slide = nil
	self.step = {time = 0, x = x, z = z}
end

function META:IsSkidding()
	return self.skid ~= nil
end

function META:IsSliding()
	return self.slide ~= nil
end

function META:IsPinned()
	return self.pinned > 0
end

function META:Pin(duration)
	if self.pinned <= 0 then
		self.pin_position:CopyFrom(self.Owner.transform:GetPosition())
	end

	self.pinned = duration
	self.lunge = nil
	self.push = nil
end

local function ease_lunge(t)
	return (1 - math.cos(math.pi * t)) / 2
end

function META:Lunge(direction, distance, delay, duration, ease)
	if self.pinned > 0 then return end

	self.lunge = {
		direction = direction:Copy(),
		distance = distance,
		delay = delay,
		time = duration,
		ease = ease or ease_lunge,
		elapsed = 0,
	}
end

META.DRIVE_MAX_SPEED = 25
local PASS_TIME = 0.05

function META:Drive(position, vertical)
	self.drive_target:CopyFrom(position)
	self.drive = self.drive_target
	self.drive_vertical = vertical == true
end

-- goes through that body for as long as this is called, and until it is out of it
function META:PassThrough(other)
	self.pass_time = PASS_TIME

	if self.passing == other then return end

	self:StopPassing()
	self.passing = other
	self.Owner.rigid_body:IgnoreCollisionWith(other)
end

function META:StopPassing()
	local other = self.passing
	self.passing = nil

	if other and other:IsValid() and self.Owner.rigid_body:IsValid() then
		self.Owner.rigid_body:RestoreCollisionWith(other)
	end
end

function META:UpdatePassing(dt)
	local other = self.passing

	if not other then return end

	if not other:IsValid() then return self:StopPassing() end

	self.pass_time = self.pass_time - dt

	if self.pass_time > 0 then return end

	local a, b = self.Owner.rigid_body:GetPosition(), other:GetPosition()
	local x, z = a.x - b.x, a.z - b.z

	if x * x + z * z >= (self.Radius * 2) ^ 2 or math.abs(a.y - b.y) > self.Height then
		self:StopPassing()
	end
end

function META:IgnoreImpacts()
	self.ignore_impacts = true
end

function META:Push(velocity)
	if self.pinned > 0 then return end

	self.push = self.push and self.push + velocity or velocity:Copy()
end

-- how a character takes a hit that leaves it with that velocity
function META:TakeShove(velocity, source)
	local speed = math.sqrt(velocity.x * velocity.x + velocity.z * velocity.z)

	if
		speed < SHOVE_SPEED * self.Scale or
		self.pinned > 0 or
		self.dead or
		self.mode ~= "walk" or
		self.Swimming
	then
		return
	end

	local ragdoll = self.Owner.ragdoll

	if speed >= SHOVE_KNOCKDOWN * self.Scale and ragdoll and ragdoll:CanBeKnockedDown() then
		ragdoll:Knockdown(
			Vec3(velocity.x, math.max(velocity.y, SHOVE_LIFT * self.Scale), velocity.z),
			source
		)
	elseif self.was_grounded then
		self.slide = nil
		self.step = nil
		self.skid = {x = velocity.x / speed, z = velocity.z / speed, shoved = true}
	end
end

-- a push by something that ran into the character
function META:Shove(velocity, source)
	if self.pinned > 0 then return end

	velocity = velocity:Copy()

	if
		self.was_grounded and
		velocity.y < SHOVE_RISE * math.sqrt(velocity.x * velocity.x + velocity.z * velocity.z)
	then
		velocity.y = 0
	end

	self:Push(velocity)
	self.shoved_by = source
end

function META:OnCollisionEnter(other)
	local body = other.rigid_body
	local part = other.ragdoll_part

	if
		network.HasAuthority() and
		body and
		body:IsDynamic() and
		not (
			part and
			part.Character == self.Owner
		)
	then
		self.struck_by = other
		self.struck_time = STRUCK_MEMORY
	end
end

function META:Hang(duration)
	if duration >= self.hang then
		self.hang = duration
		self.hang_length = duration
	end
end

function META:IsHanging()
	return self.hang > 0
end

function META:GetRollKind()
	return self:IsRolling() and self.roll.kind or nil
end

function META:Initialize()
	self.Owner:EnsureComponent("transform")
	self.Owner:EnsureComponent("rigid_body")
	self.Owner.rigid_body:SetNavObstacle(false)
	self.crouch_alpha = self:IsCrouching() and 1 or 0
	self.distance = 0
	self.drive_target = Vec3()
	self.drive_vertical = false
	self.ignore_impacts = false
	self.hang = 0
	self.hang_length = 0
	self.pinned = 0
	self.pin_position = Vec3()
	self.previous_velocity = Vec3()
	self.previous_valid = false
	self.dead = false
	self.flat_ground_time = 0
	self.step_hold_time = 0
	self.step_rest = 0
	self.air_time = 0
	self.fly_speed_multiplier = 1
	self.Owner.transform.RenderOffset = Vec3()
	self:AddGlobalEvent("PhysicsUpdate")
	self:AddGlobalEvent("Update")
	self.mode = nil
	self:ApplyMode(self.Mode)
end

local controller_names = {}

function META.RegisterController(name)
	table.insert(controller_names, name)
end

function META:GetController()
	local owner = self.Owner

	for _, name in ipairs(controller_names) do
		local controller = owner[name]

		if controller then return controller end
	end

	error("character has no controller: " .. tostring(owner), 2)
end

function META:GetCommand()
	return self:GetController().cmd
end

function META:TeleportTo(position)
	local body = self.Owner.rigid_body
	self:MoveBodyBy(body, position - body:GetOriginPosition())
	body:SetVelocity(Vec3())
	-- there at once, or it is drawn on its way there, and found there by others for as long as it then stands still
	body:SetStepStart(body.Position, body.Rotation)
	body:InvalidateTransform()
	self.previous_valid = false
end

function META:Reset(mode)
	self.mode = nil
	self.dead = false
	self.previous_valid = false
	self.Crouching = false
	self.crouch_alpha = 0
	self.CrouchTransition = false
	self.CrouchAnchorMode = nil
	self.CrouchAnchorPosition = nil
	self.was_grounded = false
	self.flat_ground_time = 0
	self.step_hold_time = 0
	self.jumping = false
	self.air_time = 0
	self.roll = nil
	self.step = nil
	self.step_rest = 0
	self.skid = nil
	self.slide = nil
	self.struck_by = nil
	self.shoved_by = nil
	self.Swimming = false
	self.ground_x = nil
	self.ground_z = nil
	self.ground_body = nil
	self.jump_requested = nil
	self.fly_speed_multiplier = 1
	self.Owner.transform.RenderOffset:Set(0, 0, 0)
	self:InvalidateBodyGeometry()
	self:ApplyMode(mode)
	self.Owner:CallLocalEvent("OnCharacterReset")
end

function META:GetGrounded()
	return self.was_grounded == true and not self.dead
end

function META:GetGroundYawVelocity()
	local carrier = self.ground_body

	if carrier and carrier:IsValid() then return carrier.AngularVelocity.y end

	return 0
end

function META:GetEyeOffset()
	local seat = self.seated

	if seat and seat:IsValid() then
		return seat:GetEyeOffset(self.Owner.transform:GetRotation()) * self.Scale
	end

	local _, _, eye_height = self:GetDimensions()
	return Vec3(0, eye_height, 0)
end

function META:IsSeated()
	return self.seated ~= nil
end

do
	local seat_position = Vec3()
	local seat_rotation = Quat()

	function META:UpdateSeated(seat, cmd)
		local body = self.Owner.rigid_body
		local transform = self.Owner.transform

		if self.seated ~= seat then
			self.seated = seat
			self.ground_body = nil
			self.was_grounded = false
			self.Swimming = false
			self.roll = nil
			self.step = nil
			self.skid = nil
			self.slide = nil
			self.lunge = nil
			body:SetCollisionEnabled(false)
			body:SetMotionType("kinematic")
			body:SetVelocity(Vec3())
			self.Owner:CallLocalEvent("OnCharacterModeChanged", "seated")
		end

		seat:GetFrame(seat_position, seat_rotation)
		transform:SetPosition(seat_position:Copy())
		transform:SetRotation(seat_rotation:Copy())

		if
			network.HasAuthority() and
			usercmd.WasPressed(cmd, usercmd.BUTTON.USE) and
			usercmd.HasButton(cmd, usercmd.BUTTON.ACTIVE)
		then
			seat:Exit()
		end
	end

	function META:UpdateLatched(latch, dt)
		local body = self.Owner.rigid_body
		local transform = self.Owner.transform

		if self.latched ~= latch then
			self.latched = latch
			self.ground_body = nil
			self.was_grounded = false
			self.Swimming = false
			self.roll = nil
			self.step = nil
			self.skid = nil
			self.slide = nil
			self.lunge = nil
			self.drive = nil
			body:SetCollisionEnabled(false)
			body:SetMotionType("kinematic")
			body:SetVelocity(Vec3())
			self.Owner:CallLocalEvent("OnCharacterModeChanged", "latched")
		end

		local rotation = latch:Step(seat_position, dt)
		transform:SetPosition(seat_position:Copy())
		transform:SetRotation(rotation:Copy())
	end

	function META:UpdatePinned(dt)
		local body = self.Owner.rigid_body

		if not self.pin_applied then
			self.pin_applied = true
			self.ground_body = nil
			self.was_grounded = false
			self.roll = nil
			self.step = nil
			self.skid = nil
			self.slide = nil
			self.lunge = nil
			self.push = nil
			self.drive = nil
			body:SetCollisionEnabled(false)
			body:SetMotionType("kinematic")
			body:SetVelocity(Vec3())
		end

		self.pinned = math.max(self.pinned - dt, 0)
		self.Owner.transform:SetPosition(self.pin_position:Copy())
	end

	function META:Unlatch()
		self.latch = nil
		self.latched = nil
		self.lunge = nil
		self:Reset(self.Mode)
	end

	function META:LeaveSeat()
		local seat = self.seated
		self.seated = nil
		local exit = seat:IsValid() and
			seat:FindExit(self.Owner) or
			self.Owner.transform:GetPosition():Copy()
		self:Reset(self.Mode)
		self:TeleportTo(exit)
	end
end

function META:ClampHeadOffset(head)
	local limit = self.Radius * 2
	local length = head:GetLength()

	if length > limit then return head * (limit / length) end

	return head:Copy()
end

function META:GetHeadOffset()
	return self:ClampHeadOffset(self:GetCommand().head)
end

function META:GetViewOffset()
	return self:GetEyeOffset() + self:GetHeadOffset()
end

function META:SetEyePosition(position)
	self.Owner.transform:SetPosition(position - self:GetEyeOffset())
end

function META:GetDimensions(alpha)
	alpha = alpha == nil and (self.crouch_alpha or (self:IsCrouching() and 1 or 0)) or alpha
	return self.Radius,
	math.lerp(alpha, self.Height, self.CrouchHeight),
	math.lerp(alpha, self.EyeHeight, self.CrouchEyeHeight)
end

function META:InvalidateBodyGeometry()
	local body = self.Owner.rigid_body

	if not body then return end

	body:OnGeometryChanged()
	body:SetAwake(true)
end

function META:ApplyCrouchAlpha(alpha)
	local body = self.Owner.rigid_body

	if not body then return end

	self.crouch_alpha = alpha
	local radius, height = self:GetDimensions(alpha)
	local shape = body:GetPhysicsShape()
	local feet = body:GetOriginPosition():Copy()
	local start_y = feet.y

	if shape and shape.GetTypeName and shape:GetTypeName() == "capsule" then
		local transform_scale = self.Owner.transform:GetScale().y
		shape:SetRadius(radius / transform_scale)
		shape:SetHeight(height / transform_scale)
		self:InvalidateBodyGeometry()
	end

	if self.CrouchAnchorMode and self.CrouchAnchorPosition then
		if self.CrouchAnchorMode == "feet" then
			feet = self.CrouchAnchorPosition:Copy()
		else
			feet = self.CrouchAnchorPosition - Vec3(0, height, 0)
		end
	end

	local velocity = body:GetVelocity():Copy()
	local angular_velocity = body:GetAngularVelocity():Copy()
	local offset = self.Owner.transform.RenderOffset
	offset.y = offset.y - (feet.y - start_y)
	body:SetCenterOffset(Vec3(0, height * 0.5, 0))
	self.Owner.transform:SetPosition(feet)
	body:SynchronizeFromTransform()
	body:SetPreviousPosition(body.Position)
	body:SetVelocity(velocity)
	body:SetAngularVelocity(angular_velocity)
end

function META:UpdateCrouchTransition(dt)
	if not self.CrouchTransition then return end

	self.CrouchTransitionElapsed = math.min((self.CrouchTransitionElapsed or 0) + dt, self.CrouchTransitionTime)
	local duration = math.max(self.CrouchTransitionTime, 0.001)
	local frac = math.min(1, self.CrouchTransitionElapsed / duration)
	local alpha = math.lerp(frac, self.CrouchTransitionStartAlpha, self.CrouchTransitionTargetAlpha)
	self:ApplyCrouchAlpha(alpha)

	if frac >= 1 then
		self.CrouchTransition = false
		self.CrouchAnchorMode = nil
		self.CrouchAnchorPosition = nil
		self.CrouchTransitionStartAlpha = nil
		self.CrouchTransitionTargetAlpha = nil
		self.CrouchTransitionElapsed = nil
	end
end

function META:ResetBodyRotation()
	local body = self.Owner.rigid_body

	if not body then return end

	local rotation = Quat():Identity()
	self.Owner.transform:SetRotation(rotation)
	body:SetRotation(rotation)
	body:SetPreviousRotation(rotation)
	body:SetAngularVelocity(Vec3())
end

local UP = Vec3(0, 1, 0)
local DOWN = Vec3(0, -1, 0)
local NOT_RAGDOLL_PARTS = bit.bnot(usercmd.RAGDOLL_PART_COLLISION_GROUP)
local GROUND_RAY_OPTIONS = {
	IncludeRigidBodies = true,
	IgnoreKinematicBodies = false,
	GroupMask = NOT_RAGDOLL_PARTS,
}

-- a sharp turn at speed: the character keeps going the way it went while its feet brake
function META:UpdateSkid(x, z, move, wish_speed)
	local skid = self.skid
	local reference = self.RollSpeed

	if skid then
		local along = x * skid.x + z * skid.z

		if
			along < reference * SKID_END or
			not skid.shoved and
			(
				wish_speed <= 0 or
				move.x * skid.x + move.z * skid.z > SKID_REGRET
			)
		then
			self.skid = nil
		end

		return
	end

	local speed = math.sqrt(x * x + z * z)

	if wish_speed <= 0 or speed < reference * SKID_SPEED then return end

	-- the faster it goes the less of a turn it takes
	local fast = math.clamp((speed / reference - SKID_SPEED) / (SKID_SPRINT - SKID_SPEED), 0, 1)
	local limit = math.lerp(fast, SKID_COS_RUN, SKID_COS_SPRINT)

	if (x * move.x + z * move.z) / speed < limit then
		self.skid = {x = x / speed, z = z / speed}
	end
end

function META:SetBodyYaw(view)
	local body = self.Owner.rigid_body
	local forward = view:GetForward()
	local yaw = QuatFromAxis(math.atan2(-forward.x, -forward.z), UP)
	local current = body:GetRotation()

	if
		math.abs(current.x - yaw.x) + math.abs(current.y - yaw.y) + math.abs(current.z - yaw.z) + math.abs(current.w - yaw.w) < 1e-7
	then
		return
	end

	self.Owner.transform:SetRotation(yaw:Copy())
	self.Owner.transform.InterpolatedFrame = nil
	body:SetRotation(yaw)
	body:SetPreviousRotation(yaw)
	body.StepStartRotation:CopyFrom(yaw)
	body:SetAngularVelocity(Vec3())
end

local MOVE = {
	velocity = Vec3(),
	position = Vec3(),
	move = Vec3(),
	wish_speed = 0,
	grounded = false,
	jump_pressed = false,
	jump_down = false,
	jump_speed = 0,
	pitch = 0,
	dt = 0,
}
local STEP_PROBE_LIFT = 0.04
local STEP_REACH_MARGIN = 0.03
local STEP_IMMINENT_MARGIN = 0.08
local STEP_PROBE_BACKOFF = 0.05
local STEP_MIN_GAIN = 0.005
local STEP_MIN_RISE = 0.002
local FLY_SETTLE_SPEED = 0.001
local STEP_LOW_PROBE_EXTRA = 0.15
local STEP_LANDING_MARGIN = 0.02
local GROUND_RAY_LIFT = 0.02
local FLAT_GROUND_NORMAL_Y = 0.98
local FLAT_GROUND_MEMORY = 0.15
local STEP_HOLD_TIME = 0.12
local STEP_SMOOTH_SPEED = 8
local STEP_SMOOTH_MIN_SPEED = 1
local STEP_OPTIONS = {
	Rotation = nil,
	IgnoreRigidBodies = false,
	IgnoreKinematicBodies = false,
	GroupMask = NOT_RAGDOLL_PARTS,
}
-- who the character that is being updated goes through
local passed

local function ignore_ragdoll_parts(owner)
	return owner.ragdoll_part == nil and owner ~= passed
end

-- metres in front of what a jump runs into
local BLINK_MARGIN = 0.05

local function is_not_character(owner)
	return owner.ragdoll_part == nil and owner.character_movement == nil
end

-- is not drawn on its way there
function META:JumpBy(offset)
	local body = self.Owner.rigid_body
	self:MoveBodyBy(body, offset)
	body.StepStartPosition:CopyFrom(body.Position)
	self.Owner.transform.InterpolatedFrame = nil
	self.previous_valid = false
end

-- is there all at once, through characters but not through walls. It stays on the ground it stood on
function META:Blink(x, z)
	local body = self.Owner.rigid_body
	local physics = body:GetPhysics()
	local collider = body:GetColliders()[1]
	local position = body:GetPosition()
	local across = Vec3(x - position.x, 0, z - position.z)
	local length = across:GetLength()

	if length < 1e-3 then return end

	local lift = Vec3(0, self.StepHeight, 0)
	STEP_OPTIONS.Rotation = body:GetRotation()
	local hit = physics.SweepCollider(collider, position, lift, self.Owner, is_not_character, STEP_OPTIONS)
	local raised = position + lift * (hit and hit.fraction or 1)
	hit = physics.SweepCollider(collider, raised, across, self.Owner, is_not_character, STEP_OPTIONS)
	local offset = hit and across * math.max(hit.fraction - BLINK_MARGIN / length, 0) or across

	if self:GetGrounded() then
		local drop = Vec3(0, position.y - raised.y - self.StepHeight, 0)
		hit = physics.SweepCollider(collider, raised + offset, drop, self.Owner, is_not_character, STEP_OPTIONS)

		if hit then
			offset.y = raised.y - position.y + drop.y * hit.fraction + body:GetCollisionMargin()
		end
	end

	self:JumpBy(offset)
end

local CARRY = Vec3()
local HEAD_SLIDE_SPEED = 3

local function get_carry_velocity(carrier, point, dt)
	local velocity = carrier.Velocity
	local angular = carrier.AngularVelocity
	local speed = angular:GetLength()

	if speed < 0.0001 then
		CARRY:CopyFrom(velocity)
		return CARRY
	end

	local center = carrier.Position
	local rx, ry, rz = point.x - center.x, point.y - center.y, point.z - center.z
	local kx, ky, kz = angular.x / speed, angular.y / speed, angular.z / speed
	local cos, sin = math.cos(speed * dt), math.sin(speed * dt)
	local dot = (kx * rx + ky * ry + kz * rz) * (1 - cos)
	local cx, cy, cz = ky * rz - kz * ry, kz * rx - kx * rz, kx * ry - ky * rx
	CARRY:Set(
		velocity.x + (rx * (cos - 1) + cx * sin + kx * dot) / dt,
		velocity.y + (ry * (cos - 1) + cy * sin + ky * dot) / dt,
		velocity.z + (rz * (cos - 1) + cz * sin + kz * dot) / dt
	)
	return CARRY
end

function META:MoveBodyBy(body, offset)
	local velocity = body:GetVelocity():Copy()
	self.Owner.transform:SetPosition(body:GetOriginPosition() + offset)
	body:SynchronizeFromTransform()
	body:SetPreviousPosition(body.Position)
	body:SetVelocity(velocity)
end

function META:TryStepUp(direction, distance)
	local scale = self.Scale
	local STEP_PROBE_LIFT = STEP_PROBE_LIFT * scale
	local STEP_REACH_MARGIN = STEP_REACH_MARGIN * scale
	local STEP_IMMINENT_MARGIN = STEP_IMMINENT_MARGIN * scale
	local STEP_PROBE_BACKOFF = STEP_PROBE_BACKOFF * scale
	local STEP_MIN_GAIN = STEP_MIN_GAIN * scale
	local STEP_MIN_RISE = STEP_MIN_RISE * scale
	local STEP_LOW_PROBE_EXTRA = STEP_LOW_PROBE_EXTRA * scale
	local STEP_LANDING_MARGIN = STEP_LANDING_MARGIN * scale
	local body = self.Owner.rigid_body
	local physics = body:GetPhysics()
	local collider = body:GetColliders()[1]
	local owner = self.Owner
	local filter = ignore_ragdoll_parts
	local position = body:GetPosition()
	STEP_OPTIONS.Rotation = body:GetRotation()
	local gap = body:GetCollisionMargin() * 2
	local start = position + Vec3(0, STEP_PROBE_LIFT, 0) - direction * STEP_PROBE_BACKOFF
	local reach_length = STEP_PROBE_BACKOFF + self.Radius + STEP_REACH_MARGIN + distance
	local flat = physics.SweepCollider(collider, start, direction * reach_length, owner, filter, STEP_OPTIONS)
	local flat_distance

	if flat then
		if flat.normal.y >= self.MinGroundNormalY then return false end

		flat_distance = reach_length * flat.fraction
	else
		local low_length = reach_length + STEP_LOW_PROBE_EXTRA
		local low = physics.SweepCollider(
			collider,
			position - direction * STEP_PROBE_BACKOFF,
			direction * low_length,
			owner,
			filter,
			STEP_OPTIONS
		)

		if not low or low.normal.y >= self.MinGroundNormalY then return false end

		flat_distance = low_length * low.fraction
	end

	if flat_distance - STEP_PROBE_BACKOFF > distance * 2 + STEP_IMMINENT_MARGIN then
		return false
	end

	local up = Vec3(0, self.StepHeight + gap - STEP_PROBE_LIFT, 0)
	local up_hit = physics.SweepCollider(collider, start, up, owner, filter, STEP_OPTIONS)
	local raised = start + up * (up_hit and up_hit.fraction or 1)
	local across_length = flat_distance + self.Radius + STEP_LANDING_MARGIN
	local across = physics.SweepCollider(collider, raised, direction * across_length, owner, filter, STEP_OPTIONS)
	local across_distance = across_length * (across and across.fraction or 1)

	if across_distance <= flat_distance + STEP_MIN_GAIN then return false end

	local drop = Vec3(0, -(self.StepHeight + gap + STEP_PROBE_LIFT), 0)

	for i = 1, 2 do
		local landing_distance = math.min(
			flat_distance + (
					i == 1 and
					self.Radius + STEP_LANDING_MARGIN or
					self.Radius * 0.5
				),
			across_distance
		)
		local landing = raised + direction * landing_distance
		local down = physics.SweepCollider(collider, landing, drop, owner, filter, STEP_OPTIONS)

		if down and down.normal.y >= self.MinGroundNormalY then
			local lift = landing.y + drop.y * down.fraction + gap - position.y

			if lift - gap > STEP_MIN_RISE and lift <= self.StepHeight + gap + STEP_MIN_GAIN then
				self:MoveBodyBy(body, Vec3(0, lift, 0))
				self.Owner.transform.RenderOffset.y = self.Owner.transform.RenderOffset.y - lift
				self.step_hold_time = STEP_HOLD_TIME
				return true
			end
		end
	end

	return false
end

-- from where the body is, or from the position of its center that is given
function META:SweepHull(direction, length, position)
	local body = self.Owner.rigid_body
	STEP_OPTIONS.Rotation = body:GetRotation()
	return body:GetPhysics().SweepCollider(
		body:GetColliders()[1],
		position or body:GetPosition(),
		direction * length,
		self.Owner,
		ignore_ragdoll_parts,
		STEP_OPTIONS
	)
end

function META:CanStand()
	local body = self.Owner.rigid_body
	local _, current_height = self:GetDimensions()
	local extra = self.Height - current_height

	if extra <= 0.001 then return true end

	STEP_OPTIONS.Rotation = body:GetRotation()
	return not body:GetPhysics().SweepCollider(
		body:GetColliders()[1],
		body:GetPosition(),
		Vec3(0, extra, 0),
		self.Owner,
		ignore_ragdoll_parts,
		STEP_OPTIONS
	)
end

function META:FindGround(reach)
	local GROUND_RAY_LIFT = GROUND_RAY_LIFT * self.Scale
	local body = self.Owner.rigid_body
	local physics = body:GetPhysics()
	STEP_OPTIONS.Rotation = body:GetRotation()
	local resting_gap = body:GetCollisionMargin() * 2
	local sweep_length = reach + resting_gap
	local drop = Vec3(0, -sweep_length, 0)
	local hit = physics.SweepCollider(
		body:GetColliders()[1],
		body:GetPosition(),
		drop,
		self.Owner,
		ignore_ragdoll_parts,
		STEP_OPTIONS
	)
	local _, height = self:GetDimensions()
	local origin = body:GetPosition() - Vec3(0, height * 0.5 - GROUND_RAY_LIFT, 0)
	local ray = physics.RayCast(
		origin,
		DOWN,
		sweep_length + GROUND_RAY_LIFT,
		self.Owner,
		ignore_ragdoll_parts,
		GROUND_RAY_OPTIONS
	)

	if hit and hit.normal.y >= self.MinGroundNormalY then
		local ground_distance = sweep_length * hit.fraction
		local normal = hit.normal

		if not ray then
			normal = UP
		elseif ray.normal.y >= self.MinGroundNormalY then
			local rolled = self.Radius * (1 / ray.normal.y - 1) + GROUND_RAY_LIFT
			normal = ray.distance - GROUND_RAY_LIFT <= ground_distance + rolled and ray.normal or UP
		end

		return true, math.max(ground_distance - resting_gap, 0), normal, hit.rigid_body
	end

	if not ray or ray.normal.y < self.MinGroundNormalY then return false end

	return true,
	math.max(ray.distance - GROUND_RAY_LIFT - resting_gap, 0),
	ray.normal,
	ray.rigid_body
end

function META:SetCrouch(b)
	local body = self.Owner.rigid_body

	if not body then return end

	if self:IsCrouching() == b then return end

	local _, current_height = self:GetDimensions()
	local feet = body:GetOriginPosition():Copy()
	self.CrouchTransition = true
	self.CrouchTransitionElapsed = 0
	self.CrouchTransitionStartAlpha = self.crouch_alpha or (self:IsCrouching() and 1 or 0)
	self.CrouchTransitionTargetAlpha = b and 1 or 0

	if body:GetGrounded() then
		self.CrouchAnchorMode = "feet"
		self.CrouchAnchorPosition = feet
	else
		self.CrouchAnchorMode = "head"
		self.CrouchAnchorPosition = feet + Vec3(0, current_height, 0)
	end

	self.Crouching = b
end

do
	local UP = Vec3(0, 1, 0)

	function META:Die()
		local body = self.Owner.rigid_body
		self.ground_body = nil
		local velocity = body:GetVelocity()
		local direction = Vec3(velocity.x, 0, velocity.z)

		if direction:GetLength() < 0.5 then
			local angle = math.random() * math.pi * 2
			direction = Vec3(math.cos(angle), 0, math.sin(angle))
		else
			direction = direction:GetNormalized()
		end

		self.dead = true
		self.death_time = system.GetElapsedTime()
		self.death_position = self.Owner.transform:GetPosition():Copy()
		self.death_rotation = self.Owner.player_input and
			self.Owner.player_input:GetRotation():Copy() or
			self.Owner.transform:GetRotation():Copy()
		self.Swimming = false

		if self.Owner.ragdoll then
			body:SetCollisionEnabled(false)
			body:SetMotionType("kinematic")
			return
		end

		body:SetCollisionEnabled(true)
		body:SetGravityScale(self.Gravity / body:GetPhysics().Gravity:GetLength())
		body:SetLockRotation(false)
		body:SetGroundedSettling(true)
		body:SetFriction(self.DeadFriction)
		body:SetRollingFriction(self.DeadRollingFriction)
		body:SetRollingFrictionCombineMode("max")
		body:SetAngularVelocity(UP:GetCross(direction) * self.DeadTipSpeed)
	end

	function META:Impact(speed)
		local owner = self.Owner
		local health = owner.health

		if
			not health or
			speed <= self.SafeFallSpeed * self.Scale ^ fall_damage_exponent:Get()
			or
			self.ignore_impacts or
			not network.HasAuthority()
		then
			return
		end

		local factor = self.Scale ^ fall_damage_exponent:Get()
		local safe = self.SafeFallSpeed * factor
		local fatal = self.FatalFallSpeed * factor
		damage.Deal(
			owner,
			{
				Attacker = owner,
				Inflictor = Entity.World,
				Damage = health:GetMaxHealth() * (
						speed * speed - safe * safe
					) / (
						fatal * fatal - safe * safe
					),
				Position = owner.transform:GetPosition(),
				Normal = UP,
				Force = Vec3(0, -speed, 0),
			}
		)
	end
end

function META:ApplyMode(mode)
	local body = self.Owner.rigid_body
	self.mode = mode
	self.ground_body = nil
	self.previous_valid = false
	self.Swimming = false
	self.Mode = mode

	if not body then return end

	local radius, height = self:GetDimensions()
	local position = self.Owner.transform:GetPosition():Copy()
	body:SetMotionType("dynamic")
	local transform_scale = self.Owner.transform:GetScale().y
	body:SetShape(CapsuleShape.New(radius / transform_scale, height / transform_scale))
	body:SetAutomaticMass(false)
	body:SetMass(self.BodyMass)
	body:SetCenterOffset(Vec3(0, height * 0.5, 0))
	body:SetCCD(true)
	body:SetCanSleep(false)
	body:SetLinearDamping(0)
	body:SetAirLinearDamping(0)
	body:SetAngularDamping(0)
	body:SetAirAngularDamping(0)
	body:SetLockRotation(true)
	body:SetGroundedSettling(false)
	body:SetFilterMask(bit.bnot(usercmd.RAGDOLL_PART_COLLISION_GROUP))
	body:SetBuoyancyDensity(self.BodyDensity)
	body:SetFriction(0)
	body:SetRollingFriction(0)
	body:SetRollingFrictionCombineMode(nil)
	body:SetCollisionMask(bit.bnot(usercmd.HELD_COLLISION_GROUP))
	self:ResetBodyRotation()
	self.Owner.transform.RenderOffset:Set(0, 0, 0)
	self.Owner.transform:SetPosition(position)
	body:SynchronizeFromTransform()
	body:SetPreviousPosition(body.Position)

	if mode == "walk" then
		body:SetCollisionEnabled(true)
		body:SetGravityScale(self.Gravity / body:GetPhysics().Gravity:GetLength())
		body:SetMinGroundNormalY(self.MinGroundNormalY)
		body:SetMaxLinearSpeed(self.WalkMaxLinearSpeed)
		self.was_grounded = false
	else
		body:SetCollisionEnabled(false)
		body:SetGravityScale(0)
		body:SetMaxLinearSpeed(
			self.FlySpeed * self.FlySpeedMaxMultiplier * math.max(1, self.SprintMultiplier, self.SuperMultiplier)
		)
		self.fly_speed_multiplier = 1
	end

	self.Owner:CallLocalEvent("OnCharacterModeChanged", mode)
end

do
	local function approach_vec(current, target, delta)
		local diff = target - current
		local length = diff:GetLength()

		if length == 0 or delta <= 0 then return current end

		if length <= delta then return target end

		return current + diff / length * delta
	end

	local function flatten_direction(dir, fallback)
		dir = Vec3(dir.x, 0, dir.z)

		if dir:GetLength() <= 0.0001 then return fallback:Copy() end

		return dir:GetNormalized()
	end

	local BUTTON = usercmd.BUTTON

	function META:OnUpdate(dt)
		local offset = self.Owner.transform.RenderOffset
		local smooth = offset.y

		if smooth ~= 0 then
			local decay = math.max(math.abs(smooth) * STEP_SMOOTH_SPEED, STEP_SMOOTH_MIN_SPEED * self.Scale) * dt
			offset.y = math.abs(smooth) <= decay and 0 or smooth - math.sign(smooth) * decay
		end
	end

	-- the gait odometer as far along between the last two ticks as the body is drawn, so the legs do not step at the
	-- tick rate under a body that moves every frame (motion blur shows it, as does slow motion)
	function META:GetRenderDistance()
		local previous = self.previous_distance or self.distance
		return previous + (self.distance - previous) * physics_world.GetInterpolationAlpha()
	end

	function META:OnPhysicsUpdate(dt)
		self.previous_distance = self.distance
		self:UpdatePassing(dt)
		passed = self.passing and self.passing.Owner
		local body = self.Owner.rigid_body
		local cmd = self:GetController():NextCommand(dt)
		local link = self.Owner.network

		if link and link.linked and not network.IsPredicting() then return end

		local health = self.Owner.health
		local pose = self.Owner.character_pose
		local seat = pose and pose:GetSeatComponent()

		if
			seat and
			network.HasAuthority() and
			(
				health and
				health:IsDead() or
				self.Owner.ragdoll and
				self.Owner.ragdoll.Limp
			)
		then
			seat:Exit()
			seat = nil
		end

		local latch = self.latch

		if latch then
			if not latch:IsHolding() then
				grab.Release(self.Owner, Vec3())
			else
				return self:UpdateLatched(latch, dt)
			end
		end

		if seat then return self:UpdateSeated(seat, cmd) end

		if self.pinned > 0 and not (health and health:IsDead()) then
			return self:UpdatePinned(dt)
		end

		if self.pin_applied then
			self.pin_applied = false
			self.pinned = 0
			self:Reset(self.Mode)
		end

		if self.seated then self:LeaveSeat() end

		if self.was_grounded then
			local velocity = body:GetVelocity()
			local rotation = self.Owner.transform:GetRotation()
			local forward, right = rotation:GetForward(), rotation:GetRight()
			local along = velocity.x * forward.x + velocity.z * forward.z
			local across = velocity.x * right.x + velocity.z * right.z
			self.distance = self.distance + math.sqrt(velocity.x * velocity.x + velocity.z * velocity.z) * dt * pose_variation.GetStrideScale(along, across, self:IsCrouching())
		elseif self.Swimming then
			-- strokes count every direction, so swimming straight up still cycles the swim clip
			self.distance = self.distance + body:GetVelocity():GetLength() * dt
		end

		if health and health:IsDead() then
			if not self.dead then self:Die() end

			if
				network.HasAuthority() and
				system.GetElapsedTime() - self.death_time >= self.RespawnDelay and
				usercmd.HasButton(cmd, BUTTON.ACTIVE)
			then
				if usercmd.WasPressed(cmd, BUTTON.ATTACK1) then
					event.Call("PlayerRespawn", self.Owner)
				elseif usercmd.WasPressed(cmd, BUTTON.ATTACK2) then
					event.Call("PlayerRespawn", self.Owner, self.death_position, self.death_rotation)
				end
			end

			return
		elseif self.dead then
			local ragdoll = self.Owner.ragdoll

			if not (ragdoll and ragdoll.global_active) then self:Reset(cmd.mode) end
		end

		if self.Owner.ragdoll and self.Owner.ragdoll.Limp then return end

		if cmd.mode ~= self.mode then self:ApplyMode(cmd.mode) end

		if not self.frame_body_yaw then self:SetBodyYaw(cmd.view) end

		local view = cmd.view
		local active = usercmd.HasButton(cmd, BUTTON.ACTIVE)
		local crouching = usercmd.HasButton(cmd, BUTTON.CROUCH)

		if
			self.mode == "walk" and
			not self.Swimming and
			not crouching and
			self:IsCrouching() and
			not self:CanStand()
		then
			crouching = true
		end

		local sprinting = usercmd.HasButton(cmd, BUTTON.SPRINT)
		local walking = usercmd.HasButton(cmd, BUTTON.WALK)
		local speed_multiplier = 1

		if sprinting and crouching and self.mode ~= "walk" then
			speed_multiplier = self.SuperMultiplier
		elseif crouching then
			speed_multiplier = self.CrouchMultiplier
		elseif walking then
			speed_multiplier = self.WalkMultiplier
		elseif sprinting then
			speed_multiplier = self.SprintMultiplier
		end

		local jump_requested = active and usercmd.WasPressed(cmd, BUTTON.JUMP)
		local jump_down = usercmd.HasButton(cmd, BUTTON.JUMP)

		if self.mode == "walk" then
			local submerged = body.SubmergedFraction or 0

			if self.Swimming then
				if submerged < self.SwimExitFraction then self.Swimming = false end
			elseif submerged >= self.SwimEnterFraction then
				self.Swimming = true
				self.was_grounded = false
				self.ground_x = nil
				self.ground_z = nil
				self.ground_body = nil
			end

			if self.Swimming then
				self.previous_valid = false
				self.skid = nil
				self.slide = nil
				self:SetCrouch(false)
				self:UpdateCrouchTransition(dt)
				local wish = Vec3()

				if active then
					wish = view:GetForward() * cmd.forward + view:GetRight() * cmd.side

					if jump_down then
						wish.y = wish.y + 1
					elseif crouching then
						wish.y = wish.y - 1
					end
				end

				if wish:GetLength() > 0.0001 then
					local speed = self.SwimSpeed * (sprinting and self.SwimSprintMultiplier or 1)
					local target = wish:GetNormalized() * speed

					if target.y > 0 then
						target.y = target.y * math.clamp((submerged - self.SwimExitFraction) * 4, 0, 1)
					end

					body:SetVelocity(approach_vec(body:GetVelocity():Copy(), target, self.SwimAcceleration * dt))
				end

				return
			end

			self:SetCrouch(crouching)
			self:UpdateCrouchTransition(dt)
			local move = Vec3()

			if active then
				local forward = flatten_direction(view:GetForward(), Vec3(0, 0, -1))
				local right = flatten_direction(view:GetRight(), Vec3(1, 0, 0))
				move = forward * cmd.forward + right * cmd.side

				if move:GetLength() > 0.0001 then move = move:GetNormalized() end
			end

			local wish_speed = move:GetLength() > 0.0001 and self.GroundSpeed * speed_multiplier or 0
			local velocity = body:GetVelocity()
			local carrier = self.ground_body
			local base_x, base_y, base_z = 0, 0, 0

			if carrier and carrier:IsValid() then
				local carry = get_carry_velocity(carrier, body:GetOriginPosition(), dt)
				base_x, base_y, base_z = carry.x, carry.y, carry.z
			end

			local x, y, z = velocity.x - base_x, velocity.y - base_y, velocity.z - base_z
			local grounded = body:GetGrounded()
			local impact = 0

			if self.previous_valid and (body.SubmergedFraction or 0) <= 0 then
				local previous = self.previous_velocity
				local lost_x = math.max((previous.x - x) * math.sign(previous.x), 0)
				local lost_y = math.max((previous.y - y) * math.sign(previous.y), 0)
				local lost_z = math.max((previous.z - z) * math.sign(previous.z), 0)

				if self.previous_driven then lost_x, lost_z = 0, 0 end

				impact = math.sqrt(lost_x * lost_x + lost_y * lost_y + lost_z * lost_z)

				if self.struck_by and not self.previous_driven then
					local gained_x, gained_z = x - previous.x, z - previous.z
					local gained = math.sqrt(gained_x * gained_x + gained_z * gained_z)

					-- one that ran into something loses speed and is not shoved, only what drives it along counts
					if
						gained >= SHOVE_SPEED * self.Scale and
						x * gained_x + z * gained_z >= SHOVE_SPEED * self.Scale * gained
					then
						self:TakeShove(Vec3(x, y, z), self.struck_by)
					end
				end
			end

			if self.struck_by then
				self.struck_time = self.struck_time - dt

				if self.struck_time <= 0 then self.struck_by = nil end
			end

			-- a drive sets whatever speed gets the body there in a tick. One that was cut short would throw it with that
			if self.drove and not self.drive then
				local flat = math.sqrt(x * x + z * z)
				local limit = self.GroundSpeed * self.SprintMultiplier

				if flat > limit then x, z = x / flat * limit, z / flat * limit end

				y = math.min(y, self.JumpSpeed)
			end

			self.drove = self.drive ~= nil

			if y <= 0 then self.jumping = false end

			self.flat_ground_time = self.flat_ground_time - dt
			self.step_hold_time = self.step_hold_time - dt
			local rising = y > self.LeaveGroundSpeed
			local ground_normal
			local ground_body
			local off_x, off_z

			if rising or self.jumping then
				grounded = false
			elseif grounded or y <= 0 or self.was_grounded then
				local reach = self.was_grounded and
					(
						y > 0 or
						self:IsStickToGround() or
						self.flat_ground_time > 0
					)
					and
					self.StepHeight or
					self.GroundReach
				local found, gap, normal, found_body = self:FindGround(reach)
				grounded = found or grounded

				if found then
					ground_normal = normal
					ground_body = found_body

					-- nobody stands on the head of another, which would carry them and push back
					if found_body and found_body.Owner.character_movement then
						local at, under = body:GetPosition(), found_body:GetPosition()
						off_x, off_z = at.x - under.x, at.z - under.z
						local length = math.sqrt(off_x * off_x + off_z * off_z)

						if length < 1e-3 then off_x, off_z, length = 1, 0, 1 end

						off_x, off_z = off_x / length * HEAD_SLIDE_SPEED, off_z / length * HEAD_SLIDE_SPEED
						ground_body, base_x, base_y, base_z = nil, 0, 0, 0
					end

					if normal.y >= FLAT_GROUND_NORMAL_Y then
						self.flat_ground_time = FLAT_GROUND_MEMORY
					end

					if gap > 0 and reach > self.GroundReach and self.step_hold_time <= 0 then
						self:MoveBodyBy(body, Vec3(0, -gap, 0))
						self.Owner.transform.RenderOffset.y = self.Owner.transform.RenderOffset.y + gap
					end
				end
			end

			if grounded then
				if self.was_grounded and y > 0 and self.ground_x then
					if x * x + z * z < self.ground_x * self.ground_x + self.ground_z * self.ground_z then
						x = self.ground_x
						z = self.ground_z
					end
				end

				y = 0
			end

			local position = body:GetPosition()
			local roll = self.roll
			local crouch_down = usercmd.HasButton(cmd, BUTTON.CROUCH)

			if roll and not roll.leaving and roll.time >= ROLL_TIME then
				roll.leaving = 0
			end

			if roll then
				roll.time = roll.time + dt
				local fade = 1

				if roll.leaving then
					roll.leaving = roll.leaving + dt
					local out = math.clamp(roll.leaving / ROLL_EXIT, 0, 1)
					fade = 1 - out * out * (3 - 2 * out)
				end

				if roll.leaving and roll.leaving >= ROLL_EXIT then
					self.roll = nil
				else
					move = flatten_direction(view:GetForward(), Vec3(0, 0, -1)) * roll.forward + flatten_direction(view:GetRight(), Vec3(1, 0, 0)) * roll.side
					local decay = math.clamp((roll.time - ROLL_HOLD) / ROLL_DECAY, 0, 1)
					wish_speed = math.lerp(
						fade,
						math.max(math.min(wish_speed, roll.speed), self.RollSpeed * ROLL_FLOOR),
						math.lerp(decay * decay * (3 - 2 * decay), roll.speed, self.RollSpeed)
					)
					jump_requested = false
				end
			elseif
				active and
				grounded and
				(
					usercmd.WasPressed(cmd, BUTTON.CROUCH) or
					(
						crouch_down and
						self.air_time > LANDING_AIR_TIME
					)
				)
				and
				wish_speed > 0 and
				event.Call("CanRoll", self.Owner) ~= false
			then
				local forward, side = cmd.forward, cmd.side
				local length = math.sqrt(forward * forward + side * side)
				forward, side = forward / length, side / length
				local direction = flatten_direction(view:GetForward(), Vec3(0, 0, -1)) * forward + flatten_direction(view:GetRight(), Vec3(1, 0, 0)) * side
				self.roll = {
					time = 0,
					speed = math.max(self.RollSpeed, math.sqrt(x * x + z * z) * ROLL_ENTRY),
					forward = forward,
					side = side,
					kind = classify_roll(direction, self.Owner.transform:GetRotation()),
				}
			elseif
				active and
				grounded and
				not self.slide and
				crouch_down and
				(
					usercmd.WasPressed(cmd, BUTTON.CROUCH) or
					self.air_time > LANDING_AIR_TIME
				)
				and
				wish_speed == 0
			then
				local speed = math.sqrt(x * x + z * z)

				if speed > self.RollSpeed * SLIDE_SPEED then
					local start = math.max(speed, self.RollSpeed * SLIDE_MIN)
					x, z = x / speed, z / speed
					self.slide = {x = x, z = z}
					x, z = x * start, z * start
				end
			end

			self.air_time = grounded and 0 or self.air_time + dt
			MOVE.velocity:Set(x, y, z)
			MOVE.position:Set(position.x, position.y, position.z)
			MOVE.grounded = grounded
			MOVE.jump_pressed = jump_requested
			MOVE.jump_down = jump_down
			MOVE.jump_speed = self.JumpSpeed
			MOVE.pitch = math.asin(math.clamp(view:GetForward().y, -1, 1))
			MOVE.dt = dt
			MOVE.move:Set(move.x, move.y, move.z)
			MOVE.wish_speed = wish_speed
			event.Call("PlayerMove", self.Owner, MOVE)
			x, y, z = MOVE.velocity.x, MOVE.velocity.y, MOVE.velocity.z
			move = MOVE.move:Copy()
			wish_speed = MOVE.wish_speed
			jump_requested = MOVE.jump_pressed
			local frozen = pose and pose:IsFrozen() and not self.Owner.player_controller

			if pose and pose:IsStunned() then
				wish_speed = 0
				jump_requested = false
			end

			local step = self.step
			self.step_rest = math.max(self.step_rest - dt, 0)

			if step then
				step.time = step.time + dt

				if
					step.time >= STEP_TIME or
					not grounded or
					self.drive or
					self.lunge or
					pose and
					pose:IsStunned()
				then
					self.step = nil
					self.step_rest = STEP_REST
					step = nil
				else
					jump_requested = false
				end
			end

			local driven = self:IsRolling() or step ~= nil
			local lunge = self.lunge

			if lunge and not frozen then
				if lunge.delay > 0 then
					lunge.delay = lunge.delay - dt
				else
					local from = lunge.elapsed / lunge.time
					lunge.elapsed = lunge.elapsed + dt
					local to = math.min(lunge.elapsed / lunge.time, 1)

					if not self:IsRolling() then
						move = lunge.direction:Copy()
						wish_speed = lunge.distance * (lunge.ease(to) - lunge.ease(from)) / dt
						driven = true
					end

					if to >= 1 - 1e-6 then self.lunge = nil end
				end
			end

			if grounded and not MOVE.grounded then body:SetGrounded(false) end

			grounded = MOVE.grounded

			if grounded and not self.was_grounded then
				impact = math.max(impact, -velocity.y)
			end

			if impact > 0 then self:Impact(impact) end

			if grounded and jump_requested then
				y = MOVE.jump_speed
				self.jumping = true
				grounded = false
				body:SetGrounded(false)
			end

			local free = grounded and
				not driven and
				not self.drive and
				not self.roll and
				not step and
				not (
					pose and
					pose:IsStunned()
				)

			if self.slide and not (free and crouch_down) then self.slide = nil end

			if self.skid and not free then self.skid = nil end

			if free and not self.slide then self:UpdateSkid(x, z, move, wish_speed) end

			local slide, skid = self.slide, self.skid

			if step then
				local left = 1 - step.time / STEP_TIME
				local speed = self.RollSpeed * math.lerp(left, STEP_END, STEP_SPEED)
				x, z = step.x * speed, step.z * speed
				wish_speed = 0
			elseif slide then
				local speed = x * slide.x + z * slide.z - self.RollSpeed * SLIDE_BRAKE * dt
				x, z = slide.x * speed, slide.z * speed
				wish_speed = 0

				if speed <= self.RollSpeed * SLIDE_END then self.slide = nil end
			elseif skid then
				local along = x * skid.x + z * skid.z
				local brake = self.RollSpeed * SKID_BRAKE

				if skid.shoved then
					brake = self.RollSpeed * SHOVE_BRAKE + along * SHOVE_DRAG
				end

				brake = math.min(brake * dt, along)
				x, z = x - skid.x * brake, z - skid.z * brake
				-- the feet give nothing against the slide, only to its side
				local into = move.x * skid.x + move.z * skid.z
				move:Set(move.x - skid.x * into, 0, move.z - skid.z * into)
				wish_speed = wish_speed * SKID_TURN
			elseif grounded then
				local speed = math.sqrt(x * x + z * z)

				if speed >= 0.0001 then
					local control = math.max(speed, self.StopSpeed)
					local scale = math.max(speed - control * self.Friction * dt, 0) / speed
					x = x * scale
					z = z * scale
				end
			end

			if wish_speed > 0 then
				local limit = grounded and wish_speed or math.min(wish_speed, self.AirSpeed)
				local acceleration = grounded and self.Acceleration or self.AirAcceleration
				local add_speed = limit - (x * move.x + z * move.z)

				if add_speed > 0 then
					local gain = math.min(acceleration * dt * wish_speed, add_speed)
					x = x + move.x * gain
					z = z + move.z * gain
				end
			end

			local drive = self.drive
			local driven_vertical = false

			if drive then
				self.drive = nil

				if not self:IsRolling() then
					local dx, dz = (drive.x - position.x) / dt, (drive.z - position.z) / dt
					local speed = math.sqrt(dx * dx + dz * dz)

					if speed > META.DRIVE_MAX_SPEED then
						dx, dz = dx / speed * META.DRIVE_MAX_SPEED, dz / speed * META.DRIVE_MAX_SPEED
						speed = META.DRIVE_MAX_SPEED
					end

					x, z = dx, dz
					wish_speed = speed
					driven = true

					if self.drive_vertical then
						local dy = math.clamp((drive.y - position.y) / dt, -META.DRIVE_MAX_SPEED, META.DRIVE_MAX_SPEED)

						if dy > 0 or not grounded then
							y = dy
							driven_vertical = true

							if dy > 0 then
								self.jumping = true
								grounded = false
								body:SetGrounded(false)
							end
						end
					end
				end
			end

			if self.hang > 0 then
				if driven_vertical or grounded and self.hang < self.hang_length then
					self.hang = 0
				elseif not grounded and y < HANG_RISE_SPEED then
					y = y + self.Gravity * dt * HANG_HOLD * self.hang / self.hang_length
					self.hang = math.max(self.hang - dt, 0)
				end
			end

			if off_x and not driven then x, z = off_x, off_z end

			if frozen then
				x, y, z = 0, 0, 0
				wish_speed = 0
			elseif self.push then
				local push = self.push
				self.push = nil
				x, y, z = x + push.x, y + push.y, z + push.z

				if self.shoved_by then
					self:TakeShove(Vec3(x, y, z), self.shoved_by)
					self.shoved_by = nil
				end

				if y > 0 then
					self.jumping = true
					grounded = false
					body:SetGrounded(false)
				end
			end

			if grounded and y == 0 and ground_normal then
				y = -(x * ground_normal.x + z * ground_normal.z) / ground_normal.y
			end

			if grounded and wish_speed > 0 then
				local speed = math.sqrt(x * x + z * z)

				if speed > 0.0001 then
					self:TryStepUp(Vec3(x / speed, 0, z / speed), speed * dt)
				end
			end

			if ground_body then
				local carry = get_carry_velocity(ground_body, body:GetOriginPosition(), dt)
				base_x, base_y, base_z = carry.x, carry.y, carry.z
			end

			if not grounded and self.hang <= 0 then
				y = y - self.Gravity * dt * ((y > 0 and self.RiseGravity or self.FallGravity) - 1)
			end

			self.previous_velocity:Set(x, y, z)
			self.previous_driven = driven

			if drive then
				self.ignore_impacts = true
			elseif
				grounded and
				not driven and
				not self.push and
				not (
					self.Owner.ragdoll and
					self.Owner.ragdoll.thrown
				)
			then
				self.ignore_impacts = false
			end

			self.previous_valid = true
			body:ApplyImpulse(
				Vec3(x + base_x - velocity.x, y + base_y - velocity.y, z + base_z - velocity.z) / body.InverseMass
			)

			if grounded and ground_normal then
				local ny = ground_normal.y
				local weight = self.Gravity / body.InverseMass
				body:ApplyForce(Vec3(ground_normal.x * ny, -(1 - ny * ny), ground_normal.z * ny) * -weight)
			end

			self.was_grounded = grounded
			self.ground_body = grounded and ground_body or nil
			self.ground_x = grounded and x or nil
			self.ground_z = grounded and z or nil
			return
		end

		local drive = self.drive

		if drive then
			self.drive = nil
			local position = body:GetPosition()
			local target = Vec3(drive.x, self.drive_vertical and drive.y or position.y, drive.z)
			local velocity = (target - position) / dt
			local speed = velocity:GetLength()

			if speed > META.DRIVE_MAX_SPEED then
				velocity = velocity / speed * META.DRIVE_MAX_SPEED
			end

			body:SetVelocity(velocity)
			body:SetAngularVelocity(Vec3())
			return
		end

		if not active then
			self.fly_speed_multiplier = 1
			self.fly_slow_elapsed = 0
			body:SetVelocity(Vec3())
			body:SetAngularVelocity(Vec3())
			return
		end

		local forward = view:GetForward() * cmd.forward
		local right = view:GetRight() * cmd.side
		local up = view:GetUp() * cmd.up
		local fov = cmd.fov

		if right:GetLength() > 0 then
			if fov > math.rad(90) then
				right = right / ((fov / math.rad(90)) ^ 4)
			else
				right = right / ((fov / math.rad(90)) ^ 0.25)
			end
		end

		local move = forward + right + up
		local moving = move:GetLength() > 0.0001

		if crouching and moving and not sprinting then
			self.fly_slow_elapsed = (self.fly_slow_elapsed or 0) + dt
			speed_multiplier = speed_multiplier * math.lerp(math.min(self.fly_slow_elapsed / self.FlySlowTime, 1), self.FlySlowStart, 1)
		else
			self.fly_slow_elapsed = 0
		end

		if moving then
			move = move:GetNormalized()

			if speed_multiplier > 1 then
				self.fly_speed_multiplier = math.min(
					self.fly_speed_multiplier * (1 + dt * self.FlySpeedRamp),
					self.FlySpeedMaxMultiplier
				)
			else
				self.fly_speed_multiplier = 1
			end
		else
			self.fly_speed_multiplier = 1
		end

		local velocity = body:GetVelocity():Copy()
		local target = move * (
				moving and
				speed_multiplier * self.FlySpeed * self.fly_speed_multiplier or
				0
			)
		local rate = target:GetLength() < velocity:GetLength() and
			self.FlyBrake or
			self.FlyAccelerate
		local next_velocity = velocity + (target - velocity) * (1 - math.exp(-rate * dt))

		if (target - next_velocity):GetLength() < FLY_SETTLE_SPEED then
			next_velocity = target
		end

		body:SetVelocity(next_velocity)
		body:SetAngularVelocity(Vec3())
	end
end

return META:Register()
