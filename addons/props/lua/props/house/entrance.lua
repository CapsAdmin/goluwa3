local entrance = {}
local TREAD = 0.3

-- the pieces of [x0, x1] under each band of `finish` ({{material, share}, ...}) laid across the whole entrance
local function bands(finish, half, x0, x1)
	local total = 0

	for _, band in ipairs(finish) do
		total = total + band[2]
	end

	local out = {}
	local at = -half

	for _, band in ipairs(finish) do
		local width = band[2] / total * half * 2
		local a, b = math.max(at, x0), math.min(at + width, x1)

		if b > a then out[#out + 1] = {a, b, band[1]} end

		at = at + width
	end

	return out
end

-- steps from the sidewalk up to the floor between x0 and x1, `treads` their depths from the outermost in
local function steps(h, finish, x0, x1, treads)
	local half, rise = h.inner / 2, h.config.plinth
	local z = 0

	for k = #treads, 1, -1 do
		local front = z - treads[k]
		local y = k * rise / #treads

		for _, piece in ipairs(bands(finish, half, x0, x1)) do
			h.Mesh(piece[3]):Box(
				(piece[1] + piece[2]) / 2,
				y / 2,
				(front + z) / 2,
				piece[2] - piece[1],
				y,
				z - front,
				0.004,
				h.config.tile
			)
		end

		h.collision:Box((x0 + x1) / 2, y / 2, (front + z) / 2, x1 - x0, y, z - front)
		z = front
	end
end

-- a slope rising from the sidewalk `run` in front of the house to the floor, with a lip at its foot
local function wedge(h, mesh, x0, x1, run)
	local rise = h.config.plinth
	local profile = {{0, 0}, {0, 0.015}, {run, rise}, {run, 0}}

	local function map(u, v, w)
		return x0 + w, v, u - run
	end

	mesh:Slab({profile}, x1 - x0, map, h.config.tile)
	local points = {}

	for _, p in ipairs(profile) do
		for _, w in ipairs{0, x1 - x0} do
			points[#points + 1] = {map(p[1], p[2], w)}
		end
	end

	h.collision:Points(points)
end

-- builds the entrance in front of the ground floor and returns where loose ramps go: {x, width, run, rise, kind, z} with
-- the ramp's top end at z, kind "gap" for a ramp filling a gap left in the steps, "steps" for one resting on their nosings
function entrance.Add(h, kind, finish)
	local config, rng = h.config, h.rng:Fork("entrance")
	local half, rise = h.inner / 2, config.plinth
	local treads = {}

	for k = 1, config.steps do
		treads[k] = TREAD
	end

	local spots = {}

	if kind == "steps" then
		steps(h, finish, -half, half, treads)
		local width = rng:Range(0.5, 0.7)
		local n = #treads
		local slope = rise / n / TREAD
		local foot, top = -(n + 1) * TREAD, -TREAD + 0.1
		spots[1] = {
			rng:Range(-half + width, half - width),
			width,
			top - foot,
			rise + 0.1 * slope,
			"steps",
			top,
		}
	elseif kind == "steps_gap" then
		local side = rng:Sign()
		local gap = config.ramp

		if side > 0 then
			steps(h, finish, -half, half - gap, treads)
		else
			steps(h, finish, -half + gap, half, treads)
		end

		spots[1] = {side * (half - gap / 2), gap, 0.9, rise, "gap", 0}
	elseif kind == "ramp_steps" then
		local width = math.min(rng:Range(1.1, 1.6), half)
		local x = rng:Range(-1, 1) * (half - width / 2) * 0.4
		steps(h, finish, -half, x - width / 2, treads)
		steps(h, finish, x + width / 2, half, treads)
		wedge(
			h,
			h.Mesh("concrete_grey"),
			x - width / 2,
			x + width / 2,
			#treads * TREAD + rng:Range(0.2, 0.6)
		)
	elseif kind == "apron" then
		local run = rng:Range(0.6, 0.9)

		for _, piece in ipairs(bands(finish, half, -half, half)) do
			wedge(h, h.Mesh(piece[3]), piece[1], piece[2], run)
		end
	else
		assert(kind == "platform", "unknown entrance " .. tostring(kind))
		steps(h, finish, -half, half, {TREAD, rng:Range(0.8, 1.2)})
	end

	return spots
end

return entrance
