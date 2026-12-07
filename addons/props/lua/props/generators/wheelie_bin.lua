local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local building = import("lua/props/building.lua")
local household = import("lua/props/household.lua")
local sin, cos, pi, rad, floor = math.sin, math.cos, math.pi, math.rad, math.floor

local function rounded_rect(width, depth, radius, z)
	local out = {}

	for _, c in ipairs{
		{width / 2 - radius, -depth / 2 + radius, -pi / 2},
		{width / 2 - radius, depth / 2 - radius, 0},
		{-width / 2 + radius, depth / 2 - radius, pi / 2},
		{-width / 2 + radius, -depth / 2 + radius, pi},
	} do
		for i = 0, 4 do
			local angle = c[3] + i / 4 * pi / 2
			out[#out + 1] = {c[1] + cos(angle) * radius, c[2] + sin(angle) * radius + (z or 0)}
		end
	end

	return out
end

local function perimeter(outline)
	local length = 0

	for i = 1, #outline do
		local a, b = outline[i], outline[i % #outline + 1]
		length = length + math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
	end

	return length
end

local function loft(mesh, a, ya, b, yb, inward)
	local count = #a
	local band = perimeter(a)

	mesh:Patch(count, 1, function(s, t)
		local f = (inward and s or 1 - s) * count
		local i = math.min(floor(f), count - 1)
		local w = f - i
		local i0, i1 = i % count + 1, (i + 1) % count + 1
		local ax, az = a[i0][1] + (a[i1][1] - a[i0][1]) * w, a[i0][2] + (a[i1][2] - a[i0][2]) * w
		local bx, bz = b[i0][1] + (b[i1][1] - b[i0][1]) * w, b[i0][2] + (b[i1][2] - b[i0][2]) * w
		local y = ya + (yb - ya) * t
		return ax + (bx - ax) * t, y, az + (bz - az) * t, s * band * 2, y * 2
	end)
end

local function cap(mesh, outline, y, inside_y)
	local points = {}

	for i, p in ipairs(outline) do
		points[i] = {p[1], y, p[2]}
	end

	mesh:Polygon(points, MeshBuilder.BoxUV(2, 0), {0, inside_y, 0})
end

props.AddGenerator(
	"wheelie_bin",
	{
		category = "household",
		articulation = {lid = {0, 120}},
		defaults = {
			age = 0,
			bottom = {0.46, 0.56},
			top = {0.58, 0.72},
			body_height = 0.96,
			radius = 0.06,
			wall = 0.008,
			wheel_radius = 0.1,
			lid = 0,
			mass = 13,
			material = "plastic_green",
			lid_material = false,
			wheel_material = "rubber_black",
			axle_material = "metal_steel",
		},
		build = function(config)
			local body, lid, wheels, axle = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local H, R, wr, wall = config.body_height, config.radius, config.wheel_radius, config.wall
			local w0, d0, w1, d1 = config.bottom[1], config.bottom[2], config.top[1], config.top[2]
			local foot = 0.05
			local back = (d1 - d0) / 2
			local rim = H - 0.06
			local bottom = rounded_rect(w0, d0, R * 0.8)
			local top = rounded_rect(w1, d1, R, back)
			local lip = rounded_rect(w1 + 0.03, d1 + 0.03, R + 0.015, back)
			local inner_top = rounded_rect(w1 - wall * 2, d1 - wall * 2, R - wall, back)
			local inner_bottom = rounded_rect(w0 - wall * 2, d0 - wall * 2, R * 0.8 - wall)
			loft(body, bottom, foot, top, rim - 0.02)
			loft(body, top, rim - 0.02, lip, rim)
			loft(body, lip, rim, lip, H)
			loft(body, lip, H, inner_top, H)
			loft(body, inner_bottom, foot + wall, inner_top, H, true)
			cap(body, bottom, foot, 1)
			cap(body, inner_bottom, foot + wall, 0)

			for _, x in ipairs{-1, 1} do
				body:Box(x * (w0 / 2 - 0.06), foot / 2, -d0 / 2 + 0.06, 0.07, foot, 0.06, 0.008, 0.5)
				body:Box(x * (w0 / 2 - 0.01), wr + 0.03, d0 / 2 - 0.03, 0.05, wr * 1.8, 0.1, 0.01, 0.5)
			end

			local cover = rounded_rect(w1 + 0.05, d1 + 0.05, R + 0.025)
			local lid_bevel = 0.012
			lid:Extrude(cover, 0.035, lid_bevel, 0.5)
			loft(lid, cover, -0.04, cover, lid_bevel)
			lid:Box(0, 0.035, -(d1 + 0.05) / 2 + 0.05, w1 * 0.5, 0.02, 0.06, 0.008, 0.5)
			local reach = (d1 + 0.05) / 2
			local handle = MeshBuilder.RoundCorners(
				{
					{-w1 * 0.36, -0.03, reach - 0.03},
					{-w1 * 0.36, -0.03, reach + 0.06},
					{w1 * 0.36, -0.03, reach + 0.06},
					{w1 * 0.36, -0.03, reach - 0.03},
				},
				0.03,
				4
			)

			for i, p in ipairs(handle) do
				handle[i] = {p[1], p[2], p[3], 0.016, 0, 0, 1}
			end

			lid:Tube(handle, {sides = 8, u_repeat = 1, v_length = 0.5})
			lid:Transform(0, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {0, H, back})

			if config.lid ~= 0 then
				local a = rad(config.lid)
				local c, s = cos(a), sin(a)
				local hinge_y, hinge_z = H - 0.04, back + reach
				local vertices = lid.vertices

				for i = 0, lid:GetVertexCount() - 1 do
					local p, n = vertices[i].position, vertices[i].normal
					local y, z = p[1] - hinge_y, p[2] - hinge_z
					p[1], p[2] = hinge_y + y * c - z * s, hinge_z + y * s + z * c
					y, z = n[1], n[2]
					n[1], n[2] = y * c - z * s, y * s + z * c
				end
			end

			local wheel_z = d0 / 2 - 0.03
			local tire = {
				{0, -0.025},
				{wr * 0.55, -0.025},
				{wr * 0.6, -0.03},
				{wr * 0.92, -0.03},
				{wr, -0.018},
				{wr, 0.018},
				{wr * 0.92, 0.03},
				{wr * 0.6, 0.03},
				{wr * 0.55, 0.025},
				{0, 0.025},
			}

			for _, side in ipairs{-1, 1} do
				local x = side * (w0 / 2 + 0.05)
				local start = wheels:Lathe(tire, 20, 0.3)
				wheels:Transform(start, {0, side, 0}, {-side, 0, 0}, {0, 0, 1}, {x, wr, wheel_z})
				collision:Box(x, wr, wheel_z, 0.06, wr * 2, wr * 1.6)
			end

			building.Pipe(axle, {-(w0 / 2 + 0.09), wr, wheel_z}, {w0 / 2 + 0.09, wr, wheel_z}, 0.009, 8)
			local hull = {}

			for _, p in ipairs(bottom) do
				hull[#hull + 1] = {p[1], foot, p[2]}
			end

			for _, p in ipairs(lip) do
				hull[#hull + 1] = {p[1], H, p[2]}
			end

			for _, x in ipairs{-1, 1} do
				hull[#hull + 1] = {x * (w0 / 2 - 0.06), 0, -d0 / 2 + 0.06}
			end

			collision:Points(hull)
			local parts = building.Collect(
				{
					{body, config.material},
					{lid, config.lid_material or
					config.material},
					{wheels, config.wheel_material},
					{axle, config.axle_material},
				},
				"props_wheelie_bin",
				config.age
			)
			parts.physics = collision:Build(household.BodySettings(config.mass, "plastic"))
			return parts
		end,
	}
)
props.AddPreset("household", "bin_wheelie_green", "wheelie_bin", {seed = 1, age = 0.5})
props.AddPreset(
	"household",
	"bin_wheelie_open",
	"wheelie_bin",
	{seed = 2, age = 0.75, lid = 25}
)
