local Panel = import("goluwa/render2d/ui/panel.lua")
local Value = import("goluwa/render2d/ui/widgets/properties/value.lua")
local IconButton = import("goluwa/render2d/ui/widgets/icon_button.lua")
local event = import("goluwa/event.lua")
local fonts = import("goluwa/render2d/fonts.lua")
local META = Panel:CreateTemplate("property_asset")
META.Base = Value
META:StartStorable()
META:GetSet("AssetCategory", nil)
META:EndStorable()

local function on_browse_click(button)
	local field = button.Field

	event.Call(
		"PickObject",
		"asset",
		function(path)
			field:SetValue(path, true)
		end,
		{category = field.AssetCategory, path = field:GetValue()}
	)

	return true
end

function META:CreateRightElements()
	return {
		IconButton{
			Field = self,
			Icon = "folder_open",
			Tooltip = "Browse",
			Mode = "outline",
			OnClick = on_browse_click,
		},
	}
end

function META:OnCreate()
	self.RightElements = self:CreateRightElements()
	META.BaseClass.OnCreate(self)
end

-- a path that does not fit is shown with its middle left out, so that the name at its end is still read. The
-- whole of it is there when it is edited
function META:update_display_text()
	if self._editing or not self._text then return end

	local text = self.FormatValue(self.Value, self)
	local width = self._text.transform:GetSize().x
	self._elided_width = width

	if width > 0 then
		local font = self._text.text:GetFont() or fonts.GetDefaultFont()
		text = font:ElideText(text, width - 6)
	end

	self._text.text:SetText(text)
end

function META:OnDraw()
	if not self._editing and self._text.transform:GetSize().x ~= self._elided_width then
		self:update_display_text()
	end

	META.BaseClass.OnDraw(self)
end

return META:Register()
