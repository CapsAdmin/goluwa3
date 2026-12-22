local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local MenuItem = import("goluwa/render2d/ui/elements/context_menu_item.lua")
local kit = import("addons/ui_gallery/lua/gallery_kit.lua")
local HEIGHT = 620
local TREE = {
	{
		Key = "world",
		Text = "Crystal Cavern",
		Icon = "folder",
		Expanded = true,
		Children = {
			{Key = "sun", Text = "Moonlight", Icon = "sun", IconColor = "yellow"},
			{
				Key = "party",
				Text = "Party",
				Icon = "folder",
				Expanded = true,
				Children = {
					{Key = "hero", Text = "Hero", Icon = "user", IconColor = "blue"},
					{Key = "mage", Text = "Mage", Icon = "user", IconColor = "blue"},
					{Key = "fairy", Text = "Fairy", Icon = "star", IconColor = "purple"},
				},
			},
			{Key = "music", Text = "Cavern theme", Icon = "sound", IconColor = "green"},
		},
	},
}
local TIMELINE = {
	{Name = "position", Color = "primary", Keys = {{Time = 0.1}, {Time = 0.45}, {Time = 0.9}}},
	{Name = "cast", Color = "secondary", Keys = {{Time = 0.25, Until = 0.6}}},
	{Name = "events", Color = "negative", Round = true, Keys = {{Time = 0.6, Label = "hit"}}},
}

local function build_items()
	return {
		{
			Key = "transform",
			Text = "transform",
			Expanded = true,
			Children = {
				{Key = "transform/position", Text = "Position", Type = "vec3", Value = Vec3(1, 2.5, -4), Precision = 2},
				{Key = "transform/scale", Text = "Scale", Type = "number", Value = 1, Default = 2, Min = 0, Max = 4, ShowSlider = true},
			},
		},
		{
			Key = "visual",
			Text = "visual",
			Expanded = true,
			Children = {
				{Key = "visual/visible", Text = "Visible", Type = "boolean", Value = true},
				{Key = "visual/shadow", Text = "Cast shadow", Type = "boolean", Value = false},
				{Key = "visual/tint", Text = "Tint", Type = "color", Value = Color(0.3, 0.8, 0.9, 1)},
				{
					Key = "visual/mode",
					Text = "Mode",
					Type = "enum",
					Value = "lit",
					Options = {{Text = "Lit", Value = "lit"}, {Text = "Unlit", Value = "unlit"}},
				},
				{Key = "visual/name", Text = "Name", Type = "string", Value = "Hero"},
				{Key = "visual/reset", Text = "Reset", Type = "action", ButtonText = "Reset"},
			},
		},
		{Key = "physics", Text = "physics", Expanded = false, Children = {{Key = "physics/mass", Text = "Mass", Type = "number", Value = 70}}},
	}
end

local function build_menu()
	return {MenuItem{Text = "New", Icon = "plus"}, MenuItem{Text = "Open", Icon = "folder"}}
end

local function draw_viewport(panel)
	local size = panel.transform:GetSize()
	render2d.SetTexture(nil)
	render2d.SetColor(0.16, 0.19, 0.24, 1)
	render2d.DrawRect(0, 0, size.x, size.y)
	render2d.SetColor(0.24, 0.28, 0.34, 1)
	render2d.DrawRect(0, size.y * 0.6, size.x, size.y * 0.4)
end

local GROW = {GrowWidth = 1, GrowHeight = 1}
return {
	Name = "workspace",
	Section = "Containers",
	Order = 50,
	View = react.Component(
		||-> do
			local tool, set_tool = react.UseState("move")
			local items = react.UseMemo(build_items, {})
			local menus = react.UseMemo(
				||->{{Text = "File", Items = build_menu}, {Text = "Edit", Items = build_menu}, {Text = "View", Items = build_menu}},
				{}
			)
			return kit.Page{
				Title = "Workspace",
				Description = "A mock editor: the density and mix of widgets a real tool window has, in one place.",
			}{
				ui.Frame{Emphasis = 1, layout = {Direction = "y", GrowWidth = 1, AlignmentX = "stretch", MinSize = Vec2(0, HEIGHT), MaxSize = Vec2(0, HEIGHT)}}{
					ui.MenuBar{Items = menus},
					ui.Row{layout = {ChildGap = "XXS", Padding = "XXS", GrowWidth = 1, FitHeight = true, AlignmentY = "center"}}{
						list.map(
							{{"move", "move"}, {"rotate", "rotate"}, {"scale", "maximize"}, {"paint", "palette"}},
							|entry|->ui.IconButton{
								Key = entry[1],
								Icon = entry[2],
								Tooltip = entry[1],
								Mode = "text",
								Active = tool == entry[1],
								OnClick = ||->set_tool(entry[1]),
							}
						),
						ui.TextEdit{Hint = "Search", layout = {GrowWidth = 1}},
						ui.Button{Text = "Play", Icon = "play", ButtonColor = "positive"},
					},
					ui.Splitter{Vertical = true, InitialSize = 390, layout = GROW}{
						ui.Splitter{InitialSize = 210, layout = GROW}{
							ui.ScrollablePanel{Padding = "XXS", layout = GROW}{
								ui.Tree{Items = TREE, SelectedKey = "hero", layout = {GrowWidth = 1}},
							},
							ui.Splitter{InitialSize = 260, layout = GROW}{
								ui.Panel{transform = true, visual = true, layout = GROW, OnDraw = draw_viewport},
								ui.ScrollablePanel{layout = GROW}{ui.PropertyEditor{Items = items, layout = {GrowWidth = 1}}},
							},
						},
						ui.Timeline{Rows = TIMELINE, Time = 0.3, layout = GROW},
					},
				},
			}
		end
	),
}
