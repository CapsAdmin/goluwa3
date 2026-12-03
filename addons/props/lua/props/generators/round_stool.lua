local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local sin, cos, pi = math.sin, math.cos, math.pi

props.AddGenerator(
	"round_stool",
	{
		category = "furniture",
		defaults = {
			age = 0,
			height = 0.45,
			radius = 0.15,
			rim = 0.032,
			sheet = 0.0015,
			leg_radius = 0.0105,
			splay = 0.012,
			ring_out = 0.035,
			sleeves = 0.05,
			sides = 48,
			mass = 1.6,
			top_material = "metal_knurled",
			material = "metal_polished",
			foot_material = "rubber_black",
			tile = 0.4,
		},
		build = function(config)
			local top, steel, feet = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local h, R, rim, sheet = config.height, config.radius, config.rim, config.sheet
			local inner = R - 0.008
			local circle = {}

			for i = 0, config.sides - 1 do
				local angle = i / config.sides * pi * 2
				circle[#circle + 1] = {cos(angle) * inner, sin(angle) * inner}
			end

			top:Slab(
				{circle},
				sheet,
				function(u, v, w)
					return u, h - w, v
				end,
				config.tile,
				{
					joined = function()
						return true
					end,
				}
			)

			steel:Lathe(
				{
					{inner, h - sheet},
					{R - 0.004 - sheet, h - sheet - 0.002},
					{R - 0.004 - sheet, h - rim + 0.004},
					{R - 0.004, h - rim},
					{R, h - rim + 0.006},
					{R, h - 0.01},
					{R - 0.003, h - 0.002},
					{inner, h},
				},
				config.sides,
				config.tile
			)
			local r = config.leg_radius
			local sleeve = r + 0.004
			local ring_y = sleeve
			local leg_top = R - 0.014
			local leg_foot = leg_top + config.splay
			local ring_radius = leg_foot + config.ring_out

			local function pipe(mesh, path, radii, sides)
				local ring = {}

				for i, p in ipairs(path) do
					ring[i] = {p[1], p[2], p[3], type(radii) == "table" and radii[i] or radii, 0, 0, 1}
				end

				mesh:Tube(ring, {sides = sides, u_repeat = 1, v_length = config.tile})
			end

			local collision = Collision.New()
			local seat_hull = {}

			for i = 0, 15 do
				local angle = i / 16 * pi * 2
				seat_hull[#seat_hull + 1] = {cos(angle) * R, h, sin(angle) * R}
				seat_hull[#seat_hull + 1] = {cos(angle) * R, h - rim, sin(angle) * R}
			end

			collision:Points(seat_hull)

			for k = 0, 3 do
				local angle = k * pi / 2 + pi / 4
				local c, s = cos(angle), sin(angle)
				local points = {
					{c * leg_top, h - sheet - 0.004, s * leg_top},
					{c * leg_top, h - rim - 0.01, s * leg_top},
					{c * leg_foot, ring_y, s * leg_foot},
					{c * ring_radius, ring_y, s * ring_radius},
				}
				pipe(steel, MeshBuilder.RoundCorners(points, 0.04, 8), r, 12)
				collision:Path({points[1], points[2], points[3]}, r)
			end

			for k = 0, 7 do
				local a0, a1 = k * pi / 4, (k + 1) * pi / 4
				collision:Tube(
					{cos(a0) * ring_radius, ring_y, sin(a0) * ring_radius},
					{cos(a1) * ring_radius, ring_y, sin(a1) * ring_radius},
					sleeve
				)
			end

			local base = {}

			for i = 0, config.sides do
				local angle = i / config.sides * pi * 2
				base[#base + 1] = {cos(angle) * ring_radius, ring_y, sin(angle) * ring_radius}
			end

			pipe(steel, base, r, 12)
			local half = config.sleeves / 2 / ring_radius

			for k = 0, 3 do
				local path, radii = {}, {}
				local steps = 14

				for i = 0, steps do
					local angle = k * pi / 2 + (i / steps * 2 - 1) * half
					path[#path + 1] = {cos(angle) * ring_radius, ring_y, sin(angle) * ring_radius}
					radii[#radii + 1] = (
							i == 0 or
							i == steps
						)
						and
						r + 0.0015 or
						(
							i % 2 == 0 and
							sleeve or
							sleeve - 0.0015
						)
				end

				pipe(feet, path, radii, 12)
			end

			return {
				{
					mesh = top:Build{name = "props_round_stool_top", static = true},
					material = props.GetMaterial(config.top_material, config.age),
				},
				{
					mesh = steel:Build{name = "props_round_stool", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = feet:Build{name = "props_round_stool_feet", static = true},
					material = props.GetMaterial(config.foot_material, config.age),
				},
				physics = collision:Build{
					Mass = config.mass,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "metal",
				},
			}
		end,
	}
)
props.AddPreset("furniture", "stool_inox", "round_stool", {seed = 1})
props.AddPreset(
	"furniture",
	"stool_inox_low",
	"round_stool",
	{seed = 2, height = 0.32, mass = 1.3}
)
