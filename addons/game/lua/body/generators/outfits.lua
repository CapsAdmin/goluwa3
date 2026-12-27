local body = import("lua/body/body.lua")
local files = import("lua/body/garment_files.lua")
local dressing = import("lua/body/dressing.lua")
local bodies = import("lua/body/bodies.lua")
local makehuman = import("lua/body/makehuman.lua")
local body_skeleton = import("lua/body/skeleton.lua")

-- a generator for every file in lua/body/outfits: models/body/clothes/<outfit>.lua, as it is worn by the build it has
local function add(name)
	local data = files.Outfits:Read(name)
	local sources = {files.Outfits:GetPath(name)}

	for _, garment in ipairs(data.layers) do
		sources[#sources + 1] = files.Garments:GetPath(garment)
	end

	body.AddGenerator(
		name,
		{
			category = "clothes",
			defaults = {},
			data = sources,
			assets = {
				makehuman.Path,
				body.SkinTextures[data.body or bodies.Default],
				body.SkinTextures.normal,
			},
			fallback = "placeholder",
			build = function()
				local outfit = dressing.Resolve(files.Outfits:Read(name))
				local parts, extra = dressing.Build(outfit.build, outfit, {})

				for i, part in ipairs(parts) do
					parts[i] = {mesh = part.mesh, material = body.GetMaterial(part.material)}
				end

				parts.skeleton = body_skeleton.New(outfit.build.body, extra)
				return parts
			end,
			preview = function()
				return import("lua/body/garment_editor.lua")(name, function(names)
					for _, changed in ipairs(names) do
						add(changed)
						body.RegisterModel(body.GetGeneratorPath(changed), changed, {})
						body.RegisterModel(body.GetModelPath("clothes", changed), changed, {})
						body.Refresh(changed)
					end

					body.Refresh("makehuman")
				end)
			end,
		}
	)
	body.AddPreset("clothes", name, name, {})
end

for _, name in ipairs(files.GetNames(files.Outfits)) do
	add(name)
end
