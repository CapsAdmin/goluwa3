local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local anchors = import("lua/foliage/anchors.lua")
local trees = {}
local cos, sin, rad, sqrt, abs, max, min, floor = math.cos, math.sin, math.rad, math.sqrt, math.abs, math.max, math.min, math.floor
local UP = Vec3(0, 1, 0)

local function perpendicular(v)
	local other = abs(v.y) < 0.95 and UP or Vec3(1, 0, 0)
	return v:GetCross(other):GetNormalized()
end

trees.perpendicular = perpendicular
local CROWN_SHAPES = {
	conical = function(r)
		return 0.15 + 0.85 * (1 - r)
	end,
	spherical = function(r)
		return 0.25 + 0.75 * sin(math.pi * r)
	end,
	dome = function(r)
		return 0.35 + 0.65 * sin(math.pi * 0.5 * (1 - r * r) + 0.0001)
	end,
	cylindrical = function()
		return 1
	end,
	tapered = function(r)
		return 0.5 + 0.5 * (1 - r)
	end,
	flame = function(r)
		return r < 0.7 and 0.3 + 0.7 * r / 0.7 or 0.3 + 0.7 * (1 - r) / 0.3
	end,
	umbrella = function(r)
		return 0.3 + 0.7 * r ^ 0.7
	end,
}
trees.CROWN_SHAPES = CROWN_SHAPES

function trees.Whitewash(mesh, whitewash, phase, centers)
	local height, fade, wave, falloff = whitewash.height, whitewash.fade, whitewash.wave, whitewash.falloff

	for i = 0, mesh:GetVertexCount() - 1 do
		local x, y, z = mesh:GetPosition(i)
		local best, angle = math.huge, 0

		for _, center in ipairs(centers) do
			local dx, dz = x - center[1], z - center[2]
			local excess = math.sqrt(dx * dx + dz * dz) - center[3]

			if excess < best then best, angle = excess, math.atan2(dz, dx) end
		end

		local line = height + wave * (
				0.5 * math.sin(angle + phase) + 0.35 * math.sin(angle * 2 + phase * 1.7) + 0.25 * math.sin(angle * 5 + phase * 3.1) + 0.15 * math.sin(angle * 11 + phase * 5.3)
			) - math.max(best, 0) * falloff
		mesh:SetVertexTextureBlend(i, (line - y) / fade + 0.5)
	end
end

function trees.Walls(config)
	if not config.obstacles then return nil end

	local walls = {}

	for i, obstacle in ipairs(config.obstacles) do
		local angle = rad(obstacle[1])
		walls[i] = {
			x = cos(angle),
			z = sin(angle),
			limit = obstacle[2] - config.obstacle_clearance,
			top = obstacle[3],
		}
	end

	return walls
end

function trees.BlockingWall(walls, pos, slack)
	for _, wall in ipairs(walls) do
		if pos.y < wall.top and pos.x * wall.x + pos.z * wall.z > wall.limit - slack then
			return wall
		end
	end
end

function trees.AwayFromWalls(walls, rng, pos, dir, length)
	for _, wall in ipairs(walls) do
		local toward = dir.x * wall.x + dir.z * wall.z

		if toward > 0 and pos.y < wall.top then
			if rng:Next() < toward then
				dir = Vec3(dir.x - wall.x * 2 * toward, dir.y, dir.z - wall.z * 2 * toward)
			else
				length = min(
					length,
					max(wall.limit - pos.x * wall.x - pos.z * wall.z, 0) / toward * rng:Range(0.6, 1)
				)
			end
		end
	end

	return dir, length
end

function trees.PruneAtWalls(walls, rng, points)
	local slack = rng:Range(0, 0.6)

	for i = 2, #points do
		local wall = trees.BlockingWall(walls, points[i].pos, slack)

		if wall then
			if points[i].t < 0.5 then return 1, wall end

			return max(2, floor((i - 1) * rng:Range(0.6, 1) + 0.5)), wall
		end
	end
end

function trees.DropCardsAtWalls(walls, cards, rng, overgrowth)
	local kept = 0

	for i = 1, #cards do
		local card = cards[i]
		local c, side, up = card.center, card.side, card.up
		local slack = -overgrowth * rng:Next() ^ 2

		if
			not (
				trees.BlockingWall(walls, c + side + up, slack) or
				trees.BlockingWall(walls, c - side + up, slack) or
				trees.BlockingWall(walls, c + side - up, slack) or
				trees.BlockingWall(walls, c - side - up, slack)
			)
		then
			kept = kept + 1
			cards[kept] = card
		end
	end

	for i = #cards, kept + 1, -1 do
		cards[i] = nil
	end
end

function trees.Grow(rng, start, dir, length, radius, spec, segments, floor_height)
	local points = {}
	local pos = start
	local step = length / segments
	local tip_radius = radius * (1 - spec.taper)
	local curve = rad(spec.curve or 0) / segments
	local noise = rad(spec.noise or 0)
	local gravity = (spec.gravity or 0) * step
	local up = (spec.up or 0) * step
	local reach = 0
	local wander = rad(spec.wander or 0)
	local keep = wander > 0 and math.exp(-step / spec.wander_length) or 0
	local kick = wander * sqrt(1 - keep * keep)
	local turn_a, turn_b = 0, 0

	if wander > 0 then
		turn_a, turn_b = rng:Gaussian() * wander, rng:Gaussian() * wander
	end

	for i = 0, segments do
		local t = i / segments
		points[i + 1] = {
			pos = pos,
			dir = dir,
			radius = radius + (tip_radius - radius) * t,
			t = t,
			reach = reach,
		}

		if i < segments then
			reach = reach + sqrt(dir.x * dir.x + dir.z * dir.z) * step
			pos = pos + dir * step
			local across = dir:GetCross(UP)

			if across:GetLength() < 0.01 then across = perpendicular(dir) end

			dir = dir:GetRotated(across:GetNormalized(), curve)

			if wander > 0 then
				turn_a = turn_a * keep + rng:Gaussian() * kick
				turn_b = turn_b * keep + rng:Gaussian() * kick
				local side = perpendicular(dir)
				dir = dir:GetRotated(side, turn_a * step):GetRotated(dir:GetCross(side):GetNormalized(), turn_b * step)
			end

			if noise > 0 then
				dir = dir:GetRotated(
					perpendicular(dir):GetRotated(dir, rng:Next() * math.pi * 2),
					rng:Gaussian() * noise
				)
			end

			dir = (dir + Vec3(0, up - gravity, 0)):GetNormalized()

			if floor_height and pos.y < floor_height and dir.y < 0.2 then
				dir = (dir + Vec3(0, 0.4, 0)):GetNormalized()
			end
		end
	end

	return points
end

function trees.Sample(points, t)
	local f = t * (#points - 1)
	local i = min(floor(f), #points - 2)
	local a, b = points[i + 1], points[i + 2]
	local k = f - i
	return a.pos + (b.pos - a.pos) * k,
	(a.dir + (b.dir - a.dir) * k):GetNormalized(),
	a.radius + (b.radius - a.radius) * k,
	a.reach + (b.reach - a.reach) * k
end

trees.TRUNK_FLEX = 0.2

function trees.Chain(points)
	local count = #points

	if count < 2 then return nil end

	local f = 0.5 * (count - 1)
	local i = floor(f)
	local a, b = points[i + 1].pos, points[min(i + 2, count)].pos
	local mid = a + (b - a) * (f - i)
	local first, last = points[1].pos, points[count].pos
	return {first.x, first.y, first.z, mid.x, mid.y, mid.z, last.x, last.y, last.z}
end

function trees.RootChain(points)
	local chain = trees.Chain(points)
	return {
		pivot = {chain[1], chain[2], chain[3]},
		mid = {chain[4], chain[5], chain[6]},
		tip = {chain[7], chain[8], chain[9]},
		flex = trees.TRUNK_FLEX,
	}
end

function trees.Stiffness(reach, flex)
	return max(1 - reach * flex, 0)
end

function trees.StiffnessAlong(stiffness, vector, flex)
	return max(stiffness - sqrt(vector.x * vector.x + vector.z * vector.z) * flex, 0)
end

function trees.AddTube(wood, points, sides, tile, phase, stiffness, cap, v_offset)
	local ring = {}
	local circumference = math.pi * 2 * points[1].radius
	local u_repeat = circumference / tile

	if u_repeat >= 1 then u_repeat = floor(u_repeat + 0.5) end

	for i, point in ipairs(points) do
		ring[i] = {
			point.pos.x,
			point.pos.y,
			point.pos.z,
			point.radius,
			point.flutter or
			0,
			phase,
			stiffness(point),
			point.blend or
			0,
		}
	end

	local outer = wood:GetChain()
	local own = not outer and trees.Chain(points)

	if own then wood:SetChain(unpack(own)) end

	local result = wood:Tube(
		ring,
		{
			sides = sides,
			u_repeat = u_repeat,
			v_length = tile,
			v_offset = v_offset,
			cap = cap,
		}
	)
	wood:RestoreChain(outer)
	return result
end

function trees.NewCards()
	return {}
end

function trees.AddCard(
	cards,
	rng,
	base,
	up,
	facing,
	size,
	roll,
	phase,
	stiffness,
	flex,
	atlas,
	aspect,
	chain
)
	up = up:GetNormalized()
	local side = up:GetCross(facing)

	if side:GetLength() < 0.001 then side = perpendicular(up) end

	side = side:GetNormalized():GetRotated(up, (rng:Next() * 2 - 1) * rad(roll))
	local normal = side:GetCross(up)
	local tile = rng:Int(0, atlas - 1)
	cards[#cards + 1] = {
		center = base + up * (size * 0.5),
		side = side * (size * 0.5 * (aspect or 1)),
		up = up * (size * 0.5),
		normal = normal,
		uv = {tile / atlas, 0, (tile + 1) / atlas, 1},
		tile = tile,
		phase = phase,
		stiffness = stiffness,
		top_stiffness = trees.StiffnessAlong(stiffness, up * size, flex),
		flex = flex,
		chain = chain,
	}
end

-- leaves face roughly where their light comes from: up, leaning out of the crown the further out and lower they sit, with a little lean toward the sun's side of the sky
function trees.OrientCardsToSky(cards, rng, leaves)
	local amount = leaves.sky_facing
	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge

	for _, card in ipairs(cards) do
		local c = card.center
		min_x, max_x = min(min_x, c.x), max(max_x, c.x)
		min_y, max_y = min(min_y, c.y), max(max_y, c.y)
		min_z, max_z = min(min_z, c.z), max(max_z, c.z)
	end

	local cx, cz = (min_x + max_x) * 0.5, (min_z + max_z) * 0.5
	local radius = max(max_x - min_x, max_z - min_z, 0.02) * 0.5
	local height = max(max_y - min_y, 0.01)
	local azimuth = rad(leaves.sun_azimuth)
	local sun = Vec3(-sin(azimuth), 0, -cos(azimuth)) * leaves.sun_bias
	local spread = rad(leaves.sky_spread)
	local max_tilt = rad(leaves.sky_tilt)

	for _, card in ipairs(cards) do
		local c = card.center
		local length = card.up:GetLength()
		local width = card.side:GetLength()
		local up = card.up * (1 / length)
		local base = c - card.up
		local out = Vec3(c.x - cx, 0, c.z - cz)
		local distance = out:GetLength()
		out = distance > 0.001 and out * (1 / distance) or out
		local lean = leaves.sky_outward * min(distance / radius, 1) * (
				1.5 - math.clamp((c.y - min_y) / height, 0, 1)
			)
		local light = (UP + out * lean + sun):GetNormalized()
		light = light:GetRotated(
			perpendicular(light):GetRotated(light, rng:Next() * math.pi * 2),
			rng:Gaussian() * spread
		)
		local flat = up - light * up:GetDot(light)
		flat = flat:GetLength() > 0.001 and flat:GetNormalized() or perpendicular(light)
		local axis = up:GetCross(flat)

		if axis:GetLength() > 0.0001 then
			local angle = math.acos(math.clamp(up:GetDot(flat), -1, 1))
			up = up:GetRotated(axis:GetNormalized(), min(angle * amount, max_tilt))
		end

		local facing = light - up * light:GetDot(up)
		facing = facing:GetLength() > 0.001 and facing:GetNormalized() or perpendicular(up)
		local old = card.normal - up * card.normal:GetDot(up)
		old = old:GetLength() > 0.001 and old:GetNormalized() or facing

		if old:GetDot(facing) < 0 then old = old * -1 end

		local normal = (old * (1 - amount) + facing * amount):GetNormalized()
		card.up = up * length
		card.side = up:GetCross(normal) * width
		card.normal = normal
		card.center = base + card.up
		card.top_stiffness = trees.StiffnessAlong(card.stiffness, card.up * 2, card.flex)
		card.light = light
		card.light_weight = amount
	end
end

do
	local function segments_of(lines)
		local out = {}

		for _, line in ipairs(lines) do
			for i = 1, #line - 1 do
				local a, b = line[i].pos, line[i + 1].pos
				local x, y, z = b.x - a.x, b.y - a.y, b.z - a.z
				out[#out + 1] = {a.x, a.y, a.z, x, y, z, 1 / max(x * x + y * y + z * z, 1e-8)}
			end
		end

		return out
	end

	local function nearest_on(segments, p)
		local px, py, pz = p.x, p.y, p.z
		local best, bx, by, bz = math.huge, 0, 0, 0

		for i = 1, #segments do
			local s = segments[i]
			local ax, ay, az, x, y, z = s[1], s[2], s[3], s[4], s[5], s[6]
			local t = math.clamp(((px - ax) * x + (py - ay) * y + (pz - az) * z) * s[7], 0, 1)
			local qx, qy, qz = ax + x * t, ay + y * t, az + z * t
			local dx, dy, dz = px - qx, py - qy, pz - qz
			local d = dx * dx + dy * dy + dz * dz

			if d < best then best, bx, by, bz = d, qx, qy, qz end
		end

		return Vec3(bx, by, bz)
	end

	local QUAD = {{0, 0}, {1, 0}, {1, 1}, {0, 1}}

	function trees.BuildCards(cards, bend, trunk, front_up, outline)
		local mesh = MeshBuilder.New()
		local segments = segments_of(trunk)

		for _, card in ipairs(cards) do
			local first = mesh:GetVertexCount()

			if card.chain then mesh:SetChain(unpack(card.chain)) else mesh:ClearChain() end

			local c, r, u, n = card.center, card.side, card.up, card.normal
			local uv = card.uv
			local out = c - nearest_on(segments, c)

			if (front_up and n.y or n:GetDot(out)) < 0 then r, n = -r, -n end

			local polygon = outline and outline[card.tile + 1] or QUAD

			for _, point in ipairs(polygon) do
				local s, t = point[1], point[2]
				local p = c + r * (s * 2 - 1) + u * (t * 2 - 1)
				local out = p - nearest_on(segments, p)
				out = out:GetLength() > 0.001 and out:GetNormalized() or n

				if card.light then
					out = (out * (1 - card.light_weight) + card.light * card.light_weight):GetNormalized()
				end

				local normal = n * (1 - bend) + out * bend
				mesh:SetColor(t, card.phase, card.stiffness + (card.top_stiffness - card.stiffness) * t)
				mesh:Vertex(
					p.x,
					p.y,
					p.z,
					normal.x,
					normal.y,
					normal.z,
					uv[1] + (uv[3] - uv[1]) * s,
					uv[2] + (uv[4] - uv[2]) * t
				)
			end

			for i = 2, #polygon - 1 do
				mesh:Triangle(first, first + i - 1, first + i)
			end
		end

		return mesh
	end
end

local function shape_ratio(state, y)
	local crown_bottom = state.height * state.config.crown_start
	local r = (y - crown_bottom) / max(state.height - crown_bottom, 0.01)

	if r < 0 or r > 1.05 then return 0 end

	return state.crown_shape(min(r, 1))
end

local function add_stub(state, base, tip, radius, inset, max_sides, phase, stiffness, along)
	local config = state.config
	local dir = (tip - base):GetNormalized()
	trees.AddTube(
		state.wood,
		{
			{pos = base, radius = radius * (1 + config.collar), reach = along},
			{
				pos = base + dir * inset,
				radius = radius * (1 + config.collar * 0.3),
				reach = along,
			},
			{pos = tip, radius = radius, reach = along},
		},
		max(3, min(max_sides, math.ceil(radius * config.sides_per_meter))),
		config.bark_tile,
		phase,
		stiffness,
		true
	)
end

local add_branch

local function add_children(state, level, points, length, phase, reach)
	local spec = state.config.levels[level + 1]

	if not spec then return end

	local rng = state.rng
	local reference = state.reference[level]
	local count = spec.count * (level == 0 and 1 or min(length / reference, 1.5))
	count = floor(count + rng:Next())

	if count <= 0 then return end

	local azimuth = rng:Next() * math.pi * 2
	local whorl = spec.whorl
	local positions = whorl and math.ceil(count / whorl) or count

	for i = 0, count - 1 do
		local slot = whorl and floor(i / whorl) or i
		local t = spec.start + (
				spec.stop - spec.start
			) * (
				slot + 0.5 + (
					rng:Next() - 0.5
				) * (
					spec.jitter or
					0.6
				)
			) / positions
		local pos, dir, radius, along = trees.Sample(points, t)
		local child_length

		if level == 0 then
			child_length = state.height * rng:Pick(spec.length) * shape_ratio(state, pos.y)
		else
			child_length = length * rng:Pick(spec.length) * (1 - (spec.shorten or 0.5) * t)
		end

		if child_length > (spec.min_length or 0.05) then
			if whorl then
				azimuth = (
						i % whorl
					) / whorl * math.pi * 2 + slot * rad(spec.rotate) + (
						rng:Next() - 0.5
					) * 0.4
			else
				azimuth = azimuth + rad(spec.rotate) + (
						rng:Next() - 0.5
					) * rad(spec.rotate_variation or 20)
			end

			local around = perpendicular(dir)
			local out = around:GetRotated(dir, azimuth)
			local angle = rad(rng:Pick(spec.angle))

			if spec.angle_by_height then
				angle = angle + rad(spec.angle_by_height) * (1 - min(pos.y / state.height, 1))
			end

			local child_dir = (dir * cos(angle) + out * sin(angle)):GetNormalized()
			local child_phase = level == 0 and rng:Next() or phase

			if state.walls then
				child_dir, child_length = trees.AwayFromWalls(state.walls, state.prune_rng, pos, child_dir, child_length)
			end

			if child_length > (spec.min_length or 0.05) then
				add_branch(
					state,
					level + 1,
					pos,
					child_dir,
					child_length,
					radius * spec.radius,
					child_phase,
					level == 0 and 0 or reach + along
				)
			end
		end
	end
end

function add_branch(state, level, start, dir, length, radius, phase, reach, root)
	local config = state.config
	local spec = level == 0 and config.trunk or config.levels[level]
	local segments = max(
		2,
		floor(spec.segments * min(length / max(state.reference[level], 0.01), 1) + 0.5)
	)
	local points = trees.Grow(
		state.rng,
		start,
		dir,
		length,
		radius,
		spec,
		segments,
		not root and min(0.4, state.height * 0.15) or nil
	)
	local flex = level == 0 and 0 or config.flex

	local function stiffness(point)
		return trees.Stiffness(reach + point.reach, flex)
	end

	local keep, wall

	if state.walls and not root then
		keep, wall = trees.PruneAtWalls(state.walls, state.prune_rng, points)
	end

	if keep == 1 then
		local stubs = config.stubs

		if stubs and level <= stubs.level + 1 then
			local tip = start + dir * (radius * 1.8 + state.stub_rng:Pick(stubs.length))

			if not trees.BlockingWall(state.walls, tip, 0) then
				add_stub(state, start, tip, radius, radius * 1.8, spec.sides, phase, stiffness, 0)
			end
		end

		return
	end

	local cut = keep ~= nil
	local lost_length = 0

	if cut then
		lost_length = length * (1 - points[keep].t)

		for j = #points, keep + 1, -1 do
			points[j] = nil
		end
	end

	if root and config.flare > 0 then
		for _, point in ipairs(points) do
			local y = point.pos.y - start.y
			point.radius = point.radius * (
					1 + config.flare * math.exp(-y / (config.flare_height * state.height))
				)
		end
	end

	if level == 0 then state.trunk[#state.trunk + 1] = points end

	if level == 1 then
		state.limbs[#state.limbs + 1] = {points = points, reach = reach, flex = flex}
	end

	do
		local tube_points, sides = points, spec.sides

		if not root then
			tube_points = {}

			for i, point in ipairs(points) do
				local t = point.t
				local ending = cut and 0 or math.clamp((t - config.tip_start) / (1 - config.tip_start), 0, 1)
				tube_points[i] = {
					pos = point.pos,
					dir = point.dir,
					t = t,
					reach = point.reach,
					radius = max(
						point.radius * (
								1 + config.collar * math.exp(-t * length / (radius * 3))
							) * (
								1 - config.tip_taper * ending * ending
							),
						config.min_radius
					),
				}
			end
		end

		if config.young_radius then
			local young = config.young_radius

			for _, point in ipairs(tube_points) do
				point.blend = 1 - math.clamp((point.radius - young[1]) / (young[2] - young[1]), 0, 1)
			end
		end

		if level >= 1 then
			sides = max(3, min(sides, math.ceil(radius * config.sides_per_meter)))
		end

		trees.AddTube(state.wood, tube_points, sides, config.bark_tile, phase, stiffness, true)
	end

	if cut then length = length * points[#points].t end

	local stubs = config.stubs

	if stubs and level <= stubs.level then
		local rng = state.stub_rng
		local child_sides = config.levels[level + 1] and config.levels[level + 1].sides or spec.sides

		for _ = 1, floor(length * stubs.density + rng:Next()) do
			local pos, axis, parent_radius, along = trees.Sample(points, stubs.start + (stubs.stop - stubs.start) * rng:Next())
			local angle = rad(rng:Pick(stubs.angle))
			local out = perpendicular(axis):GetRotated(axis, rng:Next() * math.pi * 2)
			local stub_dir = (axis * cos(angle) + out * sin(angle) - UP * stubs.droop):GetNormalized()
			local stub_radius = max(parent_radius * rng:Pick(stubs.radius), config.min_radius)
			local tip = pos + stub_dir * (parent_radius + rng:Pick(stubs.length))

			if not (state.walls and trees.BlockingWall(state.walls, tip, 0)) then
				add_stub(state, pos, tip, stub_radius, parent_radius, child_sides, phase, stiffness, along)
			end
		end
	end

	local leaves = config.leaves
	local branch_chain = trees.Chain(points)

	if leaves and level >= leaves.level then
		local rng = state.rng
		local count = floor(length * leaves.density + rng:Next())

		for i = cut and 1 or 0, count do
			local tip = i == 0
			local t = tip and 1 or leaves.start + (1 - leaves.start) * rng:Next()
			local pos, branch_dir, _, along = trees.Sample(points, t)
			local outward = Vec3(pos.x - state.center.x, 0, pos.z - state.center.z)
			outward = outward:GetLength() > 0.01 and
				outward:GetNormalized() or
				perpendicular(branch_dir)
			local up, facing

			if leaves.orientation == "hang" then
				up = (branch_dir + Vec3(0, -leaves.droop, 0)):GetNormalized()
				facing = outward
			elseif leaves.orientation == "flat" then
				up = (branch_dir + outward * 0.3):GetNormalized()
				facing = UP
			elseif tip then
				up = (branch_dir + UP * leaves.lift * 0.5):GetNormalized()
				facing = (outward + UP * 0.6):GetNormalized()
			else
				up = (
					branch_dir * 0.6 + outward * 0.5 + UP * leaves.lift + perpendicular(branch_dir):GetRotated(branch_dir, rng:Next() * 6.28) * 0.5
				):GetNormalized()
				facing = (outward + UP * 0.6):GetNormalized()
			end

			local size = rng:Pick(leaves.size)
			local base = pos - up * (size * 0.05)
			local held = trees.Stiffness(reach + along, flex)
			trees.AddCard(
				state.cards,
				rng,
				base,
				up,
				facing,
				size,
				leaves.roll,
				phase,
				held,
				config.flex,
				leaves.atlas,
				leaves.aspect,
				branch_chain
			)

			if leaves.cross then
				trees.AddCard(
					state.cards,
					rng,
					base,
					up,
					facing:GetRotated(up, math.pi * 0.5),
					size,
					leaves.roll,
					phase,
					held,
					config.flex,
					leaves.atlas,
					leaves.aspect,
					branch_chain
				)
			end
		end
	end

	local blossoms = config.blossoms

	if blossoms and level >= blossoms.level and not cut then
		local rng = state.blossom_rng
		local tip = points[#points]

		if rng:Next() < blossoms.chance then
			local held = trees.Stiffness(reach + tip.reach, flex)
			local outward = Vec3(tip.pos.x, 0, tip.pos.z)
			outward = outward:GetLength() > 0.01 and outward:GetNormalized() or perpendicular(tip.dir)

			for _ = 1, rng:Int(blossoms.count[1], blossoms.count[2]) do
				local around = perpendicular(tip.dir):GetRotated(tip.dir, rng:Next() * math.pi * 2)
				local up = (tip.dir + UP * blossoms.lift + around * blossoms.spread):GetNormalized()
				local size = rng:Pick(blossoms.size)
				local base = tip.pos - tip.dir * (rng:Next() * blossoms.offset)
				trees.AddCard(
					state.blossoms,
					rng,
					base,
					up,
					outward,
					size,
					blossoms.roll,
					phase,
					held,
					config.flex,
					blossoms.atlas,
					blossoms.aspect,
					branch_chain
				)
				trees.AddCard(
					state.blossoms,
					rng,
					base,
					up,
					outward:GetRotated(up, math.pi * 0.5),
					size,
					blossoms.roll,
					phase,
					held,
					config.flex,
					blossoms.atlas,
					blossoms.aspect,
					branch_chain
				)
			end
		end
	end

	local hanging = config.hanging

	if hanging and level >= hanging.level and not cut then
		local rng = state.hanging_rng
		local tip = points[#points]

		if rng:Next() < hanging.chance then
			local held = trees.Stiffness(reach + tip.reach, flex)

			for _ = 1, rng:Int(hanging.count[1], hanging.count[2]) do
				local length = min(rng:Pick(hanging.length), tip.pos.y - hanging.clearance)

				if length > hanging.min_length then
					state.hanging[#state.hanging + 1] = {
						top = tip.pos - tip.dir * (rng:Next() * hanging.spread),
						dir = tip.dir,
						length = length,
						held = held,
						phase = phase,
						yaw = rng:Next() * math.pi,
						tile = rng:Int(0, hanging.atlas - 1),
						sway = Vec3(rng:Gaussian(), 0, rng:Gaussian()) * hanging.sway,
					}
				end
			end
		end
	end

	if level == 0 and state.split and not state.split_done then
		state.split_done = true
		local split = state.split
		local tip = points[#points]
		local count = state.split_count
		local offset = state.rng:Next() * math.pi * 2

		for i = 1, count do
			local azimuth = offset + (i - 1) / count * math.pi * 2 + (state.rng:Next() - 0.5) * 0.5
			local axis = (tip.dir + UP):GetNormalized()
			local out = perpendicular(axis):GetRotated(axis, azimuth)
			local angle = rad(state.rng:Pick(split.angle))
			local limb_dir = (axis * cos(angle) + out * sin(angle)):GetNormalized()
			local limb_length = state.height * state.rng:Pick(split.length)

			if state.walls then
				limb_dir, limb_length = trees.AwayFromWalls(state.walls, state.prune_rng, tip.pos, limb_dir, limb_length)
			end

			add_branch(
				state,
				0,
				tip.pos - tip.dir * (tip.radius * 0.5),
				limb_dir,
				limb_length,
				tip.radius * split.radius,
				state.rng:Next(),
				0
			)
		end
	end

	if cut then
		local tip = points[#points]
		local toward = tip.dir.x * wall.x + tip.dir.z * wall.z
		add_branch(
			state,
			level,
			tip.pos - tip.dir * (tip.radius * 0.5),
			(tip.dir - Vec3(wall.x, 0, wall.z) * (2 * max(toward, 0)) + UP * 0.3):GetNormalized(),
			lost_length * state.prune_rng:Range(0.4, 0.7),
			tip.radius * 0.8,
			phase,
			reach + tip.reach
		)
	end

	add_children(state, level, points, length, phase, reach)
end

local function build_references(config, height)
	local reference = {[0] = height}

	for i, level in ipairs(config.levels) do
		local longest = type(level.length) == "table" and level.length[2] or level.length
		reference[i] = (i == 1 and height or reference[i - 1]) * longest
	end

	return reference
end

function trees.BuildTree(config, rng)
	local height = rng:Pick(config.height)
	local state = {
		config = config,
		rng = rng:Fork("branches"),
		height = height,
		wood = MeshBuilder.New(),
		cards = trees.NewCards(),
		crown_shape = assert(CROWN_SHAPES[config.crown_shape], "unknown crown shape " .. tostring(config.crown_shape)),
		reference = build_references(config, height),
		center = Vec3(0, 0, 0),
		trunk = {},
		limbs = {},
		hanging = {},
		hanging_rng = rng:Fork("hanging"),
		blossoms = trees.NewCards(),
		blossom_rng = rng:Fork("blossoms"),
		stub_rng = rng:Fork("stubs"),
		prune_rng = rng:Fork("pruning"),
		walls = trees.Walls(config),
	}
	local trunk_rng = rng:Fork("trunk")
	local stems = config.stems

	if config.split then
		local split_rng = rng:Fork("split")
		state.split = config.split
		state.split_count = split_rng:Int(config.split.count[1], config.split.count[2])
		state.split_height = split_rng:Pick(config.split.height)
	end

	for i = 1, stems do
		local azimuth = (i - 1) / stems * math.pi * 2 + trunk_rng:Next()
		local lean = rad(trunk_rng:Pick(config.lean))
		local lean_azimuth = azimuth

		if state.walls then
			local x, z = 0, 0

			for _, wall in ipairs(state.walls) do
				x, z = x - wall.x, z - wall.z
			end

			lean_azimuth = math.atan2(z, x) + state.prune_rng:Range(-0.4, 0.4)
		end

		local dir = Vec3(sin(lean) * cos(lean_azimuth), cos(lean), sin(lean) * sin(lean_azimuth))
		local length = config.split and height * state.split_height or height
		local offset = stems > 1 and
			Vec3(cos(azimuth), 0, sin(azimuth)) * config.stem_spread or
			Vec3(0, 0, 0)
		state.split_done = false
		add_branch(
			state,
			0,
			offset + Vec3(0, -config.sink, 0),
			dir,
			length * trunk_rng:Range(0.9, 1.1),
			height * config.trunk_radius,
			trunk_rng:Next(),
			0,
			true
		)
	end

	local parts = {}
	local top = height
	local root = trees.RootChain(state.trunk[1])

	if not state.wood:IsEmpty() then
		local limbs = {}

		for _, limb in ipairs(state.limbs) do
			for _, t in ipairs{0.15, 0.3, 0.45} do
				local pos, dir, radius, along = trees.Sample(limb.points, t)
				limbs[#limbs + 1] = {
					pos.x,
					pos.y,
					pos.z,
					dir.x,
					dir.y,
					dir.z,
					radius,
					trees.Stiffness(limb.reach + along, limb.flex),
				}
			end
		end

		parts.anchors = {
			height = top,
			root_chain = root,
			trunk = anchors.Trunk(state.wood, state.trunk[1], config.hug),
			trunk_chain = trees.Chain(state.trunk[1]),
			limbs = limbs,
		}
		local whitewash = config.whitewash

		if whitewash then
			trees.Whitewash(state.wood, whitewash, rng:Fork("whitewash"):Next() * math.pi * 2, {{0, 0, math.huge}})
		end

		parts[#parts + 1] = {
			mesh = state.wood:Build{
				bend_height = top,
				name = "foliage_wood",
				root_chain = root,
			},
			material = foliage.GetMaterial(whitewash and whitewash.material or config.bark),
		}
	end

	if state.cards[1] then
		local sky_facing = config.leaves.sky_facing > 0

		if sky_facing then
			trees.OrientCardsToSky(state.cards, rng:Fork("sky"), config.leaves)
		end

		if state.walls then
			trees.DropCardsAtWalls(state.walls, state.cards, rng:Fork("overgrowth"), config.obstacle_clearance * 0.9)
		end

		parts[#parts + 1] = {
			mesh = trees.BuildCards(
				state.cards,
				config.leaves.bend,
				state.trunk,
				sky_facing,
				config.leaves.hull and
					foliage.GetCardOutline(config.leaves.material, config.leaves.atlas)
			):Build{
				bend_height = top,
				name = "foliage_leaves",
				root_chain = root,
			},
			material = foliage.GetMaterial(config.leaves.material),
		}
	end

	if state.walls then
		trees.DropCardsAtWalls(
			state.walls,
			state.blossoms,
			rng:Fork("overgrowth_blossoms"),
			config.obstacle_clearance * 0.9
		)
	end

	if state.blossoms[1] then
		parts[#parts + 1] = {
			mesh = trees.BuildCards(state.blossoms, config.blossoms.bend, state.trunk):Build{
				bend_height = top,
				name = "foliage_blossoms",
				root_chain = root,
			},
			material = foliage.GetMaterial(config.blossoms.material),
		}
	end

	if state.hanging[1] then
		parts[#parts + 1] = {
			mesh = trees.BuildHanging(state.hanging, config.hanging):Build{
				bend_height = top,
				name = "foliage_hanging",
				root_chain = root,
			},
			material = foliage.GetMaterial(config.hanging.material),
		}
	end

	if config.litter and state.cards[1] then
		parts[#parts + 1] = {
			mesh = trees.BuildLitter(state.cards, config.litter, rng:Fork("litter")):Build{name = "foliage_litter"},
			material = foliage.GetMaterial(config.litter.material),
		}
	end

	return parts
end

do
	local SEGMENTS = 8

	function trees.BuildHanging(threads, hanging)
		local mesh = MeshBuilder.New()
		local half_width = hanging.width * 0.5
		local atlas = hanging.atlas

		for _, thread in ipairs(threads) do
			local top, length = thread.top, thread.length
			local out = Vec3(thread.dir.x, 0, thread.dir.z)
			out = out:GetLength() > 0.01 and
				out:GetNormalized() * (
					hanging.flare * length
				)
				or
				Vec3(0, 0, 0)
			local points = {}

			for row = 0, SEGMENTS do
				local k = row / SEGMENTS
				local leave = 1 - (1 - min(k * 4, 1)) ^ 2
				points[row + 1] = {pos = top + out * leave + thread.sway * (k * k * length) - UP * (length * k)}
			end

			mesh:SetChain(unpack(trees.Chain(points)))
			local v_top = length / hanging.length[2]

			for cross = 0, 1 do
				local angle = thread.yaw + cross * math.pi * 0.5
				local side = Vec3(cos(angle), 0, sin(angle)) * half_width
				local normal = Vec3(-sin(angle), 0, cos(angle))
				local first = mesh:GetVertexCount()

				for row = 0, SEGMENTS do
					local k = row / SEGMENTS
					local center = points[row + 1].pos
					mesh:SetColor(1 - thread.held, thread.phase, 1 - k)

					for column = 0, 1 do
						local p = center + side * (column * 2 - 1)
						mesh:Vertex(
							p.x,
							p.y,
							p.z,
							normal.x,
							normal.y,
							normal.z,
							(thread.tile + column) / atlas,
							(1 - k) * v_top
						)
					end
				end

				for row = 0, SEGMENTS - 1 do
					local a = first + row * 2
					mesh:Quad(a, a + 1, a + 3, a + 2)
				end
			end
		end

		mesh:ClearChain()
		return mesh
	end
end

function trees.BuildLitter(cards, litter, rng)
	local mesh = MeshBuilder.New()
	local distances = {}

	for i, card in ipairs(cards) do
		distances[i] = sqrt(card.center.x * card.center.x + card.center.z * card.center.z)
	end

	table.sort(distances)
	local radius = distances[floor(#distances * 0.9) + 1] * litter.reach
	local atlas = litter.atlas
	mesh:SetColor(0, 0, 1)

	for i = 1, litter.count do
		local r = radius * sqrt(rng:Next())
		local a = rng:Next() * math.pi * 2
		local yaw = rng:Next() * math.pi * 2
		local half = rng:Pick(litter.size) * 0.5
		local cx, cz = cos(a) * r, sin(a) * r
		local y = litter.lift + (i % 8) * 0.002
		local sx, sz = cos(yaw) * half, sin(yaw) * half
		local tile = rng:Int(0, atlas - 1)
		mesh:Card(
			cx,
			y,
			cz,
			sx,
			0,
			sz,
			sz,
			0,
			-sx,
			0,
			1,
			0,
			{tile / atlas, 0, (tile + 1) / atlas, 1}
		)
	end

	return mesh
end

local function species(overrides)
	local out = {
		height = {10, 13},
		trunk_radius = 0.025,
		flare = 0.5,
		flare_height = 0.03,
		lean = {0, 4},
		sink = 0.3,
		stems = 1,
		stem_spread = 0,
		split = false,
		crown_start = 0.3,
		crown_shape = "spherical",
		trunk = {
			segments = 14,
			sides = 12,
			taper = 0.7,
			curve = 0,
			noise = 3,
			gravity = 0,
			up = 0,
		},
		levels = {},
		flex = 0.1,
		min_radius = 0.004,
		collar = 0.5,
		young_radius = false,
		whitewash = false,
		hug = 1.4,
		tip_start = 0.6,
		tip_taper = 0.75,
		sides_per_meter = 90,
		bark = "oak_bark",
		bark_tile = 0.8,
		leaves = false,
		hanging = false,
		blossoms = false,
		litter = false,
		stubs = {
			level = 1,
			density = 0.5,
			start = 0.2,
			stop = 0.9,
			length = {0.06, 0.25},
			radius = {0.25, 0.5},
			angle = {50, 85},
			droop = 0.15,
		},
		obstacles = false,
		obstacle_clearance = 0.4,
	}

	for key, value in pairs(overrides) do
		out[key] = value
	end

	return out
end

local function level(overrides)
	local out = {
		count = 10,
		start = 0.2,
		stop = 0.95,
		length = {0.4, 0.6},
		shorten = 0.5,
		angle = {40, 60},
		rotate = 137.5,
		rotate_variation = 20,
		curve = 0,
		noise = 8,
		gravity = 0,
		up = 0,
		radius = 0.6,
		taper = 0.8,
		segments = 6,
		sides = 6,
		min_length = 0.05,
	}

	for key, value in pairs(overrides) do
		out[key] = value
	end

	return out
end

local function leaves(overrides)
	local out = {
		material = "oak_leaves",
		level = 3,
		density = 3,
		start = 0.2,
		size = {0.6, 0.8},
		orientation = "out",
		lift = 0.3,
		droop = 0,
		roll = 35,
		cross = false,
		atlas = 4,
		aspect = 1,
		bend = 0.55,
		sky_facing = 0,
		sky_outward = 1,
		sky_spread = 20,
		sky_tilt = 35,
		sun_bias = 0.15,
		sun_azimuth = 180,
		hull = false,
	}

	for key, value in pairs(overrides) do
		out[key] = value
	end

	return out
end

trees.species = species
trees.level = level
trees.leaves = leaves

function trees.AddFrond(
	mesh,
	rng,
	base,
	dir,
	length,
	width,
	fold,
	gravity,
	curve,
	segments,
	phase,
	flex,
	center,
	bend
)
	local points = trees.Grow(
		rng,
		base,
		dir,
		length,
		0,
		{taper = 0, curve = curve, noise = 3, gravity = gravity},
		segments,
		nil
	)
	local half = length * width * 0.5
	local fold_angle = rad(fold)
	local first = mesh:GetVertexCount()
	local outer_chain = mesh:GetChain()
	local own_chain = not outer_chain and trees.Chain(points)

	if own_chain then mesh:SetChain(unpack(own_chain)) end

	for i, point in ipairs(points) do
		local t = point.t
		local side = point.dir:GetCross(UP)

		if side:GetLength() < 0.01 then side = perpendicular(point.dir) end

		side = side:GetNormalized()
		local up = side:GetCross(point.dir):GetNormalized()

		if up.y < 0 then
			up = up * -1
			side = side * -1
		end

		local left = point.pos - side * (half * cos(fold_angle)) + up * (half * sin(fold_angle))
		local right = point.pos + side * (half * cos(fold_angle)) + up * (half * sin(fold_angle))
		local normal_left = (up * cos(fold_angle) + side * sin(fold_angle) + UP * 0.3):GetNormalized()
		local normal_right = (up * cos(fold_angle) - side * sin(fold_angle) + UP * 0.3):GetNormalized()
		local away_left, away_right, away = (left - center):GetNormalized(),
		(right - center):GetNormalized(),
		point.pos - center
		away = away:GetLength() > 0.001 and away:GetNormalized() or up
		normal_left = normal_left * (1 - bend) + away_left * bend
		normal_right = normal_right * (1 - bend) + away_right * bend
		local normal = up * (1 - bend) + away * bend
		local stiffness = trees.Stiffness(point.reach, flex)
		mesh:SetColor(t, phase, stiffness)
		mesh:Vertex(left.x, left.y, left.z, normal_left.x, normal_left.y, normal_left.z, 0, t)
		mesh:SetColor(t * 0.3, phase, stiffness)
		mesh:Vertex(point.pos.x, point.pos.y, point.pos.z, normal.x, normal.y, normal.z, 0.5, t)
		mesh:SetColor(t, phase, stiffness)
		mesh:Vertex(right.x, right.y, right.z, normal_right.x, normal_right.y, normal_right.z, 1, t)
	end

	for i = 0, #points - 2 do
		local a = first + i * 3
		local b = a + 3
		mesh:Quad(a, a + 1, b + 1, b)
		mesh:Quad(a + 1, a + 2, b + 2, b + 1)
	end

	mesh:RestoreChain(outer_chain)
	return points
end

function trees.AddBall(mesh, center, radius, rings, sides, phase, stiffness)
	local first = mesh:GetVertexCount()
	mesh:SetColor(0, phase, stiffness)

	for ring = 0, rings do
		local theta = ring / rings * math.pi

		for side = 0, sides do
			local phi = side / sides * math.pi * 2
			local nx, ny, nz = sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi)
			mesh:Vertex(
				center.x + nx * radius,
				center.y + ny * radius * 1.1,
				center.z + nz * radius,
				nx,
				ny,
				nz,
				side / sides,
				ring / rings
			)
		end
	end

	for ring = 0, rings - 1 do
		for side = 0, sides - 1 do
			local a = first + ring * (sides + 1) + side
			local b = a + sides + 1
			mesh:Quad(a, b, b + 1, a + 1)
		end
	end
end

return trees
