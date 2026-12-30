local objects = import("goluwa/objects/objects.lua")
local Visibility = objects.CreateTemplate("visibility")
Visibility:StartStorable()
Visibility:GetSet("Visible", true)
Visibility:EndStorable()
-- why entities are hidden from outside of them, by who does it: {reason, is_alone}. It is not in a component, so nothing of it is saved or sent
local outside = table.weak("k")

-- whether an entity hides itself with all that is under it, and whether only itself
local function get_own(entity)
	local component = entity.visibility
	local hidden, alone = component ~= nil and component:IsSelfHidden(), false

	for _, info in pairs(outside[entity] or {}) do
		if info.is_alone then alone = true else hidden = true end
	end

	return hidden, alone
end

local function is_hidden_below(entity)
	return entity.visibility_hidden == true and not entity.visibility_alone
end

local function propagate(entity, parent_hidden)
	local below, alone = get_own(entity)
	below = below or parent_hidden
	local hidden = below or alone
	local was_hidden, was_below = entity.visibility_hidden or false, is_hidden_below(entity)

	if was_hidden == hidden and was_below == below then return end

	entity.visibility_hidden = hidden
	entity.visibility_alone = hidden and not below or nil

	if was_hidden ~= hidden then
		entity:CallLocalEvent(hidden and "OnHide" or "OnShow")
	end

	if was_below == below then return end

	for _, child in ipairs(entity.Children) do
		propagate(child, below)
	end
end

function Visibility.Refresh(entity)
	local parent = entity:GetParent()
	propagate(entity, parent:IsValid() and is_hidden_below(parent))
end

-- hides an entity for who, as an editor does, without a component on it. With is_alone what is under it is still shown. No reason shows it again
function Visibility.SetHiddenBy(entity, who, reason, is_alone)
	local all = outside[entity]

	if not all then
		if not reason then return end

		all = {}
		outside[entity] = all
	end

	all[who] = reason and {reason = reason, is_alone = is_alone} or nil

	if not next(all) then outside[entity] = nil end

	Visibility.Refresh(entity)
end

-- what hides an entity itself, as text, and nil if nothing does. is_parent asks for what it hides under it
function Visibility.GetReason(entity, is_parent)
	local component = entity.visibility
	local list = {}

	if component then
		if not component.Visible then list[1] = "invisible" end

		for key in pairs(component.hiders) do
			list[#list + 1] = key
		end
	end

	for _, info in pairs(outside[entity] or {}) do
		if not (is_parent and info.is_alone) then list[#list + 1] = info.reason end
	end

	table.sort(list)
	return list[1] and table.concat(list, ", ") or nil
end

function Visibility:Initialize()
	self.hiders = {}
	self.hider_count = 0
	Visibility.Refresh(self.Owner)
end

function Visibility:SetVisible(visible)
	objects.CommitProperty(self, "Visible", visible)
	Visibility.Refresh(self.Owner)
end

function Visibility:IsSelfHidden()
	return not self.Visible or self.hider_count > 0
end

function Visibility:IsHidden()
	return self.Owner.visibility_hidden == true
end

function Visibility:AddHider(key)
	if self.hiders[key] then return end

	self.hiders[key] = true
	self.hider_count = self.hider_count + 1
	Visibility.Refresh(self.Owner)
end

function Visibility:RemoveHider(key)
	if not self.hiders[key] then return end

	self.hiders[key] = nil
	self.hider_count = self.hider_count - 1
	Visibility.Refresh(self.Owner)
end

function Visibility:HasHider(key)
	return self.hiders[key] == true
end

-- the entity and those above it that hide it, with why
function Visibility:GetReasonsHidden()
	local owner = self.Owner
	local reasons = {[owner] = Visibility.GetReason(owner)}

	for _, entity in ipairs(owner:GetParentList()) do
		reasons[entity] = Visibility.GetReason(entity, true)
	end

	return reasons
end

function Visibility:OnRemove()
	if self:IsSelfHidden() then
		self.Visible = true
		self.hiders = {}
		self.hider_count = 0
		Visibility.Refresh(self.Owner)
	end
end

return Visibility:Register()
