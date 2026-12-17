local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local fishing = import("lua/fishing.lua")
local Entity = import("goluwa/entities/entity.lua")
local vfs = import("goluwa/filesystem/vfs.lua")
local FishingItem = import("lua/components/fishing_item.lua")
local shop = import("lua/fishing/shop.lua")
-- the merchant buys what is set down on the tarp beside his wares: every catch on it is paid to whoever caught it
local META = objects.CreateTemplate("fishing_merchant")
META:StartStorable()
-- the center of the selling tarp on the ground in the merchant's frame, and its half size
META:GetSet("SellPosition", Vec3(1.25, 0, -1))
META:GetSet("SellExtents", Vec3(0.55, 0, 0.55))
META:GetSet("Interval", 0.25)
-- the bait is laid out in rows on the other tarp, the first row nearest the merchant
META:GetSet("WaresPosition", Vec3(-0.45, 0.01, -0.55))
META:GetSet("WaresColumns", 5)
META:GetSet("WaresSpacing", Vec3(0.38, 0, -0.3))
META:EndStorable()

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.next_check = 0
	self:AddGlobalEvent("Update")
end

-- every side lays out the same wares from the bait prefabs, which are all registered by the time a merchant is made,
-- leaving out bait whose model is not mounted
function META:OnEntityConstructed()
	self.wares = {}

	for _, class in ipairs(shop.GetBaits()) do
		local model = fishing.GetInfo(class).Models[1]

		if vfs.IsFile(model) then self:AddWare(class, model) end
	end
end

function META:AddWare(class, model)
	local i = #self.wares + 1
	local column = (i - 1) % self.WaresColumns
	local row = math.floor((i - 1) / self.WaresColumns)
	local offset = Vec3(
		(column - (self.WaresColumns - 1) / 2) * self.WaresSpacing.x,
		0,
		row * self.WaresSpacing.z
	)
	self.wares[i] = Entity.New{
		Name = "ware_" .. class,
		Parent = self.Owner,
		Transient = true,
		transform = {
			Position = self.WaresPosition + offset,
			Rotation = QuatDeg3(0, i * 137 % 360, 0),
		},
		visual = {ModelPath = model},
		usable = {},
		fishing_ware = {Class = class},
	}
end

function META:GetSellPosition()
	local transform = self.Owner.transform
	return transform:GetPosition() + transform:GetRotation():VecMul(self.SellPosition)
end

function META:IsInSellArea(position)
	local transform = self.Owner.transform
	local local_position = transform:GetRotation():GetConjugated():VecMul(position - self:GetSellPosition())
	local extents = self.SellExtents
	return math.abs(local_position.x) < extents.x and
		math.abs(local_position.z) < extents.z and
		local_position.y > -0.5 and
		local_position.y < 3
end

-- what is for sale now: hooked catches, bait and things nobody caught stay where they are
function META:GetCatches()
	local out = {}

	for _, item in ipairs(FishingItem.FindInRadius(self:GetSellPosition(), 3, "fish")) do
		if item.Hook == "" and item:GetCatcher() and self:IsInSellArea(item:GetPosition()) then
			out[#out + 1] = item
		end
	end

	return out
end

function META:Buy(item)
	local value = fishing.GetValue(item)

	if value <= 0 then return end

	local player = item:GetCatcher()
	fishing.AddMoney(player, value)
	fishing.Event("Sold", player, item:GetClass(), value)
	sounds.EmitAt(item:GetPosition(), "ambient/levels/labs/coinslot1.wav", 70, 1)
	item.Owner:Remove()
end

function META:OnUpdate(dt)
	if not network.HasAuthority() then return end

	self.next_check = self.next_check - dt

	if self.next_check > 0 then return end

	self.next_check = self.Interval

	for _, item in ipairs(self:GetCatches()) do
		self:Buy(item)
	end
end

return META:Register()
