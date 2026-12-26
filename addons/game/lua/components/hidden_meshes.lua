local objects = import("goluwa/objects/objects.lua")
-- takes meshes out of an animated model, for something worn in their place: those whose material has this in its name
local META = objects.CreateTemplate("hidden_meshes")
META:GetSet("Material", "")

-- before the skeleton takes the meshes
function META:OnAnimatorBind(skeleton)
	if self.Material == "" or not skeleton then return end

	local taken = {}

	for _, child in ipairs(self.Owner:GetChildrenList()) do
		local primitive = child.visual_primitive
		local material = primitive and primitive:GetMaterial()

		if
			material and
			tostring(material:GetName()):lower():find(self.Material:lower(), 1, true)
		then
			taken[#taken + 1] = child
		end
	end

	for _, child in ipairs(taken) do
		child:Remove()
	end
end

return META:Register()
