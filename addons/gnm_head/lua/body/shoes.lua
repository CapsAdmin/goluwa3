local ffi = require("ffi")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local body_shape = import("lua/body/shape.lua")
-- shoes are not made on a body as other clothes are, but go onto the feet of whoever wears them, as long and as wide as those
local shoes = {}
-- how much room there is in a shoe behind the heel, in front of the toes and at each side, and what of a shoe is over its sole
local HEEL, TOES, SIDE, SOLE = 0.007, 0.025, 0.0015, 0.03
-- what is lower than this is a foot
local FOOT = 0.09
-- the box around the right foot of somebody: from and to along x and z
local function get_foot(points, count)
	local box = {math.huge, -math.huge, math.huge, -math.huge}

	for i = 0, count - 1 do
		local p = points[i]

		if p.y < FOOT and p.z > 0 then
			box[1], box[2] = math.min(box[1], p.x), math.max(box[2], p.x)
			box[3], box[4] = math.min(box[3], p.z), math.max(box[4], p.z)
		end
	end

	return box
end

-- the box of the foot that the shoes among some clothes are made for, nil without any. Each of the clothes has mesh, and attached or cloth if it is none
function shoes.Get(clothes)
	local box, scale = {math.huge, -math.huge, math.huge, -math.huge}, body_shape.Scale

	for _, piece in ipairs(clothes) do
		if not piece.attached and not piece.cloth then
			local vertices = piece.mesh.packed.vertices

			for i = 0, piece.mesh.packed.vertex_count - 1 do
				local p = vertices[i].position

				if p[1] / scale > SOLE and p[2] > 0 then
					box[1], box[2] = math.min(box[1], p[0] / scale), math.max(box[2], p[0] / scale)
					box[3], box[4] = math.min(box[3], p[2] / scale), math.max(box[4], p[2] / scale)
				end
			end
		end
	end

	if box[1] == math.huge then return end

	return {box[1] + HEEL, box[2] - TOES, box[3] + SIDE, box[4] - SIDE}
end

-- a place along one axis from one box to another
local function move(at, from, to, first)
	return to[first] + (
			at - from[first]
		) * (
			to[first + 1] - to[first]
		) / (
			from[first + 1] - from[first]
		)
end

-- where a place at the foot of a body is in the shoes as they were made, as function(x, y, z) that returns x and z. positions are the points of the body
function shoes.GetPlacer(shoe, positions, count)
	local foot = get_foot(positions, count)
	return function(x, y, z)
		if y >= FOOT then return x, z end

		return move(x, foot, shoe, 1), move(math.abs(z), foot, shoe, 3) * (z < 0 and -1 or 1)
	end
end

-- a mesh of shoes on the feet of somebody with these points
function shoes.Move(mesh, from, positions, count)
	local to = get_foot(positions, count)
	local packed, scale = mesh.packed, body_shape.Scale
	local vertices = vertex_layout.ArrayType(packed.vertex_count)
	ffi.copy(vertices, packed.vertices, packed.vertex_count * vertex_layout.Stride)
	local along = (to[2] - to[1]) / (from[2] - from[1])
	local across = (to[4] - to[3]) / (from[4] - from[3])

	for i = 0, packed.vertex_count - 1 do
		local vertex = vertices[i]
		local p, n, t = vertex.position, vertex.normal, vertex.tangent
		local side = p[2] < 0 and -1 or 1
		p[0] = move(p[0] / scale, from, to, 1) * scale
		p[2] = move(p[2] * side / scale, from, to, 3) * side * scale
		local x, y, z = n[0] / along, n[1], n[2] / across
		local length = math.sqrt(x * x + y * y + z * z)
		n[0], n[1], n[2] = x / length, y / length, z / length
		x, y, z = t[0] * along, t[1], t[2] * across
		length = math.sqrt(x * x + y * y + z * z)
		t[0], t[1], t[2] = x / length, y / length, z / length
	end

	local out = Polygon3D.New()
	out:UploadVertexArray(vertices, packed.vertex_count, packed.indices, packed.index_count, true)
	out:SetName(mesh:GetName())
	out.Skin = mesh.Skin
	return out
end

return shoes
