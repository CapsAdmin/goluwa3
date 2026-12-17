local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "bomb",
	Kind = "fish",
	Model = "models/combine_helicopter/helicopter_bomb01.mdl",
	HideModel = true,
	Rareness = 0.7,
	Description = "A fish that explodes when\ndamaged. It might be useful\nfor dynamite fishing.",
	Components = {fishing_fish = {Forward = Vec3()}, fishing_bomb = {}},
	-- a cart bomb with a heavy's jaw, red eyes and a propeller at the back
	Nodes = {
		{
			guid = "big_jaw",
			parent = "root",
			properties = {Name = "big_jaw"},
			components = {
				transform = {Rotation = QuatDeg3(0, 90, 0)},
			},
		},
		{
			guid = "big_jaw_model",
			parent = "big_jaw",
			properties = {Name = "big_jaw_model"},
			components = {
				transform = {},
				visual = {
					ClipPlanes = {{0, -1, 0, -0.0324}},
					ModelPath = "models/player/items/heavy/big_jaw.mdl",
				},
			},
		},
		{
			guid = "trn_heavy_knight",
			parent = "big_jaw",
			properties = {Name = "trn_heavy_knight"},
			components = {
				transform = {Position = Vec3(-0.0034, 0.032, -0.0293), Rotation = QuatDeg3(11.97, 0, 0)},
			},
		},
		{
			guid = "trn_heavy_knight_model",
			parent = "trn_heavy_knight",
			properties = {Name = "trn_heavy_knight_model"},
			components = {
				transform = {Scale = Vec3(0.4, 0.7, 0.7)},
				visual = {ModelPath = "models/player/items/heavy/trn_heavy_knight.mdl"},
			},
		},
		{
			guid = "hoverball",
			parent = "trn_heavy_knight",
			properties = {Name = "hoverball"},
			components = {
				transform = {Position = Vec3(0, 0, -0.0217), Rotation = QuatDeg3(74.97, 0, 0)},
			},
		},
		{
			guid = "hoverball_model",
			parent = "hoverball",
			properties = {Name = "hoverball_model"},
			components = {
				transform = {Scale = Vec3(0.5625, 0.5625, 0.625)},
				visual = {
					MaterialOverridePath = "materials/models/combine_advisor/mask.vmt",
					ModelPath = "models/dav0r/hoverball.mdl",
				},
			},
		},
		{
			guid = "hoverball_1",
			parent = "hoverball",
			properties = {Name = "hoverball_1"},
			components = {
				transform = {Position = Vec3(0.0226, -0.0359, -0.0342)},
			},
		},
		{
			guid = "hoverball_1_model",
			parent = "hoverball_1",
			properties = {Name = "hoverball_1_model"},
			components = {
				transform = {Scale = Vec3(0.15, 0.15, 0.15)},
				visual = {
					MaterialOverridePath = "materials/models/ihvtest/eyeball_l.vmt",
					ModelPath = "models/dav0r/hoverball.mdl",
					Tint = {1, 0, 0, 1},
				},
			},
		},
		{
			guid = "hoverball_2",
			parent = "hoverball",
			properties = {Name = "hoverball_2"},
			components = {
				transform = {Position = Vec3(-0.0239, -0.0359, -0.0342)},
			},
		},
		{
			guid = "hoverball_2_model",
			parent = "hoverball_2",
			properties = {Name = "hoverball_2_model"},
			components = {
				transform = {Scale = Vec3(0.15, 0.15, 0.15)},
				visual = {
					MaterialOverridePath = "materials/models/ihvtest/eyeball_l.vmt",
					ModelPath = "models/dav0r/hoverball.mdl",
					Tint = {1, 0, 0, 1},
				},
			},
		},
		{
			guid = "vent001",
			parent = "big_jaw",
			properties = {Name = "vent001"},
			components = {
				transform = {Position = Vec3(0, -0.0034, -0.0367)},
			},
		},
		{
			guid = "vent001_model",
			parent = "vent001",
			properties = {Name = "vent001_model"},
			components = {
				transform = {Scale = Vec3(0.105, 0.105, 0.075)},
				visual = {ModelPath = "models/props_farm/vent001.mdl"},
			},
		},
		{
			guid = "cart_bomb_separate",
			parent = "big_jaw",
			properties = {Name = "cart_bomb_separate"},
			components = {
				transform = {Position = Vec3(0, 0, 0.135), Rotation = QuatDeg3(0, 180, -180)},
			},
		},
		{
			guid = "cart_bomb_separate_model",
			parent = "cart_bomb_separate",
			properties = {Name = "cart_bomb_separate_model"},
			components = {
				transform = {Scale = Vec3(0.135, 0.15, 0.24)},
				visual = {
					ClipPlanes = {{0, 0, -0.24, -0.1831}},
					ModelPath = "models/props_trainyard/cart_bomb_separate.mdl",
				},
			},
		},
		{
			guid = "propeller1",
			parent = "big_jaw",
			properties = {Name = "propeller1"},
			components = {
				transform = {Position = Vec3(0, 0, 0.2304), Rotation = QuatDeg3(0, 180, 0)},
			},
		},
		{
			guid = "propeller1_offset",
			parent = "propeller1",
			properties = {Name = "propeller1_offset"},
			components = {
				transform = {Rotation = QuatDeg3(0, 0, -173.5)},
			},
		},
		{
			guid = "propeller1_model",
			parent = "propeller1_offset",
			properties = {Name = "propeller1_model"},
			components = {
				transform = {Scale = Vec3(0.2, 0.2, 0.56)},
				visual = {ModelPath = "models/xqm/propeller1.mdl"},
			},
		},
	},
	Catch = {
		Bait = {
			"models/combine_helicopter/bomb_debris_1.mdl",
			"models/combine_helicopter/bomb_debris_2.mdl",
			"models/combine_helicopter/bomb_debris_3.mdl",
		},
		MinDepth = fishing.Units(50),
		MaxDepth = fishing.Units(1250),
		Level = 9,
		Experience = 125,
		Value = 100,
		Yank = 0,
		Rareness = 2000,
	},
}
