-- the materials pac3 outfits are drawn with: a picture as the colour of a plain surface. A model is given the path
-- Add returns as its material override, and the ".pacmat" loader makes the material when it is first drawn
local pac_material = {definitions = {}}

-- definition is Texture, the path of the picture, and AlphaTest, whether the picture's alpha cuts holes in the
-- surface. The same definition gives the same path
function pac_material.Add(definition)
	local path = "pac3/" .. definition.Texture:gsub("[^%w]", "_") .. (
			definition.AlphaTest and
			"_alpha" or
			""
		) .. ".pacmat"
	pac_material.definitions[path] = definition
	return path
end

if RENDER_3D then
	local Material = import("goluwa/render3d/material/material.lua")

	Material.RegisterOverrideLoader(".pacmat", function(path)
		local definition = assert(pac_material.definitions[path], "no pac3 material at " .. path)
		local material = Material.New{
			Name = path,
			MetallicMultiplier = 0,
			RoughnessMultiplier = 0.6,
			AlphaTest = definition.AlphaTest,
		}
		material:SetAlbedoTexture(Material.SRGBTexture(definition.Texture))
		return nil, material
	end)
end

return pac_material
