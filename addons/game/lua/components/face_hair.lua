local objects = import("goluwa/objects/objects.lua")
local META = objects.CreateTemplate("face_hair")
META:GetSet("Eyelashes", "")
META:GetSet("Eyebrows", "")
-- the hair of a skeleton by kind and style: every character with the same model has the same
local built = table.weak("k")
local KINDS = {
	{property = "Eyelashes", path = "lua/hair/eyelashes.lua"},
	{property = "Eyebrows", path = "lua/hair/eyebrows.lua"},
}

local function get_built(skeleton, visual, kind, style)
	local hairs = built[skeleton]

	if not hairs then
		hairs = {}
		built[skeleton] = hairs
	end

	local key = kind.property .. " " .. style
	local hair = hairs[key]

	if not hair then
		local polygons = {}

		for _, primitive in ipairs(visual.ModelPrimitives) do
			local polygon = primitive:IsValid() and primitive:GetPolygon3D()

			if polygon and polygon.Skin and not polygon.IsFaceHair then
				polygons[#polygons + 1] = polygon
			end
		end

		local mesh, material = import(kind.path).Build(polygons, skeleton, style)

		if mesh then mesh.IsFaceHair = true end

		hair = {mesh = mesh, material = material}
		hairs[key] = hair
	end

	return hair
end

function META:OnAnimatorBind(skeleton)
	if not RENDER_3D then return end

	self.primitives = self.primitives or {}

	for _, kind in ipairs(KINDS) do
		local style = self[kind.property]
		local primitive = self.primitives[kind.property]

		if style ~= "" and not (primitive and primitive:IsValid()) then
			local visual = self.Owner.visual
			local hair = get_built(skeleton, visual, kind, style)

			if hair.mesh then
				self.primitives[kind.property] = visual:AddModelPrimitive(hair.mesh, {material = hair.material})
			end
		end
	end
end

return META:Register()
