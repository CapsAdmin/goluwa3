local Color = import("goluwa/structs/color.lua")
local skin_tones = import("lua/skin_tones.lua")
local head_skin = import("lua/body/head_skin.lua")
local families = import("goluwa/render3d/material/families.lua")
-- bodies made in code on the skeleton of the Source player models
local body = import("goluwa/render3d/procedural/library.lua").New("body", "lua/body/body.lua")
import.loaded["lua/body/body.lua"] = body
import("lua/body/textures.lua")
local textures = import("goluwa/render3d/procedural/textures.lua")
local assets = import("goluwa/assets.lua")
local IRIS_TEXTURE = "textures/body/eye_iris/albedo.lua"
textures.Register(IRIS_TEXTURE, "eye_iris", "albedo", {})
local SKIN = {
	textures = {},
	material = {
		ColorMultiplier = Color(0.62, 0.4, 0.3, 1),
		RoughnessMultiplier = 0.55,
		MetallicMultiplier = 0,
		SpecularMultiplier = 0.6,
		Subsurface = families.SKIN.Subsurface,
		SubsurfaceRadius = families.SKIN.SubsurfaceRadius,
		SubsurfaceColor = families.SKIN.SubsurfaceColor,
	},
}
body.AddMaterial("skin", SKIN)
-- of a body with a head of its own, by the sliders of its build
body.AddMaterialKind("head_skin", head_skin.NewHead, head_skin.UpdateHead)
body.AddMaterialKind("body_skin", head_skin.NewBody, head_skin.UpdateBody)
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
-- the meters that a texture of cloth is on a garment (tile)
local TILE = 0.11
-- how a cloth folds: size is how many meters its wrinkle map covers, depth how steep they are, bend how much it folds more
-- where a pose presses it together, shade how dark it is between them, and config goes to the texture kind
local WRINKLES = {
	tweed = {
		size = 0.7,
		depth = 1.2,
		bend = 1.4,
		shade = 1,
		config = {
			folds = 6,
			long = 3,
			few = 0.25,
			sharp = 0.15,
			fine = 0.1,
			bent = 0.35,
			sag = 0.4,
		},
	},
	denim = {
		size = 0.5,
		depth = 1.3,
		bend = 2.5,
		shade = 1.5,
		config = {
			folds = 6,
			long = 3.5,
			few = 0.35,
			sharp = 0.5,
			fine = 0.35,
			bent = 0.45,
			sag = 0.5,
		},
	},
	-- tight, so a pose folds it little
	tight_denim = {
		size = 0.5,
		depth = 0.8,
		bend = 0.7,
		shade = 0.8,
		config = {
			folds = 6,
			long = 3.5,
			few = 0.35,
			sharp = 0.35,
			fine = 0.2,
			bent = 0.4,
			sag = 0.5,
		},
	},
	knit = {
		size = 0.9,
		depth = 1,
		bend = 0.8,
		shade = 1,
		config = {folds = 6, long = 3, few = 0.1, sharp = 0, fine = 0, bent = 0.3, sag = 0.2},
	},
	-- thick cotton on something loose: few folds, and it is so bright that those from a pose show a lot
	coat = {
		size = 0.75,
		depth = 0.9,
		bend = 0.7,
		shade = 0.5,
		config = {folds = 6, long = 4, few = 0.4, sharp = 0.3, fine = 0.15, bent = 0.3, sag = 0.4},
	},
	-- so thick that it only bends in a few wide and round folds
	wool = {
		size = 1.5,
		depth = 0.7,
		bend = 0.35,
		shade = 0.4,
		config = {folds = 5, long = 2.5, few = 0.1, sharp = 0, fine = 0, bent = 0.3, sag = 0.1},
	},
	cotton = {
		size = 0.65,
		depth = 1,
		bend = 1.5,
		shade = 1,
		config = {folds = 6, long = 4, few = 0.4, sharp = 0.35, fine = 0.2, bent = 0.3, sag = 0.4},
	},
}

local function add_wrinkles(definition, name)
	local wrinkles = WRINKLES[name]
	definition.textures.wrinkle_slope = {"wrinkles", wrinkles.config}
	definition.textures.wrinkle_hollow = {"wrinkles", wrinkles.config}
	definition.material.WrinkleTiling = TILE / wrinkles.size
	definition.material.WrinkleDepth = wrinkles.depth
	definition.material.WrinkleBend = wrinkles.bend
	definition.material.WrinkleShade = wrinkles.shade
	return definition
end

local function add_cloth(name, kind, config, wrinkles, material)
	material = material or {}
	material.MetallicMultiplier = 0
	body.AddMaterial(
		name,
		add_wrinkles(
			{
				textures = {albedo = {kind, config}, normal = {kind, config}, roughness = {kind, config}},
				material = material,
			},
			wrinkles
		)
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
	"tweed",
	{Sheen = WOOL.Sheen, SheenRoughness = WOOL.SheenRoughness}
)
-- with seams where the mesh says so
add_cloth(
	"tweed_brown_sewn",
	TWEED[1],
	TWEED[2],
	"tweed",
	{
		Sheen = WOOL.Sheen,
		SheenRoughness = WOOL.SheenRoughness,
		SeamDepth = 0.7,
		SeamWidth = 0.1,
		SeamShade = 0.3,
	}
)
add_cloth(
	"knit_charcoal",
	"knit",
	{color = {0.17, 0.17, 0.175}},
	"knit",
	{Sheen = 0.22, SheenRoughness = 0.6}
)
add_cloth(
	"knit_wool",
	"knit",
	{color = {0.845, 0.81, 0.66}, ribs = 12, stitches = 20, bump = 0.006},
	"wool",
	{
		Sheen = 0.8,
		SheenRoughness = 0.6,
		-- light goes into it a bit, so that its shadows are soft
		Subsurface = 0.5,
		SubsurfaceColor = Color(1, 0.87, 0.69, 1),
		SeamDepth = 0.7,
		SeamWidth = 0.12,
		SeamShade = 0.3,
	}
)
add_cloth(
	"denim_grey",
	"denim",
	{color = {0.3, 0.31, 0.325}, color_dark = {0.07, 0.075, 0.082}},
	"denim"
)
-- the olive brown of the ones in half-life 2, with seams where the mesh says so
add_cloth(
	"denim_olive",
	"denim",
	{color = {0.46, 0.385, 0.25}, color_dark = {0.15, 0.115, 0.065}},
	"tight_denim",
	{SeamDepth = 0.8, SeamWidth = 0.08, SeamShade = 0.45}
)
-- a knit so fine that it looks smooth
add_cloth(
	"cotton_white",
	"knit",
	{color = {0.66, 0.65, 0.62}, ribs = 100, stitches = 90, bump = 0.0008},
	"cotton",
	{Sheen = 0.1, SheenRoughness = 0.6}
)
-- one layer, seen from both sides, with light coming through it
add_cloth(
	"scarf_red",
	"knit",
	{color = {0.42, 0.035, 0.03}, ribs = 60, stitches = 60, bump = 0.0015},
	"cotton",
	{
		Sheen = 0.25,
		SheenRoughness = 0.5,
		DoubleSided = true,
		DiffuseTransmission = 0.25,
	}
)
-- a lab coat: thick cotton that is seen from both sides, as its skirt is only one layer
add_cloth(
	"cotton_coat",
	"denim",
	{color = {0.84, 0.84, 0.835}, color_dark = {0.7, 0.7, 0.695}, bump = 0.0005},
	"coat",
	{
		Sheen = 0.1,
		SheenRoughness = 0.6,
		DoubleSided = true,
		SeamDepth = 0.7,
		SeamWidth = 0.08,
		SeamShade = 0.25,
	}
)
add_cloth(
	"cotton_light_blue",
	"denim",
	{color = {0.62, 0.7, 0.79}, color_dark = {0.52, 0.6, 0.7}, bump = 0.0005},
	"cotton",
	{
		Sheen = 0.1,
		SheenRoughness = 0.6,
		SeamDepth = 0.6,
		SeamWidth = 0.07,
		SeamShade = 0.25,
	}
)
add_cloth(
	"wool_charcoal",
	"denim",
	{
		color = {0.115, 0.108, 0.112},
		color_dark = {0.05, 0.047, 0.05},
		yarns = 80,
		bump = 0.0008,
	},
	"tweed",
	{
		Sheen = 0.08,
		SheenRoughness = 0.6,
		SeamDepth = 0.7,
		SeamWidth = 0.1,
		SeamShade = 0.3,
	}
)
-- the one kleiner wears in half-life 2
add_cloth(
	"tie_kleiner",
	"tie",
	{},
	"wool",
	{Sheen = 0.1, SheenRoughness = 0.4, DoubleSided = true}
)
local SKIN_TEXTURES = head_skin.BodyTextures
body.SkinTextures = SKIN_TEXTURES

-- the bodies that heads of other models are on, tinted near the edge of those
for name, head in pairs(import("lua/body/heads.lua").List) do
	local tone = skin_tones.Get(head.face)
	local material = {
		-- the hands on the texture are a gray of 0.5
		ColorMultiplier = Color(
			head.skin[1] * 2 * tone[1],
			head.skin[2] * 2 * tone[2],
			head.skin[3] * 2 * tone[3],
			1
		),
		RoughnessMultiplier = 0.55,
		MetallicMultiplier = 0,
		-- as on the faces
		SpecularMultiplier = 0.6,
		Subsurface = families.SKIN.Subsurface,
		SubsurfaceRadius = families.SKIN.SubsurfaceRadius,
		SubsurfaceColor = families.SKIN.SubsurfaceColor,
		VertexTint = true,
	}
	body.AddMaterial(
		"skin_" .. name,
		{
			textures = {},
			files = {
				albedo = SKIN_TEXTURES[head.body],
				normal = SKIN_TEXTURES.normal,
			},
			material = material,
		}
	)
	-- the head of makehuman on such a body has no texture, whose gray is 0.5
	local plain = table.copy(material)
	local color = material.ColorMultiplier
	plain.ColorMultiplier = Color(color.r / 2, color.g / 2, color.b / 2, 1)
	body.AddMaterial("face_" .. name, {textures = {}, material = plain})
end

local LEATHER = {"leather", {}}
body.AddMaterial(
	"shoe_leather_brown",
	{
		textures = {albedo = LEATHER, normal = LEATHER, roughness = LEATHER},
		material = {MetallicMultiplier = 0, Clearcoat = 0.35, ClearcoatRoughness = 0.38},
	}
)
local LEATHER_RED = {"leather", {color = {0.19, 0.05, 0.035}}}
body.AddMaterial(
	"shoe_leather_red",
	{
		textures = {albedo = LEATHER_RED, normal = LEATHER_RED, roughness = LEATHER_RED},
		material = {MetallicMultiplier = 0, Clearcoat = 0.5, ClearcoatRoughness = 0.3},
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
-- polished, the coat is what mirrors
body.AddMaterial(
	"shoe_leather_black",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.01, 0.0095, 0.009, 1),
			RoughnessMultiplier = 0.42,
			MetallicMultiplier = 0,
			Clearcoat = 1,
			ClearcoatRoughness = 0.15,
		},
	}
)
body.AddMaterial(
	"shoe_sole",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.013, 0.012, 0.011, 1),
			RoughnessMultiplier = 0.5,
			MetallicMultiplier = 0,
		},
	}
)
body.AddMaterial(
	"lace_black",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.008, 0.008, 0.008, 1),
			RoughnessMultiplier = 0.85,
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
	"thread_ochre",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.42, 0.24, 0.09, 1),
			RoughnessMultiplier = 0.7,
			MetallicMultiplier = 0,
		},
	}
)
body.AddMaterial(
	"thread_brown",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.045, 0.034, 0.024, 1),
			RoughnessMultiplier = 0.7,
			MetallicMultiplier = 0,
		},
	}
)
body.AddMaterial(
	"eye",
	{
		textures = {
			albedo = {"eye_white", {}},
			normal = {"eye_white", {}},
			roughness = {"eye_white", {}},
		},
		material = {MetallicMultiplier = 0},
		finish = function(material)
			if not RENDER_3D then return end

			import("goluwa/render3d/material/eye.lua").Apply(
				material,
				{
					iris = assets.GetTexture(IRIS_TEXTURE),
					sclera = material:GetAlbedoTexture(),
					iris_size = import("lua/body/makehuman.lua").IrisSize,
					opening = 0.75,
					wet_roughness = 0.05,
				}
			)
		end,
	}
)
-- see eye_edge.lua
body.AddMaterial(
	"eye_edge",
	{
		textures = {
			albedo = {"eye_edge", {}},
			normal = {"eye_edge", {}},
			roughness = {"eye_edge", {}},
		},
		material = {
			MetallicMultiplier = 0,
			Clearcoat = 1,
			ClearcoatRoughness = 0.16,
			Subsurface = families.SKIN.Subsurface,
			SubsurfaceRadius = families.SKIN.SubsurfaceRadius,
			SubsurfaceColor = families.SKIN.SubsurfaceColor,
		},
	}
)
-- the lashes, brows and beards of the heads of makehuman, which are a part of their models
import("lua/hair/colors.lua").AddKind(body)

for _, path in ipairs{"lua/hair/eyelashes.lua", "lua/hair/eyebrows.lua", "lua/hair/beard.lua"} do
	for name, definition in pairs(import(path).Materials) do
		body.AddMaterial(name, definition)
	end
end

local TEETH_PROGRAM
body.AddMaterial(
	"teeth",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.62, 0.56, 0.45, 1),
			RoughnessMultiplier = 0.25,
			MetallicMultiplier = 0,
		},
		finish = function(material)
			if not RENDER_3D then return end

			TEETH_PROGRAM = TEETH_PROGRAM or
				import("goluwa/render3d/material/surface_programs.lua").Register(
					"teeth",
					[[
// little light gets in behind the lips, and less the further back in the mouth it is. u is how far around it is (GetLayout of face.lua)
void SP_MAIN(float2 uv, inout SurfaceProgramResult r) {
	r.albedo = float3(1.0);
	r.roughness = 0.25;
	r.occlusion = lerp(0.15, 0.92, smoothstep(0.05, 0.14, abs(uv.x - 0.5)));
}
]],
					"teeth",
					true
				)
			material:SetSurfaceProgram(TEETH_PROGRAM)
		end,
	}
)
body.AddMaterial(
	"tongue",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.42, 0.14, 0.13, 1),
			RoughnessMultiplier = 0.35,
			MetallicMultiplier = 0,
			Subsurface = families.SKIN.Subsurface,
			SubsurfaceRadius = families.SKIN.SubsurfaceRadius,
			SubsurfaceColor = families.SKIN.SubsurfaceColor,
		},
	}
)
import("lua/body/generators/placeholder.lua")
import("lua/body/generators/makehuman.lua")
import("lua/body/generators/outfits.lua")
body.RegisterAll()
return body
