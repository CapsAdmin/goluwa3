local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local foliage = import("lua/foliage/foliage.lua")
import("lua/saved_views.lua").SetScene()
local UP = Vec3(0, 1, 0)
local GOLDEN = math.rad(137.5)
local CLUMPS = {
	Vec3(-5, 0, -7),
	Vec3(1.5, 0, -10),
	Vec3(7, 0, -7.5),
	Vec3(-9, 0, -14),
	Vec3(4, 0, -16),
	Vec3(11, 0, -14),
	Vec3(-3, 0, -20),
	Vec3(8.5, 0, -22),
}
local LONE = {
	Vec3(-1, 0, -5),
	Vec3(3.5, 0, -6),
	Vec3(-6.5, 0, -11),
	Vec3(10, 0, -10.5),
	Vec3(0, 0, -15),
}

if _G.banana_grove then _G.banana_grove:Remove() end

local root = Entity.New{Name = "banana_grove", Parent = Entity.World}
root:AddComponent("transform")
_G.banana_grove = root
shapes.Box{
	Name = "banana_grove_ground",
	Parent = root,
	Position = Vec3(0, -1, -10),
	Size = Vec3(80, 2, 80),
	Material = shapes.Material{Color = Color(0.5, 0.5, 0.5, 1), Roughness = 0.9, Metallic = 0},
	RigidBody = {MotionType = "static", Friction = 0.8, Restitution = 0},
}
local rng = foliage.Random.New(11)
local count = 0

local function plant(position, maturity, lean_away)
	count = count + 1
	local path = ("models/foliage/banana_grove/%d.lua"):format(count)
	foliage.RegisterModel(path, "banana", {seed = count, maturity = math.floor(maturity * 100 + 0.5) / 100})
	local rotation = QuatFromAxis(rng:Next() * math.pi * 2, UP)

	if lean_away then
		local axis = UP:GetCross(lean_away):GetNormalized()
		rotation = QuatFromAxis(math.rad(rng:Range(4, 12)), axis) * rotation
	end

	local ent = Entity.New{Name = path, Parent = root}
	ent:AddComponent("transform"):SetPosition(position)
	ent.transform:SetRotation(rotation)
	ent:AddComponent("visual"):SetModelPath(path)
end

for _, center in ipairs(CLUMPS) do
	plant(center, rng:Range(0.85, 1))
	local spin = rng:Next() * math.pi * 2

	for i = 1, rng:Int(1, 2) do
		local angle = spin + i * GOLDEN
		local out = Vec3(math.cos(angle), 0, math.sin(angle))
		plant(center + out * rng:Range(0.5, 0.9), rng:Range(0.5, 0.8), out)
	end

	for i = 1, rng:Int(2, 4) do
		local angle = spin + (i + 3) * GOLDEN + rng:Range(-0.3, 0.3)
		local out = Vec3(math.cos(angle), 0, math.sin(angle))
		plant(center + out * rng:Range(0.4, 0.85), rng:Range(0.12, 0.35), out)
	end
end

for _, position in ipairs(LONE) do
	plant(position, rng:Range(0.15, 0.45))
end

local cam = render3d.GetCamera()
cam:SetPosition(Vec3(1, 1.7, 2))
cam:SetAngles(Deg3(-5, 0, 0))
local rig = Entity.World:GetKeyed("player_camera_rig")

if rig and rig:IsValid() then
	rig.character_movement:SetEyePosition(cam:GetPosition())
	rig.player_input:SyncFromCamera(cam)
end

return root
