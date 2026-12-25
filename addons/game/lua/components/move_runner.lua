local objects = import("goluwa/objects/objects.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local movesets = import("lua/movesets.lua")
local actors = import("lua/actors.lua")
local camera_modes = import("lua/camera_modes.lua")
local META = objects.CreateTemplate("move_runner")
local CRASH_GRACE = 0.4
local CRASH_SPEED = 0.35
local CRASH_TICKS = 2
local RUN_LEAD = 1.1
local LAND_DIVE_SPEED = 16
local LAND_HOLD_MAX = 4
local RELEASE_WAIT = 0.1
local LOCK_PIN = 0.1
local REWIND_TIME = 0.2
local WALL_GRACE = 0.1
local WALL_MIN_SPEED = 2
local WALL_RATIO = 0.3
local WALL_TICKS = 3

local function owner_origin(owner)
	return owner.rigid_body:GetPosition():Copy()
end

function META:Initialize()
	self.frame = {}
	self.drive = Vec3()
	self.anchor = Vec3()
end

function META:IsPlaying()
	return self.move ~= nil
end

function META:Begin(move, duration, listener, authority, target)
	self.lock_escaped = nil
	local pose = self.Owner.character_pose
	self.move = move
	self.listener = listener
	self.time = 0
	self.duration = duration
	self.next_event = 1
	self.slow_ticks = 0
	self.land_time = 0
	self.land_drop = 0
	self.released = false
	self.wall_ticks = 0
	self.flinching = pose:IsPlaying("flinch")
	self.drive_speed = 0
	self.drive_x, self.drive_z = 0, 0
	self.driven_phase = 0
	self.rewind_time = nil
	self.rewind_origin = owner_origin(self.Owner)
	local frame = movesets.NewFrame(self.Owner, move, self.frame, target)
	self.anchor:CopyFrom(frame.point)
	local target_movement = frame.target and frame.target.character_movement
	local airborne = not self.Owner.character_movement:GetGrounded()
	-- only somebody else in the air, or having just hit, keeps a move that floats up
	self.vertical = move.Vertical and
		(
			not move.Floats or
			frame.target ~= nil and
			(
				self.Owner.character_movement:IsHanging() or
				target_movement ~= nil and
				not target_movement:GetGrounded()
			)
		)
	-- swinging at nothing in the air does not carry anybody forward
	self.falling = airborne and not frame.target and not self.vertical and #move.Locks == 0

	-- a free move leaves the turning and the walking to the player
	if not move.Free then pose:SetFocusOn(frame.target, frame.point) end

	if frame.target then camera_modes.AttackTarget(self.Owner, frame.target) end

	self.predicted_focus = pose.FocusPoint

	if authority then
		self.Owner:CallLocalEvent("OnMoveBegin", move)
		pose:PlayAction(move.Action, duration)
	else
		pose:PredictAction(move.Action, duration)
	end

	return frame
end

-- a move with a Channel stays there until this is called
function META:ReleaseChannel()
	self.released = true
end

-- whether it may still be held: it did not get past its Channel and nobody let go
function META:IsChanneling(move)
	return self.move == move and
		not self.released and
		not self.rewind_time and
		self.time <= move.Channel * self.duration
end

-- whether the move that plays holds somebody in place, or would if they did not guard
function META:IsHolding(victim)
	return self.move ~= nil and
		self.lock_escaped ~= true and
		movesets.IsLocking(self.move, math.min(self.time / self.duration, 1)) and
		movesets.GetVictim(self.Owner.character_pose) == victim
end

-- where a guard has to face. A move that holds may open from the side of its victim, but it was seen coming from
-- where it began
function META:GetGuardPosition()
	if self.move and #self.move.Locks > 0 and self.lock_escaped == nil then
		return self.rewind_origin
	end

	return actors.GetCenter(self.Owner)
end

function META:IsRewinding()
	return self.rewind_time ~= nil
end

function META:Rewind(authority, wall)
	if self.rewind_time or not self.move.Rewind then return end

	local owner = self.Owner
	local pose = owner.character_pose
	self.rewind_time = 0
	self.rewind_from = owner_origin(owner)

	if pose:IsLandHold() then pose:SetLandHold(false) end

	pose:RewindAction(REWIND_TIME)
	local pending

	if wall and authority then
		for i = self.next_event, #self.move.Events do
			if self.move.Events[i].Type == "hit" then
				pending = self.move.Events[i]

				break
			end
		end
	end

	self.listener:OnMoveCanceled(self.move, pending)
end

function META:Cancel()
	self.rewind_time = nil
	self.move = nil
	self.listener = nil
	local pose = self.Owner.character_pose

	if pose and pose:IsLandHold() then pose:SetLandHold(false) end
end

-- something else took hold of the body
function META:Interrupt()
	local listener = self.listener
	self:Cancel()

	if listener and listener:IsValid() then listener:OnMoveInterrupted() end
end

function META:GetStrikeForward()
	local owner = self.Owner
	local forward = movesets.GetFocus(self.frame) - actors.GetCenter(owner)
	forward.y = 0
	return forward:GetLength() > 1e-3 and
		forward:GetNormalized() or
		actors.GetForward(owner)
end

do
	local function drive(self, f, dt)
		local move, frame, owner = self.move, self.frame, self.Owner
		local jump = movesets.GetJump(move, self.driven_phase, f)
		self.driven_phase = f

		if jump and owner.character_movement.Blink then
			movesets.SampleMotion(move, jump, frame, self.anchor, self.drive)
			owner.character_movement:Blink(self.drive.x, self.drive.z)
			owner.character_pose:CountJump(jump)
		end

		local _, height = movesets.SampleMotion(move, f, frame, self.anchor, self.drive)
		local body = owner.rigid_body

		if self.vertical then
			self.drive.y = body:GetPosition().y + frame.start.y + height - self.land_drop - actors.GetCenter(owner).y
		else
			self.drive.y = body:GetPosition().y
		end

		if move.Speed then
			local position = body:GetOriginPosition()
			local dx, dz = self.drive.x - position.x, self.drive.z - position.z
			local length = math.sqrt(dx * dx + dz * dz)
			local lead = move.Speed * dt * RUN_LEAD

			if length > lead then
				self.drive.x = position.x + dx / length * lead
				self.drive.z = position.z + dz / length * lead
			end
		end

		local position = body:GetPosition()
		local dx, dz = self.drive.x - position.x, self.drive.z - position.z
		self.drive_speed = math.sqrt(dx * dx + dz * dz) / dt
		self.drive_x, self.drive_z = position.x, position.z
		owner.character_movement:Drive(self.drive, self.vertical)
	end

	-- the pose is of the last frame and the clock of the move is ahead of it. What is let go of in the middle of a fast
	-- swing flies off from there, so that waits until the swing is seen to be over
	local function is_shown(self, event)
		local release = movesets.GetEvent(self.move, "release")

		if not release or event.At < release.At then return true end

		if self.time - event.At * self.duration > RELEASE_WAIT then return true end

		local name, phase = self.Owner.character_pose:GetActiveAction()
		return name ~= self.move.Action or phase >= event.At
	end

	local function step(self, dt, authority, early_cancel)
		local move = self.move
		local owner = self.Owner
		local pose = owner.character_pose

		if not self.listener:IsValid() then
			self:Cancel()
			return "interrupted"
		end

		if pose:IsStunned() then
			self:Interrupt()
			return "interrupted"
		end

		local flinching = pose:IsPlaying("flinch")

		if flinching and not self.flinching then
			self:Interrupt()
			return "interrupted"
		end

		self.flinching = flinching

		if self.rewind_time then
			self.rewind_time = self.rewind_time + dt
			local t = math.min(self.rewind_time / REWIND_TIME, 1)
			local from, origin = self.rewind_from, self.rewind_origin
			local drive = self.drive
			drive.x = math.lerp(t, from.x, origin.x)
			drive.z = math.lerp(t, from.z, origin.z)
			drive.y = self.vertical and
				math.lerp(t, from.y, origin.y) or
				owner.rigid_body:GetPosition().y
			owner.character_movement:Drive(drive, self.vertical)

			if t >= 1 then
				self.move = nil
				self.rewind_time = nil
				return "canceled", move
			end

			return
		end

		self.time = self.time + dt
		local frame = self.frame

		if
			not authority and
			pose.FocusPoint ~= self.predicted_focus and
			pose.Action == move.Action
		then
			self.predicted_focus = pose.FocusPoint
			movesets.Anchor(frame, pose.FocusPoint:Copy())
			self.anchor:CopyFrom(frame.point)
		end

		if move.Rewind and not move.Crash and self.time > WALL_GRACE and not pose:IsFrozen() then
			local position = owner.rigid_body:GetPosition()
			local dx, dz = position.x - self.drive_x, position.z - self.drive_z
			local speed = math.sqrt(dx * dx + dz * dz) / dt
			-- what a hit held still has further to go than it can move in a tick
			local wanted = math.min(self.drive_speed, owner.character_movement.DRIVE_MAX_SPEED)
			local blocked = wanted > WALL_MIN_SPEED and speed < wanted * WALL_RATIO
			self.wall_ticks = blocked and self.wall_ticks + 1 or 0

			if self.wall_ticks >= WALL_TICKS then
				self:Rewind(authority, true)
				return
			end
		end

		local f = math.min(self.time / self.duration, 1)
		local landing = move.Land ~= nil and
			f >= move.Land and
			not owner.character_movement:GetGrounded()
			and
			self.land_time < LAND_HOLD_MAX

		if landing then
			self.land_time = self.land_time + dt
			self.land_drop = self.land_drop + LAND_DIVE_SPEED * dt
			self.time = move.Land * self.duration
			f = move.Land
		end

		local channeling = move.Channel ~= nil and f >= move.Channel and not self.released

		if channeling then
			self.time = move.Channel * self.duration
			f = move.Channel
		end

		if pose:IsLandHold() ~= (landing or channeling) then
			pose:SetLandHold(landing or channeling)
		end

		if authority and movesets.IsLocking(move, f) then
			local victim = movesets.GetVictim(pose)

			if victim and victim.character_movement then
				local movement = victim.character_movement

				-- a guard is not held before a hit got through it, which lowers it
				if
					self.lock_escaped ~= nil or
					not (
						victim.character_pose and
						victim.character_pose:IsBlocking()
					)
				then
					-- who dodges as it takes hold is not held for the rest of the move either
					if self.lock_escaped == nil then
						self.lock_escaped = movement:IsRolling() or
							movement:IsStepping() or
							victim.character_pose ~= nil and
							movesets.IsDodging(victim.character_pose)
					end

					if not self.lock_escaped then movement:Pin(LOCK_PIN) end
				end
			end
		end

		local target = frame.target

		if
			target and
			target:IsValid() and
			target.rigid_body and
			owner.character_movement.PassThrough and
			movesets.IsPassing(move, f)
		then
			owner.character_movement:PassThrough(target.rigid_body)
		end

		if move.Follow and target and target:IsValid() and actors.IsAlive(target) then
			local live = actors.GetCenter(target)
			local k = 1 - math.exp(-move.Follow * dt)
			local anchor = self.anchor
			anchor:Set(
				anchor.x + (live.x - anchor.x) * k,
				anchor.y + (live.y - anchor.y) * k,
				anchor.z + (live.z - anchor.z) * k
			)
		end

		if self.falling then
			-- what is meant to land takes the fall
			if move.Land then owner.character_movement:IgnoreImpacts() end
		elseif not move.Free then
			drive(self, f, dt)
		end

		local event = move.Events[self.next_event]

		while
			event and
			f >= event.At and
			not (
				landing and
				event.At >= move.Land
			)
			and
			is_shown(self, event)
		do
			if event.Until and f < event.Until then
				if authority and self.listener:OnMoveEvent(move, event, f) == "end" then
					self.move = nil
					return "finished", move
				end

				break
			end

			self.next_event = self.next_event + 1

			if authority and self.listener:OnMoveEvent(move, event, f) == "end" then
				self.move = nil
				return "finished", move
			end

			if self.rewind_time then return end

			event = move.Events[self.next_event]
		end

		if move.Speed then
			if frame.distance - move.Speed * self.time <= movesets.MinGap then
				self.move = nil
				return "finished", move
			end

			if move.Crash and self.time > CRASH_GRACE then
				local velocity = owner.rigid_body:GetVelocity()
				local speed = math.sqrt(velocity.x * velocity.x + velocity.z * velocity.z)
				self.slow_ticks = speed < move.Speed * CRASH_SPEED and self.slow_ticks + 1 or 0

				if self.slow_ticks >= CRASH_TICKS then
					self.move = nil
					return "blocked", move
				end
			end
		end

		if
			f >= (
				early_cancel and
				move.Cancel or
				1
			)
			and
			not event and
			not landing and
			not channeling
		then
			self.move = nil
			return "finished", move
		end
	end

	function META:Step(dt, authority, early_cancel)
		local state, move = step(self, dt, authority, early_cancel)
		local pose = self.Owner.character_pose

		if state and pose:IsLandHold() then pose:SetLandHold(false) end

		return state, move
	end
end

return META:Register()
