local Panel = import("goluwa/render2d/ui/panel.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local system = import("goluwa/system.lua")
local META = Panel:CreateTemplate("property_row")
META.CMP.transform = {}
META.CMP.layout = {
	Direction = "x",
	GrowWidth = 1,
	AlignmentY = "center",
}
META.CMP.visual = {}
META.CMP.mouse_input = {}
META.CMP.clickable = {}
META:StartStorable()
META:GetSet("Editor", nil)
META:GetSet("Info", nil)
META:GetSet("Alternate", false)
META:GetSet("Selectable", false)
META:EndStorable()

local function is_changed(value, default)
	if default == nil then return false end

	if type(value) == "table" and type(default) == "table" and value[1] ~= nil then
		for i = 1, #value do
			if value[i] ~= default[i] then return true end
		end

		return false
	end

	return value ~= default
end

function META:OnCreate()
	META.BaseClass.OnCreate(self)

	if self.Selectable then
		self.visual:SetClipping(true)
		self.mouse_input:SetCursor("pointer")
	end
end

function META:OnDraw()
	local info = self.Info
	self:SetState("selected", self.Selectable and self.Editor:GetSelectedKey() == info.key)
	self:SetState("alternate", self.Alternate)
	self:SetState("hovered", info.is_hovered)
	theme.active:Draw(self)

	-- a row that was pointed out (the property an undo was about) is lit for a moment
	if info.flash_until then
		local left = info.flash_until - system.GetUnscaledElapsedTime()

		if left <= 0 then
			info.flash_until = nil
		else
			local size = self.transform:GetSize()
			theme.active:DrawRoundRect(
				0,
				0,
				size.x,
				size.y,
				0,
				theme.active:GetColor("primary"),
				math.min(left, 1) * 0.45
			)
		end
	end

	if self.Selectable then
		local node = info.node

		if is_changed(node.Value, node.Default) then
			theme.active:DrawRoundRect(0, 0, 3, self.transform:GetSize().y, 0, theme.active:GetColor("primary"), 1)
		end
	end
end

function META:OnHover(hovered)
	self.Info.is_hovered = hovered
end

function META:OnMouseInput(button, press)
	if not press then return end

	if button == "button_2" then return self.Editor:open_context_menu(self.Info) end

	if button == "button_1" and self.Selectable then
		self.Editor:sync_selection(self.Info.key)
		return true
	end
end

return META:Register()
