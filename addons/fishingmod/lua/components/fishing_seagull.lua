local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local physics = import("goluwa/physics.lua")
local constraints = import("goluwa/physics/constraints.lua")
local SphereShape = import("goluwa/physics/shapes/sphere.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local sounds = import("lua/sounds.lua")
local damage = import("lua/damage.lua")
local actors = import("lua/actors.lua")
local fishing = import("lua/fishing.lua")
local effects = import("lua/fishing/effects.lua")
local FishingItem = import("lua/components/fishing_item.lua")
local META = objects.CreateTemplate("fishing_seagull")
META.Network = {
	Size = {"number", 0.5, "reliable"},
}
META:StartStorable()
META:GetSet("Size", 1)
META:EndStorable()
META.Radius = fishing.Units(5)
META.Mass = 2
META.SeeRange = fishing.Units(5000)
META.FlockRange = fishing.Units(300)
META.ShyRange = fishing.Units(200)
META.PeckRange = fishing.Units(30)
META.GrabRange = fishing.Units(50)
-- the heaviest catch it goes for, per size
META.CarryMass = 15
-- how high over where it grabbed a catch it climbs before circling with it
META.CarryHeight = 8
META.Animations = {Fly = "Fly", Run = "Run", Walk = "Walk", Idle = "Idle01"}
META.Sounds = {
	Pain = {
		"ambient/creatures/seagull_pain1.wav",
		"ambient/creatures/seagull_pain2.wav",
		"ambient/creatures/seagull_pain3.wav",
	},
	Idle = {
		"ambient/creatures/seagull_idle1.wav",
		"ambient/creatures/seagull_idle2.wav",
		"ambient/creatures/seagull_idle3.wav",
	},
	Impact = {
		"physics/body/body_medium_impact_soft1.wav",
		"physics/body/body_medium_impact_soft2.wav",
		"physics/body/body_medium_impact_soft3.wav",
		"physics/body/body_medium_impact_soft4.wav",
		"physics/body/body_medium_impact_soft5.wav",
		"physics/body/body_medium_impact_soft6.wav",
		"physics/body/body_medium_impact_soft7.wav",
	},
}
local UP = Vec3(0, 1, 0)
local GROUND_TRACE = {IgnoreRigidBodies = false}

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.direction = Vec3()
	self.next_think = 0
	self.next_idle = 0
	self.cycle = 0
	self.noise = 0
	self.rand = math.random()
	self:AddGlobalEvent("Update")
	self:AddGlobalEvent("PhysicsUpdate")
end

function META:OnEntityConstructed()
	if network.HasAuthority() then
		self.Owner:AddComponent(
			"rigid_body",
			{
				Shape = SphereShape.New(self.Radius * self.Size),
				MotionType = "dynamic",
				Mass = self.Mass * self.Size,
				AutomaticMass = false,
				LockRotation = true,
				Friction = 0.3,
				CanSleep = false,
				CollisionGroup = usercmd.HELD_COLLISION_GROUP,
				CollisionMask = bit.bnot(usercmd.HELD_COLLISION_GROUP),
			}
		)
	end

	-- the body is a sphere around the bird, the model stands at its bottom
	self.model = self.Owner.prefab:GetNode("model")
	self.model.transform:SetPosition(Vec3(0, -self.Radius * self.Size, 0))
	self.model.transform:SetScale(Vec3(1, 1, 1) * self.Size)
end

function META:GetBody()
	local body = self.Owner.rigid_body
	return body and body:IsValid() and body or nil
end

function META:GetPosition()
	return self.Owner.transform:GetPosition()
end

function META:GetVelocity()
	local body = self:GetBody()
	return body and body:GetVelocity() or self.render_velocity or Vec3()
end

function META:PlaySound(kind)
	local size = self.Size
	sounds.Emit(
		self.Owner,
		self.Sounds[kind][math.random(#self.Sounds[kind])],
		math.clamp(math.randomf(40, 60) * size, 1, 160),
		math.clamp(math.randomf(0.9, 1.1) / size, 0.25, 2.55)
	)
end

function META:IsOnGround()
	local now = system.GetElapsedTime()

	if (self.ground_checked or 0) > now then return self.on_ground end

	self.ground_checked = now + 0.1
	local bottom = self:GetPosition() - Vec3(0, self.Radius * self.Size, 0)
	local held = self:IsHolding() and self.holding.Owner
	self.on_ground = physics.RayCast(
			bottom + UP * 0.02,
			Vec3(0, -1, 0),
			fishing.Units(10),
			self.Owner,
			held and function(entity)
				return entity ~= held
			end,
			GROUND_TRACE
		) ~= nil
	return self.on_ground
end

function META:IsHolding()
	return self.holding ~= nil and self.holding:IsValid()
end

local function get_seagulls()
	return META.Instances or {}
end

-- decides where to fly a few times a second: back to the flock, away from players (or at them, when big),
-- around the flock with a catch, or at the nearest bait or fish nobody else is after
function META:Think()
	local position = self:GetPosition()
	local center = Vec3()
	local count = 0

	for _, seagull in ipairs(get_seagulls()) do
		if seagull:IsValid() and not seagull:IsHolding() and not seagull.target then
			center = center + seagull:GetPosition()
			count = count + 1
		end
	end

	local flock = count > 0 and center / count or nil
	local now = system.GetElapsedTime()

	if flock and position:Distance(flock) > self.FlockRange then
		self.direction = (flock - position):GetNormalized()
	elseif self.next_idle < now then
		self.direction = Vec3(math.randomf(-1, 1), 0, math.randomf(-1, 1)) * 0.5
		self.next_idle = now + math.random() * 3
	end

	local players_center = Vec3()
	local players = 0

	for _, player in ipairs(fishing.GetPlayers()) do
		local player_position = player.transform:GetPosition()

		if actors.IsAlive(player) and player_position:Distance(position) < self.ShyRange then
			players_center = players_center + player_position
			players = players + 1

			if self.Size > 3 and player_position:Distance(position) < self.PeckRange + 0.5 then
				damage.Deal(
					player,
					{
						Damage = math.random(8, 13),
						Type = "club",
						Attacker = self.Owner,
						Inflictor = self.Owner,
						Position = player_position,
						Force = (player_position - position):GetNormalized() * 2,
					}
				)
				self:PlaySound("Pain")
				self:PlaySound("Impact")
			end
		end
	end

	if players > 0 then
		local away = (position - players_center / players):GetNormalized()
		self.direction = self.Size > 3 and -away or away
		return
	end

	if self:IsHolding() then
		local t = now + self.rand * 100
		local wobble = Vec3(math.sin(t), self.rand > 0.5 and math.sin(t) or math.cos(t), math.cos(t))
		local away = flock and
			(
				flock - position
			):GetNormalized() or
			Vec3(math.cos(self.rand * math.pi * 2), 0, math.sin(self.rand * math.pi * 2))
		self.direction = (away + Vec3(wobble.x, wobble.y * 0.2, wobble.z)):GetNormalized()
		return
	end

	local target = self.target

	if target and not (target:IsValid() and target.seagull == self) then
		target = nil
	end

	if not target then
		for _, kind in ipairs{"bait", "fish"} do
			for _, component in ipairs(list.shuffle(FishingItem.FindInRadius(position, self.SeeRange, kind))) do
				local claim = component.seagull
				local body = component:GetBody()

				if
					(
						not claim or
						claim == self or
						not claim:IsValid()
					)
					and
					body and
					body:GetMass() <= self.CarryMass * self.Size
				then
					target = component
					component.seagull = self

					break
				end
			end

			if target then break end
		end
	end

	self.target = target

	if not target then return end

	local offset = target:GetPosition() - position
	self.direction = offset:GetNormalized()

	if offset:GetLength() < self.GrabRange + self.Radius * self.Size then
		self:Grab(target)
	end
end

-- carries off a bait or fish, off the hook it was on
function META:Grab(component)
	if component.Hook ~= "" then component:Detach() end

	local body = component:GetBody()

	if not body then return end

	body:Teleport(self:GetPosition() - Vec3(0, self.Radius * self.Size, 0), body:GetRotation())
	self.weld = constraints.Weld(self:GetBody(), body, self:GetPosition())
	component.seagull = self

	if component:GetKind() == "fish" then component:Kill() end

	self.holding = component
	self.grabbed_at = self:GetPosition().y
	self.target = nil
end

function META:Drop()
	if self.weld then
		self.weld:Remove()
		self.weld = nil
	end

	if self.holding then self.holding.seagull = nil end

	self.holding = nil
end

function META:OnPhysicsUpdate(dt)
	if not network.HasAuthority() then return end

	local body = self:GetBody()

	if not body then return end

	local size = self.Size
	local held = self:IsHolding() and self.holding:GetBody()
	local acceleration
	local damping

	-- with a catch it takes off from the ground instead of walking
	if self:IsOnGround() and not held then
		acceleration = self.direction * (25 * size)
		damping = body:GetVelocity():GetLength() < 0.1 * size and 46 or 13
	else
		local jitter = Vec3(math.randomf(-1, 1), math.randomf(-1, 1), math.randomf(-1, 1))
		acceleration = (self.direction * size + jitter) * 8.4
		damping = 0.66
	end

	if self.target then
		acceleration = acceleration + Vec3(0, 12, 0)
	elseif held then
		-- held up whatever it weighs, settling high enough over where it grabbed it
		local below = self.grabbed_at + self.CarryHeight - self:GetPosition().y
		local lift = 1 + math.clamp(below * 0.1, -0.25, 0.25) - body:GetVelocity().y * 0.05
		acceleration = acceleration - body:GetPhysics().Gravity * lift
	end

	if fishing.GetWaterDepth(self:GetPosition()) then
		acceleration = acceleration + Vec3(0, 15, 0)
	end

	-- what it carries is steered with it
	local mass = body:GetMass()

	if held then mass = mass + held:GetMass() end

	body:ApplyImpulse(
		acceleration * (
				mass * dt
			) - body:GetVelocity() * (
				mass * math.min(damping * dt, 1)
			)
	)
end

function META:OnTakeDamage(info)
	if not network.HasAuthority() then return end

	self:PlaySound("Pain")
	-- big seagulls take less from the same hit
	local health = self.Owner.health
	health:SetHealth(health:GetHealth() + info.Damage * (1 - 1 / self.Size))
end

function META:OnDeath()
	if not network.HasAuthority() then return end

	for _ = 1, 4 do
		self:PlaySound("Pain")
		self:PlaySound("Impact")
	end

	effects.Blood(self:GetPosition(), math.ceil(4 * self.Size))
	self.Owner:Remove()
end

function META:OnUpdate(dt)
	local now = system.GetElapsedTime()

	if network.HasAuthority() then
		if now >= self.next_think then
			self.next_think = now + 0.25
			self:Think()
		end
	elseif dt > 0 then
		local position = self:GetPosition()

		if self.last_position then
			self.render_velocity = (position - self.last_position) / dt
		end

		self.last_position = position:Copy()
	end

	if RENDER_3D then self:Animate(dt) end
end

-- picks the clip from what the body does and moves it at the speed the bird moves
function META:Animate(dt)
	local animator = self.model.animator
	local clip = animator:GetClip()
	local size = self.Size
	local velocity = self:GetVelocity()
	local speed = velocity:GetLength() / size
	local rate
	local sequence

	if self:IsOnGround() then
		if speed < fishing.Units(3) / size then
			sequence = self.Animations.Idle
			rate = 0.3 + self.noise
			self.noise = self.noise + (math.randomf(-1, 1) - self.noise) * dt
		else
			sequence = speed > fishing.Units(50) / size and self.Animations.Run or self.Animations.Walk
			rate = speed / (fishing.Units(15) / size)
			self:StepSounds()
		end
	else
		sequence = self.Animations.Fly
		-- flaps while climbing, glides with the wings held while falling
		rate = velocity.y > 0 and speed / fishing.Units(15) / 20 or 0

		if rate == 0 then self.cycle = 0.2 end
	end

	if animator.Sequence ~= sequence then animator:SetSequence(sequence) end

	self.cycle = (self.cycle + rate * dt) % 1

	if clip then animator:SetTime(self.cycle * clip.Duration) end

	local flat = Vec3(velocity.x, 0, velocity.z)
	local direction = self:IsOnGround() and flat or velocity

	-- the body does not turn, so the model is turned within whatever rotation it was spawned with
	if direction:GetLength() > 0.1 then
		local look = Quat():SetLookDirection(direction:GetNormalized(), UP)
		self.model.transform:SetRotation(self.Owner.transform:GetRotation():GetConjugated() * look)
	end

	if math.random() < dt * 0.0066 then
		sounds.Play(
			"ambient/levels/coast/seagulls_ambient" .. math.random(5) .. ".wav",
			self:GetPosition(),
			sounds.SPLToVolume(120),
			math.clamp(2 / size, 0.3, 2) + math.randomf(-0.1, 0.1)
		)
	end
end

function META:StepSounds()
	local stepped = self.cycle % 0.5 < 0.3

	if stepped and not self.stepped then
		local size = self.Size
		sounds.Play(
			"npc/fast_zombie/foot2.wav",
			self:GetPosition(),
			sounds.SPLToVolume(math.clamp(10 * size, 70, 160) + math.randomf(-5, 5)),
			math.clamp(3 / size, 0.4, 2) + math.randomf(-0.1, 0.1)
		)
	end

	self.stepped = stepped
end

function META:OnRemove()
	if network.HasAuthority() then self:Drop() end
end

return META:Register()
