local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local banana = {}
local cos, sin, rad, max, min, ceil, abs = math.cos, math.sin, math.rad, math.max, math.min, math.ceil, math.abs
local UP = Vec3(0, 1, 0)

local function lerp_range(range, k)
	return range[1] + (range[2] - range[1]) * k
end

local function smoothstep(a, b, x)
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

local function blade_shape(t, exponent, bias)
	return (1 - abs(2 * t ^ bias - 1) ^ exponent) ^ (1 / exponent)
end

local function cuts_for_half(rng, leaf)
	local cuts = {}
	local count = math.floor(leaf.tears * leaf.length * rng:Range(0.6, 1.4) + rng:Next())

	for _ = 1, count do
		cuts[#cuts + 1] = {
			v = rng:Range(0.08, 0.96),
			root = 1 - rng:Range(leaf.tear_depth[1], leaf.tear_depth[2]),
		}
	end

	table.sort(cuts, function(a, b)
		return a.v < b.v
	end)

	local out = {{v = 0, root = 1}}

	for _, cut in ipairs(cuts) do
		if cut.v - out[#out].v > 0.025 then out[#out + 1] = cut end
	end

	if 1 - out[#out].v < 0.025 then out[#out] = nil end

	out[#out + 1] = {v = 1, root = 1}
	return out
end

local function ramp(s, root)
	if root >= 1 then return 0 end

	return math.clamp((s - root) / (1 - root), 0, 1)
end

function banana.AddLeaf(mesh, rng, spine, side0, leaf)
	local first_vertex, first_index = mesh:GetVertexCount(), mesh:GetIndexCount()
	local columns = leaf.columns
	local arc_x, arc_y = {[0] = 0}, {[0] = 0}

	for j = 1, columns do
		local angle = leaf.fold - leaf.curl * (j - 0.5) / columns
		arc_x[j] = arc_x[j - 1] + cos(angle) / columns
		arc_y[j] = arc_y[j - 1] + sin(angle) / columns
	end

	local half_width = leaf.length * leaf.width * 0.5
	local gap = leaf.tear_gap / leaf.length
	local wave_scale = leaf.length / leaf.wave_length * math.pi * 2
	local outer_chain = mesh:GetChain()
	mesh:SetChain(unpack(trees.Chain(spine)))

	for _, sign in ipairs{1, -1} do
		local cuts = cuts_for_half(rng, leaf)
		local wave_phase = rng:Next() * math.pi * 2
		local wave_phase2 = rng:Next() * math.pi * 2
		local warp_phase = {rng:Next() * math.pi * 2, rng:Next() * math.pi * 2}
		local swell_phase = {rng:Next() * math.pi * 2, rng:Next() * math.pi * 2}
		local wave = leaf.edge_wave * (
				1 + leaf.wave_tension * max(1 - (#cuts - 2) / 4, 0)
			) / max(half_width, 0.01)

		for c = 1, #cuts - 1 do
			local low, high = cuts[c], cuts[c + 1]
			local free_root = max(low.root, high.root)
			local strip_phase = rng:Next()
			local strip_angle = rng:Next() < leaf.strip_hang and
				rad(rng:Range(leaf.strip_hang_angle[1], leaf.strip_hang_angle[2])) or
				rad(rng:Next() ^ 2 * leaf.strip_droop)
			local strip_twist = rad(rng:Range(-10, 10))
			local root_j = free_root * columns
			local root_j0 = math.floor(min(root_j, columns - 1))
			local root_k = root_j - root_j0
			local root_x = arc_x[root_j0] + (arc_x[root_j0 + 1] - arc_x[root_j0]) * root_k
			local root_y = arc_y[root_j0] + (arc_y[root_j0 + 1] - arc_y[root_j0]) * root_k
			local rows = max(1, ceil((high.v - low.v) * max(leaf.rows, leaf.length / leaf.wave_length * 6)))
			local max_gap = (high.v - low.v) * 0.3
			local grid = {}

			for r = 0, rows do
				local u = r / rows
				local row = {}
				grid[r] = row

				for j = 0, columns do
					local s = j / columns
					local free = ramp(s, free_root)
					local v_low = low.v + min(gap, max_gap) * ramp(s, low.root)
					local v_high = high.v - min(gap, max_gap) * ramp(s, high.root)
					local t = math.clamp(v_low + (v_high - v_low) * u + leaf.vein_slant * s, 0, 1)
					local pos, dir, _, reach = trees.Sample(spine, leaf.blade_start + t * (1 - leaf.blade_start))
					local side = (side0 - dir * side0:GetDot(dir)):GetNormalized():GetRotated(dir, leaf.twist * t)
					local up = side:GetCross(dir)
					local h = half_width * blade_shape(t, leaf.blade_shape, leaf.blade_bias)
					local phase = t * wave_scale + wave_phase + leaf.wave_warp * (
							sin(t * 5 + warp_phase[1]) + 0.5 * sin(t * 12 + warp_phase[2])
						)
					local swell = math.clamp(
						0.55 + 0.5 * sin(t * 4.4 + swell_phase[1]) + 0.3 * sin(t * 10 + swell_phase[2]),
						0.05,
						1.4
					)
					local y = arc_y[j] + wave * s * s * smoothstep(0, 0.15, t) * swell * (
							sin(phase) + 0.35 * sin(t * wave_scale * 0.55 + wave_phase2)
						)
					local offset = side * (sign * arc_x[j] * h) + up * (y * h)

					if free > 0 then
						local root = side * (sign * root_x * h) + up * (root_y * h)
						offset = root + (
								offset - root
							):GetRotated(dir, sign * free * (strip_angle + strip_twist * (u - 0.5)))
					end

					local p = pos + offset
					local midrib_stiffness = trees.Stiffness(reach, leaf.flex)
					local stiffness = max(trees.StiffnessAlong(midrib_stiffness, offset, leaf.flex) - free * leaf.strip_flex, 0)
					mesh:SetColor(
						min(t * (0.3 + 0.7 * s) + free * 0.5, 1),
						leaf.phase + (strip_phase - leaf.phase) * free,
						stiffness
					)
					row[j] = mesh:Vertex(p.x, p.y, p.z, up.x, up.y, up.z, 0.5 + 0.5 * sign * s, t)
				end
			end

			for r = 0, rows - 1 do
				for j = 0, columns - 1 do
					local a, b, c, d = grid[r][j], grid[r + 1][j], grid[r + 1][j + 1], grid[r][j + 1]

					if sign > 0 then mesh:Quad(a, d, c, b) else mesh:Quad(a, b, c, d) end
				end
			end
		end
	end

	mesh:BuildNormals(first_vertex, first_index)
	mesh:WeldNormals(first_vertex)
	mesh:RestoreChain(outer_chain)
end

local function sub_spine(spine, t_start, t_end, radius_start, radius_end)
	local pos, dir, _, reach = trees.Sample(spine, t_start)
	local points = {{pos = pos, dir = dir, t = t_start, reach = reach}}

	for _, point in ipairs(spine) do
		if point.t >= t_end then break end

		if point.t > t_start then points[#points + 1] = point end
	end

	pos, dir, _, reach = trees.Sample(spine, t_end)
	points[#points + 1] = {pos = pos, dir = dir, t = t_end, reach = reach}
	local out = {}

	for i, point in ipairs(points) do
		local k = (i - 1) / max(#points - 1, 1)
		out[i] = {
			pos = point.pos,
			dir = point.dir,
			t = point.t,
			reach = point.reach,
			radius = radius_start + (radius_end - radius_start) * k,
		}
	end

	return out
end

banana.SubSpine = sub_spine

local function stem_frame(points, t)
	local pos, dir, radius = trees.Sample(points, math.clamp(t, 0, 1))
	local e1 = (Vec3(1, 0, 0) - dir * dir.x):GetNormalized()
	return pos, radius, e1, e1:GetCross(dir)
end

function banana.AddSheath(mesh, rng, points, stem_length, sheath)
	local first_vertex, first_index = mesh:GetVertexCount(), mesh:GetIndexCount()
	local length = (sheath.t1 - sheath.t0) * stem_length
	local strip_span = sheath.span / sheath.strips
	local rows = sheath.rows

	for strip = 1, sheath.strips do
		local a_center = sheath.yaw - sheath.span / 2 + (strip - 0.5) * strip_span
		local half = strip_span * 0.5 * (sheath.strips > 1 and rng:Range(0.75, 0.95) or 1)
		local attach = sheath.strips > 1 and rng:Range(0.6, 0.9) or 1
		local top = sheath.strips > 1 and rng:Range(0.85, 1) or 1
		local hangs = rng:Next() < sheath.hang
		local bend = sheath.peel * rng:Range(0.2, 1) * rad(hangs and 165 or 55)
		local phase = rng:Next()
		local u_offset, v_offset = rng:Next(), rng:Next()
		local grid = {}
		local radial_offset, height = 0, 0

		for r = 0, rows do
			local v = top * r / rows

			if r > 0 then
				local theta = v <= attach and 0 or bend * ((v - attach) / (1 - attach)) ^ 1.5
				local step = length * top / rows
				radial_offset = radial_offset + sin(theta) * step
				height = height + cos(theta) * step
			end

			local open = sheath.collar_span and smoothstep(0.55, 1, v) or 0
			local width = half * (
					1 - 0.75 * smoothstep(top * 0.75, top, v) * (
						sheath.strips > 1 and
						1 or
						0
					)
				) * (
					1 + (
						sheath.strips > 1 and
						rng:Range(-0.12, 0.12) or
						0
					)
				)

			if sheath.collar_span then
				width = width + (sheath.collar_span * 0.5 - width) * open
			end

			local axis, radius, e1, e2 = stem_frame(points, sheath.t0 + height / stem_length)
			radius = radius + sheath.layer + radial_offset + sheath.flare * open * open
			local flex = min(radial_offset / 0.25, 1)
			mesh:SetColor(flex, phase, 1 - 0.85 * flex)
			local row = {}
			grid[r] = row

			for j = 0, sheath.columns do
				local a = a_center + (j / sheath.columns * 2 - 1) * width
				local radial = e1 * cos(a) + e2 * sin(a)
				local p = axis + radial * radius
				row[j] = mesh:Vertex(
					p.x,
					p.y,
					p.z,
					radial.x,
					radial.y,
					radial.z,
					u_offset + (a - a_center) * radius / sheath.tile,
					v_offset + height / sheath.tile
				)
			end
		end

		for r = 0, rows - 1 do
			for j = 0, sheath.columns - 1 do
				mesh:Quad(grid[r][j], grid[r + 1][j], grid[r + 1][j + 1], grid[r][j + 1])
			end
		end
	end

	mesh:BuildNormals(first_vertex, first_index)
	local axis, radius, e1, e2 = stem_frame(points, sheath.t1)
	return axis + (
			e1 * cos(sheath.yaw) + e2 * sin(sheath.yaw)
		) * (
			radius + sheath.layer + sheath.flare
		)
end

function banana.BuildBanana(config, rng)
	local stem_rng = rng:Fork("stem")
	local stem = MeshBuilder.New()
	local sheaths = MeshBuilder.New()
	local leaf_meshes = {}
	local leaf_order = {}

	local function leaf_mesh(material)
		if not leaf_meshes[material] then
			leaf_meshes[material] = MeshBuilder.New()
			leaf_order[#leaf_order + 1] = material
		end

		return leaf_meshes[material]
	end

	local dead_sheaths = MeshBuilder.New()
	local maturity = config.maturity
	local size = 0.25 + 0.75 * maturity
	local petiole_radius = config.petiole_radius * size ^ 0.8
	local sheath_layer = config.sheath_layer * size
	local stem_height = stem_rng:Pick(config.stem_height) * size
	local azimuth = stem_rng:Next() * math.pi * 2
	local lean = rad(stem_rng:Pick(config.lean))
	local points = trees.Grow(
		stem_rng,
		Vec3(0, -0.1, 0),
		Vec3(sin(lean) * cos(azimuth), cos(lean), sin(lean) * sin(azimuth)),
		stem_height,
		config.stem_radius * size ^ 0.8,
		{taper = config.stem_taper, curve = stem_rng:Pick(config.curve), noise = 1},
		12
	)

	for _, point in ipairs(points) do
		point.radius = point.radius * (1 + config.stem_flare * math.exp(-(point.pos.y + 0.1) / 0.25))
	end

	trees.AddTube(
		stem,
		points,
		12,
		config.stem_tile,
		0,
		function()
			return 1
		end,
		true
	)

	local top = points[#points]
	local leaf_rng = rng:Fork("leaves")
	local count = max(
		3,
		math.floor(leaf_rng:Int(config.leaves[1], config.leaves[2]) * (0.45 + 0.55 * maturity) + 0.5)
	)
	local spin = leaf_rng:Next() * math.pi * 2
	local golden = rad(137.5)

	if config.cigar[2] > 0 then
		local cigar_length = leaf_rng:Pick(config.cigar) * size
		local cigar = trees.Grow(
			leaf_rng,
			top.pos - top.dir * 0.05,
			(
				top.dir + Vec3(leaf_rng:Range(-0.08, 0.08), 0, leaf_rng:Range(-0.08, 0.08))
			):GetNormalized(),
			cigar_length,
			top.radius * 0.35,
			{taper = 0.9, curve = 8, noise = 2},
			6
		)
		stem:SetChain(unpack(trees.Chain(cigar)))
		stem:SetColor(0, leaf_rng:Next(), 1)

		trees.AddTube(
			stem,
			cigar,
			8,
			config.stem_tile,
			0,
			function(point)
				return trees.Stiffness(point.reach, config.leaf_flex)
			end,
			true
		)

		stem:ClearChain()
	end

	local function leaf_settings(leaf_length, age, wither)
		local shred = leaf_rng:Next() ^ 2 * config.shred
		return {
			length = leaf_length,
			width = config.leaf_width * (0.55 + 0.45 * maturity),
			blade_shape = config.blade_shape,
			blade_bias = 1,
			fold = rad(
				lerp_range(config.fold, age) + (
						config.wither_fold - lerp_range(config.fold, age)
					) * wither
			),
			curl = rad(lerp_range(config.curl, age) + config.wither_curl * wither),
			twist = rad(leaf_rng:Range(-1, 1) * config.twist),
			edge_wave = config.edge_wave * size * (1 + 2 * wither),
			wave_length = leaf_rng:Pick(config.wave_length) * size,
			wave_tension = config.wave_tension,
			wave_warp = config.wave_warp,
			tears = lerp_range(config.tears, age) * (
					1 + wither
				) * (
					0.2 + 0.8 * maturity
				) * (
					0.3 + shred
				),
			tear_depth = {min(config.tear_depth[1] + shred * 0.25, 0.95), config.tear_depth[2]},
			tear_gap = config.tear_gap,
			strip_droop = config.strip_droop,
			strip_hang = config.strip_hang * (0.3 + age) * (1 + shred),
			strip_hang_angle = config.strip_hang_angle,
			strip_flex = config.strip_flex,
			vein_slant = config.vein_slant,
			rows = config.leaf_rows,
			columns = config.leaf_columns,
			flex = config.leaf_flex,
			phase = leaf_rng:Next(),
		}
	end

	local function add_petiole(spine, blade_start)
		stem:SetChain(unpack(trees.Chain(spine)))

		for _, piece in ipairs{
			{0, blade_start, petiole_radius, petiole_radius * 0.55},
			{blade_start, 0.98, petiole_radius * 0.55, petiole_radius * 0.08},
		} do
			trees.AddTube(
				stem,
				sub_spine(spine, piece[1], piece[2], piece[3], piece[4]),
				6,
				config.stem_tile,
				0,
				function(point)
					return trees.Stiffness(point.reach, config.leaf_flex)
				end,
				false
			)
		end

		stem:ClearChain()
	end

	local stem_chain = trees.Chain(points)
	local sheath_rng = rng:Fork("sheaths")

	for i = 1, count do
		local k = (i - 1) / max(count - 1, 1)
		local age = math.clamp(
			k * (
					0.35 + 0.65 * maturity
				) + leaf_rng:Range(-config.age_noise, config.age_noise),
			0,
			1
		)

		if leaf_rng:Next() < config.old_leaves * maturity then
			age = leaf_rng:Range(0.75, 1)
		end

		local wither = smoothstep(config.wither_age, 1, age)
		local yaw = spin + i * golden + leaf_rng:Range(-0.2, 0.2)
		local out = Vec3(cos(yaw), 0, sin(yaw))
		local pitch = rad((lerp_range(config.pitch, k) + leaf_rng:Range(-6, 6)) * (0.6 + 0.4 * maturity))
		local petiole = leaf_rng:Pick(config.petiole_length) * size
		local leaf_length = leaf_rng:Pick(config.leaf_length) * size * (1 - 0.15 * k)
		local total = petiole + leaf_length
		local t1 = 1 - config.crown_drop * k
		local _, _, top_radius = trees.Sample(points, t1)
		sheaths:SetChain(unpack(stem_chain))
		local base = banana.AddSheath(
			sheaths,
			sheath_rng,
			points,
			stem_height,
			{
				yaw = yaw,
				span = rad(sheath_rng:Pick(config.sheath_span)),
				t0 = sheath_rng:Range(0, 0.06),
				t1 = t1,
				layer = sheath_layer * i,
				flare = config.sheath_flare,
				tile = config.stem_tile,
				collar_span = 2.2 * petiole_radius / (top_radius + sheath_layer * i),
				strips = 1,
				columns = 10,
				rows = 14,
				peel = 0,
				hang = 0,
			}
		)
		sheaths:ClearChain()
		local spine = trees.Grow(
			leaf_rng,
			base,
			(UP * cos(pitch) + out * sin(pitch)):GetNormalized(),
			total,
			0,
			{
				taper = 0,
				curve = 0,
				noise = 1.5,
				gravity = lerp_range(config.droop, age) + config.wither_droop * wither,
			},
			24
		)
		local blade_start = petiole / total
		add_petiole(spine, blade_start)
		local leaf = leaf_settings(leaf_length, age, wither)
		leaf.blade_start = blade_start
		local material

		if wither > 0.5 then
			material = config.dry_materials[leaf_rng:Int(1, #config.dry_materials)]
		elseif age > config.old_age then
			local severity = math.clamp(
				(age - config.old_age) / (1 - config.old_age) + leaf_rng:Range(-0.3, 0.3),
				0,
				0.999
			)
			material = config.old_leaf_materials[math.floor(severity * #config.old_leaf_materials) + 1]
		else
			local freshness = math.clamp(age / config.old_age + leaf_rng:Range(-0.35, 0.35), 0, 0.999)
			material = config.leaf_materials[math.floor(freshness * #config.leaf_materials) + 1]
		end

		banana.AddLeaf(leaf_mesh(material), leaf_rng, spine, Vec3(-out.z, 0, out.x), leaf)
	end

	local dead = math.floor(
		sheath_rng:Int(config.dead_sheaths[1], config.dead_sheaths[2]) * maturity ^ 1.5 + 0.5
	)
	local highest = 1 - config.crown_drop - 0.05
	local dead_tops = {}

	for j = 1, dead do
		dead_tops[j] = sheath_rng:Range(0.3, highest)
	end

	table.sort(dead_tops, function(a, b)
		return a > b
	end)

	for j, t1 in ipairs(dead_tops) do
		local yaw = sheath_rng:Next() * math.pi * 2
		local out = Vec3(cos(yaw), 0, sin(yaw))
		dead_sheaths:SetChain(unpack(stem_chain))
		local top = banana.AddSheath(
			dead_sheaths,
			sheath_rng,
			points,
			stem_height,
			{
				yaw = yaw,
				span = rad(sheath_rng:Pick(config.dead_sheath_span)),
				t0 = sheath_rng:Range(0, 0.1),
				t1 = t1,
				layer = sheath_layer * (count + j),
				flare = 0,
				tile = config.stem_tile,
				strips = sheath_rng:Int(config.dead_strips[1], config.dead_strips[2]),
				columns = 3,
				rows = 16,
				peel = sheath_rng:Pick(config.peel),
				hang = config.hang,
			}
		)
		dead_sheaths:ClearChain()

		if sheath_rng:Next() < config.dead_blades * maturity then
			local petiole = leaf_rng:Pick(config.petiole_length) * size * 0.15
			local leaf_length = min(leaf_rng:Pick(config.leaf_length) * size * 0.7, top.y * 0.85)
			local spine = {}
			local bend = top + out * petiole + UP * (petiole * 0.3)
			local hang = (out * 0.08 - UP):GetNormalized()
			local segments = 12

			for s = 0, segments do
				local t = s / segments
				local pos = t < 0.2 and
					top + (
						bend - top
					) * (
						t / 0.2
					)
					or
					bend + hang * (
						leaf_length * (
							t - 0.2
						) / 0.8
					) + out * leaf_rng:Range(-0.02, 0.02)
				spine[s + 1] = {
					pos = pos,
					dir = t < 0.2 and (bend - top):GetNormalized() or hang,
					t = t,
					radius = 0,
				}
			end

			local reach = 0

			for s, point in ipairs(spine) do
				if s > 1 then
					local d = point.pos - spine[s - 1].pos
					reach = reach + math.sqrt(d.x * d.x + d.z * d.z)
				end

				point.reach = reach
			end

			local leaf = leaf_settings(leaf_length, 1, 1)
			leaf.blade_start = 0.2
			leaf.width = config.leaf_width * 0.5
			leaf.fold = rad(65)
			leaf.curl = 0
			leaf.twist = rad(leaf_rng:Range(-1, 1) * 120)
			leaf.tears = config.tears[2] * 1.5
			banana.AddLeaf(
				leaf_mesh(config.dry_materials[leaf_rng:Int(1, #config.dry_materials)]),
				leaf_rng,
				spine,
				Vec3(-out.z, 0, out.x),
				leaf
			)
		end
	end

	local root = trees.RootChain(points)
	local height = top.pos.y + config.leaf_length[2] * size * 0.5
	local parts = {
		{
			mesh = stem:Build{bend_height = height, name = "foliage_banana_stem", root_chain = root},
			material = foliage.GetMaterial(config.stem_material),
		},
		{
			mesh = sheaths:Build{bend_height = height, name = "foliage_banana_sheaths", root_chain = root},
			material = foliage.GetMaterial(config.sheath_material),
		},
	}

	for _, material in ipairs(leaf_order) do
		parts[#parts + 1] = {
			mesh = leaf_meshes[material]:Build{bend_height = height, name = "foliage_" .. material, root_chain = root},
			material = foliage.GetMaterial(material),
		}
	end

	if not dead_sheaths:IsEmpty() then
		parts[#parts + 1] = {
			mesh = dead_sheaths:Build{bend_height = height, name = "foliage_banana_dead_sheaths", root_chain = root},
			material = foliage.GetMaterial(config.dead_sheath_material),
		}
	end

	return parts
end

foliage.AddGenerator(
	"banana",
	{
		category = "trees",
		defaults = {
			maturity = 1,
			stem_height = {1.6, 2.4},
			stem_radius = 0.09,
			stem_taper = 0.25,
			stem_flare = 0.3,
			stem_tile = 0.6,
			stem_material = "banana_stem",
			lean = {0, 6},
			curve = {0, 10},
			leaves = {10, 14},
			cigar = {0.6, 1.1},
			crown_drop = 0.12,
			leaf_length = {2.1, 2.8},
			leaf_width = 0.4,
			blade_shape = 2.4,
			petiole_length = {0.5, 1},
			petiole_radius = 0.035,
			pitch = {14, 55},
			droop = {0.3, 0.9},
			fold = {-22, -30},
			curl = {35, 55},
			twist = 20,
			edge_wave = 0.025,
			wave_length = {0.3, 0.5},
			wave_tension = 1.5,
			wave_warp = 2.5,
			age_noise = 0.15,
			old_leaves = 0.1,
			wither_age = 0.8,
			wither_curl = 40,
			wither_fold = -35,
			wither_droop = 0.6,
			tears = {0, 5},
			tear_depth = {0.35, 1},
			tear_gap = 0.03,
			strip_droop = 25,
			strip_hang = 0.15,
			strip_hang_angle = {45, 110},
			strip_flex = 0.4,
			vein_slant = 0.05,
			leaf_rows = 18,
			leaf_columns = 6,
			leaf_flex = 0.35,
			leaf_materials = {"banana_leaf_fresh", "banana_leaf", "banana_leaf_deep"},
			old_leaf_materials = {"banana_leaf_old_light", "banana_leaf_old", "banana_leaf_old_heavy"},
			old_age = 0.6,
			dead_sheath_material = "banana_sheath_dry",
			sheath_material = "banana_sheath",
			sheath_span = {300, 350},
			sheath_layer = 0.006,
			sheath_flare = 0.03,
			dead_sheaths = {6, 12},
			dead_sheath_span = {180, 330},
			dead_strips = {3, 7},
			peel = {0.3, 1},
			hang = 0.35,
			dead_blades = 0.6,
			dry_materials = {"banana_leaf_dry", "banana_leaf_dry_dark"},
			shred = 3,
		},
		build = banana.BuildBanana,
	}
)
foliage.AddPreset("trees", "banana_a", "banana", {seed = 1})
foliage.AddPreset("trees", "banana_b", "banana", {seed = 2})
foliage.AddPreset("trees", "banana_c", "banana", {seed = 3})
return banana
