local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local editor_history = import("lua/editor_history.lua")
local drag_tool = import("lua/drag_tool.lua")

-- what is dragged is the size of a transform, by 1 each time it is moved
local function new_target(entity)
	local target = {
		component = entity.transform,
		Name = "size",
		Property = "Size",
		IsValid = function()
			return true
		end,
	}

	function target:Update() end

	function target:Snapshot()
		return self.component:GetSize()
	end

	function target:Restore(size, component)
		component:SetSize(size)
	end

	function target:IsSame(a, b)
		return a == b
	end

	function target:Press(ray)
		return {
			at = ray.origin + ray.direction,
			IsValid = function()
				return true
			end,
			Move = function()
				entity.transform:SetSize(entity.transform:GetSize() + 1)
			end,
			Release = function() end,
			GetName = function()
				return "size"
			end,
			GetTexts = function()
				return {}
			end,
		}
	end

	return target
end

T.Test3D("each drag is a step to undo and a reset goes back to where it started", function()
	local entity = Entity.New{Name = "dragged", Parent = Entity.World, transform = {}}
	local history = editor_history.history
	history:Clear()
	drag_tool.held = true
	drag_tool.Start(new_target(entity))

	local function drag(count)
		drag_tool.Press(Vec2(10, 10), {})

		for _ = 1, count do
			drag_tool.Move(Vec2(10, 10))
		end

		drag_tool.Release()
	end

	drag(2)
	drag(3)
	-- nothing was changed
	drag(0)
	T(entity.transform:GetSize())["=="](6)
	-- right after each other, and still two
	T(#history:GetEntries())["=="](2)
	history:Undo()
	T(entity.transform:GetSize())["=="](3)
	T(drag_tool.IsActive(entity.transform))["=="](true)
	history:Redo()
	drag_tool.Reset()
	T(entity.transform:GetSize())["=="](1)
	history:Undo()
	T(entity.transform:GetSize())["=="](6)
	T(drag_tool.Stop())["=="](true)
	T(drag_tool.Stop())["=="](false)
	drag_tool.held = nil
	entity:Remove()
	history:Clear()
end)
