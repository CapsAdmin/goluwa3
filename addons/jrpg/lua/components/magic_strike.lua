local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local area_damage = import("lua/jrpg/area_damage.lua")
local effects = import("lua/jrpg/effects.lua")
local magic_visuals = effects.Visual and import("lua/jrpg/magic_visuals.lua")
-- a place that is marked and hit a moment later, by what the elements call down on it. The mark is as large as the hit
local META = objects.CreateTemplate("magic_strike")
META.Network = {
	Types = {"string", 1, "reliable"},
	Radius = {"number", 1, "reliable"},
	Delay = {"number", 1, "reliable"},
	Normal = {"vec3", 1, "reliable"},
}
META:GetSet("Types", "generic")
META:GetSet("Radius", 2.5)
META:GetSet("Delay", 0.6)
META:GetSet("Normal", Vec3(0, 1, 0))

function META:Initialize()
	self.time = 0
	self:AddGlobalEvent("Update")
end

-- info = {Position, Normal, Radius, Delay, Damage, Impulse, Elements, Attacker, Weapon}
function META.Cast(info)
	local strike = Entity.New{
		Name = "magic_strike",
		transform = {Position = info.Position},
		magic_strike = {
			Types = table.concat(info.Elements, ","),
			Radius = info.Radius,
			Delay = info.Delay,
			Normal = info.Normal,
		},
		network = SERVER and {} or nil,
	}
	strike.magic_strike.info = info
	return strike
end

function META:GetTypeList()
	return self.Types:split(",")
end

function META:Land()
	local info = self.info
	info.Inflictor = self.Owner

	if info.Attacker and not info.Attacker:IsValid() then info.Attacker = nil end

	if info.Weapon and not info.Weapon:IsValid() then info.Weapon = nil end

	effects.Strike(info.Position, info.Normal, self.Types, info.Radius)
	area_damage.Deal(info)
	self.Owner:Remove()
end

function META:OnUpdate(dt)
	self.time = self.time + dt

	if magic_visuals then
		if not self.mark then
			self.mark = magic_visuals.NewMark(
				self:GetTypeList(),
				self.Owner.transform:GetPosition():Copy(),
				self.Normal,
				self.Radius,
				self.Delay
			)
		end

		self.mark:Update(dt)
	end

	if self.info and network.HasAuthority() and self.time >= self.Delay then
		self:Land()
	end
end

function META:OnRemove()
	if self.mark then self.mark:Remove() end
end

return META:Register()
