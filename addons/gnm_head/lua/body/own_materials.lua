local dressing = import("lua/body/dressing.lua")
-- the materials of a model with a head of its own that only one character has, by what they are made of, so that the colors of a build
-- (RemoveMaterials of lua/gnm/looks.lua) change without another model
local own_materials = {}
local META = {}
META.__index = META

function own_materials.New()
	return setmetatable({materials = {}, applied = table.weak("k")}, META)
end

function META:Update(build)
	for _, own in pairs(self.materials) do
		own.library.UpdateMaterial(own.material, own.recipe.kind, dressing.GetMaterial(own.recipe, build).data)
	end
end

-- to call again and again, as the meshes of a visual come one after the other
function META:Apply(visual, build)
	local primitives = visual.ModelPrimitives

	if not primitives or self.applied[primitives] == #primitives then return end

	self.applied[primitives] = #primitives

	for _, primitive in ipairs(primitives) do
		local material = primitive:IsValid() and primitive:GetMaterial()
		local recipe = material and material.procedural_recipe
		local wanted = recipe and dressing.GetMaterial(recipe, build)

		if wanted then
			local library = material.procedural_library
			local key = library.namespace .. wanted.kind .. (wanted.data.base or "")
			self.materials[key] = self.materials[key] or
				{
					library = library,
					recipe = recipe,
					material = library.NewMaterial(wanted.kind, wanted.data),
				}
			-- for components/face_skin.lua, which would make another one
			self.materials[key].material.is_own = true
			primitive:SetMaterial(self.materials[key].material)
		end
	end
end

return own_materials
