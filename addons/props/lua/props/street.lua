local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local Collision = import("lua/procedural/collision.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local street = {}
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

props.AddGenerator(
	"street_strip",
	{
		category = "street",
		defaults = {
			age = 0,
			length = 20,
			width = 6,
			cell = 0.25,
			curb = "slanted",
			curb_height = 0.15,
			curb_width = 0.2,
			curb_top = 0.2,
			curb_run = 0.07,
			curb_length = 1,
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
		},
		build = function(config, rng)
			local road, curbs, walk = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local L, W = config.length, config.width
			local seed = rng:Next() * 1000
			local columns, rows = floor(L / config.cell + 0.5), floor(W / config.cell + 0.5)
			local road_y = 0.01
			local tile = props.paving[config.road_material:gsub("_dusted$", "")]
			local first = road:Patch(rows, columns, function(t, s)
				local x, z = (s - 0.5) * L, (t - 0.5) * W
				return x, road_y, z, x / tile, z / tile
			end)

			for i = first, road:GetVertexCount() - 1 do
				local x, _, z = road:GetPosition(i)
				road:SetVertexTextureBlend(i, street.Dust(config, seed, x, z, {z + W / 2, W / 2 - z}))
			end

			collision:Box(0, road_y / 2, 0, L, road_y, W)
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

			local cw = profile[#profile][1]
			local count = floor(L / config.curb_length + 0.5)
			local stone = L / count
			local per_stone = math.max(1, floor(stone / config.gutter_length + 0.5))
			local slab = stone / per_stone
			local gutter = MeshBuilder.New()

			for _, side in ipairs{-1, 1} do
				local z1 = W / 2 + gw
				local edges = {}

				for k = 0, count * per_stone do
					edges[#edges + 1] = -L / 2 + k * slab
				end

				for k = 1, #edges - 1 do
					local a, b = edges[k], edges[k + 1]
					gutter:Box(
						(a + b) / 2,
						gh / 2,
						side * (W / 2 + gw / 2),
						b - a - 0.007,
						gh,
						gw - 0.007,
						0.004,
						0.5
					)
				end

				collision:Box(0, gh / 2, side * (W / 2 + gw / 2), L, gh, gw)

				for k = 0, count - 1 do
					local x0 = -L / 2 + k * stone + 0.003

					curbs:Slab(
						{profile},
						stone - 0.006,
						function(u, v, w)
							return x0 + w, v, side * (z1 + u)
						end,
						0.5
					)
				end

				local hull = {}

				for _, p in ipairs(profile) do
					for _, x in ipairs{-L / 2, L / 2} do
						hull[#hull + 1] = {x, p[2], side * (z1 + p[1])}
					end
				end

				collision:Points(hull)
				local walk_z = side * (W / 2 + gw + cw + config.sidewalk / 2)
				local walk_tile = props.paving[config.sidewalk_material]
				local walk_first = walk:Patch(4, columns, function(t, s)
					local x, zz = (s - 0.5) * L, walk_z + (t - 0.5) * config.sidewalk
					return x, h - 0.005, zz, x / walk_tile, zz / walk_tile
				end)

				for i = walk_first, walk:GetVertexCount() - 1 do
					walk:SetVertexTextureBlend(i, 0)
				end

				collision:Box(0, (h - 0.005) / 2, walk_z, L, h - 0.005, config.sidewalk)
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
return street
