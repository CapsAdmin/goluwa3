local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local sounds = import("lua/sounds.lua")
local bullets = import("lua/bullets.lua")
local fishing = import("lua/fishing.lua")
local FishingSeagull = import("lua/components/fishing_seagull.lua")
local UP = Vec3(0, 1, 0)
local FISH = {
	ClassName = "rowing_zombie",
	Type = "fish",
	Model = "models/props_canal/boat002b.mdl",
	Outfit = "rowing_zombie",
	-- the outfit has the boat too
	HideModel = true,
	Mass = 60,
	BuoyancyDensity = 300,
	DeadBuoyancyDensity = 300,
	Forward = Vec3(-1, 0, 0),
	KeepUpright = true,
	IdleVertical = 0,
	AngularDamping = 6.6,
	Rareness = 0.999,
	MaxSpawned = 5,
	TurretRange = fishing.Units(2000),
	FireRate = 10,
	BulletDamage = 3,
	-- meters of rowing per cycle of the row animation
	StrokeLength = 1.5,
	Description = "A zombie in a boat with a\nturret. It keeps the seagulls\naway.",
}

function FISH:FindSeagull()
	local position = self:GetPosition()
	local range = self:GetDefinition().TurretRange

	for _, seagull in ipairs(FishingSeagull.Instances or {}) do
		if seagull:IsValid() and seagull:GetPosition():Distance(position) < range then
			return seagull
		end
	end
end

function FISH:GetShootPosition()
	if RENDER_3D then
		local node = self:GetOutfitNode("shootpos")

		if node then return node.transform:GetWorldPosition() end
	end

	return self:GetPosition() + Vec3(0, 0.6, 0)
end

function FISH:PreMove(body, dt)
	if self.Dead then return end

	local seagull = self:Call("FindSeagull")
	self:SetValue("aim", seagull and seagull:GetPosition() or nil)
	local now = system.GetElapsedTime()

	if not seagull or (self.next_shot or 0) > now then return end

	local definition = self:GetDefinition()
	self.next_shot = now + 1 / definition.FireRate
	local origin = self:Call("GetShootPosition")
	bullets.Fire{
		Attacker = self.Owner,
		Origin = origin,
		Direction = (seagull:GetPosition() - origin):GetNormalized(),
		Spread = 0.05,
		Damage = definition.BulletDamage,
		Range = definition.TurretRange,
		Impulse = 1,
	}
	sounds.Emit(
		self.Owner,
		"npc/turret_floor/shoot" .. math.random(3) .. ".wav",
		120,
		math.randomf(0.7, 0.8)
	)
end

-- the zombie rows as fast as the boat moves, the turret (mounted upside down) follows what it shoots at
function FISH:Draw(dt)
	local rower = self:GetOutfitModel("classic")

	if rower then
		local clip = rower.animator:GetClip()
		local speed = self:GetVelocity():GetLength()
		self.stroke = ((self.stroke or 0) + speed * dt / self:GetDefinition().StrokeLength) % 1

		if clip then rower.animator:SetTime(self.stroke * clip.Duration) end
	end

	local turret = self:GetOutfitModel("ceiling turret")
	local aim = self:GetValue("aim")

	if turret and aim and not self.Dead then
		local position = turret.transform:GetWorldPosition()
		local parent = turret:GetParent().transform:GetWorldRotation()
		local direction = (aim - position):GetNormalized()
		turret.transform:SetRotation(parent:GetConjugated() * Quat():SetLookDirection(direction, -UP))
	end
end

return fishing.Register(FISH)
