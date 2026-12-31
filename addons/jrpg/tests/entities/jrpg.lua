local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
import("lua/components/character_movement.lua")
import("lua/components/weapon_holder.lua")
import("lua/weapons.lua")
import("addons/game/lua/autorun/characters.lua")
import("addons/jrpg/lua/autorun/weapons.lua")
import("addons/jrpg/lua/autorun/jrpg.lua")
local damage = import("lua/damage.lua")
local jrpg = import("lua/jrpg/jrpg.lua")
local status_effects = import("lua/jrpg/status_effects.lua")
local damage_types = import("lua/jrpg/damage_types.lua")

local function create_dummy(health)
	return Entity.New{
		ComponentSet = {"transform", "health"},
		transform = {Position = Vec3(0, 0, 0)},
		health = {Health = health or 100, MaxHealth = health or 100},
	}
end

local function create_character(position)
	Entity.New{
		transform = {Position = Vec3(0, -0.5, 0), Scale = Vec3(100, 1, 100)},
		rigid_body = {MotionType = "static", Shape = BoxShape.New(Vec3(1, 1, 1))},
	}
	local entity = Entity.New{
		ComponentSet = {"transform", "ai_controller", "character_pose", "weapon_holder", "health"},
		transform = {Position = position:Copy()},
		ai_controller = {Wander = false, FriendlyFire = true},
	}
	entity.ai_controller:Teleport(position, 0)
	return entity
end

local function give_sword(entity, shield)
	local holder = entity.weapon_holder
	holder:Equip(holder:Give("weapon_sword"), "right")

	if shield then holder:Equip(holder:Give("weapon_shield"), "left") end
end

local function tick(component, seconds)
	for _ = 1, seconds * 20 do
		component:OnUpdate(1 / 20)
	end
end

T.Test("every damage type and status effect is registered", function()
	for _, name in ipairs(damage_types.Names) do
		T(damage_types.Get(name).Name)["=="](name)
	end

	for _, name in ipairs(status_effects.Names) do
		T(status_effects.GetDefinition(name).Name)["=="](name)
	end
end)

local function assert_pure(value, path)
	T(
		type(value) ~= "function" and
			type(value) ~= "cdata" and
			type(value) ~= "userdata"
	)["=="](true)

	if type(value) == "table" then
		for key, child in pairs(value) do
			assert_pure(child, path .. "." .. tostring(key))
		end
	end
end

T.Test("damage types and status effects are registered from pure data that an editor can edit", function()
	for _, name in ipairs(damage_types.Names) do
		assert_pure(damage_types.Files.Source[name], name)
	end

	for _, name in ipairs(status_effects.Names) do
		assert_pure(status_effects.Files.Source[name], name)
	end

	local data = table.copy(damage_types.Files.Source.fire)
	data.Apply = {{Add = "poison", Divisor = 50}}
	damage_types.Update("fire", data)
	local victim = create_dummy(500)
	damage.Deal(victim, {Damage = 50, Type = "magic", Attributes = {"fire"}})
	T(status_effects.Get(victim, "poison"))["~"](1, 1e-6)
	T(status_effects.Get(victim, "fire"))["=="](0)
	damage_types.Reload("fire")
	local burning = create_dummy(500)
	damage.Deal(burning, {Damage = 50, Type = "magic", Attributes = {"fire"}})
	T(status_effects.Get(burning, "fire"))["~"](0.5, 1e-6)
end)

T.Test("status effect behaviours are compiled from their data", function()
	local frozen = status_effects.Registered.frozen
	T(frozen.Speed(0.4))["~"](0.6, 1e-6)
	T(frozen.Speed(0.8))["=="](0)
	T(frozen.CanAttack(0.8))["=="](false)
	T(frozen.AnimationSpeed(0.5))["~"](0.6, 1e-6)
	T(status_effects.Registered.confused.Wobble(0, 1))["=="](0)
	local victim = create_dummy(1000)
	status_effects.Set(victim, "decay", 0.5)
	tick(victim.status_effects, 2)
	T(victim.health.Health < 1000)["=="](true)
end)

T.Test("the cut directions of a slash are in the actor's own right, up and forward", function()
	local actors = import("lua/actors.lua")
	local entity = create_dummy(10)
	local right, forward = actors.GetRight(entity), actors.GetForward(entity)
	T(right.x)["~"](1, 1e-6)
	T(forward.z)["~"](-1, 1e-6)
	entity.transform:SetRotation(import("goluwa/structs/quat.lua")():Identity():RotateYaw(math.pi / 2))
	right, forward = actors.GetRight(entity), actors.GetForward(entity)
	T(right:Dot(forward))["~"](0, 1e-6)
	T(forward:GetCross(Vec3(0, 1, 0)):Dot(right))["~"](1, 1e-6)
end)

T.Test("slash is a registered physical type that is not magic and has no spell", function()
	T(damage_types.Get("slash").Name)["=="]("slash")
	T(damage_types.IsMagic("slash"))["=="](false)
	T(damage_types.IsMagic("generic"))["=="](false)
	T(damage_types.IsMagic("magic"))["=="](true)

	for _, name in ipairs(damage_types.Names) do
		T(name ~= "slash")["=="](true)
	end
end)

T.Test("fire damage sets the victim burning until the burn decays", function()
	local victim = create_dummy(200)
	damage.Deal(victim, {Damage = 50, Type = "magic", Attributes = {"fire"}})
	T(victim.health.Health)["=="](150)
	T(status_effects.Get(victim, "fire"))["~"](0.5, 1e-6)
	tick(victim.status_effects, 1)
	T(victim.health.Health < 150)["=="](true)
	tick(victim.status_effects, 10)
	T(status_effects.Get(victim, "fire"))["=="](0)
	T(victim.status_effects:Encode())["=="]("")
end)

T.Test("status damage does not stack its own status again", function()
	local victim = create_dummy(1000)
	status_effects.Set(victim, "poison", 0.5)
	tick(victim.status_effects, 3)
	T(status_effects.Get(victim, "poison") < 0.5)["=="](true)
end)

T.Test("heal damage restores health and clears negative statuses", function()
	local victim = create_dummy(100)
	damage.Deal(victim, {Damage = 60, Type = "generic"})
	status_effects.Set(victim, "poison", 0.8)
	damage.Deal(victim, {Damage = 30, Type = "magic", Attributes = {"heal"}})
	T(victim.health.Health)["=="](70)
	T(status_effects.Get(victim, "poison"))["=="](0)
end)

T.Test("ice freezes solid, which stops movement and attacks", function()
	local victim = create_dummy(100)
	damage.Deal(victim, {Damage = 40, Type = "magic", Attributes = {"ice"}})
	T(status_effects.GetSpeedScale(victim))["~"](0.6, 1e-6)
	T(status_effects.CanAttack(victim))["=="](true)
	status_effects.Set(victim, "frozen", 0.9)
	T(status_effects.GetSpeedScale(victim))["=="](0)
	T(status_effects.CanAttack(victim))["=="](false)
	T(victim:CallLocalEvent("OnCanAttack"))["=="](false)
end)

T.Test("dead entities lose their statuses", function()
	local victim = create_dummy(10)
	status_effects.Set(victim, "fire", 1)
	damage.Deal(victim, {Damage = 100, Type = "generic"})
	T(victim.health:IsDead())["=="](true)
	T(status_effects.Get(victim, "fire"))["=="](0)
end)

T.TestPhysics("rpg mode raises the stats, puts them back and leaves the weapons alone", function()
	local entity = create_character(Vec3(0, 0.05, 0))
	entity.weapon_holder:Give("weapon_pistol")
	jrpg.SetEnabled(entity, true)
	T(entity.health:GetMaxHealth())["=="](200)
	T(entity.health:GetHealth())["=="](200)
	T(entity.rpg:GetMana())["=="](entity.rpg:GetMaxMana())
	T(#entity.weapon_holder:GetWeapons())["=="](1)
	jrpg.SetEnabled(entity, false)
	T(entity.rpg)["=="](nil)
	T(entity.health:GetMaxHealth())["=="](100)
	T(#entity.weapon_holder:GetWeapons())["=="](1)
	T(entity.weapon_holder:GetWeapon("right"):GetName())["=="]("weapon_pistol")
end)

T.TestPhysics("attributes scale damage, a raised shield blocks and a roll dodges", function()
	local attacker = create_character(Vec3(0, 0.05, -2))
	local victim = create_character(Vec3(0, 0.05, 0))
	jrpg.SetEnabled(attacker, true)
	jrpg.SetEnabled(victim, true)
	give_sword(victim, true)
	attacker.rpg:GetStats().magic_attack = 2
	damage.Deal(
		victim,
		{Attacker = attacker, Damage = 10, Type = "magic", Attributes = {"water"}}
	)
	T(victim.health:GetHealth())["=="](180)
	victim.transform:SetRotation(import("goluwa/structs/quat.lua")():Identity())
	local shield = victim.weapon_holder:GetWeapon("left").weapon_shield
	shield:SetRaised(victim, true)
	local stamina = victim.rpg:GetStamina()
	damage.Deal(victim, {Attacker = attacker, Damage = 30})
	T(victim.health:GetHealth())["=="](180)
	T(victim.rpg:GetStamina())["=="](stamina - 30 * shield.guard.Cost)
	shield:SetRaised(victim, false)
	victim.character_movement.roll = {time = 0, forward = 1, side = 0, kind = "forward"}
	damage.Deal(victim, {Attacker = attacker, Damage = 30})
	T(victim.health:GetHealth())["=="](180)
	damage.Deal(victim, {Attacker = attacker, Damage = 10, Type = "magic", Attributes = {"fire"}})
	T(victim.health:GetHealth() < 180)["=="](true)
end)

T.TestPhysics("a jump to the side is a step that dodges with a weapon in hand and a jump without", function()
	local usercmd = import("goluwa/network/usercmd.lua")
	local BUTTON = usercmd.BUTTON
	local attacker = create_character(Vec3(0, 0.05, -2))
	local player = create_character(Vec3(0, 0.05, 0))
	jrpg.SetEnabled(player, true)
	give_sword(player)
	local pressed = 0

	function player.ai_controller:NextCommand()
		local cmd = self.cmd
		cmd.mode = "walk"
		cmd.pressed = pressed
		cmd.buttons = bit.bor(BUTTON.ACTIVE, pressed)
		cmd.forward, cmd.side = 0, 1
		pressed = 0
		return cmd
	end

	local movement = player.character_movement
	local transform = player.transform

	local function jump()
		pressed = BUTTON.JUMP
		physics.UpdateFixed(1 / 60)
		physics.UpdateFixed(1 / 60)
	end

	for _ = 1, 20 do
		physics.UpdateFixed(1 / 60)
	end

	local health, stamina = player.health:GetHealth(), player.rpg:GetStamina()
	local x = transform:GetPosition().x
	jump()
	T(movement:IsStepping())["=="](true)
	local slash = import("lua/jrpg/slash.lua")
	local forward = import("lua/actors.lua").GetForward(attacker) * -1
	local _, _, hits = slash.Strike(attacker, nil, forward, Vec3(1, 0, 0), 10, 1, 4, "slash", {})
	T(#hits)["=="](0)
	T(player.rpg:GetStamina())["=="](stamina - jrpg.StepCost)
	damage.Deal(player, {Attacker = attacker, Damage = 30})
	T(player.health:GetHealth())["=="](health)

	for _ = 1, 20 do
		physics.UpdateFixed(1 / 60)
	end

	T(movement:IsStepping())["=="](false)
	T(transform:GetPosition().x - x)[">"](1)
	T(transform:GetPosition().y)["<"](0.1)
	damage.Deal(player, {Attacker = attacker, Damage = 30})
	T(player.health:GetHealth())["<"](health)
	-- without rpg mode as well
	jrpg.SetEnabled(player, false)

	for _ = 1, 120 do
		physics.UpdateFixed(1 / 60)
	end

	health = player.health:GetHealth()
	jump()
	T(movement:IsStepping())["=="](true)
	damage.Deal(player, {Attacker = attacker, Damage = 5, Type = "slash"})
	damage.Deal(player, {Attacker = attacker, Damage = 5})
	T(player.health:GetHealth())["=="](health)
	damage.Deal(player, {Attacker = attacker, Damage = 5, Type = "magic"})
	T(player.health:GetHealth())["<"](health)

	for _ = 1, 60 do
		physics.UpdateFixed(1 / 60)
	end

	player.weapon_holder:Unequip(player.weapon_holder:GetWeapon("right"))

	for _ = 1, 40 do
		physics.UpdateFixed(1 / 60)
	end

	jump()
	T(movement:IsStepping())["=="](false)
	T(player.rigid_body:GetVelocity().y)[">"](1)
end)

T.TestPhysics("kills give experience and levels give attribute points", function()
	local player = create_character(Vec3(0, 0.05, 0))
	jrpg.SetEnabled(player, true)
	local victim = create_dummy(300)
	damage.Deal(victim, {Attacker = player, Damage = 400})
	T(victim.health:IsDead())["=="](true)
	T(player.rpg:GetLevel() >= 1)["=="](true)
	T(player.rpg:GetAttributePoints())["=="](player.rpg:GetLevel())
	local health = player.health:GetMaxHealth()
	T(player.rpg:LevelAttribute("health"))["=="](true)
	T(player.health:GetMaxHealth())["=="](health + 25)
end)

T.TestPhysics("a weapon with attributes deals one slash hit carrying all its attributes", function()
	local event = import("goluwa/event.lua")
	local slash = import("lua/jrpg/slash.lua")
	local weapon_stats = import("lua/jrpg/weapon_stats.lua")
	local attacker = create_character(Vec3(0, 0.05, 0))
	local sword = attacker.weapon_holder:Give("weapon_sword")
	weapon_stats.Roll(sword.weapon, "common", 0, {"ice", "fire"})
	T(table.concat(sword.weapon.Attributes, ","))["=="]("ice,fire")
	local victim = create_character(Vec3(0, 0.05, -1))
	local seen = {}

	event.AddListener("ModifyDamage", "weapon_attribute_test", function(_, info)
		seen[#seen + 1] = info.Type .. ":" .. table.concat(info.Attributes, ",")
		info.Cancel = true
	end)

	slash.Strike(
		attacker,
		sword,
		import("lua/actors.lua").GetForward(attacker),
		Vec3(1, 0, 0),
		10,
		1,
		2,
		"slash",
		sword.weapon.Attributes
	)
	event.RemoveListener("ModifyDamage", "weapon_attribute_test")
	T(#seen)["=="](1)
	T(seen[1])["=="]("slash:ice,fire")
end)

T.Test("every attribute of a hit applies its effect", function()
	local victim = create_dummy(500)
	damage.Deal(victim, {Damage = 20, Type = "slash", Attributes = {"fire", "poison"}})
	T(status_effects.Get(victim, "fire") > 0)["=="](true)
	T(status_effects.Get(victim, "poison") > 0)["=="](true)
end)

T.TestPhysics("rolled weapons get a rarity, attributes, statuses and a generated title", function()
	local weapon_stats = import("lua/jrpg/weapon_stats.lua")
	local weapons = import("lua/weapons.lua")
	local sword = weapons.Spawn("weapon_sword", Vec3(0, 1, 0))
	T(weapon_stats.GetRarity(sword.weapon.Rarity) ~= nil)["=="](true)
	weapon_stats.Roll(sword.weapon, "epic", 5, {"ice", "fire", "fast"})
	T(sword.weapon.Rarity)["=="]("epic")
	T(table.concat(sword.weapon.Attributes, ","))["=="]("ice,fire")
	T(table.concat(sword.weapon.Statuses, ","))["=="]("fast")
	T(math.abs(sword.weapon.Strength - 1.1) < 1e-6)["=="](true)
	T(sword.weapon.RateMultiplier > 1)["=="](true)
	local title = sword.weapon:GetTitle()
	T(title:find("^Epic ") ~= nil)["=="](true)
	T(title:find(" Sword of .+ %(%+5%)$") ~= nil)["=="](true)
	weapon_stats.Roll(sword.weapon, "common", 0, {})
	T(sword.weapon:GetTitle())["=="]("Common Sword")
	T(sword.weapon:GetDamageScale())["=="](1)
	T(sword.weapon.RateMultiplier)["=="](1)
	local shield = weapons.Spawn("weapon_shield", Vec3(2, 1, 0))
	T(shield.weapon.Rarity)["=="]("")
end)

T.TestPhysics("weapon statuses react to hits", function()
	local weapon_stats = import("lua/jrpg/weapon_stats.lua")
	local attacker = create_character(Vec3(0, 0.05, 0))
	attacker.health:SetHealth(50)
	local sword = attacker.weapon_holder:Give("weapon_sword")
	weapon_stats.Roll(sword.weapon, "common", 0, {"leech"})
	local victim = create_dummy(100)
	damage.Deal(victim, {Attacker = attacker, Inflictor = sword, Damage = 40})
	T(attacker.health:GetHealth() > 50)["=="](true)
	weapon_stats.Roll(sword.weapon, "common", 0, {"deflect"})
	local wielder = create_dummy(100)
	local holder = Entity.New{
		ComponentSet = {"transform", "health"},
		health = {Health = 100, MaxHealth = 100},
	}
	sword:SetParent(holder)
	sword.weapon:SetEquipped("right")
	local hits = 0

	for _ = 1, 200 do
		holder.health:Revive()
		attacker.health:Revive()
		local before = attacker.health:GetHealth()
		damage.Deal(holder, {Attacker = attacker, Damage = 20})

		if attacker.health:GetHealth() < before then hits = hits + 1 end
	end

	T(hits > 0)["=="](true)
	T(hits < 200)["=="](true)
	wielder:Remove()
end)
