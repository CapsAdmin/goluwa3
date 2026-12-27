local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local sin, cos, sqrt, min, max, pi, floor = math.sin, math.cos, math.sqrt, math.min, math.max, math.pi, math.floor
-- the lower part of a coat or of anything else that is long: one sheet that goes on from the lower edge of the shell it is on,
-- is sewn to that and is simulated. Around the body from one edge of the open front to the other
local skirt = {}
-- how many directions the edge of the shell is looked at in
local AROUND = 720
-- over how many of them to each side the way out is evened out
local EVENED = 40
-- it starts this far above the lower edge of the shell, and this far outside of it, as it hides that
local OVERLAP, OUTSIDE = 0.006, 0.0008

-- where the shell is at a height, from the front edge on the right over the back to the left one: {{x, z, the way out, length}, ...}
local function get_ring(shell, y)
	local middle = shell.Middle(y)
	local halves, layers = shell.Halves, shell.Layers
	local edge = halves and halves.Edge(y) or 0
	local points, length = {}, 0

	for i = 0, AROUND do
		local angle = i / AROUND * 2 * pi
		local dx, dz = cos(angle), sin(angle)
		local field = halves and (dz >= 0 and layers[2] or layers[1]).uncut or shell.Solid
		local r = 0.02

		for _ = 1, 60 do
			r = r - field(middle + dx * r, y, dz * r) * 0.6
		end

		local x, z = middle + dx * r, dz * r

		if not halves or x < middle or (z * (i < AROUND / 2 and 1 or -1)) >= edge then
			local before = points[#points]

			if before then
				length = length + sqrt((x - before[1]) ^ 2 + (z - before[2]) ^ 2)
			end

			points[#points + 1] = {x, z, length}
		end
	end

	-- not into the groove of a seam, or it would hang in a sharp fold from there
	for i, p in ipairs(points) do
		local a, b = points[max(i - EVENED, 1)], points[min(i + EVENED, #points)]
		local tx, tz = b[1] - a[1], b[2] - a[2]
		local l = sqrt(tx * tx + tz * tz)
		p[4], p[5] = tz / l, -tx / l
	end

	return points, length
end

local function get_grid(data, around)
	-- as wide as in the middle of its height
	local wide = around + data.flare * data.length * pi * 0.9
	return max(floor(wide / data.cell + 0.5), 8),
	max(floor(data.length / data.cell + 0.5), 4)
end

-- how many particles it is
function skirt.Count(data, shell)
	local _, around = get_ring(shell, data.y)
	local columns, rows = get_grid(data, around)
	return (columns + 1) * (rows + 1)
end

function skirt.skirt(data, shell, tile)
	local mesh = MeshBuilder.New()
	local points, around = get_ring(shell, data.y)
	local columns, rows = get_grid(data, around)
	local at = 1

	local function read(s)
		local length = s * around
		at = 1

		while at < #points - 1 and points[at + 1][3] < length do
			at = at + 1
		end

		local a, b = points[at], points[at + 1]
		local t = min(max((length - a[3]) / (b[3] - a[3]), 0), 1)
		local nx, nz = a[4] + (b[4] - a[4]) * t, a[5] + (b[5] - a[5]) * t
		local l = sqrt(nx * nx + nz * nz)
		return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, nx / l, nz / l
	end

	local first = mesh:Patch(columns, rows, function(s, t)
		local x, z, nx, nz = read(s)
		local down = t * (data.length + OVERLAP) - OVERLAP
		-- it goes on as the shell ends, and then further out
		local out = OUTSIDE + data.flare * max(down, 0) * min(max(down, 0) / 0.08, 1)
		return x + nx * out,
		data.y - down,
		z + nz * out,
		-s * around / tile * (1 + data.flare * max(down, 0) * 2),
		-down / tile
	end)
	return mesh,
	{
		{
			first = first,
			count = (columns + 1) * (rows + 1),
			columns = columns + 1,
			pinned = 2,
			held = floor(rows * min(data.hold / data.length, 1) + 0.5),
			air = data.air,
		},
	}
end

return skirt
