local vfs = import("goluwa/vfs.lua")
local body = import("lua/body/body.lua")
local garments = import("lua/body/garments.lua")
-- a generator for every file in lua/body/outfits: models/body/clothes/<outfit>.lua
local OUTFITS, GARMENTS = "lua/body/outfits/", "lua/body/garments/"

for _, file in ipairs(vfs.Find(OUTFITS .. "%.lua$")) do
	local name = file:match("([^/]+)%.lua$")
	local data = import(OUTFITS .. name .. ".lua")
	local layers, files = {}, {OUTFITS .. name .. ".lua"}

	for i, garment in ipairs(data.layers) do
		local path = GARMENTS .. garment .. ".lua"
		layers[i], files[#files + 1] = import(path), path
	end

	body.AddGenerator(
		name,
		{
			category = "clothes",
			defaults = {detail = 1},
			data = files,
			build = function(config)
				return garments.Build({skin = data.skin, layers = layers}, config.detail, body.GetMaterial, name)
			end,
		}
	)
	body.AddPreset("clothes", name, name, {})
end
