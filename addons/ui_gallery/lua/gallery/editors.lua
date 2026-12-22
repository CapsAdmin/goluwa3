local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local Markup = import("goluwa/render2d/markup.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local kit = import("addons/ui_gallery/lua/gallery_kit.lua")
local STAT_ROWS = {
	{label = "frame", color = "head", value = "6.94 ms", fraction = 0.42},
	{label = "  update", value = "1.20 ms", detail = "17%", fraction = 0.08},
	{label = "  render", value = "4.81 ms", detail = "69%", fraction = 0.3, offset = 0.08},
	{label = "  present", value = "0.93 ms", detail = "13%", fraction = 0.06, offset = 0.38},
	{label = "memory", color = "head", value = "812 MB"},
	{label = "  textures", value = "530 MB", detail = "65%", fraction = 0.65},
	{label = "  leaked", color = "warn", value = "12 MB", detail = "1%", fraction = 0.02},
	{label = "  unused", color = "dim", value = "0 MB", detail = "0%"},
}
local STAT_SIZE = Vec2(420, 150)
local CODE = "local speed = 4\n\nfunction OnUpdate(self, dt)\n\tself.Owner.transform:Rotate(speed * dt)\nend"

local function curve_height(height)
	return {GrowWidth = 1, MinSize = Vec2(0, height), MaxSize = Vec2(0, height), FitHeight = false}
end

local function new_curves()
	return {
		{Text = "all", Color = Color(1, 1, 1, 1), Points = {{0, 0}, {0.3, 0.16}, {0.7, 0.84}, {1, 1}}},
		{Text = "red", Color = Color(1, 0.35, 0.3, 1)},
		{Text = "green", Color = Color(0.35, 1, 0.45, 1), Points = {{0, 0.1}, {1, 0.9}}},
		{Text = "blue", Color = Color(0.4, 0.6, 1, 1)},
	}
end

local function new_markup()
	local markup = Markup.New()
	markup:SetEditable(false)
	markup:AddString(
		"<color=0.4,0.8,1>Alice</color>: the wind crystal is behind the falls\n<color=1,0.5,0.4>Bob</color>: bring ethers\nselect this text with the mouse",
		true
	)
	return markup
end

return {
	Name = "editors",
	Section = "Data",
	Order = 20,
	View = react.Component(
		||-> do
			local curves = react.UseMemo(new_curves, {})
			local markup = react.UseMemo(new_markup, {})
			return kit.Page{
				Title = "Editors",
				Description = "The larger widgets the editors and debug windows are made of: curves, tone curves, stat tables, logs and code.",
			}{
				kit.Section{
					Title = "Curve editor",
					Description = "Double click adds a key, right click a key for its menu.",
				}{
					ui.CurveEditor{
						Value = {Keys = {{0, 0}, {0.25, 2.2}, {0.6, 1.2, "smooth"}, {1, 0}}},
						layout = curve_height(330),
					},
				},
				kit.Section{Title = "Tone curve"}{ui.ToneCurve{Curves = curves}},
				kit.Section{
					Title = "Stat tables",
					Description = "Rows of label, value, detail and a bar, in plain and timeline layout.",
				}{
					kit.Wrap{
						ui.StatTable{Size = STAT_SIZE, Rows = STAT_ROWS},
						ui.StatTable{Size = STAT_SIZE, Rows = STAT_ROWS, Timeline = true},
					},
				},
				kit.Section{Title = "Log"}{
					ui.MarkupPanel{
						Markup = markup,
						ContentPadding = theme.active:GetSize("S"),
						layout = curve_height(90),
					},
				},
				kit.Section{Title = "Code"}{
					ui.TextEdit{Text = CODE, Multiline = true, ScrollY = true, layout = curve_height(110)},
					kit.Group{
						ui.Button{
							Text = "Open the code editor",
							Mode = "outline",
							OnClick = ||->Panel.World:Ensure(
								import("goluwa/render2d/ui/widgets/code_editor.lua"){Key = "GalleryCodeEditor", Code = CODE}
							),
						},
					},
				},
			}
		end
	),
}
