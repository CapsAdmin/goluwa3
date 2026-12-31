local objects = import("goluwa/objects/objects.lua")
local system = import("goluwa/system.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local network = import("goluwa/network/network.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local pose_variation = import("lua/pose_variation.lua")
local animations = import("lua/animations/definitions.lua")
local guard_pose = import("lua/guard_pose.lua")
local character_scale = import("lua/character_scale.lua")
local impacts = import("lua/impacts.lua")
local footing_pose = import("lua/footing_pose.lua")
local turn_pose = import("lua/turn_pose.lua")
local aim_follow = import("lua/aim_follow.lua")
local event = import("goluwa/event.lua")
local hit_pose = import("lua/hit_pose.lua")
local reel_pose = import("lua/reel_pose.lua")
local weight_pose = import("lua/weight_pose.lua")
-- metres that sliding feet go between two impacts, and how far ahead of the body they brake
local SKID_SPACING = 0.18
local SKID_LEAD = 0.35
local SKID_MIN_SPEED = 1.5
local stage_pose = import("lua/stage_pose.lua")
local META = objects.CreateTemplate("character_pose")
META.Network = {
	Crouching = {"boolean", 0.1, "reliable"},
	Holding = {"boolean", 0.1, "reliable"},
	Blocking = {"boolean", 0.05, "reliable", to_owner = true},
	States = {"string", 0.05, "reliable"},
	ViewRotation = {"quat", 1 / 60, "sequenced", true},
	AimRotation = {"quat", 1 / 60, "sequenced", true},
	Shots = {"number", 0.05, "reliable"},
	Action = {"string", 0.05, "reliable", to_owner = true},
	ActionDuration = {"number", 0.05, "reliable", to_owner = true},
	ActionPart = {"string", 0.05, "reliable", to_owner = true},
	ActionDirection = {"vec3", 0.05, "reliable", to_owner = true},
	ActionStrength = {"number", 0.05, "reliable", to_owner = true},
	ActionTurn = {"number", 0.05, "reliable", to_owner = true},
	Actions = {"number", 0.05, "reliable", to_owner = true},
	Rewinds = {"number", 0.05, "reliable", to_owner = true},
	RewindTime = {"number", 0.05, "reliable", to_owner = true},
	LandHold = {"boolean", 0.05, "reliable", to_owner = true},
	Focus = {"entity", 0.05, "reliable", to_owner = true},
	FocusPoint = {"vec3", 0.05, "reliable", to_owner = true},
	Freezes = {"number", 0.05, "reliable", to_owner = true},
	FreezeTime = {"number", 0.05, "reliable", to_owner = true},
	FreezeClock = {"boolean", 0.05, "reliable", to_owner = true},
	LeanSide = {"number", 1 / 60, "sequenced", true},
	LeanForward = {"number", 1 / 60, "sequenced", true},
	Distance = {"number", 1 / 60, "sequenced", true},
	Seat = {"entity", 0.1, "reliable", to_owner = true},
	Footing = {"vec3", 0.05, "reliable"},
	BounceNormal = {"vec3", 0.05, "reliable"},
	BouncePosition = {"vec3", 0.05, "reliable"},
	BounceVelocity = {"vec3", 0.05, "reliable"},
	Bounces = {"number", 0.05, "reliable"},
}
META:IsSet("Crouching", false)
META:IsSet("Holding", false)
META:IsSet("Blocking", false)
META:IsSet("FirstPerson", false)
META:GetSet("ForcedReaction", "")
META:GetSet("ViewRotation", Quat(0, 0, 0, 1))
META:GetSet("AimRotation", Quat(0, 0, 0, 1))
META:GetSet("Shots", 0)
META:GetSet("States", "")
META:GetSet("Action", "")
META:GetSet("ActionDuration", 0)
META:GetSet("ActionPart", "")
META:GetSet("ActionDirection", Vec3(0, 0, 1))
META:GetSet("ActionStrength", 1)
-- which way a hit turns whoever it hits, see hit_pose.GetTurn
META:GetSet("ActionTurn", 0)
META:GetSet("Actions", 0)
META:GetSet("Rewinds", 0)
META:GetSet("RewindTime", 0)
META:IsSet("LandHold", false)
META:GetSet("Focus", NULL)
META:GetSet("FocusPoint", Vec3())
META:GetSet("Freezes", 0)
META:GetSet("FreezeTime", 0)
META:GetSet("FreezeClock", false)
META:GetSet("LeanSide", 0)
META:GetSet("LeanForward", 0)
META:GetSet("Distance", 0)
META:GetSet("Seat", NULL)
-- the normal of the surface the character lands on next, see lua/footing_pose.lua
META:GetSet("Footing", Vec3(0, 1, 0))
META:GetSet("BounceNormal", Vec3(0, 1, 0))
META:GetSet("BouncePosition", Vec3())
META:GetSet("BounceVelocity", Vec3())
META:GetSet("Bounces", 0)
local AIR_SPEED = 0.8
local TAKEOFF_SPEED = 2
local READY_MIN = 2
local READY_MAX = 3
local LAND_SOFT_SPEED = 2
local LAND_HARD_SPEED = 11.5
local LAND_STANCE = 0.85
-- metres, and radians a second
local STOP_SHAKE = 0.045
local STOP_SHAKE_RATE = 190
local UP = Vec3(0, 1, 0)

local function find_instance(anims, def)
	for i = 1, #anims do
		if anims[i].def == def then return anims[i] end
	end
end

local body_position = Vec3()
local held_velocity = Vec3()
local body_rotation = Quat()
local turn_rotation = Quat()
local turned_body = Quat()
local seat_position = Vec3()
local seat_rotation = Quat()
local seat_look = Quat()
local head_conjugate = Quat()
local head_to_aim = Quat()
local SEAT_LOOK_YAW = 1.4
local RELAY_FRESH = 0.3
local PREDICTED_ACTION_WINDOW = 1
local REFRESH_MAX_FRAMES = 3
local FLINCH_DURATION = 0.4
local FLINCH_FULL_DAMAGE = 20
local FLINCH_MIN_STRENGTH = 0.25
local GUARD_FULL_DAMAGE = 40
local GUARD_MIN_STRENGTH = 0.75

function META:Initialize()
	self.pitch = Quat(0, 0, 0, 1)
	self.aim = Quat(0, 0, 0, 1)
	-- where the chest and what is in the hands are while they go after those two
	self.torso_aim = Quat(0, 0, 0, 1)
	self.hold_aim = Quat(0, 0, 0, 1)
	self.follow = aim_follow.New()
	self.hits = hit_pose.New()
	self.weight = weight_pose.New()
	-- what it took since the last flinch started
	self.hit_damage = 0
	self.head_rotation = Quat(0, 0, 0, 1)
	self.aim_rotation = Quat(0, 0, 0, 1)
	self.crouch_alpha = 0
	self.crouch_base = 0
	self.forward_speed = 0
	self.right_speed = 0
	self.vertical_speed = 0
	-- the speeds as the body has them when it is turned to what it lands on
	self.air_forward = 0
	self.air_right = 0
	self.air_up = 0
	self.footing = footing_pose.New()
	self.turn = turn_pose.New()
	self.steps_around = false
	self.seen_bounces = self.Bounces
	self.grounded = false
	self.seen_shots = self.Shots
	self.seen_actions = self.Actions
	self.seen_freezes = self.Freezes
	self.seen_rewinds = self.Rewinds
	self.predicted_actions = {}
	self.freeze = 0
	self.freeze_clock = false
	self.seen_ready_shots = self.Shots
	self.anims = {}
	self.state_args = {}
	self.seen_states = ""
	self.crouch_weight = 0
	self.forced_crouch = false
	self.locomotion = true
	self.legs = true
	self.leg_block = 0
	self.viewing = false
	self.airborne = false
	self.swimming = false
	self.fall_speed = 0
	self.skid_distance = SKID_SPACING
	self.hold_wanted = false
	self.carry_wanted = false
	self.ready_time = 0
	self.animation_speed = 1
	self.seed = math.random()
	self.rate_scale = pose_variation.GetRateScale(self.seed)
	self.rate_variation = self.rate_scale
	self.last_velocity = nil
	self.acceleration_forward = 0
	self.lean_speed = 0
	self.acceleration_right = 0
	self.lean_forward = 0
	self.lean_side = 0
	self.sway_pitch = 0
	self.sway_yaw = 0
	self:AddGlobalEvent("Update")
end

function META:GetSeatComponent()
	local seat = self.Seat

	if seat:IsValid() then return seat.seat end
end

function META:PlayAction(name, duration, part, direction, strength, turn)
	self:SetAction(name)
	self:SetActionDuration(duration)
	self:SetActionPart(part or "")
	self:SetActionDirection(direction or Vec3(0, 0, 1))
	self:SetActionStrength(strength or 1)
	self:SetActionTurn(turn or 0)
	self:SetActions(self.Actions + 1)
end

function META:RewindAction(duration)
	self:SetRewindTime(duration)
	self:SetRewinds(self.Rewinds + 1)
	self.seen_rewinds = self.Rewinds
	self:StartRewind(duration)
end

function META:StartRewind(duration)
	local anims = self.anims

	for i = #anims, 1, -1 do
		local inst = anims[i]

		if inst.def.Kind == "action" and not inst.def.Passive then
			-- an action that would look wrong backwards goes on and fades out instead
			if not inst.rewind then
				inst.rewind = {from = inst.time, elapsed = 0, duration = duration}
			end

			return
		end
	end
end

function META:ScrubAction(name, duration, phase)
	local scrub = self.scrub

	if not scrub then
		scrub = {}
		self.scrub = scrub
	end

	scrub.name = name
	scrub.duration = math.max(duration, 0.001)
	scrub.time = math.min(phase, 0.9999) * scrub.duration
end

function META:EndScrub()
	self.scrub = nil
	self.preview_motion = nil
end

-- airborne is off the ground, still is a preview that is not playing, which takes off and lands without a reaction
function META:SetPreviewMotion(velocity, distance, airborne, still)
	local motion = self.preview_motion

	if not motion then
		motion = {velocity = Vec3(), distance = 0}
		self.preview_motion = motion
	end

	motion.velocity:CopyFrom(velocity)
	motion.distance = distance
	motion.airborne = airborne == true
	motion.still = still == true
end

function META:StartAction(name, duration, part, strength)
	local anims = self.anims
	local inst = animations.NewInstance(name)
	inst.duration = math.max(duration, 0.001)
	inst.part = part

	if strength then
		inst.strength = strength
		inst.weight = strength
	end

	if inst.def.Group then
		for i = #anims, 1, -1 do
			local other = anims[i]

			if other.def.Group == inst.def.Group and not other.leaving then
				-- what replaces it starts out from rest, so the two add up to a crossfade
				if other.def.Blend and inst.def.Blend then
					other.leaving = 0
					other.leaving_from = other.weight
				else
					table.remove(anims, i)
				end
			end
		end
	end

	anims[#anims + 1] = inst

	if inst.def.Init then inst.def.Init(inst, self) end

	if self.freeze > 0 and not inst.def.Passive then self:RefreshRenderHold() end
end

function META:PredictAction(name, duration)
	local predicted = self.predicted_actions
	predicted[#predicted + 1] = {name = name, time = system.GetTime()}
	self:StartAction(name, duration)
end

function META:AdoptPredictedAction(name)
	local predicted = self.predicted_actions
	local now = system.GetTime()

	for i = 1, #predicted do
		local entry = predicted[i]

		if entry.name == name and now - entry.time < PREDICTED_ACTION_WINDOW then
			for _ = 1, i do
				table.remove(predicted, 1)
			end

			return true
		end
	end

	for i = #predicted, 1, -1 do
		if now - predicted[i].time >= PREDICTED_ACTION_WINDOW then
			table.remove(predicted, i)
		end
	end

	return false
end

function META:SetFocusOn(entity, point)
	self:SetFocus(entity or NULL)
	self:SetFocusPoint(point:Copy())
end

-- goes up every time a move jumps to somewhere else, for what follows the way it goes. The phase is that of the key
function META:CountJump(phase)
	self.jumps = (self.jumps or 0) + 1
	self.jump_phase = phase
end

function META:GetJumpPhase()
	return self.jump_phase
end

function META:GetJumps()
	return self.jumps or 0
end

function META:GetFacingPoint()
	local focus = self.Focus

	if focus:IsValid() then
		local body = focus.rigid_body
		return body and body:GetPosition() or focus.transform:GetPosition()
	end

	return self.FocusPoint
end

function META:Freeze(duration, clock)
	self:SetFreezeTime(duration)
	self:SetFreezeClock(clock or false)
	self:SetFreezes(self.Freezes + 1)
	self.seen_freezes = self.Freezes
	self.freeze = duration
	self.freeze_clock = clock or false
end

do
	local function hold_rigs(entity, held)
		local animator = entity.animator
		local rig = animator and animator:GetRig()
		local armature = entity.armature

		if rig then rig:SetHeld(held) end

		if armature and armature.rig then armature.rig:SetHeld(held) end
	end

	function META:RefreshRenderHold()
		local animator = self.Owner.animator
		self.refreshing = true
		self.refresh_frames = 0
		self.refresh_version = animator and animator.skin_version or 0
		self:SetRenderHeld(false)
	end

	function META:SetRenderHeld(held)
		self.render_held = held
		local owner = self.Owner
		owner.transform:SetFrozen(held)
		hold_rigs(owner, held)

		for _, child in ipairs(owner:GetChildrenList()) do
			hold_rigs(child, held)
		end
	end
end

-- at rest the character stands in its rig's bind pose (the eye body holds the pose it is in) instead of being
-- animated, which is what an editor wants under the parts it places. Local, not replicated
function META:SetRestPose(rest)
	self.rest = rest or false
end

-- how it is held while it is edited, see stage_pose.lua, or nil
function META:SetStage(stage)
	self.stage = stage
	self:SetRestPose(stage_pose.IsRest(stage))
end

function META:GetStage()
	return self.stage
end

function META:IsRestPose()
	return self.rest or false
end

function META:IsFrozen()
	return self.freeze > 0
end

function META:GetTimeScale()
	return self.freeze > 0 and self.freeze_clock and 0 or self.animation_speed
end

function META:IsStunned()
	local anims = self.anims

	for i = 1, #anims do
		if anims[i].def.Stun and anims[i].weight > 0.5 then return true end
	end

	return false
end

-- on the knees, or on the back for a creature
function META:IsWeakened()
	return self.state_args.weakened ~= nil
end

function META:GetActiveAction()
	local anims = self.anims

	for i = #anims, 1, -1 do
		if
			anims[i].def.Kind == "action" and
			not anims[i].def.Passive and
			not anims[i].leaving
		then
			return anims[i].def.Name, anims[i].phase, anims[i].rewind ~= nil
		end
	end
end

function META:IsPlaying(name)
	local anims = self.anims

	for i = 1, #anims do
		if anims[i].def.Name == name then return true end
	end

	return false
end

function META:GetWeight(name)
	return animations.GetWeight(self, name)
end

function META:SetState(name, arg)
	if self.state_args[name] == arg then return end

	self.state_args[name] = arg
	local names = {}

	for key in pairs(self.state_args) do
		names[#names + 1] = key
	end

	table.sort(names)

	for i, key in ipairs(names) do
		names[i] = key .. "=" .. self.state_args[key]
	end

	self.seen_states = table.concat(names, ";")
	self:SetStates(self.seen_states)
end

function META:Trigger(name, weight)
	local def = animations.Get(name)

	if def.Restart then
		for i = #self.anims, 1, -1 do
			if self.anims[i].def == def then table.remove(self.anims, i) end
		end
	end

	local inst = find_instance(self.anims, def)

	if inst then
		inst.weight = math.max(inst.weight, weight)
		inst.strength = math.max(inst.strength, weight)
	else
		inst = animations.NewInstance(name, weight)
		self.anims[#self.anims + 1] = inst

		if def.Init then def.Init(inst, self) end
	end
end

function META:EnableState(name, arg, weight)
	local inst = find_instance(self.anims, animations.Get(name))

	if not inst then
		inst = animations.NewInstance(name, weight or 0)
		self.anims[#self.anims + 1] = inst
	elseif inst.end_cycle then
		inst.cycle = inst.cycle % inst.def.Period
	end

	inst.on = true
	inst.arg = arg
end

-- a move that puts the feet somewhere is how it lands
local function get_land_give(anims)
	local stance = 0

	for i = 1, #anims do
		if anims[i].def.StanceKeys then
			stance = math.max(stance, anims[i].weight)
		end
	end

	return 1 - stance * LAND_STANCE
end

local function get_land_strength(speed)
	return math.clamp((speed - LAND_SOFT_SPEED) / (LAND_HARD_SPEED - LAND_SOFT_SPEED), 0, 1)
end

-- the character jumped off a wall it hit at position with that velocity
function META:Bounce(normal, position, velocity)
	self:SetBounceNormal(normal:Copy())
	self:SetBouncePosition(position:Copy())
	self:SetBounceVelocity(velocity:Copy())
	self:SetBounces(self.Bounces + 1)
end

-- what landing on the ground and jumping off it again looks like
function META:PlayBounce()
	local normal, velocity = self.BounceNormal, self.BounceVelocity
	local speed = -normal:Dot(velocity)
	local strength = get_land_strength(speed / character_scale.Get(self.Owner))

	if strength > 0 then
		self:Trigger("land", strength)
		local land = find_instance(self.anims, animations.Get("land"))
		land.time = 0
		land.strength = strength
	end

	self:Trigger("takeoff", 1)
	local air = find_instance(self.anims, animations.Get("air"))

	if air then air.time = 0 end

	self.fall_speed = 0
	impacts.FireBounce(self.Owner, self.BouncePosition, normal, speed, velocity)
end

function META:UpdateFooting(dt, movement)
	local health = self.Owner.health

	if self.swimming or self:GetSeatComponent() or health and health:IsDead() then
		footing_pose.Reset(self.footing)
		return
	end

	-- nothing looks for a footing outside of walking
	if movement and movement.mode ~= "walk" and self.Footing.y < 1 then
		self:SetFooting(UP:Copy())
	end

	footing_pose.Update(self.footing, self.grounded and UP or self.Footing, dt)
end

-- a limp body is drawn where its parts are and not turned on top of that
function META:IsLying()
	local ragdoll = self.Owner.ragdoll
	return ragdoll ~= nil and ragdoll.Limp and not ragdoll:IsHeld()
end

function META:UpdateTurn(dt)
	if self:IsLying() then
		turn_pose.Reset(self.turn)
		return
	end

	local health = self.Owner.health
	local transform = self.Owner.transform
	local _, rotation = transform:GetRenderPositionRotation()
	local forward = (rotation or transform:GetRotation()):GetForward()
	turn_pose.Update(
		self.turn,
		math.atan2(-forward.x, -forward.z),
		math.sqrt(self.forward_speed ^ 2 + self.right_speed ^ 2),
		self.steps_around and
			self.grounded and
			not self.airborne and
			not self.swimming and
			not self.footing.tilted and
			not self:GetSeatComponent()
			and
			not (
				health and
				health:IsDead()
			)
			and
			not self:IsCrouching()
			and
			next(self.state_args) == nil and
			not self:GetActiveAction()
			and
			not animations.PosesWeapon(self),
		aim_follow.IsEnabled(),
		dt
	)
end

function META:UpdateAirborne(velocity)
	if self.swimming then
		self.airborne = false
		self.fall_speed = 0
		return
	end

	if self.preview_motion and self.preview_motion.still then
		self.airborne = not self.grounded
		self.fall_speed = 0
		return
	end

	local air = not self.grounded and
		(
			self.airborne or
			math.abs(self.vertical_speed) > AIR_SPEED
		)

	if air and not self.airborne and self.vertical_speed > TAKEOFF_SPEED then
		self:Trigger("takeoff", 1)
	end

	if air then
		self.fall_speed = math.min(self.fall_speed, self.vertical_speed)
	elseif self.airborne then
		local strength = get_land_strength(-self.fall_speed)

		if strength > 0 then
			self:Trigger("land", strength * get_land_give(self.anims))

			if self.Owner.rigid_body then
				local speed = -self.fall_speed * character_scale.Get(self.Owner)
				impacts.FireGround(
					"land",
					self.Owner,
					self.Owner.transform:GetPosition(),
					speed,
					Vec3(velocity.x, -speed, velocity.z)
				)
			end
		end

		self.fall_speed = 0
	end

	self.airborne = air
end

function META:UpdateSkid(velocity, dt)
	local states = self.state_args
	local speed = math.sqrt(velocity.x * velocity.x + velocity.z * velocity.z)

	if
		not self.grounded or
		not (
			states.skid or
			states.slide
		)
		or
		speed < SKID_MIN_SPEED or
		not self.Owner.rigid_body
	then
		self.skid_distance = SKID_SPACING
		return
	end

	self.skid_distance = self.skid_distance + speed * dt

	if self.skid_distance < SKID_SPACING then return end

	self.skid_distance = 0
	local lead = SKID_LEAD * character_scale.Get(self.Owner) / speed
	local position = self.Owner.transform:GetPosition()
	impacts.FireGround(
		"skid",
		self.Owner,
		Vec3(position.x + velocity.x * lead, position.y, position.z + velocity.z * lead),
		speed,
		Vec3(velocity.x, 0, velocity.z)
	)
end

function META:ApplyView(rotation)
	local anims = self.anims

	for i = 1, #anims do
		local view = anims[i].def.View

		if view then view(anims[i], rotation) end
	end
end

function META:UpdateAnimations(dt)
	local anims = self.anims

	if self.Freezes ~= self.seen_freezes then
		self.seen_freezes = self.Freezes
		self.freeze = self.FreezeTime
		self.freeze_clock = self.FreezeClock
	end

	if self.freeze > 0 then
		self.freeze = math.max(self.freeze - dt, 0)

		if self.freeze_clock then dt = 0 end
	end

	local frozen = self.freeze > 0

	if self.refreshing then
		local animator = self.Owner.animator
		self.refresh_frames = self.refresh_frames + 1

		if
			(
				animator and
				animator.skin_version or
				0
			) ~= self.refresh_version or
			self.refresh_frames >= REFRESH_MAX_FRAMES
		then
			self.refreshing = false
		end
	end

	local hold = frozen and not self.refreshing

	if hold ~= self.render_held then self:SetRenderHeld(hold) end

	-- who was hit rattles in place while time stands still for them
	if hold and self.freeze_clock then
		local way = self.ActionDirection
		local reach = STOP_SHAKE * math.sin(self.freeze * STOP_SHAKE_RATE) * character_scale.Get(self.Owner)
		self.Owner.transform:ShiftFrozen(way.x * reach, 0, way.z * reach)
	end

	if self.States ~= self.seen_states then
		self.seen_states = self.States
		table.clear(self.state_args)

		for name, arg in self.States:gmatch("([^=;]+)=([^;]*)") do
			self.state_args[name] = arg
		end
	end

	if self.Rewinds ~= self.seen_rewinds then
		self.seen_rewinds = self.Rewinds
		self:StartRewind(self.RewindTime)
	end

	if self.Actions ~= self.seen_actions then
		self.seen_actions = self.Actions
		self.hit_damage = 0

		if not self:AdoptPredictedAction(self.Action) then
			self:StartAction(self.Action, self.ActionDuration, self.ActionPart, self.ActionStrength)
		end
	end

	if self.Bounces ~= self.seen_bounces then
		self.seen_bounces = self.Bounces
		self:PlayBounce()
	end

	for _, trigger in ipairs(animations.Triggers) do
		if self[trigger.Counter] ~= self[trigger.Seen] then
			self[trigger.Seen] = self[trigger.Counter]

			for _, def in ipairs(trigger.Defs) do
				self:Trigger(def.Name, 1)
			end
		end
	end

	for i = 1, #anims do
		local inst = anims[i]

		if inst.def.Kind == "state" then inst.on = false end
	end

	for name, arg in pairs(self.state_args) do
		self:EnableState(name, arg)
	end

	local seat = self:GetSeatComponent()
	local previous = self.seated_on

	if previous ~= seat then
		if previous and previous:IsValid() and previous.Occupant == self.Owner then
			previous.Occupant = NULL
		end

		self.seated_on = seat
	end

	if seat then
		seat.Occupant = self.Owner
		self:EnableState("seat", seat.Pose)
	end

	if self.hold_wanted then self:EnableState("hold") end

	if self.carry_wanted then self:EnableState("carry") end

	if self.Shots ~= self.seen_ready_shots then
		self.seen_ready_shots = self.Shots
		self.ready_time = READY_MIN + (
				math.sin(self.seed * 12.9898 + self.Shots * 78.233) * 43758.5453
			) % 1 * (
				READY_MAX - READY_MIN
			)
	end

	self.ready_time = math.max(self.ready_time - dt, 0)
	local holder = self.Owner.weapon_holder
	local right = holder and holder:GetPosedWeapon("right")
	local left = holder and holder:GetPosedWeapon("left")

	if right and not right.weapon:IsHolster() or left and not left.weapon:IsHolster() then
		self:EnableState("ready", nil, 1)
	elseif self.ready_time > 0 then
		self:EnableState("ready")
	end

	if self.airborne then self:EnableState("air") end

	local thrown = reel_pose.UpdateThrow(self, dt)

	if thrown and thrown > 0 then event.Call("ThrownLanded", self.Owner, thrown) end

	if reel_pose.IsThrown(self) then self:EnableState("thrown") end

	local crouch_weight = 0
	local forced_crouch = false
	local locomotion = true
	local legs = true
	local leg_block = 0
	local leaping = false
	local viewing = false
	local scrub = self.scrub
	local scrubbed

	if scrub then
		local def = animations.Get(scrub.name)

		for i = 1, #anims do
			if anims[i].def == def then scrubbed = anims[i] end
		end

		if not scrubbed then
			self:StartAction(scrub.name, scrub.duration)
			scrubbed = anims[#anims]
		end
	end

	for i = #anims, 1, -1 do
		local inst = anims[i]
		local def = inst.def
		local kind = def.Kind
		local rewind = inst.rewind

		if rewind then
			rewind.elapsed = rewind.elapsed + dt

			if def.FadeOnRewind then
				inst.time = inst.time + dt
			else
				inst.time = rewind.from * math.max(1 - rewind.elapsed / rewind.duration, 0)
			end
		else
			inst.time = inst.time + dt
		end

		if inst == scrubbed then
			inst.time = scrub.time
			inst.duration = scrub.duration
		end

		if inst.leaving then
			inst.leaving = inst.leaving + dt
			local left = math.max(1 - inst.leaving / def.Blend, 0)
			inst.weight = inst.leaving_from * left * left * (3 - 2 * left)

			if left == 0 then inst.dead = true end
		elseif kind == "action" then
			local held = self.LandHold and (def.Land or def.Channel)

			if held then inst.time = math.min(inst.time, held * inst.duration) end

			inst.phase = math.min(inst.time / inst.duration, 1)

			-- as many times as fit, each taking about that long
			if def.Repeat then
				inst.phase = inst.phase * math.max(math.round(inst.duration / def.Repeat), 1) % 1
			end

			if def.Exit then
				local fade = math.clamp((inst.duration - inst.time) / math.min(def.Exit, inst.duration * 0.5), 0, 1)

				if def.FadeIn then
					fade = math.min(fade, inst.time / math.min(def.FadeIn, inst.duration * 0.5))
				end

				if rewind and def.FadeOnRewind then
					fade = math.min(fade, math.max(1 - rewind.elapsed / rewind.duration, 0))
				end

				inst.weight = inst.strength * fade * fade * (3 - 2 * fade)
			end

			if inst.time >= inst.duration or rewind and rewind.elapsed >= rewind.duration then
				inst.dead = true
			end
		elseif kind == "impulse" then
			inst.weight = inst.weight - dt * def.Decay

			if inst.weight <= 0 then inst.dead = true end
		elseif inst.on then
			inst.end_cycle = nil
			inst.settled = false

			if def.Advance then inst.cycle = inst.cycle + def.Advance(inst, self, dt) end

			inst.raw = math.min(inst.raw + dt / def.Enter, 1)
		else
			if def.Period and not inst.settled then
				inst.end_cycle = inst.end_cycle or math.ceil(inst.cycle / def.Period) * def.Period
				inst.cycle = inst.cycle + def.Advance(inst, self, dt)

				if inst.cycle >= inst.end_cycle then
					inst.cycle = inst.end_cycle
					inst.settled = true

					if def.Settled then def.Settled(inst, self) end
				end
			else
				inst.settled = true
			end

			if inst.settled then
				inst.raw = math.max(inst.raw - dt / def.Exit, 0)

				if inst.raw == 0 then inst.dead = true end
			else
				inst.raw = math.min(inst.raw + dt / def.Enter, 1)
			end
		end

		if kind == "state" then
			inst.weight = inst.raw * inst.raw * (3 - 2 * inst.raw)
		end

		if inst.dead then
			table.remove(anims, i)
		else
			if def.Crouch then
				crouch_weight = math.max(crouch_weight, inst.weight)
				forced_crouch = forced_crouch or inst.weight > 0.5
			end

			-- a state that turned out to be what the character moves in (inst.moved) leaves both as they are
			if def.Locomotion == false and not inst.moved and inst.weight > 0.5 then
				locomotion = false
			end

			if def.Legs == false and not inst.moved and inst.weight > 0.001 then
				local block = def.LegBlock and def:LegBlock(inst.phase) or 1

				if block > 0.5 then legs = false end

				leg_block = math.max(leg_block, inst.weight * block)
			end

			if def.LegBlock then leaping = true end

			if def.View then viewing = true end
		end
	end

	self.crouch_weight = crouch_weight
	self.forced_crouch = forced_crouch
	self.locomotion = locomotion
	self.legs = legs
	self.leg_block = leg_block
	-- in the air in a move that flips
	self.leaping = leaping and self.airborne
	self.viewing = viewing
end

function META:RegisterShot()
	self:SetShots(self.Shots + 1)
end

-- a guard took a hit that came along the direction
function META:PlayGuardHit(direction, damage)
	self:PlayAction(
		"guard_hit",
		guard_pose.Duration,
		nil,
		direction,
		math.clamp(damage / GUARD_FULL_DAMAGE, GUARD_MIN_STRENGTH, 1)
	)
end

function META:OnTakeDamage(info)
	if info.Staggered or info.Status or info.Damage <= 0 then return end

	-- the guard has reacted already
	if info.Block then return end

	local ragdoll = self.Owner.ragdoll
	local part = ragdoll and ragdoll:FindPart(info.Part)
	local direction = info.Direction or
		info.Force and
		info.Force:GetLength() > 0.01 and
		info.Force or
		info.Normal and
		info.Normal * -1
	-- the pellets of a shot are one hit
	self.hit_damage = self.hit_damage + info.Damage
	self:PlayAction(
		info.Reel and "reel" or "flinch",
		info.Reel and reel_pose.Duration or FLINCH_DURATION,
		part and part.definition.Role == "head" and "head" or info.Part,
		direction,
		-- a swing of their own goes on through it
			info.Reel and
			info.Reel * (
				self.Owner.move_runner and
				self.Owner.move_runner:IsPlaying() and
				0.5 or
				1
			)
			or
			math.clamp(self.hit_damage / FLINCH_FULL_DAMAGE, FLINCH_MIN_STRENGTH, 1),
		direction and
			info.Position and
			hit_pose.GetTurn(
				info.Position,
				direction,
				self.Owner.transform:GetPosition(),
				character_scale.Get(self.Owner)
			)
	)
end

function META:ApplyRelayedCommands(commands)
	for _, cmd in ipairs(commands) do
		if cmd.number > (self.relay_number or 0) then
			self.relay_number = cmd.number
			self.relay_cmd = cmd
			self.relay_time = system.GetTime()
		end
	end
end

function META:UpdateSeed()
	local link = self.Owner.network

	if not link then return end

	local key = link:GetNetworkOwner()

	if key == "" then key = link:GetNetworkId() end

	if key == -1 or key == self.seed_key then return end

	self.seed_key = key
	self.seed = pose_variation.HashSeed(key)
	self.rate_scale = pose_variation.GetRateScale(self.seed)
end

function META:OnUpdate(dt)
	-- what it does goes on where it was after that
	if stage_pose.IsHeld(self.stage) then return end

	local owner = self.Owner
	local link = owner.network
	local movement = not (
			link and
			link.linked and
			not network.IsPredicting()
		) and
		owner.character_movement or
		nil
	local transform = owner.transform

	if movement then
		self:SetViewRotation(movement:GetCommand().view:Copy())
		self:SetAimRotation(movement:GetCommand().aim:Copy())
		self:SetCrouching(movement:IsCrouching())
		self:SetState("roll", movement:GetRollKind())
		self:SetState("skid", movement:IsSkidding() and "on" or nil)
		self:SetState("slide", movement:IsSliding() and "on" or nil)
		self:SetState("step", movement:IsStepping() and "on" or nil)
	end

	self:UpdateAnimations(dt)
	self:UpdateFooting(dt, movement)
	local anims = self.anims
	local footing = self.footing
	self:UpdateTurn(dt)
	local applied = footing.tilted or self.turn.offset ~= 0

	for i = 1, #anims do
		if anims[i].def.Body then applied = true end
	end

	if self:IsLying() then applied = false end

	if applied then
		local position, rotation = transform:GetRenderPositionRotation()

		if not position then
			position, rotation = transform:GetPosition(), transform:GetRotation()
		end

		body_position:Set(position.x, position.y, position.z)
		body_rotation:Set(rotation.x, rotation.y, rotation.z, rotation.w)

		for i = 1, #anims do
			local body = anims[i].def.Body

			if body then body(anims[i], self, body_position, body_rotation) end
		end

		if self.turn.offset ~= 0 then
			turn_rotation:Identity():RotateYaw(self.turn.offset)
			turned_body:SetMul(turn_rotation, body_rotation)
			body_rotation:Set(turned_body.x, turned_body.y, turned_body.z, turned_body.w)
		end

		if footing.tilted then
			footing_pose.ApplyBody(footing, self, body_position, body_rotation)
		end
	end

	if applied then
		transform:SetOverridePosition(body_position:Copy())
		transform:SetOverrideRotation(body_rotation:Copy())
		self.body_override = true
	elseif self.body_override then
		self.body_override = false
		transform:SetOverridePosition(nil)
		transform:SetOverrideRotation(nil)
	end

	local rotation = self:GetViewRotation()
	local aim = self:GetAimRotation()
	local relay = self.relay_cmd

	if owner.player_input then
		rotation = owner.player_input:GetRotation()
		aim = owner.player_input:GetAimRotation()
	elseif relay and system.GetTime() - self.relay_time < RELAY_FRESH then
		rotation = relay.view
		aim = relay.aim
		self:SetCrouching(usercmd.HasButton(relay, usercmd.BUTTON.CROUCH))
	end

	if self.viewing then
		rotation = rotation:Copy()
		self:ApplyView(rotation)
	end

	self.head_rotation = rotation
	self.aim_rotation = aim
	self.crouch_base = self.crouch_base + (
			(
				self:IsCrouching() and
				1 or
				0
			) - self.crouch_base
		) * math.min(dt * 12, 1)
	self.crouch_alpha = math.max(self.crouch_base, self.crouch_weight)
	local _, entity_rotation = transform:GetRenderPositionRotation()
	entity_rotation = entity_rotation or transform:GetRotation()
	local body_forward = entity_rotation:GetForward()
	local body_yaw = math.atan2(-body_forward.x, -body_forward.z)

	-- the legs walk the way they are turned
	if self.turn.offset ~= 0 then
		turn_rotation:Identity():RotateYaw(self.turn.offset)
		entity_rotation = turned_body:SetMul(turn_rotation, entity_rotation)
	end

	local body = owner.rigid_body
	local preview_motion = self.preview_motion
	local velocity = preview_motion and
		preview_motion.velocity or
		movement and
		body:GetVelocity()
		or
		transform:GetRenderVelocity()
	local scale = character_scale.Get(owner)
	self.forward_speed = velocity:Dot(entity_rotation:GetForward()) / scale
	self.right_speed = velocity:Dot(entity_rotation:GetRight()) / scale
	self.vertical_speed = velocity.y / scale
	self.air_forward, self.air_right, self.air_up = self.forward_speed, self.right_speed, self.vertical_speed

	if footing.tilted then
		local forward, right, up = footing_pose.GetSpeeds(footing, entity_rotation, velocity)
		self.air_forward, self.air_right, self.air_up = forward / scale, right / scale, up / scale
	end

	local seat = self:GetSeatComponent()
	self.grounded = seat ~= nil or
		preview_motion ~= nil and
		not preview_motion.airborne or
		preview_motion == nil and
		(
			movement and
			movement:GetGrounded() or
			body ~= nil and
			body:GetGrounded()
		)
	self.swimming = seat == nil and
		preview_motion == nil and
		movement ~= nil and
		movement:IsSwimming()

	-- a swimmer touching the bottom is not standing on it: no foot planting or ground lean
	if self.swimming then self.grounded = false end

	self:UpdateAirborne(velocity)
	self:UpdateSkid(velocity, dt)
	local dead = movement and movement.dead
	local speed = math.sqrt(self.forward_speed ^ 2 + self.right_speed ^ 2)

	if movement then
		self:SetDistance(
			(
					preview_motion and
					preview_motion.distance or
					movement:GetRenderDistance()
				) / scale
		)
		local last_velocity = self.last_velocity

		if last_velocity and dt > 0 then
			local forward = entity_rotation:GetForward()
			local right = entity_rotation:GetRight()
			local ax = (velocity.x - last_velocity.x) / dt
			local az = (velocity.z - last_velocity.z) / dt
			local limit = pose_variation.MaxAcceleration
			local follow = math.min(dt * pose_variation.AccelerationFollow, 1)
			self.acceleration_forward = self.acceleration_forward + (
					math.clamp(ax * forward.x + az * forward.z, -limit, limit) - self.acceleration_forward
				) * follow
			self.acceleration_right = self.acceleration_right + (
					math.clamp(ax * right.x + az * right.z, -limit, limit) - self.acceleration_right
				) * follow
			last_velocity:Set(velocity.x, velocity.y, velocity.z)
		elseif not last_velocity then
			self.last_velocity = Vec3(velocity.x, velocity.y, velocity.z)
		end

		local target_side, target_forward = 0, 0
		self.lean_speed = math.max(speed, self.lean_speed - pose_variation.LeanSpeedDecay * dt)

		if not dead and self.grounded and not seat and not (movement and movement.latch) then
			local max_lean = pose_variation.MaxLean
			local gain = math.clamp(self.lean_speed / pose_variation.SpeedLeanSpeed, 0, 1)
			target_side = math.clamp(
				max_lean * math.clamp(self.acceleration_right / pose_variation.LeanAcceleration, -1, 1) * pose_variation.LeanSideGain * gain,
				-max_lean,
				max_lean
			)
			target_forward = math.clamp(
				max_lean * math.clamp(self.acceleration_forward / pose_variation.LeanAcceleration, -1, 1) * pose_variation.LeanForwardGain * gain + pose_variation.SpeedLean * math.clamp(self.forward_speed / pose_variation.SpeedLeanSpeed, 0, 1.5),
				-pose_variation.MaxLeanBack,
				max_lean
			)
		end

		self:SetLeanSide(target_side)
		self:SetLeanForward(target_forward)
	end

	local lean_follow = math.min(dt * pose_variation.LeanFollow, 1)
	self.lean_side = self.lean_side + (self.LeanSide - self.lean_side) * lean_follow
	self.lean_forward = self.lean_forward + (self.LeanForward - self.lean_forward) * lean_follow
	self:UpdateSeed()
	local time = system.GetGameTime()
	local stillness = 1 - (
			1 - pose_variation.SwayWalkAmount
		) * math.clamp(speed / pose_variation.SwaySpeed, 0, 1)
	self.sway_pitch = pose_variation.Noise(self.seed, 1, time) * pose_variation.SwayPitch * stillness
	self.sway_yaw = pose_variation.Noise(self.seed, 2, time) * pose_variation.SwayYaw * stillness
	self.rate_variation = self.rate_scale * (
			1 + pose_variation.Noise(self.seed, 3, time) * pose_variation.RateDrift
		)

	if dead then
		self.dead_pitch = self.dead_pitch or self.pitch
		self.pitch = self.dead_pitch
	elseif seat then
		self.dead_pitch = nil
		seat:GetRenderFrame(seat_position, seat_rotation)
		seat_look:SetMul(seat_rotation:Conjugate(), rotation)
		local forward = seat_look:GetForward()
		self.pitch:Identity():RotateYaw(
			math.clamp(math.atan2(-forward.x, -forward.z), -SEAT_LOOK_YAW, SEAT_LOOK_YAW) + self.sway_yaw
		):RotatePitch(math.asin(math.clamp(forward.y, -1, 1)) + self.sway_pitch)
	elseif footing.tilted then
		self.dead_pitch = nil
		local pitch, yaw = footing_pose.GetLook(footing, entity_rotation, rotation)
		self.pitch:Identity():RotateYaw(yaw + self.sway_yaw):RotatePitch(pitch + self.sway_pitch)
	else
		self.dead_pitch = nil
		self.pitch:Identity()

		if self.turn.offset ~= 0 then self.pitch:RotateYaw(-self.turn.offset) end

		self.pitch:RotatePitch(math.asin(math.clamp(rotation:GetForward().y, -1, 1)) + self.sway_pitch):RotateYaw(self.sway_yaw)
	end

	if dead or seat then
		self.aim:CopyFrom(self.pitch)
	else
		head_conjugate:Set(-rotation.x, -rotation.y, -rotation.z, rotation.w)
		head_to_aim:SetMul(head_conjugate, aim)
		self.aim:SetMul(self.pitch, head_to_aim)
	end

	if dead then
		self.torso_aim:CopyFrom(self.pitch)
		self.hold_aim:CopyFrom(self.aim)
		return
	end

	local view_forward, aim_forward = rotation:GetForward(), aim:GetForward()
	local first_person = self:IsFirstPerson()
	aim_follow.Update(
		self.follow,
		self,
		body_yaw,
		math.asin(math.clamp(view_forward.y, -1, 1)),
		-- the body turns smoothly between ticks, the view of somebody else does not
			body_yaw + math.atan2(-aim_forward.x, -aim_forward.z) - math.atan2(-view_forward.x, -view_forward.z),
		math.asin(math.clamp(aim_forward.y, -1, 1)),
		not seat and not footing.tilted,
		dt
	)
	aim_follow.Apply(self.follow, "torso", self.pitch, self.torso_aim, first_person)
	aim_follow.Apply(self.follow, "gun", self.aim, self.hold_aim, first_person)
	aim_follow.Apply(self.follow, "head", self.pitch, self.pitch, first_person)
	weight_pose.Update(
		self.weight,
		self,
		body_yaw,
		math.asin(math.clamp(view_forward.y, -1, 1)),
		held_velocity:Set(velocity.x / scale, velocity.y / scale, velocity.z / scale),
		not seat and not footing.tilted,
		self:GetTimeScale() == 0 and 0 or dt
	)
	hit_pose.Update(self.hits, self, self:GetTimeScale() == 0 and 0 or dt)
	hit_pose.Apply(self.hits, "torso", self.torso_aim, first_person)
	hit_pose.Apply(self.hits, "gun", self.hold_aim, first_person)
	hit_pose.Apply(self.hits, "head", self.pitch, first_person)
end

return META:Register()
