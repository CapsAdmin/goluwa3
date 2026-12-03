local furniture = import("lua/props/furniture.lua")
local household = {}
local sin, cos, pi = math.sin, math.cos, math.pi

function household.BodySettings(mass, surface)
	return {
		Mass = mass,
		AutomaticMass = false,
		CollisionMargin = furniture.MARGIN,
		Friction = 0.6,
		Restitution = 0.1,
		SurfaceType = surface,
	}
end

function household.RoundedSlot(u0, v0, u1, v1, steps)
	local radius = math.min(u1 - u0, v1 - v0) / 2
	local out = {}

	for _, c in ipairs{
		{u1 - radius, v0 + radius, -pi / 2},
		{u1 - radius, v1 - radius, 0},
		{u0 + radius, v1 - radius, pi / 2},
		{u0 + radius, v0 + radius, pi},
	} do
		for i = 0, steps do
			local angle = c[3] + i / steps * pi / 2
			out[#out + 1] = {c[1] + cos(angle) * radius, c[2] + sin(angle) * radius}
		end
	end

	return out
end

return household
