-- plays every move of the blades against somebody who stands there, without a renderer and faster than time, and says where
-- what is seen and what happens are apart:
-- luajit glw --headless --physics --no-audio --exit-on-error lua ./addons/jrpg/lua/examples/move_check.lua
-- WEAPONS ("sword,rapier"), MOVES ("light_1,heavy"), DISTANCE and ALL=1 (also what is fine) are read from the environment
local Vec3 = import("goluwa/structs/vec3.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local steam = import("goluwa/steam/steam.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local Entity = import("goluwa/entities/entity.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local biped = import("lua/biped.lua")

-- what a model is posed with is only there with a renderer
if not RENDER_3D then
	local components = Entity.GetValidComponents()
	components.animator = import("goluwa/entities/components/animator.lua")
	components.armature = import("goluwa/entities/components/armature.lua")
	components.eyes = import("goluwa/entities/components/eyes.lua")
	components.armature.RegisterSkeleton(biped.SkeletonName, biped.Bones)
	import("addons/source_loader/lua/model_decoders/mdl.lua")
end

local npcs = import("lua/npcs.lua")
local movesets = import("lua/movesets.lua")
local actors = import("lua/actors.lua")
local grab = import("lua/grab.lua")
local move_timing = import("lua/jrpg/move_timing.lua")
import("lua/jrpg/stagger.lua").GaugeDamage = math.huge
local WEAPONS = (os.getenv("WEAPONS") or "sword,greatsword,rapier,reaper,shovel"):split(",")
local MOVES = os.getenv("MOVES") and os.getenv("MOVES"):split(",")
local DISTANCE = tonumber(os.getenv("DISTANCE")) or 1.8
-- one plunges onto somebody
local PLUNGE_DISTANCE = 1
local PLUNGE_HEIGHT = 2.5
local ALL = os.getenv("ALL") == "1"
local DT = 1 / 60
local SETTLE = 0.5
local TAIL = 0.3
local AIR_HEIGHT = 1.5
local PLAIN = {rarity = "common", bonus = 0, names = {}}
system.SetFixedFrameTime(DT)
-- frames do not wait for the physics thread otherwise
pvars.Set("phys_async", false)
math.randomseed(1)
steam.MountSourceGame("gmod")
Entity.New{
	transform = {Position = Vec3(0, -0.5, 0), Scale = Vec3(100, 1, 100)},
	rigid_body = {
		MotionType = "static",
		WorldGeometry = true,
		Shape = BoxShape.New(Vec3(1, 1, 1)),
	},
}
local animated = {}

-- only what is drawn is animated otherwise. It comes before the poses that go over it
event.AddListener("Update", "move_check_animators", function(dt)
	for _, animator in ipairs(animated) do
		animator:Animate(dt)
	end
end)

local attacker = npcs.Spawn("alyx", Vec3(0, 0.05, 0), 0, {Faction = "neutral"})
local victim = npcs.Spawn("breen", Vec3(0, 0.05, -DISTANCE), math.pi, {Faction = "neutral"})

local function prepare(entity, other)
	entity.health:SetMaxHealth(1e6)
	entity.health:SetHealth(1e6)
	entity.health:SetUnkillable(true)
	entity.ai_controller:SetWander(false)
	entity.ai_controller.NextCommand = function(self)
		local cmd = self.cmd
		cmd.number = cmd.number + 1
		cmd.mode = "walk"
		cmd.forward, cmd.side = 0, 0
		cmd.buttons, cmd.pressed = usercmd.BUTTON.ACTIVE, 0
		local way = actors.GetCenter(other) - actors.GetCenter(entity)
		way.y = 0

		if way:GetLength() > 0.2 then cmd.view:SetLookDirection(way:GetNormalized()) end

		cmd.aim:CopyFrom(cmd.view)
		return cmd
	end

	if RENDER_3D then return end

	entity.animator.Refresh = function(self)
		self.rig:Update()
	end
	entity:EnsureComponent("armature", {Skeleton = biped.SkeletonName})

	model_loader.LoadModel(entity.model.ModelPath, function(data)
		entity.animator:Bind(data.skeleton)
		animated[#animated + 1] = entity.animator
	end)
end

prepare(attacker, victim)
prepare(victim, attacker)
-- hitstop holds only the picture of who strikes, that would hide where the blade is by then
attacker.character_pose.Freeze = function() end

local function reset(entity, position)
	entity.ragdoll:SkipGetup()
	entity.character_movement:Reset("walk")
	entity.character_movement:TeleportTo(position)
	entity.rigid_body:SetVelocity(Vec3())

	if entity.stagger then entity:RemoveComponent("stagger") end
end

local function lift(entity, height, z)
	local movement = entity.character_movement
	movement:TeleportTo(Vec3(0, height, z))
	movement:Push(Vec3(0, 1, 0))
	movement:Hang(0.6)
end

-- what is done in the air, and whether the victim is up there too
local function get_air_moves(set)
	local air = {}

	for _, slot in ipairs{"Air", "AirHeavy", "Plunge"} do
		local move = set[slot]

		while move and not air[move] do
			air[move] = slot == "Plunge" and "above" or "both"
			move = move.Next
		end
	end

	return air
end

local jobs = {}

for _, weapon in ipairs(WEAPONS) do
	local set = movesets.Get(weapon)
	local air = get_air_moves(set)
	local names = {}

	for name in pairs(set.Moves) do
		if not MOVES or table.has_value(MOVES, name) then names[#names + 1] = name end
	end

	table.sort(names)

	for _, name in ipairs(names) do
		local move = set.Moves[name]
		jobs[#jobs + 1] = {
			Weapon = weapon,
			Name = name,
			Move = move,
			Air = air[move],
			Distance = air[move] == "above" and PLUNGE_DISTANCE or DISTANCE,
		}
	end
end

local function get_node(weapon, name)
	return Vec3(weapon.prefab:GetNode(name).transform:GetWorldMatrix():GetTranslation())
end

local function get_bones(entity)
	local rig = entity.animator:GetRig()
	local world = entity.transform:GetWorldMatrix()
	local out = {}

	for _, name in ipairs(move_timing.Bones) do
		local bone = biped.GetBone(rig, name)
		out[name] = world:TransformVector(Vec3(bone.m30, bone.m31, bone.m32))
	end

	return out
end

local weapon
local index, job = 0
local frame = 0
local checked, bad = 0, 0

local function start_job()
	index = index + 1
	job = jobs[index]
	frame = 0

	if not job then
		logf("%d moves, %d with something apart\n", checked, bad)
		system.ShutDown(bad > 0 and 1 or 0)
		return
	end

	if not weapon or weapon.weapon_melee.Moveset ~= job.Weapon then
		if weapon then weapon:Remove() end

		weapon = attacker.weapon_holder:Give("weapon_" .. job.Weapon, PLAIN)
		attacker.weapon_holder:Equip(weapon, "right")
	end

	weapon.weapon:SetDrawn(true)
	reset(attacker, Vec3(0, 0.05, 0))
	reset(victim, Vec3(0, 0.05, -job.Distance))
	job.Record = {Frames = {}, Events = {}}
end

local function finish_job()
	local rows = move_timing.Check(job.Move, job.Record)
	checked = checked + 1
	local found = false

	for _, row in ipairs(rows) do
		found = found or row.Bad
	end

	if found then bad = bad + 1 end

	if not found and not ALL then return end

	logf("%s %s (%.2f s)\n", job.Weapon, job.Name, job.Move.Duration)

	for _, row in ipairs(rows) do
		if row.Bad or ALL then logf("  %s %s\n", row.Bad and "!" or " ", row.Text) end
	end
end

event.AddListener("LateUpdate", "move_check", function()
	if not attacker.animator:GetRig() or not victim.animator:GetRig() then return end

	if index == 0 then start_job() end

	if not job then return end

	frame = frame + 1
	local time = (frame - math.ceil(SETTLE / DT)) * DT

	-- what was thrown lies elsewhere by now
	if frame == 5 then
		reset(attacker, Vec3(0, 0.05, 0))
		reset(victim, Vec3(0, 0.05, -job.Distance))
	end

	if job.Air and math.abs(time + 0.1) < DT / 2 then
		lift(attacker, job.Air == "above" and PLUNGE_HEIGHT or AIR_HEIGHT, 0)

		if job.Air == "both" then lift(victim, AIR_HEIGHT, -job.Distance) end
	end

	local melee = weapon.weapon_melee
	local record = job.Record

	if math.abs(time) < DT / 2 then
		melee.combo = 0
		melee.OnMoveEvent = function(self, move, what, f)
			record.Events[#record.Events + 1] = {Event = what, Time = #record.Frames * DT}
			return getmetatable(self).OnMoveEvent(self, move, what, f)
		end
		assert(melee:StartMove(job.Move, true), job.Name)
		return
	end

	if time < 0 then return end

	local name, phase = attacker.character_pose:GetActiveAction()
	record.Frames[#record.Frames + 1] = {
		Time = #record.Frames * DT,
		Phase = name == job.Move.Action and phase or nil,
		Base = get_node(weapon, "blade_base"),
		Tip = get_node(weapon, "blade_tip"),
		Victim = get_bones(victim),
		Attacker = get_bones(attacker),
		Held = grab.IsHeld(victim),
		Airborne = not attacker.character_movement:GetGrounded(),
	}

	if time > job.Move.Duration + TAIL and not attacker.move_runner:IsPlaying() then
		finish_job()
		start_job()
	end
end)
