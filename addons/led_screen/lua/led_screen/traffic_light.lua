local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local shapes = import("goluwa/entities/shapes.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local segments = import("lua/led_screen/segments.lua")
local ies = import("goluwa/render3d/lighting/ies.lua")
local traffic_light = {}
traffic_light.COLORS = {
	red = {1, 0.04, 0},
	yellow = {1, 0.45, 0},
	green = {0, 1, 0.55},
}
traffic_light.COUNTDOWN_LUMINANCE = 5000
traffic_light.INTENSITY = 300
traffic_light.PROFILE = "traffic_light/signal_300mm"

-- a 300 mm LED signal's intensity by direction, shaped after the ITE VTCSH table: strongest about 5 degrees below the axis, 8% of that 27.5 degrees to the side, and a dim tail that real lenses keep out to the side
do
	local vertical, horizontal, candela = {}, {}, {}

	for gamma = 0, 180, 2.5 do
		vertical[#vertical + 1] = gamma
	end

	for c = 0, 180, 5 do
		horizontal[#horizontal + 1] = c
		local row = {}

		for i, gamma in ipairs(vertical) do
			local g, cr = math.rad(gamma), math.rad(c)
			local h = math.deg(math.atan2(math.sin(g) * math.sin(cr), math.cos(g)))
			local v = math.deg(math.asin(math.sin(g) * math.cos(cr)))
			row[i] = gamma < 90 and
				math.exp(-(h / 17.3) ^ 2 - ((v + 5) / 9.1) ^ 2) + 0.015 * math.cos(g)
				or
				0
		end

		candela[#candela + 1] = row
	end

	ies.Define(
		traffic_light.PROFILE,
		{
			vertical = vertical,
			horizontal = horizontal,
			candela = candela,
			units = 2,
			width = -0.3,
			length = -0.3,
		}
	)
end

local SLOT = 0.36
local DEPTH = 0.22
local LAMP_LEDS = 22
local LAMP_PITCH = 0.3 / LAMP_LEDS
local HOUSING = {Color = Color(0.03, 0.03, 0.032, 1), Roughness = 0.45, Metallic = 0}
local COUNTDOWN = segments.Layout{digits = 2, width = 9, height = 15, thickness = 2, gap = 3, x = 3, y = 3}

local function segment_distance(px, py, ax, ay, bx, by)
	local dx, dy = bx - ax, by - ay
	local t = math.clamp(((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy), 0, 1)
	return math.sqrt((px - ax - dx * t) ^ 2 + (py - ay - dy * t) ^ 2)
end

local ARROW_TURNS = {left = 0, up = 1, right = 2, down = 3}

local function lamp_mask(arrow)
	local c = LAMP_LEDS / 2

	if not arrow then
		return function(x, y)
			return (x + 0.5 - c) ^ 2 + (y + 0.5 - c) ^ 2 <= c * c
		end
	end

	local turns = ARROW_TURNS[arrow]
	return function(x, y)
		local px, py = x + 0.5 - c, y + 0.5 - c

		for _ = 1, turns do
			px, py = py, -px
		end

		return segment_distance(px, py, -7, 0, 7, 0) <= 1.1 or
			segment_distance(px, py, -7, 0, -1, -6) <= 1.1 or
			segment_distance(px, py, -7, 0, -1, 6) <= 1.1
	end
end

-- a cutaway visor: a cowl around the top and sides of a lamp, deepest on top and open below, so the lamp is seen from the road and sunlight from above does not wash it out
local VISOR_RADIUS = 0.165
local VISOR_THICKNESS = 0.006
local VISOR_DEPTH = 0.25
local VISOR_LIP = 0.06
local VISOR_FROM = math.rad(-35)
local VISOR_TO = math.rad(215)
local VISOR_SEGMENTS = 16

local function visor_triangle(poly, a, b, c, normal)
	if (b - a):GetCross(c - a):GetDot(normal) > 0 then b, c = c, b end

	poly:AddVertex{pos = a, uv = Vec2(0, 0), normal = normal}
	poly:AddVertex{pos = b, uv = Vec2(0, 0), normal = normal}
	poly:AddVertex{pos = c, uv = Vec2(0, 0), normal = normal}
end

local function build_visor(poly)
	local lowest = math.sin(VISOR_FROM)

	local function rim(i, radius)
		local angle = VISOR_FROM + (VISOR_TO - VISOR_FROM) * i / VISOR_SEGMENTS
		local depth = VISOR_LIP + (VISOR_DEPTH - VISOR_LIP) * (math.sin(angle) - lowest) / (1 - lowest)
		local x, y = math.cos(angle) * radius, math.sin(angle) * radius
		return Vec3(x, y, 0),
		Vec3(x, y, depth),
		Vec3(math.cos(angle), math.sin(angle), 0)
	end

	for i = 0, VISOR_SEGMENTS - 1 do
		local outer_back_a, outer_front_a, normal_a = rim(i, VISOR_RADIUS + VISOR_THICKNESS)
		local outer_back_b, outer_front_b, normal_b = rim(i + 1, VISOR_RADIUS + VISOR_THICKNESS)
		local inner_back_a, inner_front_a = rim(i, VISOR_RADIUS)
		local inner_back_b, inner_front_b = rim(i + 1, VISOR_RADIUS)
		local outward = (normal_a + normal_b):GetNormalized()
		visor_triangle(poly, outer_back_a, outer_front_a, outer_front_b, outward)
		visor_triangle(poly, outer_back_a, outer_front_b, outer_back_b, outward)
		visor_triangle(poly, inner_back_a, inner_front_a, inner_front_b, -outward)
		visor_triangle(poly, inner_back_a, inner_front_b, inner_back_b, -outward)
		local front = (
			outer_front_b - outer_front_a
		):GetCross(inner_front_a - outer_front_a):GetNormalized()

		if front.z < 0 then front = -front end

		visor_triangle(poly, outer_front_a, inner_front_a, inner_front_b, front)
		visor_triangle(poly, outer_front_a, inner_front_b, outer_front_b, front)
	end
end

local Head = {}
Head.__index = Head

local function lamp_brightness(luminance, color)
	return luminance / Color(color[1] ^ 2.2, color[2] ^ 2.2, color[3] ^ 2.2, 1):GetLuminance()
end

function traffic_light.Head(config)
	local self = setmetatable({lamps = {}, counters = {}}, Head)
	local slots = config.slots
	local horizontal = config.horizontal
	local n = #slots
	self.entity = Entity.New{Name = config.name or "traffic_light", Parent = config.parent}
	self.entity:AddComponent("transform")
	self.entity.transform:SetPosition(config.position)
	self.entity.transform:SetRotation(QuatDeg3(0, config.yaw or 0, 0))
	shapes.Box{
		Name = "traffic_light_housing",
		Parent = self.entity,
		Size = horizontal and Vec3(SLOT * n, SLOT, DEPTH) or Vec3(SLOT, SLOT * n, DEPTH),
		Material = HOUSING,
		Collision = false,
	}

	for i, slot in ipairs(slots) do
		local offset = (i - (n + 1) / 2) * SLOT
		local center = horizontal and Vec3(offset, 0, DEPTH / 2) or Vec3(0, -offset, DEPTH / 2)
		local ent = Entity.New{Name = "traffic_light_slot", Parent = self.entity}
		ent:AddComponent("transform")
		ent.transform:SetPosition(center)

		if slot.countdown then
			local screen = ent:AddComponent(
				"led_screen",
				{
					Columns = COUNTDOWN.columns,
					Rows = COUNTDOWN.rows,
					Pitch = 0.011,
					DotsPerLed = 8,
					ModuleColumns = COUNTDOWN.columns,
					ModuleRows = COUNTDOWN.rows,
					CaseDepth = 0,
					Brightness = lamp_brightness(traffic_light.COUNTDOWN_LUMINANCE, traffic_light.COLORS.red),
				}
			)
			screen:SetMask(segments.Mask(COUNTDOWN))
			local counter = segments.Counter{layout = COUNTDOWN}
			screen:SetLayers{counter}
			table.insert(self.counters, counter)
		else
			local color = traffic_light.COLORS[slot.color]
			local mask = lamp_mask(slot.arrow)
			local lit = 0

			for y = 0, LAMP_LEDS - 1 do
				for x = 0, LAMP_LEDS - 1 do
					if mask(x, y) then lit = lit + 1 end
				end
			end

			local beam = Entity.New{Name = "traffic_light_beam", Parent = ent}
			beam:AddComponent("transform")
			beam.transform:SetPosition(Vec3(0, 0, 0.02))
			beam.transform:SetRotation(QuatDeg3(-(config.beam_pitch or 0), 180, 0))
			local light = beam:AddComponent("light_point")
			light:SetColor(Color(color[1] ^ 2.2, color[2] ^ 2.2, color[3] ^ 2.2, 1))
			light:SetProfile(traffic_light.PROFILE)
			light:SetLumen((config.intensity or traffic_light.INTENSITY) * light:GetEmissionSolidAngle())
			light:SetSourceRadius(0.1)
			light:SetVisible(false)
			table.insert(self.lamps, {color = slot.color, light = light})
			local screen = ent:AddComponent(
				"led_screen",
				{
					Columns = LAMP_LEDS,
					Rows = LAMP_LEDS,
					Pitch = LAMP_PITCH,
					DotsPerLed = 8,
					ModuleColumns = LAMP_LEDS,
					ModuleRows = LAMP_LEDS,
					CaseDepth = 0,
					Brightness = lamp_brightness(1 / (lit * LAMP_PITCH * LAMP_PITCH), color),
					EmissiveLight = light,
				}
			)
			screen:SetMask(mask)
			screen:SetLayers{
				function(w, h)
					if self.state == slot.color then
						render2d.SetColor(color[1], color[2], color[3], 1)
						render2d.DrawRect(0, 0, w, h)
					end
				end,
			}
			shapes.Polygon{
				Name = "traffic_light_visor",
				Parent = ent,
				Polygon = build_visor,
				Material = HOUSING,
				RigidBody = false,
			}
		end
	end

	return self
end

function Head:Set(color)
	if self.state == color then return end

	self.state = color

	for _, lamp in ipairs(self.lamps) do
		lamp.light:SetVisible(lamp.color == color)
	end
end

function Head:SetCountdown(value, color)
	for _, counter in ipairs(self.counters) do
		counter.value = value
		counter.color = color and traffic_light.COLORS[color]
	end
end

function Head:Remove()
	self.entity:Remove()
end

return traffic_light
