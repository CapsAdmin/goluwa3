local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
import("lua/components/character_movement.lua")
import("addons/game/lua/autorun/characters.lua")
import("addons/fishingmod/lua/autorun/fishing.lua")
local fishing = import("lua/fishing.lua")

local function tick(seconds)
	for _ = 1, seconds * 60 do
		physics.UpdateFixed(1 / 60)
		system.SetElapsedTime(system.GetElapsedTime() + 1 / 60)
		event.Call("Update", 1 / 60)
	end
end

local function create_ground()
	return Entity.New{
		transform = {Position = Vec3(0, -0.5, 0)},
		rigid_body = {Shape = BoxShape.New(Vec3(80, 1, 80)), MotionType = "static"},
	}
end

local function create_seagull(position)
	return Entity.New{
		transform = {Position = position},
		prefab = {Path = "fishing_seagull"},
	}
end

local function create_player(position)
	local player = Entity.New{
		ComponentSet = {
			"transform",
			"player_controller",
			"character_movement",
			"character_pose",
			"health",
		},
		transform = {Position = position:Copy()},
		player_controller = {Source = "queue"},
		health = {Health = 1000, MaxHealth = 1000},
	}
	player.player_controller.cmd.mode = "walk"
	player.character_movement:TeleportTo(position)
	return player
end

local function flat_distance(a, b)
	local offset = a.transform:GetPosition() - b.transform:GetPosition()
	offset.y = 0
	return offset:GetLength()
end

T.TestPhysics("a seagull takes bait from beside a player's feet and flies off with it", function()
	create_ground()
	local player = create_player(Vec3(0, 0, 0))
	local bait = fishing.Create("fishing_chinese", Vec3(0.6, 0.3, 0), {Size = 1})
	local seagull = create_seagull(Vec3(6, 3, 0))
	local taken

	for _ = 1, 30 do
		tick(0.5)

		if seagull.bird.Carried == bait then taken = true end

		if taken and flat_distance(seagull, player) > 8 then break end
	end

	T(taken)["=="](true)
	T(flat_distance(seagull, player))[">"](8)
end)

T.TestPhysics("a gunshot sends seagulls on the ground up into the air", function()
	create_ground()
	local seagulls = {}

	for i = 1, 3 do
		seagulls[i] = create_seagull(Vec3(i, 0.3, 0))
	end

	tick(3)
	local before = 0

	for _, seagull in ipairs(seagulls) do
		before = math.max(before, seagull.transform:GetPosition().y)
	end

	T(before)["<"](1)
	event.Call("WeaponFired", NULL, Entity.New{transform = {Position = Vec3(2, 0, 6)}})
	local highest = 0

	for _ = 1, 4 do
		tick(0.5)

		for _, seagull in ipairs(seagulls) do
			highest = math.max(highest, seagull.transform:GetPosition().y)
		end
	end

	T(highest)[">"](before + 1.5)
end)
