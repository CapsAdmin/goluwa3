local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local Armature = import("goluwa/entities/components/armature.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local picker = import("lua/picker.lua")
local PropertyEditor = import("goluwa/render2d/ui/widgets/property_editor.lua")
Armature.RegisterSkeleton("bone_pick_test", {{"root"}, {"head", "root"}, {"hand", "root"}})

T.Test3D("clicking a bone in bone pick mode picks the one under the mouse", function()
	local camera = render3d.GetCamera()
	local character = Entity.New{
		transform = {Position = camera:GetPosition() + camera:GetRotation():GetForward() * 5},
		armature = {Skeleton = "bone_pick_test"},
	}
	character.armature:SetBone("head", Matrix44():Identity():SetTranslation(0, 1, 0), "model")
	character.armature:SetBone("hand", Matrix44():Identity():SetTranslation(1, 0, 0), "model")
	local part = Entity.New{Parent = character, transform = {}}
	local points = picker.GetBonePoints(part.transform)
	T(#points)["=="](3)
	local picked
	picker.Start{
		mode = "bone",
		transform = part.transform,
		on_pick = function(name)
			picked = name
		end,
	}
	local width, height = render2d.GetSize()

	for _, point in ipairs(points) do
		if point.Name == "hand" then
			system.GetWindow():SetMousePosition(camera:WorldPositionToScreen(point.Position, width, height))
		end
	end

	event.CallUpdate(0.016)
	event.Call("MouseInput", "button_1", true)
	T(picked)["=="]("hand")
	T(picker.IsActive())["=="](false)
	character:Remove()
end)

T.Test2D("the Attachment row has a button that asks for a bone and sets what was picked", function()
	local character = Entity.New{transform = {}, armature = {Skeleton = "bone_pick_test"}}
	local part = Entity.New{Parent = character, transform = {}}
	local editor = PropertyEditor{}
	editor:SetObject(part)
	local button

	for _, child in ipairs(editor:GetChildrenList()) do
		if child.Type == "panel_icon_button" and child:GetIcon() == "target" then
			button = child
		end
	end

	local asked, target
	local remove = event.AddListener("PickObject", "bone_pick_test", function(what, callback, options)
		asked = what
		target = options.target
		callback("hand")
	end)
	button:CallLocalEvent("OnClick")
	remove()
	T(asked)["=="]("bone")
	T(target)["=="](part.transform)
	T(part.transform:GetAttachment())["=="]("hand")
	editor:Remove()
	character:Remove()
end)
