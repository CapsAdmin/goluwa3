local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
-- the rod, from the gravity gun model down, placed in the weapon's hand frame (forward is -z) and tilted up.
-- The line runs from the first attach point on the reel to the second at the tip
local records = {
	{
		guid = "rod_w_physics",
		parent = "model",
		properties = {Name = "rod_w_physics"},
		components = {
			transform = {Position = Vec3(0, -0.02, 0.12), Rotation = QuatDeg3(35, 0, 0)},
		},
	},
	{
		guid = "rod_w_physics_model",
		parent = "rod_w_physics",
		properties = {Name = "rod_w_physics_model"},
		components = {
			transform = {},
			visual = {ModelPath = "models/weapons/w_physics.mdl", Skin = 1},
		},
	},
	{
		guid = "rod_signpole001",
		parent = "rod_w_physics",
		properties = {Name = "rod_signpole001"},
		components = {
			transform = {Position = Vec3(0, 0, -0.381), Rotation = QuatDeg3(-90, 0, 0)},
		},
	},
	{
		guid = "rod_signpole001_model",
		parent = "rod_signpole001",
		properties = {Name = "rod_signpole001_model"},
		components = {
			transform = {},
			visual = {ModelPath = "models/props_c17/signpole001.mdl"},
		},
	},
	{
		guid = "rod_reel_tip",
		parent = "rod_signpole001",
		properties = {Name = "rod_reel_tip"},
		components = {
			transform = {Position = Vec3(0, 2.0955, 0), Rotation = QuatDeg3(0, 0, 180)},
		},
	},
	{
		guid = "rod_reel_tip_model",
		parent = "rod_reel_tip",
		properties = {Name = "rod_reel_tip_model"},
		components = {
			transform = {Scale = Vec3(0.06, 0.36, 0.06)},
			visual = {ModelPath = "models/props_combine/combine_mortar01b.mdl"},
		},
	},
	{
		guid = "rod_second_attach_point",
		parent = "rod_reel_tip",
		properties = {Name = "rod_second_attach_point"},
		components = {
			transform = {Position = Vec3(0, 0, 0.0219)},
		},
	},
	{
		guid = "rod_w_toolgun",
		parent = "rod_w_physics",
		properties = {Name = "rod_w_toolgun"},
		components = {
			transform = {Position = Vec3(0.0074, -0.0857, -0.4572), Rotation = QuatDeg3(-3, 0.03, 0)},
		},
	},
	{
		guid = "rod_w_toolgun_model",
		parent = "rod_w_toolgun",
		properties = {Name = "rod_w_toolgun_model"},
		components = {
			transform = {Scale = Vec3(2.7036, 2.253, 2.253)},
			visual = {
				ClipPlanes = {
					{0, -1.5989, -1.5873, 0.0191},
					{0, 0, 2.253, -0.5631},
					{0, 2.2007, -0.4824, 0.0529},
				},
				ModelPath = "models/weapons/w_toolgun.mdl",
			},
		},
	},
	{
		guid = "rod_first_attach_point",
		parent = "rod_w_toolgun",
		properties = {Name = "rod_first_attach_point"},
		components = {
			transform = {Position = Vec3(-0.003, 0.1418, -0.3466)},
		},
	},
	{
		guid = "rod_beam_draw",
		parent = "rod_w_toolgun",
		properties = {Name = "rod_beam_draw"},
		components = {
			transform = {Position = Vec3(0, 0.1504, -0.7291)},
		},
	},
	{
		guid = "rod_model_7",
		parent = "rod_w_toolgun",
		properties = {Name = "rod_model_7"},
		components = {
			transform = {Position = Vec3(0.0158, 0.3366, -0.2969), Rotation = QuatDeg3(62.2, 0, 0)},
		},
	},
	{
		guid = "rod_model_7_offset",
		parent = "rod_model_7",
		properties = {Name = "rod_model_7_offset"},
		components = {
			transform = {Position = Vec3(0, 0, 0.5524), Rotation = QuatDeg3(-45, 0, 0)},
		},
	},
	{
		guid = "rod_model_7_model",
		parent = "rod_model_7_offset",
		properties = {Name = "rod_model_7_model"},
		components = {
			transform = {Scale = Vec3(5, 5, 5)},
			visual = {
				ClipPlanes = {{0, 4.9989, -0.1064, 0.1252}, {0, 0.125, 4.9984, -0.8443}},
				ModelPath = "models/weapons/w_toolgun.mdl",
			},
		},
	},
	{
		guid = "rod_screen",
		parent = "rod_model_7_offset",
		properties = {Name = "rod_screen"},
		components = {
			transform = {Position = Vec3(-0.0163, 0.4017, -0.3951), Rotation = QuatDeg3(-45.34, 180, 0)},
		},
	},
	-- the ui surface the rod draws on, in place of the outfit's screen plate; its face points along its z,
	-- upright for the one holding it
	{
		guid = "screen",
		parent = "rod_screen",
		properties = {Name = "screen"},
		components = {
			transform = {Rotation = QuatDeg3(-90, 0, 180)},
		},
	},
	{
		guid = "rod_light_1",
		parent = "rod_screen",
		properties = {Name = "rod_light_1"},
		components = {
			transform = {Position = Vec3(0, 0.0762, 0)},
			light_point = {Color = Color(1, 1, 1, 1), Lumen = 20, Range = 1.905},
		},
	},
	{
		guid = "rod_reel_tip_11",
		parent = "rod_w_physics",
		properties = {Name = "rod_reel_tip_11"},
		components = {
			transform = {Position = Vec3(-0.0076, 0.0088, -0.4917), Rotation = QuatDeg3(0, 90, 90)},
		},
	},
	{
		guid = "rod_reel_tip_11_model",
		parent = "rod_reel_tip_11",
		properties = {Name = "rod_reel_tip_11_model"},
		components = {
			transform = {Scale = Vec3(1.1, 1.1, 1.1)},
			visual = {
				MaterialOverridePath = "materials/debug/env_cubemap_model.vmt",
				ModelPath = "models/dav0r/hoverball.mdl",
			},
		},
	},
}
return {
	Values = {
		DisplayName = "Fishing Rod",
		Category = "tools",
		Slot = 3,
		WorldSize = Vec3(0.12, 0.25, 2.6),
		WorldCenter = Vec3(0, 0.5, -1.1),
		WorldMass = 2,
		ScrollInput = true,
		TwoHanded = true,
		AlwaysPose = true,
		SupportGrip = Vec3(0, 0.17, -0.25),
	},
	Nodes = records,
	Components = {fishing_rod = {}},
}
