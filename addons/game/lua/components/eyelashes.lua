local objects = import("goluwa/objects/objects.lua")
local META = objects.CreateTemplate("eyelashes")
META:GetSet("Style", "natural")
-- the lashes of a skeleton by style: every character with the same model has the same ones
local built = table.weak("k")

function META:OnAnimatorBind(skeleton)
	if not RENDER_3D or (self.primitive and self.primitive:IsValid()) then return end

	local by_style = built[skeleton]

	if not by_style then
		by_style = {}
		built[skeleton] = by_style
	end

	local visual = self.Owner.visual
	local lashes = by_style[self.Style]

	if not lashes then
		local polygons = {}

		for _, primitive in ipairs(visual.ModelPrimitives) do
			local polygon = primitive:IsValid() and primitive:GetPolygon3D()

			if polygon and polygon.Skin then polygons[#polygons + 1] = polygon end
		end

		local mesh, material = import("lua/hair/eyelashes.lua").Build(polygons, skeleton, self.Style)
		lashes = {mesh = mesh, material = material}
		by_style[self.Style] = lashes
	end

	if lashes.mesh then
		self.primitive = visual:AddModelPrimitive(lashes.mesh, {material = lashes.material})
	end
end

return META:Register()
