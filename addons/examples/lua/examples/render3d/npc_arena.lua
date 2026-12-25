-- luajit glw --3d lua ./addons/examples/lua/examples/render3d/npc_arena.lua
-- a closed arena to walk around and fight in: npcs with rolled magic weapons and creatures
-- fight all against all, you included, and whoever dies is replaced. ARENA_NPCS (48) and ARENA_SIZE (80 meters) are read
-- from the environment. You have a rolled copy of every weapon you did not bring. Your saved weapons, xp and level are
-- left as they were
local event = import("goluwa/event.lua")
local physics = import("goluwa/physics.lua")
local players = import("goluwa/network/players.lua")
local shapes = import("goluwa/entities/shapes.lua")
local steam = import("goluwa/steam/steam.lua")
local Entity = import("goluwa/entities/entity.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Color = import("goluwa/structs/color.lua")
steam.MountSourceGame("gmod")
local npcs = import("lua/npcs.lua")
local jrpg = import("lua/jrpg/jrpg.lua")
local battlecam = import("lua/battlecam.lua")
local weapon_stats = import("lua/jrpg/weapon_stats.lua")
local player_inventory = import("lua/player_inventory.lua")
local simulation_lod = import("lua/simulation_lod.lua")
local AIController = import("lua/components/ai_controller.lua")
local NPCS = tonumber(os.getenv("ARENA_NPCS")) or 48
local SIZE = tonumber(os.getenv("ARENA_SIZE")) or 80
local HEIGHT = 12
local WALL = 1
local HALF = SIZE / 2
local MARGIN = 3
local PILLARS = 4
local HEALTH = 200
local CREATURE_EVERY = 4
local SHIELD_EVERY = 5
-- frames
local SPAWN_EVERY = 3
local CAMERA_WAIT = 3
local WEAPONS = {
	"weapon_staff",
	"weapon_sword",
	"weapon_greatsword",
	"weapon_staff",
	"weapon_rapier",
	"weapon_reaper",
	"weapon_shovel",
}
local ONE_HANDED = {weapon_sword = true, weapon_rapier = true}
local PLAIN = {rarity = "common", bonus = 0, names = {}}
local KEY = "npc_arena"
local current = Entity.World:GetKeyed(KEY)

if current and current:IsValid() then current:Remove() end

local root = Entity.New{Key = KEY, Name = KEY, transform = {}}
simulation_lod.MaxSimulated = 1000
local bipeds, creatures, elements = {}, {}, {}

for _, name in ipairs(npcs.GetNames()) do
	local info = npcs.Definitions[name]

	if info.Biped and info.Player and not info.Dummy and info.Sounds then
		bipeds[#bipeds + 1] = name
	elseif not info.Biped and info.Attacks and info.Moveset then
		creatures[#creatures + 1] = name
	end
end

for _, name in ipairs(weapon_stats.Names) do
	if weapon_stats.Statuses[name].Elemental then elements[#elements + 1] = name end
end

do
	local floor = Material.FromConfig{Color = Color(0.35, 0.33, 0.3, 1), Roughness = 0.8, Metallic = 0}
	local walls = Material.FromConfig{Color = Color(0.6, 0.6, 0.62, 1), Roughness = 0.9, Metallic = 0}

	local function box(name, x, y, z, sx, sy, sz, material)
		shapes.Box{
			Name = name,
			Parent = root,
			Position = Vec3(x, y, z),
			Size = Vec3(sx, sy, sz),
			Material = material,
			RigidBody = {MotionType = "static", WorldGeometry = true, Friction = 1},
		}
	end

	local outer = SIZE + WALL * 2
	box("floor", 0, -WALL / 2, 0, outer, WALL, outer, floor)
	box("ceiling", 0, HEIGHT + WALL / 2, 0, outer, WALL, outer, walls)

	for side = -1, 1, 2 do
		box("wall", side * (HALF + WALL / 2), HEIGHT / 2, 0, WALL, HEIGHT, outer, walls)
		box("wall", 0, HEIGHT / 2, side * (HALF + WALL / 2), outer, HEIGHT, WALL, walls)
	end

	for ix = 1, PILLARS do
		for iz = 1, PILLARS do
			box(
				"pillar",
				(ix - (PILLARS + 1) / 2) * SIZE / PILLARS,
				HEIGHT / 2,
				(iz - (PILLARS + 1) / 2) * SIZE / PILLARS,
				2,
				HEIGHT,
				2,
				walls
			)
		end
	end

	for x = -1, 1 do
		for z = -1, 1 do
			Entity.New{
				Name = "arena_light",
				Parent = root,
				transform = {Position = Vec3(x * SIZE / 3, HEIGHT - 1.5, z * SIZE / 3)},
				light_point = {Color = Color(1, 0.95, 0.85, 1), Lumen = 30000},
			}
		end
	end

	-- where you start and come back, a corner that looks at the middle
	for x = -1, 1, 2 do
		for z = -1, 1, 2 do
			local rotation = Quat()
			rotation:SetLookDirection(Vec3(-x, 0, -z):GetNormalized())
			Entity.New{
				Name = "arena_start",
				Parent = root,
				transform = {
					Position = Vec3(x * (HALF - MARGIN), 0.05, z * (HALF - MARGIN)),
					Rotation = rotation,
				},
				spawn_point = {Group = "start"},
			}
		end
	end
end

local function create_roll(index)
	return {
		rarity = weapon_stats.Rarities[4 + index % 4].name,
		bonus = index % 6,
		names = {
			elements[index % #elements + 1],
			weapon_stats.Names[math.random(#weapon_stats.Names)],
		},
	}
end

local fighters = {}
local spawned = 0

local function spawn()
	local index = spawned
	spawned = index + 1
	local creature = index % CREATURE_EVERY == CREATURE_EVERY - 1
	local names = creature and creatures or bipeds
	local x, z

	repeat
		x, z = math.randomf(-HALF + MARGIN, HALF - MARGIN),
		math.randomf(-HALF + MARGIN, HALF - MARGIN)	
	until not physics.Sweep(Vec3(x, 1.5, z), Vec3(0, 0.01, 0), 1)

	local entity = npcs.Spawn(
		names[index % #names + 1],
		Vec3(x, 0.05, z),
		math.randomf(-math.pi, math.pi),
		{
			Faction = AIController.FreeForAll,
			FearCap = 0,
			Health = HEALTH,
		}
	)
	entity:SetParent(root)
	entity.ai_controller:SetAttackRange(SIZE * 2)
	entity.ai_controller:SetPhysicsDistance(SIZE * 4)

	if not creature then
		local weapon = WEAPONS[index % #WEAPONS + 1]
		local holder = entity.weapon_holder
		holder:Equip(holder:Give(weapon, create_roll(index)), "right")

		if ONE_HANDED[weapon] and index % SHIELD_EVERY == 0 then
			holder:Equip(holder:Give("weapon_shield", PLAIN), "left")
		end
	end

	fighters[#fighters + 1] = entity
end

local inventory
player_inventory.SetStorage{
	Load = function()
		return inventory
	end,
	Save = function(_, data)
		inventory = data
	end,
	Delete = function()
		inventory = nil
	end,
}

local function keep_nothing() end

local function setup_player(rig)
	local holder = rig.weapon_holder

	if not rig.rpg then jrpg.SetEnabled(rig, true) end

	rig.rpg.Save = keep_nothing

	for i, name in ipairs(WEAPONS) do
		if not holder:FindWeapon(name) then holder:Give(name, create_roll(i)) end
	end

	if not holder:FindWeapon("weapon_shield") then
		holder:Give("weapon_shield", PLAIN)
	end

	holder:Equip(holder:FindWeapon("weapon_sword"), "right")
	holder:Equip(holder:FindWeapon("weapon_shield"), "left")
	-- the battle camera starts behind where the player looks, which it only knows a moment after the turn
	battlecam.SetEnabled(false)
end

local frame = 0
local player, camera_wait

event.AddListener("Update", "npc_arena", function()
	local rig = players.GetLocal()

	if rig and rig ~= player then
		player = rig
		setup_player(rig)
		camera_wait = CAMERA_WAIT
	elseif camera_wait then
		camera_wait = camera_wait - 1

		if camera_wait == 0 then
			camera_wait = nil
			battlecam.SetEnabled(true)
		end
	end

	for i = #fighters, 1, -1 do
		if not fighters[i]:IsValid() or fighters[i].health:IsDead() then
			table.remove(fighters, i)
		end
	end

	frame = frame + 1

	if frame % SPAWN_EVERY == 0 and #fighters < NPCS then spawn() end
end)
