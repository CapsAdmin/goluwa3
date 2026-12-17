local T = import("test/environment.lua")
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local steam = import("goluwa/steam/steam.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Material = import("goluwa/render3d/material/material.lua")
local transform = import("goluwa/entities/components/transform.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Rect = import("goluwa/structs/rect.lua")
local Color = import("goluwa/structs/color.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local fs = import("goluwa/filesystem/fs.lua")
local width = 512
local height = 512
local Entity = import("goluwa/entities/entity.lua")
local tasks = import("goluwa/tasks.lua")
local system = import("goluwa/system.lua")
local vfs = import("goluwa/vfs.lua")

T.Pending("mdl rendering", function(draw)
	steam.MountSourceGame("gmod")
	tasks.WaitAll(15)
	local cam = render3d.GetCamera()
	cam:SetPosition(Vec3(0, 0.68, 3))
	cam:SetRotation(Quat(0, 0, 0, 1))
	cam:SetFOV(math.rad(30))
	local sun = Entity.New{
		transform = {
			Rotation = Quat(0.5, 0, 0, -1),
		},
		light_sun = {
			Color = Color(1, 1, 1),
			Intensity = 10,
		},
	}
	local ent = Entity.New({Name = "mdl"})
	ent:AddComponent("transform")
	ent:AddComponent("visual")
	ent.visual:SetModelPath("models/player/combine_super_soldier.mdl")
	ent.transform:SetRotation(Quat(0, -1, 0, 1))
	tasks.WaitAll(15)
	draw()
	T.AssertAlbedoPixel{
		pos = {256, 256},
		color = function(r, g, b, a)
			return r > 0 and g > 0 and b > 0
		end,
		msg = "mdl center should be non-black",
	}
	T.AssertAlbedoPixel{
		pos = {170, 300},
		color = function(r, g, b, a)
			T(r)["<"](0.01)
			T(g)["<"](0.01)
			T(b)["<"](0.01)
			return true
		end,
		msg = "gap between arm and leg should hit the skybox, not be corrupt",
	}
	ent.visual:SetModelPath("models/player/alyx.mdl")
	ent.transform:SetRotation(Quat(0, -1, 0, 1))
	tasks.WaitAll(15)
	draw()
	T.AssertAlbedoPixel{
		pos = {256, 256},
		color = function(r, g, b, a)
			return r > 0 and g > 0 and b > 0
		end,
		msg = "mdl center should be non-black",
	}
	T.AssertAlbedoPixel{
		pos = {170, 300},
		color = function(r, g, b, a)
			T(r)["<"](0.01)
			T(g)["<"](0.01)
			T(b)["<"](0.01)
			return true
		end,
		msg = "gap between arm and leg should hit the skybox, not be corrupt",
	}
	ent:Remove()
	sun:Remove()
end)

T.Test("mdl eyeballs come out in model space as engine units", function()
	if not T.HasGmod() then return T.Unavailable("gmod content not mounted") end

	local meta = import("lua/codecs/mdl.lua").Decode(vfs.Read("models/player/alyx.mdl"))
	local eyeballs = meta.bodypart_models[1][1].eyeballs
	T(#eyeballs)["=="](2)

	for _, eye in ipairs(eyeballs) do
		T(eye.radius)[">"](0.005)
		T(eye.radius)["<"](0.02)
		T(eye.origin[2])[">"](1)
		T(math.abs(eye.origin[3]))["<"](0.05)
		T(eye.forward[1])[">"](0.9)
	end

	T(eyeballs[1].origin[3] * eyeballs[2].origin[3])["<"](0)
end)

T.Test("mdl ragdoll models report a solid per physics bone placed at its bone", function()
	if not T.HasGmod() then return T.Unavailable("gmod content not mounted") end

	local model_loader = import("goluwa/render3d/model/loader.lua")
	local loaded

	model_loader.LoadModel("models/props_junk/cardboard_box002a_gib01.mdl", function(data)
		loaded = data
	end)

	T.WaitUntil(function()
		return loaded ~= nil
	end)

	local ragdoll = loaded.physics.ragdoll
	T(ragdoll ~= nil)["=="](true)
	T(#ragdoll.solids)["=="](6)
	T(#ragdoll.constraints)["=="](5)
	T(ragdoll.solids[1].bone)["=="]("root")
	T(ragdoll.solids[2].bone)["=="]("flap02")
	T(ragdoll.solids[2].bone_position.y)["~"](0.3076, 1e-3)
	T(#ragdoll.solids[2].children)["=="](1)
end)

T.Test("mdl ragdoll solids no bone names go with the bone of their own name", function()
	if not T.HasGmod() then return T.Unavailable("gmod content not mounted") end

	local model_loader = import("goluwa/render3d/model/loader.lua")
	local loaded

	model_loader.LoadModel("models/shield_scanner.mdl", function(data)
		loaded = data
	end)

	T.WaitUntil(function()
		return loaded ~= nil
	end)

	local solids = loaded.physics.ragdoll.solids
	T(#solids)["=="](7)

	for _, solid in ipairs(solids) do
		T(solid.bone:lower())["=="](solid.name:lower())
	end
end)

T.Test("mdl models without ragdoll constraints have no ragdoll data", function()
	if not T.HasGmod() then return T.Unavailable("gmod content not mounted") end

	local model_loader = import("goluwa/render3d/model/loader.lua")
	local loaded

	model_loader.LoadModel("models/props_c17/oildrum001.mdl", function(data)
		loaded = data
	end)

	T.WaitUntil(function()
		return loaded ~= nil
	end)

	T(loaded.physics.ragdoll)["=="](nil)
end)

local function load_skeleton(path)
	local model_loader = import("goluwa/render3d/model/loader.lua")
	local loaded

	model_loader.LoadModel(path, function(data)
		loaded = data
	end)

	T.WaitUntil(function()
		return loaded ~= nil
	end)

	return loaded.skeleton
end

local function root_of(data)
	return Quat(data[3], data[4], data[5], data[6])
end

T.Test("mdl props unanimated rest in their first sequence, which ragdolls keep only for their animator", function()
	if not T.HasGmod() then return T.Unavailable("gmod content not mounted") end

	-- the toolgun's idle turns its root bone a quarter turn from the bind pose; gmod draws it that way
	local toolgun = load_skeleton("models/weapons/w_toolgun.mdl")
	local idle = toolgun:NewPose():Sample(toolgun.ClipsByName.idle, 0, {}).data
	T(math.abs(root_of(toolgun.BindLocal):Dot(root_of(idle))))[">"](0.9999)
	local kleiner = load_skeleton("models/player/kleiner.mdl")
	local first = kleiner:NewPose():Sample(kleiner.Clips[1], 0, {}).data
	T(math.abs(root_of(kleiner.BindLocal):Dot(root_of(first))))["<"](0.9999)
end)

T.Test("a body built from an mdl keeps its hull where the model draws it, around the model origin", function()
	if not T.HasGmod() then return T.Unavailable("gmod content not mounted") end

	local Entity = import("goluwa/entities/entity.lua")
	local Vec3 = import("goluwa/structs/vec3.lua")
	local entity = Entity.New{
		transform = {Position = Vec3(1, 2, 3)},
		rigid_body = {
			ShapeModelPath = "models/props/cs_assault/moneypalleta.mdl",
			MotionType = "static",
		},
	}

	T.WaitUntil(function()
		return not entity.rigid_body:IsLoadingShapeModel()
	end)

	local bounds = entity.rigid_body:GetBroadphaseAABB()
	T(bounds.min_y)["~"](2, 0.01)
	T(bounds.max_y)["~"](3.23, 0.01)
	entity:Remove()
end)
