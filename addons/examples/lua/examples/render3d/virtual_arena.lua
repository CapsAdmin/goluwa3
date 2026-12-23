local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local Random = import("goluwa/math/random.lua")
local arena = import("lua/examples/render3d/virtual_arena/models.lua")
local shell = import("lua/examples/render3d/fog_scenes/shell.lua")
import("lua/saved_views.lua").SetScene()

if _G.virtual_arena then _G.virtual_arena:Remove() end

local root = Entity.New{Name = "virtual_arena", Parent = Entity.World}
root:AddComponent("transform")
_G.virtual_arena = root
local FLOOR_RADIUS = 50
local DOME_RADIUS = 110
local FENCE_RADIUS = 47.5
local FENCE_PIECES = 50
local BEAMS = 18
local WALLS = 11
local CLUSTERS = 50
local HEXAGONS = 64
local BEAM_COLOR = Color(0.62, 1, 0.8, 1)
local KEY_COLOR = Color(0.38, 0.74, 1, 1)
local rand = Random.New("virtual_arena")
local floating = {}

local function place(model, position, rotation, scale, solid)
	local ent = Entity.New{Name = model:match("([^/]+)%.lua$"), Parent = root}
	local transform = ent:AddComponent("transform")
	transform:SetPosition(position)
	transform:SetRotation(rotation or QuatDeg3(0, 0, 0))

	if scale then transform:SetScale(Vec3(scale, scale, scale)) end

	ent:AddComponent("visual"):SetModelPath(model)

	if solid then
		local body = ent:AddComponent("rigid_body")
		body:SetMotionType("static")
		body:SetShapeModelPath(model)
	end

	return ent
end

local function variant(category, name)
	return arena.GetModelPath(category, name .. "_" .. rand:Int(1, arena.VARIANTS))
end

-- a point around the arena and the yaw that turns the +z side of a model there toward the middle
local function around(degrees, radius, y)
	local angle = math.rad(degrees)
	return Vec3(math.sin(angle) * radius, y, math.cos(angle) * radius), degrees + 180
end

local function spot(name, position, rotation, color, lumen, inner, outer, radius)
	local ent = Entity.New{Name = name, Parent = root}
	ent:AddComponent("transform"):SetPosition(position)
	ent.transform:SetRotation(rotation)
	local light = ent:AddComponent("light_spot")
	light:SetColor(color)
	light:SetLumen(lumen)
	light:SetInnerCone(inner)
	light:SetOuterCone(outer)
	light:SetSourceRadius(radius)
	return light
end

place(arena.GetModelPath("arena", "floor"), Vec3(0, 0, 0), nil, nil, true)
place(arena.GetModelPath("arena", "dome"), Vec3(0, 0, 0)).visual:SetCastShadows(false)

for i = 1, FENCE_PIECES do
	local position, yaw = around(i / FENCE_PIECES * 360, FENCE_RADIUS, 0)
	place(variant("fence", "skyline"), position, QuatDeg3(0, yaw, 0), nil, true)
	-- a taller and looser row behind it, standing below the edge of the floor
	position, yaw = around((i + 0.5) / FENCE_PIECES * 360, FENCE_RADIUS + rand:Range(8, 14), -3)
	place(
		variant("fence", "skyline"),
		position,
		QuatDeg3(0, yaw + rand:Range(-15, 15), 0),
		rand:Range(1.5, 2.3)
	)
end

for i = 1, BEAMS do
	local degrees = (i + rand:Range(-0.25, 0.25)) / BEAMS * 360
	spot(
		"beam",
		around(degrees, FENCE_RADIUS + 4, -0.5),
		QuatDeg3(90 + rand:Range(-3, 3), degrees, 0),
		BEAM_COLOR,
		rand:Range(0.5, 1.3) * 400000,
		6,
		17,
		0.4
	)
end

for i = 1, WALLS do
	local position, yaw = around((i + rand:Range(-0.3, 0.3)) / WALLS * 360, rand:Range(60, 74), -2)
	place(
		variant("decoration", "wall"),
		position,
		QuatDeg3(0, yaw + rand:Range(-35, 35), 0),
		rand:Range(0.9, 1.35)
	)
end

for i = 1, CLUSTERS do
	-- the golden angle spreads them evenly without a visible pattern
	-- and nothing floats right over the lamps of the beams, where it would only be a white spot
	local inside = rand:Next() < 0.3
	local radius = inside and rand:Range(30, 42) or rand:Range(62, 88)
	-- high enough over the floor to stay out of the way
	local position = around(i * 137.508, radius, (inside and 26 or 11) + rand:Range(0, 1) ^ 1.4 * 45)
	floating[i] = {
		entity = place(
			variant("decoration", "cubes"),
			position,
			QuatDeg3(0, rand:Range(0, 360), 0),
			rand:Range(0.7, 1.3)
		),
		position = position,
		yaw = rand:Range(0, 360),
		speed = rand:Range(0.6, 2) * (rand:Next() < 0.5 and 1 or -1),
		phase = rand:Range(0, math.pi * 2),
	}
end

for i = 1, HEXAGONS do
	local height = 0.1 + 0.88 * (i - 0.5) / HEXAGONS
	local pitch = math.deg(math.asin(height))
	local degrees = i * 137.508
	local flat = math.cos(math.rad(pitch)) * (DOME_RADIUS - 2)
	local position, yaw = around(degrees, flat, height * (DOME_RADIUS - 2))
	place(
		variant("decoration", "hexagons"),
		position,
		QuatDeg3(0, yaw, 0) * QuatDeg3(pitch, 0, 0),
		rand:Range(0.6, 1.25)
	)
end

spot("key", Vec3(12, 75, 18), QuatDeg3(-90, 0, 0), KEY_COLOR, 4000000, 34, 48, 3)
local mist = Entity.New{Name = "mist", Parent = root}
mist:AddComponent("transform"):SetPosition(Vec3(0, 1.5, 0))
mist:AddComponent(
	"fluid_volume",
	{
		Simulation = "procedural",
		Medium = "fog",
		Size = Vec3(150, 9, 150),
		Resolution = 96,
		Density = 0.03,
		Fill = 0.35,
		NoiseScale = 9,
		NoiseAmount = 1,
		HeightFalloff = 1,
		EdgeSoftness = 0.2,
		Raymarch = false,
		Floor = false,
		Obstacles = false,
		Pushers = false,
		EmitLight = false,
	}
)
local motes = Entity.New{Name = "motes", Parent = root}
motes:AddComponent("transform"):SetPosition(Vec3(0, 9, 0))
local emitter = motes:AddComponent("particle_emitter_gpu")
emitter:SetShape("box")
emitter:SetShapeSize(Vec3(80, 18, 80))
emitter:SetMaxParticles(1500)
emitter:SetRate(150)
emitter:SetLifetime({5, 9})
emitter:SetSpeed({0.05, 0.4})
emitter:SetSpread(180)
emitter:SetGravityScale(0)
emitter:SetFlow(0.6)
emitter:SetSize(0.018)
emitter:SetLit(false)
emitter:SetEmissive(500)
emitter:SetColor{
	Keys = {
		{0, Color(0.6, 0.95, 1, 0)},
		{0.2, Color(0.6, 0.95, 1, 1)},
		{0.8, Color(0.6, 0.95, 1, 1)},
		{1, Color(0.6, 0.95, 1, 0)},
	},
}

event.AddListener("Update", "virtual_arena", function()
	if not root:IsValid() then
		atmosphere.SetGroundFogScaleHeight(nil)
		return event.destroy_tag
	end

	local time = system.GetElapsedTime()

	for _, info in ipairs(floating) do
		info.entity.transform:SetPlacement(
			info.position + Vec3(0, math.sin(time * 0.2 + info.phase) * 0.8, 0),
			QuatDeg3(0, info.yaw + time * info.speed, 0)
		)
	end
end)

render3d.SetOceanEnabled(false)
shell.SetNight(450, 20000)
atmosphere.SetGroundFogScaleHeight(35)
shell.Spawn(root, Vec3(0, 0.05, 20), 0)
