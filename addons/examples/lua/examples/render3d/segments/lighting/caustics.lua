local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local gallery = import("lua/examples/gallery.lua")
local PRISM_SUN = Vec3(0.35, 0.8, -0.45):GetNormalized()

local function matte(value)
	return gallery.Material(Color(value, value, value, 1), 0.85)
end

local function glass(config)
	config.Color = Color(1, 1, 1, 1)
	config.Roughness = 0
	config.Metallic = 0
	config.Refraction = 1
	return Material.FromConfig(config)
end

local function pool(seg, name, center, size_x, size_z, depth, tiles, stone)
	local wall = 0.2
	seg:Box(name .. "_floor", center + Vec3(0, 0.01, 0), Vec3(size_x, 0.02, size_z), tiles)
	seg:Box(
		name .. "_wall_n",
		center + Vec3(0, 0.6, -size_z / 2 - wall / 2),
		Vec3(size_x + wall * 2, 1.2, wall),
		stone
	)
	seg:Box(
		name .. "_wall_s",
		center + Vec3(0, 0.6, size_z / 2 + wall / 2),
		Vec3(size_x + wall * 2, 1.2, wall),
		stone
	)
	seg:Box(
		name .. "_wall_e",
		center + Vec3(size_x / 2 + wall / 2, 0.6, 0),
		Vec3(wall, 1.2, size_z),
		stone
	)
	seg:Box(
		name .. "_wall_w",
		center + Vec3(-size_x / 2 - wall / 2, 0.6, 0),
		Vec3(wall, 1.2, size_z),
		stone
	)
	Entity.New{
		Name = seg:Name(name .. "_water"),
		Parent = seg.root,
		transform = {Position = center + Vec3(0, depth, 0)},
		water_volume = {
			Size = Vec3(size_x, depth, size_z),
			Medium = "pool",
			WaveHeight = 0.08,
			WaveLength = 0.8,
			Foam = 0,
		},
	}
end

local function lamp(seg, name, position, lumen, color, spot)
	local entity = seg:Entity(name, position)
	local light = entity:AddComponent(spot and "light_spot" or "light_point")
	light:SetColor(color)
	light:SetLumen(lumen)
	light:SetSourceRadius(0.03)

	if spot then
		entity.transform:SetRotation(QuatDeg3(spot[3] or -90, 0, 0))
		light:SetInnerCone(spot[1])
		light:SetOuterCone(spot[2])
	end
end

return {
	title = "Caustics",
	lines = {
		"a wavy pool, crown and flint glass balls, a dispersing prism and a tilted mirror",
		"a sealed hall behind with an underwater spot under its pool",
		"needs r_pass_caustics 1, the lamps show at night",
	},
	size = Vec3(17, 5, 26),
	center = Vec3(-0.5, 0, -9),
	build = function(seg)
		local tiles = matte(0.8)
		local stone = matte(0.55)
		pool(seg, "pool", Vec3(0, 0, 0), 6, 4, 1, tiles, stone)
		seg:Sphere("pool_ball", Vec3(1.5, 0.3, 0.6), 0.3, matte(0.75))
		seg:Box("pool_step", Vec3(-1.6, 0.2, -0.8), Vec3(1.2, 0.4, 0.8), stone)
		seg:Sphere("ball_crown", Vec3(-6, 0.6, 2.5), 0.6, glass{IndexOfRefraction = 1.52})
		seg:Sphere(
			"ball_flint",
			Vec3(-6, 0.6, -1),
			0.6,
			glass{IndexOfRefraction = 1.62, AbbeNumber = 18}
		)
		local prism_position = Vec3(6, 1.3, 1)
		local across = Vec3(-PRISM_SUN.x, 0, -PRISM_SUN.z):GetNormalized()
		local along = Vec3(across.z, 0, -across.x)
		local up = Vec3(0, 1, 0)
		local side, length = 0.5, 1.2
		local height = side * math.sqrt(3) / 2
		local c, s = math.cos(math.rad(52)), math.sin(math.rad(52))
		local corners = {}

		for i, corner in ipairs{
			Vec2(-side / 2, -height / 3),
			Vec2(side / 2, -height / 3),
			Vec2(0, height * 2 / 3),
		} do
			corners[i] = across * (corner.x * c - corner.y * s) + up * (corner.x * s + corner.y * c)
		end

		local function triangle(poly, a, b, c, normal)
			if (b - a):GetCross(c - a):GetDot(normal) < 0 then b, c = c, b end

			for _, p in ipairs{a, c, b} do
				poly:AddVertex{pos = p, uv = Vec2(0, 0), normal = normal}
			end
		end

		seg:Shape(
			"Polygon",
			{
				Name = "prism",
				Position = prism_position,
				Material = glass{IndexOfRefraction = 1.62, AbbeNumber = 18},
				RigidBody = false,
				Polygon = function(poly)
					local half = along * (length / 2)

					for i = 1, 3 do
						local a, b = corners[i], corners[i % 3 + 1]
						local normal = (b - a):GetCross(along):GetNormalized()

						if normal:GetDot(a + b) < 0 then normal = -normal end

						triangle(poly, a - half, b - half, b + half, normal)
						triangle(poly, a - half, b + half, a + half, normal)
					end

					for _, sign in ipairs{-1, 1} do
						triangle(
							poly,
							corners[1] + half * sign,
							corners[2] + half * sign,
							corners[3] + half * sign,
							along * sign
						)
					end
				end,
			}
		)

		for i, sign in ipairs{-1, 1} do
			seg:Box(
				"prism_post_" .. i,
				prism_position + along * (sign * 0.68) - Vec3(0, 0.67, 0),
				Vec3(0.08, 1.26, 0.08),
				stone
			)
		end

		seg:Shape(
			"Polygon",
			{
				Name = "mirror",
				Position = Vec3(-7.8, 0.8, 3),
				Polygon = function(poly)
					shapes.BuildPlane(poly, Vec3(0, 0, 0), Vec3(0.92, -0.09, 0.39), 0.6, 0.9)
				end,
				Material = Material.FromConfig{Color = Color(1, 1, 1, 1), Metallic = 1, Roughness = 0.02, DoubleSided = true},
				Collision = false,
				RigidBody = false,
			}
		)
		local hall = Vec3(0, 0, -16)
		local hall_x, hall_z, hall_y = 9, 9, 4
		seg:Box(
			"hall_ceiling",
			hall + Vec3(0, hall_y + 0.15, 0),
			Vec3(hall_x + 0.6, 0.3, hall_z + 0.6),
			tiles
		)
		seg:Box(
			"hall_wall_n",
			hall + Vec3(0, hall_y / 2 + 0.15, -hall_z / 2 - 0.15),
			Vec3(hall_x + 0.6, hall_y + 0.3, 0.3),
			stone
		)
		seg:Box(
			"hall_wall_s",
			hall + Vec3(0, hall_y / 2 + 0.15, hall_z / 2 + 0.15),
			Vec3(hall_x + 0.6, hall_y + 0.3, 0.3),
			stone
		)
		seg:Box(
			"hall_wall_e",
			hall + Vec3(hall_x / 2 + 0.15, hall_y / 2 + 0.15, 0),
			Vec3(0.3, hall_y + 0.3, hall_z),
			stone
		)
		seg:Box(
			"hall_wall_w",
			hall + Vec3(-hall_x / 2 - 0.15, hall_y / 2 + 0.15, 0),
			Vec3(0.3, hall_y + 0.3, hall_z),
			stone
		)
		pool(seg, "hall_pool", hall, 4, 3, 1, tiles, stone)
		lamp(
			seg,
			"hall_underwater_lamp",
			hall + Vec3(0, 0.15, 0),
			12000,
			Color(0.85, 0.95, 1, 1),
			{25, 40, 90}
		)
		lamp(seg, "pool_lamp", Vec3(0.5, 2.6, 0.3), 30000, Color(1, 0.92, 0.8, 1))
		lamp(seg, "ball_spot", Vec3(-6, 2.6, 2.5), 20000, Color(1, 1, 1, 1), {12, 20})
		lamp(seg, "prism_lamp", Vec3(6.6, 2.6, 0.4), 15000, Color(1, 1, 1, 1))
		seg:Station("pool", Vec3(0, 0, 4), {"the pool floor under moving waves"})
		seg:Station(
			"balls",
			Vec3(-6, 0, 5),
			{"crown glass (front) and flint glass (back) focus the light"}
		)
		seg:Station("prism", Vec3(6.5, 0, 4), {"flint glass prism, splits light into colours"})
		seg:Station("mirror", Vec3(-5, 0, 5.5), {"a tilted mirror throws a patch onto the ground"})
		seg:Station(
			"hall",
			hall + Vec3(3.4, 0, 3.4),
			{"sealed hall: ceiling caustics from the underwater lamp"}
		)
	end,
}
