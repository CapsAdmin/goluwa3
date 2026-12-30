import("lua/components/head_shape.lua")
local event = import("goluwa/event.lua")
local prefab = import("goluwa/entities/prefab.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local heads = import("lua/body/heads.lua")
local shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
-- the head bone in a head that faces forward with y up, as in worn_fit.lua of source_loader
local HEAD = Quat(0.4353, 0.4353, -0.5572, 0.5572)
-- those of lua/body/generators/head.lua, whose head bone is at the origin
local rotations = {}

for _, name in ipairs(shape.Bodies) do
	rotations["models/body/heads/" .. name .. ".lua"] = HEAD * heads.GetBone(body_skeleton.GetModelBones(name)).rotation:GetConjugated()
end

-- a head that is added in the character editor goes where the one of the character is
event.AddListener("GetModelWornFit", "head", function(path)
	if rotations[path] then return "head", rotations[path], Vec3(0, 0, 0) end
end)

prefab.Register(
		"parts/head",
		{
			info = {Part = true, Label = "head", Icon = "user", Category = "general", Order = 4},
			entities = {
				{
					guid = "root",
					components = {
						visual = {ModelPath = "models/body/heads/female.lua"},
						head_shape = {},
						animator = {},
						eyes = {},
						face_skin = {},
					},
				},
			},
		}
	).builtin = true
