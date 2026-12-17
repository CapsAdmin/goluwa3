local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local sounds = import("lua/sounds.lua")
local actors = import("lua/actors.lua")
local damage = import("lua/damage.lua")
local fishing = import("lua/fishing.lua")
local effects = import("lua/fishing/effects.lua")
-- shocks everything it touches once a second; hunting angry babies is its npc's (kind "aqua_mine")
local META = objects.CreateTemplate("fishing_aqua_mine")
META:StartStorable()
META:GetSet("ShockRadius", fishing.Units(16))
META:EndStorable()

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.next_shock = 0
	self:AddGlobalEvent("Update")
end

function META:GetItem()
	return self.Owner.fishing_item
end

-- touching an angry baby is all it does to one: the shock does the rest
function META:OnNPCEat()
	return false
end

function META:OnUpdate()
	local item = self:GetItem()
	local now = system.GetElapsedTime()

	if not network.HasAuthority() or item:IsDead() or self.next_shock > now then
		return
	end

	self.next_shock = now + 1
	local origin = item:GetPosition()

	for _, entity in ipairs(actors.Find(origin, self.ShockRadius * item.Size + 0.5, self.Owner)) do
		local other = entity.fishing_item

		if not (other and other:GetClass() == item:GetClass()) then
			local center = actors.GetCenter(entity)
			local direction = (center - origin):GetNormalized()
			damage.Deal(
				entity,
				{
					Damage = math.random(8, 13),
					Type = "shock",
					Attacker = self.Owner,
					Inflictor = self.Owner,
					Position = center,
					Normal = -direction,
					Force = direction * 2,
				}
			)
			sounds.Emit(
				entity,
				"ambient/energy/spark" .. math.random(1, 6) .. ".wav",
				100,
				math.randomf(0.9, 1.1) / item.Size
			)
			effects.Sparks(center, -direction)
		end
	end
end

function META:OnDeath()
	if network.HasAuthority() then
		sounds.Emit(
			self.Owner,
			"buttons/combine_button5.wav",
			120,
			math.randomf(0.9, 1.1) / self:GetItem().Size
		)
	end
end

return META:Register()
