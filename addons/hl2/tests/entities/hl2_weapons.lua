local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local weapons = import("lua/weapons.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
import("lua/components/weapon_holder.lua")
import("lua/components/usable.lua")
import("addons/jrpg/lua/autorun/weapons.lua")
import("addons/hl2/lua/autorun/hl2.lua")

local function hl2_names()
	local names = {}

	for _, name in ipairs(weapons.GetNames()) do
		if name:starts_with("weapon_hl2_") then names[#names + 1] = name end
	end

	return names
end

T.Test("every half-life 2 weapon builds with a loaded script and its category", function()
	local names = hl2_names()
	T(#names)[">="](12)

	for _, name in ipairs(names) do
		local instance = Entity.New{prefab = {Path = name}}
		T(instance.script.Error == nil)["=="](true)
		T(instance.script.instance ~= nil)["=="](true)
		T(instance.weapon:GetCategory())["=="]("hl2")
		T(instance.weapon:GetModel():GetParent())["=="](instance)
		instance:Remove()
	end
end)

T.Test("given half-life 2 weapons start with a full clip and their reserve ammo", function()
	local pvars = import("goluwa/cli/pvars.lua")
	local infinite = pvars.Get("sv_infinite_ammo")
	pvars.SetSession("sv_infinite_ammo", false)
	local cmd = usercmd.New()
	local owner = Entity.New{transform = {}, weapon_holder = {}}
	owner.character_movement = {
		Scale = 1,
		GetCommand = function()
			return cmd
		end,
	}
	local smg = owner.weapon_holder:Give("weapon_hl2_smg1").weapon
	T(smg.Clip)["=="](45)
	T(owner.weapon_holder:GetAmmoCount("smg1"))["=="](225)
	T(owner.weapon_holder:GetAmmoCount("smg1_grenade"))["=="](3)
	local dropped = weapons.Spawn("weapon_hl2_smg1", Vec3(0, 1, 0))
	T(owner.weapon_holder:Pickup(dropped))["=="](true)
	T(dropped:IsValid())["=="](false)
	T(owner.weapon_holder:GetAmmoCount("smg1"))["=="](450)
	pvars.SetSession("sv_infinite_ammo", true)
	T(owner.weapon_holder:GetAmmoCount("smg1"))["=="](math.huge)
	pvars.SetSession("sv_infinite_ammo", infinite)
	owner:Remove()
end)

T.TestPhysics("holding the button swings the crowbar and the stunstick through their light attacks, which hit", function()
	import("lua/components/character_movement.lua")
	import("addons/game/lua/autorun/characters.lua")
	local BoxShape = import("goluwa/physics/shapes/box.lua")
	local physics = import("goluwa/physics.lua")
	local movesets = import("lua/movesets.lua")
	Entity.New{
		transform = {Position = Vec3(0, -0.5, 0), Scale = Vec3(100, 1, 100)},
		rigid_body = {
			MotionType = "static",
			WorldGeometry = true,
			Shape = BoxShape.New(Vec3(1, 1, 1)),
		},
	}

	local function create_character(position)
		local entity = Entity.New{
			ComponentSet = {"transform", "ai_controller", "character_pose", "weapon_holder", "health"},
			transform = {Position = position:Copy()},
			ai_controller = {Wander = false, FriendlyFire = true},
			health = {Health = 10000, MaxHealth = 10000},
		}
		entity.ai_controller:Teleport(position, 0)
		return entity
	end

	for i, name in ipairs{"hl2_crowbar", "hl2_stunstick"} do
		local at = Vec3(i * 20, 0.05, 0)
		local attacker = create_character(at)
		local victim = create_character(at + Vec3(0, 0, -1.3))
		local weapon = attacker.weapon_holder:Give("weapon_" .. name)
		attacker.weapon_holder:Equip(weapon, "right")
		local script = weapon.weapon_melee
		local seen, order = {}, {}
		local cmd = usercmd.New()
		cmd.buttons = usercmd.BUTTON.ACTIVE

		function attacker.character_movement:GetCommand()
			return cmd
		end

		for number = 1, 230 do
			victim.ai_controller:Teleport(at + Vec3(0, 0, -1.3), 0)
			-- its ai would turn it around sooner or later
			attacker.ai_controller:TurnTo(0)
			cmd.number = number

			-- it stands on the ground by then
			if number > 30 then
				cmd.pressed = number == 31 and usercmd.BUTTON.ATTACK1 or 0
				cmd.buttons = bit.bor(usercmd.BUTTON.ACTIVE, usercmd.BUTTON.ATTACK1)
			end

			physics.UpdateFixed(1 / 60)
			attacker.character_pose:UpdateAnimations(1 / 60)
			victim.character_pose:UpdateAnimations(1 / 60)
			local move = script:GetRunner().move

			if move and not seen[move.Name] then
				seen[move.Name] = true
				order[#order + 1] = move.Name
			end
		end

		for index, move in ipairs(movesets.Get(name).Combo) do
			T(order[index])["=="](move.Name)
		end

		T(victim.health:GetHealth() < 10000 - script.Damage * 3)["=="](true)
	end
end)
