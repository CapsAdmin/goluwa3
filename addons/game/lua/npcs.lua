local Quat = import("goluwa/structs/quat.lua")
local prefab = import("goluwa/entities/prefab.lua")
local Entity = import("goluwa/entities/entity.lua")
local GridNav = import("goluwa/navigation/grid_nav.lua")
local commands = import("goluwa/cli/commands.lua")
local render3d = RENDER_3D and import("goluwa/render3d/render3d.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local UNIT = import("goluwa/static_world/units.lua").meters
import("lua/damage.lua")
local outfit = import("lua/outfit.lua")
local gaze = import("lua/gaze.lua")
local movesets = import("lua/movesets.lua")
local voices = import("lua/npc_voices.lua")
local taunts = import("lua/npc_taunts.lua")
local cutscenes = import("lua/npc_cutscenes.lua")
local rigs = import("lua/creature_rigs.lua")
local PlayerController = import("lua/components/player_controller.lua")
local AIController = import("lua/components/ai_controller.lua")
local eyes = RENDER_3D and import("goluwa/entities/components/eyes.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local npc_motor = import("lua/npc_motor.lua")
local npcs = {}
-- a person only looks with the eyes at what the head already faces, or they would be stuck in the corners
local HUMAN_VIEW_ANGLE = math.rad(35)
npcs.Definitions = import("lua/npc_definitions.lua")
local builtin = {
	citizen = {
		Biped = true,
		Player = true,
		Model = "models/player/group01/male_01.mdl",
		WalkSpeed = 80,
		RunSpeed = 210,
		Sounds = voices.citizen,
	},
	mannequin = {
		Biped = true,
		Player = true,
		Model = "models/body/characters/makehuman_dressed.lua",
		WalkSpeed = 80,
		RunSpeed = 210,
		Sounds = voices.citizen,
	},
	mannequin_female = {
		Biped = true,
		Player = true,
		Model = "models/body/characters/makehuman_female_dressed.lua",
		WalkSpeed = 80,
		RunSpeed = 210,
		Sounds = voices.citizen_female,
	},
	mannequin_strong = {
		Biped = true,
		Player = true,
		Model = "models/body/characters/makehuman_strong.lua",
		WalkSpeed = 80,
		RunSpeed = 210,
		Sounds = voices.citizen,
	},
	mannequin_heavy = {
		Biped = true,
		Player = true,
		Model = "models/body/characters/makehuman_heavy.lua",
		WalkSpeed = 80,
		RunSpeed = 210,
		Sounds = voices.citizen,
	},
	mannequin_thin = {
		Biped = true,
		Player = true,
		Model = "models/body/characters/makehuman_thin.lua",
		WalkSpeed = 80,
		RunSpeed = 210,
		Sounds = voices.citizen,
	},
	barney = {
		Biped = true,
		Player = true,
		Model = "models/player/barney.mdl",
		WalkSpeed = 80,
		RunSpeed = 210,
		Health = 200,
		Dialog = "barney",
		Sounds = voices.barney,
	},
	combine_soldier = {
		Biped = true,
		Player = true,
		Model = "models/player/combine_soldier.mdl",
		WalkSpeed = 78,
		RunSpeed = 215,
		Sounds = voices.combine_soldier,
	},
	eye = {
		Biped = true,
		Outfit = outfit.DefaultName,
		Ragdoll = "eye",
		WalkSpeed = 80,
		RunSpeed = 210,
	},
	zombie = {
		Legs = true,
		Model = "models/zombie/classic.mdl",
		Idle = "Idle01",
		Walk = "walk",
		Run = "walk",
		WalkSpeed = 45,
		RunSpeed = 45,
		Moveset = true,
		Attacks = {
			{Move = "frenzy", Range = 1.4, Interval = 9},
			{Move = "claw", Range = 1.4, Interval = 2.4},
			{Move = "claw_b", Range = 1.4, Interval = 2.6},
			{Move = "claw_c", Range = 1.4, Interval = 3},
			{Move = "claw_d", Range = 1.4, Interval = 2.8},
			{Move = "swat_left", Range = 1.3, Interval = 2},
			{Move = "swat_right", Range = 1.3, Interval = 2.2},
			{Move = "kick", Range = 1.2, Interval = 3.5},
		},
		Dialog = "zombie",
		FaceBone = "ValveBiped.HC_Head_Bone",
		Sounds = voices.zombie,
	},
	vortigaunt = {
		Model = "models/vortigaunt.mdl",
		Idle = "Idle01",
		Walk = "Walk_all",
		Run = "Run_all",
		WalkSpeed = 44,
		RunSpeed = 140,
		Radius = 20,
		Height = 84,
		Moveset = true,
		Attacks = {{Move = "zap", Range = 12, Interval = 2.5}},
		Sounds = voices.vortigaunt,
	},
	antlion = {
		LegRig = rigs.antlion,
		Model = "models/antlion.mdl",
		Idle = "Idle",
		Walk = "walk_all",
		Run = "run_all",
		WalkSpeed = 195,
		RunSpeed = 355,
		Radius = 28,
		Height = 56,
		TurnSpeed = 12,
		Moveset = true,
		Attacks = {{Move = "claw", Range = 1.8, Interval = 1.2}},
		Sounds = voices.antlion,
	},
	headcrab = {
		LegRig = rigs.headcrab,
		Model = "models/headcrab.mdl",
		Idle = "Idle01",
		Walk = "Run1",
		Run = "Run1",
		WalkSpeed = 188,
		RunSpeed = 188,
		Radius = 6,
		Height = 14,
		TurnSpeed = 14,
		StepHeight = 8,
		Moveset = true,
		Attacks = {{Move = "claw", Range = 0.9, Interval = 1.2}},
		Sounds = voices.headcrab,
	},
	citizen_female = {
		Biped = true,
		Player = true,
		Model = "models/player/group01/female_01.mdl",
		WalkSpeed = 80,
		RunSpeed = 210,
		Sounds = voices.citizen_female,
	},
	rebel = {
		Biped = true,
		Player = true,
		Model = "models/player/group03/male_01.mdl",
		WalkSpeed = 80,
		RunSpeed = 210,
		Sounds = voices.rebel,
	},
	alyx = {
		Biped = true,
		Player = true,
		Model = "models/player/alyx.mdl",
		Wrinkles = 0.45,
		WalkSpeed = 80,
		RunSpeed = 210,
		Health = 300,
		Sounds = voices.alyx,
	},
	combine_elite = {
		Biped = true,
		Player = true,
		Model = "models/player/combine_super_soldier.mdl",
		WalkSpeed = 78,
		RunSpeed = 215,
		Health = 80,
		Sounds = voices.combine_elite,
	},
	breen = {
		Dummy = true,
		FearCap = 0,
		RefillDelay = 0.25,
		Speaker = "Dr. Breen",
		Taunts = taunts.breen,
		Hair = {
			Model = "models/hair/breen/swept_back.lua",
			Bone = "ValveBiped.Bip01_Head1",
			Rotation = Quat(-0.455, -0.455, 0.5413, 0.5413),
		},
		Eyelashes = "short",
		Eyebrows = "breen",
		Beard = "breen",
		-- his own suit and hands are one mesh
		Clothes = {Model = "models/body/clothes/tweed_suit.lua", Replaces = "players_sheet"},
		Biped = true,
		Player = true,
		Model = "models/player/breen.mdl",
		WalkSpeed = 80,
		RunSpeed = 210,
		Health = 300,
	},
	zombie_fast = {
		Legs = true,
		Model = "models/zombie/fast.mdl",
		Idle = "idle",
		Walk = "walk_all",
		Run = "Run",
		WalkSpeed = 55,
		RunSpeed = 218,
		Moveset = true,
		Attacks = {{Move = "claw", Range = 1.3, Interval = 1.0}},
		Sounds = voices.zombie_fast,
	},
	zombie_poison = {
		Legs = true,
		Model = "models/zombie/poison.mdl",
		Idle = "Idle01",
		Walk = "Walk",
		Run = "Run",
		WalkSpeed = 56,
		RunSpeed = 154,
		Health = 120,
		Moveset = true,
		Attacks = {{Move = "claw", Range = 1.5, Interval = 2.0}},
		Sounds = voices.zombie_poison,
	},
	monk = {
		Biped = true,
		Player = true,
		Model = "models/player/monk.mdl",
		WalkSpeed = 80,
		RunSpeed = 209,
		Sounds = voices.monk,
	},
	kleiner = {
		Biped = true,
		Player = true,
		Model = "models/player/kleiner.mdl",
		WalkSpeed = 80,
		RunSpeed = 209,
		Health = 80,
		Sounds = voices.kleiner,
	},
	eli = {
		Biped = true,
		Player = true,
		Model = "models/player/eli.mdl",
		WalkSpeed = 40,
		RunSpeed = 209,
		Health = 80,
		Sounds = voices.eli,
	},
	odessa = {
		Biped = true,
		Player = true,
		Model = "models/player/odessa.mdl",
		WalkSpeed = 80,
		RunSpeed = 209,
		Health = 150,
		Sounds = voices.odessa,
	},
	mossman = {
		Biped = true,
		Player = true,
		Model = "models/player/mossman.mdl",
		Wrinkles = 0.75,
		Hair = {
			Model = "models/hair/mossman/hair_bun.lua",
			Bone = "ValveBiped.Bip01_Head1",
			Rotation = Quat(-0.455, -0.455, 0.5413, 0.5413),
		},
		Eyelashes = "natural",
		Eyebrows = "mossman",
		Clothes = {Model = "models/body/clothes/sweater_jeans.lua", Replaces = "players_sheet"},
		WalkSpeed = 79,
		RunSpeed = 209,
		Sounds = voices.mossman,
	},
	gman = {
		Dummy = true,
		FearCap = 0,
		AngerCap = 0,
		Biped = true,
		Player = true,
		Model = "models/player/gman_high.mdl",
		WalkSpeed = 52,
		RunSpeed = 52,
		Health = 1000,
	},
	metrocop = {
		Biped = true,
		Player = true,
		Model = "models/player/police.mdl",
		WalkSpeed = 57,
		RunSpeed = 184,
		Health = 60,
		Sounds = voices.metrocop,
	},
	combine_guard = {
		Biped = true,
		Player = true,
		Model = "models/player/combine_soldier_prisonguard.mdl",
		WalkSpeed = 77,
		RunSpeed = 214,
		Health = 70,
		Sounds = voices.combine_guard,
	},
	zombie_soldier = {
		Legs = true,
		Model = "models/zombie/zombie_soldier.mdl",
		Idle = "Idle01",
		Walk = "walk_All",
		Run = "Run_All",
		WalkSpeed = 35,
		RunSpeed = 193,
		Health = 80,
		Moveset = true,
		Attacks = {{Move = "claw", Range = 1.4, Interval = 1.6}},
		Sounds = voices.zombie_soldier,
	},
	zombie_torso = {
		Model = "models/zombie/classic_torso.mdl",
		Idle = "Idle01",
		Walk = "crawl",
		Run = "crawl",
		WalkSpeed = 31,
		RunSpeed = 31,
		Radius = 14,
		Height = 28,
		StepHeight = 8,
		Health = 25,
		Moveset = true,
		Attacks = {{Move = "claw", Range = 1.1, Interval = 1.8}},
		Sounds = voices.zombie_torso,
	},
	headcrab_black = {
		LegRig = rigs.headcrab_black,
		Model = "models/headcrabblack.mdl",
		Idle = "Idle01",
		Walk = "walk_All",
		Run = "Scurry",
		WalkSpeed = 25,
		RunSpeed = 111,
		Radius = 6,
		Height = 14,
		TurnSpeed = 14,
		StepHeight = 8,
		Health = 40,
		Moveset = true,
		Attacks = {{Move = "claw", Range = 0.9, Interval = 1.2}},
		Sounds = voices.headcrab_black,
	},
	antlion_worker = {
		LegRig = rigs.antlion,
		Model = "models/antlion_worker.mdl",
		Idle = "Idle",
		Walk = "walk_all",
		Run = "run_all",
		WalkSpeed = 195,
		RunSpeed = 354,
		Radius = 28,
		Height = 56,
		TurnSpeed = 12,
		Health = 40,
		Moveset = true,
		Attacks = {{Move = "claw", Range = 1.8, Interval = 1.2}},
		Sounds = voices.antlion_worker,
	},
	antlion_guard = {
		LegRig = rigs.antlion_guard,
		Model = "models/antlion_guard.mdl",
		Idle = "idle",
		Walk = "walk1",
		Run = "uprun1",
		WalkSpeed = 179,
		RunSpeed = 332,
		Radius = 40,
		Height = 80,
		TurnSpeed = 6,
		StepHeight = 24,
		Health = 400,
		Alert = "roar",
		AttackRange = 25,
		Moveset = true,
		Attacks = {
			{Move = "shove", Range = 2.6, Interval = 2},
			{Move = "charge_windup", Range = 22, MinRange = 8, Interval = 12},
		},
		Sounds = voices.antlion_guard,
	},
	hunter = {
		LegRig = rigs.hunter,
		Model = "models/hunter.mdl",
		Idle = "idle1",
		Walk = "walk_all",
		Run = "canter_all",
		WalkSpeed = 203,
		RunSpeed = 349,
		Radius = 28,
		Height = 100,
		TurnSpeed = 8,
		StepHeight = 24,
		Health = 200,
		Moveset = true,
		Attacks = {{Move = "claw", Range = 2.2, Interval = 1.5}},
		Sounds = voices.hunter,
	},
	vortigaunt_slave = {
		Model = "models/vortigaunt_slave.mdl",
		Idle = "Idle01",
		Walk = "Walk_all",
		Run = "Run_all",
		WalkSpeed = 43,
		RunSpeed = 140,
		Radius = 20,
		Height = 84,
		Health = 80,
		Moveset = true,
		Attacks = {{Move = "zap", Range = 12, Interval = 2.5}},
		Sounds = voices.vortigaunt_slave,
	},
	lamarr = {
		LegRig = rigs.lamarr,
		Model = "models/lamarr.mdl",
		Idle = "Idle01",
		Walk = "Run1",
		Run = "Run1",
		WalkSpeed = 50,
		RunSpeed = 50,
		Radius = 6,
		Height = 14,
		TurnSpeed = 14,
		StepHeight = 8,
		Health = 20,
		Sounds = voices.lamarr,
	},
}

-- act out scenes of half-life 2, the next one each time they are used, and do nothing else
local function add_actor(name, idle, speaker)
	local info = table.copy(builtin[name])
	info.Dummy = true
	info.FearCap = 0
	info.Taunts = nil
	info.Speaker = speaker
	info.Scenes = cutscenes[name]
	info.SceneIdle = idle
	info.SceneDonors = {
		"models/" .. name .. "_anims",
		"models/" .. name .. "_postures",
		"models/" .. name .. "_gestures",
	}
	builtin[name .. "_cutscenes"] = info
end

add_actor("breen", "B_idle01", "Dr. Breen")
add_actor("mossman", "idle_subtle", "Dr. Mossman")

local function input(name, type, default, property)
	return {
		Name = name,
		Type = type,
		Default = default,
		Targets = {{Node = "root", Component = "ai_controller", Property = property or name}},
	}
end

function npcs.GetPrefabName(name)
	return "npc_" .. name
end

local KINEMATIC_DEFAULTS = {
	FearCap = 1,
	AngerCap = 0,
	LoyaltyCap = 0,
	HungerCap = 0,
	FearResponse = "flee",
	FoodRange = 10,
	EatRange = 0.5,
	IdleClips = {"idle01"},
	WalkClip = "walk_loop",
	MaxClipRate = 4,
	AnimSpeed = 1,
	TurnRate = 8,
	ScareDistance = 5,
	Health = 5,
	Mass = 1,
	Scale = 1,
	ScaleRandom = 0,
	AvoidWater = true,
	ObstacleAvoidance = true,
	VisibilityDistance = 100,
	Align = 0,
	Cohesion = 0,
	Separation = 1,
	AttractMin = 5,
	AttractMax = 20,
	FieldOfView = 250,
	OriginFactor = 0.1,
	KeepHeight = 1,
	AvoidLand = 10,
	RandomAccel = 0,
	HeightMin = 0,
	HeightMax = 1,
	Model = "",
}

function npcs.IsKinematic(name)
	return npcs.Definitions[name].Motor ~= nil
end

function npcs.Register(name, info)
	npcs.Definitions[name] = info

	if info.Motor then
		info.Name = name

		for key, value in pairs(KINEMATIC_DEFAULTS) do
			if info[key] == nil then info[key] = value end
		end

		return info
	end

	if info.Moveset then
		local path = "lua/npc_movesets/" .. name .. ".lua"
		movesets.Register(npcs.GetPrefabName(name), import(path), path)
	end

	local npc = {
		Kind = name,
		WalkSpeed = info.WalkSpeed * UNIT,
		RunSpeed = info.RunSpeed * UNIT,
		TurnSpeed = info.TurnSpeed,
		Radius = info.Radius and info.Radius * UNIT,
		Height = info.Height and info.Height * UNIT,
		StepHeight = info.StepHeight and info.StepHeight * UNIT,
		Moveset = info.Moveset and npcs.GetPrefabName(name) or "",
		Attacks = info.Attacks,
		Alert = info.Alert,
		AttackRange = info.AttackRange,
		FearCap = info.FearCap,
		AngerCap = info.AngerCap,
		LoyaltyCap = info.LoyaltyCap,
	}
	local entities = {
		{
			guid = "root",
			components = {
				model = info.Model and {ModelPath = info.Model} or nil,
				animator = info.Model and {} or nil,
				eyes = info.Model and
					{
						AutoBlink = true,
						AutoLook = true,
						ViewAngle = info.Player and HUMAN_VIEW_ANGLE or nil,
					} or
					nil,
				face_skin = info.Model and {Wrinkles = info.Wrinkles} or nil,
				face_hair = (
						info.Eyelashes or
						info.Eyebrows or
						info.Beard
					)
					and
					{Eyelashes = info.Eyelashes, Eyebrows = info.Eyebrows, Beard = info.Beard} or
					nil,
				hidden_meshes = info.Clothes and {Material = info.Clothes.Replaces} or nil,
				character_pose = {},
				source_pose = info.Model and
					{
						IdleSequence = info.Idle,
						WalkSequence = info.Walk,
						RunSequence = info.Run,
						Profile = info.Player and "gmod_player" or "creature",
						Mirror = info.Biped,
						OwnsArmature = info.Biped,
						LegIK = info.Legs,
						LegRig = info.LegRig,
					} or
					nil,
				procedural_pose = info.Outfit and {} or nil,
				player_avatar = info.Outfit and {Outfit = info.Outfit} or nil,
				attachment_points = info.Biped and {} or nil,
				ai_controller = npc,
				usable = (
						not info.Dummy or
						info.Scenes
					)
					and
					{Prompt = info.Scenes and "play a scene" or info.Dialog and "talk" or "follow"} or
					nil,
				weapon_holder = info.Biped and {} or nil,
				ragdoll = (
						info.Biped or
						info.Model
					)
					and
					{
						CorpseTime = 20,
						CheapCorpse = true,
						BoxRagdoll = true,
						Profile = not info.Biped and "model" or info.Ragdoll,
					} or
					nil,
				npc_sounds = info.Sounds and {Sounds = info.Sounds} or nil,
				speech = info.Speaker and {Speaker = info.Speaker} or nil,
				taunts = info.Taunts and {Lines = info.Taunts} or nil,
				choreography = info.Scenes and
					{Scenes = info.Scenes, Idle = info.SceneIdle, Donors = info.SceneDonors} or
					nil,
				surface_exposure = RENDER_3D and {} or nil,
				health = {
					Health = info.Health or 50,
					MaxHealth = info.Health or 50,
					RefillDelay = info.RefillDelay or info.Dummy and 4 or 0,
				},
			},
		},
	}

	if info.Hair then
		entities[#entities + 1] = {
			guid = "hair",
			parent = "root",
			properties = {Name = "hair"},
			components = {
				transform = {Attachment = info.Hair.Bone, Rotation = info.Hair.Rotation},
				visual = {ModelPath = info.Hair.Model},
			},
		}
	end

	if info.Clothes then
		entities[#entities + 1] = {
			guid = "clothes",
			parent = "root",
			properties = {Name = "clothes"},
			components = {
				transform = {},
				visual = {ModelPath = info.Clothes.Model},
				animator = {},
				bone_merge = {},
				hanging_skirt = {},
			},
		}
	end

	return prefab.Register(
		npcs.GetPrefabName(name),
		{
			inputs = {
				input("Wander", "boolean", not info.Dummy),
				input("WanderRadius", "number", 30),
				input("Running", "boolean", false),
				input("WalkSpeed", "number", npc.WalkSpeed),
				input("RunSpeed", "number", npc.RunSpeed),
			},
			entities = entities,
		}
	)
end

if eyes then
	local fallback = eyes.GetTargetPosition

	function eyes.GetTargetPosition(entity)
		return not entity.eyes and gaze.GetEyePosition(entity) or fallback(entity)
	end

	eyes.AddTargetSource(function(out, count)
		for _, list in ipairs{PlayerController.Instances or {}, AIController.Instances or {}} do
			for _, controller in ipairs(list) do
				local owner = controller.Owner

				if owner.health and not owner.health:IsDead() then
					count = count + 1
					out[count] = owner
				end
			end
		end

		return count
	end)
end

function npcs.SpawnKinematic(name, position, yaw, options)
	local path = npcs.Definitions[name].Prefab

	if path then
		local entity = Entity.New{
			Name = name,
			transform = {Position = position:Copy()},
			prefab = {Path = path},
			network = SERVER and {} or nil,
		}
		local ai = entity.ai_controller

		if ai and options then
			if options.FearCap then ai:SetFearCap(options.FearCap) end

			if options.AngerCap then ai:SetAngerCap(options.AngerCap) end

			if options.LoyaltyCap then ai:SetLoyaltyCap(options.LoyaltyCap) end
		end

		return entity
	end

	local settings = options and options.Settings or {}
	local definition = setmetatable(table.copy(settings), {__index = npcs.Definitions[name]})
	local scale = definition.Scale + math.random() * definition.ScaleRandom
	local model = definition.Model
	local spec = {
		Name = name,
		transform = {Position = position:Copy(), Scale = Vec3(scale, scale, scale)},
		visual = model ~= "" and {ModelPath = model} or nil,
		animator = model ~= "" and not model:lower():ends_with(".cgf") and {} or nil,
		rigid_body = {
			Shape = BoxShape.New(definition.Size * scale),
			CenterOffset = definition.Center * scale,
			MotionType = "kinematic",
			CollisionMask = 0,
			Mass = definition.Mass,
			AutomaticMass = false,
		},
		health = {Health = definition.Health, MaxHealth = definition.Health},
		npc_sounds = definition.Sounds and {Sounds = definition.Sounds} or nil,
		ai_controller = {
			Kind = name,
			Faction = definition.Faction or "wild",
			Motor = definition.Motor,
			FearCap = options and options.FearCap or definition.FearCap,
			AngerCap = options and options.AngerCap or definition.AngerCap,
			LoyaltyCap = options and options.LoyaltyCap or definition.LoyaltyCap,
			HungerCap = definition.HungerCap,
			FearResponse = definition.FearResponse,
			Settings = settings,
			WanderRadius = options and options.HomeRadius or 10,
		},
	}

	-- a definition's own components (what it looks like beyond a model)
	for component, properties in pairs(definition.Components or {}) do
		spec[component] = properties
	end

	local entity = Entity.New(spec)
	local ai = entity.ai_controller
	ai:Teleport(position, yaw)

	if options and options.Home then ai:SetHome(options.Home) end

	return entity
end

function npcs.Spawn(name, position, yaw, options)
	if npcs.IsKinematic(name) then
		return npcs.SpawnKinematic(name, position, yaw, options)
	end

	local entity = Entity.New{
		Name = name,
		transform = {Position = position:Copy()},
		prefab = {Path = npcs.GetPrefabName(name)},
		network = SERVER and {} or nil,
	}

	if entity.ai_controller:HasAuthority() then
		if options and options.Scale then
			entity.transform:SetScale(Vec3(options.Scale, options.Scale, options.Scale))
			entity.character_movement:SetScale(options.Scale)
		end

		entity.ai_controller:Teleport(position, yaw)

		if options then
			local ai = entity.ai_controller

			if options.Faction then ai:SetFaction(options.Faction) end

			if options.FearCap then ai:SetFearCap(options.FearCap) end

			if options.AngerCap then ai:SetAngerCap(options.AngerCap) end

			if options.LoyaltyCap then ai:SetLoyaltyCap(options.LoyaltyCap) end

			if options.Weapon and entity.weapon_holder then
				entity.weapon_holder:Give(options.Weapon, options.Roll)
			end

			if options.Reaction then
				entity.character_pose:SetForcedReaction(options.Reaction)
			end

			if options.Health then
				entity.health:SetMaxHealth(options.Health)
				entity.health:SetHealth(options.Health)
			end

			if options.God then entity.health:SetUnkillable(true) end
		end
	end

	return entity
end

function npcs.FindKinematicSpot(name, around, radius, settings)
	local definition = setmetatable(table.copy(settings or {}), {__index = npcs.Definitions[name]})
	local x, y, z = npc_motor.Get(definition.Motor).Place(definition, around, radius)
	return x and Vec3(x, y, z)
end

function npcs.SpawnNear(name, around, radius)
	if npcs.IsKinematic(name) then
		for _ = 1, 30 do
			local position = npcs.FindKinematicSpot(name, around, radius)

			if position then
				return npcs.Spawn(name, position, math.randomf(-math.pi, math.pi), {Home = around})
			end
		end

		error("no place for a " .. name .. " near that position")
	end

	local position = assert(
		GridNav.Get(0.3, 1.4, 0.35, 1.2):GetRandomPoint(around, radius, 30),
		"no ground to spawn on near that position"
	)
	return npcs.Spawn(name, position + Vec3(0, 0.05, 0), math.randomf(-math.pi, math.pi))
end

function npcs.GetByModel(model_path)
	model_path = model_path:lower()

	for name, info in pairs(npcs.Definitions) do
		if info.Model and info.Model:lower() == model_path then return name, info end
	end
end

-- a kind is spawnable on its own unless it is Hidden: something else (an item, a prefab) makes npcs of it
function npcs.IsSpawnable(name)
	local definition = npcs.Definitions[name]
	return definition ~= nil and not definition.Hidden
end

function npcs.GetNames()
	local names = {}

	for name in pairs(npcs.Definitions) do
		if npcs.IsSpawnable(name) then names[#names + 1] = name end
	end

	table.sort(names)
	return names
end

commands.Add("npc_spawn=string,number|nil", function(name, count)
	assert(
		npcs.IsSpawnable(name),
		"unknown npc " .. name .. ", they are " .. table.concat(npcs.GetNames(), ", ")
	)

	for _ = 1, count or 1 do
		npcs.SpawnNear(name, render3d and render3d.GetCamera():GetPosition(), 30)
	end
end)

for name, info in pairs(builtin) do
	npcs.Register(name, info).builtin = true
end

return npcs
