local ffi = require("ffi")
local weld = import("lua/body/weld.lua")
local sqrt, abs = math.sqrt, math.abs
-- how much a cloth is pressed together at each of its vertices, for the wrinkle map of its material
-- (goluwa/render3d/material/wrinkles.lua): along u, between u and v, along v and between v and -u
local wrinkles = {}
-- how far from where two panels meet the cloth folds as much as it can
local SEAM = 0.022

-- from 0 where two panels of the texture meet to 1 away from there. Their wrinkles do not go on into each other, and a
-- seam does hold the cloth
local function get_give(mesh)
	local vertices, indices, count = mesh.vertices, mesh.indices, mesh:GetVertexCount()
	local positions, away = ffi.new("double[?]", count * 3), ffi.new("float[?]", count)

	for i = 0, count - 1 do
		local p = vertices[i].position
		positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2] = p[0], p[1], p[2]
		away[i] = SEAM
	end

	local same = weld(positions, count, 1e-5)

	for i = 0, count - 1 do
		local a, b = vertices[i].uv, vertices[same[i]].uv

		if abs(a[0] - b[0]) + abs(a[1] - b[1]) > 1e-3 then away[same[i]] = 0 end
	end

	-- along the edges, until nothing is nearer than was known
	local changed = true

	while changed do
		changed = false

		for first = 0, mesh:GetIndexCount() - 1, 3 do
			for k = 0, 2 do
				local a, b = same[indices[first + k]], same[indices[first + (k + 1) % 3]]
				local x, y, z = positions[a * 3] - positions[b * 3],
				positions[a * 3 + 1] - positions[b * 3 + 1],
				positions[a * 3 + 2] - positions[b * 3 + 2]
				local length = sqrt(x * x + y * y + z * z)

				if away[a] + length < away[b] - 1e-6 then
					away[b], changed = away[a] + length, true
				elseif away[b] + length < away[a] - 1e-6 then
					away[a], changed = away[b] + length, true
				end
			end
		end
	end

	local give = ffi.new("float[?]", count)

	for i = 0, count - 1 do
		local share = away[same[i]] / SEAM
		give[i] = share * share * (3 - 2 * share)
	end

	return give
end

local function set_flat(mesh)
	for i = 0, mesh:GetVertexCount() - 1 do
		local color = mesh.vertices[i].vertex_color
		color[0], color[1], color[2], color[3] = 0, 0, 0, 0
	end
end

-- for a piece that is stiffened, which lies flat whatever the pose. Returns the same as Apply
function wrinkles.Flatten(mesh)
	set_flat(mesh)
	return ffi.new("float[?]", mesh:GetVertexCount())
end

-- for cloth that has no wrinkles at rest, whose vertices have to say so too. Returns how much each vertex gives way when it is pressed, 0 to 1
function wrinkles.Apply(mesh)
	set_flat(mesh)
	return get_give(mesh)
end

return wrinkles
