local event = import("goluwa/event.lua")
local assets = import("goluwa/assets.lua")

-- something in the property panel asks for a part of what it shows to be edited in the scene
event.AddListener("EditObjectPart", "editor", function(what, options)
	-- the gizmo is on one part at a time
	if what == "bone" then
		import("lua/clip_editor.lua").Clear()
		import("lua/bone_editor.lua").SetActive(options.target, options.bone, options.toggle)
	elseif what == "clip_plane" then
		import("lua/bone_editor.lua").Clear()
		import("lua/clip_editor.lua").SetActive(options.target, options.index, options.toggle)
	end
end)

-- the row of a material in the property panel asks for the material's own rows
event.AddListener("EditMaterial", "editor", function(target, property, name)
	import("lua/material_panel.lua")(target, property, name)
end)

event.AddListener("PickObject", "picker", function(what, callback, options)
	local picker = import("lua/picker.lua")

	if what == "material" then
		picker.PickAsset("materials", nil, function(path)
			callback(assets.GetMaterial(path))
		end)
	elseif what == "texture" then
		picker.PickAsset("textures", nil, function(path)
			callback(assets.GetTexture(path))
		end)
	elseif what == "asset" then
		picker.PickAsset(options.category, options.path, callback)
	elseif what == "bone" then
		if picker.IsActive() then picker.Stop() end

		local target = options.target

		-- something that has bones of its own to pick from says where they are; a transform is picked a bone
		-- to hang on
		if target.GetBonePoints then
			picker.Start{
				mode = "bone",
				current = options.current,
				get_points = function()
					return target:IsValid() and target:GetBonePoints() or nil
				end,
				on_pick = callback,
			}
		else
			picker.Start{mode = "bone", transform = target, on_pick = callback}
		end
	end
end)
