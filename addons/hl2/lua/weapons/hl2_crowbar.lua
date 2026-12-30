local hl2 = import("lua/hl2.lua")
local hl2_melee = import("lua/hl2_melee.lua")
local melee = import("lua/weapons/melee.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
hl2.HeldModel("hl2_crowbar", "models/weapons/w_crowbar.mdl")
return {
	Values = {
		Tertiary = true,
		WorldSize = Vec3(0.17, 0.66, 0.19),
		WorldCenter = Vec3(0, 0.16, -0.05),
		Stance = "melee",
		Weight = 3,
		Carry = "club",
		Slot = 1,
		Category = "hl2",
		DisplayName = "Crowbar",
		FireRate = 0.05,
		Automatic = true,
		HoldOffset = Vec3(0.1, -0.05, 0),
		Replacement = "hl2_crowbar",
	},
	Nodes = hl2_melee.Nodes{
		Size = Vec3(0.03, 0.66, 0.06),
		Center = Vec3(0, 0.16, -0.05),
		Material = {Color = Color(0.55, 0.12, 0.08, 1), Roughness = 0.45, Metallic = 0.8},
		Base = 0.12,
		Tip = Vec3(-0.01, 0.46, -0.1),
	},
	Source = melee.Source,
	ScriptValues = {
		Moveset = "hl2_crowbar",
		Damage = 22,
		Range = 1.5,
		SwingPitch = 1.1,
		Guard = 0.5,
		Parry = 0.24,
		TrailColor = Color(1, 0.3, 0.12, 1),
		TrailEndColor = Color(0.6, 0.04, 0.02, 1),
		EdgeCount = 1,
		SwingSounds = {"weapons/iceaxe/iceaxe_swing1.wav"},
		HitSounds = {"weapons/crowbar/crowbar_impact1.wav", "weapons/crowbar/crowbar_impact2.wav"},
		FleshSounds = {
			"physics/flesh/flesh_impact_bullet1.wav",
			"physics/flesh/flesh_impact_bullet2.wav",
			"physics/flesh/flesh_impact_bullet3.wav",
			"physics/flesh/flesh_impact_bullet4.wav",
			"physics/flesh/flesh_impact_bullet5.wav",
		},
	},
}
