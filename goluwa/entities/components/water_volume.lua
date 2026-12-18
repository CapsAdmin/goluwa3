local objects = import("goluwa/objects/objects.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local water = import("goluwa/render3d/water/water.lua")
local fluid = import("goluwa/physics/fluid.lua")
local WaterVolume = objects.CreateTemplate("water_volume")
WaterVolume:StartStorable()
WaterVolume:GetSet("Size", Vec3(10, 3, 10))
WaterVolume:GetSet("Medium", "lake")
-- how much of the waves the world's wind would raise it takes: 1 is open water, 0 is still (slime, a covered pool)
WaterVolume:GetSet("Waves", 1, {validate = "number"})
WaterVolume:GetSet("Density", 1000, {validate = "number"})
WaterVolume:GetSet("Flow", Vec2(0, 0))
WaterVolume:GetSet("Roughness", 0.015, {validate = "number"})
WaterVolume:GetSet("Foam", 0.4, {validate = "number"})
WaterVolume:GetSet("Caustics", 1, {validate = "number"})
WaterVolume:GetSet("Open", false)
WaterVolume:GetSet("Visible", true)
WaterVolume:EndStorable()

function WaterVolume:RefreshRegistration()
	local active = self.Visible and not self.Owner.visibility_hidden or false

	if active == (self.registered or false) then return end

	self.registered = active

	if active then water.AddVolume(self) else water.RemoveVolume(self) end
end

-- the waves the world's wind raises on it: their longest wavelength, from how far the wind crosses it, and a bound on
-- how far they move the surface (see water.lua)
function WaterVolume:GetWindWaves(wind)
	local speed = math.sqrt(wind.x * wind.x + wind.z * wind.z)

	if self.Waves <= 0 or speed <= 0 then return water.RIPPLE_LONGEST_MIN, 0 end

	local inverse = self.Owner.transform:GetWorldMatrixInverse()
	local ox, _, oz = inverse:TransformVectorUnpacked(0, 0, 0)
	local dx, _, dz = inverse:TransformVectorUnpacked(wind.x / speed, 0, wind.z / speed)
	dx, dz = dx - ox, dz - oz
	local length = math.sqrt(dx * dx + dz * dz)

	if length <= 1e-6 then return water.RIPPLE_LONGEST_MIN, 0 end

	local fetch = water.GetBoxFetch(dx / length, dz / length, self.Size.x / 2, self.Size.z / 2)
	-- a point on it has on average half the crossing upwind of it
	local wavelength = water.GetFetchWavelength(speed, fetch / 2)
	return wavelength, water.GetRippleHeightBound(speed, wavelength, self.Waves)
end

function WaterVolume:OnCreate()
	fluid.AddVolume(self)

	if self.Visible then
		self.registered = true
		water.AddVolume(self)
	end
end

function WaterVolume:SetVisible(visible)
	if self.Visible == visible then return end

	objects.CommitProperty(self, "Visible", visible)
	self:RefreshRegistration()
end

WaterVolume.OnHide = WaterVolume.RefreshRegistration
WaterVolume.OnShow = WaterVolume.RefreshRegistration
WaterVolume.OnEntityConstructed = WaterVolume.RefreshRegistration

function WaterVolume:OnRemove()
	fluid.RemoveVolume(self)
	self.registered = false
	water.RemoveVolume(self)
end

return WaterVolume:Register()
