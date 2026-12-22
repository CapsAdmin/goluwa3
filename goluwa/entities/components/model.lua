local objects = import("goluwa/objects/objects.lua")
local META = objects.CreateTemplate("model")
META.Network = {
	ModelPath = {"string", 0.5, "reliable"},
	ModelOptions = {"table", 0.5, "reliable"},
	MaterialConfig = {"table", 0.5, "reliable"},
}
META:StartStorable()
META:GetSet("ModelPath", "", {callback = "Rebuild", asset = "models"})
META:GetSet("ModelOptions", nil, {callback = "Rebuild"})
META:GetSet("MaterialConfig", nil, {callback = "OnMaterialChanged"})
-- false keeps the model loaded and animated without drawing it, for one that is only there for its bones
META:GetSet("Visible", true, {callback = "OnVisibleChanged"})
-- the material every part of the model is drawn with in place of its own, and what its colour is multiplied
-- by: the visual's properties of these names, for a model that is not a record of its own visual
META:GetSet("MaterialOverridePath", "", {callback = "OnLookChanged", asset = "materials"})
META:GetSet("Tint", nil, {callback = "OnLookChanged"})
META:EndStorable()
META:GetSet("Material", nil, {callback = "OnMaterialChanged"})

function META:Initialize()
	-- a model added by a prefab inside OnConstruct is initialized by AddComponent and then again by the construct loop
	if self.initialized then return end

	self.initialized = true
	self:Rebuild()
end

function META:Clear()
	if self.Owner.visual then self.Owner:RemoveComponent("visual") end

	self.material = nil
end

function META:Rebuild()
	if not self.initialized then return end

	self:Clear()

	if not RENDER_3D or self.ModelPath == "" then return end

	local visual = self.Owner:AddComponent("visual")

	if self.ModelPath:ends_with(".lua") then
		self.material = import("goluwa/render3d/material/material.lua").FromConfig(self.Material or self.MaterialConfig)
		visual:SetDefaultMaterial(self.material)
		visual:SetModelConfig(self.ModelOptions)
	end

	visual:SetVisible(self.Visible)
	visual:SetModelPath(self.ModelPath)
	self:OnLookChanged()
end

function META:OnLookChanged()
	local visual = self.Owner.visual

	if not (self.initialized and visual) then return end

	if visual:GetMaterialOverridePath() ~= self.MaterialOverridePath then
		visual:SetMaterialOverridePath(self.MaterialOverridePath)
	end

	if self.Tint or visual:GetTint() then visual:SetTint(self.Tint) end
end

function META:OnVisibleChanged()
	if self.Owner.visual then self.Owner.visual:SetVisible(self.Visible) end
end

function META:OnMaterialChanged()
	if not (self.initialized and self.material) then return end

	self.material = import("goluwa/render3d/material/material.lua").FromConfig(self.Material or self.MaterialConfig)
	self.Owner.visual:SetDefaultMaterial(self.material)
end

function META:OnRemove()
	self:Clear()
end

return META:Register()
