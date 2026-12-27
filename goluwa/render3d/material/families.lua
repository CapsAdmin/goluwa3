local Color = import("goluwa/structs/color.lua")
local families = {}
families.KEYWORDS = {
	{"concrete", {"concrete", "cement"}},
	{"brick", {"brick"}},
	{"plaster", {"plaster"}},
	{"tile", {"tile"}},
	{"bark", {"bark", "trunk"}},
	{
		"foliage",
		{"foliage", "leaf", "leaves", "plant", "bush", "ivy", "hedge", "shrub"},
	},
	{"wood", {"wood", "plank"}},
	{"dirt", {"dirt", "mud", "soil"}},
	{"grass", {"grass"}},
	{"sand", {"sand"}},
	{"snow", {"snow"}},
	{"rock", {"rock", "cliff", "boulder"}},
	{"stone", {"stone", "marble", "granite"}},
	{"asphalt", {"asphalt"}},
	{"carpet", {"carpet"}},
	{"gravel", {"gravel"}},
	{"paper", {"paper"}},
	{"cardboard", {"cardboard"}},
	{"plastic", {"plastic"}},
	{"rubber", {"rubber"}},
	{"metal", {"metal", "steel", "rust", "grate", "chrome", "pipe"}},
	{"glass", {"glass"}},
	{"water", {"water"}},
	{"cloth", {"cloth", "fabric", "banner", "curtain"}},
	{"foliage", {"moss"}},
}
families.ALBEDO_TARGETS = {
	concrete = 0.4,
	brick = 0.3,
	plaster = 0.6,
	tile = 0.5,
	bark = 0.15,
	foliage = 0.1,
	wood = 0.25,
	dirt = 0.15,
	grass = 0.15,
	sand = 0.4,
	snow = 0.85,
	rock = 0.25,
	stone = 0.3,
	asphalt = 0.08,
	carpet = 0.15,
	gravel = 0.25,
	paper = 0.6,
	cardboard = 0.4,
	plastic = 0.4,
	rubber = 0.1,
	cloth = 0.3,
}
families.PBR = {
	metal = {0.35, 1.0},
	concrete = {0.9, 0.0},
	rock = {0.85, 0.0},
	stone = {0.85, 0.0},
	gravel = {0.95, 0.0},
	brick = {0.8, 0.0},
	tile = {0.4, 0.0},
	asphalt = {0.9, 0.0},
	plaster = {0.85, 0.0},
	dirt = {0.95, 0.0},
	grass = {0.95, 0.0},
	sand = {0.95, 0.0},
	wood = {0.7, 0.0},
	bark = {0.9, 0.0},
	glass = {0.05, 0.0},
	cloth = {0.9, 0.0},
	carpet = {0.95, 0.0},
	paper = {0.9, 0.0},
	cardboard = {0.9, 0.0},
	rubber = {0.8, 0.0},
	plastic = {0.5, 0.0},
	foliage = {0.95, 0.0},
	water = {0.05, 0.0},
	snow = {0.95, 0.0},
}
families.IGNORED_WORDS = {"rocket", "projectile", "eurostile", "piped"}
families.MAX_ALBEDO = 0.9
families.DEFAULT_ALBEDO_GAIN = 2
-- how light goes through the skin of characters. They are about three quarters of the size of people, and scattering as
-- wide as in real skin washes out the shadows on a face and makes it look like wax
families.SKIN = {
	Subsurface = 1,
	SubsurfaceRadius = 0.4,
	SubsurfaceColor = Color(1, 0.55, 0.4, 1),
}

function families.Find(name)
	for _, word in ipairs(families.IGNORED_WORDS) do
		name = name:gsub(word, "")
	end

	for _, entry in ipairs(families.KEYWORDS) do
		for _, keyword in ipairs(entry[2]) do
			if name:find(keyword, 1, true) then return entry[1] end
		end
	end
end

function families.GetAlbedoGain(family, luminance, high)
	local target = family and families.ALBEDO_TARGETS[family]
	local gain = math.clamp(
		target and target / luminance or families.DEFAULT_ALBEDO_GAIN,
		1,
		families.DEFAULT_ALBEDO_GAIN
	)
	return math.min(gain, math.max(1, families.MAX_ALBEDO / high))
end

return families
