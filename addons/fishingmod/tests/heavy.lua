local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local damage = import("lua/damage.lua")
local npcs = import("lua/npcs.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
import("addons/fishingmod/lua/autorun/fishing.lua")

local function step(seconds)
	for _ = 1, seconds * 60 do
		physics.UpdateFixed(1 / 60)
	end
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

-- the heavy npc on one body: its model's ragdoll is game content the tests may not have
local function create_heavy(position)
	return Entity.New{
		transform = {Position = position},
		rigid_body = {Shape = BoxShape.New(Vec3(0.6, 1.6, 0.6)), Mass = 100, AutomaticMass = false},
		health = {Health = 300, MaxHealth = 300},
		ai_controller = {
			Kind = "heavy",
			Motor = "hover",
			Faction = "friend",
			FearCap = 0,
			AngerCap = 1,
			HungerCap = 0,
			LoyaltyCap = 1,
		},
	}
end

local function create_ground()
	return Entity.New{
		transform = {Position = Vec3(0, -0.5, 0)},
		rigid_body = {
			MotionType = "static",
			Shape = BoxShape.New(Vec3(80, 1, 80)),
			WorldGeometry = true,
		},
	}
end

T.TestPhysics("a heavy flies after its leader and keeps near them", function()
	create_ground()
	local leader = create_actor(Vec3(0, 0, 0))
	local heavy = create_heavy(Vec3(15, 3, 0))
	heavy.ai_controller:SetLeader(leader)
	step(8)
	local distance = heavy.transform:GetPosition():Distance(leader.transform:GetPosition())
	T(distance)["<"](npcs.Definitions.heavy.FollowDistance + 2)
	T(distance)[">"](1)
	T(heavy.transform:GetPosition().y)[">"](0.5)
end)

T.TestPhysics("a heavy punches whoever hurts its leader", function()
	create_ground()
	local leader = create_actor(Vec3(0, 0, 0))
	local bully = create_actor(Vec3(3, 0, 0))
	local heavy = create_heavy(Vec3(-3, 2, 0))
	heavy.ai_controller:SetLeader(leader)
	step(1)
	damage.Deal(leader, {Damage = 10, Type = "club", Attacker = bully})
	local health = bully.health:GetHealth()
	local punched = false

	for _ = 1, 16 do
		step(0.5)

		if bully.health:GetHealth() < health then
			punched = true

			break
		end
	end

	T(heavy.ai_controller:GetGrudge())["=="](bully)
	T(punched)["=="](true)
end)

T.TestPhysics("a heavy has no leader to follow until the can is hooked, and dies to the ground", function()
	create_ground()
	local heavy = create_heavy(Vec3(0, 3, 0))
	step(1)
	T(heavy.ai_controller:IsFollowingLeader())["=="](false)
	T(heavy.transform:GetPosition().y)[">"](1)
	damage.Deal(heavy, {Damage = 1000, Type = "club"})
	step(3)
	T(heavy.transform:GetPosition().y)["<"](1.2)
end)

T.TestPhysics("a caught can comes with a heavy that goes with it", function()
	local fishing = import("lua/fishing.lua")
	local can = fishing.Create("fishing_heavy", Vec3(0, 2, 0))
	local heavy = can.fishing_heavy:GetHeavy()
	T(heavy.ai_controller:GetKind())["=="]("heavy")
	can:Remove()
	T(heavy:IsValid())["=="](false)
end)

if T.HasGmod() then
	T.TestPhysics("every body of a heavy's ragdoll flies", function()
		create_ground()
		local heavy = npcs.Spawn("heavy", Vec3(0, 3, 0), 0)
		local ragdoll = heavy.source_ragdoll
		ragdoll:SetModelPath("models/props_junk/cardboard_box002a_gib01.mdl")

		T.WaitUntil(function()
			return ragdoll.bodies[6] ~= nil
		end)

		step(3)

		for _, body in ipairs(ragdoll.bodies) do
			T(body.GravityScale)["=="](0)
			T(body.Position.y)[">"](1)
		end
	end)
end
