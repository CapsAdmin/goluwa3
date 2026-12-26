local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Rect = import("goluwa/structs/rect.lua")
local Ang3 = import("goluwa/structs/ang3.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local system = import("goluwa/system.lua")
local utf8 = import("goluwa/string/utf8.lua")
local pvars = import("goluwa/cli/pvars.lua")
local objects = import("goluwa/objects/objects.lua")
local BaseTheme = import("./base.lua")
local JRPGTheme = objects.CreateTemplate("ui_theme_jrpg")
JRPGTheme.Base = BaseTheme
JRPGTheme.Name = "jrpg"
local ink = Color.FromHex("#04060d")
local night = Color.FromHex("#0d1626")
local neon = Color.FromHex("#3fd3e6")
local gold = Color.FromHex("#e8b64c")
local jade = Color.FromHex("#3fd68f")
local amber = Color.FromHex("#e8c15a")
local vermillion = Color.FromHex("#e04a33")
local warm_white = Color.FromHex("#eef4ff")
local border_steel = Color.FromHex("#2e5876")
local band_light = Color.FromHex("#1d4a78")
local target_color = Color.FromHex("#ff7a62")
local WHITE = Color(1, 1, 1, 1)
local BLACK = Color(0, 0, 0, 1)
local settings = {}

do
	local function setup(name, info)
		info.key = "ui_jrpg_" .. name
		info.callback = function(value)
			settings[name] = value
		end
		pvars.Setup2(info)
		settings[name] = pvars.Get(info.key)
	end

	pvars.StartGroup("Engine", "JRPG theme", {prefix = "ui_jrpg_"})
	setup(
		"motion",
		{
			default = "full",
			enums = {"full", "reduced", "off"},
			help = "what moves in the jrpg theme. reduced: only what answers the mouse and the keyboard, nothing moves by itself. off: every state is shown at once",
		}
	)
	setup(
		"glow",
		{
			default = 1,
			min = 0,
			max = 1,
			help = "how strong the glow around borders, gems and buttons is, 0 leaves only solid lines and fills",
		}
	)
	setup(
		"decoration",
		{
			default = true,
			help = "the dots in windows, the lines of the property grid and the shadow under windows",
		}
	)
	setup(
		"depth",
		{
			default = 1,
			min = 0,
			max = 1,
			help = "how far apart windows are when they are over each other. the front one has the longest shadow, the ones behind are dimmed, and the layers in a window slide against each other as the mouse moves. 0 is flat",
		}
	)
	setup(
		"glass",
		{
			default = 1,
			min = 0,
			max = 1,
			help = "how much of what is behind windows, menus and tooltips is seen through them, blurred. 0 is solid and costs nothing",
		}
	)
	pvars.EndGroup()
end

local function set_color(c, a)
	render2d.SetColor(c.r, c.g, c.b, a)
end

function JRPGTheme:CreatePalette()
	return self:ConfigurePalette(self.BaseClass.CreatePalette(self))
end

function JRPGTheme:ConfigurePalette(palette)
	palette:SetShades{
		ink,
		Color.FromHex("#8fa8c8"),
		warm_white,
	}
	palette:SetColors{
		red = vermillion,
		yellow = amber,
		blue = neon,
		green = jade,
		purple = Color.FromHex("#9b5de5"),
		brown = Color.FromHex("#8b5e3c"),
	}
	palette.AdjustmentOptions = self:MergeTables(palette.AdjustmentOptions, {target_contrast = 4.5})
	palette:SetMap{
		dashed_underline = warm_white:Copy():SetAlpha(0.15),
		button_color = neon,
		underline = neon,
		url_color = neon,
		property_selection = neon:Copy():SetAlpha(0.22),
		text_selection = neon:Copy():SetAlpha(0.35),
		text_highlight = Color.FromHex("#facc15"):SetAlpha(0.5),
		actual_black = ink,
		primary = neon,
		primary_focus = Color.FromHex("#2fa8bd"),
		secondary = gold,
		gold = gold,
		positive = jade,
		neutral = amber,
		negative = vermillion,
		prefab = "purple",
		ink = ink,
		heading = warm_white,
		default = warm_white,
		text = warm_white,
		text_input = warm_white,
		text_foreground = warm_white,
		text_button = warm_white,
		text_on_accent = warm_white,
		text_on_dark = warm_white,
		text_on_dark_muted = warm_white:Copy():SetAlpha(0.8),
		text_disabled = warm_white:Copy():SetAlpha(0.4),
		text_on_surface = warm_white,
		text_on_surface_variant = warm_white,
		text_on_card = warm_white,
		text_on_header_surface = warm_white,
		text_foreground_on_surface = warm_white,
		text_foreground_on_header_surface = warm_white,
		heading_on_surface = warm_white,
		heading_on_header_surface = warm_white,
		foreground = warm_white,
		background = ink,
		main_background = ink,
		surface = night,
		surface_alt = Color.FromHex("#101c33"),
		surface_variant = Color.FromHex("#0a1120"),
		surface_pearl = Color.FromHex("#0f192c"),
		surface_tile_1 = Color.FromHex("#0b1220"),
		surface_tile_2 = Color.FromHex("#0d1526"),
		surface_tile_3 = Color.FromHex("#09101c"),
		card = Color.FromHex("#0b1322"),
		header_surface = Color.FromHex("#12203c"),
		scrollbar_track = Color(1, 1, 1, 0.06),
		scrollbar = neon:Copy():SetAlpha(0.45),
		border = border_steel,
		invisible = Color(0, 0, 0, 0),
		clickable_disabled = Color(1, 1, 1, 0.15),
		button_normal = gold,
	}
	return palette
end

function JRPGTheme:GetWorldTextStyle()
	if not self.world_text_style then
		self.world_text_style = {
			foreground = self:GetColor("text_on_dark"),
			backdrop = ink,
			outline = ink,
			outline_width = 1,
			glow = self:GetColor("primary"):GetLerped(0.8, ink):SetAlpha(0.4),
			glow_softness = 1,
			glow_spread = 1.5,
		}
	end

	return self.world_text_style
end

function JRPGTheme:Initialize()
	self.BaseClass.Initialize(self)
	self:SetSizes(
		self:MergeTables(
			self:GetSizes(),
			{
				XXS = 3,
				XS = 4,
				S = 5,
				M = 7,
				L = 10,
				XL = 14,
				XXL = 20,
				icon = 14,
				header_icon = 12,
				small_icon = 10,
				step_icon = 10,
				toggle_box = 9,
				header_padding = 2,
				default = 7,
			}
		)
	)
	self:SetIconStyle(self:MergeTables(self:GetIconStyle(), {StrokeWidth = 1.25}))
	self:SetFontSizes(
		self:MergeTables(
			self:GetFontSizes(),
			{
				XS = 10,
				S = 11,
				M = 12,
				L = 18,
				XL = 25,
				XXL = 32,
				XXXL = 42,
			}
		)
	)
	self:SetFontStyles(
		self:MergeTables(
			self:GetFontStyles(),
			{
				heading = {"Orbitron", "Bold"},
				body_weak = {"Exo 2", "ExtraLight"},
				-- what is said and what can be answered
				caption = {"Exo 2", "Light"},
				body = {"Exo 2", "Regular"},
				body_strong = {"Exo 2", "Bold"},
			}
		)
	)
	self:SetFontCache({})
	local assets = import("goluwa/assets.lua")
	self.Textures = {
		GlowLinear = assets.GetTexture("textures/render/glow_linear.lua"),
		GlowPoint = assets.GetTexture("textures/render/glow_point.lua"),
		Gradient = assets.GetTexture("textures/render/gradient_linear.lua"),
	}
	self.DotFade = assets.GetTexture("textures/render/dot_fade.lua")
	self.Dial = assets.GetTexture("textures/render/dial.lua")
	self.Dots = assets.GetTexture("textures/render/dots.lua")
	self.Holo = assets.GetTexture("textures/render/holo.lua")
	-- the light over the tree of panels that is being drawn, from OnDrawTree
	self.light = {x = 0, y = 0, w = 1, h = 1}
	-- the order of the windows of a parent, sorted out once for every time a tree is drawn
	self.window_ranks = setmetatable({}, {__mode = "k"})
	self.drawn_trees = 0
	-- what Fade keeps of the panels it was asked for
	self.fades = setmetatable({}, {__mode = "k"})
	-- what is happening to panels right now, see Scramble, Glitch and DrawChange
	self.scrambles = setmetatable({}, {__mode = "k"})
	self.glitches = setmetatable({}, {__mode = "k"})
	self.changes = setmetatable({}, {__mode = "k"})
	self.GlowLineTexture = assets.GetTexture(
		"textures/render/glow_line.lua",
		{
			config = {
				core_thickness = 1,
				glow_radius = 9,
				glow_intensity = 0.2,
			},
		}
	)
	self.TrailFadeGradient = render2d.CreateGradient{
		width = 64,
		height = 1,
		angle = 90,
		stops = {
			{pos = 0, color = Color(1, 1, 1, 1)},
			{pos = 1, color = Color(1, 1, 1, 0.3)},
		},
	}

	do
		self.ModernFrameGradient = render2d.CreateGradient{
			mode = "linear",
			angle = 166,
			width = 512,
			height = 256,
			stops = {
				{pos = 0.0, color = Color.FromHex("#060b17")},
				{pos = 0.6, color = Color.FromHex("#0b162b")},
				{pos = 1.0, color = Color.FromHex("#14284b")},
			},
		}
		self.MenuRowFade = render2d.CreateGradient{
			mode = "linear",
			angle = 90,
			width = 256,
			height = 1,
			stops = {
				{pos = 0.0, color = Color(1, 1, 1, 1)},
				{pos = 1.0, color = Color(1, 1, 1, 0.12)},
			},
		}
		self.ButtonFadeIn = render2d.CreateGradient{
			mode = "linear",
			angle = 90,
			width = 128,
			height = 1,
			stops = {
				{pos = 0.0, color = Color(1, 1, 1, 0)},
				{pos = 1.0, color = Color(1, 1, 1, 1)},
			},
		}
		self.ButtonFadeOut = render2d.CreateGradient{
			mode = "linear",
			angle = 90,
			width = 128,
			height = 1,
			stops = {
				{pos = 0.0, color = Color(1, 1, 1, 1)},
				{pos = 1.0, color = Color(1, 1, 1, 0)},
			},
		}
		-- brighter toward the end, for the filled part of a slider
		self.ChargeH = render2d.CreateGradient{
			mode = "linear",
			angle = 90,
			width = 256,
			height = 1,
			stops = {
				{pos = 0, color = Color(1, 1, 1, 0.25)},
				{pos = 1, color = Color(1, 1, 1, 1)},
			},
		}
		self.ChargeV = render2d.CreateGradient{
			mode = "linear",
			angle = 0,
			width = 1,
			height = 256,
			stops = {
				{pos = 0, color = Color(1, 1, 1, 0.25)},
				{pos = 1, color = Color(1, 1, 1, 1)},
			},
		}
		-- light from the top edge and from the bottom edge
		self.FadeDown = render2d.CreateGradient{
			mode = "linear",
			angle = 0,
			width = 1,
			height = 64,
			stops = {
				{pos = 0, color = Color(1, 1, 1, 1)},
				{pos = 1, color = Color(1, 1, 1, 0)},
			},
		}
		self.FadeUp = render2d.CreateGradient{
			mode = "linear",
			angle = 180,
			width = 1,
			height = 64,
			stops = {
				{pos = 0, color = Color(1, 1, 1, 1)},
				{pos = 1, color = Color(1, 1, 1, 0)},
			},
		}
		-- a slanted band with nothing at its ends, see DrawSheen
		self.Sheen = render2d.CreateGradient{
			mode = "linear",
			angle = 70,
			width = 128,
			height = 32,
			stops = {
				{pos = 0.2, color = Color(1, 1, 1, 0)},
				{pos = 0.5, color = Color(1, 1, 1, 1)},
				{pos = 0.8, color = Color(1, 1, 1, 0)},
			},
		}
	end
end

-- the padding is tight, but text needs room next to a cut corner
function JRPGTheme:GetButtonPadding()
	return Rect(8, 5, 8, 5)
end

function JRPGTheme:GetWindowHeaderPadding()
	return Rect(10, 2, 5, 2)
end

function JRPGTheme:GetScrollbarWidth()
	return 8
end

function JRPGTheme:DrawDiamond(x, y, size)
	render2d.DrawShape{
		x = x - size / 2,
		y = y - size / 2,
		w = size,
		h = size,
		angle = math.rad(45),
	}
end

function JRPGTheme:DrawDiamond2(x, y, size)
	self:DrawDiamond(x, y, size / 3)
	render2d.DrawShape{
		x = x - size / 2,
		y = y - size / 2,
		w = size,
		h = size,
		angle = math.rad(45),
		layers = {
			{outline_width = -1},
		},
	}
end

function JRPGTheme:DrawGem(x, y, size, color)
	render2d.PushBlendPreset("additive")
	set_color(color, 1)
	self:DrawDiamond(x, y, size)
	set_color(WHITE, 0.9)
	self:DrawDiamond(x, y, size * 0.4)
	render2d.PopBlendMode()
end

function JRPGTheme:DrawPill(x, y, w, h)
	local goldc = self:GetColor("gold")
	local accent = self:GetColor("primary")
	render2d.DrawShape{
		x = x,
		y = y,
		w = w,
		h = h,
		border_radius = h,
		int = true,
		layers = {
			{color = Color(1, 1, 1, 1), texture = self.ModernFrameGradient},
			{color = goldc, alpha = 0.7, texture = false, outline_width = -1},
		},
	}
	render2d.PushBlendPreset("additive")
	self:DrawGem(x + 4, y + h / 2, 6, accent)
	self:DrawGem(x + w - 4, y + h / 2, 6, accent)
	render2d.PopBlendMode()
end

function JRPGTheme:DrawBadge(x, y, w, h)
	local goldc = self:GetColor("gold")
	render2d.DrawShape{
		x = x,
		y = y,
		w = w,
		h = h,
		color = goldc,
		alpha = 0.85,
		texture = self.Textures.Gradient,
		color_uv = {x = -0.1, y = 0, w = 0.75, h = 1},
		border_radius = h,
		int = true,
	}
	render2d.PushBlendPreset("additive")
	self:DrawGem(x + 8, y + h / 2, 7, goldc)
	render2d.PopBlendMode()
end

function JRPGTheme:DrawGlowLine(x1, y1, x2, y2, thickness)
	local dx = x2 - x1
	local dy = y2 - y1
	local length = math.sqrt(dx * dx + dy * dy)
	local angle = math.atan2(dy, dx)
	render2d.PushMatrix()
	render2d.Translatef(x1, y1)
	render2d.Rotate(angle)
	render2d.DrawShape{
		x = 0,
		y = -thickness / 2,
		w = length,
		h = thickness,
		texture = self.GlowLineTexture,
	}
	render2d.PopMatrix()
end

function JRPGTheme:DrawGlow(x, y, size)
	render2d.DrawShape{
		x = x - size / 2,
		y = y - size / 2,
		w = size,
		h = size,
		texture = self.Textures.GlowPoint,
	}
end

function JRPGTheme:DrawCircle(x, y, size, width, softness)
	render2d.DrawShape{
		x = x - size,
		y = y - size,
		w = size * 2,
		h = size * 2,
		border_radius = size,
		sdf_softness = softness,
		int = true,
		layers = {
			{outline_width = -(width or 1)},
		},
	}
end

function JRPGTheme:DrawMagicCircle(x, y, size, opts)
	opts = opts or {}
	local cyan = self:GetColor("primary")
	local goldc = self:GetColor("gold")
	render2d.SetTexture(nil)
	render2d.PushBlendPreset("additive")
	set_color(cyan, 0.9)
	local softness = size * 0.04
	self:DrawCircle(x, y, size, 3, softness)
	self:DrawCircle(x, y, size * 1.5, 1, softness)
	self:DrawCircle(x, y, size * 1.7, 1, softness)
	self:DrawCircle(x, y, size * 3, 1, softness)
	local d = math.max(4, size * 0.15)

	for i = 1, 8 do
		local a = (i / 8) * math.pi * 2 + math.pi / 8
		set_color(goldc, 0.9)
		self:DrawDiamond(x + math.cos(a) * size * 1.5, y + math.sin(a) * size * 1.5, d)
	end

	for i = 1, 16 do
		local a = (i / 16) * math.pi * 2
		local r1 = size * 1.8
		local r2 = size * 2.2
		set_color(cyan, 0.5)
		self:DrawGlowLine(
			x + math.cos(a) * r1,
			y + math.sin(a) * r1,
			x + math.cos(a) * r2,
			y + math.sin(a) * r2,
			1.5
		)
	end

	render2d.PopBlendMode()
end

-- what a panel shows of itself moves toward a target from wherever it is, so an effect that is cut short turns around
-- instead of jumping. from is what it starts at when the panel is drawn for the first time
function JRPGTheme:Fade(pnl, key, target, speed, from)
	if not pnl then return target end

	local fades = self.fades[pnl]

	if not fades then
		fades = {}
		self.fades[pnl] = fades
	end

	local now = system.GetUnscaledElapsedTime()
	local fade = fades[key]

	if not fade then
		fade = {value = from or target, time = now}
		fades[key] = fade
	end

	if settings.motion == "off" then
		fade.value = target
	else
		fade.value = target + (fade.value - target) * math.exp(-(now - fade.time) * speed)

		if math.abs(fade.value - target) < 0.002 then fade.value = target end
	end

	fade.time = now
	return fade.value
end

-- 0 to 1 over and over, nil when nothing should move by itself
function JRPGTheme:GetCycle(seconds, offset)
	if settings.motion ~= "full" then return end

	return (system.GetUnscaledElapsedTime() / seconds + (offset or 0)) % 1
end

-- a slow breath around 1
function JRPGTheme:GetPulse(seconds, amount, offset)
	local cycle = self:GetCycle(seconds, offset)
	return cycle and 1 + math.sin(cycle * math.pi * 2) * amount or 1
end

function JRPGTheme:Animate(pnl, config)
	if settings.motion == "off" then
		pnl.animation:StopAnimations(config.id)
		return config.set(config.to, pnl, config.id)
	end

	return self.BaseClass.Animate(self, pnl, config)
end

function JRPGTheme:PushGlow(color, alpha)
	render2d.PushBlendPreset("additive")
	set_color(color, alpha * settings.glow)
end

function JRPGTheme:PopGlow()
	render2d.PopBlendMode()
end

-- the shape everything is made of, a box with cut corners. cuts are the sizes of the top left, top right, bottom right
-- and bottom left cut
function JRPGTheme:DrawPlate(x, y, w, h, cuts, layers)
	render2d.DrawShape{
		x = x,
		y = y,
		w = w,
		h = h,
		shape = "chamfered",
		border_radius = cuts,
		texture = false,
		int = true,
		layers = layers,
	}
end

-- light around a plate, drawn before it
function JRPGTheme:DrawPlateGlow(x, y, w, h, cuts, color, alpha, softness)
	alpha = alpha * settings.glow

	if alpha < 0.005 then return end

	render2d.PushBlendPreset("additive")
	self:DrawPlate(x, y, w, h, cuts, {{color = color, alpha = alpha, sdf_softness = softness}})
	render2d.PopBlendMode()
end

do
	local LIGHT_REACH = 260

	-- the mouse is a light held over the ui. the renderer lights whatever is drawn between PushLight and PopLight, so
	-- its place is all that has to be known here
	function JRPGTheme:OnDrawTree(root)
		self.drawn_trees = self.drawn_trees + 1
		local size = root.transform:GetSize()
		local light = self.light
		light.w, light.h = math.max(size.x, 1), math.max(size.y, 1)
		local pos

		if settings.motion ~= "off" and (root.ui_pointer or system.GetWindow()) then
			pos = root:GetPointer():GetPosition()

			if pos and (pos.x < 0 or pos.y < 0 or pos.x > size.x or pos.y > size.y) then
				pos = nil
			end
		end

		-- without a mouse the light goes back over the middle and out
		light.x = self:Fade(root, "light_x", pos and pos.x or size.x / 2, pos and 14 or 4)
		light.y = self:Fade(root, "light_y", pos and pos.y or size.y / 2, pos and 14 or 4)
		light.reach = self:Fade(root, "light_reach", pos and 1 or 0, 6) * settings.glow * LIGHT_REACH
		light.root = root
		self:ResetLight()
	end

	-- back to the mouse after something else was lit from a place of its own
	function JRPGTheme:ResetLight()
		local light = self.light
		render2d.PushMatrix()
		render2d.SetWorldMatrix(light.root.transform:GetWorldMatrix())
		render2d.SetLightPosition(light.x, light.y, light.reach)
		render2d.PopMatrix()
	end

	-- bevel is how far in from its border a shape is lit, with 0 it is only its flat surface
	function JRPGTheme:PushLight(strength, bevel)
		local c = self:GetColor("primary")
		render2d.PushPointLight(true)
		render2d.PushLightColor(c.r, c.g, c.b)
		render2d.PushLightStrength(strength)
		render2d.PushBevelWidth(bevel or 2)
	end

	function JRPGTheme:PopLight()
		render2d.PopBevelWidth()
		render2d.PopLightStrength()
		render2d.PopLightColor()
		render2d.PopPointLight()
	end

	-- where the light is from the middle of a panel, -1 to 1 over the whole screen
	function JRPGTheme:GetLook(pnl)
		if not pnl or settings.depth == 0 then return 0, 0 end

		local light = self.light
		local world = pnl.transform:GetWorldMatrix()
		local size = pnl.transform:GetSize()
		return math.clamp((light.x - world.m30 - size.x / 2) / light.w * 2, -1, 1),
		math.clamp((light.y - world.m31 - size.y / 2) / light.h * 2, -1, 1)
	end
end

-- how many windows are over this one
function JRPGTheme:GetWindowRank(window)
	local parent = window:GetParent()
	local ranks = self.window_ranks[parent]

	if not ranks or ranks.tree ~= self.drawn_trees then
		ranks = {tree = self.drawn_trees, windows = setmetatable({}, {__mode = "k"})}
		self.window_ranks[parent] = ranks
		local siblings = parent:GetChildren()
		local rank = 0

		for i = #siblings, 1, -1 do
			local sibling = siblings[i]

			if sibling.Name == "window" then
				ranks.windows[sibling] = rank

				if sibling.visual:GetVisible() then rank = rank + 1 end
			end
		end
	end

	return ranks.windows[window] or 0
end

do
	local SIGMA = 14
	local SOLID = 0.66
	local BEND = 30
	local BEND_WIDTH = 14
	local COATING = 0.4
	-- what is seen through the glass is darker
	local GLASS_COLOR = Color(0.78, 0.78, 0.78, 1)

	-- before anything of a panel is drawn. returns if what is behind it can be seen and how solid its own color is then
	function JRPGTheme:PrepareGlass(w, h, reuse)
		if settings.glass == 0 then return false, 1 end

		if not render2d.PrepareBackdrop(0, 0, w, h, SIGMA, reuse) then
			return false, 1
		end

		return true, 1 + (SOLID - 1) * settings.glass
	end

	function JRPGTheme:DrawGlass(w, h, cuts)
		render2d.DrawBackdrop(
			SIGMA,
			{
				x = 0,
				y = 0,
				w = w,
				h = h,
				shape = "chamfered",
				border_radius = cuts,
				color = GLASS_COLOR,
				int = true,
			},
			BEND * settings.glass,
			BEND_WIDTH,
			COATING * settings.glass
		)
	end
end

do
	local MAX_LAG = 16

	-- once before anything of a window is drawn. what is in its glass and its shadow come after it when it is dragged
	function JRPGTheme:UpdateLag(window)
		local world = window.transform:GetWorldMatrix()
		local x = self:Fade(window, "lag_x", world.m30, 11) - world.m30
		local y = self:Fade(window, "lag_y", world.m31, 11) - world.m31
		-- a long way behind moves less and less
		local length = math.sqrt(x * x + y * y)
		local scale = length > 0 and
			MAX_LAG * (
				1 - math.exp(-length / MAX_LAG)
			) / length * settings.depth or
			0
		window.jrpg_lag_x, window.jrpg_lag_y = x * scale, y * scale
	end

	function JRPGTheme:GetLag(window)
		if not window then return 0, 0 end

		return window.jrpg_lag_x or 0, window.jrpg_lag_y or 0
	end
end

-- a tight shadow where the plate is and a wide one that falls away from the light. height is how far the panel is over
-- what is under it, 0 to 1
function JRPGTheme:DrawPlateShadow(x, y, w, h, cuts, alpha, pnl, height)
	if not settings.decoration then return end

	local far = (height or 0.5) * settings.depth
	local look_x, look_y = self:GetLook(pnl)
	self:DrawPlate(x, y + 2, w, h, cuts, {{color = ink, alpha = alpha * 0.6, sdf_softness = 10}})
	local lag_x, lag_y = self:GetLag(pnl)
	self:DrawPlate(
		math.floor(x - look_x * 16 * far + lag_x + 0.5),
		math.floor(y + 4 + (6 - look_y * 10) * far + lag_y + 0.5),
		w,
		h,
		cuts,
		{{color = ink, alpha = alpha * 0.8, sdf_softness = 14 + 26 * far}}
	)
end

-- a slanted band of light that crosses the plate, progress is 0 to 1
function JRPGTheme:DrawSheen(x, y, w, h, cuts, color, alpha, progress, band)
	alpha = alpha * settings.glow

	if progress <= 0 or progress >= 1 or alpha < 0.005 then return end

	band = band or math.max(h * 1.5, 40)
	local center = -band / 2 + (w + band) * progress
	render2d.PushBlendPreset("additive")
	render2d.DrawShape{
		x = x,
		y = y,
		w = w,
		h = h,
		shape = "chamfered",
		border_radius = cuts,
		texture = self.Sheen,
		color_uv = {x = 0.5 - center / band, y = 0, w = 0.5 + (w - center) / band, h = 1},
		color = color,
		alpha = alpha,
		int = true,
	}
	render2d.PopBlendMode()
end

-- a corner is not cut further than what the padding keeps clear, content that fills its panel is not poked through
local function limit_cut(pnl, cut)
	if not pnl or not pnl.layout then return cut end

	local padding = pnl.layout:GetPadding()
	return math.min(cut, math.min(padding.x, padding.y, padding.w, padding.h) * 2)
end

-- the solid ends of a border next to a cut corner. cx, cy is the corner without the cut, dx, dy points into the panel
function JRPGTheme:DrawBracket(cx, cy, dx, dy, cut, length, color, alpha)
	set_color(color, alpha)
	render2d.SetTexture(nil)
	local x = dx > 0 and cx + cut or cx - cut - length
	local y = dy > 0 and cy + cut or cy - cut - length
	render2d.DrawRect(x, dy > 0 and cy or cy - 2, length, 2)
	render2d.DrawRect(dx > 0 and cx or cx - 2, y, 2, length)
end

-- a gem outside of a cut corner with a side along the cut
function JRPGTheme:DrawCornerGem(cx, cy, dx, dy, cut, size, color, alpha)
	local offset = cut / 2 - (size / 2 + 2.5) * math.sqrt(0.5)
	local x, y = cx + dx * offset, cy + dy * offset

	if settings.glow > 0 then
		self:PushGlow(color, 0.35 * alpha)
		self:DrawGlow(x, y, size * 4)
		self:PopGlow()
	end

	render2d.SetTexture(nil)
	set_color(ink, 0.85 * alpha)
	self:DrawDiamond(x, y, size + 1)
	set_color(color, alpha)
	render2d.DrawShape{
		x = x - size / 2,
		y = y - size / 2,
		w = size,
		h = size,
		angle = math.rad(45),
		layers = {{outline_width = -1}},
	}
	set_color(color:GetLerped(0.6, WHITE), alpha)
	self:DrawDiamond(x, y, size * 0.4)
end

local FRAME_LEVELS = {
	[0] = {cut = 7, border = 0.75, glow = 0},
	[1] = {cut = 7, border = 1, glow = 0},
	[2] = {cut = 10, border = 1, glow = 0.35, shadow = 0.5, gem = 5},
	[3] = {cut = 11, border = 1, glow = 0.5, shadow = 0.6, gem = 6},
}

local function frame_cuts(emphasis, pnl)
	local level = FRAME_LEVELS[emphasis] or FRAME_LEVELS[0]
	local cut = limit_cut(pnl, level.cut)

	if level.gem then return {cut, cut, cut, cut}, level, cut end

	return {cut, 0, cut, 0}, level, cut
end

function JRPGTheme:DrawFrame(size, emphasis, pnl)
	local cuts, level = frame_cuts(emphasis, pnl)
	local glass, solid = false, 1

	if pnl and pnl.Name == "tooltip_overlay" then
		glass, solid = self:PrepareGlass(size.x, size.y)
	end

	if level.shadow then
		self:DrawPlateShadow(0, 0, size.x, size.y, cuts, level.shadow, pnl)
	end

	if level.glow > 0 then
		self:DrawPlateGlow(0, 0, size.x, size.y, cuts, self:GetColor("primary"), level.glow * 0.5, 8)
	end

	if glass then self:DrawGlass(size.x, size.y, cuts) end

	self:DrawPlate(
		0,
		0,
		size.x,
		size.y,
		cuts,
		{{color = WHITE, alpha = solid, texture = self.ModernFrameGradient}}
	)
end

function JRPGTheme:DrawFramePost(size, emphasis, pnl)
	local cuts, level, cut = frame_cuts(emphasis, pnl)
	local w, h = size.x, size.y
	local accent = self:GetColor("primary")
	local border = self:GetColor("border")
	self:PushLight(1.2)
	self:DrawPlate(0, 0, w, h, cuts, {{color = border, alpha = level.border, outline_width = -1}})
	self:PopLight()
	local length = math.floor(math.min(w * 0.2, h * 0.2, 14))

	if cut >= 4 and length >= 3 then
		local mark = border:GetLerped(level.gem and 0.9 or 0.45, accent)
		self:DrawBracket(0, 0, 1, 1, cut, length, mark, 1)
		self:DrawBracket(w, h, -1, -1, cut, length, mark, 1)

		if level.gem then
			self:DrawBracket(w, 0, -1, 1, cut, length, mark, 1)
			self:DrawBracket(0, h, 1, -1, cut, length, mark, 1)
			local pulse = self:GetPulse(3, 0.2) * 0.8
			self:DrawCornerGem(0, 0, 1, 1, cut, level.gem, accent, pulse)
			self:DrawCornerGem(w, 0, -1, 1, cut, level.gem, accent, pulse)
			self:DrawCornerGem(w, h, -1, -1, cut, level.gem, accent, pulse)
			self:DrawCornerGem(0, h, 1, -1, cut, level.gem, accent, pulse)
		end
	end
end

do
	local WINDOW_CUT = 11
	local OPEN_TIME = 0.32
	-- a window with this many over it only has glass when that needs no new blur
	local GLASS_RANK = 4

	local function get_draw_scale(window)
		return window.transform:GetDrawScaleOffset()
	end

	local function set_draw_scale(value, window)
		window.transform:SetDrawScaleOffset(value)
	end

	local function get_opacity(window)
		return window.visual:GetOpacity()
	end

	local function set_opacity(value, window)
		window.visual:SetOpacity(value)
	end

	local function get_offset(window)
		return window.transform:GetDrawPositionOffset()
	end

	local function set_offset(value, window)
		window.transform:SetDrawPositionOffset(value)
	end

	local CLOSE_TIME = 0.2
	local MINIMIZE_TIME = 0.26
	local MOVE_TIME = 0.24
	local DOCK_SCALE = Vec2(0.12, 0.04)

	-- a new animation of a window takes over from the one that runs, from where it is
	local function animate_window(window, scale, offset, opacity, time, interpolation, callback)
		window.animation:Animate{
			id = "window_scale",
			get = get_draw_scale,
			set = set_draw_scale,
			to = scale,
			time = time,
			interpolation = interpolation,
			callback = callback,
		}
		window.animation:Animate{
			id = "window_offset",
			get = get_offset,
			set = set_offset,
			to = offset,
			time = time,
			interpolation = interpolation,
		}
		window.animation:Animate{
			id = "window_opacity",
			get = get_opacity,
			set = set_opacity,
			to = opacity,
			time = time,
			interpolation = opacity == 1 and "outExpo" or "inCubic",
		}
	end

	-- as it is when nothing happens to it. it can be shown again by something that knows nothing of the animations
	local function reset_window(window)
		window.jrpg_closing = nil

		for _, id in ipairs{"window_scale", "window_offset", "window_opacity"} do
			window.animation:StopAnimations(id)
		end

		window.transform:SetDrawScaleOffset(Vec2(1, 1))
		window.transform:SetDrawPositionOffset(Vec2(0, 0))
		window.visual:SetOpacity(1)
	end

	-- from the middle of the window to the middle of the bottom edge, where the dock is
	local function get_dock_offset(window)
		local transform = window.transform
		local space = window:GetParent().transform:GetSize()
		local center = transform:GetPosition() + transform:GetSize() / 2
		return Vec2(space.x / 2, space.y) - center
	end

	-- a line of light that opens into the window, or the window comes up from the dock
	function JRPGTheme:OnWindowShown(window, restored)
		reset_window(window)

		if settings.motion == "off" then return end

		self.fades[window] = nil

		if restored then
			window.transform:SetDrawScaleOffset(DOCK_SCALE:Copy())
			window.transform:SetDrawPositionOffset(get_dock_offset(window))
		else
			window.transform:SetDrawScaleOffset(Vec2(0.92, 0.02))
		end

		window.visual:SetOpacity(0.01)
		animate_window(window, Vec2(1, 1), Vec2(0, 0), 1, OPEN_TIME, "outExpo")
	end

	-- like a screen that is turned off, the window falls together to a line of light that shrinks away to the middle
	function JRPGTheme:OnWindowClosing(window, done)
		if settings.motion == "off" then return done() end

		window.jrpg_closing = true
		window.animation:StopAnimations()
		window.animation:Animate{
			id = "window_scale",
			get = get_draw_scale,
			set = set_draw_scale,
			to = {Vec2(1, 0.012), Vec2(0.01, 0.006)},
			time = CLOSE_TIME,
			interpolation = "inOutSine",
			callback = function()
				done()

				if window:IsValid() then reset_window(window) end
			end,
		}
	end

	-- shrinks into the dock
	function JRPGTheme:OnWindowMinimized(window, done)
		if settings.motion == "off" then return done() end

		animate_window(
			window,
			DOCK_SCALE:Copy(),
			get_dock_offset(window),
			0.01,
			MINIMIZE_TIME,
			"outCubic",
			function()
				done()
				reset_window(window)
			end
		)
	end

	-- grows or shrinks from where it was, and the lights run around it when it is there
	function JRPGTheme:OnWindowMoved(window, position, size)
		if settings.motion == "off" then return end

		local transform = window.transform
		local new_size = transform:GetSize()
		transform:SetDrawScaleOffset(Vec2(size.x / new_size.x, size.y / new_size.y))
		transform:SetDrawPositionOffset(position + size / 2 - transform:GetPosition() - new_size / 2)
		animate_window(window, Vec2(1, 1), Vec2(0, 0), 1, MOVE_TIME, "outCubic")
		window.jrpg_front_time = system.GetUnscaledElapsedTime()
	end

	-- 0 to 1, how much a window is the one in front
	local function get_focus(self, window)
		if not window then return 1 end

		return self:Fade(window, "focus", self:GetWindowRank(window) == 0 and 1 or 0, 9)
	end

	-- 1 for the window in front, half of that for every window over this one
	local function get_height(self, window)
		if not window then return 1 end

		return self:Fade(window, "height", 0.5 ^ self:GetWindowRank(window), 9)
	end

	local function get_header_height(window)
		local header = window and window._header

		if not header or not header.visual:GetVisible() then return 0 end

		return header.transform:GetHeight()
	end

	local function get_bottom_cut(content)
		return math.min(WINDOW_CUT, limit_cut(content, WINDOW_CUT))
	end

	function JRPGTheme:DrawWindow(window)
		if window.Hud then return end

		local size = window.transform:GetTotalSize()
		local focus = get_focus(self, window)
		local bottom = get_bottom_cut(window._content)
		local cuts = {WINDOW_CUT, WINDOW_CUT, bottom, bottom}
		local glass, solid = self:PrepareGlass(size.x, size.y, self:GetWindowRank(window) >= GLASS_RANK)
		window.jrpg_solid = solid
		self:UpdateLag(window)

		-- the title is decoded when the window opens
		if not window.jrpg_decoded then
			window.jrpg_decoded = true

			if window._title then self:Scramble(window._title, 0.5) end
		end

		self:DrawPlateShadow(
			0,
			0,
			size.x,
			size.y,
			cuts,
			0.45 + 0.25 * focus,
			window,
			get_height(self, window)
		)
		self:DrawPlateGlow(
			0,
			0,
			size.x,
			size.y,
			cuts,
			self:GetColor("primary"),
			0.06 + 0.26 * focus * self:GetPulse(4, 0.15),
			10
		)

		if glass then self:DrawGlass(size.x, size.y, cuts) end
	end

	function JRPGTheme:DrawHeader(size, emphasis, header)
		local window = header and header.Window
		local focus = get_focus(self, window)
		local accent = self:GetColor("primary")
		local cuts = {WINDOW_CUT, WINDOW_CUT, 0, 0}
		self:DrawPlate(
			0,
			0,
			size.x,
			size.y,
			cuts,
			{
				{color = Color.FromHex("#081020"), alpha = window and window.jrpg_solid or 1},
				{color = accent, alpha = 0.05 + 0.13 * focus, texture = self.ButtonFadeOut},
				{color = accent, alpha = 0.04 + 0.04 * focus, texture = self.FadeDown},
			}
		)
	end

	-- the line between the header and the content, drawn over both. it is gold under the title, further when the window
	-- comes to the front
	local function draw_title_line(self, w, focus)
		local gold = self:GetColor("gold")
		local length = math.floor(w * (0.2 + 0.3 * focus))
		render2d.SetTexture(nil)
		set_color(self:GetColor("border"):GetLerped(focus * 0.35, self:GetColor("primary")), 1)
		render2d.DrawRect(1, -1, w - 2, 1)
		set_color(gold, 0.5 + 0.5 * focus)
		render2d.SetTexture(self.ButtonFadeOut)
		render2d.DrawRect(1, -1, length, 1)
		render2d.SetTexture(nil)
		local cycle = self:GetCycle(5)

		-- a glint that runs along the line, with a pause between two of them
		if cycle and cycle < 0.5 and focus > 0.01 then
			local x = w * cycle * 2
			local half = math.min(60, x, w - x)
			self:PushGlow(WHITE, focus * 0.5)
			self:DrawGlowLine(x - half, -0.5, x + half, -0.5, 9)
			self:PopGlow()
		end
	end

	local HOLO_SIZE = 1100

	-- the border has the colors of the coating of the glass. they lie still on the screen and slide with the light, so a
	-- window that is dragged goes through them
	local function draw_coated_border(self, window, w, h, cuts, alpha)
		alpha = alpha * settings.glass

		if not window or alpha < 0.005 then return end

		local look_x, look_y = self:GetLook(window)
		local world = window.transform:GetWorldMatrix()
		local x = world.m30 / HOLO_SIZE - look_x * 0.22
		local y = -world.m31 / HOLO_SIZE + look_y * 0.22
		render2d.PushBlendPreset("additive")
		render2d.DrawShape{
			x = 0,
			y = 0,
			w = w,
			h = h,
			shape = "chamfered",
			border_radius = cuts,
			int = true,
			color_uv = {x = x, y = y - h / HOLO_SIZE, w = x + w / HOLO_SIZE, h = y},
			layers = {{color = WHITE, alpha = alpha, texture = self.Holo, outline_width = -1}},
		}
		render2d.PopBlendMode()
	end

	-- the dots are under the glass, the far layer is weaker and slides further
	local function draw_dots(self, size, window, focus)
		local look_x, look_y = self:GetLook(window)
		local accent = self:GetColor("primary")
		local w, h = math.min(size.x, 320), math.min(size.y, 200)
		local lag_x, lag_y = self:GetLag(window)
		local near_x = (1 - look_x) * 5 * settings.depth + lag_x * 0.5
		local near_y = (1 + look_y) * 5 * settings.depth - lag_y * 0.5

		for i = settings.depth > 0 and 2 or 1, 1, -1 do
			local x, y = near_x * i, near_y * i
			render2d.DrawShape{
				x = size.x - w,
				y = 0,
				w = w,
				h = h,
				color = accent,
				alpha = i == 1 and 0.11 or 0.045,
				texture = window.Ornament == "dial" and self.Dial or self.DotFade,
				color_uv = {x = 1 - (w + x) / 320, y = 1 - (h + y) / 200, w = 1 - x / 320, h = 1 - y / 200},
				int = true,
			}
		end

		if focus < 0.01 or settings.glow == 0 then return end

		-- the rest of the near layer is only seen where the light is, it is black and added
		local tile = self.Dots:GetWidth()
		local right, top = 1 - near_x / tile, 1 - near_y / tile
		render2d.PushBlendPreset("additive")
		self:PushLight(9, 0)
		render2d.DrawShape{
			x = 1,
			y = 0,
			w = size.x - 2,
			h = size.y - 1,
			color = BLACK,
			alpha = focus * 0.5,
			texture = self.Dots,
			color_uv = {
				x = right - (size.x - 1) / tile,
				y = top - (size.y - 1) / tile,
				w = right - 1 / tile,
				h = top,
			},
			int = true,
		}
		self:PopLight()
		render2d.PopBlendMode()
	end

	function JRPGTheme:DrawWindowContent(size, content)
		local window = content.Window
		local bottom = get_bottom_cut(content)
		local top = get_header_height(window) == 0 and bottom or 0
		local cuts = {top, top, bottom, bottom}
		self:DrawPlate(
			0,
			0,
			size.x,
			size.y,
			cuts,
			{
				{
					color = WHITE,
					alpha = window.jrpg_solid or 1,
					texture = self.ModernFrameGradient,
				},
			}
		)

		if settings.decoration then
			local focus = get_focus(self, window)
			draw_dots(self, size, window, focus)
		end
	end

	local HANDOFF_TIME = 0.6

	-- when a window that was behind another one comes to the front two lights run around its border, from the top left
	-- corner to the opposite one
	local function draw_handoff(self, window, w, h, cuts)
		local front = self:GetWindowRank(window) == 0
		local now = system.GetUnscaledElapsedTime()

		if window.jrpg_front == false and front then window.jrpg_front_time = now end

		window.jrpg_front = front

		if not front or not window.jrpg_front_time then return end

		local time = (now - window.jrpg_front_time) / HANDOFF_TIME

		if time >= 1 or settings.motion == "off" or settings.glow == 0 then
			window.jrpg_front_time = nil
			return
		end

		local at = (1 - (1 - time) ^ 2) * (w + h)
		local reach = math.clamp((w + h) * 0.16, 50, 150)
		local layers = {
			{
				color = BLACK,
				alpha = math.min(1, (1 - time) * 3) * settings.glow,
				outline_width = -2,
			},
		}
		render2d.PushBlendPreset("additive")
		self:PushLight(5)

		for i = 1, 2 do
			if i == 1 then
				render2d.SetLightPosition(math.min(at, w), math.max(at - w, 0), reach)
			else
				render2d.SetLightPosition(math.max(at - h, 0), math.min(at, h), reach)
			end

			self:DrawPlate(0, 0, w, h, cuts, layers)
		end

		self:PopLight()
		render2d.PopBlendMode()
		self:ResetLight()
	end

	function JRPGTheme:DrawWindowContentPost(size, content)
		local window = content.Window
		local header = get_header_height(window)
		local bottom = get_bottom_cut(content)
		local top = header == 0 and bottom or WINDOW_CUT
		local w, h = size.x, size.y + header
		local focus = get_focus(self, window)
		local accent = self:GetColor("primary")
		local border = self:GetColor("border")

		if header > 0 then draw_title_line(self, w, focus) end

		render2d.PushMatrix()
		render2d.Translatef(0, -header)
		local cuts = {top, top, bottom, bottom}
		local height = get_height(self, window)

		-- the ones behind are further away
		if height < 1 and settings.depth > 0 then
			self:DrawPlate(0, 0, w, h, cuts, {{color = ink, alpha = 0.36 * (1 - height) * settings.depth}})
		end

		self:PushLight(0.7 + 1.3 * focus)
		self:DrawPlate(
			0,
			0,
			w,
			h,
			cuts,
			{{color = border:GetLerped(focus * 0.55, accent), outline_width = -1}}
		)
		self:PopLight()
		draw_coated_border(self, window, w, h, cuts, 0.08 + 0.15 * focus)

		if window then draw_handoff(self, window, w, h, cuts) end

		-- a closing window gets brighter the flatter it is
		if window and window.jrpg_closing then
			local flat = 1 - window.transform:GetDrawScaleOffset().y
			render2d.PushBlendPreset("additive")
			self:DrawPlate(
				0,
				0,
				w,
				h,
				cuts,
				{{color = accent:GetLerped(flat * 0.6, WHITE), alpha = flat ^ 4 * 0.9}}
			)
			render2d.PopBlendMode()
		end

		-- the light of the opening window goes down over it once
		if window then
			local opened = self:Fade(window, "scan", 1, 5, 0)

			if opened < 0.9 then
				self:PushGlow(accent, 0.9 - opened)
				render2d.DrawShape{x = 1, y = h * opened, w = w - 2, h = 2, texture = false, int = true}
				self:PopGlow()
			end
		end

		local length = math.floor(math.min(18, w * 0.1, h * 0.15))
		local mark = border:GetLerped(0.4 + 0.6 * focus, accent)
		local alpha = 0.35 + 0.65 * focus
		-- the gems float over the window
		local look_x, look_y = self:GetLook(window)
		local float = 3 * height * settings.depth

		for _, corner in ipairs{
			{0, 0, 1, 1, top},
			{w, 0, -1, 1, top},
			{w, h, -1, -1, bottom},
			{0, h, 1, -1, bottom},
		} do
			local cx, cy, dx, dy, cut = corner[1], corner[2], corner[3], corner[4], corner[5]
			self:DrawBracket(cx, cy, dx, dy, cut, length, mark, 1)

			if cut >= 8 then
				self:DrawCornerGem(
					cx - look_x * float,
					cy - look_y * float,
					dx,
					dy,
					cut,
					5,
					accent,
					alpha * self:GetPulse(3, 0.2, cx / math.max(w, 1) / 4)
				)
			end
		end

		render2d.PopMatrix()
	end
end

local function button_cuts(size)
	local cut = math.floor(math.min(size.y * 0.28, size.x * 0.28, 8))
	return {cut, 0, cut, 0}, cut
end

do
	local GLYPHS = "ABCDEFGHJKLNPRSTUVXYZ0123456789#/<>+="
	-- about as wide as what they stand for
	local SMALL_GLYPHS = "abcdeghknopqrsuvxyz"
	local STEPS = 30

	-- the same for the same numbers, so that a frame that is drawn twice looks the same
	local function noise(a, b)
		return math.sin(a * 12.9898 + b * 78.233) * 43758.5453 % 1
	end

	-- the characters of a text panel are random at first and fall in place from the left
	function JRPGTheme:Scramble(text_panel, seconds)
		if settings.motion == "off" then return end

		self.scrambles[text_panel] = {time = system.GetUnscaledElapsedTime(), seconds = seconds}
	end

	function JRPGTheme:GetDrawnLine(pnl, line)
		local scramble = self.scrambles[pnl]

		if not scramble then return line end

		local elapsed = system.GetUnscaledElapsedTime() - scramble.time

		if elapsed >= scramble.seconds or pnl.text:GetEditable() then
			self.scrambles[pnl] = nil
			return line
		end

		local step = math.floor(elapsed * STEPS)
		local characters = utf8.to_list(line)
		local done = math.floor(elapsed / scramble.seconds * (#characters + 1))

		for i = done + 1, #characters do
			if characters[i] ~= " " then
				local glyphs = characters[i]:find("%l") and SMALL_GLYPHS or GLYPHS
				local index = math.floor(noise(step, i) * #glyphs) + 1
				characters[i] = glyphs:sub(index, index)
			end
		end

		return table.concat(characters)
	end

	local GLITCH_TIME = 0.35

	local function scramble_texts(self, pnl)
		if pnl.text then self:Scramble(pnl, GLITCH_TIME * 0.8) end

		for _, child in ipairs(pnl:GetChildren()) do
			scramble_texts(self, child)
		end
	end

	function JRPGTheme:Glitch(pnl)
		self.glitches[pnl] = system.GetUnscaledElapsedTime()
		scramble_texts(self, pnl)
	end

	function JRPGTheme:OnRejected(pnl)
		self:Glitch(pnl)
	end

	-- a red flash with torn strips of red and cyan
	function JRPGTheme:DrawGlitch(size, pnl)
		local start = self.glitches[pnl]

		if not start then return end

		local time = (system.GetUnscaledElapsedTime() - start) / GLITCH_TIME

		if time >= 1 then
			self.glitches[pnl] = nil
			return
		end

		local w, h = size.x, size.y
		local negative = self:GetColor("negative")
		local left = settings.motion == "off" and 1 or 1 - time
		local cuts = pnl.ThemeName == "clickable" and button_cuts(size) or 0
		self:DrawPlate(
			0,
			0,
			w,
			h,
			cuts,
			{
				{color = negative, alpha = 0.25 * left},
				{color = negative, alpha = left, outline_width = -1},
			}
		)
		render2d.SetTexture(nil)

		if settings.motion ~= "full" then return end

		local step = math.floor(time * GLITCH_TIME * STEPS)
		local cyan = self:GetColor("primary")
		render2d.PushBlendPreset("additive")

		-- a small one is still readable
		for i = 1, math.clamp(math.floor(w / 40), 2, 5) do
			local strip = math.floor(1 + noise(step, i) * math.min(h * 0.2, 5))
			local length = w * (0.15 + 0.5 * noise(step, i + 10))
			local x = math.floor((w - length) * noise(step, i + 20))
			local y = math.floor((h - strip) * noise(step, i + 30))
			set_color(i % 2 == 0 and cyan or negative, 0.55 * left)
			render2d.DrawRect(x, y, math.floor(length), strip)
		end

		render2d.PopBlendMode()
	end
end

do
	local CHANGE_TIME = 0.9

	-- a field whose value changed since it was last drawn is gold for a moment, whoever changed it. a value that never
	-- rests is only lit the first time, and one that changed while it was not on the screen is not
	function JRPGTheme:DrawChange(size, pnl)
		local now = system.GetUnscaledElapsedTime()
		local value = pnl:GetValue()
		local change = self.changes[pnl]

		if not change then
			self.changes[pnl] = {value = value, drawn = now, changed = -math.huge, lit = -math.huge}
			return
		end

		local seen = now - change.drawn < 0.5
		change.drawn = now

		if value ~= change.value then
			if seen and (now - change.changed > CHANGE_TIME or pnl:IsDragging()) then
				change.lit = now
			end

			change.value = value
			change.changed = now
		end

		local left = 1 - (now - change.lit) / CHANGE_TIME

		if left <= 0 or settings.motion == "off" or pnl:IsEditing() then return end

		local gold = self:GetColor("gold")
		render2d.DrawShape{
			x = 0,
			y = 0,
			w = size.x,
			h = size.y,
			color = gold,
			alpha = 0.3 * left * left,
			texture = self.ButtonFadeOut,
			int = true,
		}
		-- the line under it shrinks away
		render2d.SetTexture(nil)
		set_color(gold, math.min(left * 2, 1))
		render2d.DrawRect(0, size.y - 1, math.floor(size.x * left * left), 1)
	end
end

function JRPGTheme:Draw(pnl)
	local name = pnl.ThemeName or pnl.Name

	if name == "window" then
		return self:DrawWindow(pnl)
	elseif name == "window_content" then
		return self:DrawWindowContent(pnl.transform:GetTotalSize(), pnl)
	elseif name == "text_edit" then
		return self:DrawTextEdit(pnl.transform:GetTotalSize(), pnl)
	elseif name == "snap_preview" then
		return self:DrawSnapPreview(pnl.transform:GetSize())
	elseif name == "property_label_row" or name == "property_editor_row" then
		return self:DrawPropertyRow(
			pnl.transform:GetSize(),
			{
				selected = pnl:GetState("selected"),
				alternate = pnl:GetState("alternate"),
				hovered = pnl:GetState("hovered"),
				panel = pnl,
			}
		)
	elseif name == "property_editor" then
		return self:DrawPropertyBackground(pnl.transform:GetTotalSize(), pnl)
	elseif name == "menu_bar" then
		return
	elseif name == "clickable" and pnl:GetState("theme_role") == "collapsible_header" then
		return self:DrawCollapsibleHeader(pnl.transform:GetTotalSize(), pnl:GetState(), pnl)
	end

	self.BaseClass.Draw(self, pnl)

	if pnl:GetState("theme_role") == "property_value" then
		self:DrawChange(pnl.transform:GetTotalSize(), pnl)
	end

	self:DrawGlitch(pnl.transform:GetTotalSize(), pnl)
end

function JRPGTheme:DrawPost(pnl)
	local name = pnl.ThemeName or pnl.Name

	if name == "window_content" then
		return self:DrawWindowContentPost(pnl.transform:GetTotalSize(), pnl)
	elseif name == "clickable" then
		return
	elseif name == "text_edit" then
		return self:DrawTextEditPost(pnl.transform:GetTotalSize(), pnl)
	end

	return self.BaseClass.DrawPost(self, pnl)
end

function JRPGTheme:DrawTextEdit(size, pnl)
	local color = self:ResolveColor(pnl:GetState("panel_color") or "surface")
	local cut = limit_cut(pnl, 6)
	self:DrawPlate(0, 0, size.x, size.y, {0, 0, cut, 0}, {{color = color}})
end

function JRPGTheme:DrawTextEditPost(size, pnl)
	if not pnl:GetState("editable") then return end

	local w, h = size.x, size.y
	local cut = limit_cut(pnl, 6)
	local cuts = {0, 0, cut, 0}
	local text = pnl:GetTextPanel()
	local focus = self:Fade(pnl, "focus", objects.GetFocusedObject() == text and 1 or 0, 14)
	local accent = self:GetColor("primary")
	local border = self:GetColor("border")
	self:PushLight(1.2)
	self:DrawPlate(
		0,
		0,
		w,
		h,
		cuts,
		{{color = border:GetLerped(focus * 0.7, accent), outline_width = -1}}
	)
	self:PopLight()

	if focus > 0.01 then
		self:DrawPlateGlow(0, 0, w, h, cuts, accent, 0.12 * focus, 6)
		-- the line under the text opens from the middle
		local half = (w - cut) / 2 * focus
		set_color(accent, focus)
		render2d.SetTexture(nil)
		render2d.DrawRect((w - cut) / 2 - half, h - 2, half * 2, 2)
	end
end

function JRPGTheme:DrawSnapPreview(size)
	local accent = self:GetColor("primary")
	local cuts = {14, 14, 14, 14}
	local pulse = self:GetPulse(1.4, 0.3)
	self:DrawPlateGlow(0, 0, size.x, size.y, cuts, accent, 0.2 * pulse, 14)
	self:DrawPlate(
		0,
		0,
		size.x,
		size.y,
		cuts,
		{
			{color = accent, alpha = 0.14},
			{color = accent, alpha = 0.9, outline_width = -2},
		}
	)
	self:DrawSheen(0, 0, size.x, size.y, cuts, accent, 0.25, self:GetCycle(1.4) or 0, size.x * 0.4)

	for _, corner in ipairs{{0, 0, 1, 1}, {size.x, 0, -1, 1}, {size.x, size.y, -1, -1}, {0, size.y, 1, -1}} do
		self:DrawBracket(corner[1], corner[2], corner[3], corner[4], 14, 24, WHITE, 0.8)
	end
end

function JRPGTheme:DrawSidePanel(size, side)
	self.BaseClass.DrawSidePanel(self, size, side)
	local x = side == "right" and size.x - 2 or 0
	set_color(self:GetColor("primary"), 0.8)
	render2d.SetTexture(nil)
	render2d.DrawRect(x, 0, 2, size.y)
	self:PushGlow(self:GetColor("primary"), 0.5)
	self:DrawGlowLine(x + 1, 0, x + 1, size.y, 30)
	self:PopGlow()
end

function JRPGTheme:DrawMenuContainer(size, pnl)
	local w, h = size.x, size.y
	local cut = math.min(8, h / 3)
	local cuts = {0, cut, 0, 0}
	local accent = self:GetColor("primary")
	local glass, solid = self:PrepareGlass(w, h)
	self:DrawPlateShadow(0, 0, w, h, cuts, 0.6, pnl)
	self:DrawPlateGlow(0, 0, w, h, cuts, accent, 0.14, 8)

	if glass then self:DrawGlass(w, h, cuts) end

	self:DrawPlate(
		0,
		0,
		w,
		h,
		cuts,
		{
			{color = Color.FromHex("#081020"), alpha = 0.97 * solid},
			{color = accent, alpha = 0.10, texture = self.FadeDown},
			{color = self:GetColor("border"), outline_width = -1},
		}
	)
	render2d.SetTexture(nil)
	set_color(accent, 1)
	render2d.DrawRect(0, 0, math.floor(math.min(w * 0.5, 60)), 2)
end

local CELL_ALPHA = 0.3
local EMPTY_ROWS = 16

-- a dark sheet under the rows. what is left of a scrolled area under a short editor is covered too
function JRPGTheme:DrawPropertyBackground(size, pnl)
	local h = size.y
	local parent = pnl:GetParent()

	if parent:IsValid() and parent.visual and parent.visual:GetClipping() then
		h = math.max(h, parent.transform:GetHeight() - pnl.transform:GetPosition().y)
	end

	render2d.DrawShape{
		x = 0,
		y = 0,
		w = size.x,
		h = h,
		color = ink,
		alpha = 0.72,
		texture = false,
		int = true,
	}
	-- the rows draw their own cells, under the last one the sheet goes on with empty rows that fade out
	local row_height = pnl._row_height
	local rest = h - size.y

	if not settings.decoration or not row_height or rest < 2 then return end

	local count = math.min(math.floor(rest / row_height), EMPTY_ROWS)
	local border = self:GetColor("border")
	render2d.SetTexture(nil)

	for i = 1, count do
		set_color(border, CELL_ALPHA * (1 - i / (count + 1)))
		render2d.DrawRect(0, size.y + i * row_height - 1, size.x, 1)
	end

	render2d.DrawShape{
		x = math.floor(pnl:GetKeyWidth()),
		y = size.y,
		w = 1,
		h = math.min(rest, count * row_height),
		color = border,
		alpha = 0.45,
		texture = self.FadeDown,
		int = true,
	}
end

function JRPGTheme:DrawPropertyCells(size, row, values)
	if not settings.decoration then return end

	local border = self:GetColor("border")
	render2d.SetTexture(nil)
	set_color(border, CELL_ALPHA)
	render2d.DrawRect(0, size.y - 1, size.x, 1)

	if not values or not values:IsValid() then return end

	-- a line before every value but the first, that one starts at the divider
	local offset = values == row and 0 or values.transform:GetPosition().x
	local first = true

	for _, field in ipairs(values:GetChildren()) do
		if field:GetState("theme_role") == "property_value" then
			if not first then
				render2d.DrawRect(math.floor(offset + field.transform:GetPosition().x), 0, 1, size.y - 1)
			end

			first = false
		end
	end
end

function JRPGTheme:DrawPropertyRow(size, opts)
	local accent = self:GetColor("primary")
	local row = opts.panel

	if row then
		self:DrawPropertyCells(size, row, row.Name == "property_editor_row" and row.Info.editor_panel or nil)
	end

	if opts.selected then return self:DrawSelectionFill(size, "primary") end

	if opts.hovered then
		render2d.DrawShape{
			x = 0,
			y = 0,
			w = size.x,
			h = size.y,
			color = accent,
			alpha = 0.12,
			texture = self.MenuRowFade,
			int = true,
		}
	elseif opts.alternate then
		render2d.DrawShape{
			x = 0,
			y = 0,
			w = size.x,
			h = size.y,
			color = WHITE,
			alpha = 0.025,
			texture = false,
			int = true,
		}
	end
end

function JRPGTheme:DrawValueField(size, opts)
	local accent = self:GetColor("primary")

	if opts.state == "editing" then
		self:DrawPlate(
			0,
			0,
			size.x,
			size.y,
			{0, 0, 5, 0},
			{{color = ink, alpha = 0.8}, {color = accent, alpha = 0.8, outline_width = -1}}
		)
	elseif opts.state == "hovered" then
		self:DrawPlate(
			0,
			0,
			size.x,
			size.y,
			{0, 0, 5, 0},
			{
				{color = accent, alpha = 0.10},
				{color = accent, alpha = 0.35, outline_width = -1},
			}
		)
	elseif opts.fill ~= nil then
		self.BaseClass.DrawValueField(self, size, opts)
	end
end

function JRPGTheme:DrawSelectionFill(size, color, alpha)
	local resolved = self:ResolveColor(color, color or "primary")

	if resolved.a < 0.5 then return self:DrawPanelFill(size, resolved, alpha, 0) end

	local accent = self:GetColor("primary")
	render2d.DrawShape{
		x = 0,
		y = 0,
		w = size.x,
		h = size.y,
		int = true,
		layers = {
			{color = accent, alpha = 0.12, texture = false},
			{color = accent, alpha = 0.26, texture = self.ButtonFadeOut},
			{color = accent, alpha = 0.6, h = 1, texture = self.ButtonFadeOut},
			{
				color = accent,
				alpha = 0.6,
				y = size.y - 1,
				h = 1,
				texture = self.ButtonFadeOut,
			},
			{color = accent, w = 2, texture = false},
		},
	}
end

function JRPGTheme:DrawTreeGuideLines(size, meta, opts)
	opts = opts or {}
	local toggle_size = opts.toggle_size or 0
	local guide_step = opts.guide_step or 0
	local center_x = meta.level * guide_step + math.floor(toggle_size / 2)
	local center_y = math.floor(size.y / 2)
	local line_start_x = opts.line_start_x or center_x
	local accent = self:GetColor("primary")
	local T = self:GetSize("line")

	for level = 1, #(meta.continuations or {}) do
		if meta.continuations[level] then
			local x = (level - 1) * guide_step + math.floor(toggle_size / 2)
			render2d.DrawShape{
				x = x,
				y = 0,
				w = T,
				h = size.y,
				color = accent,
				alpha = 0.28,
				texture = false,
				sdf_softness = 0,
			}
		end
	end

	-- joined: a row at the left edge under a header root has a line up to it
	if meta.level > 0 or meta.joined then
		render2d.DrawShape{
			x = center_x,
			y = 0,
			w = T,
			h = center_y + T,
			color = accent,
			alpha = 0.28,
			texture = false,
			sdf_softness = 0,
		}
	end

	if not meta.is_last then
		render2d.DrawShape{
			x = center_x,
			y = center_y,
			w = T,
			h = size.y - center_y,
			color = accent,
			alpha = 0.28,
			texture = false,
			sdf_softness = 0,
		}
	end

	render2d.DrawShape{
		x = line_start_x,
		y = center_y,
		w = math.max(T, size.x - line_start_x),
		h = T,
		color = accent,
		alpha = 0.28,
		texture = false,
		sdf_softness = 0,
	}
	return center_x, center_y
end

function JRPGTheme:DrawTreeToggle(size, meta, opts)
	opts = opts or {}
	local box_size = opts.box_size or 0
	local toggle_size = opts.toggle_size or box_size
	local center_x, center_y = self:DrawTreeGuideLines(
		size,
		meta,
		{
			line_color = opts.line_color,
			alpha = opts.alpha,
			toggle_size = toggle_size,
			guide_step = opts.guide_step or 0,
			line_start_x = opts.line_start_x,
		}
	)
	local accent = self:GetColor("primary")
	-- an odd size, so the sign and the guide lines share their middle pixel
	local line = self:GetSize("line")
	local cut = self:GetSize("XXXS")
	local half = math.floor(box_size / 2)
	local side = half * 2 + line
	local x, y = center_x - half, center_y - half
	-- the outline is only there for the toggle the pointer is on
	local lit = self:Fade(opts.panel, "lit", opts.hovered and 1 or 0, 14)
	self:DrawPlate(
		x,
		y,
		side,
		side,
		{0, cut, 0, cut},
		{
			{color = ink, alpha = 1},
			{color = accent, alpha = opts.expanded and 0.14 or 0.3},
			{color = accent, alpha = lit, outline_width = -1},
		}
	)
	-- a plus is closed, a minus is open
	local arm = half - self:GetSize("XXXS")
	render2d.SetTexture(nil)
	set_color(accent:GetLerped(0.75, WHITE), 1)
	render2d.DrawRect(center_x - arm, center_y, arm * 2 + line, line)

	if not opts.expanded then
		render2d.DrawRect(center_x, center_y - arm, line, arm * 2 + line)
	end
end

function JRPGTheme:DrawMenuButton(size, state, pnl)
	local anim = state.anim or {glow_alpha = 0}
	local w, h = size.x, size.y
	local accent = self:GetColor(state.button_color or "primary")
	local alpha = state.disabled and 0.4 or 1
	local lit = self:Fade(
		pnl,
		"lit",
		not state.disabled and
			(
				state.selected or
				state.pressed or
				state.active
			)
			and
			1 or
			0,
		18
	)
	local glow = math.max(state.disabled and 0 or anim.glow_alpha, lit)

	if glow <= 0.01 then return end

	-- the light comes in from the left side and leaves the same way
	local reach = math.floor(w * (0.35 + 0.65 * glow))
	render2d.DrawShape{
		x = 0,
		y = 0,
		w = reach,
		h = h,
		color = accent,
		alpha = (0.30 + 0.28 * lit) * glow * alpha,
		texture = self.MenuRowFade,
		int = true,
	}

	for _, y in ipairs{0, h - 1} do
		render2d.DrawShape{
			x = 0,
			y = y,
			w = reach,
			h = 1,
			color = accent:GetLerped(0.4, WHITE),
			alpha = (0.35 + 0.45 * lit) * glow * alpha,
			texture = self.MenuRowFade,
			int = true,
		}
	end

	local bar = math.floor(h * glow + 0.5)
	render2d.SetTexture(nil)
	set_color(accent:GetLerped(0.3 * lit, WHITE), alpha)
	render2d.DrawRect(0, math.floor((h - bar) / 2), 3, bar)
	self:PushGlow(accent, (0.5 + 0.5 * lit) * glow * alpha)
	self:DrawGlowLine(1, 0, 1, h, 16 + 12 * lit)
	self:PopGlow()
	self:DrawPressFlash(size, state, pnl, {0, 0, 0, 0}, accent)
end

-- a press lights the whole button up and fades after the release, not so much that the text is lost in it
function JRPGTheme:DrawPressFlash(size, state, pnl, cuts, accent)
	local pressed = state.pressed and not state.disabled
	local flash = self:Fade(pnl, "flash", pressed and 1 or 0, pressed and 60 or 7)

	if flash <= 0.01 then return end

	render2d.PushBlendPreset("additive")
	self:DrawPlate(
		0,
		0,
		size.x,
		size.y,
		cuts,
		{{color = accent:GetLerped(0.4, WHITE), alpha = 0.18 * flash}}
	)
	render2d.PopBlendMode()
end

-- once for every time the mouse enters
function JRPGTheme:DrawHoverSheen(size, state, pnl, cuts)
	if state.disabled or not state.hovered then
		if pnl then
			self:Fade(pnl, "sheen", 0, 1000)
			self.fades[pnl].sheen = nil
		end

		return
	end

	if settings.motion == "off" then return end

	self:DrawSheen(0, 0, size.x, size.y, cuts, WHITE, 0.4, self:Fade(pnl, "sheen", 1, 7, 0))
end

function JRPGTheme:DrawFilledButton(size, state, pnl)
	local anim = state.anim or {glow_alpha = 0, press_scale = 0}
	local w, h = size.x, size.y
	local accent = self:GetColor(state.button_color or "primary")
	local alpha = state.disabled and 0.35 or 1
	local cuts, cut = button_cuts(size)
	local glow = state.disabled and 0 or anim.glow_alpha
	local active = self:Fade(pnl, "active", state.active and not state.disabled and 1 or 0, 14)
	local lit = math.max(glow, active * 0.75)
	self:PushLight(0.8 * alpha, 3)
	self:DrawPlate(
		0,
		0,
		w,
		h,
		cuts,
		{
			{color = accent:GetLerped(0.82 - 0.3 * lit, ink), alpha = alpha},
			{color = accent, alpha = (0.16 + 0.34 * lit) * alpha, texture = self.FadeDown},
			{
				color = accent:GetLerped(0.5 * lit, WHITE),
				alpha = (0.45 + 0.55 * lit) * alpha,
				outline_width = -1,
			},
		}
	)
	self:PopLight()

	if cut >= 3 then
		-- a bright edge along the cut corners
		local mark = accent:GetLerped(0.25 + 0.5 * lit, WHITE)
		local length = math.floor(math.min(w * 0.12, 8) + math.min(w * 0.2, 16) * lit)
		render2d.SetTexture(nil)
		set_color(mark, (0.7 + 0.3 * lit) * alpha)
		render2d.DrawRect(cut, 0, length, 2)
		render2d.DrawRect(w - cut - length, h - 2, length, 2)
	end

	self:DrawHoverSheen(size, state, pnl, cuts)
	self:DrawPressFlash(size, state, pnl, cuts, accent)
end

function JRPGTheme:DrawOutlineButton(size, state, pnl)
	local anim = state.anim or {glow_alpha = 0}
	local w, h = size.x, size.y
	local accent = self:GetColor(state.button_color or "primary")
	local alpha = state.disabled and 0.35 or 1
	local cuts, cut = button_cuts(size)
	local glow = state.disabled and 0 or anim.glow_alpha
	local active = self:Fade(pnl, "active", state.active and not state.disabled and 1 or 0, 14)
	local lit = math.max(glow, active)
	self:PushLight(0.8 * alpha, 3)
	self:DrawPlate(
		0,
		0,
		w,
		h,
		cuts,
		{
			{color = ink, alpha = 0.55 * alpha},
			{color = accent, alpha = (0.16 * lit + 0.14 * active) * alpha},
			{
				color = self:GetColor("border"):GetLerped(state.button_color and 0.6 or 0.25 + 0.75 * lit, accent),
				alpha = alpha,
				outline_width = -1,
			},
		}
	)
	self:PopLight()

	if lit > 0.01 and cut >= 3 then
		local length = math.floor(math.min(w * 0.3, 18) * lit)
		render2d.SetTexture(nil)
		set_color(accent:GetLerped(0.5, WHITE), lit)
		render2d.DrawRect(cut, 0, length, 2)
		render2d.DrawRect(w - cut - length, h - 2, length, 2)
	end

	self:DrawPressFlash(size, state, pnl, cuts, accent)
end

function JRPGTheme:DrawTextButton(size, state, pnl)
	local anim = state.anim or {glow_alpha = 0}
	local w, h = size.x, size.y
	local accent = self:GetColor(state.button_color or "primary")
	local alpha = state.disabled and 0.35 or 1
	local cuts = button_cuts(size)
	local glow = state.disabled and 0 or anim.glow_alpha
	local active = self:Fade(pnl, "active", state.active and not state.disabled and 1 or 0, 14)
	local lit = math.max(glow, active)
	-- a square one holds an icon, that says what it is without a plate behind it
	local rest = w > h * 1.3 and (state.button_color and 0.16 or 0.07) or 0

	if rest + lit > 0.01 then
		self:DrawPlate(
			0,
			0,
			w,
			h,
			cuts,
			{
				{color = accent, alpha = (rest + 0.14 * glow + 0.18 * active) * alpha},
				{color = accent, alpha = 0.6 * lit * alpha, outline_width = -1},
			}
		)
	end

	if active > 0.01 then
		local width = math.floor(w * 0.5 * active)
		render2d.SetTexture(nil)
		set_color(accent, active)
		render2d.DrawRect(math.floor((w - width) / 2), h - 2, width, 2)
	end

	self:DrawPressFlash(size, state, pnl, cuts, accent)
end

function JRPGTheme:DrawButton(size, state, pnl)
	-- what can't be taken back is felt when it is clicked
	if pnl and state.button_color == "negative" then
		if pnl.jrpg_pressed and not state.pressed and state.hovered and not state.disabled then
			self:Glitch(pnl)
		end

		pnl.jrpg_pressed = state.pressed
	end

	if state.mode == "menu" then
		return self:DrawMenuButton(size, state, pnl)
	elseif state.mode == "tab" then
		return self:DrawTabButton(size, state, pnl)
	elseif state.mode == "outline" then
		return self:DrawOutlineButton(size, state, pnl)
	elseif state.mode == "text" then
		return self:DrawTextButton(size, state, pnl)
	end

	return self:DrawFilledButton(size, state, pnl)
end

function JRPGTheme:DrawCollapsibleHeader(size, state, pnl)
	local anim = state.anim or {glow_alpha = 0}
	local w, h = size.x, size.y
	local accent = self:GetColor(state.button_color or "primary")
	local glow = anim.glow_alpha
	local collapsible = pnl.Collapsible
	-- the header of a list inside of another one is only a tint
	local strength = state.mode == "filled" and 0.4 or 0.26

	if collapsible.Tree then strength = 0.10 end

	render2d.DrawShape{
		x = 0,
		y = 0,
		w = w,
		h = h,
		texture = false,
		int = true,
		layers = {
			{color = ink, alpha = 0.35},
			{color = accent, alpha = strength + 0.16 * glow, texture = self.ButtonFadeOut},
			{
				color = accent,
				alpha = strength * 2 + (1 - strength * 2) * glow,
				y = h - 1,
				h = 1,
				texture = self.ButtonFadeOut,
			},
			{
				color = accent,
				alpha = collapsible.Tree and glow or 1,
				w = 2 + math.floor(2 * glow + 0.5),
			},
		},
	}

	if
		settings.decoration and
		w > 160 and
		not collapsible.Tree and
		not collapsible.Badge and
		not collapsible.HeaderButtons
	then
		-- slanted marks at the end of the header
		for i = 0, 2 do
			render2d.DrawShape{
				x = w - 14 - i * 6,
				y = math.floor(h * 0.35),
				w = 2,
				h = math.ceil(h * 0.3),
				skew_x = -0.5,
				color = accent,
				alpha = (0.45 - i * 0.12) * (0.6 + 0.4 * glow),
				texture = false,
			}
		end
	end

	self:DrawPressFlash(size, state, pnl, {0, 0, 0, 0}, accent)
end

function JRPGTheme:DrawTabButton(size, state, pnl)
	local anim = state.anim or {glow_alpha = 0}
	local w, h = size.x, size.y
	local accent = self:GetColor(state.button_color or "primary")
	local alpha = state.disabled and 0.4 or 1
	local glow = state.disabled and 0 or anim.glow_alpha
	local active = self:Fade(pnl, "active", state.active and 1 or 0, 12)
	local lit = math.max(glow * 0.45, active)

	if lit <= 0.01 then return end

	local cut = math.floor(math.min(h * 0.35, 9))
	local cuts = {0, cut, 0, 0}
	self:DrawPlate(
		0,
		0,
		w,
		h,
		cuts,
		{
			{color = accent, alpha = 0.10 * lit * alpha},
			{color = accent, alpha = 0.28 * lit * alpha, texture = self.FadeUp},
		}
	)

	if active > 0.01 then
		self:DrawPlate(
			0,
			0,
			w,
			h,
			cuts,
			{{color = accent, alpha = 0.55 * active * alpha, outline_width = -1}}
		)
	end

	-- the line under the name opens from the middle
	local width = math.floor(w * lit)
	render2d.SetTexture(nil)
	set_color(accent, alpha)
	render2d.DrawRect(math.floor((w - width) / 2), h - 2, width, 2)
	self:PushGlow(accent, 0.8 * lit * alpha)
	self:DrawGlowLine(0, h - 1, w, h - 1, 14)
	self:PopGlow()

	if active > 0.01 then
		render2d.SetTexture(nil)
		set_color(self:GetColor("gold"), active * alpha)
		self:DrawDiamond(w / 2, h - 1, 3 * active)
	end
end

function JRPGTheme:DrawTabBar(size)
	render2d.DrawShape{
		x = 0,
		y = size.y - 1,
		w = size.x,
		h = 1,
		color = self:GetColor("border"),
		alpha = 0.9,
		texture = false,
		int = true,
	}
end

function JRPGTheme:DrawScrollbarPart(pnl, name, color, is_track)
	local size = pnl.transform:GetTotalSize()
	local vertical = name:sub(-1) == "y"
	local full = vertical and size.x or size.y
	local collapsed = math.min(full, self:GetScrollbarCollapsedWidth())
	local expand = pnl.Expand or 1
	local thickness = collapsed + (full - collapsed) * expand
	local resolved = self:ResolveColor(color)
	local x, y, w, h = full - thickness, 0, thickness, size.y

	if not vertical then x, y, w, h = 0, full - thickness, size.x, thickness end

	if is_track then
		if expand <= 0 then return end

		render2d.DrawShape{x = x, y = y, w = w, h = h, color = resolved, alpha = expand, texture = false}
		return
	end

	local cut = math.min(thickness * 0.5, 4)
	local alpha = 1 + 0.6 * expand
	render2d.DrawShape{
		x = x,
		y = y,
		w = w,
		h = h,
		shape = "chamfered",
		border_radius = {cut, 0, cut, 0},
		texture = false,
		layers = {
			{color = resolved, alpha = alpha},
			{color = resolved, alpha = expand, outline_width = -1},
		},
	}

	-- three grip lines in the middle of a wide one
	if expand > 0.5 and settings.decoration then
		render2d.SetTexture(nil)
		render2d.SetColor(1, 1, 1, 0.7 * (expand - 0.5) * 2)

		for i = -1, 1 do
			if vertical and h > 20 then
				render2d.DrawRect(x + 2, math.floor(h / 2) + i * 3, w - 4, 1)
			elseif not vertical and w > 20 then
				render2d.DrawRect(math.floor(w / 2) + i * 3, y + 2, 1, h - 4)
			end
		end
	end
end

function JRPGTheme:DrawScrollbarButton(size, direction, pressed, hovered)
	local color = self:GetColor("primary")
	local cut = math.min(size.x, size.y) * 0.25
	self:DrawPlate(
		0,
		0,
		size.x,
		size.y,
		{cut, 0, cut, 0},
		{
			{color = color, alpha = pressed and 0.6 or hovered and 0.4 or 0.15},
			{color = color, alpha = hovered and 1 or 0.5, outline_width = -1},
		}
	)
	self:DrawArrow(0, 0, size.x, size.y, direction, self:GetColor("text"))
end

function JRPGTheme:DrawColorSurfaceFrame(size)
	render2d.SetTexture(nil)
	render2d.DrawShape{
		x = 0,
		y = 0,
		w = size.x,
		h = size.y,
		color = self:GetColor("border"),
		texture = false,
		layers = {
			{outline_width = -1},
		},
	}
	render2d.PushBlendPreset("additive")
	render2d.DrawShape{
		x = 1,
		y = 1,
		w = size.x - 2,
		h = size.y - 2,
		color = self:GetColor("primary"),
		alpha = 0.25,
		texture = false,
		layers = {
			{outline_width = -1},
		},
	}
	render2d.PopBlendMode()
end

function JRPGTheme:DrawColorSurfaceCursor2D(x, y, marker_color)
	render2d.SetTexture(nil)
	render2d.PushBlendPreset("additive")
	set_color(self:GetColor("primary"), 0.5)
	self:DrawDiamond(x, y, 22)
	render2d.PopBlendMode()
	set_color(self:GetColor("gold"), 1)
	self:DrawDiamond2(x, y, 16)
	render2d.SetColor(1, 1, 1, 1)
	self:DrawDiamond(x, y, 4)
end

function JRPGTheme:DrawColorSurfaceCursorBar(width, y)
	render2d.SetTexture(nil)
	render2d.PushBlendPreset("additive")
	set_color(self:GetColor("primary"), 0.6)
	render2d.DrawRect(0, y - 1, width, 3)
	render2d.PopBlendMode()
	set_color(self:GetColor("gold"), 1)
	self:DrawDiamond(2, y, 8)
	self:DrawDiamond(width - 2, y, 8)
	render2d.SetColor(1, 1, 1, 0.9)
	render2d.DrawRect(3, y, width - 6, 1)
end

do
	local function get_fraction(value, min, max)
		if max > min then value = (value - min) / (max - min) end

		return math.clamp(value, 0, 1)
	end

	local function draw_knob(self, anim, accent, cx, cy)
		local size = 8 * anim.knob_scale

		if anim.glow_alpha > 0.01 then
			self:PushGlow(accent, anim.glow_alpha * 0.8)
			self:DrawGlow(cx, cy, size * 4.5)
			self:PopGlow()
			set_color(accent, anim.glow_alpha)
			local ring = size + 5 * anim.glow_alpha
			render2d.DrawShape{
				x = cx - ring / 2,
				y = cy - ring / 2,
				w = ring,
				h = ring,
				angle = math.rad(45),
				texture = false,
				layers = {{outline_width = -1}},
			}
		end

		render2d.SetTexture(nil)
		set_color(ink, 1)
		self:DrawDiamond(cx, cy, size + 2)
		set_color(self:GetColor("gold"), 1)
		self:DrawDiamond(cx, cy, size)
		render2d.SetColor(1, 1, 1, 0.95)
		self:DrawDiamond(cx, cy, size * 0.4)
	end

	-- a thin groove that is brighter the closer it is to the knob
	local function draw_groove(self, x, y, w, h, fill_w, fill_h, fade, glow)
		local accent = self:GetColor("primary")
		render2d.DrawShape{
			x = x,
			y = y,
			w = w,
			h = h,
			texture = false,
			int = true,
			layers = {
				{color = ink, alpha = 0.85},
				{color = self:GetColor("border"), alpha = 0.8, outline_width = 1},
			},
		}

		if settings.decoration then
			render2d.SetTexture(nil)
			set_color(self:GetColor("border"), 0.9)

			for i = 0, 10 do
				local long = i % 5 == 0 and 3 or 2

				if w > h then
					render2d.DrawRect(math.floor(x + (w - 1) * i / 10), y + h + 2, 1, long)
				else
					render2d.DrawRect(x + w + 2, math.floor(y + (h - 1) * i / 10), long, 1)
				end
			end
		end

		if fill_w > 0.5 and fill_h > 0.5 then
			render2d.DrawShape{
				x = x,
				y = y,
				w = fill_w,
				h = fill_h,
				color = accent,
				texture = fade,
				int = true,
			}
			local outset = 3
			render2d.DrawShape{
				x = w > h and x or x - outset,
				y = w > h and y - outset or y,
				w = w > h and fill_w or fill_w + outset * 2,
				h = w > h and fill_h + outset * 2 or fill_h,
				color = accent,
				alpha = (0.18 + glow * 0.25) * settings.glow,
				texture = fade,
				blend = "additive",
				int = true,
			}
		end
	end

	-- a value that jumps leaves a streak that catches up with it
	local function draw_trail(self, pnl, x, y, w, h, fill)
		local trail = self:Fade(pnl, "trail", fill, 6)
		local from, to = math.min(trail, fill), math.max(trail, fill)

		if to - from < 1 then return end

		local color = self:GetColor("gold")
		local vertical = h > w
		render2d.DrawShape{
			x = vertical and x or x + from,
			y = vertical and y + from or y,
			w = vertical and w or to - from,
			h = vertical and to - from or h,
			color = color,
			alpha = 0.9,
			texture = false,
			int = true,
		}
	end

	function JRPGTheme:DrawSlider(size, state, pnl)
		local anim = state.anim or {glow_alpha = 0, knob_scale = 1}
		-- the slider maps the mouse with the same size
		local knob = self:GetSize("M")
		local accent = self:GetColor("primary")
		local mode = state.mode or "horizontal"
		local thickness = self:GetSize("XXS")

		if mode == "horizontal" then
			local length = size.x - knob
			local fill = get_fraction(state.value or 0, state.min or 0, state.max or 1) * length
			local y = math.floor((size.y - thickness) / 2)
			draw_groove(
				self,
				knob / 2,
				y,
				length,
				thickness,
				fill,
				thickness,
				self.ChargeH,
				anim.glow_alpha
			)
			draw_trail(self, pnl, knob / 2, y, length, thickness, fill)
			draw_knob(self, anim, accent, knob / 2 + fill, size.y / 2)
		elseif mode == "vertical" then
			local length = size.y - knob
			local fill = get_fraction(state.value or 0, state.min or 0, state.max or 1) * length
			local x = math.floor((size.x - thickness) / 2)
			draw_groove(
				self,
				x,
				knob / 2,
				thickness,
				length,
				thickness,
				fill,
				self.ChargeV,
				anim.glow_alpha
			)
			draw_trail(self, pnl, x, knob / 2, thickness, length, fill)
			draw_knob(self, anim, accent, size.x / 2, knob / 2 + fill)
		elseif mode == "2d" then
			local px = (state.value.x or 0) * size.x
			local py = (state.value.y or 0) * size.y
			self:DrawPlate(
				0,
				0,
				size.x,
				size.y,
				{8, 0, 8, 0},
				{
					{color = ink, alpha = 0.7},
					{color = self:GetColor("border"), outline_width = -1},
				}
			)
			set_color(accent, 0.16)
			render2d.SetTexture(nil)

			for i = 1, 3 do
				render2d.DrawRect(math.floor(size.x * i / 4), 1, 1, size.y - 2)
				render2d.DrawRect(1, math.floor(size.y * i / 4), size.x - 2, 1)
			end

			set_color(accent, 0.7)
			render2d.DrawRect(0, math.floor(py), size.x, 1)
			render2d.DrawRect(math.floor(px), 0, 1, size.y)
			draw_knob(self, anim, accent, px, py)
		end
	end
end

-- a ring that leaves the box when it is set
function JRPGTheme:DrawCheckBurst(cx, cy, size, state, pnl, color, radius)
	local progress = self:Fade(pnl, "burst", state.value and 1 or 0, state.value and 9 or 1000)

	if progress <= 0 or progress >= 0.98 then return end

	self:PushGlow(color, 1 - progress)
	local ring = size * (1 + progress * 1.6)
	render2d.DrawShape{
		x = cx - ring / 2,
		y = cy - ring / 2,
		w = ring,
		h = ring,
		angle = math.rad(45),
		border_radius = radius and ring / 2 or nil,
		texture = false,
		layers = {{outline_width = -1.5}},
	}
	self:PopGlow()
end

function JRPGTheme:DrawCheckbox(size, state, pnl)
	local anim = state.anim or {glow_alpha = 0, check_anim = state.value and 1 or 0}
	local box = math.max(6, math.min(size.x, size.y) - 1)
	local cx, cy = size.x / 2, size.y / 2
	local check = anim.check_anim or 0
	local gold = self:GetColor("gold")
	local accent = self:GetColor("primary")
	local edge = self:GetColor("border"):GetLerped(math.clamp(0.35 + anim.glow_alpha * 0.65, 0, 1), accent):GetLerped(math.clamp(check, 0, 1) * 0.8, gold)

	if anim.glow_alpha > 0.01 then
		self:PushGlow(accent, anim.glow_alpha * 0.6)
		self:DrawGlow(cx, cy, box * 3)
		self:PopGlow()
	end

	render2d.DrawShape{
		x = cx - box / 2,
		y = cy - box / 2,
		w = box,
		h = box,
		angle = math.rad(45),
		texture = false,
		layers = {{color = ink, alpha = 0.8}, {color = edge, outline_width = -1.5}},
	}

	if check > 0.01 then
		self:PushGlow(gold, 0.45 * math.min(check, 1))
		self:DrawGlow(cx, cy, box * 2.6)
		self:PopGlow()
		render2d.SetTexture(nil)
		set_color(gold, math.min(check, 1))
		self:DrawDiamond(cx, cy, box * 0.56 * check)
		render2d.SetColor(1, 1, 1, 0.9 * math.min(check, 1))
		self:DrawDiamond(cx, cy, box * 0.24 * check)
	end

	self:DrawCheckBurst(cx, cy, box, state, pnl, gold)
end

-- round, so that one of several is not mistaken for an on and off box
function JRPGTheme:DrawButtonRadio(size, state, pnl)
	local anim = state.anim or {glow_alpha = 0, check_anim = state.value and 1 or 0}
	local box = math.max(6, math.min(size.x, size.y) + 1)
	local cx, cy = size.x / 2, size.y / 2
	local check = anim.check_anim or 0
	local accent = self:GetColor("primary")
	local lit = math.clamp(math.max(anim.glow_alpha, check), 0, 1)

	if anim.glow_alpha > 0.01 then
		self:PushGlow(accent, anim.glow_alpha * 0.6)
		self:DrawGlow(cx, cy, box * 2.6)
		self:PopGlow()
	end

	render2d.DrawShape{
		x = cx - box / 2,
		y = cy - box / 2,
		w = box,
		h = box,
		border_radius = box / 2,
		texture = false,
		layers = {
			{color = ink, alpha = 0.8},
			{
				color = self:GetColor("border"):GetLerped(0.35 + 0.65 * lit, accent),
				outline_width = -1.5,
			},
		},
	}

	if check > 0.01 then
		self:PushGlow(accent, 0.5 * math.min(check, 1))
		self:DrawGlow(cx, cy, box * 2.4)
		self:PopGlow()
		render2d.SetTexture(nil)
		set_color(accent:GetLerped(0.4, WHITE), math.min(check, 1))
		self:DrawDiamond(cx, cy, box * 0.42 * check)
	end

	self:DrawCheckBurst(cx, cy, box, state, pnl, accent, true)
end

function JRPGTheme:DrawProgressBar(size, state, color)
	local value = math.clamp(state.value or 0, 0, 1)
	local ghost = math.clamp(state.ghost or value, 0, 1)
	local fill_color = color == nil and self:GetColor("primary") or self:ResolveSurfaceColor(color)
	local ghost_color = state.ghost_color and
		self:ResolveSurfaceColor(state.ghost_color) or
		fill_color:GetLerped(0.5, WHITE)
	local segments = state.segments or 10
	local h = size.y
	local skew = h * 0.66
	local w = size.x - skew
	render2d.PushWorldMatrix()
	render2d.Translatef(0, h)
	render2d.Shear(-skew / h, 0)
	render2d.Translatef(0, -h)
	render2d.SetTexture(nil)
	set_color(self:GetColor("actual_black"), 0.82)
	render2d.DrawRect(-2, -2, w + 4, h + 4)
	render2d.SetColor(1, 1, 1, 0.05)
	render2d.DrawRect(0, 0, w, h * 0.5)
	local fill = w * value

	if ghost > value + 0.001 then
		set_color(ghost_color, 0.8)
		render2d.SetTexture(self.TrailFadeGradient)
		render2d.DrawRect(fill, 0, w * ghost - fill, h)
		render2d.SetTexture(nil)
	end

	if fill > 0.5 then
		set_color(fill_color, 1)
		render2d.DrawRect(0, 0, fill, h)
		render2d.SetColor(0, 0, 0, 0.18)
		render2d.DrawRect(0, h * 0.55, fill, h * 0.45)
		render2d.SetColor(1, 1, 1, 0.35)
		render2d.DrawRect(0, 0, fill, math.max(h * 0.18, 1))
		self:DrawSheen(
			0,
			0,
			fill,
			h,
			0,
			WHITE,
			0.5,
			(self:GetCycle(3.5) or 0) * 2,
			math.max(w * 0.25, 30)
		)
	end

	for i = 1, segments - 1 do
		local tick_x = math.floor(w * i / segments)
		render2d.SetColor(0, 0, 0, 0.35)
		render2d.DrawRect(tick_x, 1, 1, h - 2)
		render2d.SetColor(1, 1, 1, 0.22)
		render2d.DrawRect(tick_x, 1, 1, math.max(h * 0.25, 2) - 1)
	end

	set_color(self:GetColor("border"), 0.95)
	render2d.DrawRect(-2, -2, w + 4, 1)
	render2d.DrawRect(-2, h + 1, w + 4, 1)
	render2d.DrawRect(-2, -2, 1, h + 4)
	render2d.DrawRect(w + 1, -2, 1, h + 4)
	self:PushGlow(fill_color, 0.3)
	self:DrawGlowLine(-8, -2, w + 8, -2, 3)
	self:DrawGlowLine(-8, h + 2, w + 8, h + 2, 3)

	if fill > 0.5 then
		set_color(fill_color, 0.9 * settings.glow)
		self:DrawGlowLine(fill, -h * 0.6, fill, h * 1.6, math.max(h * 0.5, 3))
		render2d.SetColor(1, 1, 1, 0.9)
		self:DrawGlowLine(fill, -h * 0.2, fill, h * 1.2, math.max(h * 0.18, 1.5))
	end

	self:PopGlow()
	render2d.PopWorldMatrix()
end

-- a thin straight line that also has smooth edges at an angle
function JRPGTheme:DrawHairline(x1, y1, x2, y2, width, color, alpha)
	local dx, dy = x2 - x1, y2 - y1
	set_color(color, alpha)
	render2d.PushWorldMatrix()
	render2d.Translatef(x1, y1)
	render2d.Rotate(math.atan2(dy, dx))
	render2d.DrawShape{x = 0, y = -width / 2, w = math.sqrt(dx * dx + dy * dy), h = width}
	render2d.PopWorldMatrix()
end

-- four diagonal lines around the point that is aimed at, which stays free
function JRPGTheme:DrawAimLines(x, y, scale, width, color, alpha)
	local near, far = 5 * scale, 12 * scale

	for i = 0, 3 do
		local angle = math.pi / 4 + i * math.pi / 2
		local cos, sin = math.cos(angle), math.sin(angle)
		self:DrawHairline(x + cos * near, y + sin * near, x + cos * far, y + sin * far, width, color, alpha)
	end
end

-- the corners of a diamond. what is locked on is warm, turns a little and has more in it
function JRPGTheme:DrawDiamondReticle(x, y, size, state)
	local target = state.kind == "target"
	local a = state.alpha
	local scale = size / 70
	local color = target and target_color or self:GetColor("primary")
	local light = self:GetColor("text_on_dark")
	local radius = size * 0.57 + math.sin(state.time * 3) * 1.5 * scale
	local width = math.max(1.6 * scale, 1)
	render2d.SetTexture(self.Textures.GlowPoint)
	set_color(ink, 0.3 * a)
	render2d.DrawRectf(x - size * 0.9, y - size * 0.9, size * 1.8, size * 1.8)
	render2d.PushBlendPreset("additive")
	set_color(color, 0.14 * a * settings.glow)
	render2d.DrawRectf(x - size * 0.75, y - size * 0.75, size * 1.5, size * 1.5)
	render2d.PopBlendMode()
	render2d.SetTexture(nil)

	for i = 0, 3 do
		local from, to = i * math.pi / 2, (i + 1) * math.pi / 2
		local ax, ay = math.cos(from) * radius, math.sin(from) * radius
		local bx, by = math.cos(to) * radius, math.sin(to) * radius
		local dx, dy = (bx - ax) * 0.32, (by - ay) * 0.32
		self:DrawHairline(x + ax, y + ay, x + ax + dx, y + ay + dy, width, color, a)
		self:DrawHairline(x + bx, y + by, x + bx - dx, y + by - dy, width, color, a)

		if target then
			local cos, sin = math.cos(from), math.sin(from)
			local near, far = radius + 4 * scale, radius + 12 * scale
			self:DrawHairline(
				x + cos * near,
				y + sin * near,
				x + cos * far,
				y + sin * far,
				width,
				light,
				0.95 * a
			)
		end
	end

	if target then self:DrawAimLines(x, y, scale, width, color, 0.85 * a) end
end

function JRPGTheme:DrawReticle(x, y, size, state)
	if state.kind == "target" or state.kind == "prompt" then
		return self:DrawDiamondReticle(x, y, size, state)
	end

	local a = state.alpha
	local now = state.time
	local scale = size / 70
	local light = self:GetColor("text_on_dark")
	render2d.SetTexture(nil)

	if state.kind == "crosshair" then
		local color = state.blocked and self:GetColor("negative") or light
		-- the dark ones under them keep them visible against the sky
		scale = size / 4
		self:DrawAimLines(x, y, scale, 1.75, self:GetColor("actual_black"), 0.45 * a)
		self:DrawAimLines(x, y, scale, 0.8, color, 0.95 * a)
		return
	end

	render2d.PushBlendPreset("additive")
	local accent = self:GetColor("primary")
	local gold = self:GetColor("gold")
	set_color(accent, 0.7 * a)
	self:DrawCircle(x, y, size / 2 - 6 * scale, 1, 1)

	for i = 0, 3 do
		local angle = now * -0.8 + i * math.pi / 2
		local dx = x + math.cos(angle) * size / 2
		local dy = y + math.sin(angle) * size / 2
		set_color(gold, a)
		self:DrawDiamond(dx, dy, 7 * scale)
		set_color(light, 0.9 * a)
		self:DrawDiamond(dx, dy, 2.5 * scale)
	end

	render2d.PopBlendMode()
end

function JRPGTheme:DrawHudPanel(x, y, w, h, state)
	local a = state.alpha or 1
	local cut = math.floor(math.min(h * 0.25, 8))
	local bar = state.accent and state.accent_side ~= "bottom"
	local cuts = {bar and 0 or cut, 0, state.accent and not bar and 0 or cut, 0}
	local border = self:GetColor("border")
	self:DrawPlate(
		x,
		y,
		w,
		h,
		cuts,
		{
			{color = ink, alpha = math.min((state.opacity or 0.6) + 0.2, 0.95) * a},
			{color = self:GetColor("primary"), alpha = 0.10 * a, texture = self.FadeDown},
			{color = border, alpha = 0.95 * a, outline_width = -1},
		}
	)

	if state.accent then
		local accent = self:ResolveColor(state.accent)
		render2d.SetTexture(nil)
		set_color(accent, a)

		if state.accent_side == "bottom" then
			local from = x + w * (state.accent_from or 0)
			local to = x + w * (state.accent_to or 1)
			render2d.DrawRect(from, y + h - 2, to - from, 2)
			self:PushGlow(accent, 0.6 * a)
			self:DrawGlowLine(from, y + h - 1, to, y + h - 1, 12)
			self:PopGlow()
		else
			render2d.DrawRect(x, y, 3, h)
			self:PushGlow(accent, 0.6 * a)
			self:DrawGlowLine(x + 1, y, x + 1, y + h, 14)
			self:PopGlow()
		end
	end
end

-- a dark strip with a lit line under it that fades out to the right, or to the left with side "right"
function JRPGTheme:DrawHudBand(x, y, w, h, state)
	local a = state.alpha or 1
	local texture = state.side == "right" and self.ButtonFadeIn or self.ButtonFadeOut
	render2d.SetTexture(texture)
	set_color(ink, 0.8 * a)
	render2d.DrawRectf(x, y, w, h)
	set_color(band_light, 0.45 * a)
	render2d.DrawRectf(x, y, w, h)
	set_color(self:GetColor("primary"), 0.85 * a)
	render2d.DrawRectf(x, y + h - 1, w, 1)
	render2d.SetTexture(nil)
end

function JRPGTheme:DrawKeycap(x, y, w, h, text, size, alpha)
	local light = self:GetColor("text_on_dark")
	local font, weight = self:GetTextStyle("body")
	local text_w, text_h = render2d.GetTextSize(text, font, size, weight)
	render2d.DrawShape{
		x = x,
		y = y,
		w = w,
		h = h,
		border_radius = math.min(w, h) * 0.22,
		texture = false,
		layers = {
			{color = ink, alpha = 0.6 * alpha},
			{color = light, alpha = 0.95 * alpha, outline_width = -1.2},
		},
	}
	render2d.DrawText{
		text = text,
		font = font,
		weight = weight,
		x = x + (w - text_w) / 2,
		y = y + (h - text_h) / 2,
		size = size,
		foreground_color = light,
		alpha = alpha,
	}
end

function JRPGTheme:DrawDivider(size, pnl)
	local accent = self:GetColor("primary")
	local gold = self:GetColor("gold")
	local hover = self:Fade(pnl, "hover", pnl and pnl:GetState("hovered") and 1 or 0, 14)
	local horizontal = size.x >= size.y
	local cx, cy = size.x / 2, size.y / 2
	render2d.SetTexture(nil)
	set_color(self:GetColor("border"):GetLerped(hover, accent), 0.8)

	if horizontal then
		render2d.DrawRect(0, math.floor(cy), size.x, 1)
	else
		render2d.DrawRect(math.floor(cx), 0, 1, size.y)
	end

	if hover > 0.01 then
		self:PushGlow(accent, hover)

		if horizontal then
			self:DrawGlowLine(0, cy, size.x, cy, 14)
		else
			self:DrawGlowLine(cx, 0, cx, size.y, 14)
		end

		self:PopGlow()
	end

	-- the handle to drag it by
	render2d.SetTexture(nil)
	set_color(gold, 0.35 + 0.65 * hover)

	for i = -1, 1, 2 do
		local offset = i * (6 + 4 * hover)
		self:DrawDiamond(cx + (horizontal and offset or 0), cy + (horizontal and 0 or offset), 2)
	end

	set_color(gold, 1)
	self:DrawDiamond(cx, cy, 4.5 + 2 * hover)
	render2d.SetColor(1, 1, 1, 0.8)
	self:DrawDiamond(cx, cy, 2 + hover)
end

-- one is over every group of rows, so it is only a line until the mouse is on it
function JRPGTheme:DrawPropertyDivider(size, pnl)
	local hover = self:Fade(pnl, "hover", pnl and pnl:GetState("hovered") and 1 or 0, 14)
	local accent = self:GetColor("primary")
	render2d.SetTexture(nil)
	set_color(self:GetColor("border"):GetLerped(hover, accent), 0.45 + 0.55 * hover)
	render2d.DrawRect(math.floor(size.x / 2), 0, 1, size.y)

	if hover > 0.01 then
		self:PushGlow(accent, hover * 0.8)
		self:DrawGlowLine(size.x / 2, 0, size.x / 2, size.y, 12)
		self:PopGlow()
	end
end

function JRPGTheme:DrawMenuSpacer(size)
	local w = size.x
	local h = size.y
	local border = self:GetColor("border")
	local goldc = self:GetColor("gold")

	if h < w then
		local mid_y = h / 2
		render2d.SetTexture(nil)
		set_color(border, 0.8)
		render2d.DrawShape{
			x = 8,
			y = mid_y - 0.5,
			w = w - 16,
			h = 1,
			int = true,
		}
		self:DrawDiamond(4, mid_y, 4)
		self:DrawDiamond(w - 4, mid_y, 4)
		render2d.PushBlendPreset("additive")
		set_color(goldc, 0.9)
		self:DrawDiamond(4, mid_y, 3)
		self:DrawDiamond(w - 4, mid_y, 3)
		render2d.PopBlendMode()
	else
		local mid_x = w / 2
		render2d.SetTexture(nil)
		set_color(border, 0.8)
		render2d.DrawShape{
			x = mid_x - 0.5,
			y = 8,
			w = 1,
			h = h - 16,
			int = true,
		}
		self:DrawDiamond(mid_x, 4, 4)
		self:DrawDiamond(mid_x, h - 4, 4)
		render2d.PushBlendPreset("additive")
		set_color(goldc, 0.9)
		self:DrawDiamond(mid_x, 4, 3)
		self:DrawDiamond(mid_x, h - 4, 3)
		render2d.PopBlendMode()
	end
end

function JRPGTheme:DrawLine(x1, y1, x2, y2, thickness)
	thickness = thickness or 1
	local dx = x2 - x1
	local dy = y2 - y1
	local length = math.sqrt(dx * dx + dy * dy)
	local angle = math.atan2(dy, dx)
	render2d.PushMatrix()
	render2d.Translatef(x1, y1)
	render2d.Rotate(angle)
	render2d.DrawShape{
		x = 0,
		y = -thickness / 2,
		w = length,
		h = thickness,
		texture = false,
	}
	render2d.PopMatrix()
end

function JRPGTheme:DrawMuseum()
	local w = system.GetWindow():GetSize()
	local goldc = self:GetColor("gold")
	local cyan = self:GetColor("primary")
	local white = self:GetColor("white")
	render2d.PushBlendPreset("additive")
	self:DrawMagicCircle(w.x - 260, 250, 60)
	render2d.PopBlendMode()

	do
		local tx = 80
		local ty = 60
		render2d.SetTexture(nil)
		render2d.PushBlendPreset("additive")
		render2d.DrawShape{
			x = tx - 20,
			y = ty - 14,
			w = 540,
			h = 28,
			color = cyan,
			alpha = 0.5,
			texture = self.Textures.GlowLinear,
			int = true,
		}
		render2d.SetColor(white.r, white.g, white.b, 1)
		self:DrawDiamond(tx + 250, ty, 10)
		render2d.PopBlendMode()
		self:DrawDivider(Rect(0, 0, 500, 10))
	end

	do
		local x, y = 80, 140
		render2d.PushMatrix()
		render2d.Translatef(x, y)
		self:DrawFrame(Vec2(340, 170), 1)
		self:DrawFramePost(Vec2(340, 170), 1)
		self:DrawPill(40, 12, 260, 22)
		self:DrawBadge(120, 120, 100, 16)
		render2d.PopMatrix()
		local x2, y2 = 460, 140
		render2d.PushMatrix()
		render2d.Translatef(x2, y2)
		self:DrawFrame(Vec2(340, 170), 3)
		self:DrawFramePost(Vec2(340, 170), 3)
		self:DrawMenuSpacer(Vec2(300, 6))
		render2d.PopMatrix()
	end

	do
		local x, y = 80, 360
		local states = {
			{mode = "filled", label = "Primary", color = "primary"},
			{mode = "filled", label = "Positive", color = "positive"},
			{mode = "filled", label = "Negative", color = "negative"},
			{mode = "outline", label = "Outline", color = "primary"},
			{mode = "filled", label = "Disabled", color = "primary", disabled = true},
		}
		local bx = 0

		for _, s in ipairs(states) do
			render2d.PushMatrix()
			render2d.Translatef(x + bx, y)
			local bw = 40 + #s.label * 7
			local st = {
				mode = s.mode,
				button_color = s.color,
				disabled = s.disabled,
				hovered = false,
				anim = {glow_alpha = 0},
			}
			self:DrawButton(Vec2(bw, 30), st)
			render2d.PopMatrix()
			bx = bx + bw + 16
		end
	end

	do
		local x, y = 80, 440
		render2d.PushMatrix()
		render2d.Translatef(x, y)
		local st = {
			mode = "horizontal",
			value = 0.65,
			min = 0,
			max = 1,
			anim = {glow_alpha = 0.4, knob_scale = 1},
		}
		self:DrawSlider(Vec2(360, 28), st)
		render2d.Translatef(420, 0)
		st = {
			mode = "vertical",
			value = 0.4,
			min = 0,
			max = 1,
			anim = {glow_alpha = 0, knob_scale = 1},
		}
		self:DrawSlider(Vec2(28, 140), st)
		render2d.Translatef(80, 60)
		local goldc2 = self:GetColor("gold")
		render2d.PushBlendPreset("additive")
		self:DrawGem(0, 0, 10, goldc2)
		self:DrawGem(24, 0, 10, cyan)
		self:DrawGem(48, 0, 10, self:GetColor("negative"))
		render2d.PopBlendMode()
		render2d.PopMatrix()
	end

	do
		local x, y = 80, 640
		local bars = {
			{value = 0.7, color = "primary"},
			{value = 0.45, color = "positive"},
			{value = 0.85, color = "negative"},
		}

		for i, b in ipairs(bars) do
			render2d.PushMatrix()
			render2d.Translatef(x, y + (i - 1) * 26)
			self:DrawProgressBar(Vec2(500, 14), {value = b.value}, b.color)
			render2d.PopMatrix()
		end
	end

	do
		local x, y = 700, 360
		render2d.PushMatrix()
		render2d.Translatef(x, y)
		render2d.PushBlendPreset("additive")
		self:DrawGlowLine(0, 0, 400, 0, 2)
		render2d.SetColor(goldc.r, goldc.g, goldc.b, 0.9)
		self:DrawDiamond(200, 0, 8)
		render2d.SetColor(white.r, white.g, white.b, 0.8)
		self:DrawDiamond(200, 0, 4)
		render2d.PopBlendMode()
		render2d.PopMatrix()
	end
end

return JRPGTheme:Register()
