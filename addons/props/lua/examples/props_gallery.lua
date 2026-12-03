local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local props = import("lua/props/props.lua")
local gallery = import("lua/procedural/gallery.lua")
import("lua/saved_views.lua").SetScene()

if _G.props_gallery then _G.props_gallery:Remove() end

local root = Entity.New{Name = "props_gallery", Parent = Entity.World}
root:AddComponent("transform")
_G.props_gallery = root
local _, _, far_z = gallery.Spawn(props, props.gallery_blocks, root, Vec3(0, 0, -2))
shapes.Box{
	Name = "props_gallery_ground",
	Parent = root,
	Position = Vec3(0, -0.5, far_z / 2),
	Size = Vec3(30, 1, -far_z + 10),
	Material = Material.FromConfig{Color = Color(0.3, 0.3, 0.3, 1), Roughness = 0.9, Metallic = 0},
	RigidBody = {MotionType = "static", Friction = 0.8, Restitution = 0},
}
local cam = render3d.GetCamera()
cam:SetPosition(Vec3(0, 2, 4))
cam:SetAngles(Deg3(-20, 0, 0))
return root
