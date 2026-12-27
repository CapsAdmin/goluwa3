local Color = import("goluwa/structs/color.lua")
-- bodies made in code on the skeleton of the Source player models
local body = import("goluwa/render3d/procedural/library.lua").New("body")
import.loaded["lua/body/body.lua"] = body
import("lua/body/textures.lua")
body.AddMaterial(
	"skin",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.62, 0.4, 0.3, 1),
			RoughnessMultiplier = 0.5,
			MetallicMultiplier = 0,
			Subsurface = 1,
		},
	}
)
body.AddMaterial(
	"suit",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.09, 0.1, 0.12, 1),
			RoughnessMultiplier = 0.7,
			MetallicMultiplier = 0,
		},
	}
)

local function add_cloth(name, kind, config, material)
	material = material or {}
	material.MetallicMultiplier = 0
	body.AddMaterial(
		name,
		{
			textures = {albedo = {kind, config}, normal = {kind, config}, roughness = {kind, config}},
			material = material,
		}
	)
end

-- the fuzz of wool glows where it is seen or lit from the side. It is as bright as white cloth would be, so a dark one
-- needs little: more than this and the weave fades
local WOOL = {Sheen = 0.15, SheenRoughness = 0.6}
local TWEED = {"tweed", {color = {0.33, 0.295, 0.23}, color_dark = {0.205, 0.182, 0.14}}}
add_cloth(
	"tweed_brown",
	TWEED[1],
	TWEED[2],
	{Sheen = WOOL.Sheen, SheenRoughness = WOOL.SheenRoughness}
)
-- with seams where the mesh says so
body.AddMaterial(
	"tweed_brown_sewn",
	{
		textures = {
			albedo = TWEED,
			normal = TWEED,
			roughness = TWEED,
			albedo2 = {"seam", {}},
			normal2 = {"seam", {}},
			blend = {"seam", {}},
		},
		material = {
			MetallicMultiplier = 0,
			Sheen = WOOL.Sheen,
			SheenRoughness = WOOL.SheenRoughness,
		},
	}
)
add_cloth(
	"knit_charcoal",
	"knit",
	{color = {0.17, 0.17, 0.175}},
	{Sheen = 0.22, SheenRoughness = 0.6}
)
add_cloth(
	"knit_wool",
	"knit",
	{color = {0.98, 0.95, 0.89}, ribs = 18, stitches = 30, bump = 0.004},
	{Sheen = 0.15, SheenRoughness = 0.6}
)
add_cloth(
	"denim_grey",
	"denim",
	{color = {0.3, 0.31, 0.325}, color_dark = {0.07, 0.075, 0.082}}
)
-- a knit so fine that it looks smooth
add_cloth(
	"cotton_white",
	"knit",
	{color = {0.66, 0.65, 0.62}, ribs = 100, stitches = 90, bump = 0.0008},
	{Sheen = 0.1, SheenRoughness = 0.6}
)

-- the bodies that heads of other models are on, tinted near the edge of those
for name, head in pairs(import("lua/body/heads.lua").List) do
	body.AddMaterial(
		"skin_" .. name,
		{
			textures = {},
			material = {
				ColorMultiplier = Color(head.skin[1], head.skin[2], head.skin[3], 1),
				RoughnessMultiplier = 0.55,
				MetallicMultiplier = 0,
				Subsurface = 1,
				VertexTint = true,
			},
		}
	)
end

body.AddMaterial(
	"shoe_leather_brown",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.075, 0.024, 0.014, 1),
			RoughnessMultiplier = 0.42,
			MetallicMultiplier = 0,
		},
	}
)
body.AddMaterial(
	"shoe_leather",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.018, 0.016, 0.015, 1),
			RoughnessMultiplier = 0.38,
			MetallicMultiplier = 0,
		},
	}
)
body.AddMaterial(
	"button_horn",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.03, 0.026, 0.022, 1),
			RoughnessMultiplier = 0.3,
			MetallicMultiplier = 0,
		},
	}
)
body.AddMaterial(
	"eye",
	{
		textures = {albedo = {"eye", {}}, normal = {"eye", {}}, roughness = {"eye", {}}},
		material = {MetallicMultiplier = 0},
	}
)
import("lua/body/generators/placeholder.lua")
import("lua/body/generators/makehuman.lua")
import("lua/body/generators/outfits.lua")
body.RegisterAll()
return body
