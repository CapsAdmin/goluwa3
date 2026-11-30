local Vec3 = import("goluwa/structs/vec3.lua")
local convex_hull = import("goluwa/physics/convex_hull.lua")
local Collision = {}
Collision.__index = Collision
local sqrt, cos, sin, pi = math.sqrt, math.cos, math.sin, math.pi

function Collision.New()
	return setmetatable({pieces = {}}, Collision)
end

function Collision:Points(points)
	self.pieces[#self.pieces + 1] = points
end

function Collision:Box(x, y, z, sx, sy, sz)
	local points = {}

	for _, dx in ipairs{-sx / 2, sx / 2} do
		for _, dy in ipairs{-sy / 2, sy / 2} do
			for _, dz in ipairs{-sz / 2, sz / 2} do
				points[#points + 1] = {x + dx, y + dy, z + dz}
			end
		end
	end

	self:Points(points)
end

function Collision:Tube(a, b, radius)
	local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
	local length = sqrt(dx * dx + dy * dy + dz * dz)
	dx, dy, dz = dx / length, dy / length, dz / length
	local ux, uy, uz = 0, 1, 0

	if math.abs(dy) > 0.9 then ux, uy, uz = 1, 0, 0 end

	local rx, ry, rz = dy * uz - dz * uy, dz * ux - dx * uz, dx * uy - dy * ux
	local rl = sqrt(rx * rx + ry * ry + rz * rz)
	rx, ry, rz = rx / rl, ry / rl, rz / rl
	local fx, fy, fz = dy * rz - dz * ry, dz * rx - dx * rz, dx * ry - dy * rx
	local points = {}

	for _, p in ipairs{a, b} do
		for i = 0, 7 do
			local angle = i / 8 * pi * 2
			local c, s = cos(angle) * radius, sin(angle) * radius
			points[#points + 1] = {p[1] + rx * c + fx * s, p[2] + ry * c + fy * s, p[3] + rz * c + fz * s}
		end
	end

	self:Points(points)
end

function Collision:Path(points, radius)
	for i = 1, #points - 1 do
		self:Tube(points[i], points[i + 1], radius)
	end
end

function Collision:Region(map, u0, u1, v0, v1, depth)
	local points = {}

	for _, u in ipairs{u0, u1} do
		for _, v in ipairs{v0, v1} do
			for _, w in ipairs{0, depth} do
				local x, y, z = map(u, v, w)
				points[#points + 1] = {x, y, z}
			end
		end
	end

	self:Points(points)
end

function Collision:Build(body)
	local children = {}

	for _, points in ipairs(self.pieces) do
		local vertices = {}

		for i, p in ipairs(points) do
			vertices[i] = {pos = Vec3(p[1], p[2], p[3])}
		end

		children[#children + 1] = assert(convex_hull.FromPolygon3D({Vertices = vertices}), "degenerate collision piece")
	end

	return {children = children, body = body}
end

return Collision
