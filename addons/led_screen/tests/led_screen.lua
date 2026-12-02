local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local Color = import("goluwa/structs/color.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local test_render = import("test/test_render.lua")
import("lua/components/led_screen.lua")
local DOTS = 8

local function srgb_decode(c)
	return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
end

local function render_screen(draw, config, frames)
	test_render.Init2D()
	local ent = Entity.New{Name = "led_screen_test", Parent = Entity.World}
	ent:AddComponent("transform")
	config.Columns = 4
	config.Rows = 2
	config.DotsPerLed = DOTS
	local screen = ent:AddComponent("led_screen", config)
	screen:SetLayers{draw}
	frames()
	local img = screen:GetDisplayTexture():Download()
	ent:Remove()
	return img
end

local function led(img, column, row)
	return img:GetPixelFloat(column * DOTS + DOTS / 2, (1 - row) * DOTS + DOTS / 2)
end

local function scale()
	return 1 / (math.pi * 0.32 * 0.32)
end

local function quadrants(colors)
	return function(w, h)
		for i, color in ipairs(colors) do
			render2d.SetColor(color[1], color[2], color[3], 1)
			render2d.DrawRect(i - 1, 0, 1, h)
		end
	end
end

T.Test3D("an led screen lights round dots at the drawn colour and leaves the gaps between them dark", function(frames)
	local img = render_screen(quadrants{{1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {1, 1, 1}}, {}, frames)
	local r, g, b = led(img, 0, 0)
	T(r)["~"](scale(), 0.02)
	T(g)["~"](0, 1e-3)
	T(b)["~"](0, 1e-3)
	r, g, b = led(img, 3, 1)
	T(r)["~"](scale(), 0.02)
	T(g)["~"](scale(), 0.02)
	T(b)["~"](scale(), 0.02)
	r, g, b = img:GetPixelFloat(0, 0)
	T(r + g + b)["~"](0, 1e-3)
end)

T.Test3D("an led screen quantizes each channel to its colour depth in drive space", function(frames)
	local img = render_screen(
		quadrants{{0.4, 0.4, 0.4}, {0.9, 0.9, 0.9}, {0, 0, 0}, {0, 0, 0}},
		{ColorDepth = 2},
		frames
	)
	T(led(img, 0, 0))["~"](srgb_decode(1 / 3) * scale(), 0.02)
	T(led(img, 1, 0))["~"](scale(), 0.02)
end)

T.Test3D("a seven colour led screen switches each channel fully on or off", function(frames)
	local img = render_screen(
		quadrants{{0.7, 0.3, 0.9}, {0.2, 0.6, 0.1}, {0, 0, 0}, {0, 0, 0}},
		{ColorMode = "rgb7"},
		frames
	)
	local r, g, b = led(img, 0, 0)
	T(r)["~"](scale(), 0.02)
	T(g)["~"](0, 1e-3)
	T(b)["~"](scale(), 0.02)
	r, g, b = led(img, 1, 0)
	T(r)["~"](0, 1e-3)
	T(g)["~"](scale(), 0.02)
	T(b)["~"](0, 1e-3)
end)

T.Test3D("a single colour led screen lights its own colour wherever the drawing is bright", function(frames)
	local img = render_screen(
		quadrants{{0, 0.8, 0}, {0.2, 0.2, 0.2}, {0, 0, 0}, {0, 0, 0}},
		{ColorMode = "mono", MonoColor = Color(1, 0.5, 0, 1)},
		frames
	)
	local r, g, b = led(img, 0, 0)
	T(r)["~"](scale(), 0.02)
	T(g)["~"](srgb_decode(0.5) * scale(), 0.02)
	T(b)["~"](0, 1e-3)
	r, g, b = led(img, 1, 0)
	T(r + g + b)["~"](0, 1e-3)
end)

T.Test3D("a painted canvas drives the leds with the same values as a render2d colour", function(frames)
	local img = render_screen(
		{
			Paint = function(self, canvas)
				canvas:Clear(0.4, 0.4, 0.4, 1)
			end,
		},
		{ColorDepth = 8},
		frames
	)
	local r = led(img, 0, 0)
	T(r)["~"](srgb_decode(102 / 255) * scale(), 0.02)
end)

T.Test3D("a painted canvas lights exactly the leds it sets, the right way up", function(frames)
	local img = render_screen(
		{
			Paint = function(self, canvas)
				canvas:Clear(0, 0, 0, 0)
				canvas:Set(0, 0, 1, 0, 0, 1)
				canvas:Set(2, 1, 0, 1, 0, 1)
			end,
		},
		{},
		frames
	)
	local r, g = led(img, 0, 0)
	T(r)["~"](scale(), 0.02)
	r, g = led(img, 2, 1)
	T(g)["~"](scale(), 0.02)
	r, g = led(img, 0, 1)
	T(r + g)["~"](0, 1e-3)
	r, g = led(img, 1, 0)
	T(r + g)["~"](0, 1e-3)
end)

T.Test3D("leds outside the mask stay dark whatever is drawn", function(frames)
	local ent = Entity.New{Name = "led_screen_test", Parent = Entity.World}
	ent:AddComponent("transform")
	local screen = ent:AddComponent("led_screen", {Columns = 4, Rows = 2, DotsPerLed = DOTS})

	screen:SetMask(function(x, y)
		return x == 1 and y == 0
	end)

	screen:SetLayers{quadrants{{1, 1, 1}, {1, 1, 1}, {1, 1, 1}, {1, 1, 1}}}
	test_render.Init2D()
	frames()
	local img = screen:GetDisplayTexture():Download()
	ent:Remove()
	T(led(img, 1, 0))["~"](scale(), 0.02)
	T(led(img, 0, 0))["~"](0, 1e-3)
	T(led(img, 1, 1))["~"](0, 1e-3)
end)
