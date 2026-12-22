local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Skeleton = import("goluwa/render3d/animation/skeleton.lua")
local Rig = import("goluwa/render3d/animation/rig.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Ang3 = import("goluwa/structs/ang3.lua")
local render = import("goluwa/render/render.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local Y = vertex_layout.GetFloatOffset("position") + 1
local ffi = require("ffi")

local function create_skeleton()
	return Skeleton.New{
		BoneNames = {"root", "arm"},
		Parents = {-1, 0},
		BindLocal = ffi.new("float[14]", {0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 1}),
		InverseBind = ffi.new(
			"float[24]",
			{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 1, 0, -1, 0, 0, 1, 0}
		),
	}
end

local function create_part()
	local poly = Polygon3D.New()
	shapes.BuildCube(poly, 0.5, 1.0)
	poly:Upload()
	local count = poly.mesh.vertex_buffer:GetVertexCount()
	local skin = {
		BoneIndices = ffi.new("uint8_t[?]", count * 4),
		BoneWeights = ffi.new("float[?]", count * 4),
	}

	for i = 0, count - 1 do
		skin.BoneIndices[i * 4] = 1
		skin.BoneWeights[i * 4] = 1
	end

	poly.Skin = skin
	local clone = poly:CloneDynamic()
	return poly,
	clone,
	{
		bind_vertex_buffer = poly.mesh.vertex_buffer,
		vertex_buffer = clone.mesh.vertex_buffer,
		skin = skin,
	}
end

T.Test3D("rig moves bones with matrices in local and model space", function(draw)
	local skeleton = create_skeleton()
	local poly, clone, part = create_part()
	local rig = Rig.New(skeleton, {part})
	local bind = ffi.cast("float*", poly.mesh.vertex_buffer.data)
	rig:SetPose(skeleton:NewPose())
	T(select(2, rig:GetBone("arm"):GetTranslation()))["=="](1)
	rig:SetBone("arm", Matrix44():SetTranslation(0, 0.5, 0), "local")
	rig:Update()
	draw()
	render.GetDevice():WaitIdle()
	local skinned = ffi.cast("float*", clone.mesh.vertex_buffer:GetBuffer():Map())
	T(math.abs(skinned[Y] - (bind[Y] + 0.5)))["<"](1e-4)
	T(math.abs(select(2, rig:GetBone("arm"):GetTranslation()) - 1.5))["<"](1e-5)
	rig:ClearBone("arm")
	rig:SetBone("arm", Matrix44():SetTranslation(2, 0, 0), "model")
	local x, y = rig:GetBone("arm"):GetTranslation()
	T(x)["=="](2)
	T(y)["=="](0)
	rig:ClearBones()
	rig:SetBone("root", Matrix44():SetTranslation(1, 0, 0), "model")
	x, y = rig:GetBone("arm"):GetTranslation()
	T(math.abs(x - 1))["<"](1e-5)
	T(math.abs(y - 1))["<"](1e-5)
	rig:ClearBones()
	rig:SetBone("root", Matrix44():SetAngles(Ang3(0, 0, math.pi / 2)), "local")
	x, y = rig:GetBone("arm"):GetTranslation()
	T(math.abs(y))["<"](1e-5)
	T(math.abs(math.abs(x) - 1))["<"](1e-5)
	T(pcall(rig.SetBone, rig, "nobody", Matrix44(), "local"))["=="](false)
	T(pcall(rig.SetBone, rig, "arm", Matrix44(), "world"))["=="](false)
	rig:Remove()
end)

T.Test3D("bone_pose moves the bones of an animated entity by name", function()
	local skeleton = create_skeleton()
	local poly = Polygon3D.New()
	shapes.BuildCube(poly, 0.5, 1.0)
	poly:Upload()
	local count = poly.mesh.vertex_buffer:GetVertexCount()
	poly.Skin = {
		BoneIndices = ffi.new("uint8_t[?]", count * 4),
		BoneWeights = ffi.new("float[?]", count * 4),
	}
	local entity = Entity.New{Name = "posed"}
	entity:AddComponent("transform")
	entity:AddComponent("visual")
	local child = Entity.New{Name = "posed_primitive", Parent = entity}
	child:AddComponent("transform")
	local primitive = child:AddComponent("visual_primitive")
	primitive:SetPolygon3D(poly)
	primitive:SetMaterial(Material.New{})
	entity.visual.Skeleton = skeleton
	local animator = entity:AddComponent("animator")
	local bone_pose = entity:AddComponent("bone_pose")
	T(#bone_pose:GetBoneNames())["=="](0)
	animator:Bind(skeleton)
	bone_pose:Update()
	T(#bone_pose:GetBoneNames())["=="](2)

	local function arm_height()
		return select(2, animator:GetRig():GetBone("arm"):GetTranslation())
	end

	-- the bones it changes are a list, one entry a bone
	bone_pose:SetBones{{Bone = "arm", Position = {0, 0.25, 0}}}
	T(bone_pose:GetBonePosition("arm").y)["=="](0.25)
	T(math.abs(arm_height() - 1.25))["<"](1e-5)
	animator:Bind(skeleton)
	bone_pose:Update()
	T(math.abs(arm_height() - 1.25))["<"](1e-5)
	-- an entry that is off leaves the bone alone, and so does taking it out of the list
	bone_pose:SetBones{{Bone = "arm", Position = {0, 0.25, 0}, Enabled = false}}
	T(math.abs(arm_height() - 1))["<"](1e-5)
	-- what something drives is under what the list says
	bone_pose:SetBoneTransforms{arm = {0, 0.5, 0, 0, 0, 0, 1}}
	T(math.abs(arm_height() - 1.5))["<"](1e-5)
	bone_pose:SetBonePosition("arm", Vec3(0, 0.25, 0))
	T(#bone_pose:GetBones())["=="](1)
	T(bone_pose:GetBones()[1].Enabled)["=="](false)
	bone_pose:SetBones{{Bone = "arm", Position = {0, 0.25, 0}}}
	T(math.abs(arm_height() - 1.25))["<"](1e-5)
	bone_pose:ClearBones()
	T(math.abs(arm_height() - 1))["<"](1e-5)
	T(#bone_pose:GetBones())["=="](0)
	-- putting the bones back after something cleared them is not news to whoever shows the properties
	bone_pose:SetBones{{Bone = "arm", Position = {0, 0.25, 0}}}
	local told = 0
	local remove = bone_pose:AddPropertyListener(function(_, key)
		if key == "DynamicProperties" then told = told + 1 end
	end)
	animator:GetRig():ClearBones()
	bone_pose:Reapply()
	bone_pose:Update()
	T(math.abs(arm_height() - 1.25))["<"](1e-5)
	T(told)["=="](0)

	if type(remove) == "function" then remove() end

	bone_pose:ClearBones()
	-- entries an entity is made with are there once it is
	local made = Entity.New{Name = "posed_made", transform = {}, bone_pose = {Bones = {{Bone = "arm", Scale = {2, 2, 2}}}}}
	T(made.bone_pose:GetBoneEntry("arm") ~= nil)["=="](true)
	made:Remove()
	animator:Unbind()
	entity:Remove()
end)
