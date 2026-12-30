local hl2 = import("lua/hl2.lua")
local hl2_melee = import("lua/hl2_melee.lua")
local melee = import("lua/weapons/melee.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
hl2.HeldModel("hl2_stunstick", "models/weapons/w_stunbaton.mdl")
return {
	Values = {
		Tertiary = true,
		WorldSize = Vec3(0.09, 0.42, 0.16),
		WorldCenter = Vec3(-0.02, 0.12, -0.04),
		Stance = "melee",
		Weight = 2,
		Carry = "club",
		Slot = 1.2,
		Category = "hl2",
		DisplayName = "Stunstick",
		FireRate = 0.05,
		Automatic = true,
		HoldOffset = Vec3(0.1, -0.05, 0),
		Replacement = "hl2_stunstick",
		-- the arcs along it, the thunder of its hits and the shock they leave
		Attributes = {"lightning"},
	},
	Nodes = hl2_melee.Nodes{
		Size = Vec3(0.05, 0.42, 0.05),
		Center = Vec3(-0.02, 0.12, -0.04),
		Material = {Color = Color(0.12, 0.12, 0.13, 1), Roughness = 0.4, Metallic = 0.6},
		Base = 0.14,
		Tip = Vec3(-0.047, 0.33, -0.094),
	},
	Source = melee.Source,
	ScriptValues = {
		Moveset = "hl2_stunstick",
		Damage = 17,
		Range = 1.45,
		SwingPitch = 1.3,
		Guard = 0.4,
		Parry = 0.28,
		TrailColor = Color(0.7, 0.78, 1, 1),
		TrailEndColor = Color(0.35, 0.4, 1, 1),
		EdgeCount = 0,
		SwingSounds = {
			"weapons/stunstick/stunstick_swing1.wav",
			"weapons/stunstick/stunstick_swing2.wav",
		},
		HitSounds = {
			"weapons/stunstick/stunstick_impact1.wav",
			"weapons/stunstick/stunstick_impact2.wav",
		},
		FleshSounds = {
			"weapons/stunstick/stunstick_fleshhit1.wav",
			"weapons/stunstick/stunstick_fleshhit2.wav",
		},
	},
}
