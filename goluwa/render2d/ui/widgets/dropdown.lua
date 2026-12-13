local Rect = import("goluwa/structs/rect.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local Button = import("goluwa/render2d/ui/widgets/button.lua")
local Column = import("goluwa/render2d/ui/elements/column.lua")
local Icon = import("goluwa/render2d/ui/elements/icon.lua")
local MenuContainer = import("goluwa/render2d/ui/elements/menu_container.lua")
local MenuItem = import("goluwa/render2d/ui/elements/context_menu_item.lua")
local ScrollablePanel = import("goluwa/render2d/ui/elements/scrollable_panel.lua")
local Text = import("goluwa/render2d/ui/elements/text.lua")
local TextEdit = import("goluwa/render2d/ui/elements/text_edit.lua")
local timer = import("goluwa/timer.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local META = Panel:CreateTemplate("dropdown")
META.Base = Button
META.Mode = "outline"
META.Text = "Select..."
META.CMP.layout = {
	Direction = "x",
	FitWidth = false,
	FitHeight = true,
	AlignmentY = "center",
	GrowWidth = 1,
}
META:StartStorable()
META:GetSet("Options", nil)
META:GetSet("Value", nil)
META:GetSet("Searchable", false)
META:GetSet("SearchThreshold", 300)
META:GetSet("ScrollThreshold", nil)
META:GetSet("SearchHint", "Search")
META:GetSet("EmptySearchText", "No matches")
META:GetSet("ItemPadding", nil)
META:EndStorable()

function META.OnSelect(value, text, index, dropdown) end

local function get_option_text(option)
	if type(option) == "table" then
		return tostring(option.Text or option.Label or option.Value)
	end

	return tostring(option)
end

local function get_option_value(option)
	if type(option) == "table" then return option.Value end

	return option
end

local function find_option_text(options, value)
	if value == nil then return nil end

	for _, option in ipairs(options) do
		if get_option_value(option) == value then return get_option_text(option) end
	end
end

local function on_option_click(item)
	item.Dropdown:select_option(item.OptionIndex)
end

local function on_search_changed(text_edit, text)
	text_edit.Dropdown:rebuild_results(text:lower())
end

local function get_indicator_fraction(dropdown)
	return dropdown._indicator_fraction
end

local function set_indicator_fraction(fraction, dropdown)
	dropdown:set_indicator(fraction)
end

local function on_menu_closing(context_menu)
	local dropdown = context_menu.SourceDropdown

	if dropdown:IsValid() then dropdown:animate_indicator(0) end
end

local function on_menu_close(context_menu)
	local dropdown = context_menu.SourceDropdown

	if dropdown:IsValid() then dropdown:set_indicator(0) end

	context_menu:Remove()
end

function META.PropDefaults(_, props)
	return {
		Options = {},
		AlignX = 0,
		TextLayout = {GrowWidth = 1, FitHeight = true},
	}
end

function META:OnCreate()
	self.Text = find_option_text(self.Options, self.Value) or self.Text
	META.BaseClass.OnCreate(self)
	self:SetState("theme_role", "dropdown")
	self:update_style()
	self._indicator_fraction = 0
	self._suppress_next_open = false
	self._indicator = Icon{
		Parent = self,
		IsInternal = true,
		Name = "dropdown_indicator",
		Icon = "disclosure",
		Size = Vec2() + theme.active:ResolveFontSize(self.FontSize),
	}
end

function META:OnThemeChanged()
	self:update_style()
	self._indicator.transform:SetSize(Vec2() + theme.active:ResolveFontSize(self.FontSize))
end

function META:SetValue(value)
	self.Value = value

	if not self.label then return self end

	local text = find_option_text(self.Options, value)

	if text then self:SetText(text) end

	return self
end

function META:SetOptions(options)
	self.Options = options
	self:SetValue(self.Value)
	return self
end

function META:set_indicator(fraction)
	self._indicator_fraction = fraction
	self._indicator:SetOpenFraction(fraction)
end

function META:animate_indicator(fraction)
	self.animation:Animate{
		id = "dropdown_indicator_open",
		get = get_indicator_fraction,
		set = set_indicator_fraction,
		to = fraction,
		time = 0.2,
		interpolation = "outExpo",
	}
end

function META:select_option(index)
	local option = self.Options[index]
	local text = get_option_text(option)
	local value = get_option_value(option)
	self._suppress_next_open = true

	timer.Delay(0, function()
		self._suppress_next_open = false
	end)

	Panel.CloseContextMenu(self:GetPointer():GetRoot())
	self:SetValue(value)
	self.OnSelect(value, text, index, self)
end

function META:create_option_item(index)
	local option = self.Options[index]
	return MenuItem{
		Dropdown = self,
		OptionIndex = index,
		Text = get_option_text(option),
		Padding = self.ItemPadding,
		Selected = self.Value == get_option_value(option),
		Font = self.Font,
		OnClick = on_option_click,
	}
end

function META:rebuild_results(query)
	local matches = self._matches
	local lowered = self._lowered
	table.clear(matches)

	for index, option in ipairs(self.Options) do
		if query == "" then
			matches[#matches + 1] = index
		else
			local text = lowered[index]

			if not text then
				text = get_option_text(option):lower()
				lowered[index] = text
			end

			if text:find(query, 1, true) then matches[#matches + 1] = index end
		end
	end

	self._results_panel:GetViewport().transform:SetScroll(Vec2(0, 0))
	self:show_window(true)
end

function META:show_window(force)
	local matches = self._matches
	local count = #matches
	local height = self._item_height
	local view = self._body_height
	local scroll = self._results_panel:GetViewport().transform:GetScroll().y
	local first = math.max(1, math.floor(scroll / height) + 1)
	local last = math.min(count, math.ceil((scroll + view) / height))

	if not force and first >= self._built_first and last <= self._built_last then
		return
	end

	local overscan = math.ceil(view / height)
	local from = math.max(1, first - overscan)
	local to = math.min(count, last + overscan)
	local column = self._results_column
	column:RemoveChildren()
	column.layout:SetPadding(Rect(0, (from - 1) * height, 0, (count - to) * height))

	for position = from, to do
		column:AddChild(self:create_option_item(matches[position]))
	end

	self._built_first = from
	self._built_last = to

	if count == 0 then
		Text{
			Parent = column,
			Text = self.EmptySearchText,
			Color = "text_disabled",
			IgnoreMouseInput = true,
			layout = {
				GrowWidth = 1,
				FitHeight = true,
				Padding = Rect(
					theme.active:GetPadding("M"),
					theme.active:GetPadding("S"),
					theme.active:GetPadding("M"),
					theme.active:GetPadding("S")
				),
			},
		}
	end

	self._results_panel:GetViewport().layout:UpdateLayout()
	local first_item = column:GetChildrenList()[1]

	if first_item and count > 0 then
		local measured = first_item.transform:GetHeight()

		if measured > 0 and measured ~= height then
			self._item_height = measured
			column.layout:SetPadding(Rect(0, (from - 1) * measured, 0, (count - to) * measured))
			self._results_panel:GetViewport().layout:UpdateLayout()
		end
	end

	local fitted = math.max(1, math.min(self._max_body_height, #self.Options * self._item_height))

	if fitted ~= self._body_height then
		self._body_height = fitted
		self._results_panel.layout:SetMinSize(Vec2(0, fitted))
		self._results_panel.layout:SetMaxSize(Vec2(0, fitted))
		self._results_panel:GetViewport().layout:UpdateLayout()
	end
end

function META:build_scroll_menu(use_search, scroll_threshold)
	local search_height = theme.active:GetInputHeight(self.FontSize)
	local root = self:GetPointer():GetRoot()
	local dropdown_y = root.transform:GlobalToLocal(self.transform:LocalToGlobal(Vec2(0, 0))).y
	local world_height = root.transform:GetHeight()
	local available_below = math.max(dropdown_y, world_height - (dropdown_y + self.transform:GetHeight()))
	local body_height = scroll_threshold

	if use_search then
		search_height = math.min(search_height, math.max(0, available_below - 1))
		body_height = math.max(80, self.SearchThreshold - search_height)
	else
		search_height = 0
	end

	body_height = math.max(1, math.min(body_height, math.max(1, available_below - search_height)))
	local children = {}

	if use_search then
		self._search_edit = TextEdit{
			Dropdown = self,
			Tooltip = self.SearchHint,
			Text = "",
			Wrap = false,
			ScrollX = false,
			ScrollY = false,
			ScrollbarVisible = false,
			Font = self.Font,
			Size = Vec2(0, search_height),
			MinSize = Vec2(0, search_height),
			MaxSize = Vec2(0, search_height),
			OnTextChanged = on_search_changed,
		}
		children[#children + 1] = self._search_edit
	else
		self._search_edit = nil
	end

	self._results_panel = ScrollablePanel{
		ScrollX = false,
		ScrollY = true,
		ScrollbarShiftMode = "auto_shift",
		layout = {
			GrowWidth = 1,
			MinSize = Vec2(0, body_height),
			MaxSize = Vec2(0, body_height),
		},
	}
	self._results_column = Column{
		layout = {
			Direction = "y",
			GrowWidth = 1,
			FitHeight = true,
			AlignmentX = "stretch",
			ChildGap = "none",
		},
	}
	self._results_panel:AddChild(self._results_column)
	self._matches = {}
	self._lowered = {}
	self._built_first = 1
	self._built_last = 0
	self._body_height = body_height
	self._max_body_height = body_height
	self._item_height = theme.active:ResolveFontSize(self.FontSize) + theme.active:GetPadding("M") * 2
	children[#children + 1] = self._results_panel
	local menu = MenuContainer{
		Name = use_search and "dropdown_search_menu" or "dropdown_scroll_menu",
		layout = {ChildGap = 0},
	}(children)
	self:rebuild_results("")
	local selected

	for position, index in ipairs(self._matches) do
		if get_option_value(self.Options[index]) == self.Value then
			selected = position

			break
		end
	end

	if selected then
		local height = self._item_height
		self._results_panel:GetViewport().transform:SetScroll(Vec2(0, math.max(0, (selected - 0.5) * height - body_height / 2)))
		self:show_window(true)
	end

	return menu
end

function META:open_menu()
	if self._suppress_next_open then
		self._suppress_next_open = false
		return
	end

	local options = self.Options
	local longest = ""

	for _, option in ipairs(options) do
		local text = get_option_text(option)

		if #text > #longest then longest = text end
	end

	self._menu_width = theme.active:GetFont("body", self.FontSize):GetTextSize(longest) + theme.active:GetPadding("M") * 2 + theme.active:GetPadding("L") * 2
	local item_height = theme.active:ResolveFontSize(self.FontSize) + theme.active:GetPadding("M") * 2
	local scroll_threshold = self.ScrollThreshold or self.SearchThreshold
	local use_scroll = #options * item_height > scroll_threshold
	local use_search = use_scroll and self.Searchable
	local menu_items = {}

	if use_scroll then
		menu_items[1] = self:build_scroll_menu(use_search, scroll_threshold)
	else
		for index = 1, #options do
			menu_items[index] = self:create_option_item(index)
		end
	end

	self._menu = Panel.OpenContextMenu(
		{
			Anchor = self,
			AnchorPlacement = "below_left",
			SourceDropdown = self,
			OnClosing = on_menu_closing,
			OnClose = on_menu_close,
		},
		unpack(menu_items)
	)
	self:AddGlobalEvent("Update")
	self:AddGlobalEvent(
		"DropdownEscapeKey",
		{event_name = "KeyInput", func_name = "OnEscapeKeyInput", priority = math.huge}
	)
	self:animate_indicator(1)

	if use_search and self:GetPointer():HasWindowInput() then
		timer.Delay(0, function()
			if self._search_edit and self._search_edit:IsValid() then
				self._search_edit:RequestTextFocus()
			end
		end)
	end
end

function META:OnUpdate()
	if not self._menu or not self._menu:IsValid() then
		self._menu = nil
		self:RemoveEvent("Update")
		self:RemoveEvent("DropdownEscapeKey")
		return
	end

	local root_transform = self:GetPointer():GetRoot().transform
	local x = root_transform:GlobalToLocal(self.transform:LocalToGlobal(Vec2(0, 0))).x
	local width = math.max(self.transform:GetWidth(), math.min(self._menu_width, root_transform:GetWidth() - x))
	local root = self._menu:GetRootMenu()
	root.layout:SetMinSize(Vec2(width, 0))
	root.layout:SetMaxSize(Vec2(width, 0))

	if self._results_panel and self._results_panel:IsValid() then
		self._results_panel:GetViewport().layout:UpdateLayout()
		self:show_window()
	end
end

function META:OnEscapeKeyInput(key, press)
	if press and key == "escape" then
		Panel.CloseContextMenu(self:GetPointer():GetRoot())
		return true
	end
end

function META:OnClick()
	self:open_menu()
end

return META:Register()
