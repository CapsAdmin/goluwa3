local Vec2 = import("goluwa/structs/vec2.lua")
local event = import("goluwa/event.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local ui_surface = import("goluwa/entities/components/ui_surface.lua")
local studio = import("lua/studio/studio.lua")
local prefab_settings = import("lua/prefab_settings.lua")
local panel = {}
panel.Width = 900
panel.Height = 620
local LIST_WIDTH = 270

local function same(a, b)
	if #a ~= #b then return false end

	for i, piece in ipairs(a) do
		if piece ~= b[i] then return false end
	end

	return true
end

local function title(text)
	return ui.Text{Text = text, IgnoreMouseInput = true, Color = "text_disabled", layout = {GrowWidth = 1}}
end

local function entry(text, active, on_click)
	return ui.Button{
		Key = text,
		Text = text,
		Backed = active,
		AlignX = 0,
		OnClick = on_click,
		layout = {GrowWidth = 1},
	}
end

panel.View = react.Component(
	||-> do
		-- what was there when it was last looked at is only for noticing changes, as it can have been removed since
		local _, set_pieces = react.UseState(studio.GetPieces)
		local pieces = studio.GetPieces()
		local selected, set_selected = react.UseState(nil)
		react.UseEffect(
			||-> event.AddListener("Update", {}, ||-> do
				local current = studio.GetPieces()
				set_pieces(|old|-> same(old, current) and old or current)
			end),
			{}
		)
		local _, set_changes = react.UseState(0)
		react.UseEffect(||-> event.AddListener("StudioChanged", {}, ||-> set_changes(|old|-> old + 1)), {})
		local shown = pieces[1]

		for _, piece in ipairs(pieces) do
			if piece == selected then shown = piece end
		end

		local presets, list = {}, {}

		for i, preset in ipairs(studio.presets) do
			presets[i] = entry(preset.Name, studio.current == preset.Name, ||-> studio.Apply(preset.Name))
		end

		for i, piece in ipairs(pieces) do
			list[i] = ui.Button{
				Key = piece.Owner:GetGUID(),
				Text = prefab_settings.GetLabel(piece),
				Backed = piece == shown,
				AlignX = 0,
				OnClick = ||-> set_selected(piece),
				layout = {GrowWidth = 1},
			}
		end

		return ui.Row{
			layout = {
				GrowWidth = 1,
				GrowHeight = 1,
				FitHeight = false,
				Padding = "L",
				ChildGap = "L",
				AlignmentY = "stretch",
			},
		}{
			ui.ScrollablePanel{
				ScrollX = false,
				ScrollY = true,
				layout = {MinSize = Vec2(LIST_WIDTH, 0), MaxSize = Vec2(LIST_WIDTH, 0), GrowHeight = 1},
			}{
				ui.Column{layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XS", AlignmentX = "stretch"}}{
					title("PRESETS"),
					presets,
					title("VIEW"),
					entry("Look through the camera", false, function()
						-- somebody at the panel looks at it through a view of its own
						local engaged = ui_surface.GetEngaged()

						if engaged then engaged:Release() end

						studio.LookThrough()
					end),
					title("ON THE SET"),
					entry(
						studio.subjects and "Remove the model and objects" or "Bring back the model and objects",
						not studio.subjects,
						||-> studio.SetSubjects(not studio.subjects)
					),
					list,
				},
			},
			ui.ScrollablePanel{
				ScrollX = false,
				ScrollY = true,
				layout = {GrowWidth = 1, GrowHeight = 1},
			}{shown and prefab_settings.Rows{Key = shown.Owner:GetGUID(), Component = shown}},
		}
	end
)

return panel
