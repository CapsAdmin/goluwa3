local Color = import("goluwa/structs/color.lua")
import("lua/hair/textures.lua")
local hair = import("goluwa/render3d/procedural/library.lua").New("hair")
import.loaded["lua/hair/hair.lua"] = hair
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
