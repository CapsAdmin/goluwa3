local render2d = import("goluwa/render2d/render2d.lua")
local Texture = import("goluwa/render/texture.lua")
local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local render = import("goluwa/render/render.lua")

function render2d.CreateGradient(config)
	local width = config.width or 256
	local height = config.height or 1
	local mode = config.mode or "linear"
	local stops = config.stops or {}

	for i, stop in ipairs(stops) do
		stop.pos = stop.pos or i - 1
	end

	local dither_amount = config.dither

	if dither_amount == nil then dither_amount = 0.5 end

	local dithered = dither_amount ~= false
	local tex = Texture.New{
		width = width,
		height = height,
		name = string.format("render2d %s gradient %dx%d", mode, width, height),
		srgb = config.srgb,
		mip_map_levels = config.mip_map_levels or 1,
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = config.repeat_texture and "repeat" or "clamp_to_edge",
			wrap_t = config.repeat_texture and "repeat" or "clamp_to_edge",
		},
	}
	local glsl

	if mode == "linear" then
		local angle = config.angle or 0
		local rad = math.rad(angle)
		local s, c = math.sin(rad), math.cos(rad)
		glsl = [[
				float2 dir = float2(]] .. s .. [[, ]] .. -c .. [[);
				float t = dot(uv - 0.5, dir) + 0.5;
				t = clamp(t, 0.0, 1.0);
			]]
	elseif mode == "radial" then
		glsl = [[
				float t = distance(uv, float2(0.5)) * 2.0;
				t = clamp(t, 0.0, 1.0);
			]]
	end

	table.sort(stops, function(a, b)
		return a.pos < b.pos
	end)

	local ramp = "float4 res = float4(0.0);\n"

	if #stops == 0 then
		ramp = ramp .. "res = float4(1.0);\n"
	elseif #stops == 1 then
		local c = stops[1].color
		ramp = ramp .. "res = float4(" .. c.r .. "," .. c.g .. "," .. c.b .. "," .. c.a .. ");\n"
	elseif #stops == 2 then
		local s1, s2 = stops[1], stops[2]
		local mix_code = "res = lerp(float4(" .. s1.color.r .. "," .. s1.color.g .. "," .. s1.color.b .. "," .. s1.color.a .. "), float4(" .. s2.color.r .. "," .. s2.color.g .. "," .. s2.color.b .. "," .. s2.color.a .. "), clamp((t - " .. s1.pos .. ") / (" .. s2.pos .. " - " .. s1.pos .. "), 0.0, 1.0));\n"
		ramp = ramp .. mix_code
	else
		for i = 1, #stops - 1 do
			local s1 = stops[i]
			local s2 = stops[i + 1]
			local cond = (i == 1) and "t <= " .. s2.pos or "t > " .. s1.pos .. " && t <= " .. s2.pos

			if i == #stops - 1 then cond = "t > " .. s1.pos end

			ramp = ramp .. "if (" .. cond .. ") {\n"
			ramp = ramp .. "  float fac = clamp((t - " .. s1.pos .. ") / (" .. s2.pos .. " - " .. s1.pos .. "), 0.0, 1.0);\n"
			ramp = ramp .. "  res = lerp(float4(" .. s1.color.r .. "," .. s1.color.g .. "," .. s1.color.b .. "," .. s1.color.a .. "), float4(" .. s2.color.r .. "," .. s2.color.g .. "," .. s2.color.b .. "," .. s2.color.a .. "), fac);\n"
			ramp = ramp .. "}\n"
		end
	end

	local flat = true

	if #stops > 1 then
		local first = stops[1].color

		for i = 2, #stops do
			local c = stops[i].color

			if c.r ~= first.r or c.g ~= first.g or c.b ~= first.b or c.a ~= first.a then
				flat = false

				break
			end
		end
	end

	if dithered and not flat then
		ramp = ramp .. string.format(
				[[
				{
					float dth = frac(sin(dot(SHADE_PIXEL, float2(12.9898, 78.233))) * 43758.5453);
					res.rgb += (dth - 0.5) * (%.9f / 255.0);
					res.rgb = clamp(res.rgb, float3(0.0), float3(1.0));
				}
				return res;
			]],
				dither_amount
			)
	else
		ramp = ramp .. "return res;"
	end

	tex:Shade(glsl .. "\n" .. ramp)
	return tex
end

function render2d.DrawTriangle(x, y, w, h, a)
	render2d.triangle_mesh = render2d.triangle_mesh or
		render2d.CreateMesh{
			{
				pos = Vec3(-0.5, -0.5, 0),
				uv = Vec2(0, 0),
				sample_uv = Vec2(0, 0),
				color = Color(1, 1, 1, 1),
			},
			{
				pos = Vec3(0.5, 0.5, 0),
				uv = Vec2(1, 1),
				sample_uv = Vec2(1, 1),
				color = Color(1, 1, 1, 1),
			},
			{
				pos = Vec3(-0.5, 0.5, 0),
				uv = Vec2(0, 1),
				sample_uv = Vec2(0, 1),
				color = Color(1, 1, 1, 1),
			},
		}
	render2d.BindMesh(render2d.triangle_mesh)
	render2d.PushMatrix()

	if x and y then render2d.Translate(x, y) end

	if a then render2d.Rotate(a) end

	if w and h then render2d.Scale(w, h) end

	local cmd = render.GetCommandBuffer()
	render2d.UploadConstants(w, h)
	render2d.triangle_mesh:Draw(cmd, 3)
	render2d.PopMatrix()
end

function render2d.ScaleAround(sx, sy, ox, oy)
	render2d.Translatef(ox, oy)
	render2d.Scalef(sx, sy)
	render2d.Translatef(-ox, -oy)
end

function render2d.DrawFilledCircle(x, y, radius)
	render2d.PushBorderRadius(radius)
	render2d.DrawRect(x - radius, y - radius, radius * 2, radius * 2)
	render2d.PopBorderRadius()
end

function render2d.DrawRoundedRect(x, y, w, h, amt)
	if amt > 0 then render2d.PushBorderRadius(amt or 16) end

	render2d.DrawRect(x, y, w, h)

	if amt > 0 then render2d.PopBorderRadius() end
end

function render2d.DrawOutlinedRect(x, y, w, h, thickness, radius, r, g, b, a)
	if r then render2d.PushColor(r, g, b, a) end

	render2d.PushOutlineWidth(-(thickness or 1))
	render2d.PushBorderRadius(radius or 0)
	render2d.DrawRect(x, y, w, h)
	render2d.PopBorderRadius()
	render2d.PopOutlineWidth()

	if r then render2d.PopColor() end
end

function render2d.DrawLine(x1, y1, x2, y2, w, skip_tex, ox, oy)
	w = w or 1

	if not skip_tex then render2d.SetTexture() end

	local dx, dy = x2 - x1, y2 - y1
	local ang = math.atan2(dx, dy)
	local dst = math.sqrt((dx * dx) + (dy * dy))
	ox = ox or (w * 0.5)
	oy = oy or 0
	render2d.DrawRect(x1, y1, w, dst, -ang, ox, oy)
end

function render2d.DrawTextHalo(font, text, x, y, style, spacing)
	local glow = style.glow
	render2d.PushColor(glow.r, glow.g, glow.b, glow.a)
	render2d.PushSDFSoftness(style.glow_softness)
	render2d.PushOutlineWidth(style.outline_width + style.glow_spread)
	font:DrawText(text, x, y, spacing)
	render2d.PopOutlineWidth()
	render2d.PopSDFSoftness()
	render2d.PopColor()
	local outline = style.outline
	render2d.PushColor(outline.r, outline.g, outline.b, outline.a)
	render2d.PushOutlineWidth(style.outline_width)
	font:DrawText(text, x, y, spacing)
	render2d.PopOutlineWidth()
	render2d.PopColor()
end

function render2d.DrawCircle(x, y, radius, width, resolution)
	resolution = resolution or 16
	local spacing = (resolution / radius) - 0.2

	for i = 0, resolution do
		local i1 = ((i + 0) / resolution) * math.pi * 2
		local i2 = ((i + 1 + spacing) / resolution) * math.pi * 2
		render2d.DrawLine(
			x + math.sin(i1) * radius,
			y + math.cos(i1) * radius,
			x + math.sin(i2) * radius,
			y + math.cos(i2) * radius,
			width
		)
	end
end

do
	function render2d.PushTransform(tbl, w, h)
		local x = tbl.x or 0
		local y = tbl.y or 0
		w = w or tbl.w
		h = h or tbl.h
		render2d.PushWorldMatrix()
		render2d.Translatef(x + w / 2, y + h / 2)

		if tbl.scale or tbl.scale_x or tbl.scale_y then
			local sx = tbl.scale_x or tbl.scale or 1
			local sy = tbl.scale_y or sx
			render2d.Scalef(sx, sy)
		end

		if tbl.angle then render2d.Rotate(tbl.angle) end

		if tbl.skew_x or tbl.skew_y then
			local skew_x = math.tan(math.rad(tbl.skew_x or 0))
			local skew_y = math.tan(math.rad(tbl.skew_y or 0))
			render2d.Shear(skew_x, skew_y)
		end

		if tbl.render_x or tbl.render_y then
			render2d.Translatef(tbl.render_x or 0, tbl.render_y or 0)
		end

		render2d.Translatef(-(x + w / 2), -(y + h / 2))
	end

	render2d.PopTransform = render2d.PopWorldMatrix
end

local fonts = import("goluwa/render2d/fonts.lua")
local Color = import("goluwa/structs/color.lua")
local text = {}
local font_cache = {}
local default_foreground_color = Color(1, 1, 1, 1)
local default_background_color = Color(0, 0, 0, 1)
local default_sdf_softness = 0.5
local hsv_cache = {}

local function get_font(font_name, size, weight)
	if not font_cache[font_name] then font_cache[font_name] = {} end

	if not font_cache[font_name][size] then font_cache[font_name][size] = {} end

	if not font_cache[font_name][size][weight] then
		local config = {
			Size = size,
			Weight = weight,
			Mode = "msdf",
		}

		if font_name:ends_with(".ttf") then
			config.Path = font_name
		else
			config.Name = font_name
		end

		font_cache[font_name][size][weight] = fonts.New(config)
	end

	return font_cache[font_name][size][weight]
end

local function compute_auto_background(fg)
	local r = math.floor(fg.r * 255 + 0.5)
	local g = math.floor(fg.g * 255 + 0.5)
	local b = math.floor(fg.b * 255 + 0.5)

	if not hsv_cache[r] then hsv_cache[r] = {} end

	if not hsv_cache[r][g] then hsv_cache[r][g] = {} end

	if hsv_cache[r][g][b] then return hsv_cache[r][g][b] end

	local h, s, v = fg:GetHSV()
	local v2 = v
	s = s * 0.5
	v = v * 0.5
	v = 1.0 - v

	if math.abs(v - v2) < 0.1 then v = v - 0.25 end

	local bg = Color.FromHSV(h, s, math.max(v, 0))
	hsv_cache[r][g][b] = bg
	return bg
end

local function draw_shape_pass(geo, p)
	local x = p.x or geo.x or 0
	local y = p.y or geo.y or 0
	local w = p.w or geo.w
	local h = p.h or geo.h
	local blend = p.blend

	if blend == nil then blend = geo.blend end

	if blend then render2d.PushBlendPreset(blend) end

	local texture = p.texture

	if texture == nil then texture = geo.texture end

	if texture ~= nil then
		render2d.PushTexture(texture == false and nil or texture)
	end

	local radius = p.border_radius

	if radius == nil then radius = geo.border_radius end

	local clamp = p.clamp_border_radius

	if clamp == nil then clamp = geo.clamp_border_radius end

	if radius then
		if clamp == false then render2d.PushClampBorderRadius(false) end

		render2d.PushBorderRadius(radius)
	end

	local outline_width = p ~= geo and p.outline_width or nil

	if outline_width and outline_width ~= 0 then
		render2d.PushOutlineWidth(outline_width)
	end

	local softness = p.sdf_softness

	if softness == nil then softness = geo.sdf_softness or default_sdf_softness end

	render2d.PushSDFSoftness(softness)
	local color_uv = p.color_uv

	if color_uv == nil then color_uv = geo.color_uv end

	if color_uv then
		render2d.PushColorUV(color_uv.x, color_uv.y, color_uv.w, color_uv.h, color_uv.r)
	end

	local color = p.color

	if color == nil then color = geo.color end

	local alpha = p.alpha

	if alpha == nil then alpha = geo.alpha end

	if color then
		render2d.SetColor(color.r, color.g, color.b, (alpha or 1) * color.a)
	elseif alpha and alpha ~= 1 then
		local r, g, b, a = render2d.GetColor()
		render2d.SetColor(r, g, b, a * alpha)
	end

	if p.int or geo.int then
		render2d.DrawRect(x, y, w, h)
	else
		render2d.DrawRectf(x, y, w, h)
	end

	if color_uv then render2d.PopColorUV() end

	render2d.PopSDFSoftness()

	if outline_width and outline_width ~= 0 then render2d.PopOutlineWidth() end

	if radius then
		render2d.PopBorderRadius()

		if clamp == false then render2d.PopClampBorderRadius() end
	end

	if texture ~= nil then render2d.PopTexture() end

	if blend then render2d.PopBlendMode() end
end

function render2d.DrawShape(tbl)
	local x = tbl.x or 0
	local y = tbl.y or 0
	local w = tbl.w
	local h = tbl.h
	local has_transform = tbl.scale or
		tbl.scale_x or
		tbl.scale_y or
		tbl.angle or
		tbl.skew_x or
		tbl.skew_y or
		tbl.render_x or
		tbl.render_y

	if has_transform then render2d.PushTransform(tbl, w, h) end

	local shape = tbl.shape or "none"
	render2d.PushShapeMode(shape)
	render2d.PushColorUV()

	if tbl.shadow or tbl.shadow_x or tbl.shadow_y then
		local shadow_color = tbl.shadow_color

		if shadow_color == true then
			shadow_color = compute_auto_background(tbl.color or default_foreground_color)
		elseif shadow_color == nil then
			shadow_color = default_background_color
		end

		local sx = tbl.shadow_x
		local sy = tbl.shadow_y

		if type(sx) ~= "number" then sx = 2 end

		if type(sy) ~= "number" then sy = 2 end

		local shadow_alpha = shadow_color.a * (
				shadow_color.a * shadow_color.a
			) * 0.67 * (
				tbl.blur_intensity or
				1
			)
		render2d.PushSDFSoftness(tbl.shadow_softness or default_sdf_softness)

		if tbl.border_radius then
			if tbl.clamp_border_radius == false then
				render2d.PushClampBorderRadius(false)
			end

			render2d.PushBorderRadius(tbl.border_radius)
		end

		if tbl.texture then render2d.PushTexture(tbl.texture) end

		render2d.SetColor(shadow_color.r, shadow_color.g, shadow_color.b, shadow_alpha)

		if tbl.int then
			render2d.DrawRect(x + sx, y + sy, w, h)
		else
			render2d.DrawRectf(x + sx, y + sy, w, h)
		end

		if tbl.texture then render2d.PopTexture() end

		if tbl.border_radius then
			render2d.PopBorderRadius()

			if tbl.clamp_border_radius == false then render2d.PopClampBorderRadius() end
		end

		render2d.PopSDFSoftness()
	end

	if tbl.layers then
		for _, layer in ipairs(tbl.layers) do
			draw_shape_pass(tbl, layer)
		end
	else
		draw_shape_pass(tbl, tbl)
		local outline_width = tbl.outline_width

		if outline_width and outline_width ~= 0 then
			local outline_color = tbl.outline_color or tbl.color or default_foreground_color
			render2d.PushSDFSoftness(tbl.outline_softness or default_sdf_softness)

			if tbl.border_radius then
				if tbl.clamp_border_radius == false then
					render2d.PushClampBorderRadius(false)
				end

				render2d.PushBorderRadius(tbl.border_radius)
			end

			render2d.PushOutlineWidth(outline_width)
			render2d.SetColor(
				outline_color.r,
				outline_color.g,
				outline_color.b,
				(tbl.outline_alpha or 1) * outline_color.a
			)

			if tbl.int then
				render2d.DrawRect(x, y, w, h)
			else
				render2d.DrawRectf(x, y, w, h)
			end

			render2d.PopOutlineWidth()

			if tbl.border_radius then
				render2d.PopBorderRadius()

				if tbl.clamp_border_radius == false then render2d.PopClampBorderRadius() end
			end

			render2d.PopSDFSoftness()
		end
	end

	render2d.PopColorUV()
	render2d.PopShapeMode()

	if has_transform then render2d.PopTransform() end
end

function render2d.DrawBox(x, y, w, h, radius, fill, outline, outline_width)
	render2d.PushShapeMode("none")
	render2d.PushColorUV()
	render2d.PushTexture(nil)
	render2d.PushBorderRadius(radius)
	render2d.PushSDFSoftness(default_sdf_softness)

	if fill then
		render2d.SetColor(fill.r, fill.g, fill.b, fill.a)
		render2d.DrawRectf(x, y, w, h)
	end

	if outline then
		render2d.PushOutlineWidth(outline_width)
		render2d.SetColor(outline.r, outline.g, outline.b, outline.a)
		render2d.DrawRectf(x, y, w, h)
		render2d.PopOutlineWidth()
	end

	render2d.PopSDFSoftness()
	render2d.PopBorderRadius()
	render2d.PopTexture()
	render2d.PopColorUV()
	render2d.PopShapeMode()
end

function render2d.DrawTextureCover(texture, x, y, w, h, radius, r, g, b, a, flip_y, crop)
	local texture_width, texture_height = texture:GetWidth(), texture:GetHeight()
	local crop_x1, crop_y1, crop_x2, crop_y2 = 0, 0, 1, 1

	if crop then
		crop_x1, crop_y1, crop_x2, crop_y2 = crop[1], crop[2], crop[3], crop[4]
	end

	local scale = math.max(
		w / ((crop_x2 - crop_x1) * texture_width),
		h / ((crop_y2 - crop_y1) * texture_height)
	)
	local u = w / (texture_width * scale)
	local v = h / (texture_height * scale)
	local center_x, center_y = (crop_x1 + crop_x2) / 2, (crop_y1 + crop_y2) / 2
	render2d.PushShapeMode("none")
	local v1, v2 = 1 - (center_y + v / 2), 1 - (center_y - v / 2)

	if flip_y then v1, v2 = center_y + v / 2, center_y - v / 2 end

	render2d.PushColorUV(center_x - u / 2, v1, center_x + u / 2, v2)
	render2d.PushTexture(texture)
	render2d.PushBorderRadius(radius)
	render2d.PushSDFSoftness(default_sdf_softness)
	render2d.SetColor(r or 1, g or 1, b or 1, a or 1)
	render2d.DrawRectf(x, y, w, h)
	render2d.PopSDFSoftness()
	render2d.PopBorderRadius()
	render2d.PopTexture()
	render2d.PopColorUV()
	render2d.PopShapeMode()
end

do
	local src_x, src_y, dst_x, dst_y = {}, {}, {}, {}

	-- textures are stored bottom-up, so v is flipped here
	function render2d.DrawNinePatch(texture, sx, sy, sw, sh, left, top, right, bottom, x, y, w, h)
		local size = texture:GetSize()
		local tw, th = size.x, size.y
		local near_x, far_x, near_y, far_y = left, right, top, bottom

		if w < left + right then
			local k = w / (left + right)
			near_x, far_x = left * k, right * k
		end

		if h < top + bottom then
			local k = h / (top + bottom)
			near_y, far_y = top * k, bottom * k
		end

		src_x[1], src_x[2], src_x[3], src_x[4] = sx, sx + left, sx + sw - right, sx + sw
		dst_x[1], dst_x[2], dst_x[3], dst_x[4] = x, x + near_x, x + w - far_x, x + w
		src_y[1], src_y[2], src_y[3], src_y[4] = sy, sy + top, sy + sh - bottom, sy + sh
		dst_y[1], dst_y[2], dst_y[3], dst_y[4] = y, y + near_y, y + h - far_y, y + h
		render2d.PushTexture(texture)
		render2d.PushSDFSoftness(0)
		render2d.PushMargin(0)

		for row = 1, 3 do
			local dy1, dy2 = dst_y[row], dst_y[row + 1]

			if dy2 > dy1 then
				for col = 1, 3 do
					local dx1, dx2 = dst_x[col], dst_x[col + 1]

					if dx2 > dx1 and src_x[col + 1] > src_x[col] and src_y[row + 1] > src_y[row] then
						render2d.PushColorUV(
							src_x[col] / tw,
							1 - src_y[row + 1] / th,
							src_x[col + 1] / tw,
							1 - src_y[row] / th
						)
						render2d.DrawRectf(dx1, dy1, dx2 - dx1, dy2 - dy1)
						render2d.PopColorUV()
					end
				end
			end
		end

		render2d.PopMargin()
		render2d.PopSDFSoftness()
		render2d.PopTexture()
	end
end

do
	local default_font_name = fonts.GetDefaultSystemFontPath()

	function render2d.GetTextSize(text, font_name, size, weight, _softness)
		font_name = font_name or default_font_name
		size = size or 14
		weight = weight or 0
		local font = get_font(font_name, size, weight)
		local w, h = font:GetTextSize(text)
		return w, h
	end

	-- how far a line reaches above and below its baseline. the height of GetTextSize ends at the last baseline
	function render2d.GetTextMetrics(font_name, size, weight)
		local font = get_font(font_name or default_font_name, size or 14, weight or 0)
		return font:GetAscent(), font:GetDescent()
	end

	function render2d.DrawText(tbl)
		local text = tbl.text or ""
		local x = tbl.x or 0
		local y = tbl.y or 0
		local font_name = tbl.font or default_font_name
		local size = tbl.size or 14
		local weight = tbl.weight or 0
		local softness = tbl.softness or 1
		local foreground_color = tbl.foreground_color or default_foreground_color
		local background_color = tbl.background_color or default_background_color
		local alpha = (tbl.alpha or 1) * foreground_color.a

		if background_color == true then
			background_color = compute_auto_background(foreground_color)

			if not tbl.softness then softness = 4 end
		end

		background_color = background_color or default_background_color
		local font = get_font(font_name, size, weight)
		local w, h = font:GetTextSize(text)
		local align_x = tbl.align_x
		local align_y = tbl.align_y
		local spacing = tbl.spacing
		local outline_width = tbl.outline_width
		local outline_color = tbl.outline_color or Color(0, 0, 0, 1)
		local has_transform = tbl.scale_x or
			tbl.scale_y or
			tbl.scale or
			tbl.angle or
			tbl.skew_x or
			tbl.skew_y or
			tbl.render_x or
			tbl.render_y

		if has_transform then render2d.PushTransform(tbl, w, h) end

		if tbl.shadow_x or tbl.shadow_y then
			local shadow_color = tbl.shadow_color or Color(0, 0, 0, 1)
			local sx = tbl.shadow_x or tbl.shadow_y or 2
			local sy = tbl.shadow_y or tbl.shadow_x or 2
			render2d.PushColor(shadow_color.r, shadow_color.g, shadow_color.b, shadow_color.a)
			render2d.PushSDFSoftness(tbl.shadow_softness or 2)
			font:DrawText(text, x + sx, y + sy, spacing, align_x, align_y)
			render2d.PopSDFSoftness()
			render2d.PopColor()
		end

		if softness > 0 then
			local bg_alpha = background_color.a * (alpha ^ 2) * 0.67
			render2d.PushColor(
				background_color.r,
				background_color.g,
				background_color.b,
				bg_alpha * (tbl.blur_intensity or 1)
			)
			render2d.PushSDFSoftness(softness)
			font:DrawText(text, x, y, spacing, align_x, align_y)
			render2d.PopSDFSoftness()
			render2d.PopColor()
		end

		if outline_width then
			render2d.PushColor(outline_color.r, outline_color.g, outline_color.b, outline_color.a * alpha)
			render2d.PushOutlineWidth(outline_width)
			font:DrawText(text, x, y, spacing, align_x, align_y)
			render2d.PopOutlineWidth()
			render2d.PopColor()
		end

		render2d.PushColor(foreground_color.r, foreground_color.g, foreground_color.b, alpha)
		font:DrawText(text, x, y, spacing, align_x, align_y)
		render2d.PopColor()

		if has_transform then render2d.PopTransform() end

		return w, h
	end

	return text
end
