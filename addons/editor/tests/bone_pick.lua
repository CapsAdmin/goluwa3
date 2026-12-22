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

T.Test2D("a bone pose's list adds the bone that is picked and an entry's bone can be picked anew", function()
	local Vec3 = import("goluwa/structs/vec3.lua")
	local entity = Entity.New{bone_pose = {}}
	local bone_pose = entity.bone_pose

	-- stands in for a posed model
	function bone_pose:GetBoneNames()
		return {"arm", "head"}
	end

	function bone_pose:GetBonePoints()
		return {{Name = "arm", Position = Vec3(0, 1, 0)}, {Name = "head", Position = Vec3(0, 2, 0)}}
	end

	local editor = PropertyEditor{}
	editor:SetObject(entity)

	local function click(icon)
		local button

		for _, child in ipairs(editor:GetChildrenList()) do
			if child.Type == "panel_icon_button" and child:GetIcon() == icon then
				button = child
			end
		end

		T(button ~= nil)["=="](true)
		button:CallLocalEvent("OnClick")
	end

	local pick = "arm"
	local target
	local remove = event.AddListener("PickObject", "bone_pick_test", function(what, callback, options)
		target = options.target
		callback(pick)
	end)
	click("plus")
	T(target)["=="](bone_pose)
	T(#bone_pose:GetBones())["=="](1)
	T(bone_pose:GetBones()[1].Bone)["=="]("arm")
	-- a bone has one entry
	click("plus")
	T(#bone_pose:GetBones())["=="](1)
	pick = "head"
	-- the rows are made again a moment after the list changes
	editor:SetObject(entity)
	click("target")
	T(bone_pose:GetBones()[1].Bone)["=="]("head")
	remove()
	editor:Remove()
	entity:Remove()
end)

T.Test3D("the gizmo on a bone moves and turns the bone's entry so the bone follows the drag in the world", function()
	local ffi = require("ffi")
	local Vec3 = import("goluwa/structs/vec3.lua")
	local Quat = import("goluwa/structs/quat.lua")
	local Ang3 = import("goluwa/structs/ang3.lua")
	local Skeleton = import("goluwa/render3d/animation/skeleton.lua")
	local bone_editor = import("lua/bone_editor.lua")
	local skeleton = Skeleton.New{
		BoneNames = {"root", "arm"},
		Parents = {-1, 0},
		BindLocal = ffi.new("float[14]", {0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 1}),
		InverseBind = ffi.new(
			"float[24]",
			{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 1, 0, -1, 0, 0, 1, 0}
		),
	}
	-- the entity is turned, so the bone's own axes are not the world's
	local entity = Entity.New{
		transform = {Position = Vec3(3, 0, -2), Rotation = Quat():SetAngles(Ang3(0.4, 1.2, -0.3))},
		visual = {},
		animator = {},
		bone_pose = {Bones = {{Bone = "arm", Angles = {20, -40, 10}}}},
	}
	local bone_pose = entity.bone_pose
	entity.animator:Bind(skeleton)
	bone_pose:Update()

	local function world()
		return entity.animator:GetBoneMatrix("arm"):GetMultiplied(entity.transform:GetWorldMatrix())
	end

	local function position()
		local x, y, z = world():GetTranslation()
		return Vec3(x, y, z)
	end

	bone_editor.SetActive(bone_pose, "arm")
	local target = bone_editor.GetGizmoTarget(entity)
	T(target ~= nil)["=="](true)
	T((target.center - position()):GetLength())["<"](1e-5)
	local before = position()
	local delta = Vec3(0.3, -0.2, 0.5)
	target.BeginDrag("move")
	target.Move(delta)
	target.EndDrag()
	T((position() - (before + delta)):GetLength())["<"](1e-4)
	-- a turn in the world turns the bone by it and leaves it where it is
	local turn = Quat():SetAngles(Ang3(0.7, -0.5, 1.1))
	local facing = world():GetRotation()
	before = position()
	target.BeginDrag("rotate")
	target.Rotate(turn, before)
	target.EndDrag()
	local expected = turn * facing
	local now = world():GetRotation()
	T(1 - math.abs(expected.x * now.x + expected.y * now.y + expected.z * now.z + expected.w * now.w))["<"](1e-5)
	T((position() - before):GetLength())["<"](1e-4)
	T(#bone_pose:GetBones())["=="](1)
	-- another entity's gizmo is not on the bone, and the bone is let go of
	local other = Entity.New{transform = {}}
	T(bone_editor.GetGizmoTarget(other))["=="](nil)
	T(bone_editor.GetActive())["=="](nil)
	other:Remove()
	entity.animator:Unbind()
	entity:Remove()
end)
