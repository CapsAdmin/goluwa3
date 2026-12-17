local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local event = import("goluwa/event.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local damage = import("lua/damage.lua")
local fluid = import("goluwa/physics/fluid.lua")
local AIController = import("lua/components/ai_controller.lua")
local npcs = import("lua/npcs.lua")
local boids = import("lua/boids.lua")
boids.Register(
	"test_animal",
	{
		Motor = "ground",
		ClipSpeed = 0.4,
		MinSpeed = 0.8,
		MaxSpeed = 2.5,
		Size = Vec3(0.3, 0.4, 0.6),
		Center = Vec3(0, 0.2, 0),
	}
)

local function create_box(position, size)
	return Entity.New{
		transform = {Position = position, Scale = size},
		rigid_body = {
			MotionType = "static",
			WorldGeometry = true,
			Shape = BoxShape.New(Vec3(1, 1, 1)),
		},
	}
end

local function create_actor(position)
	local actor = Entity.New{
		ComponentSet = {"transform", "player_controller", "character_movement", "health"},
		transform = {Position = position},
		player_controller = {Source = "queue"},
	}
	actor.character_movement:TeleportTo(position)
	return actor
end

local function run(spawner, seconds)
	for _ = 1, seconds * 60 do
		physics.UpdateFixed(1 / 60)

		if spawner then spawner:OnUpdate() end

		AIController.UpdateKinematic(1 / 60)
	end
end

local function spawn(kind, position, count, radius, settings)
	local spawner = boids.Spawn(kind, position, count, radius, settings).npc_spawner
	run(spawner, 0.1)
	return spawner, spawner:GetSpawned()
end

local function spawn_on_ground(count, radius)
	create_box(Vec3(0, -0.5, 0), Vec3(60, 1, 60))
	physics.UpdateFixed(1 / 60)
	return spawn("test_animal", Vec3(0, 0, 0), count, radius)
end

local function average_distance(animals)
	local sum = 0

	for _, entity in ipairs(animals) do
		local ai = entity.ai_controller
		sum = sum + Vec3(ai.x, 0, ai.z):GetLength()
	end

	return sum / #animals
end

T.TestPhysics("animals spawn on the ground around their spawner", function()
	local _, animals = spawn_on_ground(8, 4)
	T(#animals)["=="](8)

	for _, entity in ipairs(animals) do
		local ai = entity.ai_controller
		T(math.abs(ai.y))["<"](0.01)
		T(Vec3(ai.x, 0, ai.z):GetLength())["<="](4.01)
	end
end)

T.TestPhysics("animals run from a nearby actor", function()
	local spawner, animals = spawn_on_ground(8, 2)
	local before = average_distance(animals)
	create_actor(Vec3(0, 0, 0))
	run(spawner, 2)
	T(average_distance(animals))[">"](before + 1)
end)

T.TestPhysics("panic spreads through a herd beyond where the threat can be seen", function()
	create_box(Vec3(0, -0.5, 0), Vec3(80, 1, 80))
	physics.UpdateFixed(1 / 60)
	local herd = {}

	for i = 1, 6 do
		herd[i] = npcs.Spawn("test_animal", Vec3(i * 3, 0, 0), 0, {HomeRadius = 30})
		herd[i].ai_controller:SetWander(false)
	end

	local far = herd[6].ai_controller
	create_actor(Vec3(0, 0, 0))
	local spread = false

	for _ = 1, 60 do
		run(nil, 1 / 60)

		if far.Fear > 0.5 and Vec3(far.x, 0, far.z):GetLength() > 5 then
			spread = true
		end
	end

	T(spread)["=="](true)
end)

T.TestPhysics("hurting an animal scares the ones that hear it", function()
	local spawner, animals = spawn_on_ground(6, 3)
	local victim = animals[1]
	damage.Deal(victim, {Damage = 1, Position = victim.transform:GetPosition()})
	run(spawner, 0.2)
	local scared = 0

	for _, entity in ipairs(animals) do
		if entity.ai_controller.Fear > 0.5 then scared = scared + 1 end
	end

	T(scared)["=="](#animals)
end)

T.TestPhysics("animals do not walk through walls", function()
	local spawner, animals = spawn_on_ground(8, 1.5)
	create_box(Vec3(2, 0.5, 0), Vec3(0.3, 1, 30))
	create_actor(Vec3(-3, 0, 0))
	run(spawner, 5)

	for _, entity in ipairs(animals) do
		T(entity.ai_controller.x)["<"](2)
	end
end)

T.TestPhysics("an animal told to go somewhere walks there", function()
	create_box(Vec3(0, -0.5, 0), Vec3(60, 1, 60))
	physics.UpdateFixed(1 / 60)
	local ai = npcs.Spawn("test_animal", Vec3(0, 0, 0), 0).ai_controller
	ai:MoveTo(Vec3(6, 0, 4))

	for _ = 1, 600 do
		if not ai:IsMoving() then break end

		run(nil, 1 / 60)
	end

	T(ai:IsMoving())["=="](false)
	T(Vec3(ai.x, 0, ai.z):Distance(Vec3(6, 0, 4)))["<"](1)
end)

T.TestPhysics("a killed animal becomes a physics body and leaves its spawner", function()
	local spawner, animals = spawn_on_ground(3, 2)
	local entity = animals[1]
	damage.Deal(entity, {Damage = 100, Position = entity.transform:GetPosition()})
	run(spawner, 0.1)
	T(#spawner:GetSpawned())["=="](2)
	T(entity.rigid_body:GetMotionType())["=="]("dynamic")
end)

T.TestPhysics("birds fly within their height band around their spawner", function()
	create_box(Vec3(0, -0.5, 0), Vec3(200, 1, 200))
	physics.UpdateFixed(1 / 60)
	local spawner, birds = spawn("bird", Vec3(0, 0, 0), 10, 10, {Model = ""})
	run(spawner, 20)
	T(#birds)["=="](10)

	for _, entity in ipairs(birds) do
		local ai = entity.ai_controller
		T(ai.y)[">"](5)
		T(ai.y)["<"](60)
		T(Vec3(ai.x, 0, ai.z):GetLength())["<"](80)
		T(ai.speed)[">="](2)
	end
end)

T.TestPhysics("a gunshot scatters birds", function()
	create_box(Vec3(0, -0.5, 0), Vec3(200, 1, 200))
	physics.UpdateFixed(1 / 60)
	local spawner, birds = spawn("bird", Vec3(0, 0, 0), 10, 10, {Model = ""})
	run(spawner, 5)
	local shooter = Entity.New{transform = {Position = Vec3(0, 0, 0)}}
	local before = 0

	for _, entity in ipairs(birds) do
		before = before + Vec3(entity.ai_controller.x, entity.ai_controller.y, entity.ai_controller.z):GetLength()
	end

	event.Call("WeaponFired", NULL, shooter)
	run(spawner, 0.3)
	local afraid = 0

	for _, entity in ipairs(birds) do
		if entity.ai_controller:GetMood() == "afraid" then afraid = afraid + 1 end
	end

	T(afraid)[">"](#birds / 2)
	run(spawner, 2)
	local after = 0

	for _, entity in ipairs(birds) do
		after = after + Vec3(entity.ai_controller.x, entity.ai_controller.y, entity.ai_controller.z):GetLength()
	end

	T(after)[">"](before)
end)

T.TestPhysics("fish stay under the water surface and above the bottom", function()
	create_box(Vec3(0, -10.5, 0), Vec3(200, 1, 200))
	fluid.SetOceanLevel(0)
	physics.UpdateFixed(1 / 60)
	local spawner, fish = spawn("fish", Vec3(0, -5, 0), 12, 5, {Model = ""})
	run(spawner, 10)
	fluid.SetOceanLevel(nil)
	T(#fish)["=="](12)

	for _, entity in ipairs(fish) do
		T(entity.ai_controller.y)["<"](0)
		T(entity.ai_controller.y)[">"](-10)
	end
end)

T.TestPhysics("frogs hop and land on the ground", function()
	create_box(Vec3(0, -0.5, 0), Vec3(60, 1, 60))
	physics.UpdateFixed(1 / 60)
	local spawner, frogs = spawn("frog", Vec3(0, 0, 0), 5, 2, {Model = ""})
	local start = {}

	for i, entity in ipairs(frogs) do
		start[i] = Vec3(entity.ai_controller.x, 0, entity.ai_controller.z)
	end

	create_actor(Vec3(0, 0, 0))
	run(spawner, 3)
	local moved = 0

	for i, entity in ipairs(frogs) do
		local ai = entity.ai_controller

		if ai.on_ground then T(math.abs(ai.y))["<"](0.01) end

		if (Vec3(ai.x, 0, ai.z) - start[i]):GetLength() > 0.5 then moved = moved + 1 end
	end

	T(moved)[">"](0)
end)

T.Test("Crysis flock archetype properties become spawner settings", function()
	local settings = boids.SettingsFromCryProperties{
		Boid = {nCount = "20", object_Model = "", Size = "1.2", SizeRandom = "0.2"},
		Movement = {
			SpeedMin = "2.5",
			SpeedMax = "10",
			HeightMin = "5",
			HeightMax = "40",
			MaxAnimSpeed = "0.15",
		},
		Flocking = {
			bEnableFlocking = "0",
			FactorAlign = "20",
			FactorCohesion = "40",
			FieldOfViewAngle = "120",
		},
		Options = {VisibilityDist = "100", bObstacleAvoidance = "0"},
	}
	T(settings.Model)["=="](nil)
	T(settings.Scale)["=="](1.2)
	T(settings.MinSpeed)["=="](2.5)
	T(settings.HeightMax)["=="](40)
	T(settings.AnimSpeed)["=="](0.15)
	T(settings.Align)["=="](0)
	T(settings.Cohesion)["=="](40)
	T(settings.ObstacleAvoidance)["=="](false)
	T(settings.VisibilityDistance)["=="](100)
end)

T.TestPhysics("animals that cannot be frightened are not pushed away from an actor next to them", function()
	local spawner, animals = spawn_on_ground(8, 2)

	for i, entity in ipairs(animals) do
		if i % 2 == 0 then entity.ai_controller:SetFearCap(0) end
	end

	create_actor(Vec3(0, 0, 0))
	run(spawner, 0.5)

	for i, entity in ipairs(animals) do
		local ai = entity.ai_controller
		local push = Vec3(ai.flee_ax, ai.flee_ay, ai.flee_az):GetLength()

		if i % 2 == 0 then
			T(push)["=="](0)
			T(ai:GetMood())["=="]("calm")
		else
			T(push)[">"](0)
		end
	end
end)
