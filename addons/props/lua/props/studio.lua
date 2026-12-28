local studio = {}
local OCTA_CORNER = 1 - 1 / math.sqrt(2)

-- the front of a softbox around the origin, counter clockwise seen from +z
function studio.Outline(shape, width, height)
	local x, y = width / 2, height / 2

	if shape == "octagon" then
		local cx, cy = x - width * OCTA_CORNER, y - height * OCTA_CORNER
		return {
			{x, -cy},
			{x, cy},
			{cx, y},
			{-cx, y},
			{-x, cy},
			{-x, -cy},
			{-cx, -y},
			{cx, -y},
		}
	end

	return {{x, -y}, {x, y}, {-x, y}, {-x, -y}}
end

-- from where to where an outline spans at an offset along one axis
function studio.GetSpan(outline, axis, offset)
	local other = 3 - axis
	local low, high = math.huge, -math.huge

	for i, a in ipairs(outline) do
		local b = outline[i % #outline + 1]

		if (a[axis] - offset) * (b[axis] - offset) <= 0 and a[axis] ~= b[axis] then
			local at = a[other] + (b[other] - a[other]) * (offset - a[axis]) / (b[axis] - a[axis])
			low, high = math.min(low, at), math.max(high, at)
		end
	end

	return low, high
end

return studio
