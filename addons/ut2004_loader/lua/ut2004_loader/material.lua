local Material = import("goluwa/render3d/material/material.lua")
local material_bake = import("goluwa/render3d/material/bake.lua")
local families = import("goluwa/render3d/material/families.lua")
local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local game = import("lua/ut2004_loader/game.lua")
local ut_texture = import("lua/ut2004_loader/texture.lua")
local compose = import("lua/ut2004_loader/compose.lua")
local ut_material = {}
ut_material.DEFAULT_SIZE = 256
ut_material.ROUGHNESS = 0.8
ut_material.DEFAULT_DETAIL_SCALE = 8
ut_material.MICRO_DETAIL_NORMAL = 1
ut_material.MICRO_DETAIL_ROUGHNESS = 0.2
ut_material.CUTOUT_ALPHA_REF = 96
ut_material.SPECULAR_CAVITY = 0.8
ut_material.DETAIL_FAMILIES = {metal = true, wood = true, stone = true, rock = true}
ut_material.LAMP_PATTERNS = {"light", "lite", "lamp", "bulb"}
ut_material.LAMP_IGNORED_WORDS = {
	"lightning",
	"highlight",
	"flight",
	"lighting",
	"lightshadow",
	"lightband",
	"spotlight",
	"lightcast",
	"lightstreak",
}
ut_material.LAMP_BRIGHT_SHARE = 0.02
ut_material.LIGHT_SHAFT_PATTERNS = {
	"lightcone",
	"light_cone",
	"lightshaft",
	"light_shaft",
	"lightcast",
	"lightbeam",
	"light_beam",
	"lightray",
	"godray",
	"volumetric",
	"lightslice",
	"spotlightgrad",
	"lightbox",
}
-- UE2's translucent is additive (FB_Translucent and OB_Translucent), alpha blending is FB_AlphaBlend
local OUTPUT_BLENDING = {
	[1] = "masked",
	[2] = "modulate",
	[3] = "additive",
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

-- a UE2 material as expression nodes (see compose.lua) for its colour, plus what the outermost
-- shader, blend and modifiers say about opacity, specular, self illumination, detail and blending
local function node_of(desc, pkg, index, depth)
	local child_pkg, export = game.ResolveObject(pkg, index)

	if not export or depth > MAX_DEPTH then return nil end

	pkg = child_pkg
	local props = pkg:ReadExport(export)
	local class = export.class_name
	desc.two_sided = desc.two_sided or props.TwoSided == true or props.bTwoSided == true

	if class == "Texture" then
		if not desc.blending then
			if props.bMasked then
				desc.blending = "masked"
			elseif props.bAlphaTexture then
				desc.blending = "alpha_texture"
			end
		end

		if props.Detail and not desc.detail then
			local detail = compose.FirstTexture(node_of({}, pkg, props.Detail, depth + 1))

			if detail then
				desc.detail = {texture = detail, scale = props.DetailScale or ut_material.DEFAULT_DETAIL_SCALE}
			end
		end

		return {texture = {pkg = pkg, export = export}}
	elseif class == "Shader" then
		if props.Opacity and not desc.opacity then
			desc.opacity = node_of({}, pkg, props.Opacity, depth + 1)
		end

		if props.OutputBlending and OUTPUT_BLENDING[props.OutputBlending] then
			desc.blending = desc.blending or OUTPUT_BLENDING[props.OutputBlending]
		elseif props.Opacity and not desc.blending then
			-- an opacity over normal output blends; one that only cuts shapes out is drawn alpha tested
			local opacity = compose.FirstTexture(desc.opacity)
			desc.blending = opacity and
				not ut_texture.IsCutout(opacity.pkg, opacity.export)
				and
				"translucent" or
				"masked"
		end

		if props.Specular and desc.specular == nil then
			desc.specular = true
			desc.specular_mask = props.SpecularityMask and node_of({}, pkg, props.SpecularityMask, depth + 1)
		end

		if props.SelfIllumination and not desc.emissive then
			desc.emissive = node_of({}, pkg, props.SelfIllumination, depth + 1)
			desc.emissive_mask = props.SelfIlluminationMask and
				node_of({}, pkg, props.SelfIlluminationMask, depth + 1)
		end

		if props.Detail and not desc.detail then
			local detail = compose.FirstTexture(node_of({}, pkg, props.Detail, depth + 1))

			if detail then
				desc.detail = {texture = detail, scale = props.DetailScale or ut_material.DEFAULT_DETAIL_SCALE}
			end
		end

		if props.Diffuse then return node_of(desc, pkg, props.Diffuse, depth + 1) end

		if desc.emissive then
			desc.unlit = true
			return desc.emissive
		end

		return nil
	elseif class == "FinalBlend" then
		local blending = FRAMEBUFFER_BLENDING[props.FrameBufferBlending or 0]
		local alpha_ref = props.AlphaRef or 0

		-- the alpha test drops texels at or below AlphaRef; over a blend a low one only trims the faint edge
		if
			props.AlphaTest and
			(
				blending == nil or
				blending == "translucent" and
				alpha_ref >= ut_material.CUTOUT_ALPHA_REF
			)
		then
			blending = "masked"
			desc.alpha_cutoff = desc.alpha_cutoff or math.max(alpha_ref, 1) / 255
		end

		desc.blending = desc.blending or blending
		return props.Material and node_of(desc, pkg, props.Material, depth + 1)
	elseif class == "Combiner" then
		local a = props.Material1 and node_of(desc, pkg, props.Material1, depth + 1)
		local b = props.Material2 and node_of(desc, pkg, props.Material2, depth + 1)

		if not a and not b then return nil end

		return {
			combine = props.CombineOperation or 0,
			alpha = props.AlphaOperation or 0,
			a = a,
			b = b,
			mask = props.Mask and node_of({}, pkg, props.Mask, depth + 1),
			invert = props.InvertMask == true,
			modulate = props.Modulate4X and 4 or props.Modulate2X and 2 or 1,
		}
	elseif class == "TexScaler" then
		local child = props.Material and node_of(desc, pkg, props.Material, depth + 1)
		return child and {scale = child, u = props.UScale or 1, v = props.VScale or 1}
	elseif class == "ConstantColor" then
		local c = props.Color or {r = 0, g = 0, b = 0, a = 255}
		return {constant = {c.r / 255, c.g / 255, c.b / 255, c.a / 255}}
	elseif class == "MaterialSequence" then
		local item = props.SequenceItems and pkg:ReadStructArray(props.SequenceItems)[1]
		return item and item.Material and node_of(desc, pkg, item.Material, depth + 1)
	elseif class == "MaterialSwitch" then
		local list = props.Materials and pkg:ReadObjectArray(props.Materials) or {}
		local current = list[(props.Current or 0) + 1]
		return current and node_of(desc, pkg, current, depth + 1)
	elseif class == "ColorModifier" then
		local c = props.Color

		if c then
			desc.color = desc.color or Color(c.r / 255, c.g / 255, c.b / 255, 1)
		end

		return props.Material and node_of(desc, pkg, props.Material, depth + 1)
	elseif props.Material then
		return node_of(desc, pkg, props.Material, depth + 1)
	end

	desc.unresolved = class
	return nil
end

function ut_material.Describe(pkg, export)
	local desc = {name = pkg.name .. "." .. pkg:GetObjectPath(export.index)}
	desc.node = node_of(desc, pkg, export.index, 0)
	desc.texture = compose.FirstTexture(desc.node) or compose.FirstTexture(desc.emissive)

	if desc.texture then
		local props = desc.texture.pkg:ReadExport(desc.texture.export)
		desc.usize, desc.vsize = props.USize, props.VSize
	end

	desc.usize = desc.usize or ut_material.DEFAULT_SIZE
	desc.vsize = desc.vsize or ut_material.DEFAULT_SIZE
	desc.family = ut_material.FindFamily(desc)
	desc.light_shaft = ut_material.IsLightShaft(desc)
	desc.lamp = ut_material.IsLamp(desc)
	return desc
end

-- a lamp face painted bright without self illumination (UE2 lit it with lights placed next to it): its bright texels
-- emit
function ut_material.IsLamp(desc)
	if
		desc.emissive or
		desc.unlit or
		not desc.texture or
		desc.blending == "additive" or
		desc.blending == "translucent" or
		desc.blending == "modulate"
	then
		return false
	end

	local names = (
		desc.name .. " " .. desc.texture.pkg:GetObjectPath(desc.texture.export.index)
	):lower()

	for _, word in ipairs(ut_material.LAMP_IGNORED_WORDS) do
		names = names:gsub(word, "")
	end

	for _, pattern in ipairs(ut_material.LAMP_PATTERNS) do
		if names:find(pattern, 1, true) then
			return ut_texture.GetStats(desc.texture.pkg, desc.texture.export).bright >= ut_material.LAMP_BRIGHT_SHARE
		end
	end

	return false
end

function ut_material.IsLightShaft(desc)
	if
		desc.blending ~= "translucent" and
		desc.blending ~= "additive" and
		desc.blending ~= "alpha_texture"
	then
		return false
	end

	local names = desc.name:lower()

	if desc.texture then
		names = names .. " " .. desc.texture.pkg:GetObjectPath(desc.texture.export.index):lower()
	end

	for _, pattern in ipairs(ut_material.LIGHT_SHAFT_PATTERNS) do
		if names:find(pattern, 1, true) then return true end
	end

	return false
end

function ut_material.FindFamily(desc)
	local name = desc.name:lower()
	local family = families.Find(name:match("[^.]*$")) or
		families.Find(name:match("^[^.]*%.(.*)%.") or "") or
		families.Find(name:match("^[^.]*"))

	if family or not desc.detail then return family end

	local detail = desc.detail.texture
	family = families.Find((detail.pkg.name .. "." .. detail.pkg:GetObjectPath(detail.export.index)):lower())
	return ut_material.DETAIL_FAMILIES[family] and family or nil
end

function ut_material.Emits(desc)
	return desc.emissive ~= nil or
		desc.unlit == true or
		desc.blending == "additive" or
		desc.lamp
end

function ut_material.IsInvisible(desc)
	return desc.blending == "invisible" or desc.light_shaft
end

local function uses_alpha(desc)
	return desc.blending == "masked" or
		desc.blending == "translucent" or
		desc.blending == "alpha_texture"
end

function ut_material.Build(desc)
	local material = Material.New{Name = desc.name}
	local pbr = families.PBR[desc.family]
	material:SetRoughnessMultiplier(pbr and pbr[2] == 0 and pbr[1] or ut_material.ROUGHNESS)
	material:SetMetallicMultiplier(0)
	local outputs = compose.Outputs(desc, uses_alpha(desc))

	if outputs.albedo then material:SetAlbedoTexture(outputs.albedo) end

	if outputs.roughness then
		material:SetRoughnessTexture(outputs.roughness)
		material:SetRoughnessMultiplier(1)
	elseif desc.specular then
		material:SetRoughnessMultiplier(compose.GLOSSY_ROUGHNESS)
	end

	if desc.family == "metal" and desc.specular then
		material:SetMetallicMultiplier(1)
		material:SetDerivedMetalAlbedo(1)

		if outputs.roughness then
			material:SetMetallicFromRoughnessMask(true)
			material:SetMetallicMaskMin(1 - compose.ROUGHNESS)
			material:SetMetallicMaskMax(1 - compose.GLOSSY_ROUGHNESS)
		end
	end

	if outputs.emissive then
		material:SetEmissiveTexture(outputs.emissive)
		material:SetEmissiveTextureIsColor(true)
		material:SetEmissiveMultiplier(Color(1, 1, 1, 1))
	end

	local lit = not desc.unlit and desc.blending ~= "additive" and desc.blending ~= "modulate"
	local color = desc.color or Color(1, 1, 1, 1)

	if lit and desc.texture then
		local stats = ut_texture.GetStats(desc.texture.pkg, desc.texture.export)
		local mean = uses_alpha(desc) and stats.covered_color or stats.color
		local luminance = uses_alpha(desc) and stats.covered_luminance or stats.luminance
		local gain = families.GetAlbedoGain(desc.family, luminance, math.max(mean[1], mean[2], mean[3]))
		color = Color(color.r * gain, color.g * gain, color.b * gain, color.a)

		if not outputs.roughness then
			material:SetDerivedRoughnessAlbedoMean(math.sqrt(luminance))
			material:SetDerivedSpecularCavity(ut_material.SPECULAR_CAVITY)
		end
	end

	material:SetColorMultiplier(color)

	if desc.detail and outputs.albedo then
		local detail = ut_texture.Load(desc.detail.texture.pkg, desc.detail.texture.export, false)
		local tiling = Vec2(desc.detail.scale, desc.detail.scale)
		material:SetDetailColorTexture(detail)
		material:SetDetailColorMode(0)
		material:SetDetailTiling(tiling)
		material:SetDetailBlendAmount(1)
		material:SetMicroDetailTexture(detail)
		material:SetMicroDetailTiling(tiling)
		material:SetMicroDetailNormal(ut_material.MICRO_DETAIL_NORMAL)
		material:SetMicroDetailRoughness(ut_material.MICRO_DETAIL_ROUGHNESS)
	end

	if desc.blending == "masked" then
		material:SetAlphaMode("MASK")
		material:SetAlphaCutoff(desc.alpha_cutoff or 0.5)
	elseif
		desc.blending == "alpha_texture" and
		desc.texture and
		ut_texture.IsCutout(desc.texture.pkg, desc.texture.export)
	then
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

	if desc.unlit then material:SetUnlit(true) end

	if desc.two_sided then material:SetDoubleSided(true) end

	if RENDER_3D and outputs.albedo and not desc.unlit then
		material.bake_name = desc.name
		material.bake_generation = 1
		material_bake.Request(material)
	end

	return material
end

return ut_material
