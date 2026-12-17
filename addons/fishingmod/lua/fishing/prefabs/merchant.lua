local Vec3 = import("goluwa/structs/vec3.lua")
local prefab = import("goluwa/entities/prefab.lua")
-- the fishing merchant: a monk sitting among his wagons, trailers and hooks
	prefab.Register(
		"fishing_merchant",
		{
			info = {
				Label = "merchant",
				Description = "The fishing merchant and his stall.",
				Category = "fishing",
				Spawnable = true,
			},
			entities = {
				{guid = "root", components = {transform = {}, fishing_merchant = {}}},
				{
					guid = "monk",
					parent = "root",
					properties = {Name = "monk"},
					components = {
						transform = {Position = Vec3(0, 0.0873, -0.0897)},
					},
				},
				{
					guid = "monk_model",
					parent = "monk",
					properties = {Name = "monk_model"},
					components = {
						transform = {},
						animator = {Playing = true, Sequence = "silo_sit"},
						visual = {ModelPath = "models/monk.mdl"},
					},
				},
				{
					guid = "tree_poplar_2",
					parent = "monk",
					properties = {Name = "tree_poplar_2"},
					components = {
						transform = {Position = Vec3(0.0762, 0.0095, -0.0953)},
					},
				},
				{
					guid = "tree_poplar_2_model",
					parent = "tree_poplar_2",
					properties = {Name = "tree_poplar_2_model"},
					components = {
						transform = {Scale = Vec3(0.01, 0.006, 0.01)},
						visual = {ModelPath = "models/props_foliage/tree_poplar_01.mdl", Skin = 1},
					},
				},
				{
					guid = "tree_poplar",
					parent = "monk",
					properties = {Name = "tree_poplar"},
					components = {
						transform = {Position = Vec3(0.081, -0.0152, -0.0922), Rotation = QuatDeg3(0, -90, 180)},
					},
				},
				{
					guid = "tree_poplar_model",
					parent = "tree_poplar",
					properties = {Name = "tree_poplar_model"},
					components = {
						transform = {Scale = Vec3(0.01, 0.006, 0.01)},
						visual = {ModelPath = "models/props_foliage/tree_poplar_01.mdl", Skin = 1},
					},
				},
				{
					guid = "lampshadea",
					parent = "monk",
					properties = {Name = "lampshadea"},
					components = {
						transform = {Position = Vec3(-0.0264, 0, -0.1704), Rotation = QuatDeg3(90, 31.93, 0)},
					},
				},
				{
					guid = "lampshadea_model",
					parent = "lampshadea",
					properties = {Name = "lampshadea_model"},
					components = {
						transform = {Scale = Vec3(0.86, 0.86, 0.86)},
						visual = {
							MaterialOverridePath = "materials/models/props/de_inferno/woodfloor008a.vmt",
							ModelPath = "models/props_c17/lampshade001a.mdl",
						},
					},
				},
				{
					guid = "fountain",
					parent = "lampshadea",
					properties = {Name = "fountain"},
					components = {
						transform = {Position = Vec3(0, 0.1143, 0), Rotation = QuatDeg3(0, 0, -180)},
					},
				},
				{
					guid = "fountain_model",
					parent = "fountain",
					properties = {Name = "fountain_model"},
					components = {
						transform = {Scale = Vec3(0.15, 0.15, 0.15)},
						visual = {
							MaterialOverridePath = "materials/models/props/de_inferno/woodfloor008a.vmt",
							ModelPath = "models/props_c17/fountain_01.mdl",
						},
					},
				},
				{
					guid = "meathooka_1",
					parent = "monk",
					properties = {Name = "meathooka_1"},
					components = {
						transform = {Position = Vec3(0.0953, -0.0191, -0.0381), Rotation = QuatDeg3(0, 90, 0)},
					},
				},
				{
					guid = "meathooka_1_model",
					parent = "meathooka_1",
					properties = {Name = "meathooka_1_model"},
					components = {
						transform = {Scale = Vec3(0.25, 0.25, 0.25)},
						visual = {
							ClipPlanes = {{0, 0.25, 0, 0.0191}},
							ModelPath = "models/props_junk/meathook001a.mdl",
						},
					},
				},
				{
					guid = "tree_poplar_7",
					parent = "monk",
					properties = {Name = "tree_poplar_7"},
					components = {
						transform = {Position = Vec3(0.0762, -0.0152, -0.093), Rotation = QuatDeg3(0, 180, 180)},
					},
				},
				{
					guid = "tree_poplar_7_model",
					parent = "tree_poplar_7",
					properties = {Name = "tree_poplar_7_model"},
					components = {
						transform = {Scale = Vec3(0.01, 0.006, 0.01)},
						visual = {ModelPath = "models/props_foliage/tree_poplar_01.mdl", Skin = 1},
					},
				},
				{
					guid = "tree_poplar_4",
					parent = "monk",
					properties = {Name = "tree_poplar_4"},
					components = {
						transform = {Position = Vec3(0.0762, 0.0152, -0.0953), Rotation = QuatDeg3(0, 90, 0)},
					},
				},
				{
					guid = "tree_poplar_4_model",
					parent = "tree_poplar_4",
					properties = {Name = "tree_poplar_4_model"},
					components = {
						transform = {Scale = Vec3(0.01, 0.006, 0.01)},
						visual = {ModelPath = "models/props_foliage/tree_poplar_01.mdl", Skin = 1},
					},
				},
				{
					guid = "meathooka",
					parent = "monk",
					properties = {Name = "meathooka"},
					components = {
						transform = {Position = Vec3(0.0953, 0.0191, -0.0381), Rotation = QuatDeg3(0, 90, 0)},
					},
				},
				{
					guid = "meathooka_model",
					parent = "meathooka",
					properties = {Name = "meathooka_model"},
					components = {
						transform = {Scale = Vec3(0.25, 0.25, 0.25)},
						visual = {
							ClipPlanes = {{0, -0.25, 0, 0.0191}},
							ModelPath = "models/props_junk/meathook001a.mdl",
						},
					},
				},
				{
					guid = "hoverball",
					parent = "monk",
					properties = {Name = "hoverball"},
					components = {
						transform = {Position = Vec3(0, 0, 0.0686)},
					},
				},
				{
					guid = "wagona_phy",
					parent = "root",
					properties = {Name = "wagona_phy"},
					components = {
						transform = {Position = Vec3(0, 0.4301, 0.5087)},
					},
				},
				{
					guid = "wagona_phy_model",
					parent = "wagona_phy",
					properties = {Name = "wagona_phy_model"},
					components = {
						transform = {},
						visual = {
							ClipPlanes = {{0, 1, 0, -0.0622}},
							ModelPath = "models/props_vehicles/wagon001a_phy.mdl",
						},
					},
				},
				{
					guid = "trailera_1",
					parent = "wagona_phy",
					properties = {Name = "trailera_1"},
					components = {
						transform = {Position = Vec3(0, 0.4572, 0.4572), Rotation = QuatDeg3(0, 180, 0)},
					},
				},
				{
					guid = "trailera_1_model",
					parent = "trailera_1",
					properties = {Name = "trailera_1_model"},
					components = {
						transform = {Scale = Vec3(0.625, 0.625, 0.625)},
						visual = {
							ClipPlanes = {{0, 0, -0.625, 1.0858}, {0, 0.625, 0, -0.3819}},
							ModelPath = "models/props_vehicles/trailer001a.mdl",
						},
					},
				},
				{
					guid = "wagona_phy_13",
					parent = "wagona_phy",
					properties = {Name = "wagona_phy_13"},
					components = {
						transform = {Position = Vec3(0, -0.0005, 1.1723)},
					},
				},
				{
					guid = "wagona_phy_13_model",
					parent = "wagona_phy_13",
					properties = {Name = "wagona_phy_13_model"},
					components = {
						transform = {},
						visual = {
							ClipPlanes = {{0, 1, 0, -0.0622}},
							ModelPath = "models/props_vehicles/wagon001a_phy.mdl",
						},
					},
				},
				{
					guid = "trailera",
					parent = "wagona_phy",
					properties = {Name = "trailera"},
					components = {
						transform = {Position = Vec3(0, 0.457, 2.1758), Rotation = QuatDeg3(0, 180, 0)},
					},
				},
				{
					guid = "trailera_model",
					parent = "trailera",
					properties = {Name = "trailera_model"},
					components = {
						transform = {Scale = Vec3(0.625, 0.625, 0.625)},
						visual = {
							ClipPlanes = {{0, 0, 0.625, 0.6287}, {0, 0.625, 0, -0.3819}},
							ModelPath = "models/props_vehicles/trailer001a.mdl",
						},
					},
				},
				{
					guid = "advisor",
					parent = "wagona_phy",
					properties = {Name = "advisor"},
					components = {
						transform = {Position = Vec3(0, 1.6764, 0.9144)},
					},
				},
				{
					guid = "advisor_model",
					parent = "advisor",
					properties = {Name = "advisor_model"},
					components = {
						transform = {Scale = Vec3(0, 0, 0)},
						animator = {Playing = true, Sequence = "Idle01", Speed = 0.04},
						visual = {ModelPath = "models/advisor.mdl"},
					},
				},
			},
		}
	).builtin = true
return "fishing_merchant"
