-- gives the face of a model pores, fine lines and uneven shine, and creases where its expression folds the skin
local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local assets = import("goluwa/assets.lua")
local FaceSkin = objects.CreateTemplate("face_skin")
FaceSkin.Is3D = true
FaceSkin:StartStorable()
-- how deep the creases of an expression are: the skin of the old folds deeper
FaceSkin:GetSet("Wrinkles", 1, {callback = "InvalidateParams"})
FaceSkin:GetSet("Pores", 1, {callback = "InvalidateParams"})
-- how much more the oily parts of the face shine than the dry ones
FaceSkin:GetSet("Shine", 1, {callback = "InvalidateParams"})
FaceSkin:EndStorable()

function FaceSkin:InvalidateParams()
	self.params_dirty = true
end

function FaceSkin:OnAnimatorBind(skeleton)
	if not RENDER_3D or not skeleton.Eyes or not skeleton.Flex then return end

	local visual = self.Owner.visual
	local found = import("goluwa/render3d/animation/face.lua").Find(visual, skeleton)

	if not found then return end

	-- another model has its mouth and brows somewhere else
	if self.skeleton ~= skeleton then self.map, self.source_version = nil, nil end

	self.primitives, self.skeleton = nil, skeleton

	for _, primitive in ipairs(visual.ModelPrimitives) do
		local polygon = primitive:IsValid() and primitive:GetPolygon3D()

		if
			polygon and
			polygon.Skin == found.skin and
			polygon:GetMaterialSlot() == found.slot
		then
			self.face = primitive
		end
	end
end

-- a material that knows by itself what is on its face has `face_detail` with Write(material) and WriteExpression(rig, lids, red). One that others have too is made again,
-- `is_own` is one that only this has
function FaceSkin:UseDetail(material)
	if not material.is_own then
		local recipe = material.procedural_recipe
		local own = material.procedural_library.NewMaterial(recipe.kind, recipe.data)
		own.is_own = true

		for _, primitive in ipairs(self.Owner.visual.ModelPrimitives) do
			if primitive:IsValid() and primitive:GetMaterial() == material then
				primitive:SetMaterial(own)
			end
		end

		material = own
	end

	self.material, self.source, self.source_version = material, nil, nil
	self.detail, self.applied_rig = material.face_detail, nil
	self.params_dirty = true
end

-- the face gets a material of its own, as its expression is. It follows the one it had, which may still be loading
function FaceSkin:UpdateMaterial()
	local current = self.face:GetMaterial()

	if not current then return false end

	if current == self.material and self.detail then return true end

	if current.face_detail then
		self:UseDetail(current)
		return true
	end

	self.detail = nil

	if current ~= self.material then
		self.source, self.source_version = current, nil
	elseif self.source_version == self.source.property_version then
		return true
	end

	local face_map = import("goluwa/render3d/animation/face_map.lua")
	local visual = self.Owner.visual
	self.map = self.map or face_map.Get(visual, self.skeleton, self.source)

	if not self.map then return false end

	if not self.buffer then
		local skin_detail = import("goluwa/render3d/material/skin_detail.lua")
		local empty = {}

		for i = 1, skin_detail.PARAM_COUNT do
			empty[i] = {}
		end

		self.buffer, self.address_low, self.address_high = import("goluwa/render3d/material/surface_programs.lua").CreateParams(empty)
		self.floats = ffi.cast("float *", self.buffer:Map())
		self.scratch = {}
		self.seed = math.random() * 10
		self.params_dirty = true
	end

	local old = self.material
	local material = old or import("goluwa/render3d/material/material.lua").New()
	material:CopyFrom(self.source)
	material.vmt_path = self.source.vmt_path
	material.skin_fuzz = self.source.skin_fuzz
	material:SetName(self.source:GetName())
	material:SetSkinFaceMap(self.map.texture)
	material:SetSkinPoresTexture(assets.GetTexture("textures/body/skin_pores.dds", {config = {srgb = false}}))
	material:SetSkinLinesTexture(assets.GetTexture("textures/body/skin_lines.dds", {config = {srgb = false}}))
	material:SetSkinFaceParamsLow(self.address_low)
	material:SetSkinFaceParamsHigh(self.address_high)
	self.material = material
	self.source_version = self.source.property_version
	-- some of them are of the material
	self.params_dirty = true

	-- the levels of detail share the material
	for _, primitive in ipairs(visual.ModelPrimitives) do
		if primitive:IsValid() and primitive:GetMaterial() == self.source then
			primitive:SetMaterial(material)
		end
	end

	return true
end

function FaceSkin:UpdateDetail()
	local detail, eyes = self.detail, self.Owner.eyes

	if self.params_dirty then
		self.params_dirty = false
		detail.wrinkles, detail.pores, detail.shine = self.Wrinkles, self.Pores, self.Shine
		detail:Write(self.material)
	end

	local rig, red, lids = self.Owner.animator and self.Owner.animator.rig, 0, 0

	if eyes then
		local _
		_, red, lids = eyes:GetWetness()
	end

	if
		rig and
		rig.flex_descriptors and
		(
			rig ~= self.applied_rig or
			rig.version ~= self.applied_version or
			red ~= self.applied_red or
			lids ~= self.applied_lids
		)
	then
		self.applied_rig, self.applied_version = rig, rig.version
		self.applied_red, self.applied_lids = red, lids
		detail:WriteExpression(rig, lids, red)
	end
end

function FaceSkin:Update()
	if not self.face or not self.face:IsValid() then return end

	if not self:UpdateMaterial() then return end

	if self.detail then
		self:UpdateDetail()
		return
	end

	if self.params_dirty then
		self.params_dirty = false
		import("goluwa/render3d/animation/face_map.lua").WriteFace(self.floats, self.map, self.source, self.Wrinkles, self.Pores, self.Shine, self.seed)
	end

	local eyes = self.Owner.eyes

	-- not next to eyes that stay dry, as those that do not know their lids do
	if eyes and self.skeleton.Eyes[1].ball then
		local _, red, lids = eyes:GetWetness()
		self.floats[54], self.floats[55] = lids, red
	end

	local animator = self.Owner.animator
	local rig = animator and animator.rig

	if
		rig and
		rig.flex_descriptors and
		(
			rig ~= self.applied_rig or
			rig.version ~= self.applied_version
		)
	then
		self.applied_rig, self.applied_version = rig, rig.version
		import("goluwa/render3d/animation/face_map.lua").WritePulls(self.map, rig, self.floats, self.scratch)
		self.floats[53] = import("goluwa/render3d/animation/face_map.lua").GetLipsApart(self.map, rig)
	end
end

function FaceSkin:OnFirstCreated()
	event.AddListener("Update", "face_skin", function()
		for _, skin in ipairs(FaceSkin.Instances) do
			skin:Update()
		end
	end)
end

function FaceSkin:OnLastRemoved()
	event.RemoveListener("Update", "face_skin")
end

return FaceSkin:Register()
