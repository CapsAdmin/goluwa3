local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local physics = import("goluwa/physics.lua")
local SphereShape = import("goluwa/physics/shapes/sphere.lua")
local system = import("goluwa/system.lua")
local timer = import("goluwa/timer.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local poses = import("lua/birds/poses.lua")
local brain = import("lua/birds/brain.lua")
local species_list = import("lua/birds/species.lua")
local npc_motor = import("lua/npc_motor.lua")
local render = RENDER_3D and import("goluwa/render/render.lua")
local render3d = RENDER_3D and import("goluwa/render3d/render3d.lua")
local META = objects.CreateTemplate("bird")
META.Network = {
	Species = {"string", 0.5, "reliable"},
	Sex = {"string", 0.5, "reliable"},
	Age = {"number", 0.5, "reliable"},
	Seed = {"number", 0.5, "reliable"},
	Pose = {"string", 0.1, "reliable"},
	Call = {"string", 0.1, "reliable"},
	Yaw = {"number", 0.1, "sequenced"},
	Attention = {"entity", 0.1, "reliable"},
	Carried = {"entity", 0.1, "reliable"},
}
META:StartStorable()
META:GetSet("Species", "")
-- unset traits (an empty sex, a negative age) are rolled when the bird is made
META:GetSet("Sex", "")
META:GetSet("Age", -1)
META:GetSet("Seed", 0)
META:EndStorable()
META:GetSet("Pose", "stand")
META:GetSet("Call", "")
META:GetSet("Yaw", 0)
META:GetSet("Attention", NULL)
META:GetSet("Carried", NULL)
local UP = Vec3(0, 1, 0)
local CORPSE_TIME = 30
-- other birds and what they carry are in the held group, never ground
local GROUND_TRACE = {IgnoreRigidBodies = false, GroupMask = bit.bnot(usercmd.HELD_COLLISION_GROUP)}

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.pose_time = 0
	self.call_time = 0
	self.clock = math.random() * 100
	self:AddGlobalEvent("Update")
end

-- what kind of bird it is: its body, voice, diet and the numbers its brain goes by
function META:GetSpecies()
	local species = self.species

	if not species then
		species = assert(species_list[self.Species], "unknown bird species " .. self.Species)
		self.species = species
	end

	return species
end

-- traits every machine works out the same from the species, seed, sex and age
function META:GetTraits()
	if self.traits then return self.traits end

	local state = self.Seed % 2147483646 + 1

	local function r(a, b)
		state = state * 16807 % 2147483647
		return a + (b - a) * (state - 1) / 2147483646
	end

	self.traits = self:GetSpecies().Traits(self, r)
	return self.traits
end

function META:RollTraits()
	if self.Sex == "" then self.Sex = math.random() < 0.5 and "male" or "female" end

	if self.Age < 0 then self.Age = self:GetSpecies().RollAge() end

	if self.Seed == 0 then self.Seed = math.random(1, 2 ^ 30) end
end

function META:OnEntityConstructed()
	if not network.HasAuthority() then return end

	self:RollTraits()
	local species = self:GetSpecies()
	local traits = self:GetTraits()
	local size = traits.size
	self.Owner:AddComponent(
		"rigid_body",
		{
			Shape = SphereShape.New(species.Radius * size),
			MotionType = "dynamic",
			Mass = species.Mass * size ^ 3,
			AutomaticMass = false,
			LockRotation = true,
			Friction = 0.6,
			CanSleep = false,
			CollisionGroup = usercmd.HELD_COLLISION_GROUP,
			CollisionMask = bit.bnot(usercmd.HELD_COLLISION_GROUP),
		}
	)
	local ai = self.Owner.ai_controller
	ai.radius = species.Radius * size
	ai.reach = species.Radius * size
	ai.power = size
	brain.Init(self, ai)
end

function META:GetBody()
	local rigid_body = self.Owner.rigid_body
	return rigid_body and rigid_body:IsValid() and rigid_body or nil
end

function META:GetPosition()
	return self.Owner.transform:GetPosition()
end

function META:GetVelocity()
	local rigid_body = self:GetBody()
	return rigid_body and rigid_body:GetVelocity() or self.render_velocity or Vec3()
end

function META:SetPose(pose)
	if self.Pose == pose then return end

	self.Pose = pose
	self.pose_time = 0
end

function META:Face(x, z)
	local position = self:GetPosition()
	local dx, dz = x - position.x, z - position.z

	if dx * dx + dz * dz > 1e-4 then self.Yaw = math.atan2(-dx, -dz) end
end

-- calls replicate as "kind:variant:serial" so every client hears it and opens the bill with it
function META:Say(kind)
	local variant = math.random(self:GetSpecies().calls.GetVariants(kind))
	self.call_serial = ((self.call_serial or 0) + 1) % 1000
	self:SetCall(kind .. ":" .. variant .. ":" .. self.call_serial)
end

function META:SetCall(value)
	self.Call = value
	local kind, variant = value:match("^([%w_]+):(%d+):")

	if not kind then return end

	variant = tonumber(variant)
	local calls = self:GetSpecies().calls
	self.call_kind = kind
	self.call_notes = calls.GetNotes(kind, variant)
	self.call_time = 0

	if not CLIENT or not AUDIO then return end

	local key = calls.GetKey(kind, variant)

	if not calls.Ready[key] then return end

	local traits = self:GetTraits()
	sounds.Play(
		key,
		self:GetPosition(),
		sounds.SPLToVolume(calls.GetLevel(kind) + 4 * (traits.size - 1) - (traits.age < 1 and 4 or 0)),
		traits.voice
	)
end

function META:IsCalling()
	return self.call_notes ~= nil and
		self.call_time < self.call_notes.duration / self:GetTraits().voice
end

function META:PlayEffect(kind, level)
	if not CLIENT or not AUDIO then return end

	local calls = self.species.calls
	local key = calls.GetKey(kind, math.random(calls.GetVariants(kind)))

	if not calls.Ready[key] then return end

	sounds.Play(
		key,
		self:GetPosition(),
		sounds.SPLToVolume(level or calls.GetLevel(kind)),
		math.randomf(0.9, 1.1) / math.sqrt(self:GetTraits().size)
	)
end

function META:OnTakeDamage(info)
	if not network.HasAuthority() then return end

	self:Say("pain")
	brain.OnHurt(self, info)
end

function META:OnDeath()
	if not network.HasAuthority() then return end

	brain.Drop(self)
	self:Say("pain")
	self:SetPose("dead")
	local rigid_body = self:GetBody()

	if rigid_body then rigid_body:SetFriction(0.9) end

	timer.Delay(CORPSE_TIME, function()
		if self.Owner:IsValid() then self.Owner:Remove() end
	end)
end

function META:OnUpdate(dt)
	if dt <= 0 then return end

	self.pose_time = self.pose_time + dt
	self.call_time = self.call_time + dt
	self.clock = self.clock + dt

	if network.HasAuthority() then
		brain.Update(self, dt)
	else
		local position = self:GetPosition()

		if self.last_position then
			self.render_velocity = (position - self.last_position) / dt
		end

		self.last_position = position:Copy()
	end

	if RENDER_3D and render.IsInitialized() then self:Animate(dt) end
end

-- standing on something or sitting on water, and how far above either it is
local DOWN = Vec3(0, -1, 0)
local RING = {}

for i = 1, 6 do
	local angle = i / 6 * math.pi * 2
	RING[i] = {math.sin(angle), math.cos(angle)}
end

function META:IsOnGround()
	local now = system.GetElapsedTime()

	if (self.ground_checked or 0) > now then
		return self.on_ground, self.height_above
	end

	self.ground_checked = now + 0.15
	local radius = self.species.Radius * self:GetTraits().size
	local middle = self:GetPosition()
	local bottom = middle - Vec3(0, radius, 0)
	local agent = self.Owner.ai_controller
	local motor_rays = agent and agent.ground_rays

	-- the motor already knows it stands, on an edge too; its rays from the middle say how high
	if motor_rays and agent.on_ground then
		local hit = motor_rays[1].result
		self.height_above = hit and math.max(hit.distance - radius, 0) or 0
	else
		-- rays a frame or so old are close enough to pose by
		local rays = self.ground_rays

		if not rays then
			rays = {}

			for i = 1, 1 + #RING do
				rays[i] = {}
			end

			self.ground_rays = rays
		end

		-- from the middle, so a body sunk a little into the ground still finds it
		physics.QueueRayCast(rays[1], middle, DOWN, radius + 3, self.Owner, nil, GROUND_TRACE)
		local hit = rays[1].result
		self.height_above = hit and math.max(hit.distance - radius, 0) or 3

		-- resting on an edge with its middle over the drop, where no motor said so: something under its side holds it
		if not motor_rays and self.height_above > 0.06 then
			for i = 1, #RING do
				physics.QueueRayCast(
					rays[i + 1],
					middle + Vec3(RING[i][1] * radius * 0.7, 0, RING[i][2] * radius * 0.7),
					DOWN,
					radius + 0.08,
					self.Owner,
					nil,
					GROUND_TRACE
				)
				local side = rays[i + 1].result

				if side and side.distance < radius + 0.08 then
					self.height_above = math.min(self.height_above, math.max(side.distance - radius, 0))
				end
			end
		end
	end

	local level = npc_motor.GetWaterLevelAt(bottom.x, bottom.y, bottom.z)
	self.on_water = false

	if level and level > bottom.y - self.height_above then
		self.height_above = math.max(bottom.y - level, 0)
		self.on_water = true
	end

	self.on_ground = self.height_above < 0.06
	return self.on_ground, self.height_above
end

local function wrap(angle)
	return (angle + math.pi) % (2 * math.pi) - math.pi
end

function META:Animate(dt)
	if self.Age < 0 or self.Sex == "" or self.Species == "" then return end

	local species = self:GetSpecies()
	local body = species.body
	local traits = self:GetTraits()

	if not self.rig then
		self.rig = body.CreateRig(self.Owner, traits)
		self.pose_state = poses.New()
		self.yaw = self.Yaw
	end

	local camera = render3d.GetCamera()
	local position = self:GetPosition()

	if camera and camera:GetPosition():Distance(position) > 120 then return end

	local velocity = self:GetVelocity()
	local horizontal = math.sqrt(velocity.x * velocity.x + velocity.z * velocity.z)
	local ground, height_above = self:IsOnGround()
	local pose = self.Pose
	local target_yaw = self.Yaw

	if horizontal > 0.25 and pose ~= "mount" and pose ~= "dead" then
		target_yaw = math.atan2(-velocity.x, -velocity.z)
	end

	local previous = self.yaw
	self.yaw = previous + wrap(target_yaw - previous) * math.min(dt * 8, 1)
	local s = self.pose_input or {}
	self.pose_input = s
	s.pose = pose
	s.pose_time = self.pose_time
	s.side = traits.side
	s.seed = traits.seed
	s.clock = self.clock
	s.size = traits.size
	s.ground = ground
	s.water = self.on_water
	s.speed = horizontal
	s.vy = velocity.y
	s.height_above = height_above
	s.turn = wrap(self.yaw - previous) / dt
	s.calls = species.calls
	s.call_notes = self.call_notes and self:IsCalling() and self.call_notes or nil
	s.call_time = self.call_time * traits.voice
	s.look_yaw = nil
	local attention = self.Attention

	if attention:IsValid() and attention.transform then
		local target = attention.transform:GetPosition()
		local dx, dz = target.x - position.x, target.z - position.z

		if dx * dx + dz * dz > 0.01 then
			s.look_yaw = wrap(math.atan2(-dx, -dz) - self.yaw)
		end
	end

	local state = self.pose_state
	local params = poses.Update(state, s, dt)
	body.Pose(self.rig, params)
	local rig = self.rig.entity.transform
	local size = traits.size
	rig:SetPosition(Vec3(0, -species.Radius * size, 0))
	rig:SetRotation(self.Owner.transform:GetRotation():GetConjugated() * body.AxisAngle(self.yaw, 0, 1, 0))
	rig:SetScale(Vec3(size, size, size))

	if state.beat then
		state.beat = false
		self:PlayEffect("flap")
	end

	if state.stepped then
		state.stepped = false
		self:PlayEffect("step")
	end
end

-- where the bill tip is in the world, worked out from the facing when there is no rig to read it from
function META:GetBillTip()
	local position = self:GetPosition()
	local traits = self:GetTraits()
	local size = traits.size

	if self.rig then
		local body = self.species.body
		return position + Vec3(0, -self.species.Radius * size, 0) + body.AxisAngle(self.yaw, 0, 1, 0):VecMul(body.GetBillTip(self.rig) * size)
	end

	local yaw = self.Yaw
	return position + Vec3(-math.sin(yaw), 0, -math.cos(yaw)) * (
			0.2 * size
		) + Vec3(0, 0.03 * size, 0)
end

function META:OnRemove()
	if network.HasAuthority() then brain.Drop(self) end
end

return META:Register()
