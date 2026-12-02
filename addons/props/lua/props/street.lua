local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local Collision = import("lua/procedural/collision.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local signs = import("lua/props/signs.lua")
local street = {}

local function pipe(mesh, a, b, radius, sides)
	mesh:Tube(
		{
			{a[1], a[2], a[3], radius, 0, 0, 1},
			{b[1], b[2], b[3], radius, 0, 0, 1},
		},
		{sides = sides, u_repeat = 1, v_length = 0.5, cap = true}
	)
end

local exp, floor, sin, cos, pi = math.exp, math.floor, math.sin, math.cos, math.pi

do
	local function hash(ix, iz, seed)
		local h = sin(ix * 127.1 + iz * 311.7 + seed * 74.7) * 43758.5453
		return h - floor(h)
	end

	local function smooth(t)
		return t * t * (3 - 2 * t)
	end

	local function value(x, z, seed)
		local ix, iz = floor(x), floor(z)
		local fx, fz = smooth(x - ix), smooth(z - iz)
		local a, b = hash(ix, iz, seed), hash(ix + 1, iz, seed)
		local c, d = hash(ix, iz + 1, seed), hash(ix + 1, iz + 1, seed)
		return a + (b - a) * fx + (c - a) * fz + (a - b - c + d) * fx * fz
	end

	function street.Noise(x, z, seed)
		return (
				value(x, z, seed) * 0.6 + value(x * 2.3, z * 2.3, seed + 1) * 0.3 + value(x * 5.1, z * 5.1, seed + 2) * 0.1
			) * 2 - 1
	end
end

function street.Dust(config, seed, x, z, edges)
	local edge = 0

	for _, d in ipairs(edges) do
		edge = edge + exp(-d / config.edge_width)
	end

	local tracks = 0

	for _, lane in ipairs(config.lanes) do
		for _, side in ipairs{-1, 1} do
			tracks = tracks + exp(-((z - lane - side * config.track_gauge / 2) / config.track_width) ^ 2)
		end
	end

	local broad = street.Noise(x / config.patch_size, z / config.patch_size, seed)
	return config.dust + edge * config.edge_dust + broad * config.dust_variation - tracks * config.track_clean
end

do
	local Path = {}
	Path.__index = Path

	function street.Path(definition)
		local self = setmetatable({segments = {}, length = 0}, Path)
		local x, z, heading = definition.start[1], definition.start[2], math.rad(definition.heading)

		for _, piece in ipairs(definition) do
			local segment = {s0 = self.length, x = x, z = z, heading = heading}

			if piece.radius then
				assert(math.abs(piece.angle) < 180, "a path arc turns less than 180 degrees")
				segment.radius = piece.radius
				segment.angle = math.rad(piece.angle)
				segment.sign = piece.angle > 0 and 1 or -1
				segment.length = piece.radius * math.abs(segment.angle)
			else
				segment.length = piece.length
			end

			self.segments[#self.segments + 1] = segment
			self.length = self.length + segment.length
			x, z, heading = self:Frame(self.length)
		end

		return self
	end

	function Path:Segment(s)
		for _, segment in ipairs(self.segments) do
			if s <= segment.s0 + segment.length then return segment end
		end

		return self.segments[#self.segments]
	end

	function Path:Frame(s)
		local segment = self:Segment(s)
		local t = s - segment.s0
		local h = segment.heading

		if not segment.radius then
			return segment.x + cos(h) * t, segment.z + sin(h) * t, h
		end

		local r, sign = segment.radius, segment.sign
		local cx, cz = segment.x - sin(h) * r * sign, segment.z + cos(h) * r * sign
		local now = h + sign * t / r
		return cx + sin(now) * r * sign, cz - cos(now) * r * sign, now
	end

	function Path:Point(s, d)
		local x, z, h = self:Frame(s)
		return x - sin(h) * d, z + cos(h) * d, h
	end

	function Path:Corners()
		local out = {{self.segments[1].x, self.segments[1].z}}

		for _, segment in ipairs(self.segments) do
			if segment.radius then
				local reach = segment.radius * math.tan(math.abs(segment.angle) / 2)
				out[#out + 1] = {
					segment.x + cos(segment.heading) * reach,
					segment.z + sin(segment.heading) * reach,
				}
			end
		end

		local x, z = self:Frame(self.length)
		out[#out + 1] = {x, z}
		return out
	end

	function Path:Offset(d)
		local corners = self:Corners()
		local out = {}

		for i, p in ipairs(corners) do
			local a, b = corners[math.max(i - 1, 1)], corners[math.min(i + 1, #corners)]
			local nx, nz = 0, 0

			for _, edge in ipairs{{a, p}, {p, b}} do
				local dx, dz = edge[2][1] - edge[1][1], edge[2][2] - edge[1][2]
				local length = math.sqrt(dx * dx + dz * dz)

				if length > 0 then
					local ex, ez = -dz / length, dx / length

					if nx == 0 and nz == 0 then
						nx, nz = ex, ez
					else
						local k = 1 / (1 + nx * ex + nz * ez)
						nx, nz = (nx + ex) * k, (nz + ez) * k
					end
				end
			end

			out[i] = {p[1] + nx * d, p[2] + nz * d}
		end

		return out
	end

	-- the path coordinates of a world point: the segment whose span holds it with the smallest offset, the ends extended
	function Path:Project(x, z)
		local best_s, best_d

		for i, segment in ipairs(self.segments) do
			local h, t, d = segment.heading

			if segment.radius then
				local r, sign = segment.radius, segment.sign
				local cx, cz = segment.x - sin(h) * r * sign, segment.z + cos(h) * r * sign
				local k = sign * math.sqrt((x - cx) ^ 2 + (z - cz) ^ 2)
				local now = math.atan2((x - cx) / k, -(z - cz) / k)
				local turn = (now - h + pi) % (2 * pi) - pi
				t = turn * r * sign
				d = r * sign - k
			else
				local dx, dz = x - segment.x, z - segment.z
				t = dx * cos(h) + dz * sin(h)
				d = -dx * sin(h) + dz * cos(h)
			end

			local from = i == 1 and -math.huge or 0
			local to = i == #self.segments and math.huge or segment.length

			if t >= from and t <= to and (not best_d or math.abs(d) < math.abs(best_d)) then
				best_s, best_d = segment.s0 + t, d
			end
		end

		return best_s, best_d
	end

	-- how far a ray from the path at s toward a side travels before it crosses a polyline, or fallback when it never does
	function Path:Reach(s, side, polyline, fallback)
		local ox, oz = self:Point(s, 0)
		local rx, rz = self:Point(s, side)
		rx, rz = rx - ox, rz - oz
		local best = math.huge

		for i = 1, #polyline - 1 do
			local a, b = polyline[i], polyline[i + 1]
			local ex, ez = b[1] - a[1], b[2] - a[2]
			local den = rx * ez - rz * ex

			if math.abs(den) > 1e-9 then
				local ax, az = a[1] - ox, a[2] - oz
				local t = (ax * ez - az * ex) / den
				local u = (ax * rz - az * rx) / den

				if t > 0 and u >= 0 and u <= 1 then best = math.min(best, t) end
			end
		end

		return best == math.huge and fallback or best
	end

	function Path:Breaks(spacing, d, arc_spacing, arc_step)
		local out = {}

		for _, segment in ipairs(self.segments) do
			local count

			if segment.radius then
				local length = math.abs(segment.angle) * (segment.radius - segment.sign * d)
				count = math.max(floor(length / arc_spacing + 0.5), math.ceil(math.abs(segment.angle) / arc_step))
			else
				count = floor(segment.length / spacing + 0.5)
			end

			count = math.max(count, 1)

			for k = 0, count - 1 do
				out[#out + 1] = segment.s0 + k / count * segment.length
			end
		end

		out[#out + 1] = self.length
		return out
	end
end

function street.SidewalkBounds(config)
	local back = config.curb == "slanted" and
		config.curb_run + config.curb_top or
		config.curb_width
	local back_d = config.width / 2 + config.gutter + back
	return back_d, back_d + config.sidewalk
end

-- the height a resolved street_strip config gives its sidewalk at a world point relative to the flat top: the settle field sinks broad
-- patches and each heave ({x, z, radius, height}, roots under a tree) lifts a dome
function street.SettleLift(config, x, z)
	local n = street.Noise(x / config.settle_size, z / config.settle_size, config.seed + 17) * 0.5 + 0.5
	local lift = -config.settle * config.age * math.max(n * 1.6 - 0.6, 0) ^ 2

	for _, heave in ipairs(config.heave) do
		local distance = math.sqrt((x - heave[1]) ^ 2 + (z - heave[2]) ^ 2)

		if distance < heave[3] then
			lift = lift + heave[4] * (1 - distance / heave[3]) ^ 2
		end
	end

	return lift
end

-- SettleLift where a point lies on a sidewalk of the street, 0 on the road and past the property lines
function street.GroundLift(config, path, x, z)
	local s, d = path:Project(x, z)
	local back_d, walk_d = street.SidewalkBounds(config)
	local side = d < 0 and -1 or 1

	if
		math.abs(d) < back_d or
		math.abs(d) > path:Reach(s, side, path:Offset(side * walk_d), walk_d)
	then
		return 0
	end

	return street.SettleLift(config, x, z)
end

props.AddGenerator(
	"street_strip",
	{
		category = "street",
		defaults = {
			age = 0,
			path = {start = {-10, 0}, heading = 0, {length = 20}},
			width = 6,
			cell = 0.25,
			curb = "slanted",
			curb_height = 0.15,
			curb_width = 0.2,
			curb_top = 0.2,
			curb_run = 0.07,
			curb_length = 1,
			curb_arc_length = 0.5,
			gutter = 0.26,
			gutter_length = 0.5,
			gutter_height = 0.02,
			sidewalk = 2.5,
			dust = 0.15,
			dust_variation = 0.3,
			patch_size = 5,
			edge_dust = 0.9,
			edge_width = 0.9,
			lanes = {-1.5, 1.5},
			track_gauge = 1.5,
			track_width = 0.3,
			track_clean = 0.25,
			road_material = "asphalt_worn_dusted",
			curb_material = "concrete_grey",
			gutter_material = "concrete_grey",
			sidewalk_material = "paving_paver",
			tiled = false,
			tile_gap = 0.007,
			tile_depth = 0.04,
			tile_jitter = 0.004,
			tile_tilt = 0.012,
			tile_cracked = 0.15,
			tile_missing = 0.05,
			settle = 0.04,
			settle_size = 3,
			heave = {},
			joint_material = "joint_fill",
			joint_depth = 0.005,
			joint_wash = 0.008,
			joint_hole = 0.02,
			joint_dirt = 0.2,
			joint_cell = 0.2,
			stone_tilt = 0.02,
			stone_sink = 0.02,
			rut_depth = 0.012,
			dip_depth = 0.01,
		},
		build = function(config, rng)
			local road, curbs, gutter, walk, joint = MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New()
			local collision = Collision.New()
			local path = street.Path(config.path)
			local L, W = path.length, config.width
			local seed = rng:Next() * 1000
			local across, along = floor(W / config.cell + 0.5), floor(L / config.cell + 0.5)
			local road_y = 0.01
			local tile = props.paving[config.road_material:gsub("_dusted$", "")]
			local first = road:Patch(across, along, function(t, s)
				local d = (t - 0.5) * W
				local x, z = path:Point(s * L, d)
				local tracks = 0

				for _, lane in ipairs(config.lanes) do
					for _, wheel in ipairs{-1, 1} do
						tracks = tracks + exp(-((d - lane - wheel * config.track_gauge / 2) / config.track_width) ^ 2)
					end
				end

				local dip = math.max(street.Noise(x / config.patch_size, z / config.patch_size, seed + 5), 0)
				local edge = math.min((W / 2 - math.abs(d)) / 0.3, 1)
				return x,
				road_y - (
						config.rut_depth * math.min(tracks, 1) + config.dip_depth * dip
					) * edge * config.age,
				z,
				x / tile,
				z / tile
			end)

			for j = 0, along do
				for i = 0, across do
					local d = (i / across - 0.5) * W
					road:SetVertexTextureBlend(
						first + j * (across + 1) + i,
						street.Dust(config, seed, j / along * L, d, {d + W / 2, W / 2 - d})
					)
				end
			end

			local pieces = path:Breaks(math.huge, 0, math.huge, math.rad(10))

			local function region(s0, s1, d0, d1, y0, y1)
				local points = {}

				for _, s in ipairs{s0, s1} do
					for _, d in ipairs{d0, d1} do
						local x, z = path:Point(s, d)
						points[#points + 1] = {x, y0, z}
						points[#points + 1] = {x, y1, z}
					end
				end

				collision:Points(points)
			end

			for k = 1, #pieces - 1 do
				region(pieces[k], pieces[k + 1], -W / 2, W / 2, 0, road_y)
			end

			local h, gh, gw = config.curb_height, config.gutter_height, config.gutter
			local profile

			if config.curb == "slanted" then
				local run, top = config.curb_run, config.curb_top
				profile = {
					{0, 0},
					{0, gh},
					{run, h - 0.008},
					{run + 0.008, h},
					{run + top - 0.008, h},
					{run + top, h - 0.008},
					{run + top, 0},
				}
			else
				local cw = config.curb_width
				profile = {{0, 0}, {0, h - 0.012}, {0.012, h}, {cw - 0.012, h}, {cw, h - 0.012}, {cw, 0}}
			end

			local gutter_profile = {
				{0.0035, 0},
				{0.0035, gh - 0.003},
				{0.0065, gh},
				{gw - 0.0065, gh},
				{gw - 0.0035, gh - 0.003},
				{gw - 0.0035, 0},
			}
			local curb_d = W / 2 + gw
			local back_d, walk_d = street.SidewalkBounds(config)
			local walk_tile = props.paving[config.sidewalk_material]
			local top = h - 0.005

			for _, segment in ipairs(path.segments) do
				assert(
					not segment.radius or segment.radius > back_d,
					"street arcs need a radius beyond the curbs"
				)
			end

			local function stone(mesh, contour, sa, sb, offset, side, tile_size)
				local ax, az = path:Point(sa, side * offset)
				local bx, bz = path:Point(sb, side * offset)
				local length = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
				local sink = rng:Next() * config.stone_sink * config.age
				local tilt_along = (rng:Next() * 2 - 1) * config.stone_tilt * config.age
				local tilt_across = (rng:Next() * 2 - 1) * config.stone_tilt * config.age

				mesh:Slab(
					{contour},
					length,
					function(u, v, w)
						local x0, z0 = path:Point(sa, side * (offset + u))
						local x1, z1 = path:Point(sb, side * (offset + u))
						local t = w / length
						local y = v - sink + tilt_along * (w - length / 2) + tilt_across * u
						return x0 + (x1 - x0) * t, y, z0 + (z1 - z0) * t
					end,
					tile_size
				)

				return length
			end

			local function clip(polygon, nu, nv, c)
				local out = {}

				for i, a in ipairs(polygon) do
					local b = polygon[i % #polygon + 1]
					local da, db = a[1] * nu + a[2] * nv - c, b[1] * nu + b[2] * nv - c

					if da <= 0 then out[#out + 1] = a end

					if (da < 0) ~= (db < 0) and da ~= db then
						local t = da / (da - db)
						out[#out + 1] = {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t}
					end
				end

				return out
			end

			-- each sidewalk tile is its own slab laid in rows along the path, showing one stone of the texture, so it can sink and tilt on its own.
			-- rows on arcs get as many tiles as fit their own radius, and a ray from the path to the property line clips the rows that reach it
			local function lay_tiles(side, property)
				local grid = assert(props.paving_grid[config.sidewalk_material], config.sidewalk_material .. " is not a tile grid")
				local cell_u, cell_v = grid.length, grid.width
				local repeat_size = props.paving[config.sidewalk_material]
				local reaches = {}

				local function reach(s)
					reaches[s] = reaches[s] or path:Reach(s, side, property, walk_d)
					return reaches[s]
				end

				local depth = config.tile_depth + config.settle + 0.02
				local holes = {}

				-- grout washes out where water runs and pools, and sinks there
				local function wash(x, z)
					return math.max(street.Noise(x / 2.5, z / 2.5, seed + 51) * 1.8 - 0.6, 0) * config.age
				end

				-- how soiled the grout is, which blends it from cement toward dark dirt and moss: more with age, in washed out and
				-- wet places (under the trees, in sunk patches, along the property line), less where people walk near the curb
				local function soiled(x, z, s, d)
					local lift = street.SettleLift(config, x, z)
					local dirt = config.joint_dirt + config.age * 0.6 + street.Noise(x / 4, z / 4, seed + 29) * 0.35 + wash(x, z) * 0.5 + math.max(lift, 0) * 12 + math.max(-lift, 0) * 6 + math.max(1 - (reach(s) - d) / 0.8, 0) * 0.3 - math.max(1 - (d - back_d) / 0.8, 0) * 0.2
					return math.min(math.max(dirt, 0), 1)
				end

				for _, heave in ipairs(config.heave) do
					depth = math.max(depth, config.tile_depth + config.settle + 0.02 + heave[4])
				end

				for _, segment in ipairs(path.segments) do
					local far = 0

					for k = 0, 32 do
						far = math.max(far, reach(segment.s0 + k / 32 * segment.length))
					end

					local row = 0
					local d0 = back_d

					while d0 < far do
						local dc = d0 + cell_v / 2
						local length = segment.radius and
							math.abs(segment.angle) * (
								segment.radius - segment.sign * side * dc
							)
							or
							segment.length
						local n = math.max(floor(length / cell_u + 0.5), 1)
						local shift = row % 2 * 0.5

						for k = shift > 0 and -1 or 0, n - 1 do
							local t0, t1 = (k + shift) / n, (k + 1 + shift) / n
							local ta, tb = math.max(t0, 0), math.min(t1, 1)
							local sa, sb = segment.s0 + ta * segment.length, segment.s0 + tb * segment.length
							local top_a = math.min(d0 + cell_v, reach(sa)) - d0
							local top_b = math.min(d0 + cell_v, reach(sb)) - d0
							local sn0, sn1 = segment.s0 + t0 * segment.length, segment.s0 + t1 * segment.length
							local cx, cz = path:Point((sn0 + sn1) / 2, side * dc)
							local sunk = -street.SettleLift(config, cx, cz) / math.max(config.settle * config.age, 1e-6)
							local gap = config.tile_gap * (0.6 + rng:Next() * 0.8) / 2
							local missing = rng:Next() < config.tile_missing * config.age * (0.3 + sunk)
							local laid = tb > ta + 1e-6 and math.max(top_a, top_b) > 2 * gap

							if laid and missing then
								holes[#holes + 1] = {sn0, sn1, d0, d0 + cell_v}
							elseif laid then
								local tile_length = (t1 - t0) * length
								local stone_row = floor(rng:Next() * grid.rows)
								local u0 = (floor(rng:Next() * grid.tiles) + grid.bond * stone_row) * cell_u
								local v0 = stone_row * cell_v
								local gs, gd = gap / tile_length, gap / cell_v
								local fa, fb = (ta - t0) / (t1 - t0) + gs, (tb - t0) / (t1 - t0) - gs
								local outline = {{u0 + fa * cell_u, v0 + gd * cell_v}, {u0 + fb * cell_u, v0 + gd * cell_v}}

								for _, corner in ipairs{{fb, top_b}, {fa, top_a}} do
									if corner[2] > 2 * gap then
										outline[#outline + 1] = {u0 + corner[1] * cell_u, v0 + (corner[2] - gap)}
									end
								end

								local pieces = {outline}

								if rng:Next() < config.tile_cracked * config.age then
									local pu, pv = u0 + (0.25 + rng:Next() * 0.5) * cell_u, v0
									local qu, qv = u0 + (0.25 + rng:Next() * 0.5) * cell_u, v0 + cell_v
									local nu, nv = qv - pv, pu - qu
									local norm = math.sqrt(nu * nu + nv * nv)
									nu, nv = nu / norm, nv / norm
									local c = pu * nu + pv * nv
									pieces = {clip(outline, nu, nv, c - gap * 0.5), clip(outline, -nu, -nv, -c - gap * 0.5)}
								end

								local jitter, tilt = config.tile_jitter * config.age, config.tile_tilt * config.age
								local offset = (rng:Next() * 2 - 1) * jitter
								local tilt_s = (rng:Next() * 2 - 1) * tilt
								local tilt_d = (rng:Next() * 2 - 1) * tilt

								for _, piece in ipairs(pieces) do
									if #piece >= 3 then
										local piece_offset = offset + (#pieces > 1 and (rng:Next() * 2 - 1) * jitter or 0)
										local piece_s = tilt_s + (#pieces > 1 and (rng:Next() * 2 - 1) * tilt * 0.5 or 0)
										local piece_d = tilt_d + (#pieces > 1 and (rng:Next() * 2 - 1) * tilt * 0.5 or 0)
										local first = walk:GetVertexCount()

										walk:Slab(
											{piece},
											depth,
											function(u, v, w)
												local fs, fd = (u - u0) / cell_u, (v - v0) / cell_v
												local x, z = path:Point(sn0 + fs * (sn1 - sn0), side * (d0 + fd * cell_v))
												local y = top + street.SettleLift(config, x, z) + piece_offset + piece_s * (
														fs - 0.5
													) * tile_length + piece_d * (
														fd - 0.5
													) * cell_v
												return x, y - w, z
											end,
											repeat_size,
											{end_cap = false}
										)

										for i = first, walk:GetVertexCount() - 1 do
											walk:SetVertexTextureBlend(i, 0)
										end
									end
								end
							end
						end

						d0 = d0 + cell_v
						row = row + 1
					end
				end

				-- the grout follows the ground just below the slabs, so the joints read filled; it sinks where it washed out and
				-- further in missing slab holes, and soils from cement toward dark dirt and moss
				local function hole(s, d)
					for _, h in ipairs(holes) do
						if s >= h[1] and s <= h[2] and d >= h[3] and d <= h[4] then
							return config.joint_hole
						end
					end

					return 0
				end

				local function fill_point(segment, u, t)
					local s = segment.s0 + u * segment.length
					local d = back_d + (side > 0 and 1 - t or t) * (reach(s) - back_d)
					local x, z = path:Point(s, side * d)
					return x, z, s, d
				end

				for _, segment in ipairs(path.segments) do
					local far = 0

					for k = 0, 32 do
						far = math.max(far, reach(segment.s0 + k / 32 * segment.length))
					end

					local length = segment.radius and
						math.abs(segment.angle) * (
							segment.radius - segment.sign * side * (
								back_d + far
							) / 2
						)
						or
						segment.length
					local columns = math.max(floor(length / config.joint_cell + 0.5), 1)
					local rows = math.max(math.ceil((far - back_d) / config.joint_cell), 1)
					local first = joint:Patch(columns, rows, function(u, t)
						local x, z, s, d = fill_point(segment, u, t)
						return x,
						top + street.SettleLift(config, x, z) - config.joint_depth - wash(x, z) * config.joint_wash - hole(s, d),
						z,
						x,
						z
					end)

					for j = 0, rows do
						for i = 0, columns do
							local x, z, s, d = fill_point(segment, i / columns, j / rows)
							joint:SetVertexTextureBlend(first + j * (columns + 1) + i, soiled(x, z, s, d))
						end
					end
				end
			end

			for _, side in ipairs{-1, 1} do
				local stones = path:Breaks(config.curb_length, side * curb_d, config.curb_arc_length, math.huge)
				-- a strip of joint fill under the gutter stones, below the lowest a settled stone sits, shows in the seams
				-- against the road and the curb and between the stones; gutters stay wet, so it is mossier
				local seam_y = math.min(road_y, gh - (config.stone_sink + config.stone_tilt * gw) * config.age) - 0.002
				local seam_columns = math.max(floor(L / 0.5 + 0.5), 1)
				local seam_first = joint:Patch(seam_columns, 1, function(u, t)
					local x, z = path:Point(u * L, side * (W / 2 - 0.005 + (side > 0 and 1 - t or t) * (gw + 0.01)))
					return x, seam_y, z, x, z
				end)

				for i = seam_first, joint:GetVertexCount() - 1 do
					local position = joint.vertices[i].position
					local x, z = position[0], position[2]
					joint:SetVertexTextureBlend(
						i,
						math.min(
							math.max(
								config.joint_dirt + config.age * 0.6 + 0.25 + street.Noise(x / 3, z / 3, seed + 31) * 0.4,
								0
							),
							1
						)
					)
				end

				for k = 1, #stones - 1 do
					local a, b = stones[k], stones[k + 1]
					local length = stone(curbs, profile, a + 0.003, b - 0.003, curb_d, side, 0.5)
					local count = math.max(1, floor(length / config.gutter_length + 0.5))

					for i = 0, count - 1 do
						stone(
							gutter,
							gutter_profile,
							a + (b - a) * i / count + 0.0035,
							a + (b - a) * (i + 1) / count - 0.0035,
							W / 2,
							side,
							0.5
						)
					end
				end

				for k = 1, #pieces - 1 do
					local hull = {}

					for _, p in ipairs(profile) do
						for _, s in ipairs{pieces[k], pieces[k + 1]} do
							local x, z = path:Point(s, side * (curb_d + p[1]))
							hull[#hull + 1] = {x, p[2], z}
						end
					end

					collision:Points(hull)
					region(pieces[k], pieces[k + 1], side * W / 2, side * curb_d, 0, gh)
				end

				local property = path:Offset(side * walk_d)

				for _, breaks in ipairs{stones, pieces} do
					local outline = {}

					for _, s in ipairs(breaks) do
						local x, z = path:Point(s, side * back_d)
						outline[#outline + 1] = {x, z}
					end

					for i = #property, 1, -1 do
						outline[#outline + 1] = property[i]
					end

					if breaks == stones and config.tiled then
						lay_tiles(side, property)
					elseif breaks == stones then
						local walk_first = walk:GetVertexCount()

						walk:Slab(
							{outline},
							top,
							function(u, v, w)
								return u, top - w, v
							end,
							walk_tile,
							{end_cap = false}
						)

						for i = walk_first, walk:GetVertexCount() - 1 do
							walk:SetVertexTextureBlend(i, 0)
						end
					else
						local points, triangles = MeshBuilder.Triangulate({outline})

						for _, t in ipairs(triangles) do
							local a, b, c = points[t[1]], points[t[2]], points[t[3]]

							if math.abs((b[1] - a[1]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[1] - a[1])) > 1e-3 then
								local prism = {}

								for _, p in ipairs{a, b, c} do
									prism[#prism + 1] = {p[1], 0, p[2]}
									prism[#prism + 1] = {p[1], top, p[2]}
								end

								collision:Points(prism)
							end
						end
					end
				end
			end

			return {
				{
					mesh = road:Build{name = "props_street_road", static = true},
					material = props.GetMaterial(config.road_material, config.age),
				},
				{
					mesh = curbs:Build{name = "props_street_curbs", static = true},
					material = props.GetMaterial(config.curb_material, config.age),
				},
				{
					mesh = gutter:Build{name = "props_street_gutter", static = true},
					material = props.GetMaterial(config.gutter_material, config.age),
				},
				{
					mesh = walk:Build{name = "props_street_sidewalk", static = true},
					material = props.GetMaterial(config.sidewalk_material, config.age),
				},
				{
					mesh = joint:Build{name = "props_street_joints", static = true},
					material = props.GetMaterial(config.joint_material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.8,
					SurfaceType = "asphalt",
				},
			}
		end,
	}
)
props.AddGenerator(
	"tree_grate",
	{
		category = "street",
		defaults = {
			age = 0,
			size = 1,
			thickness = 0.03,
			opening = 0.24,
			band = 0.045,
			border = 0.06,
			slots = 36,
			slot_width = 0.62,
			slot_max = 0.032,
			corner_hole = 0.032,
			material = "cast_iron",
			soil_material = "soil",
		},
		build = function(config)
			local grate, soil = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local half = config.size / 2
			local t = config.thickness
			local inner = half - config.border
			local contours = {
				MeshBuilder.Subdivide({{-half, -half}, {half, -half}, {half, half}, {-half, half}}, 0.05),
			}
			local opening = {}

			for i = 0, 47 do
				local angle = i / 48 * pi * 2
				opening[#opening + 1] = {cos(angle) * config.opening, sin(angle) * config.opening}
			end

			contours[2] = opening
			local corner_distance = (inner - config.corner_hole - 0.01) * math.sqrt(2)

			for k = 0, 3 do
				local angle = pi / 4 + k * pi / 2
				local cx, cz = cos(angle) * corner_distance, sin(angle) * corner_distance
				local hole = {}

				for i = 0, 15 do
					local a = i / 16 * pi * 2
					hole[#hole + 1] = {cx + cos(a) * config.corner_hole, cz + sin(a) * config.corner_hole}
				end

				contours[#contours + 1] = hole
			end

			local r_in = config.opening + config.band
			local stop = corner_distance - config.corner_hole - 0.025

			for k = 0, config.slots - 1 do
				local angle = (k + 0.5) / config.slots * pi * 2
				local c, s = cos(angle), sin(angle)
				local r_out = math.min(inner / math.max(math.abs(c), math.abs(s)), stop)
				local spacing = pi * 2 / config.slots
				local w_in = math.min(spacing * r_in * config.slot_width, config.slot_max) / 2
				local w_out = math.min(spacing * r_out * config.slot_width, config.slot_max) / 2
				local a, b = r_in + w_in, r_out - w_out
				local slot = {}

				for i = 0, 6 do
					local phi = -pi / 2 + i / 6 * pi
					local along, across = b + cos(phi) * w_out, sin(phi) * w_out
					slot[#slot + 1] = {c * along - s * across, s * along + c * across}
				end

				for i = 0, 6 do
					local phi = pi / 2 + i / 6 * pi
					local along, across = a + cos(phi) * w_in, sin(phi) * w_in
					slot[#slot + 1] = {c * along - s * across, s * along + c * across}
				end

				contours[#contours + 1] = slot
			end

			grate:Slab(contours, t, function(u, v, w)
				return u, t - w, v
			end, 0.4)

			soil:Patch(16, 16, function(a, b)
				local x, z = (b - 0.5) * (config.size - 0.02), (a - 0.5) * (config.size - 0.02)
				local r = math.sqrt(x * x + z * z)
				local mound = math.max(0, 1 - r / config.opening) ^ 2 * 0.025
				return x, 0.004 + mound, z, x / 0.5, z / 0.5
			end)

			for _, side in ipairs{-1, 1} do
				collision:Box(0, t / 2, side * half / 2, config.size, t, half)
			end

			return {
				{
					mesh = grate:Build{name = "props_tree_grate", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = soil:Build{name = "props_tree_grate_soil", static = true},
					material = props.GetMaterial(config.soil_material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.8,
					SurfaceType = "metal",
				},
			}
		end,
	}
)
props.AddGenerator(
	"tree_planter",
	{
		category = "street",
		defaults = {
			age = 0,
			width = 1.2,
			depth = 1.2,
			height = 0.2,
			stone_width = 0.12,
			stone_length = 0.6,
			soil = 0.06,
			material = "granite_light",
			soil_material = "soil",
		},
		build = function(config, rng)
			local border, soil = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local hw, hd, h, sw = config.width / 2, config.depth / 2, config.height, config.stone_width
			local jitter = rng:Fork("stones")

			local function run(from, to, fixed, along_x)
				local length = to - from
				local count = math.max(1, floor(length / config.stone_length + 0.5))
				local each = length / count

				for k = 0, count - 1 do
					local mid = from + (k + 0.5) * each
					local lift = jitter:Range(-0.004, 0.004)
					local size = each - 0.008

					if along_x then
						border:Box(mid, (h + lift) / 2, fixed, size, h + lift, sw, 0.008, 0.5)
					else
						border:Box(fixed, (h + lift) / 2, mid, sw, h + lift, size, 0.008, 0.5)
					end
				end

				if along_x then
					collision:Box((from + to) / 2, h / 2, fixed, length, h, sw)
				else
					collision:Box(fixed, h / 2, (from + to) / 2, sw, h, length)
				end
			end

			run(-hw, hw, -hd + sw / 2, true)
			run(-hw, hw, hd - sw / 2, true)
			run(-hd + sw, hd - sw, -hw + sw / 2, false)
			run(-hd + sw, hd - sw, hw - sw / 2, false)
			local iw, id = hw - sw, hd - sw
			local top = h - config.soil

			soil:Patch(12, 12, function(a, b)
				local x, z = (b * 2 - 1) * iw, (a * 2 - 1) * id
				local mound = (1 - (x / iw) ^ 2) * (1 - (z / id) ^ 2) * 0.03
				return x, top + mound, z, x / 0.5, z / 0.5
			end)

			collision:Box(0, top / 2, 0, iw * 2, top, id * 2)
			return {
				{
					mesh = border:Build{name = "props_tree_planter", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = soil:Build{name = "props_tree_planter_soil", static = true},
					material = props.GetMaterial(config.soil_material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.8,
					SurfaceType = "rock",
				},
			}
		end,
	}
)
props.AddGenerator(
	"ramp",
	{
		category = "street",
		defaults = {
			age = 0,
			width = 1.1,
			depth = 0.9,
			height = 0.3,
			lip = 0.012,
			material = "concrete_grey",
		},
		build = function(config)
			local mesh = MeshBuilder.New()
			local collision = Collision.New()
			local d, h, lip = config.depth, config.height, config.lip
			local profile = {{0, 0}, {0, lip}, {d, h}, {d, 0}}
			local hw = config.width / 2

			local function map(u, v, w)
				return -hw + w, v, u - d
			end

			mesh:Slab({profile}, config.width, map, 0.5)
			local points = {}

			for _, p in ipairs(profile) do
				for _, w in ipairs{0, config.width} do
					points[#points + 1] = {map(p[1], p[2], w)}
				end
			end

			collision:Points(points)
			return {
				{
					mesh = mesh:Build{name = "props_ramp", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.8,
					SurfaceType = "concrete",
				},
			}
		end,
	}
)
props.AddGenerator(
	"sign_stand",
	{
		category = "furniture",
		defaults = {
			age = 0,
			width = 0.6,
			panel = 1.3,
			deep = 0.16,
			lift = 0.35,
			band = 0.35,
			face = false,
			mass = 9,
			material = "plastic_red",
			material2 = "canvas_yellow",
			frame_material = "aluminium_white",
			leg_material = "metal_steel",
		},
		build = function(config)
			local face, band, frame, legs = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local w, p, d, lift = config.width, config.panel, config.deep, config.lift
			local cy = lift + p / 2
			face:Box(0, cy, 0, w, p, d, 0.004, 1)
			local printed

			if config.face then
				printed = MeshBuilder.New()

				for _, side in ipairs{-1, 1} do
					printed:Slab(
						{{{0, 0}, {1, 0}, {1, 1}, {0, 1}}},
						0.001,
						function(u, v, t)
							return side * (u - 0.5) * w, lift + p - v * p, side * (d / 2 + 0.001 + t)
						end,
						1
					)
				end
			else
				band:Box(0, lift + p * 0.68, 0, w * 0.82, p * config.band, d + 0.004, 0.002, 1)
			end

			frame:Box(0, lift + p + 0.015, 0, w + 0.02, 0.03, d + 0.02, 0.005, 0.5)
			frame:Box(0, lift - 0.015, 0, w + 0.02, 0.03, d + 0.02, 0.005, 0.5)

			for _, side in ipairs{-1, 1} do
				frame:Box(side * (w / 2 + 0.005), cy, 0, 0.02, p, d + 0.02, 0.004, 0.5)
				local x = side * (w / 2 - 0.06)
				pipe(legs, {x, 0.03, 0}, {x, lift - 0.03, 0}, 0.015, 8)
				legs:Box(x, 0.015, 0, 0.04, 0.03, 0.5, 0.004, 0.5)
				collision:Box(x, 0.015, 0, 0.04, 0.03, 0.5)
			end

			legs:Box(0, lift * 0.45, 0, w - 0.12, 0.025, 0.025, 0.003, 0.5)
			collision:Box(0, (lift - 0.03 + lift + p + 0.03) / 2, 0, w + 0.02, p + 0.06, d + 0.02)
			collision:Box(0, lift * 0.45, 0, w - 0.12, lift * 0.9, 0.03)
			local parts = {}

			for _, entry in ipairs{
				{face, config.material},
				{band, config.material2},
				{frame, config.frame_material},
				{legs, config.leg_material},
			} do
				if not entry[1]:IsEmpty() then
					parts[#parts + 1] = {
						mesh = entry[1]:Build{name = "props_sign_stand", static = true},
						material = props.GetMaterial(entry[2], config.age),
					}
				end
			end

			if printed then
				local design = table.copy(config.face)
				design.size = {w, p}
				parts[#parts + 1] = {
					mesh = printed:Build{name = "props_sign_stand_face", static = true},
					material = signs.Material(design),
				}
			end

			parts.physics = collision:Build{
				Mass = config.mass,
				AutomaticMass = false,
				CollisionMargin = furniture.MARGIN,
				Friction = 0.6,
				Restitution = 0.1,
				SurfaceType = "metal",
			}
			return parts
		end,
	}
)
props.AddPreset("street", "street_worn", "street_strip", {seed = 1})
props.AddPreset(
	"street",
	"street_ravelled",
	"street_strip",
	{
		seed = 2,
		road_material = "asphalt_ravelled_dusted",
		dust = 0.4,
		edge_dust = 1.1,
	}
)
props.AddPreset(
	"street",
	"street_fresh",
	"street_strip",
	{
		seed = 3,
		road_material = "asphalt_fresh_dusted",
		dust = 0,
		edge_dust = 0.7,
		dust_variation = 0.2,
	}
)
props.AddPreset(
	"street",
	"street_bend",
	"street_strip",
	{
		seed = 5,
		path = {
			start = {-8, -4},
			heading = 0,
			{length = 5},
			{radius = 9, angle = 50},
			{length = 4},
		},
		sidewalk_material = "paving_bluestone",
	}
)
props.AddPreset("street", "tree_grate", "tree_grate", {seed = 1})
props.AddPreset("street", "tree_planter", "tree_planter", {seed = 1})
props.AddPreset("street", "tree_planter_long", "tree_planter", {seed = 2, width = 2.4})
props.AddPreset("street", "ramp_house", "ramp", {seed = 1})
props.AddPreset(
	"street",
	"ramp_curb",
	"ramp",
	{seed = 2, width = 1.4, depth = 0.6, height = 0.14}
)
props.AddPreset("furniture", "sign_stand_red", "sign_stand", {seed = 1})
props.AddPreset(
	"furniture",
	"sign_stand_blue",
	"sign_stand",
	{
		seed = 2,
		material = "plastic_blue",
		material2 = "plastic_white",
		panel = 1.1,
		age = 0.5,
	}
)
return street
