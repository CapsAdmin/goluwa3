local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = {}
gallery.GAP = 5

function gallery.Spawn(library, blocks, parent, origin, skip_generators)
	local root = Entity.New{Name = library.namespace .. "_gallery", Parent = parent}
	root:AddComponent("transform")
	local placements = {}
	local z = origin.z

	for _, block in ipairs(blocks) do
		z = z - (block.gap or 0)
		local paths = {}

		for _, path in ipairs(library.GetModelPaths(block.category)) do
			if not skip_generators or not skip_generators[library.models[path].generator] then
				paths[#paths + 1] = path
			end
		end

		local columns = math.min(block.columns, #paths)
		local rows = math.ceil(#paths / columns)

		for i, path in ipairs(paths) do
			local column = (i - 1) % columns
			local row = math.floor((i - 1) / columns)
			local position = Vec3(
				origin.x + (column - (columns - 1) / 2) * block.spacing,
				origin.y,
				z - row * block.spacing
			)
			local ent = Entity.New{Name = path, Parent = root}
			ent:AddComponent("transform"):SetPosition(position)
			ent:AddComponent("visual"):SetModelPath(path)
			placements[#placements + 1] = {path = path, position = position, category = block.category}
		end

		z = z - (rows - 1) * block.spacing - gallery.GAP - block.spacing * 0.5
	end

	return root, placements, z + gallery.GAP
end

return gallery
