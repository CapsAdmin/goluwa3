local Vec2 = import("goluwa/structs/vec2.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local radio_stations = import("lua/radio_stations.lua")
local radio_screen = {}
radio_screen.Width = 300
radio_screen.Height = 180
radio_screen.MinLevel = 40
radio_screen.MaxLevel = 90
radio_screen.Options = {}

for i, station in ipairs(radio_stations.List) do
	radio_screen.Options[i] = {Text = station.Name, Value = station.Key}
end

local function label(text, size, color)
	return ui.Text{
		Text = text,
		FontSize = size,
		Color = color,
		IgnoreMouseInput = true,
		layout = {GrowWidth = 1},
	}
end

radio_screen.View = react.Component(
	|props|-> do
		if not props.On then return ui.Column{layout = {GrowWidth = 1, GrowHeight = 1}}{} end

		local station = radio_stations.Find(props.Station)
		return ui.Column{
			layout = {
				GrowWidth = 1,
				GrowHeight = 1,
				Padding = "L",
				ChildGap = "S",
				AlignmentX = "stretch",
				FitHeight = false,
			},
		}{
			ui.Row{layout = {GrowWidth = 1, ChildGap = "S", AlignmentY = "center", FitHeight = true}}{
				ui.Dropdown{
					Options = radio_screen.Options,
					Value = props.Station,
					Text = "station",
					OnSelect = props.OnStation,
					layout = {GrowWidth = 1},
				},
				ui.Button{Icon = "power", OnClick = props.OnPower},
			},
			label((station and station.Genre .. "  ·  " or "") .. props.Status, "M", "text_disabled"),
			label(props.Title or "", "L"),
			ui.Column{layout = {GrowHeight = 1}}{},
			ui.Row{layout = {GrowWidth = 1, ChildGap = "S", AlignmentY = "center", FitHeight = true}}{
				ui.Button{Icon = "chevron_left", OnClick = ||-> props.OnStation(radio_stations.GetNext(props.Station, -1))},
				ui.Button{Icon = "chevron_right", OnClick = ||-> props.OnStation(radio_stations.GetNext(props.Station, 1))},
				ui.Icon{Icon = "sound"},
				ui.Slider{
					Value = props.Level,
					Min = radio_screen.MinLevel,
					Max = radio_screen.MaxLevel,
					OnChange = props.OnLevel,
					layout = {GrowWidth = 1, MinSize = Vec2(80, 24)},
				},
			},
		}
	end
)

return radio_screen
