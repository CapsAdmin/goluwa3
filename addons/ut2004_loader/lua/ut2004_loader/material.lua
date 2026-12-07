local Material = import("goluwa/render3d/material/material.lua")
local Color = import("goluwa/structs/color.lua")
local game = import("lua/ut2004_loader/game.lua")
local ut_texture = import("lua/ut2004_loader/texture.lua")
local ut_material = {}
ut_material.DEFAULT_SIZE = 256
ut_material.ROUGHNESS = 0.8
local OUTPUT_BLENDING = {
	[1] = "masked",
	[2] = "modulate",
	[3] = "translucent",
	[4] = "invisible",
	[5] = "additive",
	[6] = "modulate",
}
local FRAMEBUFFER_BLENDING = {
	[1] = "modulate",
	[2] = "translucent",
	[3] = "translucent",
	[4] = "additive",
	[5] = "modulate",
	[6] = "additive",
	[7] = "invisible",
}
local MAX_DEPTH = 16

-- walks the modifier chain of a UE2 material down to its base texture, collecting what changes how it is drawn
local function describe(desc, pkg, export, depth)
	if depth > MAX_DEPTH then return end

	local props = pkg:ReadExport(export)
	local class = export.class_name
	desc.two_sided = desc.two_sided or props.TwoSided == true or props.bTwoSided == true

	local function follow(index, key)
		local child_pkg, child_export = game.ResolveObject(pkg, index)

		if child_export then
			if key then
				local sub = {}
				describe(sub, child_pkg, child_export, depth + 1)
				desc[key] = sub.texture
			else
				describe(desc, child_pkg, child_export, depth + 1)
			end
		end
	end

	if class == "Texture" then
		desc.texture = desc.texture or {pkg = pkg, export = export}
		desc.usize = desc.usize or props.USize
		desc.vsize = desc.vsize or props.VSize

		if not desc.blending then
			if props.bMasked then
				desc.blending = "masked"
			elseif props.bAlphaTexture then
				desc.blending = "alpha_texture"
			end
		end
	elseif class == "Shader" then
		if props.OutputBlending and OUTPUT_BLENDING[props.OutputBlending] then
			desc.blending = desc.blending or OUTPUT_BLENDING[props.OutputBlending]
		elseif props.Opacity then
			desc.blending = desc.blending or "masked"
		end

		if props.SelfIllumination then follow(props.SelfIllumination, "emissive") end

		if props.Diffuse then
			follow(props.Diffuse)
		elseif props.SelfIllumination then
			desc.texture = desc.texture or desc.emissive
			desc.unlit = true
		end
	elseif class == "FinalBlend" then
		local blending = FRAMEBUFFER_BLENDING[props.FrameBufferBlending or 0]

		if props.AlphaTest and (blending == nil or blending == "translucent") then
			blending = "masked"
		end

		desc.blending = desc.blending or blending

		if props.Material then follow(props.Material) end
	elseif class == "Combiner" then
		follow(props.Material1 or props.Material2)
	elseif class == "MaterialSequence" then
		local item = props.SequenceItems and pkg:ReadStructArray(props.SequenceItems)[1]

		if item and item.Material then follow(item.Material) end
	elseif class == "MaterialSwitch" then
		local list = props.Materials and pkg:ReadObjectArray(props.Materials) or {}
		local current = list[(props.Current or 0) + 1]

		if current then follow(current) end
	elseif class == "ColorModifier" then
		local c = props.Color

		if c then
			desc.color = desc.color or Color(c.r / 255, c.g / 255, c.b / 255, 1)
		end

		if props.Material then follow(props.Material) end
	elseif props.Material then
		follow(props.Material)
	else
		desc.unresolved = class
	end
end

function ut_material.Describe(pkg, export)
	local desc = {name = pkg.name .. "." .. pkg:GetObjectPath(export.index)}
	describe(desc, pkg, export, 0)

	if not desc.texture and desc.emissive then desc.texture = desc.emissive end

	if desc.texture and not desc.usize then
		local props = desc.texture.pkg:ReadExport(desc.texture.export)
		desc.usize, desc.vsize = props.USize, props.VSize
	end

	desc.usize = desc.usize or ut_material.DEFAULT_SIZE
	desc.vsize = desc.vsize or ut_material.DEFAULT_SIZE
	return desc
end

function ut_material.IsInvisible(desc)
	return desc.blending == "invisible"
end

function ut_material.Build(desc)
	local material = Material.New{Name = desc.name}

	if desc.texture then
		material:SetAlbedoTexture(ut_texture.Load(desc.texture.pkg, desc.texture.export, true))
	end

	if desc.color then material:SetColorMultiplier(desc.color) end

	material:SetRoughnessMultiplier(ut_material.ROUGHNESS)
	material:SetMetallicMultiplier(0)

	if desc.blending == "masked" then
		material:SetAlphaMode("MASK")
		material:SetAlphaCutoff(0.5)
	elseif desc.blending == "translucent" or desc.blending == "alpha_texture" then
		material:SetAlphaMode("BLEND")
	elseif desc.blending == "additive" then
		material:SetAlphaMode("BLEND")
		material:SetAdditive(true)
	elseif desc.blending == "modulate" then
		material:SetAlphaMode("BLEND")
		material:SetModulate(true)
	end

	if desc.emissive then
		material:SetEmissiveTexture(ut_texture.Load(desc.emissive.pkg, desc.emissive.export, true))
		material:SetEmissiveTextureIsColor(true)
		material:SetEmissiveMultiplier(Color(1, 1, 1, 1))
	end

	if desc.unlit then material:SetUnlit(true) end

	if desc.two_sided then material:SetDoubleSided(true) end

	return material
end

return ut_material
