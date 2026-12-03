local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local banana = import("lua/foliage/banana.lua")
local ravenala = {}
local cos, sin, rad, max, min, sqrt = math.cos, math.sin, math.rad, math.max, math.min, math.sqrt
local UP = Vec3(0, 1, 0)

local function lerp_range(range, k)
	return range[1] + (range[2] - range[1]) * k
end

function ravenala.BuildRavenala(config, rng)
	local maturity = config.maturity
	local size = 0.35 + 0.65 * maturity
	local trunk_rng = rng:Fork("trunk")
	local wood = MeshBuilder.New()
	local stalks = MeshBuilder.New()
	local leaf_meshes = {}
	local leaf_order = {}

	local function leaf_mesh(material)
		if not leaf_meshes[material] then
			leaf_meshes[material] = MeshBuilder.New()
			leaf_order[#leaf_order + 1] = material
		end

		return leaf_meshes[material]
	end

	local trunk_height = max(trunk_rng:Pick(config.trunk_height) * maturity * maturity, 0.15)
	local points = trees.Grow(
		trunk_rng,
		Vec3(0, -0.2, 0),
		UP,
		trunk_height + 0.2,
		config.trunk_radius * size,
		{taper = 0.15, curve = trunk_rng:Range(0, config.trunk_curve), noise = 1},
		8
	)

	for _, point in ipairs(points) do
		point.radius = point.radius * (1 + 0.4 * math.exp(-(point.pos.y + 0.2) / 0.3))
	end

	trees.AddTube(
		wood,
		points,
		12,
		config.bark_tile,
		0,
		function()
			return 1
		end,
		true
	)

	local crown = points[#points].pos + UP * (config.crown_drop * size)
	local leaf_rng = rng:Fork("leaves")
	local yaw = leaf_rng:Next() * math.pi * 2
	local plane = Vec3(cos(yaw), 0, sin(yaw))
	local normal = Vec3(-sin(yaw), 0, cos(yaw))
	local count = max(
		5,
		math.floor(leaf_rng:Int(config.leaves[1], config.leaves[2]) * (0.5 + 0.5 * maturity) + 0.5)
	)
	local crown_width = config.crown_width * size
	local crown_drop = config.crown_drop * size
	local petiole_radius = config.petiole_radius * size
	local tallest = crown.y

	local function add_leaf(base, dir, petiole, blade_length, age, wither, k)
		local total = petiole + blade_length
		local stalk = {}

		do
			local sheath = petiole * config.sheath_length
			local start_dir = (UP * config.sheath_upright + dir * (1 - config.sheath_upright)):GetNormalized()
			local segments = 12
			local step = petiole / segments
			local pos, reach = base, 0

			for i = 0, segments do
				local x = i * step
				local turn = math.clamp(x / sheath, 0, 1)
				local d = (
					start_dir + (
						dir - start_dir
					) * (
						turn * turn * (
							3 - 2 * turn
						)
					) - UP * (
						wither * 0.2 * x / petiole
					)
				):GetNormalized()
				stalk[i + 1] = {pos = pos, dir = d, radius = 0, t = i / segments, reach = reach}
				pos = pos + d * step
				reach = reach + sqrt(d.x * d.x + d.z * d.z) * step
			end
		end

		local tip = stalk[#stalk]
		local blade = trees.Grow(
			leaf_rng,
			tip.pos,
			tip.dir,
			blade_length,
			0,
			{
				taper = 0,
				curve = 0,
				noise = 1,
				gravity = lerp_range(config.droop, age) + config.wither_droop * wither,
			},
			16
		)
		local spine = {}

		for _, point in ipairs(stalk) do
			spine[#spine + 1] = {
				pos = point.pos,
				dir = point.dir,
				radius = 0,
				reach = point.reach,
				t = point.t * petiole / total,
			}
		end

		for i = 2, #blade do
			local point = blade[i]
			spine[#spine + 1] = {
				pos = point.pos,
				dir = point.dir,
				radius = 0,
				reach = tip.reach + point.reach,
				t = (petiole + point.t * blade_length) / total,
			}
		end

		local blade_start = petiole / total
		tallest = max(tallest, spine[#spine].pos.y, trees.Sample(spine, blade_start).y)
		stalks:SetChain(unpack(trees.Chain(spine)))

		do
			local sheath_end = petiole * config.sheath_length / total
			local width_max = config.sheath_width * size * 0.5 * (0.35 + 0.65 * k) + petiole_radius
			local thick0 = petiole_radius * (1.2 + config.sheath_thickness * k)
			local rings, sides = 10, 14
			local first = stalks:GetVertexCount()

			for r = 0, rings do
				local f = r / rings
				local pos, d, _, reach = trees.Sample(spine, sheath_end * f)

				if r == 0 then pos = pos - d * 0.08 end

				local a_axis = normal:GetCross(d):GetNormalized()
				local width = f < 0.4 and
					width_max * (
						0.35 + 0.65 * math.sin(f / 0.4 * math.pi * 0.5)
					)
					or
					width_max + (
						petiole_radius - width_max
					) * (
						(
							f - 0.4
						) / 0.6
					) ^ 0.8
				local thick = thick0 + (petiole_radius - thick0) * f
				stalks:SetColor(0, 0, trees.Stiffness(reach, config.leaf_flex))

				for j = 0, sides do
					local theta = j / sides * math.pi * 2
					local c, si = cos(theta), sin(theta)
					local p = pos + a_axis * (c * width) + normal * (si * thick)
					local n = a_axis * (c / width) + normal * (si / thick)
					stalks:Vertex(
						p.x,
						p.y,
						p.z,
						n.x,
						n.y,
						n.z,
						j / sides * width * 6 / config.bark_tile,
						f * petiole * config.sheath_length / config.bark_tile
					)
				end
			end

			for r = 0, rings - 1 do
				for j = 0, sides - 1 do
					local a = first + r * (sides + 1) + j
					local b = a + sides + 1
					stalks:Quad(a, a + 1, b + 1, b)
				end
			end
		end

		for _, piece in ipairs{
			{0, blade_start, petiole_radius * 2.2, petiole_radius * 0.8},
			{blade_start, 0.98, petiole_radius * 0.6, petiole_radius * 0.08},
		} do
			trees.AddTube(
				stalks,
				banana.SubSpine(spine, piece[1], piece[2], piece[3], piece[4]),
				6,
				config.bark_tile,
				0,
				function(point)
					return trees.Stiffness(point.reach, config.leaf_flex)
				end,
				false
			)
		end

		stalks:ClearChain()
		local shred = leaf_rng:Next() ^ 2 * config.shred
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

		banana.AddLeaf(
			leaf_mesh(material),
			leaf_rng,
			spine,
			normal,
			{
				length = blade_length,
				width = config.leaf_width,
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
				wave_tension = 1,
				wave_warp = 2.5,
				tears = lerp_range(config.tears, age) * (
						1 + wither
					) * (
						0.2 + 0.8 * maturity
					) * (
						0.3 + shred
					),
				tear_depth = {min(config.tear_depth[1] + shred * 0.25, 0.95), config.tear_depth[2]},
				tear_gap = 0.02,
				strip_droop = 25,
				strip_hang = config.strip_hang * (0.3 + age) * (1 + shred),
				strip_hang_angle = {45, 110},
				strip_flex = 0.4,
				vein_slant = 0.05,
				rows = config.leaf_rows,
				columns = config.leaf_columns,
				flex = config.leaf_flex,
				phase = leaf_rng:Next(),
				blade_start = blade_start,
			}
		)
	end

	for i = 1, count do
		local k = (i - 1) / max(count - 1, 1)
		local side = i == 1 and 0 or (i % 2 == 0 and 1 or -1)
		local age = math.clamp(k + leaf_rng:Range(-0.1, 0.1), 0, 1)
		local wither = age > config.wither_age and
			(
				age - config.wither_age
			) / (
				1 - config.wither_age
			)
			or
			0
		local base = crown + plane * (side * k * crown_width * 0.5) - UP * (k * crown_drop)
		local angle = rad(side * (lerp_range(config.spread, k ^ 0.85) + leaf_rng:Range(-4, 4)))
		local dir = (
			UP * cos(angle) + plane * sin(angle) + normal * leaf_rng:Range(-0.06, 0.06)
		):GetNormalized()
		add_leaf(
			base,
			dir,
			leaf_rng:Pick(config.petiole_length) * size,
			leaf_rng:Pick(config.leaf_length) * size,
			age,
			wither,
			k
		)
	end

	for _ = 1, math.floor(
		leaf_rng:Int(config.dead_leaves[1], config.dead_leaves[2]) * (
				1 - config.tidy
			) * maturity + 0.5
	) do
		local side = leaf_rng:Sign()
		local base = crown + plane * (
				side * crown_width * 0.55
			) - UP * (
				crown_drop * leaf_rng:Range(1, 1.3)
			)
		local angle = rad(side * leaf_rng:Range(95, 120))
		local dir = (
			UP * cos(angle) + plane * sin(angle) + normal * leaf_rng:Range(-0.2, 0.2)
		):GetNormalized()
		add_leaf(
			base,
			dir,
			leaf_rng:Pick(config.petiole_length) * size * 0.3,
			leaf_rng:Pick(config.leaf_length) * size * 0.6,
			1,
			1,
			0.8
		)
	end

	if config.cigar[2] > 0 then
		local cigar = trees.Grow(
			leaf_rng,
			crown,
			(UP + normal * leaf_rng:Range(-0.05, 0.05)):GetNormalized(),
			leaf_rng:Pick(config.cigar) * size,
			petiole_radius * 1.6,
			{taper = 0.9, curve = 4, noise = 1},
			6
		)
		tallest = max(tallest, cigar[#cigar].pos.y)

		trees.AddTube(
			stalks,
			cigar,
			8,
			config.bark_tile,
			leaf_rng:Next(),
			function(point)
				return trees.Stiffness(point.reach, config.leaf_flex)
			end,
			true
		)
	end

	local root = trees.RootChain(points)
	local parts = {
		{
			mesh = wood:Build{bend_height = tallest, name = "foliage_ravenala_trunk", root_chain = root},
			material = foliage.GetMaterial(config.bark),
		},
		{
			mesh = stalks:Build{bend_height = tallest, name = "foliage_ravenala_stalks", root_chain = root},
			material = foliage.GetMaterial(config.stalk_material),
		},
	}

	for _, material in ipairs(leaf_order) do
		parts[#parts + 1] = {
			mesh = leaf_meshes[material]:Build{
				bend_height = tallest,
				name = "foliage_ravenala_" .. material,
				root_chain = root,
			},
			material = foliage.GetMaterial(material),
		}
	end

	return parts
end

foliage.AddGenerator(
	"ravenala",
	{
		category = "trees",
		defaults = {
			maturity = 1,
			trunk_height = {1.5, 4},
			trunk_radius = 0.16,
			trunk_curve = 4,
			bark = "ravenala_bark",
			bark_tile = 0.8,
			leaves = {16, 24},
			crown_width = 0.2,
			crown_drop = 0.4,
			sheath_length = 0.45,
			sheath_width = 0.55,
			sheath_upright = 0.6,
			sheath_thickness = 2.5,
			spread = {4, 72},
			petiole_length = {1.6, 2.4},
			petiole_radius = 0.028,
			leaf_length = {1.6, 2.4},
			leaf_width = 0.36,
			blade_shape = 2.6,
			cigar = {0.6, 1},
			droop = {0.05, 0.5},
			fold = {-15, -25},
			curl = {20, 45},
			twist = 10,
			edge_wave = 0.02,
			wave_length = {0.3, 0.5},
			tears = {0, 6},
			tear_depth = {0.5, 1},
			shred = 3,
			strip_hang = 0.1,
			old_age = 0.65,
			wither_age = 0.9,
			wither_fold = -40,
			wither_curl = 50,
			wither_droop = 0.8,
			dead_leaves = {2, 5},
			tidy = 0.5,
			leaf_rows = 18,
			leaf_columns = 6,
			leaf_flex = 0.3,
			stalk_material = "ravenala_stalk",
			leaf_materials = {"banana_leaf_fresh", "banana_leaf", "banana_leaf_deep"},
			old_leaf_materials = {"banana_leaf_old_light", "banana_leaf_old", "banana_leaf_old_heavy"},
			dry_materials = {"banana_leaf_dry", "banana_leaf_dry_dark"},
		},
		build = ravenala.BuildRavenala,
	}
)
foliage.AddPreset("trees", "ravenala_a", "ravenala", {seed = 1})
foliage.AddPreset("trees", "ravenala_b", "ravenala", {seed = 2, maturity = 0.45})
foliage.AddPreset("trees", "ravenala_c", "ravenala", {seed = 3, tidy = 0})
return ravenala
