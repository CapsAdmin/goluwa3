local Vec2 = import("goluwa/structs/vec2.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local Clickable = import("goluwa/render2d/ui/elements/clickable.lua")
local Icon = import("goluwa/render2d/ui/elements/icon.lua")
local Text = import("goluwa/render2d/ui/elements/text.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local Dock = import("goluwa/render2d/ui/widgets/dock.lua")
local META = Panel:CreateTemplate("window")
META.Slot = "_content"
META.CMP.transform = {}
META.CMP.layout = {
	Direction = "y",
	AlignmentX = "stretch",
	Floating = true,
}
META.CMP.resizable = {BringToFrontOnResize = true}
META.CMP.visual = {}
META.CMP.mouse_input = {BringToFrontOnClick = true}
META.CMP.clickable = {}
META.CMP.animation = {}
META.CMP.snappable = {}
META:StartStorable()
META:GetSet("Title", "Window")
META:GetSet("Minimizable", true)
META:GetSet("Maximizable", true)
META:GetSet("Closable", true)
META:GetSet("Pinnable", false)
META:GetSet("Pinned", false)
META:GetSet("HudFitHeight", true)
META:GetSet("Headerless", false)
-- "dial" for a window that should stand out, a theme without ornaments ignores it
META:GetSet("Ornament", nil)
META:GetSet("MinSize", nil)
META:GetSet("Padding", nil)
META:EndStorable()

function META:OnClose()
	self:Remove()
end

-- what the close button does, OnClose is called when the theme is done showing it
function META:RequestClose()
	if self._closing then return end

	self._closing = true
	-- nothing in it can be used anymore
	local ignored = self.mouse_input:GetIgnoreMouseInput()
	self.mouse_input:SetIgnoreMouseInput(true)

	theme.active:OnWindowClosing(self, function()
		if not self:IsValid() then return end

		self._closing = false
		self.mouse_input:SetIgnoreMouseInput(ignored)
		self.OnClose(self)
	end)
end

local function on_header_draw(header)
	theme.active:Draw(header)
end

local function on_content_draw(content)
	theme.active:Draw(content)
end

local function on_content_post_draw(content)
	theme.active:DrawPost(content)
end

local function on_header_button_click(button)
	local window = button.Window
	window[button.Action](window)
end

local function on_header_drag(header, delta, pos)
	return header.Window.snappable:HandleDrag(header.draggable, delta, pos)
end

local function on_header_drag_stopped(header)
	header.Window.snappable:HandleDrop()
end

local function on_header_double_click(header)
	if header.Window.Maximizable then header.Window:ToggleMaximize() end
end

local function restore_from_dock(window)
	window:Restore()
end

local function remove_from_dock(window)
	if window._minimized then Dock.GetInstance():RemoveItem(window) end
end

local function get_header_button_size(active)
	return Vec2() + (active:GetSize("header_icon") + active:GetSize("XXS") * 2)
end

local header_buttons = {
	{Prop = "Pinnable", Icon = "pin", Action = "TogglePin"},
	{Prop = "Minimizable", Icon = "minimize", Action = "Minimize"},
	{Prop = "Maximizable", Icon = "maximize", Action = "ToggleMaximize"},
	{Prop = "Closable", Icon = "close", Action = "RequestClose"},
}

function META.PropDefaults()
	return {Size = Vec2(400, 300), Position = Vec2(100, 100)}
end

function META:OnCreate()
	META.BaseClass.OnCreate(self)
	self.resizable:SetMinimumSize(self.MinSize or Vec2(100, 100))
	self._minimized = false
	self:CallOnRemove(remove_from_dock, "window_dock")
	self._header_icons = {}

	if not self.Headerless then
		self._header = Panel.New{
			Parent = self,
			IsInternal = true,
			Name = "window_header",
			Window = self,
			transform = true,
			layout = {
				Direction = "x",
				AlignmentY = "center",
				FitHeight = true,
				Padding = theme.Dynamic(theme.WindowHeaderPadding),
			},
			visual = true,
			draggable = true,
			mouse_input = {Cursor = "sizeall"},
			clickable = true,
			animation = true,
			OnDraw = on_header_draw,
			OnDrag = on_header_drag,
			OnDragStopped = on_header_drag_stopped,
			OnDoubleClick = on_header_double_click,
		}
		self._header.draggable:SetTarget(self)
		self._title = Text{
			Parent = self._header,
			IsInternal = true,
			Text = self.Title,
			Font = "heading",
			IgnoreMouseInput = true,
			layout = {
				GrowWidth = 1,
				FitHeight = true,
			},
		}

		for _, definition in ipairs(header_buttons) do
			if self[definition.Prop] then
				local button = Clickable{
					Parent = self._header,
					IsInternal = true,
					Window = self,
					Action = definition.Action,
					Mode = "text",
					Size = theme.Dynamic(get_header_button_size),
					layout = {
						Padding = "XXS",
						FitWidth = false,
						FitHeight = false,
					},
					OnClick = on_header_button_click,
				}
				self._header_icons[definition.Icon] = Icon{
					Parent = button,
					IsInternal = true,
					Icon = definition.Icon,
					Size = "header_icon",
				}
			end
		end
	end

	self._content = Panel.New{
		Parent = self,
		IsInternal = true,
		Name = "window_content",
		transform = true,
		layout = {
			Direction = "y",
			GrowWidth = 1,
			GrowHeight = 1,
			Padding = self.Padding or "M",
		},
		visual = true,
		style = true,
		mouse_input = true,
		clickable = true,
		animation = true,
		draggable = self.Headerless or nil,
		Window = self,
		OnDraw = on_content_draw,
		OnPostDraw = on_content_post_draw,
		OnDrag = self.Headerless and on_header_drag or nil,
		OnDragStopped = self.Headerless and on_header_drag_stopped or nil,
	}

	if self.Headerless then self._content.draggable:SetTarget(self) end

	self._content.style:SetForegroundColor(theme.active:GetContentForeground())

	if self.Pinnable and not self.Headerless then self:RefreshPinIcon() end

	theme.active:OnWindowShown(self)
end

-- under the header and the content, for a shadow or a glow
function META:OnDraw()
	theme.active:Draw(self)
end

function META.OnHudChanged(window, hud) end

function META.OnPinChanged(window, pinned) end

function META:RefreshPinIcon()
	self._header_icons.pin:SetIcon(self.Pinned and "pin" or "pin_off")
	return self
end

function META:TogglePin()
	self:SetPinned(not self.Pinned)
	self:RefreshPinIcon()
	self.OnPinChanged(self, self.Pinned)
end

function META:SetHud(hud)
	if hud == (self.Hud == true) then return self end

	local header_height = self._header and self._header.transform:GetHeight() or 0

	if hud then
		self._size_before_hud = self.transform:GetSize():Copy()
		self._position_before_hud = self.transform:GetPosition():Copy()
	end

	self.Hud = hud

	if self.HudFitHeight then
		self.layout:SetFitHeight(hud)
	elseif hud then
		self.transform:SetPosition(self._position_before_hud + Vec2(0, header_height))
		self.transform:SetSize(self._size_before_hud - Vec2(0, header_height))
	end

	if not hud then
		self.transform:SetSize(self._size_before_hud)

		if not self.HudFitHeight then
			self.transform:SetPosition(self._position_before_hud)
		end
	end

	if self._header then self._header.visual:SetVisible(not hud) end

	self.mouse_input:SetIgnoreMouseInput(hud)
	self.layout:InvalidateLayout()
	self.OnHudChanged(self, hud)
	return self
end

function META:OnThemeChanged()
	self._content.style:SetForegroundColor(theme.active:GetContentForeground())
end

function META:SetTitle(title)
	self.Title = title

	if self._title then self._title.text:SetText(title) end

	if self._minimized then Dock.GetInstance():SetItemText(self, title) end

	return self
end

function META:IsMinimized()
	return self._minimized
end

function META:IsMaximized()
	return self.snappable:GetSnappedZone() == "maximize"
end

function META:Minimize()
	if self._minimized or self._closing then return self end

	self._minimized = true
	Dock.GetInstance():AddItem(self, self.Title, restore_from_dock)

	theme.active:OnWindowMinimized(self, function()
		-- it can be restored before the theme is done
		if self:IsValid() and self._minimized then self.visual:SetVisible(false) end
	end)

	return self
end

function META:Maximize()
	if self._minimized then self:Restore() end

	self.snappable:Snap("maximize")
	return self
end

function META:Restore()
	if self._minimized then
		self._minimized = false
		Dock.GetInstance():RemoveItem(self)
		self.visual:SetVisible(true)
		self:BringToFront()
		theme.active:OnWindowShown(self, true)
	else
		self.snappable:Unsnap()
	end

	return self
end

function META:ToggleMaximize()
	if self:IsMaximized() then return self:Restore() end

	return self:Maximize()
end

function META:OnSnapChanged(zone, old_position, old_size)
	local icon = self._header_icons.maximize

	if icon then icon:SetIcon(zone == "maximize" and "restore" or "maximize") end

	if old_position then theme.active:OnWindowMoved(self, old_position, old_size) end
end

return META:Register()
