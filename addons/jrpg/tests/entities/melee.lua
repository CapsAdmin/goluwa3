local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
import("lua/components/character_movement.lua")
import("lua/components/weapon_holder.lua")
import("lua/weapons.lua")
import("addons/game/lua/autorun/characters.lua")
import("addons/jrpg/lua/autorun/weapons.lua")
import("addons/jrpg/lua/autorun/jrpg.lua")
local damage = import("lua/damage.lua")
local slash = import("lua/jrpg/slash.lua")
local movesets = import("lua/movesets.lua")
local actors = import("lua/actors.lua")
local grab = import("lua/grab.lua")
local jrpg = import("lua/jrpg/jrpg.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local BUTTON = usercmd.BUTTON
local PLAIN = {rarity = "common", bonus = 0, names = {}}

local function create_character(position, health, ragdoll)
	local entity = Entity.New{
		ComponentSet = {
			"transform",
			"ai_controller",
			"character_pose",
			"weapon_holder",
			"health",
			ragdoll and "ragdoll" or nil,
		},
		transform = {Position = position:Copy()},
		ai_controller = {Wander = false, FriendlyFire = true},
		health = {Health = health or 100, MaxHealth = health or 100},
	}
	entity.ai_controller:Teleport(position, 0)
	return entity
end

local function create_ground(friction)
	Entity.New{
		transform = {Position = Vec3(0, -0.5, 0), Scale = Vec3(100, 1, 100)},
		rigid_body = {
			MotionType = "static",
			WorldGeometry = true,
			Shape = BoxShape.New(Vec3(1, 1, 1)),
			Friction = friction,
		},
	}
end

local function run(seconds, poses)
	for _ = 1, seconds * 60 do
		physics.UpdateFixed(1 / 60)

		for _, pose in ipairs(poses or {}) do
			pose:UpdateAnimations(1 / 60)
		end
	end
end

local function command(entity, forward, buttons, pressed)
	local cmd = usercmd.New()
	cmd.number = entity.character_movement:GetCommand().number
	cmd.forward = forward
	cmd.buttons = bit.bor(BUTTON.ACTIVE, buttons or 0)
	cmd.pressed = pressed or 0
	return cmd
end

local function track_height(entity, seconds, poses)
	local top = actors.GetCenter(entity).y

	for _ = 1, seconds * 60 do
		run(1 / 60, poses)
		top = math.max(top, actors.GetCenter(entity).y)
	end

	return top
end

local function count_fall_damage()
	local event = import("goluwa/event.lua")
	local falls = {count = 0}

	event.AddListener("HealthDamaged", falls, function(_, amount, _, info)
		if info.Inflictor == Entity.World and amount > 0 then
			falls.count = falls.count + 1
		end
	end)

	return falls
end

local VICTIM_BONES = {
	upperarm_r = {m30 = 0.15, m31 = 1.08, m32 = 0},
	upperarm_l = {m30 = -0.15, m31 = 1.08, m32 = 0},
}

T.Test("every moveset move is a registered action and its hits are in order", function()
	for _, name in ipairs{"sword", "greatsword", "rapier", "reaper", "shovel", "staff"} do
		local set = movesets.Get(name)
		T(#set.Combo > 0)["=="](true)
		T(set.Heavy ~= nil)["=="](true)

		for _, move in pairs(set.Moves) do
			T(movesets.GetMove(move.Action))["=="](move)
			T(import("lua/animations.lua").Get(move.Action))["=="](move)
			T(move.Cancel >= (move.Events[#move.Events] or {At = 0}).At)["=="](true)
		end
	end
end)

T.Test("moveset motion orbits the focus at the keyed distance", function()
	local move = movesets.Get("reaper").Moves.carousel
	local frame = {bearing = Vec3(0, 0, 1), right = Vec3(1, 0, 0), distance = 2}
	local out = Vec3()
	movesets.SampleMotion(move, 0, frame, Vec3(0, 0, 0), out)
	T(out.z)["~"](2, 1e-6)
	movesets.SampleMotion(move, 1, frame, Vec3(0, 0, 0), out)
	T(out.z)["~"](1.3, 1e-3)
	T(out.x)["~"](0, 1e-3)
	local quarter = {0.12 + (0.82 - 0.12) / 4}
	movesets.SampleMotion(move, quarter[1], frame, Vec3(0, 0, 0), out)
	T(out.x > 0.5)["=="](true)
end)

T.TestPhysics("a light attack draws the sheathed sword, steps in and hits the target", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -2.2), 1000)
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.5)
	T(sword.weapon:IsSheathed())["=="](true)
	T(attacker.weapon_holder:GetPosedWeapon("right"))["=="](nil)
	sword.weapon_melee:Request("light", attacker.character_movement:GetCommand(), true)
	T(sword.weapon:IsSheathed())["=="](false)
	T(attacker.weapon_holder:GetPosedWeapon("right"))["=="](sword)
	T(attacker.character_pose.Action)["=="]("sword_light_1")
	T(attacker.character_pose:GetFocus())["=="](victim)
	run(0.7)
	T(victim.health:GetHealth() < 1000)["=="](true)
	T(attacker.transform:GetPosition().z < -0.3)["=="](true)
	T(attacker.health:GetHealth())["=="](100)
	T(attacker.move_runner.move)["=="](nil)
end)

T.TestPhysics("a sheathed weapon goes back on the back after its delay", function()
	create_ground()
	local holder = create_character(Vec3(0, 0.05, 0))
	local sword = holder.weapon_holder:Give("weapon_sword", PLAIN)
	sword.weapon:SetDrawn(true)
	T(sword.weapon:IsSheathed())["=="](false)
	T(sword.weapon:GetModel().transform:GetAttachment())["=="]("grip_r")
	run(sword.weapon:GetSheathDelay() + 0.2)
	T(sword.weapon:IsSheathed())["=="](true)
	T(sword.weapon:GetModel().transform:GetAttachment())["=="]("back")
end)

T.TestPhysics("a hit over the threshold freezes both fighters and staggers the victim", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.5), 200)
	damage.Deal(victim, {Attacker = attacker, Damage = 10, Direction = Vec3(0, 0, -1)})
	T(victim.character_pose:IsFrozen())["=="](false)
	damage.Deal(
		victim,
		{Attacker = attacker, Damage = 55, Direction = Vec3(0, 0, -1), Type = "blunt"}
	)
	T(victim.character_pose:IsFrozen())["=="](false)
	T(attacker.character_pose:IsFrozen())["=="](false)
	T(victim.character_pose.Action)["=="]("stagger")
	run(1.2, {victim.character_pose})
	victim.stagger:SetAmount(0)
	damage.Deal(
		victim,
		{Attacker = attacker, Damage = 55, Direction = Vec3(0, 0, -1), Type = "slash"}
	)
	T(victim.character_pose:IsFrozen())["=="](true)
	T(attacker.character_pose:IsFrozen())["=="](true)
	T(victim.character_pose.Action)["=="]("stagger")
	local start = victim.transform:GetPosition():Copy()
	run(0.2, {victim.character_pose})
	local stumble

	for _, inst in ipairs(victim.character_pose.anims) do
		if inst.def.Name == "stagger" then stumble = inst.stumble end
	end

	T(stumble)["=="]("forward")
	T(victim.character_pose:IsStunned())["=="](true)
	run(0.5, {victim.character_pose})
	T(victim.transform:GetPosition().z < start.z - 0.3)["=="](true)
	run(0.6, {victim.character_pose})
	T(victim.character_pose:IsStunned())["=="](false)
end)

T.TestPhysics("a full gauge staggers an npc, which is helpless and takes more from every hit until it runs out", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.5), 1000)
	local pose = victim.character_pose
	victim.health:SetHealth(1000)

	local function hit(amount)
		local before = victim.health:GetHealth()
		damage.Deal(
			victim,
			{
				Attacker = attacker,
				Damage = amount,
				Direction = Vec3(0, 0, -1),
				Type = "blunt",
			}
		)
		return before - victim.health:GetHealth()
	end

	for _ = 1, 4 do
		hit(30)
	end

	T(victim.stagger:IsStaggered())["=="](false)
	T(hit(35))["~"](35, 1e-3)
	T(victim.stagger:IsStaggered())["=="](true)
	run(1.6, {pose})
	T(pose:IsStunned())["=="](true)
	T(hit(10))["~"](15, 1e-3)
	T(hit(10))["~"](16, 1e-3)

	for _ = 1, victim.stagger.Duration * 60 + 1 do
		victim.stagger:OnUpdate(1 / 60)
	end

	T(victim.stagger:IsStaggered())["=="](false)
	run(1, {pose})
	T(pose:IsStunned())["=="](false)
	T(hit(10))["~"](10, 1e-3)
end)

T.TestPhysics("a killing slash freezes both fighters without the stagger action", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.5), 30)
	damage.Deal(
		victim,
		{Attacker = attacker, Damage = 40, Direction = Vec3(0, 0, -1), Type = "slash"}
	)
	T(victim.health:IsDead())["=="](true)
	T(victim.character_pose:IsFrozen())["=="](true)
	T(attacker.character_pose:IsFrozen())["=="](true)
	T(victim.character_pose.Action ~= "stagger")["=="](true)
end)

T.TestPhysics("nothing knocks a staggered npc down or throws it, not even the hit that staggers it", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.5), 200, true)
	local poses = {victim.character_pose}
	run(1, poses)
	damage.Deal(
		victim,
		{Attacker = attacker, Damage = 160, Direction = Vec3(0, 0, -1), Type = "slash"}
	)
	T(victim.stagger:IsStaggered())["=="](true)
	run(1.5, poses)
	T(victim.ragdoll.Limp)["=="](false)
	victim.ragdoll:Knockdown(Vec3(0, 3, -9), attacker)
	run(1, poses)
	T(victim.ragdoll.Limp)["=="](false)
	T(victim.transform:GetPosition().z > -3)["=="](true)
	victim.stagger:Leave()
	victim.ragdoll:Knockdown(Vec3(0, 3, -9), attacker)
	run(0.2, poses)
	T(victim.ragdoll.Limp)["=="](true)
	run(8, poses)
	T(victim.ragdoll.Limp)["=="](false)
end)

T.TestPhysics("a predicted action is adopted when the server's copy arrives instead of restarting", function()
	create_ground()
	local pose = create_character(Vec3(0, 0.05, 0)).character_pose

	local function count(name)
		local found, time = 0, nil

		for _, inst in ipairs(pose.anims) do
			if inst.def.Name == name then
				found = found + 1
				time = inst.time
			end
		end

		return found, time
	end

	pose:PredictAction("sword_light_1", 0.5)
	pose:UpdateAnimations(0.1)
	pose:SetAction("sword_light_1")
	pose:SetActionDuration(0.5)
	pose:SetActions(pose.Actions + 1)
	pose:UpdateAnimations(0.1)
	local found, time = count("sword_light_1")
	T(found)["=="](1)
	T(time)["~"](0.2, 1e-6)
	pose:SetAction("sword_light_2")
	pose:SetActions(pose.Actions + 1)
	pose:UpdateAnimations(0.1)
	T((count("sword_light_2")))["=="](1)
end)

T.TestPhysics("the sword dive throw latches onto the target and throws it", function()
	local grab = import("lua/grab.lua")
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -2), 1000, true)
	victim.source_pose = {
		bones = {
			upperarm_r = {m30 = 0.15, m31 = 1.08, m32 = 0},
			upperarm_l = {m30 = -0.15, m31 = 1.08, m32 = 0},
		},
	}
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.3)
	sword.weapon_melee:StartMove(movesets.Get("sword").Moves.dive_throw, true)
	local held = false

	for _ = 1, 450 do
		run(1 / 60, {attacker.character_pose, victim.character_pose})
		held = held or grab.IsHeld(victim)
	end

	T(held)["=="](true)
	T(grab.IsHeld(victim))["=="](false)
	T(victim.health:GetHealth() < 1000)["=="](true)
	T(sword.weapon_melee.grabbed)["=="](nil)
	T(victim.ragdoll.thrown or victim.ragdoll.flinging or victim.ragdoll.Limp)["~="](nil)
end)

T.TestPhysics("a move preview scrubs both characters to a phase without simulating the move", function()
	local grab = import("lua/grab.lua")
	local move_preview = import("lua/jrpg/move_preview.lua")
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -2.6), 1000, true)
	victim.source_pose = {
		bones = {
			upperarm_r = {m30 = 0.15, m31 = 1.08, m32 = 0},
			upperarm_l = {m30 = -0.15, m31 = 1.08, m32 = 0},
		},
	}
	local move = movesets.Get("sword").Moves.dive_throw
	local preview = move_preview.Start(attacker, victim, move)
	local poses = {attacker.character_pose, victim.character_pose}
	preview:SetPhase(0.3)
	run(0.2, poses)
	local name, phase = attacker.character_pose:GetActiveAction()
	T(name)["=="](move.Action)
	T(phase)["~"](0.3, 1e-3)
	T(grab.IsHeld(victim))["=="](false)
	local out = Vec3()
	movesets.SampleMotion(move, 0.3, preview.Frame, preview.Frame.point, out)
	T(attacker.transform:GetPosition().z)["~"](out.z, 1e-3)
	preview:SetPhase(0.5)
	run(0.2, poses)
	T(select(2, attacker.character_pose:GetActiveAction()))["~"](0.5, 1e-3)
	T(grab.IsHeld(victim))["=="](true)
	preview:SetPhase(0.2)
	run(0.2, poses)
	T(grab.IsHeld(victim))["=="](false)
	T(victim.transform:GetPosition().z)["~"](-2.6, 0.05)
	preview:Stop()
	run(0.1, poses)
	T(attacker.character_movement.latch)["=="](nil)
	T(attacker.character_pose.scrub)["=="](nil)
	T(attacker.transform:GetPosition().z)["~"](0, 0.05)
end)

T.TestPhysics("the move preview scrubs every move of every moveset", function()
	local move_preview = import("lua/jrpg/move_preview.lua")
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -2.6), 1000)
	victim.source_pose = {
		bones = {
			upperarm_r = {m30 = 0.15, m31 = 1.08, m32 = 0},
			upperarm_l = {m30 = -0.15, m31 = 1.08, m32 = 0},
		},
	}
	local count = 0

	for _, name in ipairs{"sword", "greatsword", "rapier", "reaper", "shovel"} do
		for _, move in pairs(movesets.Get(name).Moves) do
			local preview = move_preview.Start(attacker, victim, move)

			for _, f in ipairs{0, 0.3, 0.6, 0.95} do
				preview:SetPhase(f)
				run(0.05, {attacker.character_pose})
				local active, phase = attacker.character_pose:GetActiveAction()
				T(active)["=="](move.Action)
				T(phase)["~"](f, 1e-3)
			end

			preview:Stop()
			run(0.05, {attacker.character_pose})
			count = count + 1
		end
	end

	T(count > 10)["=="](true)
end)

T.Test("moveset data is validated with a message that names the field", function()
	local function check(def, expected)
		local ok, err = pcall(movesets.Validate, "test", def)
		T(ok)["=="](false)
		T(tostring(err):find(expected, 1, true) ~= nil)["=="](true)
	end

	local Vec3 = import("goluwa/structs/vec3.lua")

	local function move(extra)
		return table.merge({Duration = 1, Keys = {{0.5, body = {0, 0, 0}}}}, extra or {})
	end

	check(
		{Moves = {a = move{Events = {{At = 0.5, Type = "hit", Cut = Vec3(0, 0, 1)}}}}},
		"not plain data"
	)
	check({Moves = {a = move{Wobble = 1}}}, "unknown field Wobble")
	check({Moves = {a = move{Events = {{At = 0.5, Type = "kick"}}}}}, "unknown Type kick")
	check({Moves = {a = move{Events = {{At = 0.5, Type = "hit"}}}}}, "needs Cut")
	check(
		{
			Moves = {a = move{Events = {{At = 0.5, Type = "hit", Cut = {0, 0, 1}, Spin = 1}}}},
		},
		"unknown field Spin"
	)
	check(
		{
			Moves = {
				a = move{
					Events = {{At = 0.6, Type = "latch", Range = 1}, {At = 0.5, Type = "latch", Range = 1}},
				},
			},
		},
		".At must be in order"
	)
	check({Moves = {a = move{Keys = {{0.5, wobble = 1}}}}}, "unknown field wobble")
	check({Moves = {a = move{Keys = {{0.5, "nope"}}}}}, "cannot name a pose")
	check(
		{Moves = {a = move{Keys = {{0.5, torso = 1}}}}},
		"is a pose track and belongs in Overlays"
	)
	check({Moves = {a = move{Overlays = {{0, 1, "nope"}}}}}, "unknown pose nope")
	check(
		{Moves = {a = move{Overlays = {{0, 1, "rest", Ease = "wobble"}}}}},
		"Ease must be"
	)
	check(
		{
			Moves = {a = move{Overlays = {{0, 0.6, "rest"}, {0.2, 0.8, "rest"}, {0.4, 1, "rest"}}}},
		},
		"overlaps two overlays at once"
	)
	check(
		{
			Moves = {a = move{Keys = {{0.5, body = {0, 0, 0}, Block = "gone", Edge = "arrive"}}}},
		},
		"overlay Id that does not exist"
	)
	check(
		{Moves = {a = move{Keys = {{0.5, motion = {0, 1, 1, 1, 1}}}}}},
		"takes at most 4 numbers"
	)
	check(
		{Moves = {a = move{Keys = {{0.5, body = {0, 0, 0}}, {0.4, body = {0, 0, 0}}}}}},
		"not later than the previous body key"
	)
	check({Crouch = "nope", Moves = {a = move()}}, "Crouch names an unknown move nope")
	check({Guard = "nope", Moves = {a = move()}}, "Guard names an unknown pose nope")
	check({Moves = {a = move{GripHands = "both"}}}, "GripHands must be right or left")
	check({Moves = {a = move{Dodge = {0}}}}, "Dodge must be a list of 2 numbers")
	check({Moves = {a = move{Land = 2}}}, "Land must be a phase between 0 and 1")
	check({Moves = {a = move{Shots = {{0.5, "dolly_zoom"}}}}}, "unknown shot dolly_zoom")
	check(
		{Moves = {a = move{Shots = {{0.5, "hero_low"}, {0.2, "battle"}}}}},
		"needs a time in order"
	)
	check({Moves = {a = move{Faces = {{0.5, "smug"}}}}}, "unknown face smug")
	check(
		{Moves = {a = move{Faces = {{0.5, victim = "smug"}}}}},
		".victim names an unknown face smug"
	)
	check(
		{Moves = {a = move{Faces = {{0.5, "fury", target = "pain"}}}}},
		"unknown field target"
	)
	check({Special = "nope", Moves = {a = move()}}, "Special names an unknown move nope")
end)

T.Test("a move's shots and faces hold from their key until the next one", function()
	local faces = import("lua/faces.lua")
	local camera_shots = import("lua/camera_shots.lua")
	local keys = {{0, "determined"}, {0.4, victim = "shock"}, {0.6, "fury", victim = "pain"}}
	local attacker, victim = faces.Sample(keys, 0.2)
	T(attacker)["=="]("determined")
	T(victim)["=="](nil)
	attacker, victim = faces.Sample(keys, 0.5)
	T(attacker)["=="]("determined")
	T(victim)["=="]("shock")
	attacker, victim = faces.Sample(keys, 0.9)
	T(attacker)["=="]("fury")
	T(victim)["=="]("pain")
	local shots = {{0.1, "attacker_face"}, {0.5, "hero_low"}, {0.8, "battle"}}
	local index, name = camera_shots.Sample(shots, 0.05)
	T(index)["=="](0)
	T(name)["=="](nil)
	index, name = camera_shots.Sample(shots, 0.6)
	T(index)["=="](2)
	T(name)["=="]("hero_low")
	index, name = camera_shots.Sample(shots, 0.9)
	T(name)["=="](camera_shots.Battle)
end)

T.Test("a move's motion is a track of the same timeline and holds its last key", function()
	local move = movesets.Get("greatsword").Moves.cleave
	local out = {0, 0, 0}
	import("lua/animations.lua").SampleKeys(move.MotionKeys, 1, out, 3)
	local last = move.MotionKeys[#move.MotionKeys]

	for i = 1, 3 do
		T(out[i])["~"](last[i + 1], 1e-6)
	end

	T(out[3])["=="](1)
	T(movesets.GetEvent(move, "hit"))["~="](nil)
	T(movesets.GetEvent(move, "latch"))["=="](nil)
end)

T.TestPhysics("the debug weapon strikes and shoots with the picked damage and type", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.5), 1000)
	local debug_weapon = attacker.weapon_holder:Give("weapon_debug")
	local usercmd = import("goluwa/network/usercmd.lua")
	local cmd = usercmd.New()
	cmd.aim = Quat(0, 0, 0, 1)
	debug_weapon.weapon_debug.type_index = 2
	debug_weapon.weapon_debug.damage_index = 5
	debug_weapon.weapon_debug:OnWeaponPrimary(cmd)
	T(victim.health:GetHealth() < 1000)["=="](true)
	local after_strike = victim.health:GetHealth()
	debug_weapon.weapon_debug.type_index = 1
	debug_weapon.weapon_debug:OnWeaponPrimary(cmd)
	T(victim.health:GetHealth() < after_strike)["=="](true)
end)

T.TestPhysics("a strike keeps its assisted hit and takes the part under the aim when it has a target", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.5), 1000, true)
	run(1)
	local head = victim.ragdoll.part_by_name.head.body.Position
	local actors = import("lua/actors.lua")
	local forward = actors.GetForward(attacker)
	local _, _, assisted = slash.Strike(attacker, attacker, forward, Vec3(1, 0, 0), 1, 1, 3, "slash", {})
	T(#assisted)["=="](1)
	T(assisted[1].part ~= "head")["=="](true)
	local _, _, aimed = slash.Strike(
		attacker,
		attacker,
		forward,
		Vec3(1, 0, 0),
		1,
		1,
		3,
		"slash",
		{},
		{Origin = Vec3(0, head.y, 0), Direction = forward}
	)
	T(aimed[1].part)["=="]("head")
	local _, _, named = slash.Strike(attacker, attacker, forward, Vec3(1, 0, 0), 1, 1, 3, "slash", {}, {Part = "head"})
	T(named[1].part)["=="]("head")
	local _, _, missed = slash.Strike(
		attacker,
		attacker,
		forward,
		Vec3(1, 0, 0),
		1,
		1,
		3,
		"slash",
		{},
		{Origin = Vec3(5, head.y, 0), Direction = forward}
	)
	T(#missed)["=="](1)
	T(missed[1].part)["=="](assisted[1].part)
end)

T.TestPhysics("crouching launches the victim, which hangs briefly at the top and falls back down without a follow-up", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.6), 1000)
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.3)
	local ground = actors.GetCenter(attacker).y
	local victim_ground = actors.GetCenter(victim).y
	sword.weapon_melee:Request("light", command(attacker, 0, BUTTON.CROUCH), true)
	T(attacker.character_pose.Action)["=="]("sword_rising_edge")
	local poses = {attacker.character_pose, victim.character_pose}
	local victim_top = victim_ground
	local attacker_top = ground

	for _ = 1, 50 do
		run(1 / 60, poses)
		victim_top = math.max(victim_top, actors.GetCenter(victim).y)
		attacker_top = math.max(attacker_top, actors.GetCenter(attacker).y)
	end

	T(victim.health:GetHealth() < 1000)["=="](true)
	T(attacker_top > ground + 1.4)["=="](true)
	T(victim_top > victim_ground + 0.8)["=="](true)
	T(victim.character_movement:IsHanging())["=="](true)
	run(1, poses)
	T(victim.character_movement:IsHanging())["=="](false)
	T(actors.GetCenter(victim).y)["~"](victim_ground, 0.1)
	run(2, poses)
	T(actors.GetCenter(attacker).y)["~"](ground, 0.1)
	T(actors.GetCenter(victim).y)["~"](victim_ground, 0.1)
end)

T.TestPhysics("swinging at nothing in the air neither holds the attacker up nor carries it forward, and a late press goes on with the chain", function()
	create_ground()
	local attacker = create_character(Vec3(0, 6, 0))
	local melee = attacker.weapon_holder:Give("weapon_sword", PLAIN).weapon_melee
	local start = attacker.transform:GetPosition().z
	local actions, time, idle = {}, 0, 0

	while time < 3 and (time < 0.1 or not attacker.character_movement:GetGrounded()) do
		run(1 / 60, {attacker.character_pose})
		time = time + 1 / 60
		idle = melee:GetRunner():IsPlaying() and 0 or idle + 1

		if idle > 3 then melee:Request("light", command(attacker), true) end

		local action = attacker.character_pose.Action

		if action ~= actions[#actions] then actions[#actions + 1] = action end
	end

	T(time)["<"](1)
	T(attacker.transform:GetPosition().z)["~"](start, 0.05)
	T(actions[2])["=="]("sword_jump")
	T(actions[3])["=="]("sword_sky_1")
end)

T.TestPhysics("a victim that is no walking character, like a bird or a fish, is hit and launched but cannot be grabbed", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = Entity.New{
		transform = {Position = Vec3(0, 0.5, -1.6)},
		rigid_body = {MotionType = "dynamic", Shape = BoxShape.New(Vec3(1, 1, 1)), Friction = 1},
		health = {Health = 1000, MaxHealth = 1000},
	}
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.3)
	sword.weapon_melee:Request("light", command(attacker, 0, BUTTON.CROUCH), true)
	T(track_height(victim, 1, {attacker.character_pose}))[">"](1)
	local health = victim.health:GetHealth()
	T(health)["<"](1000)
	run(3, {attacker.character_pose})
	sword.weapon_melee:StartMove(movesets.Get("sword").Moves.dive_throw, true)
	run(4, {attacker.character_pose})
	T(sword.weapon_melee.grabbed)["=="](nil)
	T(sword.weapon_melee:GetRunner():IsPlaying())["=="](false)
end)

T.TestPhysics("a plunge from the air dives to the ground and strikes around the landing", function()
	create_ground()
	local attacker = create_character(Vec3(0, 3, 0))
	local victim = create_character(Vec3(0, 0.05, -1.2), 1000)
	run(0.3)
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	T(attacker.character_movement:GetGrounded())["=="](false)
	sword.weapon_melee:Request("light", command(attacker, 0, BUTTON.CROUCH), true)
	T(attacker.character_pose.Action)["=="]("sword_falling_star")
	run(0.45, {attacker.character_pose})
	T(attacker.character_movement:GetGrounded())["=="](true)
	T(victim.health:GetHealth() < 1000)["=="](true)
	T(attacker.health:GetHealth())["=="](100)
end)

T.TestPhysics("a plunge from high up holds its dive until it lands and strikes on landing", function()
	create_ground()
	local attacker = create_character(Vec3(0, 20, 0))
	local victim = create_character(Vec3(0, 0.05, -2.4), 1000)
	run(0.1)
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	sword.weapon_melee:Request("light", command(attacker, 0, BUTTON.CROUCH), true)
	T(attacker.character_pose.Action)["=="]("sword_falling_star")
	local pose = attacker.character_pose
	run(0.9, {pose})
	T(attacker.character_movement:GetGrounded())["=="](false)
	local name, phase = pose:GetActiveAction()
	T(name)["=="]("sword_falling_star")
	T(phase)["~"](0.42, 0.01)
	T(pose:IsLandHold())["=="](true)
	T(victim.health:GetHealth())["=="](1000)
	run(1.5, {pose, victim.character_pose})
	T(attacker.character_movement:GetGrounded())["=="](true)
	T(victim.health:GetHealth() < 1000)["=="](true)
	T(attacker.move_runner.move)["=="](nil)
	T(pose:IsLandHold())["=="](false)
	T(attacker.health:GetHealth())["=="](100)
end)

T.TestPhysics("back and jump flips away from the target and dodges hits during the flip", function()
	create_ground()
	local player = create_character(Vec3(0, 0.05, 0))
	local enemy = create_character(Vec3(0, 0.05, -1.6), 1000)
	jrpg.SetEnabled(player, true, true)
	player.weapon_holder:Equip(player.weapon_holder:Give("weapon_sword"), "right")
	run(0.3)
	local sword = player.weapon_holder:FindWeapon("weapon_sword")
	local start = (actors.GetCenter(player) - actors.GetCenter(enemy)):GetLength()
	sword.weapon_melee:Step(1 / 60, command(player, -1, BUTTON.JUMP, BUTTON.JUMP), true)
	T(player.character_pose.Action)["=="]("sword_backflip")
	run(0.1, {player.character_pose})
	local health = player.health:GetHealth()
	damage.Deal(player, {Attacker = enemy, Damage = 30, Type = "slash"})
	T(player.health:GetHealth())["=="](health)
	local top = track_height(player, 0.6, {player.character_pose})
	T(top > actors.GetCenter(enemy).y + 0.5)["=="](true)
	T((actors.GetCenter(player) - actors.GetCenter(enemy)):GetLength() > start + 1.5)["=="](true)
	damage.Deal(player, {Attacker = enemy, Damage = 30, Type = "slash"})
	T(player.health:GetHealth() < health)["=="](true)
end)

T.TestPhysics("jumping toward a target vaults over it and lands behind it", function()
	-- how the victim goes down is random, and now and then it does so where the attacker lands
	math.randomseed(1)
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -2), 1000)
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.3)
	local ground = actors.GetCenter(attacker).y
	sword.weapon_melee:Step(1 / 60, command(attacker, 1, BUTTON.JUMP, BUTTON.JUMP), true)
	T(attacker.character_pose.Action)["=="]("sword_skyward_flip")
	local top = track_height(attacker, 1.2, {attacker.character_pose, victim.character_pose})
	T(top > ground + 1.1)["=="](true)
	T(actors.GetCenter(attacker).z < actors.GetCenter(victim).z - 0.6)["=="](true)
	T(actors.GetCenter(attacker).y)["~"](ground, 0.1)
	T(victim.health:GetHealth() < 1000)["=="](true)
end)

T.TestPhysics("the greatsword impale lift pins the victim to the blade and slams it down", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -2), 1000, true)
	victim.source_pose = {bones = VICTIM_BONES}
	local blade = attacker.weapon_holder:Give("weapon_greatsword", PLAIN)
	run(0.3)
	local falls = count_fall_damage()
	blade.weapon_melee:Request("heavy", command(attacker, 0, BUTTON.CROUCH), true)
	T(attacker.character_pose.Action)["=="]("greatsword_impale_lift")
	local held = false
	local pinned = math.huge
	local position, rotation = Vec3(), Quat()

	local function node_position(name)
		return Vec3(blade.prefab:GetNode(name).transform:GetWorldMatrix():GetTranslation())
	end

	for _ = 1, 150 do
		run(1 / 60, {attacker.character_pose, victim.character_pose})

		if grab.IsHeld(victim) then
			held = true
			grab.Get(victim):GetWantedFrame(position, rotation, true)
			local chest = position + rotation:VecMul(Vec3(0, 1.08 * 0.8, 0))
			local point = node_position("blade_base"):GetLerped(0.7, node_position("blade_tip"))
			pinned = math.min(pinned, (chest - point):GetLength())
		end
	end

	T(pinned < 0.05)["=="](true)
	T(held)["=="](true)
	T(grab.IsHeld(victim))["=="](false)
	T(victim.health:GetHealth() < 1000)["=="](true)
	T(victim.ragdoll.thrown or victim.ragdoll.Limp)["~="](nil)
	run(3, {attacker.character_pose, victim.character_pose})
	T(falls.count)["=="](0)
end)

T.TestPhysics("the sword heavens grasp skewers the victim, leaps with it and throws it down", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.8), 1000, true)
	victim.source_pose = {bones = VICTIM_BONES}
	-- every hit staggers, so each one puts the held victim in hitstop
	victim.character_pose:SetForcedReaction("knockdown")
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.3)
	local ground = actors.GetCenter(attacker).y
	local falls = count_fall_damage()
	sword.weapon_melee:Request("heavy", command(attacker, 0, BUTTON.CROUCH), true)
	T(attacker.character_pose.Action)["=="]("sword_heavens_grasp")
	local top = ground
	local held_damage = false
	local was_held = false
	local heights = {}
	local attacker_heights = {}

	for _ = 1, 180 do
		-- no rig carries the sword here
		sword.transform:SetPosition(actors.GetCenter(attacker) + Vec3(0, 0.6, 0))
		run(1 / 60, {attacker.character_pose, victim.character_pose})
		top = math.max(top, actors.GetCenter(attacker).y)

		if grab.IsHeld(victim) then
			was_held = true

			if victim.health:GetHealth() < 1000 then held_damage = true end
		elseif was_held and #heights < 6 then
			list.insert(heights, actors.GetCenter(victim).y)
			list.insert(attacker_heights, actors.GetCenter(attacker).y)
		end
	end

	-- thrown down on the release itself, without hanging in the hitstop of its hit
	T(heights[1] - heights[4] > 0.5)["=="](true)
	-- and the attacker comes down with the move instead of stopping in mid-air
	T(attacker_heights[4])["~"](ground, 0.1)
	T(top > ground + 1.5)["=="](true)
	T(held_damage)["=="](true)
	T(grab.IsHeld(victim))["=="](false)
	T(sword.weapon_melee.grabbed)["=="](nil)
	T(actors.GetCenter(attacker).y)["~"](ground, 0.1)
	run(3, {attacker.character_pose, victim.character_pose})
	T(falls.count)["=="](0)
end)

T.TestPhysics("the sword heavens grasp started in the air dives on to the ground after its throw", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.3)
	local ground = actors.GetCenter(attacker).y
	attacker.character_movement:TeleportTo(Vec3(0, 3, 0))
	sword.weapon_melee:StartMove(movesets.Get("sword").Moves.heavens_grasp, true)
	local runner = sword.weapon_melee:GetRunner()

	-- past the move's own descent, which only comes back down to where it started
	while runner.move and runner.time / runner.duration < 0.754 do
		run(1 / 60, {attacker.character_pose})
	end

	local start = actors.GetCenter(attacker).y
	T(start > ground + 2)["=="](true)
	run(0.1, {attacker.character_pose})
	T(start - actors.GetCenter(attacker).y > 1)["=="](true)
	run(1, {attacker.character_pose})
	T(actors.GetCenter(attacker).y)["~"](ground, 0.1)
end)

T.TestPhysics("a hit of a move that kills throws the body like a knockdown and freezes both fighters", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.6), 10, true)
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	sword.weapon:SetAttributes({})
	run(1, {victim.character_pose})
	sword.weapon_melee:Request("light", command(attacker, 0), true)
	local frozen = false

	for _ = 1, 40 do
		run(1 / 60, {attacker.character_pose, victim.character_pose})
		frozen = frozen or attacker.character_pose:IsFrozen() and victim.character_pose:IsFrozen()
	end

	T(victim.health:IsDead())["=="](true)
	T(frozen)["=="](true)
	T(victim.ragdoll.thrown)["=="](true)
end)

T.TestPhysics("whoever dies in the middle of a move staggers from every hit of it and falls with the last one", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.8), 5, true)
	local event = import("goluwa/event.lua")
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	sword.weapon:SetAttributes({})
	run(0.3, {victim.character_pose})
	local move = movesets.Get("sword").Moves.verdict
	local hits = {}
	local id = {}

	event.AddListener(
		"HealthDamaged",
		id,
		function(entity)
			if entity == victim then hits[#hits + 1] = entity.health:IsDead() end
		end,
		{priority = -1000}
	)

	sword.weapon_melee:StartMove(move, true)

	for _ = 1, move.Duration * 60 + 60 do
		run(1 / 60, {attacker.character_pose, victim.character_pose})

		if hits[1] and not victim.health:IsDead() then
			T(victim.ragdoll.Limp or false)["=="](false)
			T(victim.character_pose.Action == "stagger" or victim.character_pose.airborne)["=="](true)
		end
	end

	event.RemoveListener("HealthDamaged", id)
	T(#hits > 3)["=="](true)

	for i, dead in ipairs(hits) do
		T(dead)["=="](i == #hits)
	end

	T(victim.health:IsDead())["=="](true)
	T(victim.ragdoll.Limp)["=="](true)
end)

T.TestPhysics("secondary raises the blade guard, which parries when fresh and blocks part of a hit after", function()
	create_ground()
	local player = create_character(Vec3(0, 0.05, 0))
	local enemy = create_character(Vec3(0, 0.05, -1.5), 1000)
	jrpg.SetEnabled(player, true, true)
	local holder = player.weapon_holder
	local blade = holder:Give("weapon_greatsword")
	holder:Equip(blade, "right")
	run(0.3)
	player.transform:SetRotation(Quat():Identity())
	local health = player.health:GetHealth()
	damage.Deal(player, {Attacker = enemy, Damage = 30, Type = "slash"})
	local open = health - player.health:GetHealth()
	T(open > 0)["=="](true)
	local script = blade.weapon_melee
	script:Step(1 / 60, command(player, 0, BUTTON.ATTACK2), true)
	T(player.character_pose:IsBlocking())["=="](true)
	T(player.character_pose.state_args.greatsword_guard)["=="]("")
	health = player.health:GetHealth()
	damage.Deal(player, {Attacker = enemy, Damage = 30, Type = "slash"})
	T(player.health:GetHealth())["=="](health)
	T(enemy.character_pose.Action)["=="]("stagger")
	script.guard.Raised = script.guard.Raised - 1
	damage.Deal(player, {Attacker = enemy, Damage = 30, Type = "slash"})
	local guarded = health - player.health:GetHealth()
	T(guarded > 0)["=="](true)
	T(guarded < open * 0.5)["=="](true)
	script:Step(1 / 60, command(player, 0, 0), true)
	T(player.character_pose:IsBlocking())["=="](false)
	T(player.character_pose.state_args.greatsword_guard)["=="](nil)
	-- the same without rpg mode
	jrpg.SetEnabled(player, false)
	run(2)
	player.transform:SetRotation(Quat():Identity())
	enemy.ai_controller:Teleport(Vec3(0, 0.05, -1.5), 0)
	run(0.1)
	script:Step(1 / 60, command(player, 0, BUTTON.ATTACK2), true)
	T(player.character_pose:IsBlocking())["=="](true)
	health = player.health:GetHealth()
	damage.Deal(player, {Attacker = enemy, Damage = 10, Type = "slash"})
	T(player.health:GetHealth())["=="](health)
	script.guard.Raised = script.guard.Raised - 1
	damage.Deal(player, {Attacker = enemy, Damage = 10, Type = "slash"})
	T(player.health:GetHealth())["<"](health)
	T(player.health:GetHealth())[">"](health - 5)
end)

T.TestPhysics("a special that holds is stopped by a guard that faces it, and takes hold of one that looks away", function()
	create_ground()

	for i, case in ipairs{
		{weapon = "sword", guard = true},
		{weapon = "rapier", guard = true},
		{weapon = "sword", guard = false},
		{weapon = "rapier", guard = false},
	} do
		local x = i * 12
		local attacker = create_character(Vec3(x, 0.05, 0))
		local victim = create_character(Vec3(x, 0.05, -2), 1000)
		local blade = attacker.weapon_holder:Give("weapon_" .. case.weapon, PLAIN)
		local shield = victim.weapon_holder:Give("weapon_shield", PLAIN)
		victim.weapon_holder:Equip(shield, "left")
		run(0.3)
		victim.ai_controller:Teleport(Vec3(x, 0.05, -2), case.guard and math.pi or 0)
		run(0.1)
		-- the button stays down, whatever the weapon makes of it
		shield.weapon.IsPrimaryDown = function()
			return true
		end
		local poses = {attacker.character_pose, victim.character_pose}
		local health = victim.health:GetHealth()
		blade.weapon_melee:Request("special", command(attacker, 0), true)
		local held, up = 0, 0

		for _ = 1, 240 do
			shield.weapon_shield:OnWeaponThink(1 / 60, command(victim, 0))
			run(1 / 60, poses)

			if victim.character_movement:IsPinned() then
				held = held + 1

				if victim.character_pose:IsBlocking() then up = up + 1 end
			end
		end

		if case.guard then
			T(held)["=="](0)
			T(victim.health:GetHealth())["=="](health)
		else
			T(held)[">"](60)
			T(up)["<"](5)
			T(victim.health:GetHealth())["<"](health - 30)
		end
	end
end)

T.TestPhysics("a grab on a victim without the carry bones pins it by its centre", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -2), 1000)
	local blade = attacker.weapon_holder:Give("weapon_greatsword", PLAIN)
	run(0.3)
	T(victim.source_pose)["=="](nil)
	blade.weapon_melee:Request("heavy", command(attacker, 0, BUTTON.CROUCH), true)
	local held = false

	for _ = 1, 150 do
		run(1 / 60, {attacker.character_pose, victim.character_pose})
		held = held or grab.IsHeld(victim)
	end

	T(held)["=="](true)
	T(blade.weapon_melee ~= nil)["=="](true)
	T(grab.IsHeld(victim))["=="](false)
	T(victim.health:GetHealth() < 1000)["=="](true)
end)

T.TestPhysics("reloading a weapon script in the middle of a move drops the move instead of stepping the removed script", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	create_character(Vec3(0, 0.05, -2), 1000)
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.3)
	sword.weapon_melee:Request("light", command(attacker, 0), true)
	T(attacker.move_runner:IsPlaying())["=="](true)
	sword.script:Reload()
	import("goluwa/objects/objects.lua").CheckRemovedObjects()
	run(0.5, {attacker.character_pose})
	T(sword.script.Error)["=="](nil)
	T(attacker.move_runner:IsPlaying())["=="](false)
	sword.weapon_melee:Request("light", command(attacker, 0), true)
	T(attacker.character_pose.Action)["=="]("sword_light_1")
	run(0.6, {attacker.character_pose})
	T(sword.script.Error)["=="](nil)
end)

T.TestPhysics("a grab whose victim dies and is removed before the throw ends without an error", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -2), 5)
	victim.health:SetRemoveOnDeath(true)
	local blade = attacker.weapon_holder:Give("weapon_greatsword", PLAIN)
	blade.weapon:SetAttributes({})
	run(0.3)
	blade.weapon_melee:Request("heavy", command(attacker, 0, BUTTON.CROUCH), true)
	local objects = import("goluwa/objects/objects.lua")

	for _ = 1, 150 do
		run(1 / 60, {attacker.character_pose})
		objects.CheckRemovedObjects()
	end

	T(victim:IsValid())["=="](false)
	T(blade.script.Error)["=="](nil)
	T(blade.weapon_melee.grabbed)["=="](nil)
	blade.weapon_melee:Request("light", command(attacker, 0), true)
	T(attacker.character_pose.Action)["=="]("greatsword_cleave")
end)

T.TestPhysics("a victim forced to knock down is thrown by the weakest hit", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.5), 100000, true)
	victim.character_pose:SetForcedReaction("knockdown")
	run(1, {victim.character_pose})
	damage.Deal(victim, {Attacker = attacker, Damage = 1, Direction = Vec3(0, 0, -1)})
	run(0.2, {victim.character_pose})
	T(victim.ragdoll.Limp)["=="](true)
	T(victim.health:IsDead())["=="](false)
	run(8, {victim.character_pose})
	T(victim.ragdoll.Limp)["=="](false)
end)

T.TestPhysics("a victim forced to stagger staggers on every hit and is never thrown", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.5), 100, true)
	victim.character_pose:SetForcedReaction("stagger")
	run(1, {victim.character_pose})
	damage.Deal(victim, {Attacker = attacker, Damage = 1, Direction = Vec3(0, 0, -1)})
	T(victim.character_pose.Action)["=="]("stagger")
	run(1.5, {victim.character_pose})
	damage.Deal(victim, {Attacker = attacker, Damage = 60, Direction = Vec3(0, 0, -1)})
	run(0.2, {victim.character_pose})
	T(victim.ragdoll.Limp)["=="](false)
	T(victim.character_pose.Action)["=="]("stagger")
end)

T.TestPhysics("a victim forced to flinch never staggers or gets thrown", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.5), 100, true)
	victim.character_pose:SetForcedReaction("flinch")
	run(1, {victim.character_pose})
	damage.Deal(victim, {Attacker = attacker, Damage = 60, Direction = Vec3(0, 0, -1)})
	run(0.2, {victim.character_pose})
	T(victim.ragdoll.Limp)["=="](false)
	T(victim.character_pose.Action ~= "stagger")["=="](true)
end)

T.TestPhysics("an unkillable victim reacts to a lethal hit, survives it and regenerates", function()
	create_ground(0.85)
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -1.5), 100, true)
	victim.health:SetUnkillable(true)
	victim.health:SetUnkillableRefillDelay(0.3)
	victim.character_pose:SetForcedReaction("knockdown")
	run(1, {victim.character_pose})
	damage.Deal(victim, {Attacker = attacker, Damage = 1000, Direction = Vec3(0, 0, -1)})
	T(victim.health:IsDead())["=="](false)
	T(victim.health:GetHealth())["=="](1)
	run(0.2, {victim.character_pose})
	T(victim.ragdoll.Limp)["=="](true)

	T.WaitUntil(function()
		return victim.health:GetHealth() == 100
	end, 5)

	run(8, {victim.character_pose})
	T(victim.ragdoll.Limp)["=="](false)
end)

T.TestPhysics("a move that runs into a wall is canceled and plays backwards to where it started", function()
	create_ground()
	Entity.New{
		transform = {Position = Vec3(0, 1, -1.1), Scale = Vec3(10, 2, 0.2)},
		rigid_body = {
			MotionType = "static",
			WorldGeometry = true,
			Shape = BoxShape.New(Vec3(1, 1, 1)),
		},
	}
	local attacker = create_character(Vec3(0, 0.05, 0))
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.5)
	local pose = attacker.character_pose
	local runner = attacker.move_runner or sword.weapon_melee:GetRunner()
	sword.weapon_melee:Request("heavy", attacker.character_movement:GetCommand(), true)
	local canceled_at, phase_before
	local effects = import("lua/jrpg/effects.lua")
	local impact = effects.Impact
	local impacts = 0
	effects.Impact = function(...)
		impacts = impacts + 1
		return impact(...)
	end

	for i = 1, 90 do
		run(1 / 60, {pose})

		if runner:IsRewinding() then
			local _, phase, rewinding = pose:GetActiveAction()

			if not canceled_at then
				canceled_at = i
				phase_before = phase
				T(rewinding)["=="](true)
			elseif phase then
				T(phase <= phase_before)["=="](true)
				phase_before = phase
			end
		end
	end

	effects.Impact = impact
	T(impacts > 0)["=="](true)
	T(canceled_at ~= nil)["=="](true)
	T(runner:IsPlaying())["=="](false)
	T(pose:GetActiveAction())["=="](nil)
	T(attacker.transform:GetPosition().z > -0.3)["=="](true)
end)

T.TestPhysics("a move canceled by a wall before its hit still makes the impact on the wall", function()
	create_ground()
	Entity.New{
		transform = {Position = Vec3(0, 1, -1.1), Scale = Vec3(10, 2, 0.2)},
		rigid_body = {
			MotionType = "static",
			WorldGeometry = true,
			Shape = BoxShape.New(Vec3(1, 1, 1)),
		},
	}
	local attacker = create_character(Vec3(0, 0.05, 0))
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.5)
	local effects = import("lua/jrpg/effects.lua")
	local impact = effects.Impact
	local impacts = 0
	effects.Impact = function(...)
		impacts = impacts + 1
		return impact(...)
	end
	sword.weapon_melee:Request("light", attacker.character_movement:GetCommand(), true)
	run(0.1, {attacker.character_pose})
	T(impacts)["=="](0)
	local runner = attacker.move_runner
	runner:Rewind(true, true)
	effects.Impact = impact
	T(impacts > 0)["=="](true)
	T(runner:IsRewinding())["=="](true)
end)

T.TestPhysics("a swing that strikes a wall from a distance is canceled, but one that hits a victim is not", function()
	create_ground()
	Entity.New{
		transform = {Position = Vec3(0, 1, -1.4), Scale = Vec3(10, 2, 0.2)},
		rigid_body = {
			MotionType = "static",
			WorldGeometry = true,
			Shape = BoxShape.New(Vec3(1, 1, 1)),
		},
	}
	local attacker = create_character(Vec3(0, 0.05, 0))
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.5)
	local runner = attacker.move_runner or sword.weapon_melee:GetRunner()
	sword.weapon_melee:Request("light", attacker.character_movement:GetCommand(), true)
	local rewound = false

	for _ = 1, 60 do
		run(1 / 60, {attacker.character_pose})
		rewound = rewound or runner:IsRewinding()
	end

	T(rewound)["=="](true)
	local fighter = create_character(Vec3(5, 0.05, 0))
	local victim = create_character(Vec3(5, 0.05, -2.2), 1000)
	local blade = fighter.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.5)
	local fighter_runner = blade.weapon_melee:GetRunner()
	blade.weapon_melee:Request("light", fighter.character_movement:GetCommand(), true)
	rewound = false

	for _ = 1, 60 do
		run(1 / 60, {fighter.character_pose})
		rewound = rewound or fighter_runner:IsRewinding()
	end

	T(victim.health:GetHealth() < 1000)["=="](true)
	T(rewound)["=="](false)
end)

T.TestPhysics("an armed npc closes to the sword's range and uses more than one move", function()
	create_ground()
	local npc = create_character(Vec3(0, 0.05, 0), 1000)
	npc.ai_controller:SetFaction("enemy")
	npc.ai_controller:SetWalkSpeed(3)
	npc.ai_controller:SetRunSpeed(3)
	local sword = npc.weapon_holder:Give("weapon_sword", PLAIN)
	local player = Entity.New{
		ComponentSet = {
			"transform",
			"player_controller",
			"character_movement",
			"character_pose",
			"health",
		},
		transform = {Position = Vec3(6, 0.05, 0)},
		player_controller = {Source = "queue"},
		health = {Health = 1000, MaxHealth = 1000},
	}
	player.player_controller.cmd.mode = "walk"
	player.character_movement:TeleportTo(Vec3(6, 0.05, 0))
	local runner = sword.weapon_melee:GetRunner()
	local seen = {}
	local closest = math.huge

	for _ = 1, 15 * 60 do
		run(1 / 60, {npc.character_pose})
		local move = runner:IsPlaying() and runner.move

		if move then seen[move] = true end

		closest = math.min(closest, npc.transform:GetPosition():Distance(player.transform:GetPosition()))
	end

	T(closest < sword.weapon_melee.Range)["=="](true)
	T(player.health.Health < player.health.MaxHealth)["=="](true)
	T(table.count(seen) > 1)["=="](true)
end)

T.TestPhysics("a hit taken during a move stops it without rewinding", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local enemy = create_character(Vec3(0, 0.05, 6))
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.5)
	local pose = attacker.character_pose
	local runner = sword.weapon_melee:GetRunner()
	sword.weapon_melee:Request("heavy", attacker.character_movement:GetCommand(), true)
	run(0.2, {pose})
	T(runner:IsPlaying())["=="](true)
	damage.Deal(attacker, {Attacker = enemy, Damage = 2, Direction = Vec3(0, 0, -1)})
	run(1 / 30, {pose})
	T(runner:IsPlaying())["=="](false)
	T(runner:IsRewinding())["=="](false)
	T(sword.weapon_melee.queued)["=="](nil)
end)

T.TestPhysics("a swing blocked by a guard is canceled, a swing that breaks the guard is not", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local blocker = create_character(Vec3(0, 0.05, -1.8), 1000)
	jrpg.SetEnabled(blocker, true)
	local shield = blocker.weapon_holder:Give("weapon_greatsword")
	blocker.weapon_holder:Equip(shield, "right")
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.5)
	blocker.ai_controller:Teleport(Vec3(0, 0.05, -1.8), math.pi)
	run(0.1)
	local script = shield.weapon_melee
	script:Step(1 / 60, command(blocker, 0, BUTTON.ATTACK2), true)
	script.guard.Raised = script.guard.Raised - 1
	script.UpdateGuard = function() end
	T(blocker.character_pose:IsBlocking())["=="](true)
	local stamina = blocker.rpg:GetStamina()
	local runner = sword.weapon_melee:GetRunner()
	sword.weapon_melee:Request("light", attacker.character_movement:GetCommand(), true)
	local rewound = false
	local lowest = stamina

	for _ = 1, 60 do
		run(1 / 60, {attacker.character_pose, blocker.character_pose})
		rewound = rewound or runner:IsRewinding()
		lowest = math.min(lowest, blocker.rpg:GetStamina())
	end

	T(lowest < stamina)["=="](true)
	T(rewound)["=="](true)
	local second = create_character(Vec3(6, 0.05, 0))
	local weak = create_character(Vec3(6, 0.05, -1.8), 1000)
	jrpg.SetEnabled(weak, true)
	local guard = weak.weapon_holder:Give("weapon_greatsword")
	weak.weapon_holder:Equip(guard, "right")
	local blade = second.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.5)
	weak.ai_controller:Teleport(Vec3(6, 0.05, -1.8), math.pi)
	run(0.1)
	local weak_script = guard.weapon_melee
	weak_script:Step(1 / 60, command(weak, 0, BUTTON.ATTACK2), true)
	weak_script.guard.Raised = weak_script.guard.Raised - 1
	weak_script.UpdateGuard = function() end
	weak.rpg:SetStamina(1)
	local second_runner = blade.weapon_melee:GetRunner()
	blade.weapon_melee:Request("light", second.character_movement:GetCommand(), true)
	rewound = false

	for _ = 1, 60 do
		run(1 / 60, {second.character_pose, weak.character_pose})
		rewound = rewound or second_runner:IsRewinding()
	end

	T(weak.rpg:IsStunned())["=="](true)
	T(rewound)["=="](false)
end)

T.TestPhysics("a move with follow orbits the live position of its victim instead of where it stood", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(1.2, 0.05, -2.4), 1000)
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.5)
	local move = movesets.Get("sword").Moves.light_1
	move.Follow = 12
	sword.weapon_melee:Request("light", attacker.character_movement:GetCommand(), true)
	run(0.1)
	victim.ai_controller:Teleport(Vec3(-1.2, 0.05, -2.4), 0)
	run(0.35)
	move.Follow = nil
	T(attacker.transform:GetPosition().x < -0.2)["=="](true)
end)

T.TestPhysics("a move goes straight through its victim in its through range and collides with it again after", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -2), 1000)
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.5)
	local original = movesets.Source.sword
	local data = table.copy(original)
	local move = data.Moves.light_1
	move.Duration = 1
	move.Events = nil
	move.Through = {{0.2, 0.6}}
	move.Keys = {{0.2, motion = {0, 1.2, 1}}, {0.5, motion = {0, -1.3, 1}}}
	movesets.Update("sword", data)
	local ground = attacker.transform:GetPosition().y
	sword.weapon_melee:Request("light", attacker.character_movement:GetCommand(), true)
	local side, top = 0, 0

	for _ = 1, 60 do
		run(1 / 60, {attacker.character_pose, victim.character_pose})
		local position = attacker.transform:GetPosition()
		side = math.max(side, math.abs(position.x))
		top = math.max(top, position.y - ground)
	end

	movesets.Update("sword", original)
	T(attacker.transform:GetPosition().z)["~"](-3.3, 0.1)
	T(side)["<"](0.05)
	T(top)["<"](0.05)
	T((victim.transform:GetPosition() - Vec3(0, ground, -2)):GetLength())["<"](0.1)
	T(attacker.rigid_body:ShouldCollide(victim.rigid_body))["=="](true)
end)

T.TestPhysics("a pinned victim stays where it is, is not knocked down by a big hit and is free again after", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -0.4), 100, true)
	run(1, {victim.character_pose})
	local home = victim.transform:GetPosition():Copy()
	victim.character_movement:Pin(0.5)
	run(0.05, {victim.character_pose})
	damage.Deal(victim, {Attacker = attacker, Damage = 60, Direction = Vec3(0, 0, -1)})
	run(0.3, {victim.character_pose})
	T(victim.ragdoll.Limp)["=="](false)
	T((victim.transform:GetPosition() - home):GetLength())["<"](0.01)
	run(1, {victim.character_pose})
	T(victim.character_movement:IsPinned())["=="](false)
	T(victim.rigid_body:GetCollisionEnabled())["=="](true)
end)

T.TestPhysics("a move that does not rewind keeps going when it is blocked and ends where it ends up", function()
	create_ground()
	Entity.New{
		transform = {Position = Vec3(0, 1, -1.1), Scale = Vec3(10, 2, 0.2)},
		rigid_body = {
			MotionType = "static",
			WorldGeometry = true,
			Shape = BoxShape.New(Vec3(1, 1, 1)),
		},
	}
	local attacker = create_character(Vec3(0, 0.05, 0))
	local sword = attacker.weapon_holder:Give("weapon_sword", PLAIN)
	run(0.5)
	local pose = attacker.character_pose
	local runner = sword.weapon_melee:GetRunner()
	local move = movesets.Get("sword").Heavy
	move.Rewind = false
	sword.weapon_melee:Request("heavy", attacker.character_movement:GetCommand(), true)
	local rewound = false

	for _ = 1, 90 do
		run(1 / 60, {pose})
		rewound = rewound or runner:IsRewinding()
	end

	move.Rewind = true
	T(rewound)["=="](false)
	T(runner:IsPlaying())["=="](false)
	T(attacker.transform:GetPosition().z > -1)["=="](true)
end)

T.TestPhysics("a slam that hits nobody lands on the ground, and a wall in front of it still stops it", function()
	create_ground()
	local attacker = create_character(Vec3(0, 0.05, 0))
	local sword = attacker.weapon_holder:Give("weapon_greatsword", PLAIN)
	run(0.5)
	local runner = sword.weapon_melee:GetRunner()

	local function slam()
		local rewound = false
		sword.weapon_melee:StartMove(movesets.Get("greatsword").Moves.earthsplitter, true)
		T(runner:IsPlaying())["=="](true)

		for _ = 1, 110 do
			run(1 / 60, {attacker.character_pose})
			rewound = rewound or runner:IsRewinding()
		end

		return rewound
	end

	T(slam())["=="](false)
	attacker.ai_controller:Teleport(Vec3(0, 0.05, 0), 0)
	run(0.1)
	Entity.New{
		transform = {Position = Vec3(0, 2, -2.5), Scale = Vec3(10, 6, 1)},
		rigid_body = {
			MotionType = "static",
			WorldGeometry = true,
			Shape = BoxShape.New(Vec3(1, 1, 1)),
		},
	}
	T(slam())["=="](true)
end)

T.TestPhysics("a staff casts with its own elements and statuses while its holder walks on, and not without mana", function()
	create_ground()
	local caster = create_character(Vec3(0, 0.05, 0))
	local victim = create_character(Vec3(0, 0.05, -8), 1000)
	jrpg.SetEnabled(caster, true)
	caster.rpg:SetCheat(false)
	caster.rpg:SetMana(15)
	caster.health:SetHealth(50)
	local holder = caster.weapon_holder
	local staff = holder:Give("weapon_staff", {rarity = "common", bonus = 0, names = {"fire", "leech"}})
	holder:Equip(staff, "right")
	run(0.3)
	local seen
	local event = import("goluwa/event.lua")

	event.AddListener("HealthDamaged", staff, function(entity, _, _, info)
		if info.Type == "magic" and not seen then seen = info end
	end)

	local melee = staff.weapon_melee
	melee:Request("light", command(caster, 1), true)
	T(caster.character_pose.Action)["=="]("staff_sweep")
	T(caster.rpg:GetMana() < 15)["=="](true)
	T(caster.character_movement.drive)["=="](nil)

	for _ = 1, 100 do
		run(1 / 60, {caster.character_pose})

		for _, entity in ipairs(Entity.World:GetChildren()) do
			if entity.magic_projectile then entity.magic_projectile:OnUpdate(1 / 60) end
		end
	end

	event.RemoveListener("HealthDamaged", staff)
	T(seen ~= nil)["=="](true)
	T(seen.Attributes[1])["=="]("fire")
	T(seen.Weapon)["=="](staff)
	T(victim.health:GetHealth() < 1000)["=="](true)
	T(caster.health:GetHealth() > 50)["=="](true)
	caster.rpg:SetMana(0)
	T(melee:StartMove(movesets.Get("staff").Moves.sweep, true))["=="](false)
end)

T.TestPhysics("a strike hits everyone inside of its mark a moment after it was cast, and not its caster or who left", function()
	create_ground()
	local caster = create_character(Vec3(0, 0.05, 0))
	local near = create_character(Vec3(0, 0.05, -4), 1000)
	local rim = create_character(Vec3(2.2, 0.05, -4), 1000)
	local outside = create_character(Vec3(-4, 0.05, -4), 1000)
	jrpg.SetEnabled(caster, true)
	local holder = caster.weapon_holder
	local staff = holder:Give("weapon_staff", {rarity = "common", bonus = 0, names = {"water"}})
	holder:Equip(staff, "right")
	run(0.3)
	local health = caster.health:GetHealth()
	staff.weapon_melee:Request("heavy", command(caster, 1), true)
	T(caster.character_pose.Action)["=="]("staff_strike")
	local strike

	local function find()
		for _, entity in ipairs(Entity.World:GetChildren()) do
			if entity.magic_strike then return entity end
		end
	end

	for _ = 1, 60 do
		run(1 / 60, {caster.character_pose})
		strike = find()

		if strike then break end
	end

	T(strike ~= nil)["=="](true)
	T((strike.transform:GetPosition() - Vec3(0, 0, -4)):GetLength())["<"](0.6)
	strike.magic_strike:OnUpdate(0.3)
	T(near.health:GetHealth())["=="](1000)
	strike.magic_strike:OnUpdate(0.4)
	T(find())["=="](nil)
	T(near.health:GetHealth() < 1000)["=="](true)
	T(rim.health:GetHealth() < 1000)["=="](true)
	T(rim.health:GetHealth() > near.health:GetHealth())["=="](true)
	T(outside.health:GetHealth())["=="](1000)
	T(caster.health:GetHealth())["=="](health)
end)

T.TestPhysics("a nova bursts around its caster wherever they went, and throws back who is close", function()
	create_ground()
	local caster = create_character(Vec3(0, 0.05, 0))
	local near = create_character(Vec3(1, 0.05, -2), 1000)
	local outside = create_character(Vec3(-7, 0.05, 0), 1000)
	jrpg.SetEnabled(caster, true)
	local holder = caster.weapon_holder
	local staff = holder:Give("weapon_staff", {rarity = "common", bonus = 0, names = {"fire"}})
	holder:Equip(staff, "right")
	run(0.3)
	local health = caster.health:GetHealth()

	local function find()
		for _, entity in ipairs(Entity.World:GetChildren()) do
			if entity.magic_strike then return entity end
		end
	end

	local function cast()
		staff.weapon_melee:Request("light", command(caster, 0, BUTTON.CROUCH), true)
		T(caster.character_pose.Action)["=="]("staff_nova")

		for _ = 1, 60 do
			run(1 / 60, {caster.character_pose})

			if find() then return find() end
		end
	end

	local nova = cast()
	T(nova ~= nil)["=="](true)
	caster.character_movement:TeleportTo(Vec3(1, 0.05, 0))
	nova.magic_strike:OnUpdate(0.1)
	T((nova.transform:GetPosition() - Vec3(1, 0, 0)):GetLength())["<"](0.3)
	T(near.health:GetHealth())["=="](1000)
	nova.magic_strike:OnUpdate(0.4)
	T(find())["=="](nil)
	T(near.health:GetHealth() < 1000)["=="](true)
	T(outside.health:GetHealth())["=="](1000)
	T(caster.health:GetHealth())["=="](health)
	run(0.6)
	T(near.transform:GetPosition().z)["<"](-3.5)
	run(1, {caster.character_pose})
	-- it is over when its caster dies
	local left = near.health:GetHealth()
	nova = cast()
	T(nova ~= nil)["=="](true)
	near.character_movement:TeleportTo(Vec3(1, 0.05, -2))
	caster.health:SetHealth(0)
	nova.magic_strike:OnUpdate(0.5)
	T(find())["=="](nil)
	T(near.health:GetHealth())["=="](left)
end)

T.TestPhysics("a beam pours for as long as its button is held and there is mana for it", function()
	create_ground()

	-- both do only what they are told
	local function create(position)
		return Entity.New{
			ComponentSet = {
				"transform",
				"player_controller",
				"character_movement",
				"character_pose",
				"weapon_holder",
				"health",
			},
			transform = {Position = position},
			player_controller = {Source = "queue"},
			health = {Health = 1000, MaxHealth = 1000},
		}
	end

	local caster = create(Vec3(0, 0.05, 0))
	local victim = create(Vec3(0, 0.05, -5))
	jrpg.SetEnabled(caster, true)
	local holder = caster.weapon_holder
	local staff = holder:Give("weapon_staff", {rarity = "common", bonus = 0, names = {}})
	holder:Equip(staff, "right")
	run(0.3)
	local number = 0
	local rpg = caster.rpg

	local function find()
		for _, entity in ipairs(Entity.World:GetChildren()) do
			if entity.magic_beam then return entity end
		end
	end

	local function hold(seconds, buttons)
		for i = 1, math.floor(seconds * 60 + 0.5) do
			local cmd = command(caster, 0, buttons, i == 1 and buttons or 0)
			number = number + 1
			cmd.number = number
			cmd.mode = "walk"
			-- at the chest
			cmd.aim:SetLookDirection(Vec3(0, -0.08, -1))
			caster.player_controller:PushCommands{cmd}
			local idle = command(victim, 0, 0)
			idle.number = number
			idle.mode = "walk"
			victim.player_controller:PushCommands{idle}
			run(1 / 60, {caster.character_pose})

			if find() then find().magic_beam:OnUpdate(1 / 60) end
		end
	end

	rpg:SetMana(100)
	hold(1.5, BUTTON.RELOAD)
	T(find() ~= nil)["=="](true)
	T(caster.character_pose.Action)["=="]("staff_beam")
	T(victim.health:GetHealth())["<"](980)
	T(rpg:GetMana())["<"](85)
	-- let go
	hold(0.1, 0)
	T(find())["=="](nil)
	local left = victim.health:GetHealth()
	hold(1, 0)
	T(victim.health:GetHealth())["=="](left)
	-- out of mana
	rpg:SetMana(12)
	hold(0.9, BUTTON.RELOAD)
	T(find())["=="](nil)
	T(rpg:GetMana())["<"](12)
end)

T.TestPhysics("a character blinks through another one but not through a wall", function()
	create_ground()
	local character = create_character(Vec3(0, 0.05, 0))
	create_character(Vec3(0, 0.05, -2), 1000)
	run(0.3)
	character.character_movement:Blink(0, -4)
	T(character.rigid_body:GetOriginPosition().z)["~"](-4)
	T(character.character_movement:GetGrounded())["=="](true)
	local wall = Entity.New{Name = "wall"}
	wall:AddComponent("transform")
	wall.transform:SetPosition(Vec3(4, 1, -4))
	wall:AddComponent("rigid_body", {Shape = BoxShape.New(Vec3(0.5, 4, 8)), MotionType = "static"})
	run(0.1)
	character.character_movement:Blink(8, -4)
	T(character.rigid_body:GetOriginPosition().x)["<"](3.75)
	T(character.rigid_body:GetOriginPosition().x)[">"](3)
	wall:Remove()
end)
