local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local segments = import("lua/led_screen/segments.lua")
local traffic_light = {}
traffic_light.COLORS = {
	red = {1, 0.04, 0},
	yellow = {1, 0.45, 0},
	green = {0, 1, 0.55},
}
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

local Head = {}
Head.__index = Head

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
					Brightness = config.brightness or 4000,
				}
			)
			screen:SetMask(segments.Mask(COUNTDOWN))
			local counter = segments.Counter{layout = COUNTDOWN}
			screen:SetLayers{counter}
			table.insert(self.counters, counter)
		else
			local color = traffic_light.COLORS[slot.color]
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
					Brightness = config.brightness or 4000,
				}
			)
			screen:SetMask(lamp_mask(slot.arrow))
			screen:SetLayers{
				function(w, h)
					if self.state == slot.color then
						render2d.SetColor(color[1], color[2], color[3], 1)
						render2d.DrawRect(0, 0, w, h)
					end
				end,
			}
			shapes.Box{
				Name = "traffic_light_visor",
				Parent = ent,
				Position = Vec3(0, 0.165, 0.08),
				Size = Vec3(0.32, 0.012, 0.16),
				Material = HOUSING,
				Collision = false,
			}
		end
	end

	return self
end

function Head:Set(color)
	self.state = color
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
