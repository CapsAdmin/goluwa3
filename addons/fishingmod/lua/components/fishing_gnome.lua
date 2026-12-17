local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
-- a garden gnome that bobs up and spins in the water and taunts now and then out of it.
-- A burn or one big hit kills it; it still goes for bait and fights the line as fish do
local META = objects.CreateTemplate("fishing_gnome")
META:StartStorable()
META:GetSet("BobAcceleration", 20)
META:GetSet("WanderAcceleration", 16)
META:GetSet("WaterDamping", 4)
META:GetSet("SpinSpeed", math.rad(360))
-- the chance to taunt, checked twice a second out of the water, and the least time between taunts
META:GetSet("TauntChance", 0.05)
META:GetSet("TauntDelay", 10)
META:GetSet("KillDamage", 50)
META:EndStorable()
local UP = Vec3(0, 1, 0)
local DEATH_SOUNDS = {
	"vo/heavy_paincrticialdeath01.wav",
	"vo/heavy_paincrticialdeath02.wav",
	"vo/heavy_paincrticialdeath03.wav",
	"vo/heavy_painsevere01.wav",
	"vo/heavy_painsevere02.wav",
	"vo/heavy_painsevere03.wav",
	"vo/heavy_painsharp01.wav",
	"vo/heavy_painsharp02.wav",
	"vo/heavy_painsharp04.wav",
}

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.taunt_time = 0
	self.next_think = 0
	self:AddGlobalEvent("Update")
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:Taunt()
	sounds.Emit(
		self.Owner,
		string.format("vo/taunts/heavy_taunts%02d.wav", math.random(19)),
		100,
		math.random(110, 120) / 100
	)
	self.taunt_time = system.GetElapsedTime() + self.TauntDelay
end

function META:OnUsed()
	if not self:GetItem():IsDead() and self.taunt_time <= system.GetElapsedTime() then
		self:Taunt()
	end

	return true
end

-- bobs while it idles; biting and fighting the line are the fish's own
function META:OnFishMove(body, dt)
	local item = self:GetItem()

	if item:GetHook() or self.Owner.fishing_fish.move ~= "Idle" then return end

	if item:IsInWater() then
		item:Accelerate(
			Vec3(
				math.randomf(-1, 1) * self.WanderAcceleration,
				self.BobAcceleration,
				math.randomf(-1, 1) * self.WanderAcceleration
			),
			dt
		)
		item:Damp(self.WaterDamping, dt)
		body:SetAngularVelocity(body:GetRotation():VecMul(UP) * self.SpinSpeed)
	end
end

function META:OnUpdate()
	local now = system.GetElapsedTime()
	local item = self:GetItem()

	if not network.HasAuthority() or item:IsDead() or now < self.next_think then
		return
	end

	self.next_think = now + 0.5

	if
		not item:IsInWater() and
		math.random() < self.TauntChance and
		self.taunt_time <= now
	then
		self:Taunt()
	end
end

function META:OnDeath()
	if network.HasAuthority() then
		sounds.Emit(
			self.Owner,
			DEATH_SOUNDS[math.random(#DEATH_SOUNDS)],
			100,
			math.random(110, 120) / 100
		)
	end
end

-- only a burn or a hit over KillDamage gets through; the fish dies of the first one that does
event.AddListener("ModifyDamage", "fishing_gnome", function(victim, info)
	local gnome = victim.fishing_gnome

	if
		gnome and
		info.Damage <= gnome.KillDamage and
		not table.has_value(info.Attributes, "fire")
	then
		info.Damage = 0
	end
end)

return META:Register()
