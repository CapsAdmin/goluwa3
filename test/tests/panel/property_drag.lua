local T = import("test/environment.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Entity = import("goluwa/entities/entity.lua")
local system = import("goluwa/system.lua")
local timer = import("goluwa/timer.lua")
local PropertyEditor = import("goluwa/render2d/ui/widgets/property_editor.lua")

-- a visual with an own material, and the rows of that as the material panel shows them
local function open()
	local entity = Entity.New{Name = "property_drag"}
	entity:AddComponent("transform")
	local visual = entity:AddComponent("visual")
	visual:SetMaterialConfig{Roughness = 0.5}
	local editor = PropertyEditor{
		OnGetProperties = function(object)
			return object:GetMaterialRows()
		end,
	}
	editor:SetObject(visual)
	return editor, visual, entity
end

-- what was put off to the next frame
local function next_frame()
	system.SetElapsedTime(system.GetElapsedTime() + 0.1)
	timer.UpdateTimers()
end

local function press(control)
	local from = system.GetWindow():GetMousePosition():Copy()
	control:OnMouseInput("button_1", true, Vec2())
	return function(y)
		control:OnGlobalMouseMove(from - Vec2(0, y))
	end
end

-- one that others need, so they come when it is not 0
local function find_needed(visual)
	local count = #visual:GetMaterialRows()

	for _, row in ipairs(visual:GetMaterialRows()) do
		if row.type == "number" and row.get(visual) == 0 then
			row.set(visual, 1)
			local other = #visual:GetMaterialRows()
			row.set(visual, 0)

			if other > count then return visual:GetGUID() .. "/properties/" .. row.key end
		end
	end
end

T.Test2D("a number that is dragged stays while other rows come with it, and they are there once it is let go of", function()
	local editor, visual, entity = open()
	local key = find_needed(visual)
	local window = system.GetWindow()
	next_frame()
	local control = editor._row_infos[key].editor_panel
	local count = table.count(editor._row_infos)
	local move = press(control)
	move(100)
	T(control:IsDragging())["=="](true)
	T(window:GetMouseTrapped())["=="](true)
	next_frame()
	T(control:IsValid())["=="](true)
	T(control:IsDragging())["=="](true)
	control:OnGlobalMouseInput("button_1", false, Vec2())
	next_frame()
	T(window:GetMouseTrapped())["=="](false)
	T(table.count(editor._row_infos))[">"](count)
	editor:Remove()
	entity:Remove()
end)

T.Test2D("a number that is removed while it is dragged gives the mouse back", function()
	local editor, visual, entity = open()
	local window = system.GetWindow()
	local control = editor._row_infos[visual:GetGUID() .. "/properties/MaterialConfig.Roughness"].editor_panel
	press(control)(100)
	T(window:GetMouseTrapped())["=="](true)
	editor:Remove()
	T(window:GetMouseTrapped())["=="](false)
	entity:Remove()
end)
