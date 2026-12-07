local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local banana = import("lua/foliage/banana.lua")
local dong = {}
local cos, sin, rad, max, sqrt = math.cos, math.sin, math.rad, math.max, math.sqrt
local UP = Vec3(0, 1, 0)

local function join(stalk, blade)
	local stalk_length = stalk[#stalk].reach_along
	local total = stalk_length + blade[#blade].reach_along
	local out = {}

	for _, point in ipairs(stalk) do
		out[#out + 1] = {
			pos = point.pos,
			dir = point.dir,
			radius = 0,
			t = point.reach_along / total,
			reach = point.reach,
		}
	end

	local base_reach = stalk[#stalk].reach

	for i = 2, #blade do
		local point = blade[i]
		out[#out + 1] = {
			pos = point.pos,
			dir = point.dir,
			radius = 0,
			t = (stalk_length + point.reach_along) / total,
			reach = base_reach + point.reach,
		}
	end

	return out, stalk_length / total
end

local function measure(points)
	local along = 0

	for i, point in ipairs(points) do
		if i > 1 then along = along + (point.pos - points[i - 1].pos):GetLength() end

		point.reach_along = along
	end

	return points
end

local function tube(mesh, spine, t_start, t_end, radius_start, radius_end, flex)
	local points = {}

	for _, point in ipairs(spine) do
		if point.t >= t_start - 1e-6 and point.t <= t_end + 1e-6 then
			points[#points + 1] = {pos = point.pos, dir = point.dir, t = point.t, reach = point.reach}
		end
	end

	for i, point in ipairs(points) do
		local k = (i - 1) / max(#points - 1, 1)
		point.radius = radius_start + (radius_end - radius_start) * k
	end

	trees.AddTube(
		mesh,
		points,
		5,
		0.4,
		0,
		function(point)
			return trees.Stiffness(point.reach, flex)
		end,
		false
	)
end

function dong.BuildDong(config, rng)
	local stalks = MeshBuilder.New()
	local leaf_meshes = {}
	local leaf_order = {}
	local clump_rng = rng:Fork("clump")
	local count = clump_rng:Int(config.leaves[1], config.leaves[2])
	local tallest = 0

	for _ = 1, count do
		local angle = clump_rng:Next() * math.pi * 2
		local distance = sqrt(clump_rng:Next()) * config.radius
		local out = Vec3(cos(angle), 0, sin(angle))
		local base = out * distance - UP * 0.03
		local age = clump_rng:Next() ^ config.age_skew
		local wither = age > config.wither_age and
			(
				age - config.wither_age
			) / (
				1 - config.wither_age
			)
			or
			0
		local lean = rad(
			clump_rng:Range(config.lean[1], config.lean[2]) * (
					0.4 + 0.6 * distance / config.radius
				) + wither * 25
		)
		local stalk_dir = (UP * cos(lean) + out * sin(lean)):GetNormalized()
		local stalk_length = clump_rng:Pick(config.stalk_length) * (1 - 0.3 * wither)
		local stalk = measure(
			trees.Grow(
				clump_rng,
				base,
				stalk_dir,
				stalk_length,
				0,
				{
					taper = 0,
					curve = clump_rng:Range(-config.stalk_curve, config.stalk_curve),
					noise = 2,
					gravity = wither * 0.3,
				},
				8
			)
		)
		local tip = stalk[#stalk]
		local blade_yaw = angle + rad(clump_rng:Range(-config.blade_yaw, config.blade_yaw))
		local blade_out = Vec3(cos(blade_yaw), 0, sin(blade_yaw))
		local hinge = rad(clump_rng:Range(config.hinge[1], config.hinge[2]) + wither * 50)
		local blade_dir = (UP * cos(hinge) + blade_out * sin(hinge)):GetNormalized()
		local blade_length = clump_rng:Pick(config.blade_length)
		local blade = measure(
			trees.Grow(
				clump_rng,
				tip.pos,
				blade_dir,
				blade_length,
				0,
				{taper = 0, curve = 0, noise = 1.5, gravity = config.droop + wither * 0.8},
				14
			)
		)
		local spine, blade_start = join(stalk, blade)
		local chain = trees.Chain(spine)
		tallest = max(tallest, tip.pos.y + blade_length * 0.5)
		stalks:SetChain(unpack(chain))
		stalks:SetColor(0, clump_rng:Next(), 1)
		tube(
			stalks,
			spine,
			0,
			blade_start,
			config.stalk_radius * 1.3,
			config.stalk_radius * 0.8,
			config.flex
		)
		tube(
			stalks,
			spine,
			blade_start,
			0.97,
			config.stalk_radius * 0.7,
			config.stalk_radius * 0.1,
			config.flex
		)
		stalks:ClearChain()
		local material

		if wither > 0.5 then
			material = config.dry_material
		elseif age > config.old_age then
			material = config.old_material
		else
			material = config.leaf_material
		end

		if not leaf_meshes[material] then
			leaf_meshes[material] = MeshBuilder.New()
			leaf_order[#leaf_order + 1] = material
		end

		banana.AddLeaf(
			leaf_meshes[material],
			clump_rng,
			spine,
			Vec3(-blade_out.z, 0, blade_out.x),
			{
				length = blade_length,
				width = config.blade_width * (1 - 0.3 * wither),
				blade_shape = config.blade_shape,
				blade_bias = config.blade_bias,
				fold = rad(config.fold + wither * 30),
				curl = rad(config.curl + wither * 60),
				twist = rad(clump_rng:Range(-1, 1) * config.twist),
				edge_wave = config.edge_wave * (1 + 2 * wither),
				wave_length = clump_rng:Pick(config.wave_length),
				wave_tension = 0,
				wave_warp = 2,
				tears = config.tears * wither,
				tear_depth = {0.2, 0.7},
				tear_gap = 0.005,
				strip_droop = 10,
				strip_hang = 0,
				strip_hang_angle = {0, 0},
				strip_flex = 0.4,
				vein_slant = 0,
				rows = config.blade_rows,
				columns = config.blade_columns,
				flex = config.flex,
				phase = clump_rng:Next(),
				blade_start = blade_start,
			}
		)
	end

	local parts = {
		{
			mesh = stalks:Build{bend_height = tallest, name = "foliage_dong_stalks"},
			material = foliage.GetMaterial(config.stalk_material),
		},
	}

	for _, material in ipairs(leaf_order) do
		parts[#parts + 1] = {
			mesh = leaf_meshes[material]:Build{bend_height = tallest, name = "foliage_" .. material},
			material = foliage.GetMaterial(material),
		}
	end

	return parts
end

foliage.AddGenerator(
	"dong",
	{
		category = "plants",
		defaults = {
			leaves = {40, 60},
			radius = 0.45,
			stalk_length = {0.9, 1.8},
			stalk_radius = 0.006,
			stalk_curve = 10,
			lean = {3, 22},
			hinge = {5, 65},
			blade_yaw = 70,
			blade_length = {0.45, 0.7},
			blade_width = 0.41,
			blade_shape = 1.5,
			blade_bias = 0.85,
			blade_rows = 16,
			blade_columns = 5,
			fold = -12,
			curl = 15,
			twist = 15,
			droop = 0.35,
			edge_wave = 0.006,
			wave_length = {0.12, 0.2},
			tears = 6,
			age_skew = 2.5,
			old_age = 0.75,
			wither_age = 0.9,
			flex = 0.6,
			stalk_material = "dong_stalk",
			leaf_material = "dong_leaf",
			old_material = "dong_leaf_old",
			dry_material = "dong_leaf_dry",
		},
		build = dong.BuildDong,
	}
)
foliage.AddPreset("plants", "dong_a", "dong", {seed = 1})
foliage.AddPreset("plants", "dong_b", "dong", {seed = 2})
foliage.AddPreset(
	"plants",
	"taro_wild",
	"dong",
	{
		seed = 5,
		leaves = {4, 7},
		radius = 0.12,
		stalk_length = {0.35, 0.75},
		stalk_radius = 0.009,
		lean = {10, 35},
		hinge = {40, 80},
		blade_length = {0.42, 0.62},
		blade_width = 0.95,
		blade_shape = 0.9,
		blade_bias = 0.4,
		fold = -6,
		curl = 10,
		droop = 0.2,
		tears = 1,
	}
)

do
	local GREENS = {
		leaves = {9, 14},
		radius = 0.04,
		stalk_length = {0.05, 0.14},
		stalk_radius = 0.007,
		stalk_curve = 15,
		lean = {10, 50},
		hinge = {35, 80},
		blade_yaw = 30,
		blade_length = {0.18, 0.3},
		blade_width = 0.58,
		blade_shape = 0.9,
		blade_bias = 0.6,
		fold = -8,
		curl = 20,
		droop = 0.25,
		edge_wave = 0.012,
		wave_length = {0.05, 0.09},
		tears = 0,
		age_skew = 2,
		old_age = 0.85,
		wither_age = 0.97,
		flex = 0.5,
		stalk_material = "greens_stalk",
		leaf_material = "greens_leaf",
		old_material = "greens_leaf_old",
	}
	foliage.AddPreset("plants", "greens_a", "dong", table.merge(table.copy(GREENS), {seed = 3}))
	foliage.AddPreset(
		"plants",
		"greens_b",
		"dong",
		table.merge(
			table.copy(GREENS),
			{seed = 4, leaves = {6, 9}, blade_length = {0.24, 0.38}, hinge = {10, 45}}
		)
	)
end

return dong
