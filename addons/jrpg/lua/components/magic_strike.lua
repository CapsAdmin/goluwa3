local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local area_damage = import("lua/jrpg/area_damage.lua")
local actors = import("lua/actors.lua")
local effects = import("lua/jrpg/effects.lua")
local magic_visuals = effects.Visual and import("lua/jrpg/magic_visuals.lua")
-- how far above the ground the one it stays around may be, for the mark to be on it
local DROP = 3
-- a place that is marked and hit a moment later, by what the elements call down on it. The mark is as large as the hit.
-- With an anchor it stays around the feet of someone, bursts outwards from them, and is over when they die
local META = objects.CreateTemplate("magic_strike")
META.Network = {
	Types = {"string", 1, "reliable"},
	Radius = {"number", 1, "reliable"},
	Delay = {"number", 1, "reliable"},
	Normal = {"vec3", 1, "reliable"},
	Anchor = {"entity", 1, "reliable"},
}
META:GetSet("Types", "generic")
META:GetSet("Radius", 2.5)
META:GetSet("Delay", 0.6)
META:GetSet("Normal", Vec3(0, 1, 0))
META:GetSet("Anchor", NULL)

function META:Initialize()
	self.time = 0
	self:AddGlobalEvent("Update")
end

-- info = {Position, Normal, Radius, Delay, Damage, Impulse, Knockback, Elements, Attacker, Weapon, Anchor}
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

	if info.Anchor then strike.magic_strike:SetAnchor(info.Anchor) end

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

	local show = info.Anchor and effects.Nova or effects.Strike
	show(info.Position, info.Normal, self.Types, info.Radius)
	area_damage.Deal(info)
	self.Owner:Remove()
end

-- false once there is nobody left that it is around
function META:FollowAnchor()
	local anchor = self.Anchor

	if anchor == NULL then return true end

	if not actors.IsAlive(anchor) then return false end

	local feet = anchor.transform:GetPosition()
	local position, normal = area_damage.FindGround(feet, DROP)
	position = position or feet:Copy()
	normal = normal or Vec3(0, 1, 0)
	self.Owner.transform:SetPosition(position)

	if self.info then self.info.Position, self.info.Normal = position, normal end

	if self.mark then self.mark:Move(position, normal) end

	return true
end

function META:OnUpdate(dt)
	self.time = self.time + dt

	if not self:FollowAnchor() then
		if network.HasAuthority() then self.Owner:Remove() end

		return
	end

	if magic_visuals then
		if not self.mark then
			self.mark = magic_visuals.NewMark(
				self:GetTypeList(),
				self.Owner.transform:GetPosition():Copy(),
				self.Normal,
				self.Radius,
				self.Delay,
				self.Anchor ~= NULL and 0.25 or nil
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
