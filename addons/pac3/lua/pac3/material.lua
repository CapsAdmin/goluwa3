-- the materials pac3 outfits are drawn with: a picture as the colour of a plain surface. A model is given the path
-- Add returns as its material override, and the ".pacmat" loader makes the material when it is first drawn
local pac_material = {definitions = {}}

-- definition is Texture, the path of the picture, and AlphaTest, whether the picture's alpha cuts holes in the
-- surface. The same definition gives the same path, and the path says all of the definition: an outfit that was
-- saved with it, such as a copy of a pac3 outfit, is drawn without the pac3 outfit it came from having been made
function pac_material.Add(definition)
	local path = "pac3/" .. definition.Texture .. (
			definition.AlphaTest and
			".alpha" or
			""
		) .. ".pacmat"
	pac_material.definitions[path] = definition
	return path
end

function pac_material.Get(path)
	local definition = pac_material.definitions[path]

	if definition then return definition end

	local texture = path:match("^pac3/(.+)%.pacmat$")

	if not texture then return nil end

	local alpha_test = texture:sub(-6) == ".alpha"

	if alpha_test then texture = texture:sub(1, -7) end

	definition = {Texture = texture, AlphaTest = alpha_test or nil}
	pac_material.definitions[path] = definition
	return definition
end

if RENDER_3D then
	local Material = import("goluwa/render3d/material/material.lua")

	Material.RegisterOverrideLoader(".pacmat", function(path)
		local definition = assert(pac_material.Get(path), "no pac3 material at " .. path)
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
