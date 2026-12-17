local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local actors = import("lua/actors.lua")
local fishing = import("lua/fishing.lua")
import("lua/components/character_movement.lua")
import("addons/game/lua/autorun/characters.lua")
import("addons/fishingmod/lua/autorun/fishing.lua")

if not T.HasGmod() then
	do
		return T.Skip("fishing creatures", "gmod content not mounted")
	end
end

local function tick(frames)
	for _ = 1, frames do
		physics.UpdateFixed(1 / 60)
		system.SetElapsedTime(system.GetElapsedTime() + 1 / 60)
		event.Call("Update", 1 / 60)
	end
end

local function tick_until(condition, frames)
	for _ = 1, frames do
		if condition() then return true end

		tick(1)
	end

	return condition()
end

local function create_ground()
	return Entity.New{
		transform = {Position = Vec3(0, -0.5, 0)},
		rigid_body = {
			MotionType = "static",
			WorldGeometry = true,
			Shape = BoxShape.New(Vec3(40, 1, 40)),
		},
	}
end

local function find_npc(name)
	for _, controller in ipairs(import("lua/components/ai_controller.lua").Instances or {}) do
		if controller:IsValid() and controller.Owner.Name == name then
			return controller.Owner
		end
	end
end

T.Test("the creatures of the first fishing mod are fish with how it caught them", function()
	for _, name in ipairs{
		"ichthyosaur",
		"normal_headcrab",
		"black_headcrab",
		"fast_headcrab",
		"dead_normal_headcrab",
		"dead_black_headcrab",
		"burned_corpse",
		"partially_dismembered_corpse",
		"dismembered_torso",
		"tortured_corpse",
		"brutalized_corpse",
		"zombie_legs",
		"zombie_torso",
		"fast_zombie_legs",
		"fast_zombie_torso",
		"whole_zombie",
		"whole_fast_zombie",
		"whole_poison_zombie",
		"corpse",
	} do
		local info = fishing.GetInfo("fishing_" .. name)
		T(info.Kind)["=="]("fish")
		T(#info.Catch.Bait)[">="](1)
		T(info.Catch.MaxDepth)[">"](info.Catch.MinDepth)
	end

	T(fishing.GetInfo("fishing_ichthyosaur").Catch.Level)["=="](52)
end)

T.TestPhysics("a headcrab landed off the hook comes alive as an npc and its catch goes", function()
	local ground = create_ground()
	local crab = fishing.Create("fishing_black_headcrab", Vec3(0, 0.3, 0), {Size = 1})
	T(tick_until(function()
		return not crab:IsValid()
	end, 240))["=="](true)
	local npc = find_npc("headcrab_black")
	T(npc ~= nil)["=="](true)
	T(npc.transform:GetPosition():Distance(Vec3(0, 0, 0)))["<"](1)
	npc:Remove()
	ground:Remove()
end)

T.TestPhysics("a fast headcrab has no npc to become and stays a catch on land", function()
	local ground = create_ground()
	local crab = fishing.Create("fishing_fast_headcrab", Vec3(0, 0.3, 0), {Size = 1})
	tick(180)
	T(crab:IsValid())["=="](true)
	crab:Remove()
	ground:Remove()
end)

T.TestPhysics("an ichthyosaur eats a player in front of its mouth", function()
	local water = Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		water_volume = {Size = Vec3(40, 10, 40)},
	}
	local ichthyosaur = fishing.Create("fishing_ichthyosaur", Vec3(0, -4, 0), {Size = 1})
	tick(2)
	local player = Entity.New{
		ComponentSet = {
			"transform",
			"player_controller",
			"character_movement",
			"character_pose",
			"health",
		},
		transform = {Position = Vec3(10, -4, 10)},
		player_controller = {Source = "queue"},
		health = {Health = 100, MaxHealth = 100},
	}
	local mouth = ichthyosaur.fishing_ichthyosaur:GetMouth()
	player.character_movement:TeleportTo(mouth)
	player.character_movement:TeleportTo(mouth - (actors.GetCenter(player) - player.transform:GetPosition()))
	tick(2)
	T(player.health:IsDead())["=="](true)
	player:Remove()
	ichthyosaur:Remove()
	water:Remove()
end)

T.TestPhysics("a corpse hangs by its head from the catch and goes with it", function()
	local corpse = fishing.Create("fishing_corpse", Vec3(0, 5, 0), {Size = 1})
	local component = corpse.fishing_corpse
	T(tick_until(function()
		return component.joint ~= nil
	end, 600))["=="](true)
	local ragdoll = component:GetRagdoll()
	local head = component:GetHangingBody()
	local item_body = corpse.rigid_body
	item_body:SetMotionType("kinematic")
	tick(120)
	T(head:GetPosition():Distance(item_body:GetPosition()))["<"](0.2)
	T(head:GetPosition().y)[">"](4)
	corpse:Remove()
	tick(2)
	T(ragdoll:IsValid())["=="](false)
end)

local function create_swimmer(position)
	local player = Entity.New{
		ComponentSet = {
			"transform",
			"player_controller",
			"character_movement",
			"character_pose",
			"health",
		},
		transform = {Position = position},
		player_controller = {Source = "queue"},
		health = {Health = 100, MaxHealth = 100},
	}
	player.character_movement:TeleportTo(position)
	return player
end

T.TestPhysics("an ichthyosaur grows angry at a swimmer it sees, goes after them and eats them", function()
	local water = Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		water_volume = {Size = Vec3(60, 20, 60)},
	}
	local ichthyosaur = fishing.Create("fishing_ichthyosaur", Vec3(0, -8, 0), {Size = 1})
	ichthyosaur.ai_controller:SetHunger(0)
	local swimmer = create_swimmer(Vec3(12, -6, 4))
	local grudge
	local eaten = tick_until(
		function()
			grudge = grudge or ichthyosaur.ai_controller:GetGrudge() == swimmer
			return swimmer.health:IsDead()
		end,
		60 * 20
	)
	T(grudge)["=="](true)
	T(eaten)["=="](true)
	swimmer:Remove()
	ichthyosaur:Remove()
	water:Remove()
end)

T.TestPhysics("a hungry ichthyosaur goes for gib bait and bites it", function()
	local water = Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		water_volume = {Size = Vec3(60, 20, 60)},
	}
	local ichthyosaur = fishing.Create("fishing_ichthyosaur", Vec3(0, -8, 0), {Size = 1})
	ichthyosaur.ai_controller:SetHunger(1)
	local gibs = fishing.Create("fishing_gibs", Vec3(10, -3, -6), {Size = 1})
	local bitten = tick_until(
		function()
			return not gibs:IsValid() or gibs.health:GetHealth() < 100
		end,
		60 * 20
	)
	T(bitten)["=="](true)
	ichthyosaur:Remove()

	if gibs:IsValid() then gibs:Remove() end

	water:Remove()
end)
