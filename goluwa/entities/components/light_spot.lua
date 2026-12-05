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
	self.cutoff_share = nil
end

do
	local STEPS = 96

	function SpotLight:GetCutoffShare()
		if not self.Cutoff then return 1 end

		if self.cutoff_share then return self.cutoff_share end

		local outer = math.rad(math.clamp(self.OuterCone, MIN_OUTER_CONE_DEGREES, 180))
		local cos_inner = math.cos(math.rad(math.clamp(self.InnerCone, 0, 180)))
		local cos_outer = math.min(math.cos(outer), cos_inner)
		local sin_cut, cos_cut = math.sin(math.rad(self.CutoffAngle)), math.cos(math.rad(self.CutoffAngle))
		local total, kept = 0, 0

		for i = 0, STEPS - 1 do
			local theta = (i + 0.5) / STEPS * outer
			local cos_theta = math.cos(theta)
			local weight = math.smoothstep(cos_outer, cos_inner, cos_theta) * math.sin(theta)

			for j = 0, STEPS - 1 do
				local up = math.sin(theta) * math.sin((j + 0.5) / STEPS * 2 * math.pi)
				total = total + weight

				if up * cos_cut - cos_theta * sin_cut < 0 then kept = kept + weight end
			end
		end

		self.cutoff_share = total > 0 and kept / total or 1
		return self.cutoff_share
	end
end

function SpotLight:GetEmissionSolidAngle()
	local outer = math.clamp(self.OuterCone, MIN_OUTER_CONE_DEGREES, 180)
	local cos_inner = math.cos(math.rad(math.clamp(self.InnerCone, 0, 180)))
	local cos_outer = math.min(math.cos(math.rad(outer)), cos_inner)
	return 2 * math.pi * (1 - (cos_inner + cos_outer) / 2) * self:GetCutoffShare()
end

return SpotLight:Register()
