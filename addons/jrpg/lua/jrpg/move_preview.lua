local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local actors = import("lua/actors.lua")
local grab = import("lua/grab.lua")
local movesets = import("lua/movesets.lua")
local move_preview = {}
local META = {}
META.__index = META
local motion = Vec3()
local before, after = Vec3(), Vec3()
local velocity = Vec3()
local SPAN = 0.01
local AIRBORNE_HEIGHT = 0.02

function move_preview.Start(grabber, victim, move)
	local frame = {}
	movesets.NewFrame(grabber, move, frame)
	frame.target = victim
	movesets.Anchor(frame, actors.GetCenter(victim):Copy())
	local direction = frame.point - frame.start
	local puppet = grab.Puppet(grabber)
	puppet.Rotation:Identity():RotateYaw(math.atan2(-direction.x, -direction.z))
	grabber.character_pose:SetFocusOn(nil, frame.point)
	return setmetatable(
		{
			Grabber = grabber,
			Victim = victim,
			Move = move,
			Frame = frame,
			Puppet = puppet,
			Ground = grabber.transform:GetPosition().y,
			Distance = 0,
			GrabberHome = grabber.transform:GetPosition():Copy(),
			VictimHome = victim.transform:GetPosition():Copy(),
			VictimRotation = victim.transform:GetRotation():Copy(),
		},
		META
	)
end

-- dt is the time since the last phase while it plays, without it the characters are held still at the phase
function META:SetPhase(f, dt)
	local move = self.Move
	local victim = self.Victim
	self.Grabber.character_pose:ScrubAction(move.Action, move.Duration, f)
	local _, height = movesets.SampleMotion(move, f, self.Frame, self.Frame.point, motion)
	height = move.Vertical and math.max(height, 0) or 0
	self.Puppet.Position:Set(motion.x, self.Ground + height, motion.z)
	local jump = movesets.GetJump(move, self.Phase or 0, f)

	if jump then
		local grabber = self.Grabber
		grabber.character_movement:JumpBy(self.Puppet.Position - grabber.rigid_body:GetOriginPosition())
		grabber.character_pose:CountJump(jump)
	end

	self.Phase = f
	local airborne = height > AIRBORNE_HEIGHT
	local pose = self.Grabber.character_pose
	velocity:Set(0, 0, 0)

	if dt or airborne then
		local from, to = math.max(f - SPAN, 0), math.min(f + SPAN, 1)
		-- a jump is no speed
		from = movesets.GetJump(move, from, f) or from

		if movesets.GetJump(move, f, to) then to = f end

		local _, from_height = movesets.SampleMotion(move, from, self.Frame, self.Frame.point, before)
		local _, to_height = movesets.SampleMotion(move, to, self.Frame, self.Frame.point, after)
		local seconds = (to - from) * move.Duration

		if seconds > 0 then
			velocity:Set(
				(after.x - before.x) / seconds,
				move.Vertical and
					(
						math.max(to_height, 0) - math.max(from_height, 0)
					) / seconds or
					0,
				(after.z - before.z) / seconds
			)
		end

		if dt and not airborne then
			self.Distance = self.Distance + math.sqrt(velocity.x * velocity.x + velocity.z * velocity.z) * dt
		end
	end

	pose:SetPreviewMotion(velocity, self.Distance, airborne, dt == nil)
	local latch = movesets.GetEvent(move, "latch")

	if not latch then return end

	if f < latch.At then
		self:Return()
		return
	end

	local release = movesets.GetEvent(move, "release")
	local held = grab.Get(victim)

	-- on the event itself it still hangs on, to be able to see and edit that moment
	if f > release.At and not self.KeepHeld then
		if self.Released then return end

		-- the physics has to have moved it to where it is held first
		if held and victim.character_movement.latched == held then
			self.Released = true
			grab.Release(victim, held:GetThrow(release, release.At, move.Duration))
			return
		end
	elseif self.Released then
		self:Return()
		held = nil
	end

	if held or grab.IsAwaitingBones(victim, move.CarryBones) then return end

	grab.Latch(
		self.Grabber,
		victim,
		{
			Def = move,
			Bones = grab.GetCarryBones(victim, move.CarryBones),
			Weapon = self.Grabber.weapon_holder:GetWeapon("right"),
			PhaseLimit = release.At,
		}
	)
end

-- from the attacker to the victim at the phase, along the ground
function META:GetDirection(f)
	local frame = self.Frame
	local latch = movesets.GetEvent(self.Move, "latch")
	movesets.SampleMotion(self.Move, f, frame, frame.point, before)
	local direction = self.VictimHome - before
	direction.y = 0

	if latch and f >= latch.At or direction:GetLength() < 0.1 then
		direction = frame.point - frame.start
		direction.y = 0
	end

	return direction:GetNormalized()
end

-- the victim stands where it was before it was picked up
function META:Return()
	local victim = self.Victim
	local movement = victim.character_movement

	if grab.IsHeld(victim) then
		grab.Detach(victim)
	elseif self.Released then
		-- it may still fly, lie or be on its way up
		movement:Reset(movement.Mode)
		local anims = victim.character_pose.anims

		for i = #anims, 1, -1 do
			if anims[i].def.Name == "getup" then table.remove(anims, i) end
		end
	else
		return
	end

	self.Released = false

	if victim.ragdoll then victim.ragdoll:SkipGetup() end

	victim.transform:SetRotation(self.VictimRotation:Copy())
	movement:TeleportTo(self.VictimHome)
end

function META:Stop()
	self:Return()
	grab.Unpuppet(self.Grabber)
	self.Grabber.character_movement:TeleportTo(self.GrabberHome)
	self.Grabber.character_pose:EndScrub()
end

return move_preview
