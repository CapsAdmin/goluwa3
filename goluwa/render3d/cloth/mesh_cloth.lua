local model_file = import("goluwa/render3d/model/file.lua")
local solver = import("goluwa/render3d/cloth/solver.lua")
local mesh_cloth = {}
mesh_cloth.DEFAULTS = {
	substep = 1 / 360,
	iterations = 1,
	damping = 0.3,
	stretch = 0,
	bend = 2e-3,
	rope_bend = 2e-4,
	pressure = 4,
	density = 0.15,
	rope_density = 1150,
	skin = 0.15,
	thickness = 0.01,
	friction = 0.5,
	turbulence = 0.25,
	pin_radius = 1e-3,
	prewarm = 1,
}
local AIR_DENSITY = 1.2
local CYLINDER_DRAG = 1.2

local function weld_key(x, y, z)
	return string.format("%.4f %.4f %.4f", x, y, z)
end

local function add_constraint(list, a, b, min, max, compliance)
	local o = #list
	list[o + 1], list[o + 2], list[o + 3], list[o + 4], list[o + 5] = a, b, min, max, compliance
end

local function distance(rest, a, b)
	local dx = rest[a * 3 + 1] - rest[b * 3 + 1]
	local dy = rest[a * 3 + 2] - rest[b * 3 + 2]
	local dz = rest[a * 3 + 3] - rest[b * 3 + 3]
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- spec (from a model's parts.cloth): sheets = {part, ...} whose welded vertices are particles, ropes = {{part = i, points = {{x, y, z}, ...}, radius = r}}
-- whose vertices ride a chain of particles at the points, pins = {{x, y, z}, ...} fixed particles, stitches = {{x, y, z}, ...} particles tied
-- to the two nearest rope particles, air[part] = how much of the wind and the drag a sheet feels (1), and any of DEFAULTS. One that is worn has pins with bones and capsules, see followers.lua. polygons[part] are the model's resting polygons
function mesh_cloth.Build(spec, polygons)
	local settings = setmetatable({}, {__index = mesh_cloth.DEFAULTS})

	for key, value in pairs(spec) do
		settings[key] = value
	end

	local rest, inv_mass = {}, {}
	local count = 0
	local welded = {}
	local triangles = {}
	local constraints = {}
	local outputs = {}
	local parts = {}
	local rope_particles = {}
	local mass, drag, attraction = {}, {}, {}

	local function add_particle(x, y, z)
		rest[count * 3 + 1], rest[count * 3 + 2], rest[count * 3 + 3] = x, y, z
		inv_mass[count + 1] = 1
		mass[count + 1] = 0
		drag[count + 1] = 1
		attraction[count + 1] = 0
		count = count + 1
		return count - 1
	end

	local sheet_vertex_particles = {}

	for _, part in ipairs(spec.sheets or {}) do
		local geometry = assert(model_file.GetGeometry(polygons[part]))
		local vertices = geometry.vertices
		local map = {}
		local air = spec.air and spec.air[part] or 1

		for v = 0, geometry.vertex_count - 1 do
			local p = vertices[v].position
			local key = weld_key(p[0], p[1], p[2])
			local particle = welded[key]

			if not particle then
				particle = add_particle(p[0], p[1], p[2])
				welded[key] = particle
				drag[particle + 1] = air
			end

			map[v] = particle
		end

		local indices = geometry.indices

		for i = 0, geometry.index_count - 3, 3 do
			local a, b, c = map[indices[i]], map[indices[i + 1]], map[indices[i + 2]]

			if a ~= b and b ~= c and a ~= c then
				triangles[#triangles + 1] = a
				triangles[#triangles + 1] = b
				triangles[#triangles + 1] = c
			end
		end

		sheet_vertex_particles[part] = {map = map, geometry = geometry}
	end

	do
		local edges = {}
		local opposite = {}

		local function edge_key(a, b)
			return a < b and a * 65536 + b or b * 65536 + a
		end

		for t = 0, #triangles / 3 - 1 do
			for corner = 0, 2 do
				local a = triangles[t * 3 + corner + 1]
				local b = triangles[t * 3 + (corner + 1) % 3 + 1]
				local c = triangles[t * 3 + (corner + 2) % 3 + 1]
				local key = edge_key(a, b)

				if not edges[key] then
					edges[key] = true
					add_constraint(constraints, a, b, distance(rest, a, b), distance(rest, a, b), settings.stretch)
				end

				if opposite[key] then
					local d = opposite[key]

					if d ~= c then
						add_constraint(constraints, c, d, distance(rest, c, d), distance(rest, c, d), settings.bend)
					end
				else
					opposite[key] = c
				end
			end
		end
	end

	for t = 0, #triangles / 3 - 1 do
		local a, b, c = triangles[t * 3 + 1], triangles[t * 3 + 2], triangles[t * 3 + 3]
		local ux, uy, uz = rest[b * 3 + 1] - rest[a * 3 + 1],
		rest[b * 3 + 2] - rest[a * 3 + 2],
		rest[b * 3 + 3] - rest[a * 3 + 3]
		local vx, vy, vz = rest[c * 3 + 1] - rest[a * 3 + 1],
		rest[c * 3 + 2] - rest[a * 3 + 2],
		rest[c * 3 + 3] - rest[a * 3 + 3]
		local share = math.sqrt((uy * vz - uz * vy) ^ 2 + (uz * vx - ux * vz) ^ 2 + (ux * vy - uy * vx) ^ 2) / 6 * settings.density
		mass[a + 1], mass[b + 1], mass[c + 1] = mass[a + 1] + share, mass[b + 1] + share, mass[c + 1] + share
	end

	for _, rope in ipairs(spec.ropes or {}) do
		local chain = {}
		local arc = {0}
		local linear_density = math.pi * rope.radius ^ 2 * settings.rope_density

		for i, point in ipairs(rope.points) do
			chain[i] = add_particle(point[1], point[2], point[3])
			rope_particles[#rope_particles + 1] = chain[i]
			drag[chain[i] + 1] = AIR_DENSITY * CYLINDER_DRAG * rope.radius / linear_density / settings.pressure

			if i > 1 then
				local d = distance(rest, chain[i - 1], chain[i])
				add_constraint(constraints, chain[i - 1], chain[i], d, d, settings.stretch)
				arc[i] = arc[i - 1] + d
				mass[chain[i - 1] + 1] = mass[chain[i - 1] + 1] + linear_density * d / 2
				mass[chain[i] + 1] = mass[chain[i] + 1] + linear_density * d / 2
			end

			if i > 2 then
				local d = distance(rest, chain[i - 2], chain[i])
				add_constraint(constraints, chain[i - 2], chain[i], d, d, settings.rope_bend)
			end
		end

		-- links that only cap the distance at the arc length between them, at doubling spans, so the rope's length holds in one pass
		local span = 4

		while span < #chain do
			for i = 1, #chain - span do
				add_constraint(constraints, chain[i], chain[i + span], 0, arc[i + span] - arc[i], 0)
			end

			span = span * 2
		end

		parts[rope.part] = {rope = chain}
	end

	local pins = {}

	for _, pin in ipairs(spec.pins or {}) do
		for i = 0, count - 1 do
			local dx, dy, dz = rest[i * 3 + 1] - pin[1], rest[i * 3 + 2] - pin[2], rest[i * 3 + 3] - pin[3]

			if dx * dx + dy * dy + dz * dz <= settings.pin_radius * settings.pin_radius then
				-- one with a pull is free, but drawn there: by that much of the way in a 60th of a second
				if pin.pull then
					attraction[i + 1] = pin.pull
				else
					inv_mass[i + 1] = 0
				end

				pins[i] = pin
			end
		end
	end

	do
		local total, free = 0, 0

		for i = 1, count do
			if inv_mass[i] > 0 then total, free = total + mass[i], free + 1 end
		end

		for i = 1, count do
			if inv_mass[i] > 0 then inv_mass[i] = total / free / mass[i] end
		end
	end

	for _, point in ipairs(spec.stitches or {}) do
		for i = 0, count - 1 do
			local dx, dy, dz = rest[i * 3 + 1] - point[1], rest[i * 3 + 2] - point[2], rest[i * 3 + 3] - point[3]

			if dx * dx + dy * dy + dz * dz <= settings.pin_radius * settings.pin_radius then
				local best, best_distance, second, second_distance = nil, math.huge, nil, math.huge

				for _, r in ipairs(rope_particles) do
					local d = distance(rest, i, r)

					if d < best_distance then
						second, second_distance = best, best_distance
						best, best_distance = r, d
					elseif d < second_distance then
						second, second_distance = r, d
					end
				end

				add_constraint(constraints, best, i, best_distance, best_distance, 0)
				add_constraint(constraints, second, i, second_distance, second_distance, 0)
			end
		end
	end

	-- the pin that each particle hangs from
	local anchor = {}

	do
		local neighbours = {}

		for i = 0, count - 1 do
			neighbours[i] = {}
		end

		for k = 0, #constraints / 5 - 1 do
			if constraints[k * 5 + 5] == 0 then
				local a, b = constraints[k * 5 + 1], constraints[k * 5 + 2]
				local list = neighbours[a]
				list[#list + 1] = b
				list = neighbours[b]
				list[#list + 1] = a
			end
		end

		local geodesic, done, on_rope = {}, {}, {}

		-- a rope pinned at both ends pulled against tethers to either end is held straight from each pin into a v, so tethers do not run through ropes
		for _, r in ipairs(rope_particles) do
			on_rope[r] = true
		end

		for i = 0, count - 1 do
			if inv_mass[i + 1] == 0 and not on_rope[i] then
				geodesic[i] = 0
				anchor[i] = i
			else
				geodesic[i] = math.huge
			end
		end

		for _ = 1, count do
			local best, best_distance = nil, math.huge

			for i = 0, count - 1 do
				if not done[i] and geodesic[i] < best_distance then
					best, best_distance = i, geodesic[i]
				end
			end

			if not best then break end

			done[best] = true

			for _, other in ipairs(neighbours[best]) do
				local d = best_distance + distance(rest, best, other)

				if d < geodesic[other] and not on_rope[other] then
					geodesic[other] = d
					anchor[other] = anchor[best]
				end
			end
		end

		for i = 0, count - 1 do
			if inv_mass[i + 1] > 0 and anchor[i] then
				add_constraint(constraints, anchor[i], i, 0, geodesic[i], 0)
			end
		end
	end

	local normals = {}

	for i = 0, count - 1 do
		normals[i] = {0, 0, 0}
	end

	for t = 0, #triangles / 3 - 1 do
		local a, b, c = triangles[t * 3 + 1], triangles[t * 3 + 2], triangles[t * 3 + 3]
		local ux, uy, uz = rest[b * 3 + 1] - rest[a * 3 + 1],
		rest[b * 3 + 2] - rest[a * 3 + 2],
		rest[b * 3 + 3] - rest[a * 3 + 3]
		local vx, vy, vz = rest[c * 3 + 1] - rest[a * 3 + 1],
		rest[c * 3 + 2] - rest[a * 3 + 2],
		rest[c * 3 + 3] - rest[a * 3 + 3]
		local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx

		for _, p in ipairs{a, b, c} do
			local n = normals[p]
			n[1], n[2], n[3] = n[1] + nx, n[2] + ny, n[3] + nz
		end
	end

	local output_parts = {}

	for _, part in ipairs(spec.sheets or {}) do
		local sheet = sheet_vertex_particles[part]
		local vertices = sheet.geometry.vertices
		local list = {}

		for v = 0, sheet.geometry.vertex_count - 1 do
			local particle = sheet.map[v]
			local n = normals[particle]
			local vn = vertices[v].normal
			list[#list + 1] = particle
			list[#list + 1] = -1
			list[#list + 1] = -1
			list[#list + 1] = (n[1] * vn[0] + n[2] * vn[1] + n[3] * vn[2]) >= 0 and 1 or -1
		end

		outputs[#outputs + 1] = list
		output_parts[#output_parts + 1] = part
	end

	for _, rope in ipairs(spec.ropes or {}) do
		local chain = parts[rope.part].rope
		local geometry = assert(model_file.GetGeometry(polygons[rope.part]))
		local vertices = geometry.vertices
		local list = {}

		for v = 0, geometry.vertex_count - 1 do
			local p = vertices[v].position
			local best, best_distance = 1, math.huge

			for i, particle in ipairs(chain) do
				local dx = rest[particle * 3 + 1] - p[0]
				local dy = rest[particle * 3 + 2] - p[1]
				local dz = rest[particle * 3 + 3] - p[2]
				local d = dx * dx + dy * dy + dz * dz

				if d < best_distance then best, best_distance = i, d end
			end

			list[#list + 1] = chain[best]
			list[#list + 1] = chain[math.max(best - 1, 1)]
			list[#list + 1] = chain[math.min(best + 1, #chain)]
			list[#list + 1] = 1
		end

		outputs[#outputs + 1] = list
		output_parts[#output_parts + 1] = rope.part
	end

	local min_x, min_y, min_z, max_x, max_y, max_z = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge

	for i = 0, count - 1 do
		local x, y, z = rest[i * 3 + 1], rest[i * 3 + 2], rest[i * 3 + 3]
		min_x, min_y, min_z = math.min(min_x, x), math.min(min_y, y), math.min(min_z, z)
		max_x, max_y, max_z = math.max(max_x, x), math.max(max_y, y), math.max(max_z, z)
	end

	local description = solver.NewDescription{
		particles = count,
		rest = rest,
		inv_mass = inv_mass,
		drag = drag,
		attraction = attraction,
		constraints = constraints,
		triangles = triangles,
		outputs = outputs,
		substep = settings.substep,
		iterations = settings.iterations,
		damping = settings.damping,
		pressure = settings.pressure,
		skin = settings.skin,
		thickness = settings.thickness,
		friction = settings.friction,
		turbulence = settings.turbulence,
	}
	description.output_parts = output_parts
	-- what goes with bones, see followers.lua
	description.pins, description.capsules = pins, spec.capsules
	description.rest, description.anchors = rest, anchor
	description.prewarm = settings.prewarm
	description.rest_bounds = {min_x, min_y, min_z, max_x, max_y, max_z}
	return description
end

return mesh_cloth
