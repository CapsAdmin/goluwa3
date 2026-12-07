local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local building = import("lua/props/building.lua")
local household = import("lua/props/household.lua")
local sin, cos, pi, abs = math.sin, math.cos, math.pi, math.abs

local function outline(shape, w, d, steps)
	local out = {}

	for i = 0, steps - 1 do
		local a = -i / steps * pi * 2
		local c, s = cos(a), sin(a)

		if shape == "rect" then
			local k = 6
			local scale = (abs(c) ^ k + abs(s) ^ k) ^ (-1 / k)
			c, s = c * scale, s * scale
		end

		out[#out + 1] = {c * w / 2, s * d / 2}
	end

	if shape ~= "rect" then return out end

	local kept = {}

	for i, p in ipairs(out) do
		local a, b = kept[#kept] or out[#out], out[i % #out + 1]
		local ax, az, bx, bz = p[1] - a[1], p[2] - a[2], b[1] - p[1], b[2] - p[2]

		if
			abs(ax * bz - az * bx) > math.sin(0.1) * math.sqrt((ax * ax + az * az) * (bx * bx + bz * bz))
		then
			kept[#kept + 1] = p
		end
	end

	return kept
end

props.AddGenerator(
	"stone_table",
	{
		category = "furniture",
		defaults = {
			age = 0,
			shape = "oval",
			size = {1, 0.62},
			height = 0.68,
			thickness = 0.045,
			base = 0.22,
			column = 0.07,
			mass = 160,
			material = "granite_light",
			base_material = false,
		},
		build = function(config)
			local top, base = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local H, T = config.height, config.thickness
			local w, d = config.size[1], config.size[2]
			local first = top:Extrude(outline(config.shape, w, d, 48), T, 0.008, 0.6)
			top:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {0, H - T, 0})
			local r, c = config.base, config.column
			base:Lathe(
				{
					{0, 0},
					{r, 0},
					{r, 0.035},
					{r * 0.92, 0.05},
					{r * 0.6, 0.08},
					{c * 1.25, 0.14},
					{c, 0.22},
					{c * 0.9, (
						H - T
					) * 0.6},
					{c * 1.1, H - T - 0.08},
					{c * 1.9, H - T - 0.03},
					{c * 2.1, H - T},
					{0, H - T},
				},
				24,
				0.6
			)
			local hull = {}

			for _, p in ipairs(outline(config.shape, w, d, 16)) do
				hull[#hull + 1] = {p[1], H - T, p[2]}
				hull[#hull + 1] = {p[1], H, p[2]}
			end

			collision:Points(hull)
			collision:Box(0, (H - T) / 2, 0, c * 2.2, H - T, c * 2.2)
			collision:Box(0, 0.04, 0, r * 1.6, 0.08, r * 1.6)
			local parts = building.Collect(
				{{top, config.material}, {base, config.base_material or config.material}},
				"props_stone_table",
				config.age
			)
			parts.physics = collision:Build(household.BodySettings(config.mass, "rock"))
			return parts
		end,
	}
)
props.AddPreset("furniture", "stone_table_oval", "stone_table", {seed = 1, age = 0.5})
props.AddPreset(
	"furniture",
	"stone_table_round",
	"stone_table",
	{
		seed = 2,
		shape = "round",
		size = {0.8, 0.8},
		material = "terrazzo_white",
		base_material = "terrazzo_grey",
		age = 0.75,
	}
)
props.AddPreset(
	"furniture",
	"stone_table_rect",
	"stone_table",
	{
		seed = 3,
		shape = "rect",
		size = {1.1, 0.6},
		material = "granite_pink",
		base_material = "terrazzo_grey",
		age = 0.25,
	}
)
