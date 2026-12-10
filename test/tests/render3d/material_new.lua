local T = import("test/environment.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Color = import("goluwa/structs/color.lua")

T.Test3D("Material.New sets multipliers from colors and numbers, without textures", function()
	local material = Material.New{
		Color = Color(1, 0, 0, 1),
		Roughness = 0.3,
		Metallic = 0,
		Emissive = Color(0, 1, 0, 1),
	}
	T(material:GetAlbedoTexture())["=="](nil)
	T(material:GetRoughnessTexture())["=="](nil)
	T(material:GetMetallicTexture())["=="](nil)
	T(material:GetColorMultiplier().r)["=="](1)
	T(material:GetColorMultiplier().g)["=="](0)
	T(material:GetRoughnessMultiplier())["=="](0.3)
	T(material:GetMetallicMultiplier())["=="](0)
	T(material:GetEmissiveMultiplier().g)["=="](1)
end)

T.Test3D("Material.New makes textures from glsl and keeps textures it is given", function()
	local material = Material.New{Albedo = "return float4(1.0, 0.0, 0.0, 1.0);"}
	T(material:GetAlbedoTexture())["~="](nil)
	local texture = material:GetAlbedoTexture()
	T(Material.New{Roughness = texture}:GetRoughnessTexture())["=="](texture)
end)

T.Test3D("Material.New rejects keys that are not properties", function()
	local ok, err = pcall(Material.New, {Colour = Color(1, 0, 0, 1)})
	T(ok)["=="](false)
	T(err:find("unknown material key: Colour", 1, true) ~= nil)["=="](true)
end)

T.Test3D("Material.New rejects two ways of setting the color", function()
	T(
		pcall(Material.New, {Color = Color(1, 0, 0, 1), ColorMultiplier = Color(1, 1, 1, 1)})
	)["=="](false)
	T(pcall(Material.New, {Color = Color(1, 0, 0, 1), Albedo = Color(0, 1, 0, 1)}))["=="](false)
end)

T.Test3D("Material.New leaves multipliers at their defaults", function()
	local material = Material.New{}
	T(material:GetMetallicMultiplier())["=="](1)
	T(material:GetRoughnessMultiplier())["=="](1)
end)

T.Test3D("Material stamps property_version when a property or Touch changes it", function()
	local material = Material.New()
	T(material.property_version)["=="](0)
	material:SetRoughnessMultiplier(0.5)
	local first = material.property_version
	T(first > 0)["=="](true)
	material:SetRoughnessMultiplier(0.5)
	T(material.property_version)["=="](first)
	material:GetColorMultiplier().r = 0.25
	T(material.property_version)["=="](first)
	material:Touch()
	T(material.property_version > first)["=="](true)
	local other = Material.New()
	other:SetMetallicMultiplier(0)
	T(other.property_version ~= material.property_version)["=="](true)
end)

T.Test3D("Material:Copy keeps every property and shares nothing mutable with the source", function()
	local source = Material.New{
		ColorMultiplier = Color(1, 0, 0, 1),
		Roughness = 0.3,
		Albedo = "return float4(1.0, 0.0, 0.0, 1.0);",
	}
	source:SetAlphaTest(true)
	source:SetDoubleSided(true)
	source.vmt_surfaceprop = {name = "metal"}
	local copy = source:Copy()
	T(copy)["~="](source)
	T(copy:GetAlbedoTexture())["=="](source:GetAlbedoTexture())
	T(copy:GetRoughnessMultiplier())["=="](0.3)
	T(copy:GetAlphaTest())["=="](true)
	T(copy:GetDoubleSided())["=="](true)
	T(copy.flag_words[0])["=="](source.flag_words[0])
	T(copy.vmt_surfaceprop)["=="](source.vmt_surfaceprop)
	copy:GetColorMultiplier().g = 1
	copy:SetRoughnessMultiplier(0.9)
	T(source:GetColorMultiplier().g)["=="](0)
	T(source:GetRoughnessMultiplier())["=="](0.3)
end)
