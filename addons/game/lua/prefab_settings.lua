local Vec2 = import("goluwa/structs/vec2.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local prefab_settings = {}
local WIDTH = 420
local HEIGHT = 560
local MARGIN = 24
local mounted
local shown = NULL

local function get_inputs(component)
	return component:GetDynamicProperties()
end

-- the inputs of one prefab instance as editable rows, for a window or the face of a ui_surface
prefab_settings.Rows = react.Component(
	|props|-> do
		local editor = react.UseRef()
		react.UseLayoutEffect(||-> do
			editor.current:SetObject(props.Component)
		end, {props.Component})
		return ui.PropertyEditor{
			Ref = editor,
			OnGetProperties = get_inputs,
			KeyWidth = props.KeyWidth,
			layout = {GrowWidth = 1},
		}
	end
)
local View = react.Component(
	|props|-> do
		local world_size = react.UseMemo(||->Panel.World.transform:GetSize(), {})
		return ui.Window{
			Title = prefab_settings.GetLabel(props.Component):upper(),
			Size = Vec2(WIDTH, HEIGHT),
			Position = Vec2(world_size.x - WIDTH - MARGIN, MARGIN),
			mouse_input = {RequestMouse = true},
			OnClose = prefab_settings.Close,
		}{
			ui.ScrollablePanel{
				ScrollX = false,
				ScrollY = true,
				Padding = "M",
				layout = {GrowWidth = 1, GrowHeight = 1},
			}{prefab_settings.Rows{Component = props.Component}},
		}
	end
)

function prefab_settings.GetLabel(component)
	local name = component.Owner:GetName()

	if name ~= "" then return name end

	return component.definition.info.Label or component.Path
end

function prefab_settings.GetShown()
	return shown
end

function prefab_settings.Close()
	if not mounted then return end

	mounted:Unmount()
	mounted = nil
	shown = NULL
end

function prefab_settings.Open(component)
	prefab_settings.Close()
	shown = component
	mounted = react.Mount(View{Component = component}, Panel.World)
end

function prefab_settings.Toggle(component)
	if shown == component then
		prefab_settings.Close()
	else
		prefab_settings.Open(component)
	end
end

return prefab_settings
