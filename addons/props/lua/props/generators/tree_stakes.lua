local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local building = import("lua/props/building.lua")
local sin, cos, pi, sqrt = math.sin, math.cos, math.pi, math.sqrt

local function bamboo(mesh, rng, foot, top, radius, spacing)
	local dx, dy, dz = top[1] - foot[1], top[2] - foot[2], top[3] - foot[3]
	local length = sqrt(dx * dx + dy * dy + dz * dz)
	local points = {}
	local at = rng:Range(0.05, spacing)

	local function add(t, bump)
		local r = radius * (1 - 0.2 * t / length) * (1 + bump)
		points[#points + 1] = {
			foot[1] + dx * t / length,
			foot[2] + dy * t / length,
			foot[3] + dz * t / length,
			r,
			0,
			0,
			1,
		}
	end

	add(0, 0)

	while at < length - 0.04 do
		add(at - 0.012, 0)
		add(at - 0.004, 0.12)
		add(at + 0.004, 0.12)
		add(at + 0.012, 0)
		at = at + spacing * rng:Range(0.8, 1.2)
	end

	add(length, 0)
	mesh:Tube(points, {sides = 8, u_repeat = 1, v_length = 2})
end

props.AddGenerator(
	"tree_stakes",
	{
		category = "street",
		defaults = {
			age = 0,
			count = 3,
			tie = 1.6,
			over = 0.06,
			spread = 0.6,
			trunk = 0.04,
			radius = 0.017,
			node_spacing = 0.3,
			batten = 0.9,
			material = "wood_bamboo",
			tie_material = "rubber_black",
		},
		build = function(config, rng)
			local poles, ties = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local r, trunk, n = config.radius, config.trunk, config.count
			local turn = rng:Range(0, pi * 2)
			local feet, tops = {}, {}

			for i = 1, n do
				local angle = turn + (i - 1) / n * pi * 2 + rng:Range(-0.15, 0.15)
				local spread = config.spread * rng:Range(0.85, 1.1)
				local c, s = cos(angle), sin(angle)
				local foot = {c * spread, 0, s * spread}
				local contact = {c * (trunk + r), config.tie, s * (trunk + r)}
				local dx, dy, dz = contact[1] - foot[1], contact[2] - foot[2], contact[3] - foot[3]
				local length = sqrt(dx * dx + dy * dy + dz * dz)
				local reach = (length + config.over) / length
				local top = {foot[1] + dx * reach, foot[2] + dy * reach, foot[3] + dz * reach}
				local first = poles:GetVertexCount()
				bamboo(poles, rng:Fork("pole" .. i), foot, top, r, config.node_spacing)

				for v = first, poles:GetVertexCount() - 1 do
					local x, y, z = poles:GetPosition(v)

					if y < 0 then poles:SetPosition(v, x, 0, z) end
				end

				local hull = {}

				for k = 0, 7 do
					local a = k / 8 * pi * 2
					hull[#hull + 1] = {foot[1] + cos(a) * r, 0, foot[3] + sin(a) * r}
					hull[#hull + 1] = {top[1] + cos(a) * r, top[2], top[3] + sin(a) * r}
				end

				collision:Points(hull)
				feet[i], tops[i] = foot, top
			end

			if config.batten > 0 then
				local t = config.batten / config.tie
				local corners = {}

				for i = 1, n do
					local f, top = feet[i], tops[i]
					local k = t * config.tie / top[2]
					corners[i] = {f[1] + (top[1] - f[1]) * k, config.batten, f[3] + (top[3] - f[3]) * k}
				end

				for i = 1, n do
					local a, b = corners[i], corners[i % n + 1]
					local ox, oz = (a[1] + b[1]) / 2, (a[3] + b[3]) / 2
					local length = sqrt(ox * ox + oz * oz)
					local push = (r + 0.014) / length
					local over = 0.08 / sqrt((b[1] - a[1]) ^ 2 + (b[3] - a[3]) ^ 2)
					local from = {
						a[1] + (
							a[1] - b[1]
						) * over + ox * push,
						a[2] + 0.02 * (
							i % 2
						),
						a[3] + (
							a[3] - b[3]
						) * over + oz * push,
					}
					local to = {
						b[1] + (
							b[1] - a[1]
						) * over + ox * push,
						b[2] + 0.02 * (
							i % 2
						),
						b[3] + (
							b[3] - a[3]
						) * over + oz * push,
					}
					bamboo(poles, rng:Fork("batten" .. i), from, to, r * 0.8, config.node_spacing)
					collision:Tube(from, to, r * 0.8)
				end
			end

			for k = 0, 2 do
				local loop = {}
				local y = config.tie - 0.03 + k * 0.025
				local wrap = trunk + r * 2 + 0.006

				for i = 0, 24 do
					local angle = i / 24 * pi * 2
					loop[#loop + 1] = {
						cos(angle) * wrap,
						y + sin(angle * 3) * 0.004,
						sin(angle) * wrap,
						0.007,
						0,
						0,
						1,
					}
				end

				ties:Tube(loop, {sides = 5, u_repeat = 1, v_length = 0.5})
			end

			local parts = building.Collect(
				{{poles, config.material}, {ties, config.tie_material}},
				"props_tree_stakes",
				config.age
			)
			parts.physics = collision:Build(building.WallBody("wood_furniture"))
			return parts
		end,
	}
)
props.AddPreset("street", "tree_stakes", "tree_stakes", {seed = 1, age = 0.5})
props.AddPreset(
	"street",
	"tree_stakes_four",
	"tree_stakes",
	{seed = 2, count = 4, tie = 1.8, spread = 0.7, age = 0.75}
)
