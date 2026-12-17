local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local fishing = import("lua/fishing.lua")
local shop = import("lua/fishing/shop.lua")
-- a bait laid out on the merchant's tarp: using it buys one into the inventory. Its model is shrunk or grown to Fit
-- meters across and set down on the tarp once it has loaded, since bait models range from a plug to a gravestone
local META = objects.CreateTemplate("fishing_ware")
META:StartStorable()
META:GetSet("Class", "")
META:GetSet("Fit", 0.25)
META:EndStorable()

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.next_prompt = 0
	self:AddGlobalEvent("Update")
end

function META:GetPrompt()
	local info = fishing.GetInfo(self.Class)
	local prompt = string.format("buy %s $%d", info.Label, shop.GetPrice(self.Class))
	local level = shop.GetLevel(self.Class)

	if level > 0 then prompt = prompt .. string.format(" (level %d)", level) end

	return prompt
end

function META:FitModel()
	local visual = self.Owner.visual

	if not visual or visual.Loading or visual.ModelPath == "" then return end

	local box = visual:GetAABB()

	if box.min_x > box.max_x then return end

	local size = math.max(box.max_x - box.min_x, box.max_y - box.min_y, box.max_z - box.min_z)

	if size <= 0 then return end

	self.fitted = true
	local transform = self.Owner.transform
	local scale = self.Fit / size
	local position = transform:GetPosition()
	transform:SetScale(Vec3(scale, scale, scale))
	transform:SetPosition(Vec3(position.x, position.y - box.min_y * scale, position.z))
end

function META:OnUpdate(dt)
	if not self.fitted then self:FitModel() end

	self.next_prompt = self.next_prompt - dt

	if self.next_prompt > 0 or not self.Owner.usable then return end

	self.next_prompt = 1
	self.Owner.usable:SetPrompt(self:GetPrompt())
end

function META:OnUsed(user)
	if not network.HasAuthority() then return true end

	if shop.Buy(user, self.Class) then
		sounds.Emit(self.Owner, "ambient/levels/labs/coinslot1.wav", 70, 1.2)
	else
		sounds.Emit(self.Owner, "buttons/button10.wav", 60, 1)
	end

	return true
end

return META:Register()
