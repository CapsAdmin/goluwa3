local Vec3 = import("goluwa/structs/vec3.lua")
local prefab = import("goluwa/entities/prefab.lua")

local function node(guid, position, rotation, scale, visual, extra)
	local components = {
		transform = {Position = position, Rotation = rotation, Scale = scale},
		visual = visual,
	}

	for name, values in pairs(extra or {}) do
		components[name] = values
	end

	return {
		guid = guid,
		parent = "root",
		properties = {Name = guid},
		components = components,
	}
end

local PLATE = "models/hunter/plates/plate2x2.mdl"
local TARP = "materials/models/debug/debugwhite.vmt"
-- the fishing merchant sits on a crate on the ground facing -z, his bait laid out on a blue tarp in front of him
	-- (fishing_merchant lays out the wares) and a red tarp beside it where catches are set down to sell
	prefab.Register(
		"fishing_merchant",
		{
			info = {
				Label = "merchant",
				Description = "The fishing merchant: buys catches set on his red tarp, sells bait off his blue one and upgrades rods.",
				Category = "fishing",
				Spawnable = true,
			},
			entities = {
				{guid = "root", components = {transform = {}, fishing_merchant = {}}},
				node(
					"stool",
					Vec3(0, 0.15, 0.1),
					QuatDeg3(0, 0, 0),
					Vec3(0.85, 1.05, 0.85),
					{ModelPath = "models/props_junk/plasticcrate01a.mdl"}
				),
				node(
					"monk",
					Vec3(0, 0, 0),
					nil,
					nil,
					{ModelPath = "models/monk.mdl"},
					{
						animator = {Playing = true, Sequence = "silo_sit"},
						usable = {Prompt = "rod upgrades"},
						fishing_merchant_talk = {},
					}
				),
				node(
					"wares_tarp",
					Vec3(-0.45, 0.004, -1),
					nil,
					Vec3(1.1, 0.1, 0.7),
					{ModelPath = PLATE, MaterialOverridePath = TARP, Tint = {0.15, 0.3, 0.85}}
				),
				node(
					"sell_tarp",
					Vec3(1.25, 0.004, -1),
					nil,
					Vec3(0.6, 0.1, 0.6),
					{ModelPath = PLATE, MaterialOverridePath = TARP, Tint = {0.85, 0.15, 0.1}}
				),
				node(
					"bucket",
					Vec3(0.6, 0.14, 0.15),
					QuatDeg3(0, 40, 0),
					nil,
					{ModelPath = "models/props_junk/metalbucket02a.mdl"}
				),
				node(
					"crates",
					Vec3(-0.7, 0.107, 0.35),
					QuatDeg3(0, 15, 0),
					Vec3(0.75, 0.75, 0.75),
					{ModelPath = "models/props_junk/plasticcrate01a.mdl"}
				),
				node(
					"crates_top",
					Vec3(-0.7, 0.32, 0.35),
					QuatDeg3(0, -10, 0),
					Vec3(0.75, 0.75, 0.75),
					{ModelPath = "models/props_junk/plasticcrate01a.mdl"}
				),
			},
		}
	).builtin = true
return "fishing_merchant"
