local body = import("lua/body/body.lua")
local files = import("lua/body/garment_files.lua")
local garment_document = import("lua/body/garment_document.lua")
local garment_outline = import("lua/body/garment_outline.lua")
local garment_preview = import("lua/body/garment_preview.lua")
local body_pose = import("lua/body/pose.lua")
-- all outfits are shown in the same one
local pose = body_pose.New()
-- what lua/procedural/editor.lua needs to edit an outfit
return function(name, on_saved)
	local document = garment_document.New(name, on_saved)
	local materials = {}

	for material in pairs(body.materials) do
		materials[#materials + 1] = material
	end

	table.sort(materials)
	local outline = garment_outline.New{
		config = document.Config,
		name = name,
		names = document.names,
		origin = document.origin,
		document = document,
		materials = materials,
		get_available = function()
			return files.GetNames(files.Garments)
		end,
	}
	local preview = garment_preview.New(
		document.Config,
		function(config)
			return {
				body = config.body,
				skin = config.skin,
				layers = config.layers,
				hidden = outline.hidden,
			}
		end,
		body.GetMaterial,
		name,
		pose
	)
	preview.Outline, preview.Document, outline.preview = outline, document, preview
	return preview
end
