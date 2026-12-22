local Vec2 = import("goluwa/structs/vec2.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local kit = import("addons/ui_gallery/lua/gallery_kit.lua")
local STATES = {"idle", "hovered", "pressed", "active", "disabled"}
local BUTTON = Vec2(118, 30)
local LABEL = {MinSize = Vec2(76, 0), MaxSize = Vec2(76, 0), GrowWidth = 0, FitWidth = false}

-- holds a state the mouse would normally give
local function force(state, target)
	return |panel|-> do
		if not panel then return end

		panel = target and target(panel) or panel

		if state == "hovered" or state == "pressed" then panel:SetState("hovered", true) end

		if state == "pressed" then panel:SetState("pressed", true) end
	end
end

local function get_box(checkable)
	return checkable:GetChildren()[1]
end

local function button(state, props)
	return ui.Button(
		table.merge(
			{
				Key = state,
				Ref = force(state),
				Text = state,
				Active = state == "active",
				Disabled = state == "disabled",
				layout = {MinSize = BUTTON, MaxSize = BUTTON},
			},
			props
		)
	)
end

local function row(label, children)
	return kit.Group{
		ui.Text{Key = "label", Text = label, Color = "text_disabled", IgnoreMouseInput = true, layout = LABEL},
		react.Fragment{Key = "cells"}{children},
	}
end

local function button_row(label, props)
	return row(label, list.map(STATES, |state|->button(state, props)))
end

return {
	Name = "states",
	Section = "Foundations",
	Order = 50,
	View = react.Component(
		||->kit.Page{
			Title = "States",
			Description = "Every control held in every state side by side, without a mouse, to compare themes and to look for states that cannot be told apart.",
		}{
			kit.Section{Title = "Buttons"}{
				button_row("filled", {Mode = "filled"}),
				button_row("positive", {Mode = "filled", ButtonColor = "positive"}),
				button_row("negative", {Mode = "filled", ButtonColor = "negative"}),
				button_row("outline", {Mode = "outline"}),
				button_row("text", {Mode = "text"}),
				button_row("tab", {Mode = "tab"}),
				button_row("menu", {Mode = "menu"}),
				button_row("icon", {Mode = "filled", Icon = "settings"}),
			},
			kit.Section{Title = "Menu items"}{
				kit.Group{
					list.map(
						{"idle", "hovered", "pressed", "selected", "disabled"},
						|state|->ui.MenuItem{
							Key = state,
							Ref = force(state),
							Text = state,
							Icon = "folder",
							Selected = state == "selected",
							Disabled = state == "disabled",
							layout = {GrowWidth = 0, MinSize = Vec2(130, 0), MaxSize = Vec2(130, 0)},
						}
					),
				},
			},
			kit.Section{Title = "Checkboxes, radio buttons and sliders"}{
				row(
					"off",
					list.map({"idle", "hovered", "disabled"}, |state|->ui.Checkbox{Key = state, Ref = force(state, get_box), Text = state, Disabled = state == "disabled"})
				),
				row(
					"on",
					list.map({"idle", "hovered", "disabled"}, |state|->ui.Checkbox{Key = state, Ref = force(state, get_box), Text = state, Value = true, Disabled = state == "disabled"})
				),
				row(
					"radio",
					list.map({"idle", "hovered", "disabled"}, |state|->ui.RadioButton{Key = state, Ref = force(state, get_box), Text = state, Value = true, Disabled = state == "disabled"})
				),
				list.map(
					{"idle", "hovered"},
					|state|->row(
						state,
						list.map(
							{0, 0.35, 1},
							|value|->ui.Slider{Key = value, Ref = force(state), Value = value, Min = 0, Max = 1, layout = {GrowWidth = 1}}
						)
					)
				),
			},
			kit.Section{Title = "Frames by emphasis"}{
				kit.Group{
					list.map(
						{0, 1, 2, 3},
						|emphasis|->ui.Frame{Key = emphasis, Emphasis = emphasis, Padding = "L", layout = {GrowWidth = 1, FitHeight = true}}{
							ui.Text{Text = "emphasis " .. emphasis, IgnoreMouseInput = true},
						}
					),
				},
			},
		}
	),
}
