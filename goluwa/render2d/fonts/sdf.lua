local render2d = import("goluwa/render2d/render2d.lua")
local msdf = import("goluwa/render2d/msdf.lua")
local render = import("goluwa/render/render.lua")
local objects = import("goluwa/objects/objects.lua")
local META = objects.CreateTemplate("sdf_font")
META.Base = import("goluwa/render2d/fonts/base.lua")
META:GetSet("TabWidthMultiplier", 4)
META:IsSet("MSDF", true)
META:GetSet("Aliased", false)

function META:GetFieldScale()
	if self.Size <= 24 then return 4 end

	if self.Size <= 48 then return 2 end

	return 1
end

function META.New(font_path, msdf_flag)
	local self = META:CreateObject()
	self:SetMSDF(msdf_flag)
	self:Initialize(font_path)
	return self
end

function META:GetEffectiveSpread()
	return math.max(2, math.ceil(self.Size / 4) * 4)
end

local function lerp(a, b, t)
	return {x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t}
end

local function flatten_quad(p0, c, p1, out, steps)
	steps = steps or 8

	for i = 1, steps do
		local t = i / steps
		local a = lerp(p0, c, t)
		local b = lerp(c, p1, t)
		local pt = lerp(a, b, t)
		out[#out + 1] = pt
	end
end

local function flatten_contour(raw_contour, curve_steps)
	local n = #raw_contour

	if n == 0 then return {} end

	local start = 1

	for i = 1, n do
		if raw_contour[i].on_curve then
			start = i

			break
		end
	end

	local ordered = {}

	for i = 0, n - 1 do
		ordered[#ordered + 1] = raw_contour[((start - 1 + i) % n) + 1]
	end

	if not ordered[1].on_curve then
		local mid = lerp(ordered[n], ordered[1], 0.5)
		table.insert(ordered, 1, {x = mid.x, y = mid.y, on_curve = true})
		n = n + 1
	end

	local poly = {}
	poly[#poly + 1] = {x = ordered[1].x, y = ordered[1].y}
	local i = 2

	while i <= n + 1 do
		local cur = ordered[((i - 1) % n) + 1]

		if cur.on_curve then
			poly[#poly + 1] = {x = cur.x, y = cur.y}
			i = i + 1
		else
			local nxt = ordered[(i % n) + 1]
			local end_pt

			if nxt.on_curve then
				end_pt = {x = nxt.x, y = nxt.y}
				i = i + 2
			else
				end_pt = lerp(cur, nxt, 0.5)
				i = i + 1
			end

			local prev = poly[#poly]
			flatten_quad(prev, cur, end_pt, poly, curve_steps)
		end
	end

	local first, last = poly[1], poly[#poly]

	if math.abs(first.x - last.x) < 1e-6 and math.abs(first.y - last.y) < 1e-6 then
		poly[#poly] = nil
	end

	return poly
end

local function extract_glyph_edges(self, glyph, curve_steps, scale)
	local out = {}
	local start_idx = 1
	local scale1 = self.Size / glyph.units_per_em
	local spread = self:GetEffectiveSpread()
	local scale2 = spread * scale / 2

	for contour_id, end_idx_0 in ipairs(glyph.glyph_data.glyph_data.end_pts_of_contours) do
		local end_idx = end_idx_0 + 1
		local contour = {}

		for i = start_idx, end_idx do
			local p = glyph.glyph_data.glyph_data.points[i]
			contour[#contour + 1] = {x = p.x, y = p.y, on_curve = p.on_curve}
		end

		local poly = flatten_contour(contour, curve_steps or 8)
		local colored = msdf.ColorPolyline(poly, contour_id)

		for _, e in ipairs(colored) do
			out[#out + 1] = {
				p0 = {
					x = ((e.p0.x * scale1) - glyph.bitmap_left) * scale + scale2,
					y = -((e.p0.y * scale1) - glyph.bearing_y) * scale + scale2,
				},
				p1 = {
					x = ((e.p1.x * scale1) - glyph.bitmap_left) * scale + scale2,
					y = -((e.p1.y * scale1) - glyph.bearing_y) * scale + scale2,
				},
				channel = e.channel,
				contour = e.contour,
			}
		end

		start_idx = end_idx + 1
	end

	return out
end

do
	function META:RenderGlyph(glyph)
		local debug_collect = {}
		local spread = self:GetEffectiveSpread()
		local field_scale = self:GetFieldScale()
		local output_w = math.ceil(glyph.w + spread)
		local output_h = math.ceil(glyph.h + spread)

		render.ExecuteCommand(function(cmd)
			local edges = extract_glyph_edges(self, glyph, 8, field_scale)
			local tex_final = msdf.Build{
				width = output_w * field_scale,
				height = output_h * field_scale,
				spread = spread * field_scale,
				format = self:GetAtlasFormat(),
				filter = "linear",
				mode = self.MSDF and "msdf" or nil,
				edges = edges,
			}
			debug_collect.final = tex_final
			self:OnTextureGenerated(glyph, debug_collect)
			glyph.texture = tex_final
			glyph.atlas_data = {
				w = tex_final:GetSize().x,
				h = tex_final:GetSize().y,
				draw_w = output_w,
				draw_h = output_h,
				texture = tex_final,
				texel_range = spread * field_scale,
			}
		end)
	end
end

local DEBUG = false

function META:OnTextureGenerated(glyph, textures)
	if not DEBUG then return end

	local str = string.char(glyph.char_code)

	for name, tex in pairs(textures) do
		tex:Save("tmp/sdf_glyphs/" .. str .. "_" .. name .. ".png")
	end
end

local function glyph_fn(self, data, X, Y, entries)
	local spread = self:GetEffectiveSpread()
	local atlas_data = data.atlas_data

	if atlas_data and atlas_data.page then
		entries[#entries + 1] = {
			texture = atlas_data.page.texture,
			uv = atlas_data.page_uv,
			x = (X + data.bitmap_left - spread / 2) * self.Scale.x,
			y = (Y + data.bitmap_top - spread / 2) * self.Scale.y,
			w = atlas_data.draw_w * self.Scale.x,
			h = atlas_data.draw_h * self.Scale.y,
			texel_range = atlas_data.texel_range,
		}
	end
end

local function build_draw_pass_layout(self, str, spacing, extra_space_advance)
	local spread = self:GetEffectiveSpread()
	local entries = self:BuildLayout(str, spacing, extra_space_advance, glyph_fn)
	local runs = {}

	for _, entry in ipairs(entries) do
		local run = runs[#runs]

		if not run or run.texture ~= entry.texture or run.texel_range ~= entry.texel_range then
			run = {texture = entry.texture, texel_range = entry.texel_range, entries = {}}
			runs[#runs + 1] = run
		end

		run.entries[#run.entries + 1] = entry
	end

	for _, run in ipairs(runs) do
		run.count = #run.entries
		run.quads = render2d.CreateRectRun(run.count)

		for i, entry in ipairs(run.entries) do
			local quad, uv = run.quads[i - 1], entry.uv
			quad.x, quad.y, quad.w, quad.h = entry.x, entry.y, entry.w, entry.h
			quad.u, quad.v = uv[1], uv[4]
			quad.u_size, quad.v_size = uv[3] - uv[1], uv[2] - uv[4]
		end

		run.entries = nil
	end

	return {
		runs = runs,
		margin = spread * self.Scale.x,
	}
end

local function get_draw_pass_layout(self, str, spacing, extra_space_advance)
	local atlas_cache = self.draw_pass_cache

	if not atlas_cache then
		atlas_cache = {}
		self.draw_pass_cache = atlas_cache
	end

	local spacing_cache = atlas_cache[spacing]

	if not spacing_cache then
		spacing_cache = {}
		atlas_cache[spacing] = spacing_cache
	end

	local param_cache = spacing_cache[extra_space_advance]

	if not param_cache then
		param_cache = {}
		spacing_cache[extra_space_advance] = param_cache
	end

	local cached = param_cache[str]

	if cached then return cached end

	cached = build_draw_pass_layout(self, str, spacing, extra_space_advance)
	param_cache[str] = cached
	return cached
end

local function find_draw_pass_layout(self, str, spacing, extra_space_advance)
	local atlas_cache = self.draw_pass_cache
	local spacing_cache = atlas_cache and atlas_cache[spacing]
	local param_cache = spacing_cache and spacing_cache[extra_space_advance]
	return param_cache and param_cache[str]
end

function META:DrawString(str, x, y, spacing, extra_space_advance)
	str = tostring(str)
	spacing = spacing or self.Spacing
	extra_space_advance = extra_space_advance or 0
	local layout = find_draw_pass_layout(self, str, spacing, extra_space_advance)

	if not layout then
		self:LoadGlyphsFromString(str)
		layout = get_draw_pass_layout(self, str, spacing, extra_space_advance)
	end

	local runs = layout.runs

	if not runs[1] then return end

	render2d.PushSDFTexture(runs[1].texture)
	render2d.PushSDFTexelRange(runs[1].texel_range)

	if self.MSDF then render2d.PushMSDF(true) end

	local aliased = self.Aliased

	if aliased then render2d.PushSDFSoftness(0) end

	local subpixel = render2d.PushSubpixelText(self.MSDF and not aliased)
	render2d.PushMargin(layout.margin)
	render2d.PushSDFUV()

	for i = 1, #runs do
		local run = runs[i]

		if i > 1 then
			render2d.SetSDFTexture(run.texture)
			render2d.SetSDFTexelRange(run.texel_range)
		end

		render2d.DrawRectRun(run.quads, run.count, x, y, aliased)
	end

	render2d.PopSDFUV()
	render2d.PopMargin()

	if subpixel then render2d.PopSubpixelText() end

	if aliased then render2d.PopSDFSoftness() end

	if self.MSDF then render2d.PopMSDF() end

	render2d.PopSDFTexelRange()
	render2d.PopSDFTexture()
end

return META:Register()
