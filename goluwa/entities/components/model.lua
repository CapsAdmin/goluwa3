local objects = import("goluwa/objects/objects.lua")
local META = objects.CreateTemplate("model")
META.Network = {
	ModelPath = {"string", 0.5, "reliable"},
	ModelOptions = {"table", 0.5, "reliable"},
	MaterialConfig = {"table", 0.5, "reliable"},
	MaterialConfigs = {"table", 0.5, "reliable"},
}
META:StartStorable()
META:GetSet("ModelPath", "", {callback = "Rebuild", asset = "models"})
-- what a generated model (a .lua one) is made from: the generator's options by name
META:GetSet("ModelOptions", nil, {callback = "OnOptionsChanged", Hidden = true})
-- what is changed of the material the model is drawn with, as a material is made from (Material:ApplyConfig):
-- of the one at MaterialOverridePath, which is left as it is, or of the plain material of a generated model.
-- Without either it is the whole of a plain material that every part of the model is drawn with.
-- Both are edited as the rows GetDynamicProperties gives, not as tables
META:GetSet("MaterialConfig", nil, {callback = "OnMaterialChanged", Hidden = true})
-- what is changed of the materials that the model has itself, by their names
META:GetSet("MaterialConfigs", nil, {callback = "OnMaterialChanged", Hidden = true})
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
-- the material at MaterialOverridePath is the lens of the light on the closest entity above: it shows as bright as
-- the light is from where it is looked at, and lights nothing itself
META:GetSet("IsLens", false, {callback = "OnLensChanged"})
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

	if self:IsGenerated() then
		self.material = import("goluwa/render3d/material/material.lua").FromConfig(self.Material or self:GetOwnMaterialConfig())
		visual:SetDefaultMaterial(self.material)
		visual:SetModelConfig(self.ModelOptions)
	end

	visual:SetVisible(self.Visible)
	visual:SetModelPath(self.ModelPath)
	self:OnLookChanged()
	self:OnLensChanged()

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

	-- the one row of its material, whose own rows (GetMaterialRows) are shown when it asks for them
	local function add_material_rows(self, out)
		local config_rows = import("goluwa/render3d/material/config_rows.lua")
		local visual = self.Owner.visual

		-- not when all of it is drawn with another one
		if
			visual and
			self.MaterialOverridePath == "" and
			(
				self:IsGenerated() or
				not self.MaterialConfig
			)
		then
			local count = #out
			config_rows.AddParts(out, self, visual)

			if out[count + 1] then return out end
		end

		if not self:HasEditableMaterial() then return out end

		out[#out + 1] = config_rows.BuildSummary(self, "MaterialConfig", self.MaterialOverridePath)
		return out
	end

	function META:GetMaterialRows(name)
		if name then
			return import("goluwa/render3d/material/config_rows.lua").Build(
				self,
				"MaterialConfigs",
				function(self, name)
					return self.Owner.visual and self.Owner.visual:GetOwnMaterial(name)
				end,
				name
			)
		end

		return import("goluwa/render3d/material/config_rows.lua").Build(self, "MaterialConfig", self.GetMaterialBase)
	end

	-- a generated model's rows for what its generator says it is made from (the options of the file's table,
	-- {key, type, default, min, max}), or its options as a table when it says nothing, and the rows of the
	-- material of a model that has one to change
	function META:GetDynamicProperties()
		local out = {}

		if not self:IsGenerated() then return add_material_rows(self, out) end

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

		return add_material_rows(self, out)
	end
end

local function get_row_keys(self)
	local out = {}

	for i, info in ipairs(self:GetDynamicProperties()) do
		out[i] = info.key or info.var_name
	end

	return table.concat(out, "\n")
end

-- another generated model with its options, on the visual it has if that is of a generated one as well: whoever shows the entity does not
-- see a component go and come
function META:SetGenerated(path, options)
	local visual = self.Owner.visual

	if
		not (
			self.initialized and
			visual and
			self.material and
			self:IsGenerated() and
			path:ends_with(".lua")
		)
	then
		self.ModelPath, self.ModelOptions = path, options
		return self:Rebuild()
	end

	local rows = get_row_keys(self)
	self.ModelPath, self.ModelOptions = path, options
	self.rows_path = path
	objects.CommitProperty(visual, "ModelConfig", options)
	visual:SetModelPath(path)

	if get_row_keys(self) ~= rows then
		objects.NotifyPropertyListeners(self, {var_name = "DynamicProperties"})
	end
end

-- the model is made anew from its options on the visual it has, which keeps what else was set on that
function META:OnOptionsChanged()
	local visual = self.Owner.visual

	if not (self.initialized and visual and self:IsGenerated()) then
		return self:Rebuild()
	end

	-- which loads the model that it has again
	visual:SetModelConfig(self.ModelOptions)
end

function META:OnLookChanged()
	local visual = self.Owner.visual

	if not (self.initialized and visual) then return end

	if visual:GetMaterialOverridePath() ~= self.MaterialOverridePath then
		visual:SetMaterialOverridePath(self.MaterialOverridePath)
		self:OnMaterialChanged()
		objects.NotifyPropertyListeners(self, {var_name = "DynamicProperties"})
	end

	local config = self:GetOverrideMaterialConfig()

	if visual:GetMaterialConfig() ~= config then visual:SetMaterialConfig(config) end

	if visual:GetMaterialConfigs() ~= self.MaterialConfigs then
		visual:SetMaterialConfigs(self.MaterialConfigs)
	end

	if self.Tint or visual:GetTint() then visual:SetTint(self.Tint) end
end

function META:OnLensChanged()
	local visual = self.Owner.visual

	if not (self.initialized and visual) then return end

	local light

	if self.IsLens then
		local entity = self.Owner

		while not light and entity:IsValid() do
			light = entity.light_spot or entity.light_point
			entity = entity:GetParent()
		end
	end

	visual:SetLensLight(light)
end

function META:OnVisibleChanged()
	if self.Owner.visual then self.Owner.visual:SetVisible(self.Visible) end
end

-- the changes are those of a generated model's own plain material while nothing else is picked for it
function META:GetOwnMaterialConfig()
	if self:IsGenerated() and self.MaterialOverridePath == "" then
		return self.MaterialConfig
	end

	return nil
end

-- and otherwise those of what the visual is drawn with in place of the model's materials
function META:GetOverrideMaterialConfig()
	if self:IsGenerated() and self.MaterialOverridePath == "" then return nil end

	return self.MaterialConfig
end

function META:OnMaterialChanged()
	local visual = self.Owner.visual

	if not (self.initialized and visual) then return end

	local had = self.has_material_rows
	self.has_material_rows = self:HasEditableMaterial()

	if had ~= nil and had ~= self.has_material_rows then
		objects.NotifyPropertyListeners(self, {var_name = "DynamicProperties"})
	end

	if self.material then
		self.material = import("goluwa/render3d/material/material.lua").FromConfig(self.Material or self:GetOwnMaterialConfig())
		visual:SetDefaultMaterial(self.material)
	end

	local config = self:GetOverrideMaterialConfig()

	if visual:GetMaterialConfig() ~= config then visual:SetMaterialConfig(config) end

	if visual:GetMaterialConfigs() ~= self.MaterialConfigs then
		visual:SetMaterialConfigs(self.MaterialConfigs)
	end
end

-- whether the material can be changed here: a generated model's plain one, the one material picked for it, or
-- changes that make one
function META:HasEditableMaterial()
	if self:IsGenerated() or self.MaterialConfig then return true end

	if self.MaterialOverridePath == "" then return false end

	local visual = self.Owner.visual
	return not visual or not RENDER_3D or visual:GetMaterialBase() ~= nil
end

-- the material the changes are made to, nil for a plain one
function META:GetMaterialBase()
	local visual = self.Owner.visual

	if self.MaterialOverridePath == "" or not visual then return nil end

	return visual:GetMaterialBase()
end

function META:OnRemove()
	self:Clear()
end

return META:Register()
