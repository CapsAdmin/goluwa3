local objects = import("goluwa/objects/objects.lua")
local Light = import("goluwa/entities/components/light.lua")
local SpotLight = objects.CreateTemplate("light_spot")
SpotLight.Base = Light
SpotLight.Network = table.merge_many(
	Light.Network,
	{
		Range = {"number", 0.5, "reliable"},
		InnerCone = {"number", 0.5, "reliable"},
		OuterCone = {"number", 0.5, "reliable"},
		Cutoff = {"boolean", 0.5, "reliable"},
		CutoffAngle = {"number", 0.5, "reliable"},
	}
)
SpotLight:StartStorable()
SpotLight:GetSet("Range", 0, {validate = "number"})
SpotLight:GetSet("InnerCone", 10, {validate = "number", callback = "InvalidateCutoff"})
SpotLight:GetSet("OuterCone", 20, {validate = "number", callback = "InvalidateCutoff"})
SpotLight:GetSet("Cutoff", false, {callback = "InvalidateCutoff"})
SpotLight:GetSet("CutoffAngle", 0, {validate = "number", callback = "InvalidateCutoff"})
SpotLight:EndStorable()
local MIN_OUTER_CONE_DEGREES = 0.5

function SpotLight:InvalidateCutoff()
	self.cone_share = nil
end

do
	local STEPS = 96

	function SpotLight:GetConeShare()
		if not self.Cutoff and not self.profile then return 1 end

		if self.cone_share then return self.cone_share end

		local outer = math.rad(math.clamp(self.OuterCone, MIN_OUTER_CONE_DEGREES, 180))
		local cos_inner = math.cos(math.rad(math.clamp(self.InnerCone, 0, 180)))
		local cos_outer = math.min(math.cos(outer), cos_inner)
		local sin_cut, cos_cut = math.sin(math.rad(self.CutoffAngle)), math.cos(math.rad(self.CutoffAngle))
		local profile = self.profile
		local total, kept = 0, 0

		for i = 0, STEPS - 1 do
			local theta = (i + 0.5) / STEPS * outer
			local cos_theta = math.cos(theta)
			local sin_theta = math.sin(theta)
			local weight = math.smoothstep(cos_outer, cos_inner, cos_theta) * sin_theta

			for j = 0, STEPS - 1 do
				local phi = (j + 0.5) / STEPS * 2 * math.pi
				local up = sin_theta * math.sin(phi)
				total = total + weight

				if not self.Cutoff or up * cos_cut - cos_theta * sin_cut < 0 then
					kept = kept + weight * (
							profile and
							profile:Sample(math.deg(theta), math.deg(math.atan2(math.cos(phi), math.sin(phi)))) or
							1
						)
				end
			end
		end

		self.cone_share = total > 0 and kept / total or 1
		return self.cone_share
	end
end

function SpotLight:GetEmissionSolidAngle()
	local outer = math.clamp(self.OuterCone, MIN_OUTER_CONE_DEGREES, 180)
	local cos_inner = math.cos(math.rad(math.clamp(self.InnerCone, 0, 180)))
	local cos_outer = math.min(math.cos(math.rad(outer)), cos_inner)
	return 2 * math.pi * (1 - (cos_inner + cos_outer) / 2) * self:GetConeShare()
end

return SpotLight:Register()
