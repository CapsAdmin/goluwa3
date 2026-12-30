local event = import("goluwa/event.lua")
local body = import("lua/body/body.lua")
local files = import("lua/body/garment_files.lua")
local dressing = import("lua/body/dressing.lua")
local bodies = import("lua/body/bodies.lua")
local head_skin = import("lua/body/head_skin.lua")
local heads = import("lua/body/heads.lua")
local makehuman = import("lua/body/makehuman.lua")
local eyes = import("lua/body/eyes.lua")
local face = import("lua/body/face.lua")
local body_skeleton = import("lua/body/skeleton.lua")

-- the meshes of the data of an outfit
local function build(data, options)
	local outfit = dressing.Resolve(data)
	local parts, extra, cloth = dressing.Build(outfit.build, outfit, options or {})
	-- which garment each vertex is of
	local info = {figure = parts.figure, layers = {}, slots = {}}

	for i, layer in ipairs(outfit.layers) do
		info.slots[i] = layer.slot or "top"
	end

	for i, part in ipairs(parts) do
		info.layers[i] = part.layers or false
		parts[i] = {mesh = part.mesh, material = body.GetMaterial(part.material)}
	end

	parts.figure, parts.info = nil, info
	parts.cloth = cloth
	parts.skeleton = body_skeleton.New(outfit.build.body, extra)
	return parts
end

-- what bodies of these sexes are made from
local function get_assets(...)
	local paths = {makehuman.Path, face.Path, eyes.Textures.fibers, eyes.Textures.veins}

	for _, name in ipairs{...} do
		for _, path in ipairs(head_skin.GetAssets(name)) do
			table.insert(paths, path)
		end
	end

	return paths
end

-- an outfit that something was changed of (dressing.Change), for the component dressed_body: which garments that will be is only
-- known then, so it is made again when any of them is changed. dressed_rough is only its clothes, for live_clothes.lua
local function add_dressed()
	local data = {eyes.ShapeSource}

	for _, kind in ipairs{files.Outfits, files.Garments} do
		for _, name in ipairs(files.GetNames(kind)) do
			data[#data + 1] = kind:GetPath(name)
		end
	end

	local function add_one(name, options)
		body.AddGenerator(
			name,
			{
				category = "clothes",
				-- empty is as the outfit has it
				defaults = {outfit = "tweed_suit", head = "", garments = {}, build = {}},
				-- one for each change of a slider, and those of people.Crowd
				keep = 28,
				choices = {
					outfit = function()
						return files.GetNames(files.Outfits)
					end,
					head = function()
						local names = heads.GetNames()
						table.insert(names, 1, "")
						return names
					end,
				},
				data = data,
				assets = get_assets("male", "female"),
				fallback = "placeholder",
				build = function(config)
					return build(
						dressing.Change(
							files.Outfits:Read(config.outfit),
							{
								head = config.head ~= "" and config.head or nil,
								garments = config.garments,
								build = config.build,
							}
						),
						options
					)
				end,
			}
		)
	end

	add_one("dressed")
	add_one("dressed_rough", {is_rough = true})
end

-- a generator for every file in lua/body/outfits: models/body/clothes/<outfit>.lua, as it is worn by the build it has
local function add(name)
	local data = files.Outfits:Read(name)
	local sources = {eyes.ShapeSource, files.Outfits:GetPath(name)}

	for _, garment in ipairs(data.layers) do
		sources[#sources + 1] = files.Garments:GetPath(garment)
	end

	body.AddGenerator(
		name,
		{
			category = "clothes",
			defaults = {},
			data = sources,
			assets = get_assets(data.body or bodies.Default),
			fallback = "placeholder",
			build = function()
				return build(files.Outfits:Read(name))
			end,
			preview = function()
				return import("lua/body/garment_editor.lua")(name, function(names, written)
					for _, changed in ipairs(names) do
						add(changed)
						body.RegisterModel(body.GetGeneratorPath(changed), changed, {})
						body.RegisterModel(body.GetModelPath("clothes", changed), changed, {})
						body.Refresh(changed)
					end

					add_dressed()
					body.Refresh("makehuman")
					body.Refresh("dressed")
					body.Refresh("dressed_rough")
					event.Call("GarmentsSaved", written)
				end)
			end,
		}
	)
	body.AddPreset("clothes", name, name, {})
end

for _, name in ipairs(files.GetNames(files.Outfits)) do
	add(name)
end

add_dressed()
