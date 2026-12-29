local Color = import("goluwa/structs/color.lua")
import("lua/hair/textures.lua")
local hair = import("goluwa/render3d/procedural/library.lua").New("hair", "lua/hair/hair.lua")
import.loaded["lua/hair/hair.lua"] = hair
-- a lock is several cards on top of each other, and each lets most of the light into the ones below. solid cards make
-- black patches wherever a lock lies over others
local MATERIAL = {
	MetallicMultiplier = 0,
	AlphaTest = true,
	AlphaCoverage = true,
	DoubleSided = true,
	BentNormals = true,
	LightOpacity = 0.2,
	VertexTint = true,
	Strand = 1,
	DiffuseTransmission = 0.6,
	TransmissionScattering = 0.5,
}

function hair.GetMaterialConfig(config)
	return table.merge(table.copy(MATERIAL), config)
end

local white = {}
hair.AddMaterial(
	"white",
	{
		textures = {
			albedo = {"hair_strands", white},
			normal = {"hair_strands", white},
			roughness = {"hair_strands", white},
		},
		material = hair.GetMaterialConfig{
			StrandScatter = 1,
			TransmissionColor = Color(1, 1, 1, 1),
		},
	}
)
-- the heads the haircuts are made around, by generator, see skull.lua
hair.Skulls = {}
-- by generator too, of those whose cut can be made of single hairs: what gives the strips (strips.lua) for its settings, which are around its own
-- head unless they are on the one it is given
hair.Strips = {}
import("lua/hair/colors.lua").AddKind(hair)
import("lua/hair/generators/swept_back.lua")
import("lua/hair/generators/hair_bun.lua")
import("lua/hair/generators/layered_cut.lua")
import("lua/hair/generators/crop.lua")
import("lua/hair/generators/modeled.lua")
import("lua/hair/generators/fitted.lua")
hair.RegisterAll()
return hair
