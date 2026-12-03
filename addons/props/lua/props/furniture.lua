local furniture = {}
furniture.MARGIN = 0.004
local sin, cos, pi = math.sin, math.cos, math.pi

function furniture.AxisRotation(ux, uy, uz, angle)
	local c, sn = cos(angle), sin(angle)
	local t = 1 - c
	return {t * ux * ux + c, t * ux * uy + sn * uz, t * ux * uz - sn * uy},
	{t * ux * uy - sn * uz, t * uy * uy + c, t * uy * uz + sn * ux},
	{t * ux * uz + sn * uy, t * uy * uz - sn * ux, t * uz * uz + c}
end

function furniture.RoundedRect(half_x, half_z, radius, steps)
	local outline = {}

	for corner = 0, 3 do
		local sx = (corner == 0 or corner == 3) and 1 or -1
		local sz = corner < 2 and 1 or -1
		local start = corner * pi / 2

		for i = 0, steps do
			local angle = start + i / steps * pi / 2
			outline[#outline + 1] = {
				sx * (
					half_x - radius
				) + cos(angle) * radius,
				sz * (
					half_z - radius
				) + sin(angle) * radius,
			}
		end
	end

	return outline
end

return furniture
