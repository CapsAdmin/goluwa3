local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local sin, cos, pi = math.sin, math.cos, math.pi
props.AddGenerator(
	"market_umbrella",
	{
		category = "furniture",
		articulation = {tilt = {0, 20}},
		defaults = {
			canopy = true,
			radius = 1.2,
			apex = 2.35,
			drop = 0.38,
			ribs = 8,
			sag = 0.04,
			valance = 0.12,
			tilt = 0,
			lean = 2,
			hinge = 0.5,
			runner = 0.42,
			stub = 0.6,
			pole_radius = 0.019,
			rib_radius = 0.0055,
			base = "bucket",
			bucket_radius = 0.15,
			bucket_height = 0.28,
			age = 0.6,
			fabric = "canvas_white",
			fabric2 = "canvas_white",
			frame_material = "metal_steel",
			bucket_material = "plastic_white",
			concrete_material = "concrete",
			mass = 28,
		},
		build = function(config, rng)
			local age = config.age
			local fabric = {MeshBuilder.New(), MeshBuilder.New()}
			local frame, bucket, concrete = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local br, bh = config.bucket_radius, config.bucket_height
			local bottom_r = br * 0.86
			local r = config.rib_radius

			local function wall(y)
				return bottom_r + (br - bottom_r) * y / bh
			end

			local function pipe(mesh, path, radius, sides)
				local ring = {}

				for i, p in ipairs(path) do
					ring[i] = {p[1], p[2], p[3], radius, 0, 0, 1}
				end

				mesh:Tube(ring, {sides = sides, u_repeat = 1, v_length = 0.5, cap = true})
			end

			local fill_y

			if config.base == "bucket" then
				fill_y = bh - 0.04
				local profile = {{0, 0.004}, {bottom_r - 0.012, 0}, {bottom_r, 0.012}}

				for _, ridge in ipairs{bh - 0.1, bh - 0.065} do
					profile[#profile + 1] = {wall(ridge - 0.006), ridge - 0.006}
					profile[#profile + 1] = {wall(ridge) + 0.004, ridge}
					profile[#profile + 1] = {wall(ridge + 0.006), ridge + 0.006}
				end

				for _, p in ipairs{
					{wall(bh - 0.014) + 0.002, bh - 0.014},
					{br + 0.007, bh - 0.01},
					{br + 0.007, bh},
					{br - 0.003, bh + 0.002},
					{wall(bh - 0.01) - 0.004, bh - 0.01},
					{wall(fill_y) - 0.004, fill_y},
				} do
					profile[#profile + 1] = p
				end

				bucket:Lathe(profile, 28, 0.5)
				concrete:Lathe(
					{{wall(fill_y) - 0.004, fill_y}, {br * 0.5, fill_y + 0.004}, {0, fill_y + 0.008}},
					28,
					0.5
				)
				local ear_y = bh - 0.035

				for _, side in ipairs{-1, 1} do
					bucket:Box(side * (wall(ear_y) + 0.004), ear_y, 0, 0.008, 0.03, 0.026, 0.002, 0.5)
				end

				local bail = {}
				local hang = rng:Range(0.08, 0.14)

				for i = 0, 24 do
					local phi = i / 24 * pi
					local y = ear_y - math.sin(phi) * hang
					local rr = wall(y) + 0.01
					bail[#bail + 1] = {cos(phi) * rr, y, math.sin(phi) * rr}
				end

				pipe(frame, bail, 0.0022, 6)
			else
				fill_y = bh - 0.02
				local profile = {{0, 0.003}, {bottom_r - 0.01, 0}, {bottom_r, 0.01}}

				for _, ridge in ipairs{bh - 0.1, bh - 0.065} do
					profile[#profile + 1] = {wall(ridge - 0.006), ridge - 0.006}
					profile[#profile + 1] = {wall(ridge) - 0.003, ridge}
					profile[#profile + 1] = {wall(ridge + 0.006), ridge + 0.006}
				end

				for _, p in ipairs{
					{wall(fill_y - 0.01), fill_y - 0.01},
					{wall(fill_y) - 0.012, fill_y},
					{br * 0.5, fill_y + 0.008},
					{0, fill_y + 0.012},
				} do
					profile[#profile + 1] = p
				end

				concrete:Lathe(profile, 28, 0.5)
			end

			collision:Tube({0, 0, 0}, {0, bh, 0}, br)
			local lean_angle = math.rad(config.lean * (0.4 + age) * rng:Range(0.4, 1))
			local lean_dir = rng:Next() * pi * 2
			local lx, ly, lz = furniture.AxisRotation(cos(lean_dir), 0, sin(lean_dir), lean_angle)
			local lean_origin = {-fill_y * ly[1], fill_y - fill_y * ly[2], -fill_y * ly[3]}

			local function lean(x, y, z)
				return lx[1] * x + ly[1] * y + lz[1] * z + lean_origin[1],
				lx[2] * x + ly[2] * y + lz[2] * z + lean_origin[2],
				lx[3] * x + ly[3] * y + lz[3] * z + lean_origin[3]
			end

			local pole_first = frame:GetVertexCount()

			if not config.canopy then
				local top = fill_y + config.stub
				pipe(frame, {{0, fill_y - 0.1, 0}, {0, top, 0}}, config.pole_radius, 12)
				frame:Transform(pole_first, lx, ly, lz, lean_origin)
				collision:Tube({lean(0, fill_y, 0)}, {lean(0, top, 0)}, config.pole_radius)
				local parts = {
					{
						mesh = frame:Build{name = "props_umbrella_pole", static = true},
						material = props.GetMaterial(config.frame_material, age),
					},
					{
						mesh = concrete:Build{name = "props_umbrella_concrete", static = true},
						material = props.GetMaterial(config.concrete_material, age),
					},
				}

				if not bucket:IsEmpty() then
					parts[#parts + 1] = {
						mesh = bucket:Build{name = "props_umbrella_bucket", static = true},
						material = props.GetMaterial(config.bucket_material, age),
					}
				end

				parts.physics = collision:Build{
					Mass = config.mass - 3,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "concrete",
				}
				return parts
			end

			local R, drop, ribs = config.radius, config.drop, config.ribs
			local apex_y = config.apex
			local hinge_y = apex_y - config.hinge
			local span = pi * 2 / ribs
			local tilt = math.rad(config.tilt)
			local ax = {math.cos(tilt), -math.sin(tilt), 0}
			local ay = {math.sin(tilt), math.cos(tilt), 0}
			local az = {0, 0, 1}
			local sag = config.sag * (1 + 1.5 * age)
			local droop = {}

			for k = 0, ribs - 1 do
				droop[k] = rng:Range(-1, 1) * (0.008 + 0.035 * age)
			end

			droop[ribs] = droop[0]

			local function rotate(x, y, z)
				y = y - hinge_y
				return ax[1] * x + ay[1] * y + az[1] * z,
				hinge_y + ax[2] * x + ay[2] * y + az[2] * z,
				ax[3] * x + ay[3] * y + az[3] * z
			end

			local function rib_height(k, s)
				return apex_y - drop * s ^ 1.6 - droop[k] * s ^ 2
			end

			local function canopy(k, t, s)
				local across = math.sin(pi * t)
				local radius = s * R * (1 - (1 - math.cos(span / 2)) * across)
				local theta = (k + t) * span
				local height = rib_height(k, s) + (rib_height(k + 1, s) - rib_height(k, s)) * t
				return cos(theta) * radius, height - sag * across * s ^ 2, sin(theta) * radius
			end

			for k = 0, ribs - 1 do
				local mesh = fabric[k % 2 + 1]

				mesh:Patch(10, 16, function(t, s)
					local x, y, z = canopy(k, t, s)
					return x, y, z, t, s * 0.96
				end)

				if config.valance > 0 then
					mesh:Patch(10, 2, function(t, v)
						local x, y, z = canopy(k, t, 1)
						local flare = 1 + v * 0.02
						return x * flare, y - v * config.valance, z * flare, t, 0.96 + v * 0.04
					end)
				end
			end

			local canopy_first = frame:GetVertexCount()
			local runner_y = apex_y - config.runner

			for k = 0, ribs - 1 do
				local c, s = cos(k * span), sin(k * span)
				local path = {}

				for i = 0, 10 do
					local f = 0.03 + i / 10 * 0.97
					path[#path + 1] = {c * f * R, rib_height(k, f) - r * 0.9, s * f * R}
				end

				pipe(frame, path, r, 6)
				local m = 0.45
				pipe(
					frame,
					{
						{c * 0.03, runner_y, s * 0.03},
						{c * m * R, rib_height(k, m) - r * 1.8, s * m * R},
					},
					r * 0.8,
					6
				)
			end

			pipe(frame, {{0, hinge_y, 0}, {0, apex_y + 0.06, 0}}, config.pole_radius, 12)
			frame:Lathe(
				{
					{0, runner_y - 0.04},
					{0.032, runner_y - 0.04},
					{0.032, runner_y + 0.04},
					{0, runner_y + 0.04},
				},
				12,
				0.5
			)
			frame:Lathe(
				{
					{0, apex_y + 0.02},
					{0.05, apex_y + 0.02},
					{0.03, apex_y + 0.07},
					{0, apex_y + 0.09},
				},
				12,
				0.5
			)
			local pivot = {-hinge_y * ay[1], hinge_y - hinge_y * ay[2], -hinge_y * ay[3]}

			for _, mesh in ipairs(fabric) do
				mesh:Transform(0, ax, ay, az, pivot)
				mesh:Transform(0, lx, ly, lz, lean_origin)
			end

			frame:Transform(canopy_first, ax, ay, az, pivot)
			pipe(frame, {{0, fill_y - 0.1, 0}, {0, hinge_y + 0.002, 0}}, config.pole_radius, 12)
			frame:Transform(canopy_first, lx, ly, lz, lean_origin)
			collision:Tube({lean(0, fill_y, 0)}, {lean(0, hinge_y, 0)}, config.pole_radius)
			local hull = {{lean(rotate(0, apex_y + 0.09, 0))}}

			for k = 0, ribs - 1 do
				local c, s = cos(k * span), sin(k * span)
				hull[#hull + 1] = {lean(rotate(c * R, rib_height(k, 1) - config.valance, s * R))}
			end

			collision:Points(hull)
			collision:Tube({lean(rotate(0, hinge_y, 0))}, {lean(rotate(0, apex_y, 0))}, config.pole_radius)
			local parts = {}

			for i, mesh in ipairs(fabric) do
				parts[#parts + 1] = {
					mesh = mesh:Build{name = "props_umbrella_fabric", static = true},
					material = props.GetMaterial(i == 1 and config.fabric or config.fabric2, age),
				}
			end

			parts[#parts + 1] = {
				mesh = frame:Build{name = "props_umbrella_frame", static = true},
				material = props.GetMaterial(config.frame_material, age),
			}
			parts[#parts + 1] = {
				mesh = concrete:Build{name = "props_umbrella_concrete", static = true},
				material = props.GetMaterial(config.concrete_material, age),
			}

			if not bucket:IsEmpty() then
				parts[#parts + 1] = {
					mesh = bucket:Build{name = "props_umbrella_bucket", static = true},
					material = props.GetMaterial(config.bucket_material, age),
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
props.AddPreset(
	"furniture",
	"umbrella_white",
	"market_umbrella",
	{seed = 1, tilt = 8, age = 0.75}
)
props.AddPreset(
	"furniture",
	"umbrella_magenta",
	"market_umbrella",
	{
		seed = 4,
		fabric = "canvas_magenta",
		fabric2 = "canvas_magenta",
		valance = 0,
		sag = 0.07,
		drop = 0.42,
		age = 0.75,
	}
)
props.AddPreset(
	"furniture",
	"umbrella_rose",
	"market_umbrella",
	{
		seed = 5,
		fabric = "canvas_rose",
		fabric2 = "canvas_rose",
		valance = 0,
		drop = 0.5,
		radius = 1.1,
		tilt = 5,
		age = 1,
	}
)
props.AddPreset(
	"furniture",
	"umbrella_olive",
	"market_umbrella",
	{
		seed = 6,
		fabric = "canvas_olive",
		fabric2 = "canvas_dark_green",
		drop = 0.26,
		age = 0.75,
	}
)
props.AddPreset(
	"furniture",
	"umbrella_red_stripes",
	"market_umbrella",
	{seed = 2, fabric = "canvas_red", fabric2 = "canvas_white", tilt = 14, age = 0.5}
)
props.AddPreset(
	"furniture",
	"umbrella_blue",
	"market_umbrella",
	{
		seed = 3,
		fabric = "canvas_blue",
		fabric2 = "canvas_blue",
		valance = 0,
		radius = 1.0,
		apex = 2.2,
		base = "cast",
		age = 0.5,
	}
)
props.AddPreset(
	"furniture",
	"umbrella_base_cast",
	"market_umbrella",
	{seed = 7, canopy = false, base = "cast", age = 1}
)
props.AddPreset(
	"furniture",
	"umbrella_base_bucket",
	"market_umbrella",
	{seed = 8, canopy = false, age = 0.75}
)
