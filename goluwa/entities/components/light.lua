local objects = import("goluwa/objects/objects.lua")
local Color = import("goluwa/structs/color.lua")
local ies = import("goluwa/render3d/lighting/ies.lua")
local Light = objects.CreateTemplate("light")
Light.instances = {}
Light.emissive_lights = setmetatable({}, {__mode = "k"})
Light.Network = {
	Color = {"color", 0.5, "reliable"},
	Lumen = {"number", 0.5, "reliable"},
	SourceRadius = {"number", 0.5, "reliable"},
	ConstantFalloff = {"number", 0.5, "reliable"},
	LinearFalloff = {"number", 0.5, "reliable"},
	QuadraticFalloff = {"number", 0.5, "reliable"},
	GlowRadius = {"number", 0.5, "reliable"},
	OcclusionMap = {"boolean", 0.5, "reliable"},
	Visible = {"boolean", 0.5, "reliable"},
	Profile = {"string", 0.5, "reliable"},
}
Light:StartStorable()
Light:GetSet("Color", Color(1, 1, 1, 1))
Light:GetSet("Lumen", 0, {validate = "number"})
Light:GetSet("SourceRadius", 0, {validate = "number"})
Light:GetSet("ConstantFalloff", 0, {validate = "number"})
Light:GetSet("LinearFalloff", 0, {validate = "number"})
Light:GetSet("QuadraticFalloff", 1, {validate = "number"})
Light:GetSet("GlowRadius", 0, {validate = "number"})
Light:GetSet("OcclusionMap", true)
Light:GetSet("Visible", true)
Light:GetSet("Profile", "", {callback = "InvalidateProfile"})
Light:EndStorable()

function Light:InvalidateProfile()
	self.profile = self.Profile ~= "" and ies.Load(self.Profile) or nil
	self.cone_share = nil
end

local function remove_instance(self)
	local instances = Light.instances

	for i, other in ipairs(instances) do
		if other == self then
			list.remove(instances, i)

			break
		end
	end
end

local only

-- lights that are not of an entity in this one are off, nil for all of them. The sun goes with the sky, which is not drawn anew without one
function Light.SetOnly(entity)
	if only == entity then return end

	only = entity
	local lights = {}

	-- they take themselves out of the list
	for name, meta in pairs(objects.registered) do
		if name:find("^light_") then
			for _, light in ipairs(meta.Instances or {}) do
				lights[#lights + 1] = light
			end
		end
	end

	for _, light in ipairs(lights) do
		light:RefreshRegistration()
	end
end

function Light:RefreshRegistration()
	local active = self.Visible and
		not self.Owner.visibility_hidden and
		(
			not only or
			self.Type == "light_sun" or
			not only:IsValid()
			or
			self.Owner:ContainsParent(only)
		)
		or
		false

	if active == (self.registered or false) then return end

	self.registered = active

	if active then list.insert(Light.instances, self) else remove_instance(self) end
end

function Light:OnRemove()
	self.registered = false
	remove_instance(self)

	-- the lenses it leaves behind go dark
	if self.emissive_materials then
		for material in pairs(self.emissive_materials) do
			material.emissive_light_registered = nil
			material:SetEmissiveLightIndex(-2)
		end

		Light.emissive_lights[self] = nil
	end
end

function Light:SetVisible(visible)
	if self.Visible == visible then return end

	objects.CommitProperty(self, "Visible", visible)
	self:RefreshRegistration()
end

Light.OnHide = Light.RefreshRegistration
Light.OnShow = Light.RefreshRegistration
Light.OnAdd = Light.RefreshRegistration
Light.OnEntityConstructed = Light.RefreshRegistration

function Light.GetInstances()
	return Light.instances
end

Light.CUTOFF_ILLUMINANCE = 0.0005
Light.CUTOFF_CONTRAST = 0.001
Light.MAX_EFFECTIVE_RANGE = 200

function Light:GetPhotometricAmount()
	return self.Lumen
end

function Light:GetColorScale()
	local luminance = self.Color:GetLuminance()

	if luminance <= 0 then return 0 end

	return 1 / luminance
end

function Light:SetPhotometricAmount(amount)
	return self:SetLumen(amount)
end

function Light:GetEmissionSolidAngle()
	return self.profile and self.profile.integral or 4 * math.pi
end

function Light:GetInverseEmissionSolidAngle()
	return 1 / self:GetEmissionSolidAngle()
end

function Light:GetEffectiveRange()
	if self.Range > 0 then return self.Range end

	if self.Lumen <= 0 then return 0 end

	local r_sq = self.SourceRadius ^ 2 + self.ConstantFalloff
	local l = self.LinearFalloff
	local q = self.QuadraticFalloff
	local c = r_sq - math.min(
			self.Lumen / (self:GetEmissionSolidAngle() * Light.CUTOFF_ILLUMINANCE),
			(r_sq + l + q) / Light.CUTOFF_CONTRAST
		)

	if c >= 0 then return 0 end

	if q == 0 then return math.min(-c / l, Light.MAX_EFFECTIVE_RANGE) end

	return math.min((math.sqrt(l * l - 4 * q * c) - l) / (2 * q), Light.MAX_EFFECTIVE_RANGE)
end

return Light:Register()
