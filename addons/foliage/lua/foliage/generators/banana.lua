local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local banana = import("lua/foliage/banana.lua")
local cos, sin, rad, max, min = math.cos, math.sin, math.rad, math.max, math.min
local UP = Vec3(0, 1, 0)

local function lerp_range(range, k)
	return range[1] + (range[2] - range[1]) * k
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
		build = function(config, rng)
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
						banana.SubSpine(spine, piece[1], piece[2], piece[3], piece[4]),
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

				local wither = banana.Smoothstep(config.wither_age, 1, age)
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
		end,
	}
)
foliage.AddPreset("trees", "banana_a", "banana", {seed = 1})
foliage.AddPreset("trees", "banana_b", "banana", {seed = 2})
foliage.AddPreset("trees", "banana_c", "banana", {seed = 3})
