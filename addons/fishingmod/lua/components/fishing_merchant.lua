local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local fishing = import("lua/fishing.lua")
local FishingItem = import("lua/components/fishing_item.lua")
-- the merchant buys what is set down on the pallet in front of him: every catch on it is paid to whoever caught it
local META = objects.CreateTemplate("fishing_merchant")
META:StartStorable()
META:GetSet("PalletModel", "models/props_junk/wood_pallet001a.mdl")
-- the pallet's center in the merchant's frame, and the half size of its top face
META:GetSet("PalletPosition", Vec3(0, 0.08, -1.7))
META:GetSet("PalletExtents", Vec3(0.71, 0.07, 0.61))
META:GetSet("Interval", 0.25)
META:EndStorable()

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.next_check = 0
	self:AddGlobalEvent("Update")
end

function META:GetPalletPosition()
	local transform = self.Owner.transform
	return transform:GetPosition() + transform:GetRotation():VecMul(self.PalletPosition)
end

-- a body on a prefab node does not follow the node, so the pallet is an entity of its own beside the merchant
function META:OnEntityConstructed()
	if not network.HasAuthority() then return end

	self.pallet = Entity.New{
		Name = "merchant_pallet",
		Transient = true,
		transform = {
			Position = self:GetPalletPosition(),
			Rotation = self.Owner.transform:GetRotation():Copy(),
		},
		network = SERVER and {} or nil,
		visual = {ModelPath = self.PalletModel},
		rigid_body = {ShapeModelPath = self.PalletModel, MotionType = "static"},
	}
end

function META:IsOnPallet(position)
	local transform = self.Owner.transform
	local local_position = transform:GetRotation():GetConjugated():VecMul(position - self:GetPalletPosition())
	local extents = self.PalletExtents
	return math.abs(local_position.x) < extents.x and
		math.abs(local_position.z) < extents.z and
		local_position.y > 0 and
		local_position.y < 3
end

-- what is for sale on the pallet now: hooked catches, bait and things nobody caught stay where they are
function META:GetWares()
	local out = {}

	for _, item in ipairs(FishingItem.FindInRadius(self:GetPalletPosition(), 3, "fish")) do
		if item.Hook == "" and item:GetCatcher() and self:IsOnPallet(item:GetPosition()) then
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

	for _, item in ipairs(self:GetWares()) do
		self:Buy(item)
	end
end

function META:OnRemove()
	if self.pallet and self.pallet:IsValid() then self.pallet:Remove() end
end

return META:Register()
