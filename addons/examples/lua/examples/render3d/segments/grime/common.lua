local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local common = {}
common.AGES = {0, 0.33, 0.66, 1}
common.SPACING = 3.2
common.WIDTH = #common.AGES * common.SPACING

-- one copy of a case per age along x, each an object of its own (so the case's parts weather as one model) whose
-- weathering is that age; add(part_name, material, fn(mesh), object_name, object_age) builds a part from MeshBuilder
-- calls in the copy's space, into its own object when named, which can have an age of its own
function common.Ages(seg, case_name, build)
	for i, age in ipairs(common.AGES) do
		local x = (i - (#common.AGES + 1) / 2) * common.SPACING
		local objects, object_ages = {}, {}

		local function object(name, object_age)
			object_ages[name] = object_age or object_ages[name]

			if objects[name] then return objects[name] end

			local root = seg:Entity(case_name .. "_" .. i .. "_" .. name, Vec3(x, 0, 0))
			root:AddComponent("visual")
			objects[name] = root
			return root
		end

		local function add(part, material, fn, object_name, object_age)
			local mesh = MeshBuilder.New()
			fn(mesh)
			local root = object(object_name or "main", object_age)
			local ent = seg:Entity(case_name .. "_" .. i .. "_" .. part)
			ent:SetParent(root)
			ent.transform:SetPosition(Vec3(0, 0, 0))
			local primitive = ent:AddComponent("visual_primitive")
			primitive:SetPolygon3D(mesh:Build{name = "grime_gallery_" .. case_name .. "_" .. part, static = true})
			primitive:SetMaterial(props.GetMaterial(material))
		end

		build(add, i, age)

		for name, root in pairs(objects) do
			root.visual:BuildAABB()
			root.visual:SetWeathering(object_ages[name] or age)
		end

		seg:Station("age_" .. i, Vec3(x, 1.7, 3.2), {("age %.2f"):format(age)})
	end
end

function common.Floor(add, size)
	add("floor", "concrete_grey", function(mesh)
		mesh:Box(
			0,
			0.05,
			0,
			size or common.SPACING - 0.2,
			0.1,
			size or common.SPACING - 0.2,
			0.01,
			2
		)
	end)
end

return common
