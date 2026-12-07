local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local street = import("lua/props/street.lua")
local exp, floor = math.exp, math.floor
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
			road_uv = "world",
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
				local u, v = x / tile, z / tile

				if config.road_uv == "path" then u, v = d / tile, s * L / tile end

				return x,
				road_y - (
						config.rut_depth * math.min(tracks, 1) + config.dip_depth * dip
					) * edge * config.age,
				z,
				u,
				v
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

			local seam_y = math.min(
					road_y,
					config.gutter_height - (
							config.stone_sink + config.stone_tilt * config.gutter
						) * config.age
				) - 0.002

			for _, side in ipairs{-1, 1} do
				road:Patch(along, 1, function(s, t)
					local x, z = path:Point(s * L, side * W / 2)
					local y = math.lerp(side > 0 and t or 1 - t, seam_y - 0.002, road_y)
					return x, y, z, s * L / tile, y / tile
				end)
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
