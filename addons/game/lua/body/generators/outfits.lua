local body = import("lua/body/body.lua")
local garments = import("lua/body/garments.lua")
local files = import("lua/body/garment_files.lua")
local dressing = import("lua/body/dressing.lua")
local makehuman = import("lua/body/makehuman.lua")
local body_skeleton = import("lua/body/skeleton.lua")

-- a generator for every file in lua/body/outfits: models/body/clothes/<outfit>.lua. One with a build is worn by the body
-- of makehuman, or by the one it was made for if there is no file of that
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
			assets = data.build and {makehuman.Path} or nil,
			works_without_assets = true,
			build = function(config)
				local data = files.Outfits:Read(name)
				local outfit = dressing.Resolve(data)

				if data.build and dressing.IsAvailable() then
					local parts, extra = dressing.Build(data.build, outfit, {})

					for _, part in ipairs(parts) do
						part.material = body.GetMaterial(part.material)
					end

					parts.skeleton = body_skeleton.New(extra)
					return parts
				end

				return (garments.Build(outfit, config.detail, body.GetMaterial, name))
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
