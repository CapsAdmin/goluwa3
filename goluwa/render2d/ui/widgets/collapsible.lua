local Vec2 = import("goluwa/structs/vec2.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local Clickable = import("goluwa/render2d/ui/elements/clickable.lua")
local Icon = import("goluwa/render2d/ui/elements/icon.lua")
local IconButton = import("goluwa/render2d/ui/widgets/icon_button.lua")
local Text = import("goluwa/render2d/ui/elements/text.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local META = Panel:CreateTemplate("collapsible")
META.Slot = "_body"
META.CMP.transform = {}
META.CMP.layout = {
	Direction = "y",
	FitHeight = true,
	GrowWidth = 1,
}
META.CMP.visual = {}
META.CMP.animation = {}
META:StartStorable()
META:GetSet("Title", "")
META:GetSet("Collapsed", false)
META:GetSet("OpenFraction", 1)
META:GetSet("SlideTime", 0.3)
META:GetSet("HeaderMode", "outline")
META:GetSet("HeaderButtonColor", nil)
META:GetSet("HeaderTextColor", "text")
META:GetSet("HeaderFont", "body")
META:GetSet("HeaderFontSize", nil)
META:GetSet("Badge", nil)
META:GetSet("BadgeColor", nil)
META:GetSet("HeaderButtons", nil)
META:GetSet("Tree", nil)
META:GetSet("HeaderHeight", nil)
META:GetSet("HeaderPadding", nil)
META:GetSet("HeaderGap", nil)

META:GetSet("Padding", nil, function(self, val)
	self._body.layout:SetPadding(val)
end)

META:EndStorable()

function META.OnToggle(collapsed, collapsible) end

function META.OnHeaderContextMenu(collapsible) end

local function on_header_right_click(header)
	return header.Collapsible.OnHeaderContextMenu(header.Collapsible)
end

local function on_header_click(header)
	header.Collapsible:SetCollapsed(not header.Collapsible.Collapsed)
	return true
end

local function on_container_changed(container)
	container.Collapsible:update_height()
end

local function on_body_draw(body)
	theme.active:Draw(body)
end

local function on_body_post_draw(body)
	local tree = body.Collapsible.Tree

	if not tree or tree.IsLast then return end

	local active = theme.active
	local toggle_size, guide_step = active:GetTreeMetrics()
	local line = active:GetSize("line")
	active:DrawRoundRect(
		tree.Level * guide_step + math.floor(toggle_size / 2),
		0,
		line,
		body.transform:GetHeight(),
		0,
		active:GetColor("border"),
		1
	)
end

local function draw_tree_toggle(visual)
	local owner = visual.Owner
	local collapsible = owner.Collapsible
	local tree = collapsible.Tree
	local toggle_size, guide_step, box_size = theme.active:GetTreeMetrics()
	local center_x = tree.Level * guide_step + math.floor(toggle_size / 2)
	owner:SetState("theme_role", "tree_toggle")
	owner:SetState("tree_meta", {level = tree.Level, is_last = tree.IsLast, continuations = {}})
	owner:SetState(
		"tree_opts",
		{
			line_color = "border",
			toggle_size = toggle_size,
			guide_step = guide_step,
			box_size = box_size,
			line_start_x = center_x + math.floor(box_size / 2),
			expanded = not collapsible.Collapsed,
		}
	)
	theme.active:Draw(owner)
end

local function get_open_fraction(collapsible)
	return collapsible.OpenFraction
end

local function set_open_fraction(value, collapsible)
	collapsible:SetOpenFraction(value)
end

function META:OnCreate()
	local tooltip = self.Tooltip
	local tooltip_max_width = self.TooltipMaxWidth
	self.Tooltip = nil
	self.TooltipMaxWidth = nil
	META.BaseClass.OnCreate(self)
	self.OpenFraction = self.Collapsed and 0 or 1
	local font_size = self.HeaderFontSize or "M"
	local header_height = self.HeaderHeight
	self._header = Clickable{
		Parent = self,
		IsInternal = true,
		Collapsible = self,
		Mode = self.HeaderMode,
		ButtonColor = self.HeaderButtonColor,
		Tooltip = tooltip,
		TooltipMaxWidth = tooltip_max_width,
		layout = {
			Direction = "x",
			AlignmentY = "center",
			FitHeight = true,
			MinSize = header_height and Vec2(0, header_height) or nil,
			MaxSize = header_height and Vec2(0, header_height) or nil,
			Padding = self.HeaderPadding or "S",
			ChildGap = self.HeaderGap or "M",
		},
		OnClick = on_header_click,
		OnRightClick = on_header_right_click,
	}

	if self.Tree then
		local toggle_size, guide_step = theme.active:GetTreeMetrics()
		local width = self.Tree.Level * guide_step + toggle_size + theme.active:GetSize("XXS")
		local height = header_height or toggle_size
		Panel.New{
			Parent = self._header,
			IsInternal = true,
			Name = "collapsible_tree_toggle",
			Collapsible = self,
			transform = true,
			visual = {OnDraw = draw_tree_toggle},
			mouse_input = {IgnoreMouseInput = true},
			layout = {MinSize = Vec2(width, height), MaxSize = Vec2(width, height), GrowWidth = 0},
		}
	else
		self._arrow = Icon{
			Parent = self._header,
			IsInternal = true,
			Icon = "disclosure",
			IconColor = self.HeaderTextColor,
			OpenFraction = self.OpenFraction,
			Size = Vec2() + theme.active:ResolveFontSize(font_size),
		}
	end

	Text{
		Parent = self._header,
		IsInternal = true,
		Text = self.Title,
		Color = self.HeaderTextColor,
		Font = self.HeaderFont,
		FontSize = font_size,
		IgnoreMouseInput = true,
		layout = {
			GrowWidth = 1,
			FitHeight = true,
		},
	}

	if self.Badge then
		Text{
			Parent = self._header,
			IsInternal = true,
			Text = self.Badge,
			Color = self.BadgeColor or self.HeaderTextColor,
			Font = self.HeaderFont,
			FontSize = font_size,
			IgnoreMouseInput = true,
			layout = {FitWidth = true, FitHeight = true},
		}
	end

	for _, button in ipairs(self.HeaderButtons or {}) do
		IconButton{
			Parent = self._header,
			IsInternal = true,
			Icon = button.Icon,
			Text = button.Text,
			TextColor = button.TextColor,
			Tooltip = button.Tooltip,
			OnClick = button.OnClick,
		}
	end

	self._clip = Panel.New{
		Parent = self,
		IsInternal = true,
		Name = "collapsible_clip",
		Collapsible = self,
		transform = {Size = Vec2(0, 0)},
		layout = {
			FitHeight = false,
			GrowWidth = 1,
		},
		visual = {Clipping = true},
		OnLayoutUpdated = on_container_changed,
		OnTransformChanged = on_container_changed,
	}
	self._body = Panel.New{
		Parent = self._clip,
		IsInternal = true,
		Name = "collapsible_body",
		Collapsible = self,
		layout = {
			Direction = "y",
			FitHeight = true,
			GrowWidth = 1,
			AlignmentX = "stretch",
			Floating = true,
			Padding = self.Padding or "S",
		},
		transform = true,
		visual = true,
		style = true,
		OnDraw = on_body_draw,
		OnPostDraw = on_body_post_draw,
		OnLayoutUpdated = on_container_changed,
	}
	self._body.style:SetForegroundColor(theme.active:GetContentForeground())
	self._header:SetState("theme_role", "collapsible_header")
	self:update_height()
end

function META:OnThemeChanged()
	self._body.style:SetForegroundColor(theme.active:GetContentForeground())

	if self._arrow then
		self._arrow.transform:SetSize(Vec2() + theme.active:ResolveFontSize(self.HeaderFontSize or "M"))
	end
end

function META:update_height()
	local clip = self._clip.transform
	local body = self._body.transform
	local clip_w = clip:GetWidth()

	if clip_w > 0 and body:GetWidth() ~= clip_w then body:SetWidth(clip_w) end

	local height = body:GetHeight()
	local target = height * self.OpenFraction
	clip:SetHeight(target)
	self._clip.visual:SetVisible(self.OpenFraction > 0.001)
	body:SetY(-(height - target))
end

function META:SetOpenFraction(fraction)
	self.OpenFraction = fraction

	if self._arrow then self._arrow:SetOpenFraction(fraction) end

	self:update_height()
	return self
end

function META:SetCollapsed(collapsed)
	self.Collapsed = collapsed

	if not self._clip then return self end

	self.animation:StopAnimations()
	self:update_height()
	self.animation:Animate{
		id = "collapsible_slide",
		get = get_open_fraction,
		set = set_open_fraction,
		to = collapsed and 0 or 1,
		time = self.SlideTime,
		interpolation = "outExpo",
	}
	self.OnToggle(collapsed, self)
	return self
end

return META:Register()
