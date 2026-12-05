local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local commands = import("goluwa/cli/commands.lua")
local ies = import("goluwa/render3d/lighting/ies.lua")
local shell = import("lua/examples/render3d/fog_scenes/shell.lua")
import("lua/saved_views.lua").SetScene()

if _G.ies_showcase then _G.ies_showcase:Remove() end

local root = Entity.New{Name = "ies_showcase", Parent = Entity.World}
root:AddComponent("transform")
_G.ies_showcase = root
local WALL_Z = -6
local gray = shell.Matte(0.5)
local housing = Material.FromConfig{Color = Color(0.03, 0.03, 0.03, 1), Roughness = 0.5, Metallic = 0}
local post = Material.FromConfig{Color = Color(0.1, 0.1, 0.11, 1), Roughness = 0.5, Metallic = 0}
shell.Box(root, "floor", Vec3(0, -0.5, 5), Vec3(160, 1, 80), gray)
shell.Box(root, "wall", Vec3(0, 7, WALL_Z - 0.5), Vec3(160, 14, 1), gray)

local function facing_down(c0)
	return QuatDeg3(-90, math.deg(math.atan2(-c0.x, -c0.z)), 0)
end

local function luminaire(file, position, rotation, kelvin)
	local path = "ies/" .. file
	local profile = ies.Load(path)
	local side = math.sqrt(profile.opening_area or 0.01)
	local color = Color.FromKelvin(kelvin)
	local ent = Entity.New{Name = "ies_" .. file, Parent = root}
	ent:AddComponent("transform")
	ent.transform:SetPosition(position)
	ent.transform:SetRotation(rotation)
	local light = ent:AddComponent("light_point")
	light:SetColor(color)
	light:SetProfile(path)
	light:SetLumen(profile.lumens)
	light:SetRange(80)
	light:SetSourceRadius(side / 2)
	local lens = shell.Emissive(color, 1 / (side * side))
	lens:SetEmissiveLight(light)
	shapes.Box{
		Name = "ies_lens",
		Parent = ent,
		Position = Vec3(0, 0, 0.01),
		Size = Vec3(side, side, 0.01),
		Material = lens,
		Collision = false,
		RigidBody = false,
	}
	shapes.Box{
		Name = "ies_housing",
		Parent = ent,
		Position = Vec3(0, 0, 0.09),
		Size = Vec3(side + 0.06, side + 0.06, 0.15),
		Material = housing,
		Collision = false,
		RigidBody = false,
	}
	return ent
end

local function pole(x, z, height)
	local top = height + 0.25
	shell.Box(root, "ies_pole", Vec3(x, top / 2, z + 0.7), Vec3(0.12, top, 0.12), post)
	shell.Box(root, "ies_arm", Vec3(x, top - 0.04, z + 0.35), Vec3(0.06, 0.06, 0.7), post)
end

local TOWARD_WALL = Vec3(0, 0, -1)
local DOWNLIGHT = 5
pole(-35, WALL_Z + 3, DOWNLIGHT)
luminaire(
	"erco_mrc16_10deg_spot.ies",
	Vec3(-35, DOWNLIGHT, WALL_Z + 3),
	facing_down(TOWARD_WALL),
	3000
)
pole(-25, WALL_Z + 1.2, DOWNLIGHT)
luminaire(
	"erco_lightcast_wallwasher.ies",
	Vec3(-25, DOWNLIGHT, WALL_Z + 1.2),
	facing_down(TOWARD_WALL),
	3000
)
pole(-15, WALL_Z + 3, DOWNLIGHT)
luminaire(
	"iris_pinhole_oval45.ies",
	Vec3(-15, DOWNLIGHT, WALL_Z + 3),
	facing_down(TOWARD_WALL),
	2700
)
pole(-5, WALL_Z + 4, DOWNLIGHT)
luminaire(
	"mcgraw_toptier_wq_wide.ies",
	Vec3(-5, DOWNLIGHT, WALL_Z + 4),
	facing_down(TOWARD_WALL),
	4000
)
shell.Box(root, "ies_bollard", Vec3(5, 0.45, WALL_Z + 5), Vec3(0.2, 0.9, 0.2), post)
luminaire(
	"lithonia_bollard_ring.ies",
	Vec3(5, 0.95, WALL_Z + 5),
	facing_down(TOWARD_WALL),
	3000
)
luminaire(
	"ametrix_wall_grazer.ies",
	Vec3(15, 0.06, WALL_Z + 0.25),
	facing_down(TOWARD_WALL),
	3000
)
local ROAD = 8

for i, entry in ipairs{
	{"eoi_compass_crls_type5_4000k.ies", -30, 4000},
	{"eoi_compass_crll_type4_4000k.ies", 0, 4000},
	{"eoi_compass_crls_type3_2700k.ies", 30, 2700},
} do
	pole(entry[2], 16, ROAD)
	luminaire(entry[1], Vec3(entry[2], ROAD, 16), facing_down(TOWARD_WALL), entry[3])
end

commands.Add("ies_showcase_fog=number[100000]", function(visibility)
	shell.SetNight(visibility, 20000)
end)

shell.SetNight(100000, 20000)
shell.Spawn(root, Vec3(0, 0, 34), 0)
