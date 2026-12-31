local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local objects = import("goluwa/objects/objects.lua")
import("addons/game/lua/autorun/characters.lua")
import("lua/components/weapon_holder.lua")
import("lua/weapons.lua")
import("lua/interactives.lua")
local spawn_requests = import("lua/spawn_requests.lua")
local players = import("goluwa/network/players.lua")
local history = import("lua/game_history.lua").history

local function find(name)
	for _, entity in ipairs(Entity.World:GetChildrenList()) do
		if entity:GetName() == name then return entity end
	end

	return NULL
end

T.Test("spawn requests spawn locally when there is no server and can be undone", function()
	local player = Entity.New{ComponentSet = {"transform", "weapon_holder"}}
	players.SetLocal(player)
	local before = #history:GetEntries()
	spawn_requests.Spawn("weapon", "weapon_grenade", Vec3(0, 0, 3), 0)
	local weapon = find("weapon_grenade")
	T(weapon:IsValid())["=="](true)
	T(#history:GetEntries())["=="](before + 1)
	T(history:Undo())["=="](true)
	T(find("weapon_grenade"):IsValid())["=="](false)
	T(history:Redo())["=="](true)
	T(find("weapon_grenade"):IsValid())["=="](true)
	find("weapon_grenade"):Remove()
	player:Remove()
	players.SetLocal(nil)
end)

T.Test("npc spawn options take one of three factions and feeling caps between none and full", function()
	T(
		spawn_requests.AreValidOptions("npc", {Faction = "neutral", FearCap = 0, AngerCap = 0.5, LoyaltyCap = 1})
	)["=="](true)
	T(spawn_requests.AreValidOptions("npc", {Faction = "ffa"}))["=="](false)
	T(spawn_requests.AreValidOptions("npc", {AngerCap = 2}))["=="](false)
	T(spawn_requests.AreValidOptions("npc", {FriendlyFire = true}))["=="](true)
	T(spawn_requests.AreValidOptions("npc", {FriendlyFire = 1}))["=="](false)
	T(spawn_requests.AreValidOptions("npc", {FearCap = "max"}))["=="](false)
end)

T.Test("the spawn menu loads", function()
	T(type(import("lua/spawnmenu.lua")))["=="]("table")
end)

T.Test("spawn requests only know how to spawn what the sandbox offers", function()
	T(spawn_requests.IsValid("weapon", "weapon_grenade"))["=="](true)
	T(spawn_requests.IsValid("weapon", "weapon_nonexistent"))["=="](false)
	T(spawn_requests.IsValid("interactive", "door"))["=="](true)
	T(spawn_requests.IsValid("interactive", "lamp_nonexistent"))["=="](false)
	T(spawn_requests.IsValid("prop", "models/props_c17/oildrum001.mdl"))["=="](true)
	T(spawn_requests.IsValid("prop", "../../etc/passwd"))["=="](false)
	T(spawn_requests.IsValid("prop", "models/../secret.mdl"))["=="](false)
	T(spawn_requests.IsValid("nothing", "x"))["=="](false)
end)

T.Test("spawn requests spawn any prefab whose info says it is spawnable", function()
	local prefab = import("goluwa/entities/prefab.lua")
	local entities = {{guid = "root", components = {transform = {}}}}
	prefab.Register(
		"test_spawnable_thing",
		{info = {Spawnable = true, Category = "test"}, entities = entities}
	)
	prefab.Register("test_hidden_thing", {info = {Category = "test"}, entities = entities})
	T(spawn_requests.IsValid("prefab", "test_spawnable_thing"))["=="](true)
	T(spawn_requests.IsValid("prefab", "test_hidden_thing"))["=="](false)
	T(spawn_requests.IsValid("prefab", "test_nonexistent"))["=="](false)
	local player = Entity.New{ComponentSet = {"transform", "weapon_holder"}}
	players.SetLocal(player)
	spawn_requests.Spawn("prefab", "test_spawnable_thing", Vec3(1, 0, 3), 0)
	local spawned = find("test_spawnable_thing")
	T(spawned:IsValid())["=="](true)
	T(spawned.prefab.Path)["=="]("test_spawnable_thing")
	T(spawned.transform:GetPosition().x)["~"](1)
	spawned:Remove()
	player:Remove()
	players.SetLocal(nil)
end)

T.Test("a spawned prefab rests the lowest point of its bodies on the aim point once their shape models are in", function()
	if not T.HasGmod() then return T.Unavailable("gmod content not mounted") end

	local prefab = import("goluwa/entities/prefab.lua")
	prefab.Register(
		"test_spawnable_stove",
		{
			info = {Spawnable = true, Category = "test"},
			entities = {
				{guid = "root", components = {transform = {}}},
				{
					guid = "body",
					parent = "root",
					components = {
						transform = {},
						rigid_body = {
							ShapeModelPath = "models/props_c17/furniturestove001a.mdl",
							MotionType = "dynamic",
						},
					},
				},
			},
		}
	)
	local player = Entity.New{ComponentSet = {"transform", "weapon_holder"}}
	players.SetLocal(player)
	spawn_requests.Spawn("prefab", "test_spawnable_stove", Vec3(1, 2, 3), 0.5)
	local spawned = find("test_spawnable_stove")
	local body = spawned.prefab:GetNode("body").rigid_body

	T.WaitUntil(function()
		return not body:IsLoadingShapeModel()
	end)

	T(body:GetBroadphaseAABB().min_y)["~"](2, 1e-3)
	T(spawned.transform:GetPosition().y)[">"](2.3)
	spawned:Remove()
	player:Remove()
	players.SetLocal(nil)
end)
