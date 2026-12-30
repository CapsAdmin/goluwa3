local Vec2 = import("goluwa/structs/vec2.lua")
local react = import("goluwa/render2d/ui/react.lua")
local objects = import("goluwa/objects/objects.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local Column = react.Element(import("goluwa/render2d/ui/elements/column.lua"))
local Row = react.Element(import("goluwa/render2d/ui/elements/row.lua"))
local TextEdit = react.Element(import("goluwa/render2d/ui/elements/text_edit.lua"))
local Button = react.Element(import("goluwa/render2d/ui/widgets/button.lua"))
local ScrollablePanel = react.Element(import("goluwa/render2d/ui/elements/scrollable_panel.lua"))
local PropertyEditor = react.Element(import("goluwa/render2d/ui/widgets/property_editor.lua"))
local config_rows = import("goluwa/render3d/material/config_rows.lua")
local editor_history = import("lua/editor_history.lua")
local kit = import("lua/editor_kit.lua")
local ViewerWindow = kit.ViewerWindow
local SEARCH_HEIGHT = 28
local WINDOW_SIZE = Vec2(440, 720)
-- the material of a model or a visual, as the rows of what can be changed of it (its GetMaterialRows): the
-- basics open, the rest in groups that are closed until they hold a change, a search over all of them, and a
-- switch that leaves only what was changed. Target is the component, Property the config the changes are in, Name the material if it is one of several
local MaterialPanel = react.Component(
	|props|-> do
		local target = props.Target
		local filter, set_filter = react.UseState("")
		local changed_only, set_changed_only = react.UseState(false)
		local editor = react.UseRef()
		-- the row it was opened from says how much is changed, which is found out again when this closes
		react.UseResource(
			||->true,
			||-> do
				if target:IsValid() then
					objects.NotifyPropertyListeners(target, {var_name = "DynamicProperties"})
				end
			end,
			{}
		)
		react.UseLayoutEffect(
			||-> do
				if target:IsValid() then editor.current:SetObject(target) end
			end,
			{changed_only}
		)
		return ViewerWindow{
			Title = props.Name and "MATERIAL " .. props.Name:upper() or "MATERIAL",
			Size = WINDOW_SIZE,
			-- beside the view, away from the properties it was opened from
			Position = Vec2(Panel.World.transform:GetSize().x - WINDOW_SIZE.x - 24, 60),
			layout = {FitHeight = false, FitWidth = false},
		}{
			Column{
				layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false, AlignmentX = "stretch"},
			}{
				Row{layout = {GrowWidth = 1, FitHeight = true, ChildGap = 6}}{
					TextEdit{
						Hint = "search every property",
						Wrap = false,
						ScrollX = false,
						ScrollY = false,
						ScrollbarVisible = false,
						Size = Vec2(0, SEARCH_HEIGHT),
						MinSize = Vec2(0, SEARCH_HEIGHT),
						MaxSize = Vec2(0, SEARCH_HEIGHT),
						OnTextChanged = |_,text|->set_filter(text),
						layout = {GrowWidth = 1},
					},
					Button{
						Key = "ChangedOnly",
						Text = changed_only and "changed" or "all",
						Mode = changed_only and "filled" or "outline",
						Tooltip = "show only what was changed",
						OnClick = ||->set_changed_only(not changed_only),
					},
				},
				ScrollablePanel{
					ScrollX = false,
					ScrollY = true,
					Padding = "M",
					layout = {GrowWidth = 1, GrowHeight = 1},
				}{
					PropertyEditor{
						Ref = editor,
						Filter = filter,
						OnGetProperties = function(object)
							local rows = object:GetMaterialRows(props.Name)

							if not changed_only then return rows end

							local config = config_rows.GetConfig(object, props.Property, props.Name) or {}
							local changed = {}

							for _, info in ipairs(rows) do
								if config[info.field] ~= nil then
									changed[#changed + 1] = info
								end
							end

							return changed
						end,
						OnPropertyEdited = |target, info, old_value, new_value, set|->editor_history.RecordProperty(target, info, old_value, new_value, set),
						layout = {GrowWidth = 1},
					},
				},
			},
		}
	end
)
return function(target, property, name)
	return react.OpenWindow(
		"MaterialPanel/" .. target:GetGUID() .. "/" .. (name or ""),
		MaterialPanel,
		{Target = target, Property = property, Name = name}
	)
end
