local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local shape_meshes = import("goluwa/render3d/model/shapes.lua")
local shapes = import("goluwa/entities/shapes.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local layers = import("lua/led_screen/layers.lua")
local traffic_light = import("lua/led_screen/traffic_light.lua")
import("lua/saved_views.lua").SetScene()

if _G.led_screens then _G.led_screens:Remove() end

local root = Entity.New{Name = "led_screens", Parent = Entity.World}
root:AddComponent("transform")
_G.led_screens = root
local static_body = {MotionType = "static", Friction = 0.8, Restitution = 0}
shapes.Polygon{
	Name = "led_screens_ground",
	Parent = root,
	Material = {Color = Color(0.42, 0.42, 0.4, 1), Roughness = 0.28},
	RigidBody = static_body,
	Polygon = function(poly)
		shape_meshes.BuildPlane(poly, Vec3(0, 0, 0), Vec3(0, 1, 0), 600, 600)
	end,
}
local metal = {Color = Color(0.25, 0.25, 0.26, 1), Roughness = 0.4, Metallic = 1}

local function box(name, position, size, material, parent)
	return shapes.Box{
		Name = "led_screens_" .. name,
		Parent = parent or root,
		Position = position,
		Size = size,
		Material = material,
		RigidBody = static_body,
	}
end

local function entity(name, position, rotation, parent)
	local ent = Entity.New{Name = "led_screens_" .. name, Parent = parent or root}
	ent:AddComponent("transform")
	ent.transform:SetPosition(position)
	ent.transform:SetRotation(rotation or QuatDeg3(0, 0, 0))
	return ent
end

local function sign(name, position, rotation, config, program, parent)
	local screen = entity(name, position, rotation, parent):AddComponent("led_screen", config)
	screen:SetLayers(program)
	return screen
end

local function stand(name, position, yaw, height, poles)
	local mount = entity(name .. "_stand", position, QuatDeg3(0, yaw, 0))

	for i, x in ipairs(poles) do
		box(
			name .. "_pole_" .. i,
			Vec3(x, height / 2, -0.05),
			Vec3(0.06, height, 0.06),
			metal,
			mount
		)
	end

	return mount
end

local CUP = {
	{
		"....X..X........",
		"...X..X.........",
		"....X..X........",
		"...X..X.........",
		"................",
		"WWWWWWWWWW......",
		"WBBBBBBBBW.WW...",
		"WBBBBBBBBWW..W..",
		"WBBBBBBBBW...W..",
		"WBBBBBBBBWW.W...",
		".WBBBBBBW.WW....",
		"..WWWWWW........",
		"YYYYYYYYYYYY....",
	},
	{
		"...X..X.........",
		"....X..X........",
		"...X..X.........",
		"....X..X........",
		"................",
		"WWWWWWWWWW......",
		"WBBBBBBBBW.WW...",
		"WBBBBBBBBWW..W..",
		"WBBBBBBBBW...W..",
		"WBBBBBBBBWW.W...",
		".WBBBBBBW.WW....",
		"..WWWWWW........",
		"YYYYYYYYYYYY....",
	},
}
local CUP_PALETTE = {
	X = {0.6, 0.6, 0.65},
	W = {1, 1, 1},
	B = {0.55, 0.25, 0.05},
	Y = {1, 0.7, 0},
}
local width = 192 * 0.01
sign(
	"welcome",
	Vec3(0, 0.21, 0.6),
	QuatDeg3(-12, 0, 0),
	nil,
	{
		layers.Plasma{brightness = 0.14, speed = 0.8},
		layers.Text{
			text = "CHÀO MỪNG QUÝ KHÁCH  •  WELCOME  •  OPEN 24H",
			size = 22,
			speed = 36,
			color = {1, 1, 1},
			outline = {0, 0, 0},
		},
		layers.Border{pattern = "rainbow", thickness = 2, mode = "clockwise", speed = 40},
	}
)
sign(
	"shop",
	Vec3(0, 1.8, 0),
	nil,
	nil,
	{
		layers.Stars{brightness = 0.9},
		layers.Text{
			text = "CỬA HÀNG ĐIỆN THOẠI  -  SALE 50%",
			size = 20,
			speed = 30,
			color = "rainbow",
		},
		layers.Border{pattern = "traffic", mode = "clockwise", speed = 24},
	},
	stand("shop", Vec3(-3.2, 0, -0.6), 18, 1.8, {-width / 2 + 0.15, width / 2 - 0.15})
)
box(
	"cafe_wall",
	Vec3(3.4, 1.6, -1.2),
	Vec3(3, 3.2, 0.3),
	{Color = Color(0.7, 0.68, 0.62, 1), Roughness = 0.85}
)
sign(
	"cafe",
	Vec3(3.4, 2.4, -1),
	nil,
	{Columns = 96},
	{
		layers.Snow{brightness = 0.7},
		layers.Sprite{frames = CUP, palette = CUP_PALETTE, x = 6, y = 10, fps = 3},
		layers.Text{
			text = "CAFÉ",
			size = 18,
			direction = "static",
			x = 34,
			y = 13,
			color = {1, 0.75, 0.2},
		},
		layers.Text{
			text = "ĐEN ĐÁ - SỮA ĐÁ - BẠC XỈU",
			size = 10,
			y = 26,
			speed = 18,
			color = {0.4, 0.9, 1},
		},
		layers.Border{pattern = "pearls", mode = "counterclockwise", speed = 12},
	}
)
sign(
	"open",
	Vec3(3.4, 1.15, -1),
	nil,
	{
		Columns = 64,
		Rows = 16,
		ColorMode = "mono",
		MonoColor = Color(1, 0.08, 0.02, 1),
	},
	{
		layers.Text{text = "OPEN", size = 14, direction = "static", y = 8},
		layers.Border{pattern = "dash", mode = "blink", blink_rate = 1.5},
	}
)
box("back_pole", Vec3(0, 1.6, -4), Vec3(0.12, 3.2, 0.12), metal)
sign(
	"party",
	Vec3(0, 3.2, -3.9),
	nil,
	{Columns = 128, ColorMode = "rgb7"},
	{
		layers.Fireworks{},
		layers.Text{
			text = "HAPPY\nNEW YEAR\n2027",
			size = 16,
			direction = "up",
			speed = 10,
			color = {1, 1, 0},
		},
	}
)
box("signal_pole", Vec3(-7, 2.9, -1.5), Vec3(0.16, 5.8, 0.16), metal)
box("signal_arm", Vec3(-4.75, 5.5, -1.5), Vec3(4.5, 0.1, 0.1), metal)

local function head(name, position, slots, horizontal)
	return traffic_light.Head{
		name = "led_screens_" .. name,
		parent = root,
		position = position,
		horizontal = horizontal,
		slots = slots,
	}
end

local straight = {
	head("main_countdown", Vec3(-6.3, 5.5, -1.35), {{countdown = true}}),
	head(
		"main",
		Vec3(-5.3, 5.5, -1.35),
		{{color = "red"}, {color = "yellow"}, {color = "green"}},
		true
	),
	head(
		"pole",
		Vec3(-6.75, 2.6, -1.35),
		{{countdown = true}, {color = "red"}, {color = "yellow"}, {color = "green"}}
	),
}
local left = {
	head(
		"left",
		Vec3(-3.8, 5.5, -1.35),
		{
			{color = "red", arrow = "left"},
			{color = "yellow", arrow = "left"},
			{color = "green", arrow = "left"},
		},
		true
	),
	head("left_countdown", Vec3(-2.9, 5.5, -1.35), {{countdown = true}}),
}
local CYCLE = {{"green", 20}, {"yellow", 3}, {"red", 25}}
local CYCLE_LENGTH = 48

local function phase_at(t)
	t = t % CYCLE_LENGTH

	for _, phase in ipairs(CYCLE) do
		if t < phase[2] then return phase[1], phase[2] - t end

		t = t - phase[2]
	end
end

local function drive(heads, t)
	local color, remaining = phase_at(t)

	for _, h in ipairs(heads) do
		h:Set(color)
		h:SetCountdown(color ~= "yellow" and math.ceil(remaining) or nil, color)
	end
end

event.AddListener("Update", "led_screens_signals", function()
	if not root:IsValid() then return event.destroy_tag end

	local t = system.GetElapsedTime() + tonumber(os.getenv("LED_SIGNAL_OFFSET") or "0")
	drive(straight, t)
	drive(left, t + 23)
end)

weather.SetSolarHours(5.95)
weather.SetTimeScale(0)
return root
