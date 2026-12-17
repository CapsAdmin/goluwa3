local Entity = import("goluwa/entities/entity.lua")
local commands = import("goluwa/cli/commands.lua")
local event = import("goluwa/event.lua")
local physics = import("goluwa/physics.lua")
local vfs = import("goluwa/vfs.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local render3d = RENDER_3D and import("goluwa/render3d/render3d.lua")
local npcs = import("lua/npcs.lua")
local sounds = import("lua/sounds.lua")
local fmod_events = import("lua/crysis_loader/fmod_events.lua")
local boids = {}
boids.Kinds = {}

do
	local names_of = table.weak("k")

	local function resolve(sets)
		local source = names_of[sets]
		local resolved = false

		for role, name in pairs(source.names) do
			local fmod_event = rawget(sets, role) == nil and fmod_events.Get(name)

			if fmod_event then
				rawset(
					sets,
					role,
					{
						Paths = fmod_event.Paths,
						Gain = sounds.SPLToVolume(source.level) * fmod_event.Volume,
						Pitch = 2 ^ fmod_event.Pitch,
					}
				)
				resolved = true
			end
		end

		if resolved then setmetatable(sets, nil) end
	end

	local meta = {
		__index = function(sets, role)
			resolve(sets)
			return rawget(sets, role)
		end,
	}

	function boids.CrysisSounds(names, level)
		local sets = setmetatable({}, meta)
		names_of[sets] = {names = {Idle = names.Idle, Scared = names.Scared, Death = names.Die}, level = level}
		return sets
	end

	function boids.ResolveSounds(name)
		local sets = npcs.Definitions[name].Sounds

		if sets then resolve(sets) end
	end
end

function boids.Register(name, info)
	if info.Sounds then
		info.Sounds = boids.CrysisSounds(info.Sounds, info.SoundLevel)
	end

	boids.Kinds[name] = true
	return npcs.Register(name, info)
end

local NATURAL = "Sounds/environment:random_oneshots_natural:"
boids.Register(
	"chicken",
	{
		Model = "Objects/Characters/animals/Birds/chicken/chicken.chr",
		Motor = "ground",
		CryClass = "Chickens",
		Sounds = {
			Idle = NATURAL .. "chicken_cluck",
			Scared = NATURAL .. "chicken_run",
			Die = NATURAL .. "chicken_dies",
		},
		SoundLevel = 80,
		ClipSpeed = 0.37,
		MinSpeed = 0.8,
		MaxSpeed = 2.5,
		Size = Vec3(0.3, 0.45, 0.7),
		Center = Vec3(0, 0.25, -0.08),
		Mass = 2,
	}
)
boids.Register(
	"turtle",
	{
		Model = "Objects/Characters/animals/turtle/turtle.chr",
		Motor = "ground",
		Reaction = "freeze",
		CryClass = "Turtles",
		Sounds = {
			Idle = NATURAL .. "turtle_idle",
			Scared = NATURAL .. "turtle_scared",
			Die = NATURAL .. "turtle_scared",
		},
		SoundLevel = 70,
		ClipSpeed = 0.055,
		MinSpeed = 0.1,
		MaxSpeed = 0.15,
		MaxClipRate = 3,
		TurnRate = 1,
		Size = Vec3(0.6, 0.3, 0.8),
		Center = Vec3(0, 0.15, 0),
		Health = 20,
		Mass = 5,
	}
)
boids.Register(
	"crab",
	{
		Model = "Objects/Characters/animals/crab/crab.chr",
		Motor = "ground",
		CryClass = "Crabs",
		Sounds = {
			Idle = NATURAL .. "crab_idle",
			Scared = NATURAL .. "crab_scared",
			Die = NATURAL .. "crab_idle",
		},
		SoundLevel = 60,
		AnimSpeed = 2,
		MinSpeed = 1,
		MaxSpeed = 2,
		AvoidWater = false,
		Size = Vec3(0.5, 0.25, 0.45),
		Center = Vec3(0, 0.13, 0),
		Mass = 2,
	}
)
boids.Register(
	"plover",
	{
		Model = "Objects/Characters/animals/Birds/plover/Plover.chr",
		Motor = "ground",
		CryClass = "Plover",
		Sounds = {
			Idle = NATURAL .. "sandpiper_idle",
			Scared = NATURAL .. "sandpiper_scared",
			Die = NATURAL .. "sandpiper_scared",
		},
		SoundLevel = 75,
		AnimSpeed = 0.5,
		MinSpeed = 0.5,
		MaxSpeed = 2.5,
		Size = Vec3(0.16, 0.3, 0.5),
		Center = Vec3(0, 0.3, -0.05),
	}
)
boids.Register(
	"frog",
	{
		Motor = "hop",
		Model = "Objects/Characters/animals/frog/frog.chr",
		CryClass = "Frogs",
		Sounds = {
			Idle = NATURAL .. "frog_idle",
			Scared = NATURAL .. "frog_scared",
			Die = NATURAL .. "frog_idle",
		},
		SoundLevel = 70,
		WalkClip = "frog_walk_01",
		IdleClips = {"frog_idle_01"},
		MinSpeed = 2,
		MaxSpeed = 4,
		ScareDistance = 3,
		Size = Vec3(0.3, 0.2, 0.5),
		Center = Vec3(0, 0.05, 0.07),
	}
)
boids.Register(
	"bird",
	{
		Motor = "fly",
		Reaction = "ignore",
		Model = "Objects/Characters/animals/Birds/tern/tern.chr",
		CryClass = "Birds",
		WalkClip = "fly_loop",
		AnimSpeed = 0.17,
		MinSpeed = 2,
		MaxSpeed = 5,
		HeightMin = 20,
		HeightMax = 40,
		KeepHeight = 10,
		Align = 1,
		Cohesion = 0.7,
		Separation = 20,
		AttractMin = 1,
		AttractMax = 7,
		Size = Vec3(1.4, 0.2, 0.65),
		Center = Vec3(0, 0, 0),
	}
)
boids.Register(
	"fish",
	{
		Motor = "swim",
		Model = "Objects/Characters/animals/fish/reef_fish01.cgf",
		CryClass = "Fish",
		MinSpeed = 1,
		MaxSpeed = 2,
		HeightMin = 0,
		HeightMax = 20,
		RandomAccel = 2,
		Align = 0.7,
		Cohesion = 1,
		Separation = 3,
		AttractMin = 3,
		AttractMax = 20,
		FieldOfView = 100,
		ScareDistance = 10,
		VisibilityDistance = 80,
		Size = Vec3(0.05, 0.2, 0.32),
		Center = Vec3(0, 0, 0.12),
		Health = 1,
	}
)

function boids.GetNames()
	local names = {}

	for name in pairs(boids.Kinds) do
		names[#names + 1] = name
	end

	table.sort(names)
	return names
end

function boids.Spawn(kind, position, count, radius, settings)
	assert(
		boids.Kinds[kind],
		"unknown boid " .. kind .. ", they are " .. table.concat(boids.GetNames(), ", ")
	)
	return Entity.New{
		Name = kind .. " flock",
		transform = {Position = position},
		npc_spawner = {
			Kind = kind,
			Count = count or 10,
			Radius = radius or 10,
			Settings = settings or {},
		},
	}
end

commands.Add("boids_spawn=string,number|nil", function(kind, count)
	local camera = render3d.GetCamera()
	local origin = camera:GetPosition()
	local forward = camera:GetRotation():GetForward()
	local hit = physics.RayCast(origin, forward, 30)
	boids.Spawn(kind, hit and hit.position or origin + forward * 5, count)
end)

do
	local function number(group, key)
		return group and tonumber(group[key])
	end

	function boids.SettingsFromCryProperties(properties)
		local boid = properties.Boid or {}
		local movement = properties.Movement
		local flocking = properties.Flocking
		local options = properties.Options
		local model = boid.object_Model ~= "" and boid.object_Model or nil
		local flocking_enabled = flocking and flocking.bEnableFlocking ~= "0"
		return {
			Model = model and (vfs.FindMixedCasePath((model:gsub("\\", "/"))) or model),
			Scale = number(boid, "Size"),
			ScaleRandom = number(boid, "SizeRandom"),
			MinSpeed = number(movement, "SpeedMin"),
			MaxSpeed = number(movement, "SpeedMax"),
			HeightMin = number(movement, "HeightMin"),
			HeightMax = number(movement, "HeightMax"),
			OriginFactor = number(movement, "FactorOrigin"),
			KeepHeight = number(movement, "FactorHeight"),
			AvoidLand = number(movement, "FactorAvoidLand"),
			RandomAccel = number(movement, "FactorRandomAcceleration"),
			AnimSpeed = number(movement, "MaxAnimSpeed"),
			Align = flocking and (flocking_enabled and number(flocking, "FactorAlign") or 0),
			Cohesion = number(flocking, "FactorCohesion"),
			Separation = number(flocking, "FactorSeparation"),
			AttractMin = number(flocking, "AttractDistMin"),
			AttractMax = number(flocking, "AttractDistMax"),
			FieldOfView = number(flocking, "FieldOfViewAngle"),
			VisibilityDistance = number(options, "VisibilityDist"),
			ObstacleAvoidance = options and options.bObstacleAvoidance and options.bObstacleAvoidance ~= "0",
			AvoidWater = options and options.bAvoidWater and options.bAvoidWater ~= "0",
		}
	end
end

event.AddListener("CryEntity", "boids", function(entity)
	for name in pairs(boids.Kinds) do
		local info = npcs.Definitions[name]

		if info.CryClass == entity.class then
			local boid = entity.properties.Boid or {}
			local options = entity.properties.Options or {}

			if options.bActivate == "0" then return end

			boids.ResolveSounds(name)

			return {
				npc_spawner = {
					Kind = name,
					Count = tonumber(boid.nCount) or 10,
					Radius = tonumber(options.Radius) or 10,
					Settings = boids.SettingsFromCryProperties(entity.properties),
				},
			}
		end
	end
end)

return boids
