local trees = import("lua/foliage/trees.lua")
local plants = {}
local cos, sin, pi = math.cos, math.sin, math.pi

function plants.AddEnd(mesh, center, normal, radius, sides)
	local side = trees.perpendicular(normal)
	local other = normal:GetCross(side)
	local first = mesh:GetVertexCount()
	mesh:SetColor(0, 0, 1)
	mesh:Vertex(center.x, center.y, center.z, normal.x, normal.y, normal.z, 0.5, 0.5)

	for s = 0, sides - 1 do
		local a = s / sides * pi * 2
		local p = center + (side * cos(a) + other * sin(a)) * radius
		mesh:Vertex(
			p.x,
			p.y,
			p.z,
			normal.x,
			normal.y,
			normal.z,
			0.5 + cos(a) * 0.5,
			0.5 + sin(a) * 0.5
		)
	end

	for s = 0, sides - 1 do
		mesh:Triangle(first, first + 1 + s, first + 1 + (s + 1) % sides)
	end
end

return plants
