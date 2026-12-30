local Color = import("goluwa/structs/color.lua")
local ColorPalette = import("goluwa/palette.lua")
local Rect = import("goluwa/structs/rect.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local fonts = import("goluwa/render2d/fonts.lua")
local objects = import("goluwa/objects/objects.lua")
local SVG = import("goluwa/render2d/svg.lua")
local icon_set = import("goluwa/render2d/ui/themes/icons.lua")
local BaseTheme = objects.CreateTemplate("ui_theme_base")
BaseTheme.Name = "base"
BaseTheme:GetSet("Palette", nil)
BaseTheme:GetSet(
	"Sizes",
	{
		none = 0,
		line = 1,
		XXXS = 2,
		XXS = 4,
		XS = 8,
		S = 12,
		M = 16,
		L = 24,
		XL = 32,
		XXL = 48,
		icon = 20,
		header_icon = 16,
		small_icon = 12,
		step_icon = 18,
		toggle_box = 12,
		header_padding = 6,
		default = 12,
	}
)
BaseTheme:GetSet("Radii", {
	none = 0,
	XS = 3,
	S = 4,
	M = 6,
	L = 8,
	full = 9999,
})
BaseTheme:GetSet(
	"FontSizes",
	{
		XS = 10,
		S = 12,
		M = 14,
		L = 18,
		XL = 24,
		XXL = 30,
		XXXL = 38,
	}
)
BaseTheme:GetSet("Icons", icon_set.Icons)
BaseTheme:GetSet(
	"IconStyle",
	{StrokeWidth = 1.75, LineCap = "round", LineJoin = "round", MiterLimit = 4}
)
BaseTheme:GetSet("FontStyles", {})
BaseTheme:GetSet("FontCache", {})
BaseTheme:GetSet("PrimaryColor", Color.FromHex("#2563eb"))
BaseTheme:GetSet("ContentForeground", nil)
BaseTheme:GetSet("DefaultFontPath", "")

do
	local FONT_SIZE_ORDER = {"XS", "S", "M", "L", "XL", "XXL", "XXXL"}

	function BaseTheme:GetFontSizesList()
		local list = {}
		local font_sizes = self:GetFontSizes()

		for _, name in ipairs(FONT_SIZE_ORDER) do
			if font_sizes[name] then table.insert(list, name) end
		end

		return list
	end
end

do
	local FONT_NAME_ORDER = {"heading", "body_weak", "body", "body_strong"}

	function BaseTheme:GetFontNamesList()
		local list = {}
		local font_styles = self:GetFontStyles()

		for _, name in ipairs(FONT_NAME_ORDER) do
			if font_styles[name] then table.insert(list, name) end
		end

		return list
	end
end

function BaseTheme:MergeTables(base_tbl, override_tbl)
	local merged = table.shallow_copy(base_tbl)

	for key, value in pairs(override_tbl or {}) do
		merged[key] = value
	end

	return merged
end

function BaseTheme:CreatePalette()
	local primary = self:GetPrimaryColor()
	local text = Color.FromHex("#1d1d1f")
	local surface = Color.FromHex("#ffffff")
	local surface_alt = Color.FromHex("#f5f5f7")
	local semantic_palette = ColorPalette.New()
	semantic_palette:SetShades{
		surface_alt,
		Color.FromHex("#272729"),
		text,
	}
	semantic_palette:SetColors{
		red = Color.FromHex("#dc2626"),
		yellow = Color.FromHex("#d97706"),
		blue = primary,
		green = Color.FromHex("#16a34a"),
		purple = Color.FromHex("#7c3aed"),
		brown = Color.FromHex("#8b5e3c"),
	}
	local base_map = semantic_palette:GetBaseMap()
	semantic_palette:SetMap{
		primary = primary,
		primary_focus = Color.FromHex("#1d4ed8"),
		button_color = primary,
		button_normal = Color.FromHex("#2159d6"),
		clickable_disabled = Color.FromHex("#d2d2d7"),
		property_selection = Color.FromHex("#dbeafe"),
		text_selection = Color.FromHex("#93c5fd"):SetAlpha(0.5),
		text_highlight = Color.FromHex("#facc15"):SetAlpha(0.5),
		positive = base_map.green,
		neutral = base_map.yellow,
		negative = base_map.red,
		prefab = base_map.purple,
		text = text,
		text_input = text,
		text_on_accent = Color.FromHex("#ffffff"),
		text_on_dark = Color.FromHex("#ffffff"),
		text_disabled = Color.FromHex("#a0a0a5"),
		surface = surface,
		surface_alt = surface_alt,
		surface_tile_1 = Color.FromHex("#272729"),
		actual_black = Color(0, 0, 0, 1),
		track = Color.FromHex("#e8e8ed"),
		scrollbar_track = Color(0, 0, 0, 0.08),
		scrollbar = Color(0.165, 0.165, 0.165, 0.35),
		border = Color.FromHex("#dcdce1"),
		border_strong = Color.FromHex("#b8b8bf"),
		invisible = Color(0, 0, 0, 0),
	}
	semantic_palette.AdjustmentOptions = {target_contrast = 4.5}
	return semantic_palette
end

function BaseTheme:Initialize()
	if self:GetDefaultFontPath() == "" then
		self:SetDefaultFontPath(fonts.GetDefaultSystemFontPath())
	end

	self:SetPalette(self:CreatePalette())
	self:SetFontStyles{
		heading = {Path = self:GetDefaultFontPath()},
		body_weak = {Path = self:GetDefaultFontPath()},
		body = {Path = self:GetDefaultFontPath()},
		body_strong = {Path = self:GetDefaultFontPath()},
	}
	self:SetFontCache({})
end

function BaseTheme:HasPaletteToken(name)
	local palette = self:GetPalette()

	if not palette or name == nil then return false end

	return palette:GetMap()[name] ~= nil or palette:GetBaseMap()[name] ~= nil
end

function BaseTheme:GetPaletteBaseToken(name)
	local palette = self:GetPalette()

	if not self:HasPaletteToken(name) then return nil end

	return palette:GetMap()[name] or name
end

function BaseTheme:GetColorOn(name, surface)
	return self:GetColor(name, {surface = surface})
end

function BaseTheme:GetColor(name, opts)
	name = name or "primary"

	-- by far the most common
	if opts == nil and type(name) == "string" then
		return self:GetPalette():Get(self:HasPaletteToken(name) and name or "primary")
	end

	local background

	if type(opts) == "table" then background = opts.surface end

	local palette = self:GetPalette()
	local token = type(name) == "string" and name or name
	local background_token = type(background) == "string" and background or background
	local base_token = type(name) == "string" and self:GetPaletteBaseToken(name) or name
	local base_background_token = type(background) == "string" and
		self:GetPaletteBaseToken(background) or
		background

	if base_token ~= nil and base_token == base_background_token then
		background_token = nil
	end

	if
		(
			type(name) ~= "string" or
			self:HasPaletteToken(name)
		) and
		(
			background == nil or
			type(background) ~= "string" or
			self:HasPaletteToken(background)
		)
	then
		return palette:Get(token, background_token)
	end

	return palette:Get("primary")
end

function BaseTheme:ResolveColor(value, fallback)
	if value == nil then value = fallback end

	if type(value) == "string" then return self:GetColor(value) end

	return value
end

function BaseTheme:ResolveSurfaceColor(value, fallback)
	return self:ResolveColor(value, fallback)
end

function BaseTheme:GetSize(name)
	local sizes = self:GetSizes()
	name = name or "default"
	return sizes[name] or sizes.default
end

function BaseTheme:GetPadding(name)
	return self:GetSize(name)
end

function BaseTheme:GetButtonPadding()
	return Rect() + self:GetPadding("S")
end

function BaseTheme:GetWindowHeaderPadding()
	return Rect() + self:GetPadding("header_padding")
end

function BaseTheme:ResolveSize(value)
	if type(value) == "string" then return self:GetSize(value) end

	return value
end

function BaseTheme:GetInputHeight(font_size_name)
	return self:ResolveFontSize(font_size_name or "M") + self:GetPadding("S") * 2
end

function BaseTheme:GetScrollbarWidth()
	return self:GetSize("XXS") * 2
end

function BaseTheme:GetScrollbarCollapsedWidth()
	return self:GetSize("XXS")
end

function BaseTheme:GetScrollbarMargin()
	return self:GetSize("line")
end

function BaseTheme:GetScrollbarAutoShiftSize()
	return self:GetSize("L") * 10
end

function BaseTheme:GetRadius(name)
	local radii = self:GetRadii()
	return radii[name or "M"]
end

function BaseTheme:ResolveFontSize(size_name)
	if type(size_name) == "number" then return size_name end

	local font_sizes = self:GetFontSizes()
	return font_sizes[size_name or "M"] or font_sizes.M
end

function BaseTheme:GetFont(name, size_name)
	if name and not size_name then
		local parsed_name, parsed_size = name:match("([^%s]+)%s*(.*)")

		if parsed_size and parsed_size ~= "" then
			name, size_name = parsed_name, parsed_size
		end
	end

	local font_sizes = self:GetFontSizes()
	local font_styles = self:GetFontStyles()

	if font_sizes[name] and not font_styles[name] then
		size_name = name
		name = "body"
	end

	local style_name = name or "body"
	local style = font_styles[style_name] or font_styles.body
	local size_val = self:ResolveFontSize(size_name)
	local font_props = {Size = size_val, Aliased = style.Aliased}
	local cache_key
	local font_cache = self:GetFontCache()

	if style.Path then
		font_props.Path = style.Path
		cache_key = style_name .. "_path_" .. style.Path .. "_" .. size_val
	else
		font_props.Name = style.Name or style[1]
		font_props.Weight = style.Weight or style[2]
		cache_key = style_name .. "_" .. font_props.Name .. "_" .. (
				font_props.Weight or
				"Regular"
			) .. "_" .. size_val
	end

	if style.Aliased then cache_key = cache_key .. "_aliased" end

	if not font_cache[cache_key] then
		local font = fonts.New(font_props)
		font.theme_style = style_name
		font.theme_size = size_name
		font_cache[cache_key] = font
	end

	return font_cache[cache_key], size_val
end

function BaseTheme:GetTextStyle(name)
	local font_styles = self:GetFontStyles()
	local style = font_styles[name] or font_styles.body
	return style.Path or style.Name or style[1], style.Weight or style[2]
end

function BaseTheme:GetWorldTextStyle()
	if not self.world_text_style then
		local ink = self:GetColor("actual_black")
		self.world_text_style = {
			foreground = self:GetColor("text_on_dark"),
			backdrop = ink,
			outline = ink,
			outline_width = 2,
			glow = ink:Copy():SetAlpha(0.7),
			glow_softness = 4,
			glow_spread = 1.5,
		}
	end

	return self.world_text_style
end

function BaseTheme:DrawWorldText(font, text, x, y, color, alpha)
	local style = self:GetWorldTextStyle()
	color = color or style.foreground
	render2d.PushAlphaMultiplier(alpha)
	render2d.DrawTextHalo(font, text, x, y, style)
	render2d.PushColor(color.r, color.g, color.b, color.a)
	font:DrawText(text, x, y)
	render2d.PopColor()
	render2d.PopAlphaMultiplier()
	return x + font:GetTextSize(text)
end

function BaseTheme:GetTextShadow(foreground)
	return nil
end

-- the characters a line of a text panel is drawn with, only for looks. it is still measured and edited as it is
function BaseTheme:GetDrawnLine(pnl, line)
	return line
end

-- a panel did not accept what was done to it, like a number field a word or a disabled button a click
function BaseTheme:OnRejected(pnl) end

function BaseTheme:DrawRoundRect(x, y, w, h, radius, color, alpha_multiplier)
	render2d.DrawShape{
		x = x,
		y = y,
		w = w,
		h = h,
		border_radius = radius or 0,
		color = color,
		alpha = alpha_multiplier,
		texture = false,
	}
end

function BaseTheme:DrawRoundOutline(x, y, w, h, radius, color, alpha_multiplier, thickness)
	render2d.DrawShape{
		x = x,
		y = y,
		w = w,
		h = h,
		border_radius = radius or 0,
		texture = false,
		layers = {
			{
				color = color,
				alpha = alpha_multiplier,
				outline_width = -(thickness or self:GetSize("line")),
			},
		},
	}
end

function BaseTheme:DrawBoxShape(x, y, w, h, opts)
	opts = opts or {}
	local fill = opts.fill
	local outline = opts.outline
	local has_fill = fill ~= nil and (opts.fill_alpha == nil or opts.fill_alpha > 0)
	local has_outline = outline ~= nil and (opts.outline_alpha == nil or opts.outline_alpha > 0)

	if not has_fill and not has_outline then return end

	local shape = {
		x = x,
		y = y,
		w = w,
		h = h,
		border_radius = opts.radius or 0,
		texture = false,
	}

	if has_fill then
		shape.color = self:ResolveSurfaceFill(fill, fill)
		shape.alpha = opts.fill_alpha
	end

	if has_outline then
		local outline_color = type(outline) == "string" and self:GetColor(outline, fill) or outline

		if has_fill then
			shape.outline_width = -(opts.thickness or self:GetSize("line"))
			shape.outline_color = outline_color
			shape.outline_alpha = opts.outline_alpha
		else
			shape.layers = {
				{
					color = outline_color,
					alpha = opts.outline_alpha,
					outline_width = -(opts.thickness or self:GetSize("line")),
				},
			}
		end
	end

	render2d.DrawShape(shape)
end

function BaseTheme:DrawBox(size, opts)
	self:DrawBoxShape(0, 0, size.x, size.y, opts)
end

function BaseTheme:DrawInsetBox(x, y, w, h, opts)
	opts = opts or {}
	self:DrawRoundOutline(
		x,
		y,
		w,
		h,
		opts.radius or 0,
		type(opts.outline) == "string" and self:GetColor(opts.outline) or opts.outline,
		opts.outline_alpha,
		opts.thickness or self:GetSize("line")
	)
end

function BaseTheme:DrawValueField(size, opts)
	opts = opts or {}
	local radius = opts.radius or self:GetRadius("M")
	local fill_alpha = opts.fill_alpha

	if fill_alpha == nil then fill_alpha = 1 end

	local fill

	if opts.fill ~= nil then
		fill = opts.fill
	elseif opts.state == "editing" then
		fill = opts.edit_fill or "surface_alt"
	elseif opts.state == "hovered" then
		fill = opts.hover_fill or self:GetColor("surface_alt"):Copy():SetAlpha(0.45)
	end

	local outline

	if opts.outline ~= false and opts.state == "editing" then
		outline = opts.outline_color or "border"
	end

	if fill ~= nil or outline ~= nil then
		self:DrawBox(
			size,
			{
				fill = fill,
				fill_alpha = fill_alpha,
				outline = outline,
				outline_alpha = opts.outline_alpha or 1,
				radius = radius,
				thickness = opts.thickness or self:GetSize("line"),
			}
		)
	end
end

-- lines around the cells of a property row, values is the panel that has the value fields
function BaseTheme:DrawPropertyCells(size, row, values) end

function BaseTheme:DrawPropertyRow(size, opts)
	opts = opts or {}

	if opts.selected then
		return self:DrawSelectionFill(size, opts.selected_color or "property_selection")
	end

	if opts.hovered then
		return self:DrawSelectionFill(size, opts.hover_color or self:GetHoverTint(nil, 0.06))
	end

	return self:DrawSelectionFill(size, opts.alternate and "surface_alt" or "surface")
end

function BaseTheme:DrawPropertyPreview(size, opts)
	opts = opts or {}
	self:DrawBox(
		size,
		{
			fill = opts.fill or "surface_alt",
			fill_alpha = opts.fill_alpha,
			outline = opts.outline or "border",
			outline_alpha = opts.outline_alpha or 1,
			radius = opts.radius or self:GetRadius("XS"),
			thickness = opts.thickness or self:GetSize("line"),
		}
	)
end

function BaseTheme:ResolveSurfaceFill(color, fallback)
	return self:ResolveColor(color, fallback or "surface")
end

function BaseTheme:GetAccentTint(alpha)
	return self:GetColor("primary"):Copy():SetAlpha(alpha)
end

function BaseTheme:GetHoverTint(color, alpha)
	return self:ResolveColor(color, "primary"):Copy():SetAlpha(alpha or 0.08)
end

do
	local SVG_OPEN = "<svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\">"

	function BaseTheme:SetIcons(icons)
		self.Icons = icons
		self.IconCache = nil
		return self
	end

	function BaseTheme:SetIconStyle(style)
		self.IconStyle = style
		self.IconCache = nil
		return self
	end

	function BaseTheme:GetIconNames()
		local names = {}

		for name in pairs(self:GetIcons()) do
			names[#names + 1] = name
		end

		table.sort(names)
		return names
	end

	function BaseTheme:GetIconSource(name)
		return SVG_OPEN .. assert(self:GetIcons()[name], "unknown icon " .. tostring(name)) .. "</svg>"
	end

	function BaseTheme:GetIcon(name)
		local cache = self.IconCache

		if not cache then
			cache = {}
			self.IconCache = cache
		end

		local svg = cache[name]

		if svg then return svg end

		local style = self:GetIconStyle()
		svg = SVG.New(
			self:GetIconSource(name),
			{
				Mode = "msdf",
				TextureSize = 32,
				StrokeWidth = style.StrokeWidth,
				LineCap = style.LineCap,
				LineJoin = style.LineJoin,
				MiterLimit = style.MiterLimit,
				Aliased = style.Aliased,
			}
		)
		cache[name] = svg
		return svg
	end

	function BaseTheme:DrawIcon(name, size, opts)
		local rotation_degrees

		if name == "disclosure" then
			name = "chevron_right"
			rotation_degrees = (opts.open_fraction or 0) * 90
		elseif name == "dropdown_indicator" then
			name = "chevron_right"
			rotation_degrees = 90
		end

		return self:DrawSVGIcon(
			name,
			size,
			{
				size = opts.size or math.min(size.x, size.y),
				inset = opts.inset or self:GetSize("line"),
				origin_x = opts.origin_x,
				origin_y = opts.origin_y,
				color = opts.color,
				rotation_degrees = rotation_degrees,
			}
		)
	end

	function BaseTheme:ResolveIconDrawSize(size, requested_size, inset)
		inset = inset or self:GetSize("XXXS")
		local available = math.max(1, math.min(size.x, size.y) - inset * 2)
		local base = requested_size or self:GetSize("M")
		return math.max(1, math.min(base, available))
	end

	function BaseTheme:DrawSVGIcon(name, size, opts)
		opts = opts or {}
		local svg = self:GetIcon(name)

		if svg:GetStatus() ~= "loaded" then return end

		local target_size = self:ResolveIconDrawSize(size, opts.size, opts.inset)
		local color = opts.color or self:GetColor("text")
		local origin_x = (size.x - target_size) * (opts.origin_x or 0)
		local origin_y = (size.y - target_size) * (opts.origin_y or 0)

		if self:GetIconStyle().Aliased then
			target_size = math.floor(target_size + 0.5)
			origin_x = math.floor(origin_x + 0.5)
			origin_y = math.floor(origin_y + 0.5)
		end

		render2d.PushMatrixf(
			origin_x,
			origin_y,
			target_size,
			target_size,
			math.rad(opts.rotation_degrees or 0)
		)
		render2d.PushColor(color:Unpack())
		svg:Draw()
		render2d.PopColor()
		render2d.PopMatrix()
	end
end

local function get_anim_value(pnl, id)
	return pnl:GetState().anim[id]
end

local function set_anim_value(value, pnl, id)
	pnl:GetState().anim[id] = value
end

local function get_draw_scale_offset(pnl)
	return pnl.transform:GetDrawScaleOffset()
end

local function set_draw_scale_offset(value, pnl)
	pnl.transform:SetDrawScaleOffset(value)
end

-- every animation a theme starts goes through here
function BaseTheme:Animate(pnl, config)
	pnl.animation:Animate(config)
end

function BaseTheme:AnimateHover(pnl, anim, state, time)
	if state.hovered ~= anim.last_hovered then
		if not pnl.animation then
			anim.glow_alpha = state.hovered and 1 or 0
			anim.last_hovered = state.hovered
			return
		end

		self:Animate(
			pnl,
			{
				id = "glow_alpha",
				get = get_anim_value,
				set = set_anim_value,
				to = state.hovered and 1 or 0,
				interpolation = "inOutSine",
				time = time,
			}
		)
		anim.last_hovered = state.hovered
	end
end

function BaseTheme:UpdateSliderAnimations(pnl)
	local state = pnl:GetState()
	state.anim = state.anim or
		{
			glow_alpha = 0,
			knob_scale = 1,
			last_hovered = false,
		}
	local anim = state.anim
	local hover_changed = state.hovered ~= anim.last_hovered
	self:AnimateHover(pnl, anim, state, 0.15)

	if hover_changed then
		if not pnl.animation then
			anim.knob_scale = state.hovered and 1.2 or 1
			return
		end

		self:Animate(
			pnl,
			{
				id = "knob_scale",
				get = get_anim_value,
				set = set_anim_value,
				to = state.hovered and 1.2 or 1,
				interpolation = {type = "spring", bounce = 0.5, duration = 80},
			}
		)
	end
end

function BaseTheme:UpdateCheckboxAnimations(pnl)
	local state = pnl:GetState()
	state.anim = state.anim or
		{
			glow_alpha = 0,
			check_anim = state.value and 1 or 0,
			last_hovered = state.hovered or false,
			last_value = state.value,
		}
	local anim = state.anim
	self:AnimateHover(pnl, anim, state, 0.15)

	if state.value ~= anim.last_value then
		if not pnl.animation then
			anim.check_anim = state.value and 1 or 0
			anim.last_value = state.value
			return
		end

		self:Animate(
			pnl,
			{
				id = "check_anim",
				get = get_anim_value,
				set = set_anim_value,
				to = state.value and 1 or 0,
				interpolation = {
					type = "spring",
					bounce = 0.4,
					duration = 100,
				},
			}
		)
		anim.last_value = state.value
	end
end

do
	function BaseTheme:UpdateButtonAnimations(pnl)
		local state = pnl:GetState()
		state.anim = state.anim or
			{
				glow_alpha = 0,
				press_scale = 0,
				last_hovered = false,
				last_pressed = false,
				last_active = false,
				last_tilting = false,
			}
		local anim = state.anim
		local hovered = state.hovered and not state.disabled
		local pressed = hovered and state.pressed
		self:AnimateHover(pnl, anim, {hovered = hovered}, 0.12)

		if pressed ~= anim.last_pressed then
			if not pnl.animation then
				anim.press_scale = pressed and 1 or 0
				anim.last_pressed = pressed

				if pnl.transform then
					pnl.transform:SetDrawScaleOffset(pressed and (Vec2() + 0.99) or Vec2(1, 1))
				end

				return
			end

			self:Animate(
				pnl,
				{
					id = "press_scale",
					get = get_anim_value,
					set = set_anim_value,
					to = pressed and 1 or 0,
					interpolation = "inOutSine",
					time = 0.08,
				}
			)
			self:Animate(
				pnl,
				{
					id = "DrawScaleOffset",
					get = get_draw_scale_offset,
					set = set_draw_scale_offset,
					to = pressed and (Vec2() + 0.99) or (Vec2(1, 1)),
					interpolation = "inOutSine",
					time = 0.08,
				}
			)
			anim.last_pressed = pressed
		end
	end

	do
		function BaseTheme:ResolveButtonStyleContext(state)
			local accent = self:GetColor(state.button_color or "primary")
			local background_token
			local foreground_token
			local fill
			local fill_hover
			local fill_hover_alpha = 0
			local fill_pressed
			local fill_pressed_alpha = 0
			local ring
			local ring_hover
			local ring_alpha
			local menu_fill = self:GetColor("invisible")
			local menu_fill_alpha = 0
			local menu_fill_animated = false

			if state.disabled then
				foreground_token = "text_disabled"

				if state.mode == "outline" then
					background_token = "surface"
					fill = self:GetColor("surface")
					ring = self:GetColor("border")
					ring_alpha = 0.5
				else
					background_token = "clickable_disabled"
					fill = self:GetColor("clickable_disabled")
				end
			elseif state.mode == "text" then
				if state.button_color ~= nil then
					background_token = state.button_color
					foreground_token = state.button_color
				else
					foreground_token = (state.hovered or state.pressed or state.active) and "primary" or "text"
				end

				fill_hover = accent
				fill_hover_alpha = 0.08
				fill_pressed = accent
				fill_pressed_alpha = 0.14
			elseif state.mode == "outline" then
				background_token = "surface"
				foreground_token = state.button_color ~= nil and
					state.button_color or
					(
						state.hovered or
						state.pressed or
						state.active
					)
					and
					"primary" or
					"text"
				fill = self:GetColor("surface")
				fill_hover = accent
				fill_hover_alpha = 0.06
				fill_pressed = accent
				fill_pressed_alpha = 0.12
				ring = self:GetColor("border_strong")
				ring_hover = accent
				ring_alpha = 1
			elseif state.mode == "tab" then
				background_token = "surface"
				foreground_token = (
						state.hovered or
						state.pressed or
						state.active
					)
					and
					(
						state.button_color or
						"primary"
					)
					or
					"text"
			elseif state.mode == "menu" then
				foreground_token = "text"

				if state.pressed then
					menu_fill = accent
					menu_fill_alpha = 0.15
				elseif state.selected then
					menu_fill = self:GetColor(state.selected_color or "property_selection")
					menu_fill_alpha = 1
				elseif state.active or state.hovered then
					menu_fill = accent
					menu_fill_alpha = 0.08
					menu_fill_animated = true
				end
			else
				background_token = state.button_color or "button_color"
				foreground_token = "text_on_accent"
				fill = accent
				fill_hover = accent:Darken(0.8)
				fill_hover_alpha = 1
				fill_pressed = accent:Darken(1.6)
				fill_pressed_alpha = 1
				ring = accent:Darken(2.2)
				ring_alpha = 1
			end

			return {
				background_token = background_token,
				foreground_token = foreground_token,
				fill = fill,
				fill_hover = fill_hover,
				fill_hover_alpha = fill_hover_alpha,
				fill_pressed = fill_pressed,
				fill_pressed_alpha = fill_pressed_alpha,
				ring = ring,
				ring_hover = ring_hover,
				ring_alpha = ring_alpha,
				menu_fill = menu_fill,
				menu_fill_alpha = menu_fill_alpha,
				menu_fill_animated = menu_fill_animated,
			}
		end

		function BaseTheme:DrawFilledButton(size, state)
			local anim = state.anim or {
				glow_alpha = 0,
				press_scale = 0,
			}
			local context = self:ResolveButtonStyleContext(state)
			local fill = context.fill

			if fill == nil then return end

			if (state.pressed or state.active) and context.fill_pressed then
				fill = context.fill_pressed
			elseif state.hovered and not state.disabled and context.fill_hover then
				fill = fill:Copy():GetLerped(anim.glow_alpha, context.fill_hover)
			end

			self:DrawBox(
				size,
				{
					fill = fill,
					outline = context.ring,
					outline_alpha = context.ring_alpha,
					radius = self:GetRadius("M"),
				}
			)
		end

		function BaseTheme:DrawTextButton(size, state)
			local anim = state.anim or {glow_alpha = 0}
			local context = self:ResolveButtonStyleContext(state)
			local fill = context.fill_hover

			if fill == nil then return end

			local fill_alpha = context.fill_hover_alpha

			if state.pressed then
				fill = context.fill_pressed
				fill_alpha = context.fill_pressed_alpha
			elseif state.hovered then
				fill_alpha = fill_alpha * anim.glow_alpha
			end

			self:DrawBox(
				size,
				{
					fill = fill,
					fill_alpha = fill_alpha,
					radius = self:GetRadius("M"),
				}
			)
		end

		function BaseTheme:DrawOutlineButton(size, state)
			local anim = state.anim or {glow_alpha = 0}
			local context = self:ResolveButtonStyleContext(state)
			local ring = context.ring
			local ring_alpha = context.ring_alpha or 1
			local fill_alpha = 0

			if state.pressed then
				fill_alpha = context.fill_pressed_alpha
			elseif state.hovered or state.active then
				fill_alpha = context.fill_hover_alpha * (state.hovered and anim.glow_alpha or 1)
			end

			if ring and context.ring_hover and (state.hovered or state.active) then
				ring = ring:Copy():GetLerped(state.hovered and anim.glow_alpha or 1, context.ring_hover)
			end

			self:DrawBox(
				size,
				{
					fill = context.fill,
					fill_alpha = fill_alpha,
					outline = ring,
					outline_alpha = ring_alpha,
					radius = self:GetRadius("M"),
				}
			)
		end

		function BaseTheme:DrawTabButton(size, state)
			local anim = state.anim or {glow_alpha = 0}
			local accent = self:GetColor(state.button_color or "primary")
			local radius = self:GetRadius("S")
			local fill_alpha = 0

			if state.pressed and not state.disabled then
				fill_alpha = 0.14
			elseif state.active then
				fill_alpha = 0.08
			elseif state.hovered and not state.disabled then
				fill_alpha = 0.06 * anim.glow_alpha
			end

			if fill_alpha > 0 then
				self:DrawBox(size, {fill = accent, fill_alpha = fill_alpha, radius = {radius, radius, 0, 0}})
			end

			if state.active then
				local thickness = self:GetSize("XXXS")
				self:DrawRoundRect(0, size.y - thickness, size.x, thickness, 0, accent)
			end
		end

		function BaseTheme:DrawButton(size, state)
			if state.mode == "menu" then
				return self:DrawMenuButton(size, state)
			elseif state.mode == "tab" then
				return self:DrawTabButton(size, state)
			elseif state.mode == "outline" then
				return self:DrawOutlineButton(size, state)
			elseif state.mode == "text" then
				return self:DrawTextButton(size, state)
			end

			return self:DrawFilledButton(size, state)
		end
	end

	function BaseTheme:DrawMenuButton(size, state, opts)
		opts = opts or {}
		local radius = opts.radius or self:GetRadius("XS")
		local anim = state.anim or {glow_alpha = 0}
		local context = self:ResolveButtonStyleContext(state)
		local fill_alpha = context.menu_fill_alpha

		if context.menu_fill_animated then
			fill_alpha = fill_alpha * anim.glow_alpha
		end

		if fill_alpha > 0 then
			self:DrawBox(size, {fill = context.menu_fill, fill_alpha = fill_alpha, radius = radius})
		end
	end
end

function BaseTheme:DrawPanelFill(size, color, alpha, radius)
	self:DrawBox(size, {fill = color, fill_alpha = alpha, radius = radius or 0})
end

function BaseTheme:DrawPanelOutline(size, color, alpha, radius, thickness)
	self:DrawBox(
		size,
		{
			outline = color or "border",
			outline_alpha = alpha or 1,
			radius = radius or 0,
			thickness = thickness or self:GetSize("line"),
		}
	)
end

function BaseTheme:DrawPanelFillOutline(size, fill_color, outline_color, opts)
	opts = opts or {}
	self:DrawBox(
		size,
		{
			fill = fill_color,
			fill_alpha = opts.fill_alpha,
			outline = outline_color or "border",
			outline_alpha = opts.outline_alpha,
			radius = opts.radius or 0,
			thickness = opts.thickness or self:GetSize("line"),
		}
	)
end

function BaseTheme:DrawSelectionFill(size, color, alpha)
	self:DrawPanelFill(size, self:ResolveColor(color, color or "primary"), alpha, 0)
end

function BaseTheme:GetTreeMetrics()
	local toggle_size = self:ResolveSize("M")
	return toggle_size,
	math.max(self:ResolveSize("M"), toggle_size),
	self:ResolveSize("toggle_box")
end

function BaseTheme:DrawTreeGuideLines(size, meta, opts)
	opts = opts or {}
	local line = self:GetSize("line")
	local toggle_size = opts.toggle_size or 0
	local guide_step = opts.guide_step or 0
	local center_x = meta.level * guide_step + math.floor(toggle_size / 2)
	local center_y = math.floor(size.y / 2)
	local line_start_x = opts.line_start_x or center_x
	local layers = {}

	for level = 1, #(meta.continuations or {}) do
		if meta.continuations[level] then
			local x = (level - 1) * guide_step + math.floor(toggle_size / 2)
			table.insert(layers, {x = x, y = 0, w = line, h = size.y})
		end
	end

	-- joined: a row at the left edge under a header root has a line up to it
	if meta.level > 0 or meta.joined then
		table.insert(layers, {x = center_x, y = 0, w = line, h = center_y + 1})
	end

	if not meta.is_last then
		table.insert(layers, {x = center_x, y = center_y, w = line, h = size.y - center_y})
	end

	table.insert(
		layers,
		{
			x = line_start_x,
			y = center_y,
			w = math.max(1, size.x - line_start_x),
			h = line,
		}
	)
	render2d.DrawShape{
		x = 0,
		y = 0,
		w = size.x,
		h = size.y,
		color = self:GetColor(opts.line_color or "border"),
		alpha = opts.alpha,
		texture = false,
		int = true,
		layers = layers,
	}
	return center_x, center_y
end

function BaseTheme:DrawTreeToggle(size, meta, opts)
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
	local half_box = math.floor(box_size / 2)
	local box_x = center_x - half_box
	local box_y = center_y - half_box
	self:DrawBoxShape(
		box_x,
		box_y,
		box_size,
		box_size,
		{
			fill = opts.box_fill or "surface",
			outline = opts.box_outline or "border_strong",
			outline_alpha = opts.box_outline_alpha or 1,
			radius = opts.radius or self:GetRadius("XS"),
			thickness = self:GetSize("line"),
		}
	)
	render2d.PushMatrix()
	render2d.Translatef(box_x, box_y)
	self:DrawSVGIcon(
		opts.expanded and "minus" or "plus",
		Vec2(box_size, box_size),
		{
			size = opts.icon_size or self:GetSize("M"),
			inset = opts.icon_inset or self:GetSize("line"),
			color = self:GetColor(opts.glyph_color or "text"):Copy():SetAlpha(opts.glyph_alpha or 1),
		}
	)
	render2d.PopMatrix()
	return center_x, center_y
end

function BaseTheme:DrawDropIndicator(size, opts)
	opts = opts or {}
	local color = self:GetColor(opts.color or "primary")
	local thickness = opts.thickness or self:GetSize("XXXS")
	local w = math.max(1, size.x)
	local h = math.max(1, size.y)

	if opts.source then
		self:DrawRoundOutline(0, 0, w, h, 0, color, opts.alpha, self:GetSize("line"))
	end

	if opts.position == "inside" then
		self:DrawRoundOutline(0, 0, w, h, 0, color, opts.alpha, thickness)
	elseif opts.position == "before" then
		render2d.DrawShape{
			x = 0,
			y = 0,
			w = w,
			h = thickness,
			color = color,
			alpha = opts.alpha,
			texture = false,
			int = true,
		}
	elseif opts.position == "after" then
		render2d.DrawShape{
			x = 0,
			y = math.max(0, h - thickness),
			w = w,
			h = thickness,
			color = color,
			alpha = opts.alpha,
			texture = false,
			int = true,
		}
	end
end

function BaseTheme:DrawPreviewTileFrame(size, opts)
	opts = opts or {}
	local radius = opts.radius or self:GetRadius("L")
	local inset = opts.inset or 0
	local outline_alpha = opts.outline_alpha or 0.05
	self:DrawBox(
		size,
		{
			fill = opts.fill_color or self:GetColor("actual_black"):Copy():SetAlpha(1),
			fill_alpha = opts.fill_alpha,
			outline = Color(1, 1, 1, outline_alpha),
			radius = radius,
			thickness = opts.thickness or self:GetSize("line"),
		}
	)

	if inset > 0 then
		self:DrawInsetBox(
			inset,
			inset,
			size.x - inset * 2,
			size.y - inset * 2,
			{
				radius = math.max(0, radius - inset),
				outline = Color(1, 1, 1, opts.inset_outline_alpha or 0.4),
				outline_alpha = 1,
				thickness = opts.thickness or self:GetSize("line"),
			}
		)
	end
end

function BaseTheme:DrawSurface(size, color, radius)
	self:DrawPanelFill(size, color or "surface", 1, radius)
end

function BaseTheme:DrawTrack(x, y, w, h, fill_extent, radius, track_color, accent_color)
	local fill_w, fill_h

	if h <= w then
		fill_w, fill_h = fill_extent, h
	else
		fill_w, fill_h = w, fill_extent
	end

	render2d.DrawShape{
		x = x,
		y = y,
		w = w,
		h = h,
		border_radius = radius,
		texture = false,
		layers = {
			{color = track_color},
			{w = fill_w, h = fill_h, color = accent_color},
		},
	}
end

function BaseTheme:DrawColorSurfaceFrame(size)
	render2d.SetTexture(nil)
	render2d.SetColor(self:GetColor("border"):Unpack())
	render2d.DrawRect(0, 0, size.x, 1)
	render2d.DrawRect(0, size.y - 1, size.x, 1)
	render2d.DrawRect(0, 0, 1, size.y)
	render2d.DrawRect(size.x - 1, 0, 1, size.y)
end

function BaseTheme:DrawColorSurfaceCursor2D(x, y, marker_color)
	render2d.SetColor(marker_color.r, marker_color.g, marker_color.b, 1)
	render2d.DrawRect(x - 6, y, 13, 1)
	render2d.DrawRect(x, y - 6, 1, 13)
	render2d.SetColor(1 - marker_color.r, 1 - marker_color.g, 1 - marker_color.b, 1)
	render2d.DrawRect(x - 7, y - 7, 15, 1)
	render2d.DrawRect(x - 7, y + 7, 15, 1)
	render2d.DrawRect(x - 7, y - 7, 1, 15)
	render2d.DrawRect(x + 7, y - 7, 1, 15)
end

function BaseTheme:DrawColorSurfaceCursorBar(width, y)
	render2d.SetColor(self:GetColor("actual_black"):Unpack())
	render2d.DrawRect(0, y - 1, width, 3)
	render2d.SetColor(1, 1, 1, 1)
	render2d.DrawRect(1, y, width - 2, 1)
end

function BaseTheme:DrawColorSurface(size, mode, position, marker_color)
	self:DrawColorSurfaceFrame(size)

	if not position then return end

	if mode == "2d" then
		local x = math.clamp(math.floor(position.x * (size.x - 1) + 0.5), 0, math.max(size.x - 1, 0))
		local y = math.clamp(math.floor((1 - position.y) * (size.y - 1) + 0.5), 0, math.max(size.y - 1, 0))
		self:DrawColorSurfaceCursor2D(x, y, marker_color)
	else
		local y = math.clamp(math.floor((1 - position) * (size.y - 1) + 0.5), 0, math.max(size.y - 1, 0))
		self:DrawColorSurfaceCursorBar(size.x, y)
	end
end

function BaseTheme:DrawSlider(size, state)
	local anim = state.anim or {
		glow_alpha = 0,
		knob_scale = 1,
	}
	local knob_w = self:GetSize("M")
	local knob_h = self:GetSize("M")
	local track = self:GetColor("track")
	local accent = self:GetColor("primary")
	local value = state.value
	local min_value = state.min
	local max_value = state.max
	local knob_x = 0
	local knob_y = 0

	if state.mode == "2d" then
		local normalized_x = (value.x - min_value.x) / (max_value.x - min_value.x)
		local normalized_y = (value.y - min_value.y) / (max_value.y - min_value.y)
		self:DrawBoxShape(
			0,
			0,
			size.x,
			size.y,
			{
				fill = "surface",
				outline = "border",
				radius = self:GetRadius("L"),
			}
		)
		knob_x = normalized_x * (size.x - knob_w)
		knob_y = normalized_y * (size.y - knob_h)
	elseif state.mode == "vertical" then
		local normalized = (value - min_value) / (max_value - min_value)
		local track_w = self:GetSize("XS")
		local track_x = (size.x - track_w) / 2
		self:DrawTrack(
			track_x,
			knob_h / 2,
			track_w,
			size.y - knob_h,
			normalized * (size.y - knob_h),
			track_w / 2,
			track,
			accent
		)
		knob_x = (size.x - knob_w) / 2
		knob_y = normalized * (size.y - knob_h)
	else
		local normalized = (value - min_value) / (max_value - min_value)
		local track_h = self:GetSize("XS")
		local track_y = (size.y - track_h) / 2
		self:DrawTrack(
			knob_w / 2,
			track_y,
			size.x - knob_w,
			track_h,
			normalized * (size.x - knob_w),
			track_h / 2,
			track,
			accent
		)
		knob_x = normalized * (size.x - knob_w)
		knob_y = (size.y - knob_h) / 2
	end

	local scaled_w = knob_w * anim.knob_scale
	local scaled_h = knob_h * anim.knob_scale
	local offset_x = (scaled_w - knob_w) / 2
	local offset_y = (scaled_h - knob_h) / 2
	local knob_border = self:GetColor("border_strong"):Copy():GetLerped(anim.glow_alpha, accent)
	render2d.DrawShape{
		x = knob_x - offset_x,
		y = knob_y - offset_y,
		w = scaled_w,
		h = scaled_h,
		border_radius = math.floor(scaled_h / 2),
		texture = false,
		shadow = true,
		shadow_x = 0,
		shadow_y = 1,
		shadow_color = Color(0, 0, 0, 0.3),
		shadow_softness = 1.5,
		layers = {
			{color = self:GetColor("surface")},
			{color = knob_border, outline_width = -self:GetSize("line")},
		},
	}
end

function BaseTheme:DrawCheckable(size, state, opts)
	local anim = state.anim or
		{
			glow_alpha = 0,
			check_anim = state.value and 1 or 0,
			last_hovered = state.hovered or false,
			last_value = state.value,
		}
	local box_size = self:GetSize("M")
	local x = 0
	local y = (size.y - box_size) / 2
	local radius = opts.radius or self:GetRadius("S")
	local check = anim.check_anim
	local border = self:GetColor("border_strong"):Copy():GetLerped(anim.glow_alpha, self:GetColor("primary"))
	local layers = {
		{color = self:GetColor("surface")},
	}

	if check > 0.01 then
		table.insert(layers, {color = self:GetColor("primary"), alpha = check})
	end

	table.insert(layers, {color = border, outline_width = -self:GetSize("line")})
	render2d.DrawShape{
		x = x,
		y = y,
		w = box_size,
		h = box_size,
		border_radius = radius,
		texture = false,
		layers = layers,
	}

	if check > 0.01 then opts.inner_draw(self, x, y, box_size, radius, check) end
end

do
	local function draw_checkbox_inner(theme, x, y, box_size, radius, anim_val)
		local icon_size = box_size * (0.55 + 0.3 * anim_val)
		render2d.PushMatrix()
		render2d.Translatef(x, y)
		theme:DrawSVGIcon(
			"check",
			Vec2(box_size, box_size),
			{
				size = icon_size,
				origin_x = 0.5,
				origin_y = 0.5,
				color = Color(1, 1, 1, math.min(1, anim_val)),
			}
		)
		render2d.PopMatrix()
	end

	function BaseTheme:DrawCheckbox(size, state)
		self:DrawCheckable(
			size,
			state,
			{
				radius = self:GetRadius("XS"),
				inner_draw = draw_checkbox_inner,
			}
		)
	end

	local function draw_button_radio_inner(theme, x, y, box_size, radius, anim_val)
		local dot = box_size * 0.5 * anim_val
		local dot_x = x + box_size / 2 - dot / 2
		local dot_y = y + box_size / 2 - dot / 2
		theme:DrawRoundRect(dot_x, dot_y, dot, dot, math.floor(dot / 2), theme:GetColor("primary"))
	end

	function BaseTheme:DrawButtonRadio(size, state)
		self:DrawCheckable(
			size,
			state,
			{
				radius = math.floor(self:GetSize("M") / 2),
				inner_draw = draw_button_radio_inner,
			}
		)
	end
end

function BaseTheme:DrawFrame(size, emphasis)
	local radius = self:GetRadius("M")
	self:DrawBox(size, {fill = "surface", fill_alpha = 1, radius = radius})
end

function BaseTheme:DrawFramePost(size)
	self:DrawBox(
		size,
		{
			outline = "border",
			outline_alpha = 1,
			radius = self:GetRadius("M"),
			thickness = self:GetSize("line"),
		}
	)
end

function BaseTheme:DrawHeader(size)
	local radius = self:GetRadius("M")
	self:DrawBox(
		size,
		{
			fill = "surface_alt",
			fill_alpha = 1,
			outline = "border",
			outline_alpha = 1,
			radius = {radius, radius, 0, 0},
		}
	)
end

function BaseTheme:DrawProgressBar(size, state, color)
	local value = math.clamp(state.value or 0, 0, 1)
	color = self:ResolveSurfaceFill(color, "primary")
	local radius = math.min(math.floor(size.y / 2), self:GetRadius("full"))
	local ghost = math.clamp(state.ghost or value, 0, 1)
	self:DrawBox(size, {fill = "track", radius = radius})

	if ghost > value then
		self:DrawRoundRect(
			0,
			0,
			size.x * ghost,
			size.y,
			radius,
			state.ghost_color and
				self:ResolveSurfaceFill(state.ghost_color, "negative") or
				color:GetLerped(0.5, self:GetColor("surface"))
		)
	end

	if value > 0 then
		self:DrawRoundRect(0, 0, size.x * value, size.y, radius, color)
	end
end

function BaseTheme:DrawReticle(x, y, size, state)
	local a = state.alpha
	local now = state.time
	local scale = size / 70
	local light = self:GetColor("text_on_dark")
	local dark = self:GetColor("actual_black")
	render2d.SetTexture(nil)

	if state.kind == "crosshair" then
		local color = state.blocked and self:GetColor("negative") or light
		render2d.SetColor(dark.r, dark.g, dark.b, 0.6 * a)
		render2d.DrawRoundedRect(x - size / 2 - 1, y - size / 2 - 1, size + 2, size + 2, size / 2 + 1)
		render2d.SetColor(color.r, color.g, color.b, 0.9 * a)
		render2d.DrawRoundedRect(x - size / 2, y - size / 2, size, size, size / 2)
		return
	end

	if state.kind == "target" then
		local danger = self:GetColor("negative")
		local radius = size / 2 + math.sin(now * 6) * 3 * scale

		for i = 0, 3 do
			render2d.PushMatrix()
			render2d.Translatef(
				x + math.cos(now * 1.5 + i * math.pi / 2) * radius,
				y + math.sin(now * 1.5 + i * math.pi / 2) * radius
			)
			render2d.Rotate(now * 1.5 + i * math.pi / 2 + math.pi / 4)
			render2d.SetColor(dark.r, dark.g, dark.b, 0.7 * a)
			render2d.DrawRoundedRect(-6 * scale, -6 * scale, 12 * scale, 12 * scale, 2)
			render2d.SetColor(danger.r, danger.g, danger.b, a)
			render2d.DrawRoundedRect(-4.5 * scale, -4.5 * scale, 9 * scale, 9 * scale, 1)
			render2d.PopMatrix()
		end

		render2d.SetColor(danger.r, danger.g, danger.b, 0.8 * a)
		render2d.DrawCircle(x, y, radius * 0.8, 1.5, 40)
		return
	end

	for i = 0, 3 do
		render2d.PushMatrix()
		render2d.Translatef(x, y)
		render2d.Rotate(i * math.pi / 2 - now * 1.6)
		render2d.SetColor(dark.r, dark.g, dark.b, 0.6 * a)
		render2d.DrawRoundedRect(size / 2 - 3, -9, 8, 18, 2)
		render2d.SetColor(light.r, light.g, light.b, a)
		render2d.DrawRoundedRect(size / 2 - 2, -8, 4, 16, 1)
		render2d.PopMatrix()
	end

	render2d.SetColor(light.r, light.g, light.b, a * 0.9)
	render2d.DrawCircle(x, y, size / 2 - 6, 1.5, 40)
end

-- a panel along the left edge of the screen fading out to its right, or along the right edge with side "right"
function BaseTheme:DrawSidePanel(size, side)
	self.side_panel_fades = self.side_panel_fades or {}
	side = side or "left"
	self.side_panel_fades[side] = self.side_panel_fades[side] or
		render2d.CreateGradient{
			width = 1024,
			height = 1,
			angle = side == "right" and 270 or 90,
			stops = {
				{pos = 0, color = Color(1, 1, 1, 0.94)},
				{pos = 0.75, color = Color(1, 1, 1, 0.82)},
				{pos = 1, color = Color(1, 1, 1, 0)},
			},
		}
	local color = self:GetColor("surface")
	render2d.SetTexture(self.side_panel_fades[side])
	render2d.SetColor(color.r, color.g, color.b, 1)
	render2d.DrawRect(0, 0, size.x, size.y)
end

function BaseTheme:DrawHudPanel(x, y, w, h, state)
	local a = state.alpha or 1
	local dark = self:GetColor("actual_black")
	render2d.SetTexture(nil)
	render2d.SetColor(dark.r, dark.g, dark.b, (state.opacity or 0.6) * a)
	render2d.DrawRoundedRect(x, y, w, h, 6)

	if state.accent then
		local accent = self:ResolveColor(state.accent)
		render2d.SetColor(accent.r, accent.g, accent.b, a)

		if state.accent_side == "bottom" then
			local from = state.accent_from or 0
			render2d.DrawRoundedRect(x + w * from, y + h - 3, w * ((state.accent_to or 1) - from), 3, 1.5)
		else
			render2d.DrawRoundedRect(x, y, 4, h, 2)
		end
	end
end

-- behind a line of text at an edge of the screen or beside something in the world. state: alpha, side: where it ends
function BaseTheme:DrawHudBand(x, y, w, h, state)
	self:DrawHudPanel(x, y, w, h, state)
end

function BaseTheme:DrawKeycap(x, y, w, h, text, size, alpha)
	local light = self:GetColor("text_on_dark")
	local dark = self:GetColor("actual_black")
	local font, weight = self:GetTextStyle("body_strong")
	local text_w, text_h = render2d.GetTextSize(text, font, size, weight)
	render2d.SetTexture(nil)
	render2d.SetColor(light.r, light.g, light.b, alpha)
	render2d.DrawRoundedRect(x, y, w, h, 5)
	render2d.DrawText{
		text = text,
		font = font,
		weight = weight,
		x = x + (w - text_w) / 2,
		y = y + (h - text_h) / 2,
		size = size,
		foreground_color = dark,
		alpha = alpha,
		softness = 0,
	}
end

function BaseTheme:DrawDivider(size)
	self:DrawLine(0, 1, size, "auto")
end

-- between the names and the values of a property editor
function BaseTheme:DrawPropertyDivider(size, pnl)
	self:DrawDivider(size, pnl)
end

function BaseTheme:DrawTabBar(size)
	local line = self:GetSize("line")
	self:DrawRoundRect(0, size.y - line, size.x, line, 0, self:GetColor("border"))
end

function BaseTheme:DrawMenuSpacer(size, vertical)
	self:DrawLine(0, 1, size, vertical and "vertical" or "horizontal")
end

function BaseTheme:DrawMenuContainer(size)
	self:DrawBox(
		size,
		{
			fill = "surface",
			fill_alpha = 1,
			radius = self:GetRadius("S"),
			outline = "border",
			outline_alpha = 1,
			thickness = self:GetSize("line"),
		}
	)
end

function BaseTheme:DrawLine(color_token, alpha, size, orientation)
	if color_token == nil or color_token == 0 then color_token = "border" end

	local line = self:GetSize("line")
	local horiz = orientation == "auto" and size.x > size.y or orientation == "horizontal"
	local x, y, w, h

	if horiz then
		x, y, w, h = 0, math.floor(size.y / 2), size.x, line
	else
		x, y, w, h = math.floor(size.x / 2), 0, line, size.y
	end

	render2d.DrawShape{
		x = x,
		y = y,
		w = w,
		h = h,
		color = self:GetColor(color_token),
		alpha = alpha,
		texture = false,
		int = true,
	}
end

function BaseTheme:Draw(pnl)
	local role = pnl.GetState and pnl:GetState("theme_role")
	local name = pnl.ThemeName or pnl.Name

	if role == "property_value" then
		local state_name = pnl:GetState("editing") and
			"editing" or
			(
				pnl:GetState("hovered") and
				"hovered" or
				nil
			)
		return self:DrawValueField(
			pnl.transform:GetTotalSize(),
			{
				state = state_name,
				hover_fill = pnl:GetState("hover_fill"),
				edit_fill = pnl:GetState("edit_fill"),
				radius = self:GetRadius("L"),
			}
		)
	elseif role == "property_preview" then
		return self:DrawPropertyPreview(
			pnl.transform:GetTotalSize(),
			{
				fill = pnl:GetState("preview_fill"),
				fill_alpha = pnl:GetState("preview_fill_alpha"),
				outline = pnl:GetState("preview_outline"),
				outline_alpha = pnl:GetState("preview_outline_alpha"),
				radius = pnl:GetState("preview_radius") or 0,
				thickness = pnl:GetState("preview_thickness") or self:GetSize("line"),
			}
		)
	elseif role == "tree_toggle" then
		return self:DrawTreeToggle(
			pnl.transform:GetSize(),
			pnl:GetState("tree_meta"),
			pnl:GetState("tree_opts") or {}
		)
	elseif role == "tree_guides" then
		return self:DrawTreeGuideLines(
			pnl.transform:GetSize(),
			pnl:GetState("tree_meta"),
			pnl:GetState("tree_opts") or {}
		)
	elseif role == "tree_label" then
		local size = pnl.transform:GetSize()

		if pnl:GetState("selected") then
			return self:DrawSelectionFill(size, pnl:GetState("selected_color") or "primary")
		elseif pnl:GetState("hovered") then
			return self:DrawSelectionFill(size, pnl:GetState("hover_color") or self:GetHoverTint())
		end

		return
	elseif role == "asset_preview_tile" then
		local size = pnl.transform:GetTotalSize()
		self:DrawPreviewTileFrame(size, pnl:GetState("preview_frame_opts") or {})
		local secondary = pnl:GetState("preview_frame_secondary_opts")

		if secondary then self:DrawPreviewTileFrame(size, secondary) end

		return
	end

	if name == "checkbox" then
		return self:DrawCheckbox(pnl.transform:GetSize(), pnl:GetState(), pnl)
	elseif name == "radio_button" then
		return self:DrawButtonRadio(pnl.transform:GetSize(), pnl:GetState(), pnl)
	elseif name == "clickable" then
		return self:DrawButton(pnl.transform:GetTotalSize(), pnl:GetState(), pnl)
	elseif name == "slider" then
		return self:DrawSlider(pnl.transform:GetSize(), pnl:GetState(), pnl)
	elseif name == "tab_bar" then
		return self:DrawTabBar(pnl.transform:GetSize())
	elseif name == "progress_bar" then
		local state = pnl:GetState()
		return self:DrawProgressBar(pnl.transform:GetSize(), state, state.color)
	elseif name == "frame" then
		return self:DrawFrame(pnl.transform:GetTotalSize(), self:GetEmphasis(pnl), pnl)
	elseif name == "window_header" then
		return self:DrawHeader(pnl.transform:GetSize(), self:GetEmphasis(pnl), pnl)
	elseif name == "window_content" or name == "tooltip_overlay" then
		return self:DrawFrame(pnl.transform:GetTotalSize(), self:GetEmphasis(pnl), pnl)
	elseif name == "snap_preview" then
		return self:DrawBox(
			pnl.transform:GetSize(),
			{
				fill = "primary",
				fill_alpha = 0.18,
				radius = self:GetRadius("M"),
				outline = "primary",
				outline_alpha = 0.7,
				thickness = self:GetSize("XXXS"),
			}
		)
	elseif name == "dock" then
		return self:DrawMenuContainer(pnl.transform:GetSize(), pnl)
	elseif name == "text_edit" then
		return self:DrawSurface(pnl.transform:GetTotalSize(), pnl:GetState("panel_color"), self:GetRadius("M"))
	elseif name == "menu_container" then
		return self:DrawMenuContainer(pnl.transform:GetSize(), pnl)
	elseif name == "menu_spacer" then
		return self:DrawMenuSpacer(pnl.transform:GetSize(), pnl:GetState("vertical"))
	elseif name == "splitter_divider" then
		return self:DrawDivider(pnl.transform:GetSize(), pnl)
	elseif name == "property_row" then
		return self:DrawPropertyRow(
			pnl.transform:GetSize(),
			{
				selected = pnl:GetState("selected"),
				alternate = pnl:GetState("alternate"),
				hovered = pnl:GetState("hovered"),
			}
		)
	elseif name == "property_divider" then
		return self:DrawPropertyDivider(pnl.transform:GetSize(), pnl)
	elseif name == "property_object_value" then
		return self:DrawPropertyPreview(pnl.transform:GetSize(), {fill = "surface_alt", outline = "border"})
	elseif name == "property_object_action" then
		return self:DrawPropertyPreview(
			pnl.transform:GetSize(),
			{
				fill = self:GetColor("actual_black"):Copy():SetAlpha(1),
				outline = "border",
			}
		)
	elseif type(name) == "string" and name:starts_with("scrollbar_track_") then
		return self:DrawScrollbarPart(pnl, name, pnl:GetState("color") or "scrollbar_track", true)
	elseif type(name) == "string" and name:starts_with("scrollbar_handle_") then
		return self:DrawScrollbarPart(pnl, name, pnl:GetState("color") or "scrollbar", false)
	elseif name == "scrollbar_autoscroll_marker" then
		return self:DrawAutoscrollMarker(pnl.transform:GetTotalSize(), pnl.ScrollsY, pnl.ScrollsX)
	elseif type(name) == "string" and name:starts_with("scrollbar_button_") then
		return self:DrawScrollbarButton(
			pnl.transform:GetTotalSize(),
			pnl.ArrowDirection,
			pnl:GetState("pressed"),
			pnl:GetState("hovered")
		)
	end
end

function BaseTheme:DrawScrollbarPart(pnl, name, color, is_track)
	local size = pnl.transform:GetTotalSize()
	local vertical = name:sub(-1) == "y"
	local full = vertical and size.x or size.y
	local collapsed = math.min(full, self:GetScrollbarCollapsedWidth())
	local expand = pnl.Expand or 1
	local thickness = collapsed + (full - collapsed) * expand

	if is_track then
		if expand <= 0 then return end

		color = self:ResolveColor(color):Copy():SetAlpha(self:ResolveColor(color).a * expand)
	end

	render2d.PushMatrix()

	if vertical then
		render2d.Translate(full - thickness, 0)
		self:DrawSurface(Vec2(thickness, size.y), color, self:GetRadius("M"))
	else
		render2d.Translate(0, full - thickness)
		self:DrawSurface(Vec2(size.x, thickness), color, self:GetRadius("M"))
	end

	render2d.PopMatrix()
end

function BaseTheme:DrawArrow(x, y, w, h, direction, color, unit)
	local short = math.min(w, h)
	unit = unit or math.max(1, math.floor(short / 8))
	local steps = math.max(2, math.floor(short * 0.3 / unit))
	local cx, cy = x + w / 2, y + h / 2
	local length = steps * unit
	render2d.SetTexture(nil)
	render2d.SetColor(color.r, color.g, color.b, color.a)

	for i = 0, steps - 1 do
		local width = (i * 2 + 1) * unit
		local along = i * unit

		if direction == "up" then
			render2d.DrawRect(math.floor(cx - width / 2), math.floor(cy - length / 2 + along), width, unit)
		elseif direction == "down" then
			render2d.DrawRect(
				math.floor(cx - width / 2),
				math.floor(cy + length / 2 - along - unit),
				width,
				unit
			)
		elseif direction == "left" then
			render2d.DrawRect(math.floor(cx - length / 2 + along), math.floor(cy - width / 2), unit, width)
		else
			render2d.DrawRect(
				math.floor(cx + length / 2 - along - unit),
				math.floor(cy - width / 2),
				unit,
				width
			)
		end
	end
end

function BaseTheme:DrawAutoscrollChevron(name, center_x, center_y, icon_size, color, spread_x, spread_y)
	spread_x = (spread_x or 0) / 2
	spread_y = (spread_y or 0) / 2

	for pass = -1, 1, 2 do
		render2d.PushMatrix()
		render2d.Translate(
			center_x - icon_size / 2 + spread_x * pass,
			center_y - icon_size / 2 + spread_y * pass
		)
		self:DrawSVGIcon(name, Vec2(icon_size, icon_size), {size = icon_size, inset = 0, color = color})
		render2d.PopMatrix()
	end

	render2d.SetTexture(nil)
end

function BaseTheme:DrawAutoscrollMarker(size, vertical, horizontal)
	local w, h = size.x, size.y
	local color = self:GetColor("text")
	self:DrawBox(
		size,
		{
			fill = "surface",
			outline = "border_strong",
			outline_alpha = 1,
			radius = self:GetRadius("full"),
		}
	)
	local dot = math.max(2, math.floor(math.min(w, h) * 0.1))
	self:DrawBoxShape(
		(w - dot) / 2,
		(h - dot) / 2,
		dot,
		dot,
		{fill = color, radius = self:GetRadius("full")}
	)
	local both = vertical and horizontal
	local icon = math.floor(math.min(w, h) * (both and 0.36 or 0.46))
	local near = both and 0.2 or 0.25

	if vertical then
		self:DrawAutoscrollChevron("chevron_up", w / 2, h * near, icon, color, 0, 1)
		self:DrawAutoscrollChevron("chevron_down", w / 2, h * (1 - near), icon, color, 0, 1)
	end

	if horizontal then
		self:DrawAutoscrollChevron("chevron_left", w * near, h / 2, icon, color, 1, 0)
		self:DrawAutoscrollChevron("chevron_right", w * (1 - near), h / 2, icon, color, 1, 0)
	end
end

function BaseTheme:DrawScrollbarButton(size, direction, pressed, hovered)
	local color = self:GetColor("scrollbar"):Copy()
	color:SetAlpha(math.min(1, color.a * (pressed and 2.4 or hovered and 1.7 or 1)))
	self:DrawSurface(size, color, self:GetRadius("M"))
	self:DrawArrow(0, 0, size.x, size.y, direction, self:GetColor("text"))
end

function BaseTheme:DrawPost(pnl)
	local role = pnl.GetState and pnl:GetState("theme_role")
	local name = pnl.ThemeName or pnl.Name

	if role == "tree_drop_indicator" then
		return self:DrawDropIndicator(pnl.transform:GetSize(), pnl:GetState("drop_indicator_opts") or {})
	end

	if name == "frame" or name == "window_content" or name == "tooltip_overlay" then
		return self:DrawFramePost(pnl.transform:GetTotalSize(), self:GetEmphasis(pnl), pnl)
	elseif name == "text_edit" and pnl:GetState("editable") then
		return self:DrawFramePost(pnl.transform:GetTotalSize(), self:GetEmphasis(pnl), pnl)
	end
end

local ROLE_EMPHASIS = {
	window_header = 3,
	window_content = 3,
	tooltip_overlay = 2,
	text_edit = 1,
}

function BaseTheme:GetEmphasis(pnl)
	local override = pnl:GetState("emphasis")

	if override ~= nil then return override end

	return ROLE_EMPHASIS[pnl.ThemeName or pnl.Name] or 0
end

-- a window was made, or brought back from the dock when restored is true
function BaseTheme:OnWindowShown(window, restored) end

-- the user closes a window, done closes it. it can be called later, but always has to be. the window may still be there
-- after it, if it is only hidden or did not want to close
function BaseTheme:OnWindowClosing(window, done)
	done()
end

-- a window went to the dock, done hides it and can be called later
function BaseTheme:OnWindowMinimized(window, done)
	done()
end

-- a window was maximized, snapped to a side or restored from that, and was at this position with this size before
function BaseTheme:OnWindowMoved(window, position, size) end

-- before a whole tree of panels is drawn, for what is the same for all of them
function BaseTheme:OnDrawTree(root) end

function BaseTheme:OnEntityStateChanged(pnl, key, val)
	self:UpdateAnimations(pnl)
end

function BaseTheme:UpdateAnimations(pnl)
	local name = pnl.ThemeName or pnl.Name

	if name == "checkbox" then return self:UpdateCheckboxAnimations(pnl) end

	if name == "radio_button" then return self:UpdateCheckboxAnimations(pnl) end

	if name == "clickable" then return self:UpdateButtonAnimations(pnl) end

	if name == "slider" then return self:UpdateSliderAnimations(pnl) end
end

local dynamic_meta = {}
BaseTheme.DynamicMeta = dynamic_meta

function BaseTheme:OnEntitySetProperty(obj, key, val)
	if getmetatable(val) == dynamic_meta then
		return val[1](self, val[2], val[3], val[4]), val
	end

	if key == "Padding" then
		if type(val) == "string" then return Rect() + self:GetPadding(val) end
	elseif key == "Color" then
		if type(val) == "string" then return self:GetColor(val) end
	elseif key == "ChildGap" then
		if type(val) == "string" then return self:GetSize(val) end
	elseif
		(
			key == "Size" and
			obj.Is2D
		)
		or
		key == "IconSize" or
		key == "MinSize" or
		key == "MaxSize"
	then
		if type(val) == "string" then
			return Vec2() + self:GetSize(val)
		elseif type(val) == "number" then
			return Vec2() + val
		end
	elseif key == "Font" then
		if type(val) == "string" then
			local style, size = val:match("([^%s]+)%s*(.*)")

			if size == "" then size = nil end

			if not style or style == "" then style = "body" end

			if self:GetFontSizes()[style] and not self:GetFontStyles()[style] then
				size = style
				style = "body"
			end

			obj.theme_font_style = style

			if size then obj.theme_font_size = size end

			local font, size_val = self:GetFont(obj.theme_font_style, obj.theme_font_size)

			if font and obj.SetFontSize then obj:SetFontSize(size_val) end

			return font
		elseif type(val) == "table" and val.IsFont then
			if val.theme_style then
				obj.theme_font_style = val.theme_style
				obj.theme_font_size = val.theme_size
				local font, size_val = self:GetFont(val.theme_style, val.theme_size)

				if obj.SetFontSize then obj:SetFontSize(size_val) end

				return font, val
			end

			obj.theme_font_style = nil

			if obj.SetFontSize then obj:SetFontSize(val:GetSize()) end

			return val
		end
	elseif key == "FontSize" then
		local size_val

		if type(val) == "string" then
			obj.theme_font_size = val
			size_val = self:ResolveFontSize(val)
		else
			obj.theme_font_size = nil
			size_val = val
		end

		if obj.SetFont then
			local font = self:GetFont(obj.theme_font_style or "body", obj.theme_font_size or size_val)

			if font then obj:SetFont(font) end
		end

		return size_val
	end

	return val
end

return BaseTheme:Register()
