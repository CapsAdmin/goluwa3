local body = import("lua/body/body.lua")
local garments = import("lua/body/garments.lua")
local files = import("lua/body/garment_files.lua")

-- a generator for every file in lua/body/outfits: models/body/clothes/<outfit>.lua
local function add(name)
	local data = files.Outfits:Read(name)
	local sources = {
		files.Outfits:GetPath(name),
		files.Bodies:GetPath(data.body or files.DefaultBody),
	}

	for _, garment in ipairs(data.layers) do
		sources[#sources + 1] = files.Garments:GetPath(garment)
	end

	body.AddGenerator(
		name,
		{
			category = "clothes",
			defaults = {detail = 1},
			data = sources,
			build = function(config)
				local data = files.Outfits:Read(name)
				local layers = {}

				for i, garment in ipairs(data.layers) do
					layers[i] = files.Garments:Read(garment)
				end

				return garments.Build(
					{
						body = files.Bodies:Read(data.body or files.DefaultBody),
						skin = data.skin,
						layers = layers,
					},
					config.detail,
					body.GetMaterial,
					name
				)
			end,
			preview = function()
				return import("lua/body/garment_editor.lua")(name, function(names, bodies)
					for _, changed in ipairs(names) do
						add(changed)
						body.RegisterModel(body.GetGeneratorPath(changed), changed, {})
						body.RegisterModel(body.GetModelPath("clothes", changed), changed, {})
						body.Refresh(changed)
					end

					if bodies[files.DefaultBody] then body.Refresh("human") end
				end)
			end,
		}
	)
	body.AddPreset("clothes", name, name, {})
end

for _, name in ipairs(files.GetNames(files.Outfits)) do
	add(name)
end
