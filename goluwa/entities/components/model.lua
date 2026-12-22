local objects = import("goluwa/objects/objects.lua")
local META = objects.CreateTemplate("model")
META.Network = {
	ModelPath = {"string", 0.5, "reliable"},
	ModelOptions = {"table", 0.5, "reliable"},
	MaterialConfig = {"table", 0.5, "reliable"},
}
META:StartStorable()
META:GetSet("ModelPath", "", {callback = "Rebuild", asset = "models"})
-- what a generated model (a .lua one) is made from and drawn with: the generator's options by name, and the
-- properties of its material. They are edited as the rows GetDynamicProperties gives, not as tables
META:GetSet("ModelOptions", nil, {callback = "OnOptionsChanged", Hidden = true})
META:GetSet("MaterialConfig", nil, {callback = "OnMaterialChanged", Hidden = true})
-- false keeps the model loaded and animated without drawing it, for one that is only there for its bones
META:GetSet("Visible", true, {callback = "OnVisibleChanged"})
-- the material every part of the model is drawn with in place of its own, and what its colour is multiplied
-- by: the visual's properties of these names, for a model that is not a record of its own visual
META:GetSet("MaterialOverridePath", "", {callback = "OnLookChanged", asset = "materials"})
META:GetSet(
	"Tint",
	nil,
	{
		type = "table",
		callback = "OnLookChanged",
		shape = {
			fields = {
				{keys = {1, 2, 3, 4}, text = "Color", type = "color"},
				-- the colour takes the place of the colour of the materials that take paint and leaves the others
				-- as they are, where it otherwise multiplies every one
				{key = "Paint", type = "boolean", optional = true},
				{key = "DoubleSided", type = "boolean", optional = true},
				{key = "Unlit", type = "boolean", optional = true},
			},
		},
	}
)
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

	-- another model has other rows
	if self.rows_path ~= self.ModelPath then
		self.rows_path = self.ModelPath
		objects.NotifyPropertyListeners(self, {var_name = "DynamicProperties"})
	end
end

function META:IsGenerated()
	return self.ModelPath:ends_with(".lua")
end

do
	local Color = import("goluwa/structs/color.lua")
	local MATERIAL = {
		{key = "Color", type = "color", default = Color(1, 1, 1, 1)},
		{
			key = "Roughness",
			type = "number",
			default = 0.6,
			min = 0,
			max = 1,
			slider = true,
		},
		{key = "Metallic", type = "number", default = 0, min = 0, max = 1, slider = true},
	}

	-- a row for one key of a table property, which is made anew with the key changed
	local function row(property, category, field)
		return {
			var_name = field.text or field.key,
			key = property .. "." .. field.key,
			category = category,
			type = field.type,
			default = field.default,
			min = field.min,
			max = field.max,
			slider = field.slider,
			get = function(model)
				local value = model[property] and model[property][field.key]

				if value == nil then return field.default end

				return value
			end,
			set = function(model, value)
				local changed = {}

				for k, v in pairs(model[property] or {}) do
					changed[k] = v
				end

				changed[field.key] = value
				model["Set" .. property](model, changed)
			end,
		}
	end

	-- a generated model's rows: what its generator says it is made from (the options of the file's table,
	-- {key, type, default, min, max}), or its options as a table when it says nothing, and its material
	function META:GetDynamicProperties()
		if not self:IsGenerated() then return {} end

		local out = {}
		local ok, entry = pcall(import("goluwa/assets.lua").GetModel, self.ModelPath)
		local options = ok and entry and entry.value and entry.value.options

		if options then
			for _, field in ipairs(options) do
				out[#out + 1] = row("ModelOptions", "shape", field)
			end
		else
			out[#out + 1] = {
				var_name = "ModelOptions",
				category = "shape",
				type = "table",
				get = function(model)
					return model.ModelOptions
				end,
				set = function(model, value)
					model:SetModelOptions(value)
				end,
			}
		end

		for _, field in ipairs(MATERIAL) do
			out[#out + 1] = row("MaterialConfig", "material", field)
		end

		return out
	end
end

-- the model is made anew from its options on the visual it has, which keeps what else was set on that
function META:OnOptionsChanged()
	local visual = self.Owner.visual

	if not (self.initialized and visual and self:IsGenerated()) then
		return self:Rebuild()
	end

	visual:SetModelConfig(self.ModelOptions)
	visual:SetModelPath(self.ModelPath)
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
