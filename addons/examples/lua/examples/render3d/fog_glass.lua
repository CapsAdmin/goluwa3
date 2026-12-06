local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local commands = import("goluwa/cli/commands.lua")
local shell = import("lua/examples/render3d/fog_scenes/shell.lua")
import("lua/saved_views.lua").SetScene()

if _G.fog_glass then _G.fog_glass:Remove() end

local root = Entity.New{Name = "fog_glass", Parent = Entity.World}
root:AddComponent("transform")
_G.fog_glass = root
local W, H, D = 10, 4, 12
local wall = shell.Matte(0.5)

local function glass(color, extra)
	local config = {
		Color = color,
		Roughness = 0.02,
		Metallic = 0,
		Refraction = 1,
		IndexOfRefraction = 1.52,
	}

	for k, v in pairs(extra or {}) do
		config[k] = v
	end

	return Material.FromConfig(config)
end

local pane = {RefractionThickness = 0.02}
shell.Box(root, "floor", Vec3(0, -0.1, 0), Vec3(W, 0.2, D), wall)
shell.Box(root, "ceiling", Vec3(0, H + 0.1, 0), Vec3(W, 0.2, D), wall)
shell.Box(root, "back", Vec3(0, H / 2, -D / 2 - 0.1), Vec3(W, H, 0.2), wall)
shell.Box(root, "front", Vec3(0, H / 2, D / 2 + 0.1), Vec3(W, H, 0.2), wall)
shell.Box(root, "left", Vec3(-W / 2 - 0.1, H / 2, 0), Vec3(0.2, H, D), wall)
shell.Box(root, "right", Vec3(W / 2 + 0.1, H / 2, 0), Vec3(0.2, H, D), wall)
shell.Box(root, "table", Vec3(0, 0.45, -2), Vec3(3, 0.9, 1.2), shell.Matte(0.3))

for _, bottle in ipairs{
	{-1.0, Color(0.25, 0.7, 0.3, 1)},
	{-0.35, Color(0.85, 0.5, 0.15, 1)},
	{0.3, Color(0.95, 0.95, 0.95, 1)},
	{0.95, Color(0.3, 0.45, 0.9, 1)},
} do
	shapes.Capsule{
		Name = "bottle",
		Parent = root,
		Position = Vec3(bottle[1], 1.25, -2),
		Radius = 0.14,
		Height = 0.7,
		Material = glass(bottle[2]),
		RigidBody = {MotionType = "static"},
	}
end

shell.Box(
	root,
	"window",
	Vec3(1.6, 1.8, 0.5),
	Vec3(2.0, 2.2, 0.02),
	glass(Color(0.9, 0.95, 0.92, 1), pane)
)
-- a white board under a strong spot stands in for a sunlit window: a lit surface the fog glows around, which an emitter is not
shell.Box(
	root,
	"lit_board",
	Vec3(-1.5, 2.0, -D / 2 + 0.02),
	Vec3(1.2, 1.6, 0.02),
	shell.Matte(0.9)
)
local board_spot = Entity.New{Name = "board_spot", Parent = root}
board_spot:AddComponent("transform"):SetPosition(Vec3(-1.5, 2.0, -D / 2 + 1.0))
board_spot.transform:SetRotation(QuatDeg3(0, 180, 0))
local spot = board_spot:AddComponent("light_spot")
spot:SetColor(Color(1, 0.95, 0.85, 1))
spot:SetLumen(20000)
spot:SetInnerCone(40)
spot:SetOuterCone(60)
spot:SetSourceRadius(0.05)
shell.Box(
	root,
	"blue_panel",
	Vec3(-3.2, 2.2, -D / 2 + 0.03),
	Vec3(0.3, 0.4, 0.02),
	shell.Emissive(Color(0.2, 0.4, 1, 1), 400)
)
shapes.Box{
	Name = "blue_sign",
	Parent = root,
	Position = Vec3(-2.4, 2.2, -D / 2 + 0.05),
	Size = Vec3(0.3, 0.4, 0.02),
	Material = Material.FromConfig{
		Color = Color(0.2, 0.4, 1, 1),
		Additive = true,
		Translucent = true,
		EmissiveMultiplier = Color(1, 1, 1, 40),
	},
	RigidBody = false,
}
local stained = shell.Box(
	root,
	"stained_pane",
	Vec3(-1.2, 2.0, -3.6),
	Vec3(2.4, 4, 0.02),
	glass(Color(0.9, 0.15, 0.1, 1), pane)
)
stained.visual:SetVisible(false)
local lamp = Entity.New{Name = "lamp", Parent = root}
lamp:AddComponent("transform"):SetPosition(Vec3(0, 2.2, -4.2))
local light = lamp:AddComponent("light_point")
light:SetColor(Color.FromKelvin(3000))
light:SetLumen(300)
light:SetSourceRadius(0.05)
local fog = Entity.New{Name = "room_fog", Parent = root}
fog:AddComponent("transform"):SetPosition(Vec3(0, H / 2, 0))
local volume = fog:AddComponent(
	"fluid_volume",
	{
		Simulation = "procedural",
		Medium = "fog",
		Density = 0.15,
		Fill = 1,
		Size = Vec3(W, H, D),
		EdgeSoftness = 0.5,
		Resolution = 32,
		Raymarch = false,
		Floor = false,
		Obstacles = false,
		Pushers = false,
		EmitLight = false,
	}
)

commands.Add("fog_glass_density=number[0.15]", function(density)
	volume:SetDensity(density)
end)

commands.Add("fog_glass_stained", function()
	stained.visual:SetVisible(not stained.visual:GetVisible())
end)

commands.Add("fog_glass_lamp=number[300]", function(lumen)
	light:SetLumen(lumen)
end)

commands.Add("fog_glass_window=number[20000]", function(lumen)
	spot:SetLumen(lumen)
end)

shell.SetNight(2476, 3000)
shell.Spawn(root, Vec3(0, 0, 3.2), 0)
