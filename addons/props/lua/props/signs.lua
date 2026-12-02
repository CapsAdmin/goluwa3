local ffi = require("ffi")
local Color = import("goluwa/structs/color.lua")
local crypto = import("goluwa/crypto.lua")
local fs = import("goluwa/filesystem/fs.lua")
local utf8 = import("goluwa/string/utf8.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local Polygon2D = import("goluwa/render2d/polygon_2d.lua")
local math2d = import("goluwa/render2d/math2d.lua")
local glyphs = import("goluwa/render2d/glyphs.lua")
local fonts = import("goluwa/render2d/fonts.lua")
local Material = import("goluwa/render3d/material/material.lua")
local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local Collision = import("lua/procedural/collision.lua")
local textures = import("lua/procedural/textures.lua")
local props = import("lua/props/props.lua")
local signs = {}
local MAX_TEXELS = 2048
local SUPERSAMPLE = 2
local HEIGHT_RANGE = 0.006
local CIRCLE_STEPS = 72
local CORNER_STEPS = 10
local sin, cos, pi, sqrt, floor = math.sin, math.cos, math.pi, math.sqrt, math.floor

local function circle(cx, cy, r)
	local out = {}

	for i = 0, CIRCLE_STEPS - 1 do
		local a = i / CIRCLE_STEPS * pi * 2
		out[#out + 1] = cx + cos(a) * r
		out[#out + 1] = cy + sin(a) * r
	end

	return out
end

local function regular(cx, cy, r, sides, rotation)
	local out = {}

	for i = 0, sides - 1 do
		local a = rotation + i / sides * pi * 2
		out[#out + 1] = cx + cos(a) * r
		out[#out + 1] = cy + sin(a) * r
	end

	return out
end

local function rounded_rect(cx, cy, w, h, r)
	local hw, hh = w / 2, h / 2

	if r <= 0 then
		return {cx - hw, cy - hh, cx + hw, cy - hh, cx + hw, cy + hh, cx - hw, cy + hh}
	end

	local out = {}

	for corner, c in ipairs{{1, -1}, {1, 1}, {-1, 1}, {-1, -1}} do
		local ox, oy = cx + c[1] * (hw - r), cy + c[2] * (hh - r)
		local start = (corner - 2) * pi / 2

		for i = 0, CORNER_STEPS do
			local a = start + i / CORNER_STEPS * pi / 2
			out[#out + 1] = ox + cos(a) * r
			out[#out + 1] = oy + sin(a) * r
		end
	end

	return out
end

local function plate_contour(config, inset)
	local w, h = config.size[1], config.size[2]
	local shape = config.shape

	if shape == "rect" then
		return rounded_rect(0, 0, w - inset * 2, h - inset * 2, math.max(config.radius - inset, 0))
	elseif shape == "circle" then
		return circle(0, 0, w / 2 - inset)
	elseif shape == "octagon" then
		return regular(0, 0, (w / 2 - inset) / cos(pi / 8), 8, pi / 8)
	elseif shape == "diamond" then
		return regular(0, 0, w / 2 - inset * sqrt(2), 4, 0)
	elseif shape == "triangle" or shape == "triangle_down" then
		local r = w / sqrt(3)
		local up = shape == "triangle" and 1 or -1
		return regular(0, -up * r / 4, r - inset * 2, 3, up * pi / 2)
	end

	error("unknown sign shape " .. tostring(shape))
end

local default_font

local function font_path(layer)
	default_font = default_font or fonts.GetDefaultSystemFontPath()
	return layer.font or default_font
end

local function text_contours(layer, out)
	local path = font_path(layer)
	local cap = glyphs.GetAscent(path)
	local scale = layer.size / cap
	local spacing = layer.spacing or 0
	local list = {}
	local advance = 0
	local i = 1

	while i <= #layer.text do
		local glyph = glyphs.GetGlyph(path, utf8.uint32(layer.text, i))

		if glyph then
			list[#list + 1] = {glyph, advance}
			advance = advance + glyph.x_advance + spacing
		end

		i = i + utf8.byte_length(layer.text, i)
	end

	advance = advance - spacing
	local squeeze = layer.fit and math.min(1, layer.fit / (advance * scale)) or 1
	local width = advance * scale * squeeze
	local align = layer.align or "center"
	local left = (layer.x or 0) - (align == "center" and width / 2 or align == "right" and width or 0)
	local top = (layer.y or 0) + layer.size / 2

	for _, entry in ipairs(list) do
		for _, contour in ipairs(entry[1].contours) do
			local c = {}

			for j = 1, #contour, 2 do
				c[j] = left + (entry[2] + contour[j]) * scale * squeeze
				c[j + 1] = top - contour[j + 1] * scale
			end

			out[#out + 1] = c
		end
	end
end

local function stroke(points, width, join)
	local scaled = {}

	-- stroked in tenths of a millimeter, StrokePolylines welds vertices closer than a thousandth of a unit
	for j = 1, #points do
		scaled[j] = points[j] * 10000
	end

	local contours = math2d.StrokePolylines({scaled}, width * 10000, "round", join or "round", 4)

	for _, c in ipairs(contours) do
		for j = 1, #c do
			c[j] = c[j] / 10000
		end
	end

	return contours
end

local function layer_contours(layer)
	local out = {}
	local x, y = layer.x or 0, layer.y or 0

	if layer.text then
		text_contours(layer, out)
	elseif layer.shape == "rect" then
		out[1] = rounded_rect(x, y, layer.w, layer.h, layer.radius or 0)
	elseif layer.shape == "circle" then
		out[1] = circle(x, y, layer.radius)
	elseif layer.shape == "ring" then
		out[1] = circle(x, y, layer.radius)
		out[2] = circle(x, y, layer.radius - layer.width)
	elseif layer.shape == "polygon" then
		local c = {}

		for i = 1, #layer.points, 2 do
			c[i], c[i + 1] = x + layer.points[i], y + layer.points[i + 1]
		end

		out[1] = c
	elseif layer.shape == "rects" then
		local r = layer.rects

		for i = 1, #r, 4 do
			out[#out + 1] = rounded_rect(x + r[i], y + r[i + 1], r[i + 2], r[i + 3], 0)
		end
	elseif layer.shape == "line" then
		local points = {}

		for i = 1, #layer.points, 2 do
			points[i], points[i + 1] = x + layer.points[i], y + layer.points[i + 1]
		end

		out = stroke(points, layer.width)
	elseif layer.shape == "arrow" then
		local l, t, hw, hl = layer.length, layer.width / 2, layer.head / 2, layer.head_length or layer.head
		local tail, neck, tip = x - l / 2, x + l / 2 - hl, x + l / 2
		out[1] = {
			tail,
			y - t,
			neck,
			y - t,
			neck,
			y - hw,
			tip,
			y,
			neck,
			y + hw,
			neck,
			y + t,
			tail,
			y + t,
		}
	else
		error("sign layer has no text or known shape")
	end

	if layer.angle then
		local a = math.rad(layer.angle)
		local c, s = cos(a), sin(a)

		for _, contour in ipairs(out) do
			for i = 1, #contour, 2 do
				local dx, dy = contour[i] - x, contour[i + 1] - y
				contour[i], contour[i + 1] = x + dx * c - dy * s, y + dx * s + dy * c
			end
		end
	end

	return out
end

local function contour_polygon(contours, scale_x, scale_y, frame)
	local pixels = {}

	for i, contour in ipairs(contours) do
		local p = {}

		for j = 1, #contour, 2 do
			p[j] = (contour[j] - frame.x) * scale_x
			p[j + 1] = (frame.y - contour[j + 1]) * scale_y
		end

		pixels[i] = p
	end

	local triangles = math2d.TriangulateContoursEvenOdd(pixels)

	if #triangles == 0 then return false end

	return Polygon2D.FromTriangleCoordinates(triangles)
end

local function layer_roughness(config, layer)
	return layer.roughness or config.roughness
end

local function texture_size(meters, density)
	return math.min(math.max(math.pow2ceil(meters * density), 64), MAX_TEXELS)
end

local function sign_paints(config, shapes, outlines)
	local paints = {}
	local glow, metallic = math.max(config.glow, 0), config.metallic

	local function add(contours, color, height, roughness, metal, emission, opacity)
		paints[#paints + 1] = {contours, color, height, roughness, metal, emission, opacity or 1}
		glow, metallic = math.max(glow, emission), math.max(metallic, metal)
	end

	if config.shape ~= "none" then
		local border = config.border

		if border then
			local field = border.indent or 0
			add(
				{plate_contour(config, border.margin)},
				border.color,
				border.height or 0,
				border.roughness or config.roughness,
				border.metallic or config.metallic,
				config.glow
			)
			add(
				{plate_contour(config, border.margin + border.width)},
				config.color,
				field,
				config.roughness,
				config.metallic,
				config.glow
			)

			if border.margin > 0 then
				add(
					{plate_contour(config, 0), plate_contour(config, border.margin)},
					config.color,
					field,
					config.roughness,
					config.metallic,
					config.glow
				)
			end
		else
			add(
				{plate_contour(config, 0)},
				config.color,
				0,
				config.roughness,
				config.metallic,
				config.glow
			)
		end
	end

	for i, layer in ipairs(config.layers) do
		local height = layer.mode == "emboss" and layer.depth or 0
		local roughness = layer_roughness(config, layer)
		local metal = layer.metallic or 0
		local emission = layer.emissive or 0
		local outline = layer.outline

		if outline then
			for _, band in ipairs(outlines[i]) do
				add(
					band,
					outline.color,
					outline.depth or height,
					outline.roughness or roughness,
					outline.metallic or metal,
					outline.emissive or emission,
					layer.opacity
				)
			end
		end

		add(shapes[i], layer.color, height, roughness, metal, emission, layer.opacity)
	end

	return paints, glow, metallic
end

local function draw_maps(paints, glow, metallic, frame, width, height)
	local big_w, big_h = width * SUPERSAMPLE, height * SUPERSAMPLE
	local scale_x, scale_y = big_w / frame.w, big_h / frame.h
	local count = width * height
	local maps = {}

	for i = 1, 8 do
		maps[i] = ffi.new("float[?]", count)
	end

	local samples = SUPERSAMPLE * SUPERSAMPLE
	local polys = {}

	for i, paint in ipairs(paints) do
		polys[i] = contour_polygon(paint[1], scale_x, scale_y, frame)
	end

	for pass = 1, metallic > 0 and 3 or 2 do
		local texture = render2d.DrawToTexture(big_w, big_h, function()
			for i, paint in ipairs(paints) do
				if pass == 1 then
					render2d.SetColor(paint[2][1], paint[2][2], paint[2][3], paint[7])
				elseif pass == 2 then
					render2d.SetColor(paint[3] / HEIGHT_RANGE, paint[4], glow > 0 and paint[6] / glow or 0, paint[7])
				else
					render2d.SetColor(paint[5], 0, 0, paint[7])
				end

				if polys[i] then polys[i]:Draw() end
			end
		end)
		local px = texture:Download():ToRGBA8()
		texture:Remove()
		local a_out, b_out, c_out = maps[pass == 1 and 1 or pass == 2 and 5 or 8],
		maps[pass == 1 and 2 or 6],
		maps[pass == 1 and 3 or 7]
		local alpha = maps[4]

		for y = 0, height - 1 do
			for x = 0, width - 1 do
				local r, g, b, a = 0, 0, 0, 0

				for sy = 0, SUPERSAMPLE - 1 do
					for sx = 0, SUPERSAMPLE - 1 do
						local o = ((y * SUPERSAMPLE + sy) * big_w + x * SUPERSAMPLE + sx) * 4
						r, g, b, a = r + px[o], g + px[o + 1], b + px[o + 2], a + px[o + 3]
					end
				end

				local i = y * width + x
				local inv = a > 0 and 255 / a or 0

				if pass == 3 then
					a_out[i] = r * inv
				else
					a_out[i], b_out[i], c_out[i] = r * inv, g * inv, b * inv
				end

				if pass == 1 then alpha[i] = a / (255 * samples) end
			end
		end
	end

	for _, poly in pairs(polys) do
		if poly then poly:Remove() end
	end

	for i = 0, count - 1 do
		maps[5][i] = maps[5][i] * HEIGHT_RANGE
	end

	return maps
end

local function blur(source, width, height, radius)
	local tmp, out = ffi.new("float[?]", width * height), ffi.new("float[?]", width * height)
	local norm = 1 / (radius * 2 + 1)

	for pass = 1, 2 do
		local from, to = pass == 1 and source or tmp, pass == 1 and tmp or out
		local lines, length = pass == 1 and height or width, pass == 1 and width or height
		local step = pass == 1 and 1 or width

		for line = 0, lines - 1 do
			local base = pass == 1 and line * width or line
			local sum = from[base] * (radius + 1)

			for k = 1, radius do
				sum = sum + from[base + math.min(k, length - 1) * step]
			end

			for k = 0, length - 1 do
				to[base + k * step] = sum * norm
				sum = sum + from[base + math.min(k + radius + 1, length - 1) * step] - from[base + math.max(k - radius, 0) * step]
			end
		end
	end

	return out
end

local function fill_uncovered(maps, width, height)
	local r, g, b, alpha = maps[1], maps[2], maps[3], maps[4]

	for pass = 1, 2 do
		local outer, inner = pass == 1 and height or width, pass == 1 and width or height

		for o = 0, outer - 1 do
			local last

			for dir = 1, 2 do
				last = nil

				for k = 0, inner - 1 do
					local n = dir == 1 and k or inner - 1 - k
					local i = pass == 1 and o * width + n or n * width + o

					if alpha[i] > 0.5 then
						last = i
					elseif last and alpha[i] == 0 then
						r[i], g[i], b[i] = r[last], g[last], b[last]
						alpha[i] = 0.001
					end
				end
			end
		end
	end
end

local function build_pixels(paints, glow, metallic, bevel_m, fade, frame, width, height)
	local maps = draw_maps(paints, glow, metallic, frame, width, height)
	fill_uncovered(maps, width, height)
	local count = width * height
	local meters_x, meters_y = frame.w / width, frame.h / height
	local bevel = math.max(1, floor(bevel_m / meters_x + 0.5))
	local heights = blur(maps[5], width, height, bevel)
	local wide = blur(maps[5], width, height, bevel * 4)
	local albedo, normal, roughness, emissive, metal = ffi.new("uint8_t[?]", count * 4),
	ffi.new("uint8_t[?]", count * 4),
	ffi.new("uint8_t[?]", count * 4),
	ffi.new("uint8_t[?]", count * 4),
	ffi.new("uint8_t[?]", count * 4)

	local function byte(v)
		return math.min(math.max(floor(v * 255 + 0.5), 0), 255)
	end

	for y = 0, height - 1 do
		for x = 0, width - 1 do
			local i = y * width + x
			local o = i * 4
			local r, g, b = maps[1][i] / 255, maps[2][i] / 255, maps[3][i] / 255
			local pale = (r + g + b) / 3 * 0.6 + 0.35
			r, g, b = r + (pale - r) * fade, g + (pale - g) * fade, b + (pale - b) * fade
			albedo[o], albedo[o + 1], albedo[o + 2], albedo[o + 3] = byte(r), byte(g), byte(b), 255
			local h = heights[i]
			local nx = (h - heights[y * width + math.min(x + 1, width - 1)]) / meters_x
			local ny = (h - heights[math.min(y + 1, height - 1) * width + x]) / meters_y
			local length = sqrt(nx * nx + ny * ny + 1)
			normal[o], normal[o + 1], normal[o + 2], normal[o + 3] = byte(nx / length * 0.5 + 0.5),
			byte(ny / length * 0.5 + 0.5),
			byte(1 / length * 0.5 + 0.5),
			255
			roughness[o], roughness[o + 1], roughness[o + 2], roughness[o + 3] = byte(maps[6][i] / 255), byte((wide[i] - h) / 0.002), 0, 255
			local e = maps[7][i] / 255

			if glow > 0 then
				emissive[o], emissive[o + 1], emissive[o + 2] = byte(math.linear_to_srgb(math.srgb_to_linear(r) * e)),
				byte(math.linear_to_srgb(math.srgb_to_linear(g) * e)),
				byte(math.linear_to_srgb(math.srgb_to_linear(b) * e))
			end

			emissive[o + 3] = 255
			metal[o], metal[o + 3] = byte(maps[8][i] / 255), 255
		end
	end

	return {
		albedo = albedo,
		normal = normal,
		roughness = roughness,
		emissive = emissive,
		metallic = metal,
	}
end

local function linear(c)
	return Color(math.srgb_to_linear(c[1]), math.srgb_to_linear(c[2]), math.srgb_to_linear(c[3]), 1)
end

local DRAW_SOURCES = {
	"addons/props/lua/props/signs.lua",
	"goluwa/render2d/render2d.lua",
	"goluwa/render2d/polygon_2d.lua",
	"goluwa/render2d/math2d.lua",
	"goluwa/render2d/glyphs.lua",
}
local source_version
local materials = {}

local function face_material(config, shapes, outlines, frame)
	local paints, glow, metallic = sign_paints(config, shapes, outlines)

	if not source_version then
		local text = {assert(fs.read_file(font_path({})))}

		for _, path in ipairs(DRAW_SOURCES) do
			text[#text + 1] = assert(fs.read_file(path))
		end

		source_version = crypto.SHA1(table.concat(text, "\0"))
	end

	local key = crypto.SHA1(
		source_version .. props.Serialize{
				shape = config.shape,
				size = config.size,
				radius = config.radius,
				color = config.color,
				roughness = config.roughness,
				metallic = config.metallic,
				material = config.material,
				glow = config.glow,
				border = config.border,
				bevel = config.bevel,
				density = config.density,
				fade = config.fade,
				layers = config.layers,
				font = font_path({}),
			}
	):gsub(".", function(c)
		return ("%02x"):format(c:byte())
	end)

	if materials[key] then return materials[key] end

	local width, height = texture_size(frame.w, config.density), texture_size(frame.h, config.density)
	local channels = {"albedo", "normal", "roughness"}

	if glow > 0 then channels[#channels + 1] = "emissive" end

	if metallic > 0 then channels[#channels + 1] = "metallic" end

	local maps = textures.Cache(
		"sign" .. key,
		channels,
		width,
		height,
		function()
			return build_pixels(paints, glow, metallic, config.bevel, config.fade, frame, width, height)
		end
	)
	local settings = {
		AlbedoTexture = maps.albedo,
		NormalTexture = maps.normal,
		RoughnessTexture = maps.roughness,
		MetallicMultiplier = 0,
		SurfaceType = "metal",
		Porosity = 0.4,
		Grime = 1,
		ChipColor = Color(0.55, 0.56, 0.58, 1),
		Chipping = 0.3,
		TextureCavity = 1,
	}

	if metallic > 0 then
		settings.MetallicTexture = maps.metallic
		settings.MetallicMultiplier = 1
	end

	for key, value in pairs(config.material) do
		settings[key] = value
	end

	if glow > 0 then
		settings.EmissiveTexture = maps.emissive
		settings.EmissiveTextureIsColor = true
		settings.EmissiveMultiplier = Color(1, 1, 1, glow)
	end

	local material = Material.New(settings)
	material:SetName("signs/" .. key)
	materials[key] = material
	return material
end

local function flat_material(color, roughness, metallic)
	local key = props.Serialize{color, roughness, metallic}

	if materials[key] then return materials[key] end

	local material = Material.New{
		Color = linear(color),
		Roughness = roughness,
		Metallic = metallic,
		SurfaceType = "metal",
		Porosity = 0.4,
		Grime = 1,
	}
	material:SetName("signs/flat_" .. key)
	materials[key] = material
	return material
end

local function closed_contour(contour)
	local closed = {}

	for j = 1, #contour do
		closed[j] = contour[j]
	end

	closed[#closed + 1], closed[#closed + 2] = contour[1], contour[2]
	return closed
end

local function outline_bands(contours, width)
	local bands = {}

	for i, contour in ipairs(contours) do
		bands[i] = stroke(closed_contour(contour), width * 2)
	end

	return bands
end

local function grown_contours(contours, width)
	local out = {}

	for i, contour in ipairs(contours) do
		local depth = 0

		for j, other in ipairs(contours) do
			if j ~= i and math2d.IsPointInPolygon(contour[1], contour[2], other) then
				depth = depth + 1
			end
		end

		local pick, pick_area

		for _, ring in ipairs(stroke(closed_contour(contour), width * 2, "miter")) do
			local area = math.abs(math2d.GetPolygonArea(ring))

			if not pick or (depth % 2 == 0) == (area > pick_area) then
				pick, pick_area = ring, area
			end
		end

		out[i] = pick
	end

	return out
end

local function frame_of(config, shapes, outlines)
	local x0, y0, x1, y1 = -config.size[1] / 2, -config.size[2] / 2, config.size[1] / 2, config.size[2] / 2
	local sets = {}

	for i, contours in ipairs(shapes) do
		sets[#sets + 1] = contours

		for _, band in ipairs(outlines[i]) do
			sets[#sets + 1] = band
		end
	end

	for _, contours in ipairs(sets) do
		for _, contour in ipairs(contours) do
			for j = 1, #contour, 2 do
				x0, x1 = math.min(x0, contour[j]), math.max(x1, contour[j])
				y0, y1 = math.min(y0, contour[j + 1]), math.max(y1, contour[j + 1])
			end
		end
	end

	return {x = x0, y = y1, w = x1 - x0, h = y1 - y0}
end

local function slab_contours(contours, frame)
	local uv = {}

	for i, contour in ipairs(contours) do
		local c = {}

		for j = 1, #contour, 2 do
			c[j] = (contour[j] - frame.x) / frame.w
			c[j + 1] = (frame.y - contour[j + 1]) / frame.h
		end

		uv[i] = c
	end

	local out = {}

	for _, shell in ipairs(math2d.GroupContoursEvenOdd(uv)) do
		local rings = {}

		for r, flat in ipairs{shell.points, unpack(shell.holes)} do
			local ring = {}

			for j = 1, #flat, 2 do
				ring[#ring + 1] = {flat[j], flat[j + 1]}
			end

			rings[r] = ring
		end

		out[#out + 1] = rings
	end

	return out
end

local function always()
	return true
end

function signs.Material(design)
	local config = props.Resolve("sign", design)
	local shapes, outlines = {}, {}

	for i, layer in ipairs(config.layers) do
		shapes[i] = layer_contours(layer)
		outlines[i] = layer.outline and outline_bands(shapes[i], layer.outline.width) or {}
	end

	local frame = frame_of(config, shapes, outlines)
	return face_material(config, shapes, outlines, frame), frame
end

function signs.Checker(width, height, inset, rows, cell, on, off)
	local w, h = width - inset * 2, height - inset * 2
	local columns, lines = math.floor(w / cell + 0.5), math.floor(h / cell + 0.5)
	local cw, ch = w / columns, h / lines
	local lit, dark = {}, {}

	for i = 0, columns - 1 do
		for j = 0, lines - 1 do
			if i < rows or j < rows or i >= columns - rows or j >= lines - rows then
				local list = (i + j) % 2 == 0 and lit or dark
				list[#list + 1] = -w / 2 + (i + 0.5) * cw
				list[#list + 1] = -h / 2 + (j + 0.5) * ch
				list[#list + 1] = cw
				list[#list + 1] = ch
			end
		end
	end

	on.shape, on.rects = "rects", lit
	off.shape, off.rects = "rects", dark
	return off, on
end

props.AddGenerator(
	"sign",
	{
		category = "signs",
		defaults = {
			age = 0,
			shape = "rect",
			size = {0.6, 0.2},
			radius = 0,
			thickness = 0.003,
			color = {1, 1, 1},
			roughness = 0.45,
			metallic = 0,
			material = {},
			glow = 0,
			border = false,
			bevel = 0.0015,
			density = 1024,
			fade = 0,
			layers = {},
			back_material = "aluminium_white",
			post = 0,
			post_radius = 0.03,
			post_material = "metal_steel",
			post_stripes = false,
		},
		build = function(config)
			local w, h = config.size[1], config.size[2]
			local plated = config.shape ~= "none"
			local center_y = config.post > 0 and config.post or 0
			local base_z = config.post > 0 and config.post_radius + 0.01 or 0
			local front_z = plated and base_z + config.thickness or base_z
			local shapes = {}
			local outlines = {}

			for i, layer in ipairs(config.layers) do
				shapes[i] = layer_contours(layer)
				outlines[i] = layer.outline and outline_bands(shapes[i], layer.outline.width) or {}
			end

			local frame = frame_of(config, shapes, outlines)
			local face = MeshBuilder.New()
			local back = MeshBuilder.New()
			local sides = {}
			local relief = 0
			local collision = Collision.New()

			local function map_at(z)
				return function(u, v, w_)
					return frame.x + u * frame.w, center_y + frame.y - v * frame.h, z + w_
				end
			end

			if plated then
				for _, rings in ipairs(slab_contours({plate_contour(config, 0)}, frame)) do
					face:Slab(rings, config.thickness, map_at(base_z), 1, {joined = always, start_cap = false})
					back:Slab(rings, config.thickness, map_at(base_z), 1, {end_cap = false})
				end

				collision:Box(0, center_y, base_z + config.thickness / 2, w, h, config.thickness)
			end

			for i, layer in ipairs(config.layers) do
				if layer.mode == "extrude" then
					local side_color = layer.side or layer.color
					local side_roughness = layer.side_roughness or layer_roughness(config, layer)
					local side_metallic = layer.side_metallic or layer.metallic or 0
					local key = props.Serialize{side_color, side_roughness, side_metallic}
					sides[key] = sides[key] or
						{
							mesh = MeshBuilder.New(),
							material = flat_material(side_color, side_roughness, side_metallic),
						}
					local solid = layer.outline and grown_contours(shapes[i], layer.outline.width) or shapes[i]

					for _, rings in ipairs(slab_contours(solid, frame)) do
						face:Slab(rings, layer.depth, map_at(front_z), 1, {joined = always, start_cap = false})
						sides[key].mesh:Slab(rings, layer.depth, map_at(front_z), 1, {start_cap = false, end_cap = false})
					end

					relief = math.max(relief, layer.depth)
				end
			end

			if not plated and relief > 0 then
				collision:Box(
					frame.x + frame.w / 2,
					center_y + frame.y - frame.h / 2,
					front_z + relief / 2,
					frame.w,
					frame.h,
					relief
				)
			end

			local parts = {}

			if not face:IsEmpty() then
				parts[#parts + 1] = {
					mesh = face:Build{name = "props_sign", static = true},
					material = face_material(config, shapes, outlines, frame),
				}
			end

			if not back:IsEmpty() then
				parts[#parts + 1] = {
					mesh = back:Build{name = "props_sign_back", static = true},
					material = props.GetMaterial(config.back_material, config.age),
				}
			end

			for _, side in pairs(sides) do
				parts[#parts + 1] = {
					mesh = side.mesh:Build{name = "props_sign_sides", static = true},
					material = side.material,
				}
			end

			if config.post > 0 then
				local post = MeshBuilder.New()
				local top = center_y + h / 2 + 0.05
				local r = config.post_radius
				local stripes = config.post_stripes
				local band = stripes and stripes[2] or top
				local second = stripes and MeshBuilder.New()
				local k = 0

				for y = 0, top - 1e-3, band do
					local builder = (stripes and k % 2 == 1) and second or post
					builder:Tube(
						{{0, y, 0, r, 0, 0, 1}, {0, math.min(y + band, top), 0, r, 0, 0, 1}},
						{sides = 14, u_repeat = 1, v_length = 0.5, cap = y + band >= top}
					)
					k = k + 1
				end

				if second then
					parts[#parts + 1] = {
						mesh = second:Build{name = "props_sign_post_stripes", static = true},
						material = props.GetMaterial(stripes[1], config.age),
					}
				end

				for _, y in ipairs{center_y - h / 3, center_y + h / 3} do
					post:Box(0, y, base_z / 2, r * 1.2, 0.03, base_z, 0.002, 0.5)
				end

				parts[#parts + 1] = {
					mesh = post:Build{name = "props_sign_post", static = true},
					material = props.GetMaterial(config.post_material, config.age),
				}
				collision:Tube({0, 0, 0}, {0, top, 0}, r)
			end

			parts.physics = collision:Build{MotionType = "static", Friction = 0.6, SurfaceType = "metal"}
			return parts
		end,
	}
)
return signs
