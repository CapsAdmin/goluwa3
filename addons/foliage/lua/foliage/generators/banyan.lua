local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local anchors = import("lua/foliage/anchors.lua")
local banyan = {}
local cos, sin, rad, max, min, sqrt, exp, log, abs, floor, ceil, pi = math.cos,
math.sin,
math.rad,
math.max,
math.min,
math.sqrt,
math.exp,
math.log,
math.abs,
math.floor,
math.ceil,
math.pi
local TAU = pi * 2
local UP = Vec3(0, 1, 0)

local function rigid()
	return 1
end

local function point_stiffness(point)
	return point.stiffness
end

local function smoothstep(a, b, x)
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

local function wrap_angle(a)
	return (a + pi) % TAU - pi
end

local function axis_at(axis, h)
	if h <= axis[1].y then return axis[1].x, axis[1].z end

	for i = 2, #axis do
		local b = axis[i]

		if h <= b.y then
			local a = axis[i - 1]
			local k = (h - a.y) / (b.y - a.y)
			return a.x + (b.x - a.x) * k, a.z + (b.z - a.z) * k
		end
	end

	return axis[#axis].x, axis[#axis].z
end

local function strand_at(strand, h, core)
	local theta = strand.angle + strand.twist * h + strand.wobble * sin(h * strand.wobble_freq + strand.wobble_phase)
	local d = core * strand.depth
	local r = strand.radius

	if h < strand.foot_height then
		local f = (strand.foot_height - h) / strand.foot_height
		d = d + strand.foot_length * f ^ strand.foot_power
		theta = theta + strand.foot_swing * f * f
		r = r + (strand.foot_radius - r) * min(f, 1)
	end

	if strand.top_angle and h > strand.top_start then
		local k = smoothstep(strand.top_start, strand.top_end, h)
		theta = theta + wrap_angle(strand.top_angle - theta) * k
		d = d + (strand.top_depth - d) * k
		r = r + (strand.top_radius - r) * k
	end

	return theta, d, r
end

local function column_core(column, h)
	return column.core * (
			1 + column.core_flare * exp(-max(h, 0) / column.core_flare_height)
		)
end

function banyan.AddColumn(mesh, column)
	local first_vertex, first_index = mesh:GetVertexCount(), mesh:GetIndexCount()
	local sides = column.sides
	local strands = column.strands
	local heights = {}
	local h = column.bottom

	while h < column.top do
		heights[#heights + 1] = h
		h = h + column.ring_step * (1 + max(h, 0) * column.ring_growth)
	end

	heights[#heights + 1] = column.top
	local u_repeat = max(1, floor(TAU * column.radius / column.tile + 0.5))
	local thetas, depths, radii, webs, values = {}, {}, {}, {}, {}
	local previous, v = {}, {}
	local rings = {}

	for ring, h in ipairs(heights) do
		local cx, cz = axis_at(column.axis, h)
		local core = column_core(column, h)
		local dome = 1

		if h > column.dome_start then
			local k = min((h - column.dome_start) / (column.top - column.dome_start), 1)
			dome = sqrt(max(1 - k * k, 0))
		end

		local foot = smoothstep(column.foot_web_height, 0, h)

		for i, strand in ipairs(strands) do
			thetas[i], depths[i], radii[i] = strand_at(strand, h, core)
			webs[i] = strand.web + (column.foot_web - strand.web) * foot
		end

		local xs, zs = {}, {}

		for a = 0, sides do
			local phi = a / sides * TAU
			local count, highest = 1, core
			values[1] = core

			for i = 1, #strands do
				local d, r = depths[i], radii[i]
				local delta = wrap_angle(phi - thetas[i])
				local c = cos(delta)
				local p = abs(d * sin(delta))
				local e

				if p < r and (c > 0 or d < r) then
					e = d * c + sqrt(r * r - p * p)
				elseif c > 0 then
					e = d * c - webs[i] * (p - r)
				end

				if e then
					count = count + 1
					values[count] = e

					if e > highest then highest = e end
				end
			end

			local sum = 0

			for i = 1, count do
				sum = sum + exp((values[i] - highest) / column.smooth)
			end

			local radius = (highest + column.smooth * log(sum)) * dome
			xs[a], zs[a] = cx + cos(phi) * radius, cz + sin(phi) * radius
		end

		local first = mesh:GetVertexCount()
		local y = h

		for a = 0, sides do
			if ring > 1 then
				local p = previous[a]
				local dx, dy, dz = xs[a] - p[1], y - p[2], zs[a] - p[3]
				v[a] = v[a] + sqrt(dx * dx + dy * dy + dz * dz) / column.tile
			else
				v[a] = 0
			end

			previous[a] = {xs[a], y, zs[a]}
			mesh:Vertex(
				xs[a],
				y,
				zs[a],
				xs[a] - cx,
				0,
				zs[a] - cz,
				a / sides * u_repeat,
				v[a]
			)
		end

		rings[ring] = first
	end

	for ring = 1, #rings - 1 do
		local a, b = rings[ring], rings[ring + 1]

		for side = 0, sides - 1 do
			mesh:Quad(a + side, b + side, b + side + 1, a + side + 1)
		end
	end

	mesh:BuildNormals(first_vertex, first_index)
	mesh:WeldNormals(first_vertex)
end

local function new_strand(rng, angle, spec, scale)
	return {
		angle = angle,
		twist = rad(rng:Pick(spec.twist)),
		wobble = rad(rng:Pick(spec.wobble)),
		wobble_freq = rng:Range(0.5, 1.5),
		wobble_phase = rng:Next() * TAU,
		depth = rng:Pick(spec.depth),
		radius = rng:Pick(spec.radius) * scale,
		web = rng:Pick(spec.web),
		foot_height = rng:Pick(spec.foot_height),
		foot_length = rng:Pick(spec.foot_length) * scale,
		foot_power = rng:Pick(spec.foot_power),
		foot_swing = rad(rng:Range(-1, 1) * spec.foot_swing),
		foot_radius = rng:Pick(spec.radius) * rng:Pick(spec.foot_radius) * scale,
	}
end

local function surface_root(wood, rng, config, start, out, radius, length, depth)
	local segments = max(3, ceil(length / 0.2))
	local points = {}
	local dir = out
	local pos = start
	local rise_phase = rng:Next() * TAU
	local rise_freq = rng:Range(0.8, 2)
	local split = depth < 2 and rng:Next() < config.surface_root_split and rng:Range(0.25, 0.7)

	for i = 0, segments do
		local t = i / segments
		local r = radius * (1 - 0.65 * t)
		local rise = 0.25 * sin(t * length * rise_freq + rise_phase) - 0.1 - 0.4 * t
		points[i + 1] = {pos = Vec3(pos.x, r * rise, pos.z), radius = r, t = t, reach = 0}

		if split and t >= split then
			local side = rng:Sign()
			surface_root(
				wood,
				rng,
				config,
				pos,
				dir:GetRotated(UP, side * rad(rng:Range(25, 55))),
				r * 0.75,
				length * (1 - t) * rng:Range(0.6, 1.1),
				depth + 1
			)
			dir = dir:GetRotated(UP, -side * rad(rng:Range(5, 20)))
			split = false
		end

		if i < segments then
			pos = pos + dir * (length / segments)
			dir = dir:GetRotated(UP, rng:Gaussian() * rad(config.surface_root_meander))
		end
	end

	trees.AddTube(wood, points, 7, config.bark_tile, 0, rigid, true)
end

local function add_rootlets(wood, rng, config, base, out, radius)
	for _ = 1, rng:Int(config.rootlets[1], config.rootlets[2]) do
		local dir = out:GetRotated(UP, rng:Range(-1, 1) * rad(50))
		local length = rng:Pick(config.rootlet_length)
		local points = {}
		local pos = Vec3(base.x, 0.05, base.z)

		for i = 0, 4 do
			local t = i / 4
			local r = radius * rng:Range(0.4, 0.7) * (1 - 0.7 * t)
			points[i + 1] = {pos = Vec3(pos.x, r * (0.3 - t), pos.z), radius = r, t = t, reach = 0}
			pos = pos + dir * (length / 4)
			dir = dir:GetRotated(UP, rng:Gaussian() * rad(12))
		end

		trees.AddTube(wood, points, 5, config.bark_tile, 0, rigid, true)
	end
end

local function add_tangle(wood, rng, config, axis, outer)
	for _ = 1, rng:Int(config.tangle[1], config.tangle[2]) do
		local radius = rng:Pick(config.tangle_radius)
		local theta = rng:Next() * TAU
		local h = config.tangle_height * rng:Next() ^ 2
		local cx, cz = axis_at(axis, h)
		local d = outer + rng:Pick(config.tangle_offset)
		local pos = Vec3(cx + cos(theta) * d, h, cz + sin(theta) * d)
		local dir = (Vec3(-sin(theta), 0, cos(theta)) * rng:Range(-0.6, 0.6) - UP):GetNormalized()
		local yaw_rate, pitch_rate = 0, 0
		local steps = ceil(rng:Pick(config.tangle_length) / config.tangle_step)
		local points = {}

		for i = 0, steps do
			local t = i / steps
			points[i + 1] = {pos = pos, radius = radius * (1 - 0.5 * t), t = t, reach = 0}
			yaw_rate = math.clamp(yaw_rate + rng:Gaussian() * config.tangle_curl, -0.5, 0.5)
			pitch_rate = math.clamp(pitch_rate + rng:Gaussian() * config.tangle_curl, -0.4, 0.4)
			dir = dir:GetRotated(UP, yaw_rate)
			dir = dir:GetRotated(trees.perpendicular(dir), pitch_rate)
			dir = (dir - UP * config.tangle_gravity):GetNormalized()
			local next_pos = pos + dir * config.tangle_step
			local ax, az = axis_at(axis, next_pos.y)
			local out = Vec3(next_pos.x - ax, 0, next_pos.z - az)
			local distance = out:GetLength()

			if distance < outer then
				out = out:GetNormalized()
				next_pos = next_pos + out * (outer - distance)
				dir = (dir + out * 0.5):GetNormalized()
			end

			if next_pos.y < radius * 0.3 then
				next_pos = Vec3(next_pos.x, radius * 0.3 - 0.02 * t, next_pos.z)
				dir = (
					Vec3(dir.x, 0, dir.z):GetNormalized() + out:GetNormalized() * 0.3
				):GetNormalized()
			end

			pos = next_pos
		end

		trees.AddTube(wood, points, 4, config.bark_tile, 0, rigid, true)
	end
end

local function add_cage(wood, rng, config, axis, inner_radius, fork, limbs, trunk_radius)
	local count = rng:Int(config.cage[1], config.cage[2])
	local outer = inner_radius * config.cage_depth

	for _ = 1, count do
		local radius = config.cage_radius[1] + (
				config.cage_radius[2] - config.cage_radius[1]
			) * rng:Next() ^ 1.6
		local theta0 = rng:Next() * TAU
		local twist = rad(rng:Range(-1, 1) * config.cage_twist)
		local wobble = rad(rng:Range(2, 8))
		local wobble_freq = rng:Range(0.4, 1.2)
		local wobble_phase = rng:Next() * TAU
		local d0 = outer + radius * rng:Range(0.6, 2) + rng:Pick(config.cage_gap)
		local limb, limb_delta = limbs[1], math.huge

		for _, candidate in ipairs(limbs) do
			local delta = abs(wrap_angle(candidate.azimuth - theta0 - twist * fork))

			if delta < limb_delta then limb, limb_delta = candidate, delta end
		end

		local limb_start = fork - trunk_radius * 0.6
		local top = fork + rng:Range(-0.2, 0.6) * trunk_radius
		local foot = rng:Pick(config.cage_foot)
		local foot_height = rng:Range(0.3, 0.8)
		local path = {}
		local steps = max(4, ceil((top + 0.3) / config.cage_step))

		for i = 0, steps do
			local h = top - (top + 0.3) * i / steps
			local theta = theta0 + twist * h + wobble * sin(h * wobble_freq + wobble_phase)
			local d = d0 + foot * max(1 - h / foot_height, 0) ^ 2
			local k = smoothstep(limb_start - 1, top, h)

			if k > 0 then
				theta = theta + wrap_angle(limb.azimuth - theta) * k * 0.7
				d = d + (trunk_radius * 0.2 + max(h - limb_start, 0) * math.tan(limb.angle) - d) * k
			end

			local cx, cz = axis_at(axis, h)
			path[#path + 1] = {y = h, x = cx + cos(theta) * d, z = cz + sin(theta) * d}
		end

		if radius >= config.cage_column_radius then
			local column_axis = {}

			for i = #path, 1, -1 do
				column_axis[#column_axis + 1] = path[i]
			end

			local strands = {}
			local strand_count = rng:Int(config.pillar_strands[1], config.pillar_strands[2])
			local spin = rng:Next() * TAU

			for i = 1, strand_count do
				strands[i] = new_strand(rng, spin + i / strand_count * TAU + rng:Range(-0.3, 0.3), config.pillar, radius)
			end

			banyan.AddColumn(
				wood,
				{
					axis = column_axis,
					bottom = -0.3,
					top = top,
					dome_start = top - radius,
					radius = radius,
					sides = config.cage_sides,
					ring_step = config.cage_step,
					ring_growth = 0,
					tile = config.bark_tile,
					smooth = radius * config.pillar_smooth,
					strands = strands,
					core = radius * config.pillar_core,
					core_flare = 0.3,
					core_flare_height = 0.3,
					foot_web = config.foot_web,
					foot_web_height = 0.4,
				}
			)
		else
			local points = {}

			for i, point in ipairs(path) do
				local t = (i - 1) / (#path - 1)
				points[i] = {
					pos = Vec3(point.x, point.y, point.z),
					radius = radius * (1 + 0.4 * t * t),
					t = t,
					reach = 0,
				}
			end

			trees.AddTube(
				wood,
				points,
				max(4, min(8, ceil(radius * 120))),
				config.bark_tile,
				0,
				rigid,
				true
			)
			local base = path[#path]
			local cx, cz = axis_at(axis, 0)
			add_rootlets(
				wood,
				rng,
				config,
				Vec3(base.x, 0, base.z),
				Vec3(base.x - cx, 0, base.z - cz):GetNormalized(),
				radius * 1.4
			)
		end
	end

	for _ = 1, rng:Int(config.wraps[1], config.wraps[2]) do
		local radius = rng:Pick(config.wrap_radius)
		local theta0 = rng:Next() * TAU
		local sweep = rad(rng:Pick(config.wrap_sweep)) * rng:Sign()
		local h0 = rng:Range(0.4, fork - 0.5)
		local rise = rng:Next() < config.wrap_diagonal and
			rng:Range(1.2, 3) * rng:Sign()
			or
			rng:Range(-0.3, 0.3)
		local d = outer + config.cage_radius[2] * 0.8 + radius
		local points = {}

		for i = 0, 16 do
			local t = i / 16
			local theta = theta0 + sweep * t
			local h = math.clamp(h0 + rise * t, 0.05, fork)
			local cx, cz = axis_at(axis, h)
			local dd = d + radius * 2 * sin(t * 23 + theta0)
			points[i + 1] = {
				pos = Vec3(cx + cos(theta) * dd, h, cz + sin(theta) * dd),
				radius = radius,
				t = t,
				reach = 0,
			}
		end

		trees.AddTube(wood, points, 5, config.bark_tile, 0, rigid, true)
	end

	add_tangle(wood, rng, config, axis, outer)
end

local function add_branch(ctx, level, start, dir, length, radius, phase, reach)
	local config = ctx.config
	local spec = level == 1 and config.limb or config.levels[level - 1]
	local rng = ctx.rng
	local segments = max(2, ceil(length / spec.segment_length))
	local points = trees.Grow(rng, start, dir, length, radius, spec, segments, ctx.floor)
	local flex = level == 1 and config.limb_flex or config.flex
	local keep = ctx.walls and trees.PruneAtWalls(ctx.walls, ctx.prune_rng, points)

	if keep == 1 then return end

	if keep then
		length = length * points[keep].t

		for j = #points, keep + 1, -1 do
			points[j] = nil
		end
	end

	local function stiffness(point)
		return trees.Stiffness(reach + point.reach, flex)
	end

	if radius >= config.min_radius then
		local sides = max(3, min(spec.sides, ceil(radius * spec.sides_per_meter)))
		trees.AddTube(ctx.wood, points, sides, config.bark_tile, phase, stiffness, true)
	end

	local branch = {
		points = points,
		level = level,
		phase = phase,
		reach = reach,
		flex = flex,
		length = length,
	}
	ctx.branches[#ctx.branches + 1] = branch

	if level == 1 then ctx.limbs[#ctx.limbs + 1] = points end

	local leaves = config.leaves

	if level >= leaves.level then
		local chain = trees.Chain(points)
		local count = floor(length * leaves.density + rng:Next())

		for _ = 1, count do
			local t = leaves.start + (1 - leaves.start) * rng:Next()
			local pos, branch_dir, _, along = trees.Sample(points, t)

			if pos.y < leaves.floor then goto continue end

			local outward = Vec3(pos.x, 0, pos.z)
			outward = outward:GetLength() > 0.01 and
				outward:GetNormalized() or
				trees.perpendicular(branch_dir)
			local up = (
				branch_dir * 0.6 + outward * 0.5 + UP * leaves.lift + trees.perpendicular(branch_dir):GetRotated(branch_dir, rng:Next() * TAU) * 0.5
			):GetNormalized()
			local size = rng:Pick(leaves.size)
			trees.AddCard(
				ctx.cards,
				rng,
				pos - up * (size * 0.05),
				up,
				(outward + UP * 0.6):GetNormalized(),
				size,
				leaves.roll,
				phase,
				trees.Stiffness(reach + along, flex),
				flex,
				leaves.atlas,
				leaves.aspect,
				chain
			)

			::continue::
		end
	end

	local child = config.levels[level]

	if not child then return end

	local count = floor(length * child.density + rng:Next())
	local azimuth = rng:Next() * TAU

	for i = 0, count - 1 do
		local t = child.start + (
				child.stop - child.start
			) * (
				i + 0.5 + (
					rng:Next() - 0.5
				) * 0.6
			) / count
		local pos, parent_dir, parent_radius, along = trees.Sample(points, t)
		azimuth = azimuth + rad(137.5) + (rng:Next() - 0.5) * rad(30)
		local out = trees.perpendicular(parent_dir):GetRotated(parent_dir, azimuth)
		local angle = rad(rng:Pick(child.angle))
		local child_dir = (parent_dir * cos(angle) + out * sin(angle) + UP * child.lift):GetNormalized()
		local rise = sin(rad(child.max_rise))

		if child_dir.y > rise then
			local flat = Vec3(child_dir.x, 0, child_dir.z)
			flat = flat:GetLength() > 0.01 and flat:GetNormalized() or out
			child_dir = (flat * sqrt(1 - rise * rise) + UP * rise):GetNormalized()
		end

		local child_length = length * rng:Pick(child.length) * (1 - child.shorten * t)

		if ctx.walls then
			child_dir, child_length = trees.AwayFromWalls(ctx.walls, ctx.prune_rng, pos, child_dir, child_length)
		end

		add_branch(
			ctx,
			level + 1,
			pos,
			child_dir,
			child_length,
			parent_radius * child.radius,
			level == 1 and rng:Next() or phase,
			reach + along
		)
	end
end

local function add_fuzz(mesh, rng, config, points, held, anchored, phase)
	local count = #points
	local length = points[1].pos.y - points[count].pos.y
	local beard = length * rng:Pick(config.fuzz_coverage)
	local k0 = 0
	mesh:SetChain(unpack(trees.Chain(points)))

	while k0 * length < beard do
		local full = min(rng:Pick(config.fuzz_height), length)
		local height = min(full, length * (1 - k0))
		local width = full * rng:Pick(config.fuzz_aspect)
		local yaw = rng:Next() * pi
		local tile = rng:Int(0, config.fuzz_atlas - 1)

		for cross = 0, 1 do
			local angle = yaw + cross * pi * 0.5
			local side = Vec3(cos(angle), 0, sin(angle)) * (width * 0.5)
			local normal = Vec3(-sin(angle), 0, cos(angle))
			local first = mesh:GetVertexCount()

			for row = 0, 2 do
				local k = k0 + height / length * row / 2
				local f = k * (count - 1)
				local i = min(floor(f), count - 2)
				local center = points[i + 1].pos + (points[i + 2].pos - points[i + 1].pos) * (f - i)
				mesh:SetColor(
					(1 - held) * (anchored and 1 - k or 1),
					phase,
					1 - (anchored and config.string_ground_sway * sin(pi * k) or k)
				)

				for column = 0, 1 do
					local p = center + side * (column * 2 - 1)
					mesh:Vertex(
						p.x,
						p.y,
						p.z,
						normal.x,
						normal.y,
						normal.z,
						(tile + column) / config.fuzz_atlas,
						1 - row / 2 * height / full
					)
				end
			end

			for row = 0, 1 do
				local a = first + row * 2
				mesh:Quad(a, a + 1, a + 3, a + 2)
			end
		end

		k0 = k0 + height * config.fuzz_overlap / length
	end

	mesh:ClearChain()
end

local function add_strings(ctx, mesh, branch)
	local config = ctx.config
	local rng = ctx.root_rng
	local density = config.string_density[branch.level]

	if not density then return end

	for _ = 1, floor(branch.length * density + rng:Next()) do
		local curtain_t = rng:Range(0.1, 0.95)

		for _ = 1, rng:Int(config.string_curtain[1], config.string_curtain[2]) do
			local t = math.clamp(curtain_t + rng:Gaussian() * config.string_curtain_width / branch.length, 0, 1)
			local pos, _, radius, along = trees.Sample(branch.points, t)

			if pos.y > 1.5 then
				local held = trees.Stiffness(branch.reach + along, branch.flex)
				local to_ground = rng:Next() < config.string_ground
				local drop = to_ground and pos.y - 0.02 or pos.y * (0.04 + 0.9 * rng:Next() ^ 2.5)
				local strands = rng:Int(config.string_bundle[1], config.string_bundle[2])
				local spread = rng:Pick(config.string_spread)
				local twist = rng:Range(-1, 1) * 2
				local spin = rng:Next() * TAU
				local thick = to_ground and rng:Pick(config.string_ground_thickness) or 1

				for s = 1, strands do
					local length = drop * (strands > 1 and s > 1 and rng:Range(0.5, 1) or 1)
					local anchored = to_ground and length > drop * 0.9

					if anchored then length = drop end

					local r = rng:Pick(config.string_radius) * (
							0.6 + 0.4 * min(length / 4, 1)
						) * (
							s == 1 and
							thick or
							1
						)
					local offset_angle = spin + s / strands * TAU
					local offset = strands > 1 and spread or 0
					local segments = max(2, ceil(length / config.string_segment))
					local points = {}
					local sway_x, sway_z = 0, 0
					local top = pos - UP * (radius * 0.6)

					for i = 0, segments do
						local k = i / segments
						local a = offset_angle + twist * k * length * 0.3
						points[i + 1] = {
							pos = Vec3(
								top.x + cos(a) * offset + sway_x,
								top.y - length * k,
								top.z + sin(a) * offset + sway_z
							),
							radius = r * (1 - 0.6 * k * k),
							t = k,
							reach = 0,
							flutter = (1 - held) * (anchored and 1 - k or 1),
							stiffness = 1 - (anchored and config.string_ground_sway * sin(pi * k) or k),
						}
						sway_x = sway_x + rng:Gaussian() * 0.012 * length / segments
						sway_z = sway_z + rng:Gaussian() * 0.012 * length / segments
					end

					points[1].pos = top + (points[1].pos - top) * 0.2

					if s == 1 then
						add_fuzz(ctx.fuzz, rng, config, points, held, anchored, branch.phase)
					end

					trees.AddTube(
						mesh,
						points,
						4,
						config.root_tile,
						branch.phase,
						point_stiffness,
						true
					)
				end
			end
		end
	end
end

local function add_pillar(ctx, attach, limb_dir, limb_radius)
	local config = ctx.config
	local rng = ctx.root_rng
	local radius = min(
		config.pillar_radius[1] + (
				config.pillar_radius[2] - config.pillar_radius[1]
			) * rng:Next() ^ 1.5,
		limb_radius * 1.1
	)
	local count = rng:Int(config.pillar_strands[1], config.pillar_strands[2])
	local top = attach.y
	local axis = {}
	local drift = Vec3(rng:Gaussian(), 0, rng:Gaussian()) * 0.03 * top

	for i = 0, 6 do
		local k = i / 6
		local wobble = sin(k * pi) * (1 - k)
		axis[i + 1] = {
			y = -0.4 + (top + 0.4) * k,
			x = attach.x + drift.x * wobble,
			z = attach.z + drift.z * wobble,
		}
	end

	local along = math.atan2(limb_dir.z, limb_dir.x)
	local strands = {}
	local spin = rng:Next() * TAU

	for i = 1, count do
		local strand = new_strand(rng, spin + i / count * TAU + rng:Range(-0.3, 0.3), config.pillar, radius)
		strand.top_angle = along + (i % 2 == 0 and 0 or pi) + rng:Range(-0.5, 0.5)
		strand.top_start = top - config.pillar_fan * (0.6 + 0.4 * rng:Next())
		strand.top_end = top - limb_radius * 0.2
		strand.top_depth = limb_radius * rng:Range(0.4, 0.9)
		strand.top_radius = strand.radius * 0.7
		strands[i] = strand
	end

	ctx.wood:SetChain(attach.x, -0.4, attach.z, attach.x, top * 0.5, attach.z, attach.x, top, attach.z)
	ctx.wood:SetColor(0, 0, 1)
	banyan.AddColumn(
		ctx.wood,
		{
			axis = axis,
			bottom = -0.4,
			top = top,
			dome_start = top - limb_radius * 0.5,
			radius = radius,
			sides = config.pillar_sides,
			ring_step = config.ring_step,
			ring_growth = 0.3,
			tile = config.bark_tile,
			smooth = radius * config.pillar_smooth,
			strands = strands,
			core = radius * config.pillar_core,
			core_flare = 0.3,
			core_flare_height = 0.3,
			foot_web = config.foot_web,
			foot_web_height = 0.4,
		}
	)
	ctx.wood:ClearChain()
	ctx.pillars[#ctx.pillars + 1] = attach
end

function banyan.BuildBanyan(config, rng)
	local trunk_rng = rng:Fork("trunk")
	local wood = MeshBuilder.New()
	local roots = MeshBuilder.New()
	local fork = trunk_rng:Pick(config.trunk_height)
	local trunk_radius = trunk_rng:Pick(config.trunk_radius)
	local limb_rng = rng:Fork("limbs")
	local limb_count = limb_rng:Int(config.limbs[1], config.limbs[2])
	local limbs = {}
	local spin = limb_rng:Next() * TAU

	for i = 1, limb_count do
		limbs[i] = {
			azimuth = spin + (i - 1) / limb_count * TAU + limb_rng:Range(-0.35, 0.35),
			angle = rad(limb_rng:Pick(config.limb_angle)),
			length = limb_rng:Pick(config.limb_length),
			radius = trunk_radius * limb_rng:Pick(config.limb_radius),
		}
	end

	local lean_azimuth = trunk_rng:Next() * TAU
	local lean = rad(trunk_rng:Pick(config.lean))
	local top = fork + trunk_radius * config.crotch
	local axis = {}

	for i = 0, 8 do
		local h = -0.5 + (top + 0.5) * i / 8
		local offset = sin(lean) * max(h, 0)
		axis[i + 1] = {y = h, x = cos(lean_azimuth) * offset, z = sin(lean_azimuth) * offset}
	end

	local inner_radius = trunk_radius * config.inner
	local core_radius = inner_radius * config.core
	local strands = {}
	local twist = rad(trunk_rng:Pick(config.twist))

	local function assign_limb(strand, scale)
		local theta = strand_at(strand, fork, core_radius)
		local best, best_delta = limbs[1], math.huge

		for _, limb in ipairs(limbs) do
			local delta = abs(wrap_angle(limb.azimuth - theta))

			if delta < best_delta then best, best_delta = limb, delta end
		end

		strand.twist = strand.twist + twist
		strand.top_angle = best.azimuth + wrap_angle(theta - best.azimuth) * 0.4
		strand.top_start = fork - trunk_radius * 1.5
		strand.top_end = top
		strand.top_depth = trunk_radius * config.crotch_spread * scale
		strand.top_radius = strand.radius * 0.8
	end

	local stems = trunk_rng:Int(config.trunk_stems[1], config.trunk_stems[2])

	for i = 1, stems do
		local strand = new_strand(
			trunk_rng,
			(i - 1) / stems * TAU + trunk_rng:Range(-0.2, 0.2),
			config.stem,
			inner_radius
		)
		assign_limb(strand, 0.8)
		strand.surface_root = trunk_rng:Next() < config.surface_roots
		strands[#strands + 1] = strand
	end

	local cords = trunk_rng:Int(config.trunk_cords[1], config.trunk_cords[2])

	for i = 1, cords do
		local strand = new_strand(trunk_rng, trunk_rng:Next() * TAU, config.cord, inner_radius)
		assign_limb(strand, 1)
		strands[#strands + 1] = strand
	end

	local trunk_axis = {}

	for i, point in ipairs(axis) do
		trunk_axis[i] = {pos = Vec3(point.x, point.y, point.z), radius = trunk_radius}
	end

	wood:SetChain(unpack(trees.Chain(trunk_axis)))
	wood:SetColor(0, 0, 1)
	banyan.AddColumn(
		wood,
		{
			axis = axis,
			bottom = -0.5,
			top = top,
			dome_start = fork + trunk_radius * (config.crotch - 0.5),
			radius = inner_radius,
			sides = config.trunk_sides,
			ring_step = config.ring_step,
			ring_growth = config.ring_growth,
			tile = config.bark_tile,
			smooth = inner_radius * config.smooth,
			strands = strands,
			core = core_radius,
			core_flare = config.core_flare,
			core_flare_height = 0.8,
			foot_web = config.foot_web,
			foot_web_height = 1.2,
		}
	)
	local surface_rng = rng:Fork("surface_roots")

	for _, strand in ipairs(strands) do
		if strand.surface_root then
			local theta, d, r = strand_at(strand, 0, core_radius)
			local out = Vec3(cos(theta), 0, sin(theta))
			surface_root(
				wood,
				surface_rng,
				config,
				Vec3(axis[2].x, 0, axis[2].z) + out * max(d - r, core_radius),
				out:GetRotated(UP, surface_rng:Gaussian() * 0.2),
				r,
				surface_rng:Pick(config.surface_root_length),
				0
			)
		end
	end

	add_cage(wood, rng:Fork("cage"), config, axis, inner_radius, fork, limbs, trunk_radius)
	wood:ClearChain()
	local ctx = {
		config = config,
		rng = rng:Fork("branches"),
		root_rng = rng:Fork("aerial_roots"),
		wood = wood,
		cards = trees.NewCards(),
		fuzz = MeshBuilder.New(),
		branches = {},
		limbs = {},
		pillars = {},
		floor = config.limb_floor,
		walls = trees.Walls(config),
		prune_rng = rng:Fork("pruning"),
	}

	for _, limb in ipairs(limbs) do
		local x, z = axis_at(axis, fork)
		local out = Vec3(cos(limb.azimuth), 0, sin(limb.azimuth))
		local start = Vec3(x, fork - trunk_radius * 0.6, z) + out * (trunk_radius * 0.2)
		local dir, length = (UP * cos(limb.angle) + out * sin(limb.angle)):GetNormalized(), limb.length

		if ctx.walls then
			dir, length = trees.AwayFromWalls(ctx.walls, ctx.prune_rng, start, dir, length)
		end

		add_branch(ctx, 1, start, dir, length, limb.radius, ctx.rng:Next(), 0)
	end

	local pillar_rng = ctx.root_rng
	local pillars = pillar_rng:Int(config.pillars[1], config.pillars[2])
	local candidates = {}

	for _, branch in ipairs(ctx.branches) do
		if branch.level <= 2 then
			for i = 2, #branch.points - 1 do
				local point = branch.points[i]
				local d = sqrt(point.pos.x * point.pos.x + point.pos.z * point.pos.z)

				if
					d > trunk_radius * 2.5 and
					point.radius > config.pillar_radius[1] and
					point.pos.y < config.pillar_max_height
				then
					candidates[#candidates + 1] = point
				end
			end
		end
	end

	for _ = 1, pillars do
		if not candidates[1] then break end

		local point = table.remove(candidates, pillar_rng:Int(1, #candidates))
		local clear = true

		for _, attach in ipairs(ctx.pillars) do
			if
				Vec3(attach.x - point.pos.x, 0, attach.z - point.pos.z):GetLength() < config.pillar_spacing
			then
				clear = false
			end
		end

		if clear then add_pillar(ctx, point.pos, point.dir, point.radius) end
	end

	for _, branch in ipairs(ctx.branches) do
		add_strings(ctx, roots, branch)
	end

	local lines = {trunk_axis}

	for _, points in ipairs(ctx.limbs) do
		lines[#lines + 1] = points
	end

	local root = trees.RootChain(trunk_axis)
	local height = top + 6
	local whitewash = config.whitewash

	if whitewash then
		local centers = {{0, 0, trunk_radius + whitewash.reach}}

		for _, attach in ipairs(ctx.pillars) do
			centers[#centers + 1] = {attach.x, attach.z, config.pillar_radius[2] + whitewash.reach}
		end

		trees.Whitewash(wood, whitewash, rng:Fork("whitewash"):Next() * math.pi * 2, centers)
	end

	local parts = {
		{
			mesh = wood:Build{bend_height = height, name = "foliage_banyan_wood", root_chain = root},
			material = foliage.GetMaterial(whitewash and whitewash.material or config.bark),
		},
	}
	parts.anchors = {
		height = height,
		root_chain = root,
		trunk = anchors.Trunk(wood, trunk_axis, config.hug),
		trunk_chain = trees.Chain(trunk_axis),
		limbs = {},
	}

	if not roots:IsEmpty() then
		parts[#parts + 1] = {
			mesh = roots:Build{bend_height = height, name = "foliage_banyan_roots", root_chain = root},
			material = foliage.GetMaterial(config.root_material),
		}
	end

	if not ctx.fuzz:IsEmpty() then
		parts[#parts + 1] = {
			mesh = ctx.fuzz:Build{bend_height = height, name = "foliage_banyan_fuzz", root_chain = root},
			material = foliage.GetMaterial(config.fuzz_material),
		}
	end

	if ctx.cards[1] then
		if config.leaves.sky_facing > 0 then
			trees.OrientCardsToSky(ctx.cards, rng:Fork("sky"), config.leaves)
		end

		if ctx.walls then
			trees.DropCardsAtWalls(ctx.walls, ctx.cards, rng:Fork("overgrowth"), config.obstacle_clearance * 0.9)
		end

		parts[#parts + 1] = {
			mesh = trees.BuildCards(
				ctx.cards,
				config.leaves.bend,
				lines,
				true,
				config.leaves.hull and
					foliage.GetCardOutline(config.leaves.material, config.leaves.atlas)
			):Build{bend_height = height, name = "foliage_banyan_leaves", root_chain = root},
			material = foliage.GetMaterial(config.leaves.material),
		}
	end

	return parts
end

foliage.AddGenerator(
	"banyan",
	{
		category = "trees",
		defaults = {
			trunk_height = {3.8, 5.2},
			trunk_radius = {1.1, 1.4},
			lean = {0, 4},
			inner = 0.7,
			core = 0.4,
			core_flare = 0.2,
			crotch = 0.35,
			crotch_spread = 0.75,
			smooth = 0.025,
			twist = {-15, 15},
			foot_web = 4,
			trunk_stems = {7, 11},
			trunk_cords = {14, 24},
			trunk_sides = 256,
			ring_step = 0.06,
			ring_growth = 0.12,
			stem = {
				twist = {-5, 5},
				wobble = {2, 6},
				depth = {1.3, 1.6},
				radius = {0.1, 0.17},
				web = {3, 5},
				foot_height = {0.5, 1.3},
				foot_length = {0.3, 1.1},
				foot_power = {1.6, 2.4},
				foot_swing = 20,
				foot_radius = {0.5, 0.75},
			},
			cord = {
				twist = {-12, 12},
				wobble = {4, 14},
				depth = {1.6, 1.85},
				radius = {0.035, 0.08},
				web = {5, 9},
				foot_height = {0.5, 1.5},
				foot_length = {0, 0.25},
				foot_power = {1.5, 2.5},
				foot_swing = 35,
				foot_radius = {0.7, 1},
			},
			cage = {30, 50},
			cage_radius = {0.015, 0.26},
			cage_depth = 0.85,
			cage_twist = 8,
			cage_gap = {0, 0.25},
			cage_foot = {0.05, 0.5},
			cage_step = 0.15,
			cage_sides = 28,
			cage_column_radius = 0.06,
			rootlets = {1, 3},
			rootlet_length = {0.2, 0.7},
			wraps = {6, 14},
			wrap_radius = {0.012, 0.035},
			wrap_sweep = {40, 160},
			wrap_diagonal = 0.4,
			tangle = {150, 250},
			tangle_radius = {0.007, 0.025},
			tangle_offset = {0.15, 0.6},
			tangle_height = 1.4,
			tangle_length = {0.6, 2.5},
			tangle_step = 0.08,
			tangle_curl = 0.08,
			tangle_gravity = 0.05,
			surface_roots = 0.85,
			surface_root_length = {1.2, 4.5},
			surface_root_meander = 14,
			surface_root_split = 0.4,
			limbs = {5, 8},
			limb_angle = {40, 70},
			limb_length = {11, 16},
			limb_radius = {0.3, 0.42},
			limb_floor = 2.8,
			limb_flex = 0.008,
			limb = {
				taper = 0.85,
				curve = -50,
				noise = 6,
				gravity = 0.01,
				up = 0,
				segment_length = 0.5,
				sides = 18,
				sides_per_meter = 40,
			},
			levels = {
				{
					density = 1.2,
					start = 0.2,
					stop = 0.98,
					length = {0.4, 0.6},
					shorten = 0.4,
					angle = {50, 80},
					lift = 0.05,
					max_rise = 35,
					radius = 0.45,
					taper = 0.85,
					curve = 0,
					noise = 10,
					gravity = 0.01,
					up = 0.04,
					segment_length = 0.5,
					sides = 8,
					sides_per_meter = 40,
				},
				{
					density = 2.6,
					start = 0.2,
					stop = 0.98,
					length = {0.4, 0.6},
					shorten = 0.5,
					angle = {40, 70},
					lift = 0.3,
					max_rise = 55,
					radius = 0.5,
					taper = 0.85,
					curve = 0,
					noise = 15,
					gravity = 0,
					up = 0.08,
					segment_length = 0.5,
					sides = 5,
					sides_per_meter = 40,
				},
			},
			flex = 0.05,
			min_radius = 0.01,
			bark = "banyan_bark",
			whitewash = false,
			obstacles = false,
			obstacle_clearance = 0.4,
			hug = 1.1,
			bark_tile = 1.2,
			root_material = "banyan_root",
			root_tile = 0.5,
			string_density = {0.07, 0.09, 0.03},
			string_curtain = {2, 7},
			string_curtain_width = 0.5,
			string_ground = 0.1,
			string_ground_thickness = {1.5, 4},
			string_segment = 0.3,
			fuzz_material = "banyan_fuzz",
			fuzz_coverage = {0.3, 1},
			fuzz_overlap = 0.75,
			fuzz_height = {0.5, 1.4},
			fuzz_aspect = {0.2, 0.35},
			fuzz_atlas = 2,
			string_ground_sway = 0.4,
			string_bundle = {1, 5},
			string_spread = {0.02, 0.07},
			string_radius = {0.005, 0.014},
			pillars = {6, 12},
			pillar_radius = {0.07, 0.35},
			pillar_spacing = 1.5,
			pillar_max_height = 9,
			pillar_strands = {4, 8},
			pillar_sides = 64,
			pillar_core = 0.3,
			pillar_smooth = 0.06,
			pillar_fan = 1.2,
			pillar = {
				twist = {-25, 25},
				wobble = {3, 10},
				depth = {1.5, 2.1},
				radius = {0.2, 0.35},
				web = {4, 8},
				foot_height = {0.2, 0.6},
				foot_length = {0.1, 1},
				foot_power = {1.5, 2.5},
				foot_swing = 30,
				foot_radius = {0.5, 0.9},
			},
			leaves = {
				material = "banyan_leaves",
				level = 3,
				density = 9,
				start = 0.15,
				floor = 4,
				size = {0.9, 1.3},
				lift = 0.3,
				roll = 35,
				atlas = 4,
				aspect = 1,
				bend = 0.6,
				sky_facing = 0.8,
				sky_outward = 1.2,
				sky_spread = 22,
				sky_tilt = 35,
				sun_bias = 0.15,
				sun_azimuth = 180,
				hull = true,
			},
		},
		build = banyan.BuildBanyan,
	}
)
foliage.AddPreset("trees", "banyan_a", "banyan", {seed = 1})
foliage.AddPreset(
	"trees",
	"banyan_whitewash",
	"banyan",
	{
		seed = 2,
		whitewash = {
			material = "banyan_bark_whitewash",
			height = 1.4,
			fade = 0.35,
			wave = 0.15,
			reach = 0.9,
			falloff = 3,
		},
	}
)
return banyan
