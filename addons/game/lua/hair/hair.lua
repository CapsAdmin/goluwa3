local Color = import("goluwa/structs/color.lua")
import("lua/hair/textures.lua")
local hair = import("goluwa/render3d/procedural/library.lua").New("hair")
import.loaded["lua/hair/hair.lua"] = hair
-- a lock is several cards on top of each other, and each lets most of the light into the ones below. solid cards make
-- black patches wherever a lock lies over others
hair.LIGHT_OPACITY = 0.2
local white = {}
hair.AddMaterial(
	"white",
	{
		textures = {
			albedo = {"hair_strands", white},
			normal = {"hair_strands", white},
			roughness = {"hair_strands", white},
		},
		material = {
			MetallicMultiplier = 0,
			AlphaTest = true,
			AlphaCoverage = true,
			DoubleSided = true,
			BentNormals = true,
			LightOpacity = hair.LIGHT_OPACITY,
			VertexTint = true,
			DiffuseTransmission = 0.35,
			TransmissionColor = Color(1, 1, 1, 1),
			TransmissionScattering = 0.5,
		},
	}
)
import("lua/hair/generators/swept_back.lua")
import("lua/hair/generators/hair_bun.lua")
import("lua/hair/generators/layered_cut.lua")
hair.RegisterAll()
return hair
