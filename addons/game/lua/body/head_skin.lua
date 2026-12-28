local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Texture = import("goluwa/render/texture.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local families = import("goluwa/render3d/material/families.lua")
local codec = import("goluwa/codec.lua")
local vfs = import("goluwa/vfs.lua")
local assets = import("goluwa/assets.lua")
local face_shapes = import("lua/body/face_shapes.lua")
-- the skin of the makehuman bodies by the sliders of a build (face_shapes.lua): one color for the head and the body, and a texture
-- and a normal map for the head, put together out of layers by models/body/source/head_skins.lua of goluwa-assets: what is uneven in
-- skin, the lips, freckles, moles and the wrinkles of age. Creases of an expression are not in it (components/face_skin.lua)
local head_skin = {}
head_skin.Layers = {
	male = "textures/body/head_male.dds",
	female = "textures/body/head_female.dds",
	marks = "textures/body/head_layers.dds",
	wrinkles = "textures/body/head_wrinkles.dds",
}
-- hands, forearms, neck and ankles below a head of another model, made by models/body/source/skins.py in goluwa-assets
head_skin.BodyTextures = {
	male = "textures/body/skin_male.dds",
	female = "textures/body/skin_female.dds",
	normal = "textures/body/skin_normal.dds",
}
-- the same with a head of its own, by models/body/source/head_skins.lua
head_skin.YoungTextures = {
	male = "textures/body/skin_young_male.dds",
	female = "textures/body/skin_young_female.dds",
	normal = "textures/body/skin_young_normal.dds",
}

-- all files for a body of a sex with a head of its own
function head_skin.GetAssets(body)
	return {
		head_skin.BodyTextures[body],
		head_skin.BodyTextures.normal,
		head_skin.YoungTextures[body],
		head_skin.YoungTextures.normal,
		head_skin.Layers[body],
		head_skin.Layers.marks,
		head_skin.Layers.wrinkles,
	}
end

-- the sides of the texture of a head (HEAD_SIZE of makehuman.lua), of which the layers have the left WIDTH pixels
local SIZE, WIDTH = 1372, 724
-- the colors along skin_tone, linear, from the lightest to the darkest
local TONES = {
	{-1, 0.72, 0.51, 0.41},
	{0, 0.62, 0.4, 0.3},
	{0.5, 0.34, 0.175, 0.105},
	{1, 0.1, 0.05, 0.034},
}
-- the settings are rounded to this, so that there are not too many textures
local STEP = 0.05
-- u goes down the face and v across it, as its place on the skins of makehuman is on its side
local EDIT = [[
	#define FEMALE (edit_params[0] > 0.5)
	#define REDNESS edit_params[1]
	#define LIPS edit_params[2]
	#define FRECKLES edit_params[3]
	#define MOLES edit_params[4]
	#define WRINKLES edit_params[5]
	#define DARK edit_params[6]
	#define WIDTH ]] .. WIDTH .. [[

	#define MIDDLE 688.0

	// how high the skin is, 1 is about 2 millimeters
	float get_height(int2 position) {
		if (position.x < 0 || position.x >= WIDTH) return 0.0;

		float4 heights = fetch(1, position);
		return ((FEMALE ? heights.g : heights.r) - 0.5) * WRINKLES;
	}
]]
local EDIT_COLOR = EDIT .. [[
	float4 edit(int2 position, int2 size, float4 texel) {
		// what is in the mouth, and behind the lids
		if (position.x >= WIDTH) return float4(from_linear(position.y > size.y - 262 ? float3(0.3, 0.12, 0.12) : float3(0.5, 0.4, 0.4)), 1.0);

		float3 color = to_linear(texel.rgb) * 2.0;
		float4 marks = fetch(2, position);
		// blood shows less through dark skin
		float light = max(dot(color, float3(0.3, 0.6, 0.1)), 1e-3);
		float3 hue = color / light;
		// only what is red is more or less so, the rest is a little closer to the color of the body than on the photos
		float strength = lerp(0.6, max(1.0 + REDNESS, 0.0), smoothstep(0.99, 1.06, hue.r)) * lerp(1.0, 0.7, DARK);
		color = pow(light, lerp(1.0, 0.7, DARK)) * pow(hue, float3(strength));
		float2 from = float2(position) + 0.5 - float2(465.0, MIDDLE);
		// the sun gets to the nose and the cheeks
		float sunny = lerp(0.25, 1.0, exp(-dot(from * float2(1.0 / 75.0, 1.0 / 150.0), from * float2(1.0 / 75.0, 1.0 / 150.0))));
		color *= lerp(float3(1.0), float3(0.68, 0.48, 0.36), saturate(marks.g * 1.5) * saturate(FRECKLES * 1.3 * sunny));
		color *= lerp(float3(1.0), float3(0.34, 0.24, 0.2), saturate(marks.b * 1.5 * MOLES));
		float height = get_height(position);
		color *= exp(height * float3(0.9, 1.4, 1.5));
		// the edge of the lips is soft
		float lips = 0.0;

		for (int y = -2; y <= 2; y++) {
			for (int x = -2; x <= 2; x++) lips += fetch(2, position + int2(x, y) * 2).r / 25.0;
		}

		float3 red = lerp(float3(0.86, 0.6, 0.62), float3(0.85, 0.72, 0.8), DARK);
		color *= lerp(float3(1.0), pow(red, float3(max(1.0 + LIPS * 0.9, 0.0))), lips);
		return float4(from_linear(saturate(color * 0.5)), 1.0);
	}
]]
local EDIT_NORMAL = EDIT .. [[
	float4 edit(int2 position, int2 size, float4 texel) {
		float2 slope = float2(
			get_height(position + int2(1, 0)) - get_height(position - int2(1, 0)),
			get_height(position + int2(0, 1)) - get_height(position - int2(0, 1))
		) * 0.5 * DEPTH;
		return float4(normalize(float3(-slope, 1.0)) * 0.5 + 0.5, 1.0);
	}
]]
-- how many pixels high a height of 1 is
EDIT_NORMAL = EDIT_NORMAL:gsub("DEPTH", "7.0")
local SAMPLER = {
	min_filter = "linear",
	mag_filter = "linear",
	mipmap_mode = "linear",
	wrap_s = "clamp_to_edge",
	wrap_t = "clamp_to_edge",
	anisotropy = 8,
}

local function round(value)
	return math.floor(value / STEP + 0.5) * STEP
end

local function get_tone(tone, warmth)
	local from, to = TONES[1], TONES[2]

	for i = 2, #TONES do
		from, to = TONES[i - 1], TONES[i]

		if tone <= to[1] then break end
	end

	local share = (tone - from[1]) / (to[1] - from[1])

	local function get(i)
		return from[i] * (to[i] / from[i]) ^ share
	end

	return get(2) * (1 + warmth * 0.02),
	get(3) * (1 + warmth * 0.05),
	get(4) * (1 - warmth * 0.22)
end

local layers = {}

local function get_layer(name)
	if not layers[name] then
		local info = assert(codec.DecodeData("layer.dds", (assert(vfs.Read(head_skin.Layers[name])))))
		-- as it is in the file, see texture_compress.Recompress
		info.vulkan_format = info.vulkan_format:gsub("_srgb", "_unorm")
		layers[name] = Texture.New{decoded = info}
	end

	return layers[name]
end

local function bake(data, edit, format, kind)
	return Texture.New{
		decoded = assert(
			codec.DecodeData(
				"head_skin.dds",
				texture_compress.Recompress{
					sources = {
						{texture = get_layer(data.body)},
						{texture = get_layer("wrinkles")},
						{texture = get_layer("marks")},
					},
					width = SIZE,
					height = SIZE,
					edit = edit,
					params = {
						data.body == "female" and 1 or 0,
						data.redness,
						data.lips,
						data.freckles,
						data.moles,
						data.wrinkles,
						data.dark,
					},
					format = format,
					kind = kind,
				}
			)
		),
		srgb = kind == "srgb",
		sampler = SAMPLER,
	}
end

-- tone and warmth are not in the textures
local baked = table.weak("v")

local function get_textures(data)
	local key = {}

	for name, value in pairs(data) do
		if name ~= "tone" and name ~= "warmth" then key[name] = value end
	end

	key = table.serialize_sorted(key)
	local made = baked[key]

	if not made then
		made = {
			color = bake(data, EDIT_COLOR, "bc7", "srgb"),
			normal = data.wrinkles > 0 and bake(data, EDIT_NORMAL, "bc5", "normal") or nil,
		}
		baked[key] = made
	end

	return made
end

local function new_material(data, settings)
	local r, g, b = get_tone(data.tone, data.warmth)
	-- what is as the skin is on the textures is 0.5
	settings.ColorMultiplier = Color(r * 2, g * 2, b * 2, 1)
	settings.RoughnessMultiplier = 0.55
	settings.MetallicMultiplier = 0
	settings.SpecularMultiplier = 0.6
	settings.Subsurface = families.SKIN.Subsurface
	settings.SubsurfaceRadius = families.SKIN.SubsurfaceRadius
	settings.SubsurfaceColor = families.SKIN.SubsurfaceColor
	return Material.New(settings)
end

-- the materials are made by a kind of library, body.lua gives them to it
function head_skin.NewHead(data)
	local made = get_textures(data)
	local material = new_material(data, {AlbedoTexture = made.color, NormalTexture = made.normal})
	material:SetName("body/head_skin")
	-- keeps the textures from being made again
	material.head_textures = made
	-- the skin of the old folds deeper, see components/face_skin.lua
	material.skin_wrinkles = 1 + data.wrinkles * 0.6
	return material
end

function head_skin.NewBody(data)
	local material = new_material(
		data,
		{
			AlbedoTexture = assets.GetTexture(head_skin.YoungTextures[data.body], {config = {srgb = true}}),
			NormalTexture = assets.GetTexture(head_skin.YoungTextures.normal, {config = {srgb = false}}),
		}
	)
	material:SetName("body/body_skin")
	return material
end

local function get_setting(build, name)
	return round(face_shapes.Get(build, name))
end

function head_skin.GetBodyMaterial(build)
	return {
		kind = "body_skin",
		data = {
			body = build.body,
			tone = get_setting(build, "skin_tone"),
			warmth = get_setting(build, "skin_warmth"),
		},
	}
end

function head_skin.GetHeadMaterial(build)
	local data = head_skin.GetBodyMaterial(build).data

	for _, name in ipairs{"redness", "lips", "freckles", "moles"} do
		data[name] = get_setting(build, "skin_" .. name)
	end

	data.wrinkles = math.max(round(face_shapes.Get(build, "age") + face_shapes.Get(build, "skin_wrinkles")), 0)
	-- in steps, as it changes the textures
	data.dark = round(math.max(math.floor(data.tone * 4 + 0.5) / 4, 0))
	return {kind = "head_skin", data = data}
end

return head_skin
