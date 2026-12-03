local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
import("lua/saved_views.lua").SetScene()
local PATCH = 2.4
local GAP = 0.6
local AGES = {0, 0.5, 1}
local LABEL_DISTANCE = 12

if _G.paving_gallery then _G.paving_gallery:Remove() end

local root = Entity.New{Name = "paving_gallery", Parent = Entity.World}
root:AddComponent("transform")
root:AddComponent("visual")
_G.paving_gallery = root
local names = {}

for name in pairs(props.paving) do
	names[#names + 1] = name
end

table.sort(names)
local labels = {}
local width = #AGES * (PATCH + GAP)

for row, name in ipairs(names) do
	local z = -(row - 1) * (PATCH + GAP) - PATCH / 2 - 2

	for column, age in ipairs(AGES) do
		local x = (column - (#AGES + 1) / 2) * (PATCH + GAP)
		local mesh = MeshBuilder.New()
		mesh:Box(x, 0.01, z, PATCH, 0.02, PATCH, 0, props.paving[name])
		local ent = Entity.New{Name = name .. "_" .. age, Parent = root}
		ent:AddComponent("transform")
		local primitive = ent:AddComponent("visual_primitive")
		primitive:SetPolygon3D(mesh:Build{name = "paving_gallery_patch", static = true})
		primitive:SetMaterial(props.GetMaterial(name, age))
		labels[#labels + 1] = {
			title = ("%s  age %.1f"):format(name:gsub("^paving_", ""), age),
			position = Vec3(x, 0.4, z + PATCH / 2),
		}
	end
end

root.visual:BuildAABB()
local depth = #names * (PATCH + GAP) + 4
shapes.Box{
	Name = "paving_gallery_ground",
	Parent = root,
	Position = Vec3(0, -0.5, -depth / 2),
	Size = Vec3(width + 8, 1, depth + 6),
	Material = Material.FromConfig{Color = Color(0.3, 0.3, 0.3, 1), Roughness = 0.9, Metallic = 0},
	RigidBody = {MotionType = "static", Friction = 0.8, Restitution = 0},
}

event.AddListener("Update", "paving_gallery", function()
	if render2d.IsHudHidden() then return end

	local position = render3d.GetCamera():GetPosition()

	for _, label in ipairs(labels) do
		if (label.position - position):GetLength() < LABEL_DISTANCE then
			debug_draw.DrawText{
				id = "paving_gallery_" .. label.title,
				position = label.position,
				lines = {label.title},
				time = 0.2,
				padding = 6,
				background_alpha = 0.66,
				title_color = Color(0.8, 1, 0.7, 1),
			}
		end
	end
end)

root:CallOnRemove(function()
	event.RemoveListener("Update", "paving_gallery")
end)

local cam = render3d.GetCamera()
cam:SetPosition(Vec3(0, 3.2, 2.5))
cam:SetAngles(Deg3(-35, 0, 0))
local rig = Entity.World:GetKeyed("player_camera_rig")

if rig and rig:IsValid() then
	rig.character_movement:SetEyePosition(cam:GetPosition())
	rig.player_input:SyncFromCamera(cam)
end

return root
