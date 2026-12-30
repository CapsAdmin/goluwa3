local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
local assets = import("goluwa/assets.lua")
local face_shapes = import("lua/body/face_shapes.lua")
-- the color of the hair of a build by its sliders. The textures of the hair are nearly white and are multiplied by it
local colors = {}
-- along hair_dark, linear
local TONES = {
	{-1, 0.62, 0.42, 0.21},
	{-0.5, 0.34, 0.19, 0.085},
	{0, 0.125, 0.06, 0.028},
	{0.5, 0.042, 0.022, 0.013},
	{1, 0.013, 0.0105, 0.0095},
}
-- not quite neutral, which looks blue next to skin
local GREY = {0.56, 0.525, 0.47}
-- how much of the grey of the head is in the brows, which keep their color for longer
local BROW_GREY = 0.55
-- brows are darker than the hair on the head: this far to black along hair_dark, and less red
local BROW_DARK, BROW_RED = 0.55, 0.7
-- and this much further than that with all of brows_dark. At -1 they are as light as it
local BROW_DARKER = 0.6
-- there are few hairs in a brow for the light to go around between
local BROW_SCATTER = 0.6
-- the settings are rounded to this, so that there are not too many materials
local STEP = 0.05
-- by how much of itself a lash is thicker at 1 and thinner at -1
local LASH_THICKER, LASH_THINNER = 0.9, 0.5

local function mix(a, b, t)
	return a + (b - a) * t
end

-- how much of the light goes around in it: light hair glows, black hair does not
local function get_light(color)
	return color[1] * 0.3 + color[2] * 0.6 + color[3] * 0.1
end

-- the color of the brows if is_brow
function colors.Get(build, is_brow)
	local function get(name)
		return math.floor(face_shapes.Get(build, name) / STEP + 0.5) * STEP
	end

	local dark, red, grey = get("hair_dark"), get("hair_red"), get("hair_grey")

	if is_brow then
		local more = get("brows_dark")
		dark = dark + BROW_DARK * (1 - math.max(dark, 0)) * (1 + math.min(more, 0))
		dark = math.min(dark + math.max(more, 0) * BROW_DARKER, 1)
		red, grey = red * BROW_RED, grey * BROW_GREY
	end

	local from, to = TONES[1], TONES[2]

	for i = 2, #TONES do
		from, to = TONES[i - 1], TONES[i]

		if dark <= to[1] then break end
	end

	local t = (dark - from[1]) / (to[1] - from[1])
	local color = {}

	for i = 1, 3 do
		color[i] = from[i + 1] * (to[i + 1] / from[i + 1]) ^ t
	end

	local light = get_light(color)
	-- red hair is lighter than brown hair with as much in it
	light = light * 1.7
	local ginger = {light * 2.35, light * 0.6, light * 0.13}

	for i = 1, 3 do
		color[i] = mix(mix(color[i], ginger[i], red), GREY[i], grey)
		color[i] = math.floor(color[i] * 10000 + 0.5) / 10000
	end

	return color
end

local TEXTURES = {
	albedo = "AlbedoTexture",
	normal = "NormalTexture",
	roughness = "RoughnessTexture",
}

-- a kind of material for a library (render3d/procedural/library.lua): as the one of the library that is called data.base, whose
-- texture is nearly white, in data.color, or in its own color without that. The hairs of it are data.thickness times as thick
function colors.AddKind(library)
	local function update(material, data)
		local color = data.color
		material:SetStrandThickness(data.thickness or 1)

		if not color then return end

		material:SetColorMultiplier(Color(color[1], color[2], color[3], data.cover or 1))

		if library.materials[data.base].material.Strand then
			local most = math.max(color[1], color[2], color[3])
			local scatter = 0.45 + 0.55 * math.min(get_light(color) * 2, 1)

			if data.base:find("eyebrows", 1, true) then scatter = scatter * BROW_SCATTER end

			material:SetStrandScatter(scatter)
			-- each layer colors the light that goes through it again, which made it orange on the skin next to blond hair
			local least = mix(0.45, 0.82, math.min(get_light(color) * 2, 1))
			material:SetTransmissionColor(
				Color(
					mix(least, 1, color[1] / most),
					mix(least, 1, color[2] / most),
					mix(least, 1, color[3] / most),
					1
				)
			)
		end
	end

	library.AddMaterialKind(
		"colored_hair",
		function(data)
			local definition = library.materials[data.base]
			local config = {}

			for key, value in pairs(definition.material) do
				config[key] = value
			end

			for channel in pairs(definition.textures) do
				config[TEXTURES[channel]] = assets.GetTexture(library.GetTexturePath(data.base, channel))
			end

			local material = Material.New(config)
			material:SetName(library.namespace .. "/" .. data.base)
			update(material, data)
			return material
		end,
		update
	)
end

-- the name of a material with a color, for GetMaterial of a library
function colors.GetMaterial(base, build)
	-- lashes stay dark
	if base:find("eyelashes", 1, true) then
		local thickness = math.floor(face_shapes.Get(build, "eyes_lash_thickness") / STEP + 0.5) * STEP
		return {
			kind = "colored_hair",
			data = {
				base = base,
				thickness = 1 + thickness * (thickness > 0 and LASH_THICKER or LASH_THINNER),
			},
		}
	end

	local cover

	-- the hairs that are painted below the brows. The less opaque they are the fewer are left
	if base:find("eyebrows_%a+_paint") then
		local density = math.floor(face_shapes.Get(build, "brows_density") / STEP + 0.5) * STEP
		cover = 1 + density * (density > 0 and 0.4 or 0.6)
	end

	return {
		kind = "colored_hair",
		data = {
			base = base,
			color = colors.Get(build, base:find("eyebrows", 1, true) ~= nil),
			cover = cover,
		},
	}
end

return colors
