local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
-- a scarf: what goes around the neck, which bends with the body, and its loose ends, which are simulated. shell is what is worn
-- under it (garments.lua), tile the meters of a texture and detail how fine it is
local scarf = {}
local sin, cos, sqrt, min, max, pi = math.sin, math.cos, math.sqrt, math.min, math.max, math.pi
local PREFIX = "ValveBiped.Bip01_"
-- around the neck and around the cloth
local AROUND, ACROSS = 96, 28
-- it lies this deep in what is under it, as cloth gives way
local SUNK = 0.8
-- how far under the head joint its middle can be, or it would cover the mouth
local UNDER_CHIN = 0.025
-- how much of its thickness it is wide, and how much higher the next turn is
local FLAT, RISE = 0.8, 0.95
-- so many points an end has, all of them together: solver.MAX_PARTICLES is the most there can be
local MOST = 1700
-- an end comes out of the wrap in folds: how steep the cloth is in each column of one, as a share of GATHERED in radians, so that no
-- crease is sharp. They are gone after OPENS meters
local FOLD, GATHERED, OPENS = {1, 0, -1, -1, 0, 1}, 1.25, 0.3
-- how far off the body it starts out
local OFF = 0.012

local function gradient(field, x, y, z)
	local e = 0.002
	local nx = field(x + e, y, z) - field(x - e, y, z)
	local ny = field(x, y + e, z) - field(x, y - e, z)
	local nz = field(x, y, z + e) - field(x, y, z - e)
	local l = sqrt(nx * nx + ny * ny + nz * nz) + 1e-12
	return nx / l, ny / l, nz / l
end

-- it does not go into each hollow
local function even_out(values)
	for _ = 1, 40 do
		local out = {}

		for i = 0, AROUND - 1 do
			out[i] = (values[(i - 1) % AROUND] + values[i] * 2 + values[(i + 1) % AROUND]) / 4
		end

		values = out
	end

	return values
end

-- the middle of each turn by the angle around the neck, 0 is in front: {{x, y, z}, ...}
local function get_turns(data, shell)
	local body, solid = shell.Body, shell.Solid
	local middle, J = body.NeckMiddle, body.Joints
	local radius = data.thickness
	local highest = J.head[2] - UNDER_CHIN
	local turns = {}

	for turn = 1, data.turns do
		local heights, reaches = {}, {}
		local lower = turns[turn - 1]

		for i = 0, AROUND - 1 do
			local angle = i / AROUND * 2 * pi
			local c, s = cos(angle), sin(angle)
			local neck = 0.2

			for _ = 1, 40 do
				neck = neck - body.Neck(middle[1] + c * neck, middle[2], math.abs(s * neck)) * 0.7
			end

			-- the lower ones are wider, and all are in front
			local share = (data.turns - turn) / max(data.turns - 1, 1)
			reaches[i] = neck + radius * (
					FLAT * 0.8 + 0.5 * share
				) + data.room + data.slack * (
					0.5 + share
				) * max(c, 0) ^ 2
			local y

			if lower then
				-- on the last one, as far up as there is neck, and around what is there
				y = min(lower[i][2] + radius * RISE, highest)

				for _ = 1, 30 do
					local short = radius * SUNK - solid(middle[1] + c * reaches[i], y, s * reaches[i])

					if short < 1e-4 then break end

					reaches[i] = reaches[i] + short
				end
			else
				-- it is let down until it lies on something
				local x, z = middle[1] + c * reaches[i], s * reaches[i]
				y = highest

				for _ = 1, 60 do
					local d = solid(x, y, z) - radius * SUNK

					if d < 1e-4 or y < J.neck[2] - 0.12 then break end

					y = y - max(d * 0.6, 1e-4)
				end
			end

			heights[i] = y
		end

		heights, reaches = even_out(heights), even_out(reaches)
		local points = {}

		for i = 0, AROUND - 1 do
			local angle = i / AROUND * 2 * pi
			points[i] = {middle[1] + cos(angle) * reaches[i], heights[i], sin(angle) * reaches[i]}
		end

		turns[turn] = points
	end

	return turns
end

-- how far out the cloth is around its middle: soft folds that wind along it
local function get_fold(turn, along, across, depth)
	local out = 0.55 * sin(across * 3 + along * 2 + turn * 1.7) + 0.35 * sin(across * 5 - along * 3 + turn * 2.9) + 0.25 * sin(across * 8 + along * 4 + turn)
	-- round on the outside and sharp in the creases
	return 1 + depth * (1 - 2 * math.abs(out))
end

function scarf.scarf(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	local columns, rows = max(math.floor(ACROSS * detail), 8), max(math.floor(AROUND * detail), 24)

	for turn, points in ipairs(get_turns(data, shell)) do
		local first = mesh:GetVertexCount()

		local function read(at, k)
			local i = math.floor(at)
			local t = at - i
			return points[i % AROUND][k] * (1 - t) + points[(i + 1) % AROUND][k] * t
		end

		mesh:Patch(columns, rows, function(s, t)
			local across, along, at = s * 2 * pi, t * 2 * pi, t * AROUND
			local x, y, z = read(at, 1), read(at, 2), read(at, 3)
			local size = data.thickness * get_fold(turn, along, across, data.folds)
			local out, up = cos(across) * size * FLAT, sin(across) * size
			return x + cos(along) * out,
			y + up,
			z + sin(along) * out,
			s * 2 * pi * data.thickness / tile,
			t * 2 * pi * 0.09 / tile
		end)

		mesh:WeldNormals(first)
	end

	return mesh
end

-- how many particles its ends are
function scarf.Count(data)
	local area = 0

	for _, tail in ipairs(data.tails) do
		area = area + tail[2] * tail[3]
	end

	return min(area / data.cell ^ 2 * 1.15, MOST)
end

-- also returns what of it is simulated, for each end: its first vertex and how many it has, those that are pinned, the place they
-- are at and the bones they go with
function scarf.tails(data, shell, tile, detail)
	local mesh, cloth = MeshBuilder.New(), {}
	local solid, body = shell.Solid, shell.Body
	local turns = get_turns(data, shell)
	local lowest = turns[1]
	local area = 0

	for _, tail in ipairs(data.tails) do
		area = area + tail[2] * tail[3]
	end

	local cell = max(data.cell, sqrt(area / MOST))

	for _, tail in ipairs(data.tails) do
		local angle, length, width = tail[1] / 180 * pi, tail[2], tail[3]
		local c, s = cos(angle), sin(angle)
		local columns = max(math.floor(width / cell / #FOLD + 0.5), 1) * #FOLD
		local rows = max(math.floor(length / cell + 0.5), 4)
		local across, step = width / columns, length / rows
		local root = lowest[math.floor(angle / (2 * pi) * AROUND + 0.5) % AROUND]
		-- out of the folds, and down over what is under it
		local path = {[0] = root}
		local x, y, z = root[1], root[2], root[3]

		for i = 1, rows do
			local down = min(0.5 + i * step / (data.thickness * 4), 1)
			local tx, ty, tz = c * (1 - down), -down, s * (1 - down)
			local nx, ny, nz = x + tx * step, y + ty * step, z + tz * step
			local d = solid(nx, ny, nz) - OFF - max(1 - i * step / 0.06, 0) * data.thickness * 0.5

			if d < 0 then
				local gx, gy, gz = gradient(solid, nx, ny, nz)
				nx, ny, nz = nx - gx * d, ny - gy * d, nz - gz * d
			end

			local dx, dy, dz = nx - x, ny - y, nz - z
			local l = step / max(sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
			x, y, z = x + dx * l, y + dy * l, z + dz * l
			path[i] = {x, y, z}
		end

		local first = mesh:Patch(columns, rows, function(u, v)
			local i = min(math.floor(v * rows), rows - 1)
			local t = v * rows - i
			local a, b = path[i], path[i + 1]
			local opened = min(v * length / OPENS, 1)
			local steep = GATHERED * (1 - opened * opened * (3 - 2 * opened))
			local side, fold, wide = 0, 0, 0

			for k = 1, columns do
				local angle = FOLD[(k - 1) % #FOLD + 1] * steep
				-- how much of the column is before u
				local part = min(max(u * columns - k + 1, 0), 1) * across
				side, fold = side + cos(angle) * part, fold + sin(angle) * part
				wide = wide + cos(angle) * across
			end

			side = side - wide / 2
			return a[1] + (b[1] - a[1]) * t - s * side + c * fold,
			a[2] + (b[2] - a[2]) * t,
			a[3] + (b[3] - a[3]) * t + c * side + s * fold,
			u * width / tile,
			v * length / tile
		end)
		local pins, bones = {}, {}

		-- two rows, so that it also has a direction
		for i = first, first + columns * 2 + 1 do
			pins[#pins + 1] = i
		end

		body.AddWeights(
			function(name, weight)
				if weight > 0 then bones[name] = (bones[name] or 0) + weight end
			end,
			root[1],
			root[2],
			root[3]
		)

		local own, total = {}, 0

		for name, weight in pairs(bones) do
			own[#own + 1] = {PREFIX .. name, weight}
			total = total + weight
		end

		for _, bone in ipairs(own) do
			bone[2] = bone[2] / total
		end

		cloth[#cloth + 1] = {
			first = first,
			count = mesh:GetVertexCount() - first,
			root = {root[1], root[2], root[3]},
			pins = pins,
			bones = own,
		}
	end

	return mesh, cloth
end

return scarf
