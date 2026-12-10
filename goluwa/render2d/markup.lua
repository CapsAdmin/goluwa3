local utf8 = import("goluwa/string/utf8.lua")
local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local fonts = import("goluwa/render2d/fonts.lua")
local system = import("goluwa/system.lua")
local commands = import("goluwa/cli/commands.lua")
local list = import("goluwa/list.lua")
local logging = import("goluwa/cli/logging.lua")
local vfs = import("goluwa/vfs.lua")
local expression = import("goluwa/expression.lua")
local Texture = import("goluwa/render/texture.lua")
local clipboard = import("goluwa/bindings/clipboard.lua")
local SequenceEditor = import("goluwa/sequence_editor.lua")
local MarkupBuffer = import("goluwa/render2d/markup_buffer.lua")
local pretext = import("goluwa/pretext/init.lua")
local Markup = objects.CreateTemplate("markup")
Markup.tags = {}
Markup:GetSet("Table", {})
Markup:GetSet("MaxWidth", math.huge)
Markup:GetSet("ControlDown", false)
Markup:GetSet("LineWrap", true)
Markup:GetSet("ShiftDown", false)
Markup:GetSet("Editable", false)
Markup:GetSet("Multiline", true)
Markup:GetSet("MousePosition", Vec2())
Markup:GetSet("SelectionColor", Color(1, 1, 1, 0.5))
Markup:GetSet("CaretColor", Color(1, 1, 1, 1))
Markup:IsSet("Selectable", true)
Markup:GetSet("MinimumHeight", 0)
Markup:GetSet("HeightSpacing", 3)
Markup:GetSet("LightMode", false)
Markup:GetSet("SuperLightMode", false)
Markup:GetSet("CopyTags", true)
Markup:GetSet("PreserveTabsOnEnter", true)
Markup:GetSet("FixedSize", 0)
Markup:GetSet("DefaultColor", Color(1, 1, 1, 1))
Markup:GetSet("DefaultFont", nil)
Markup:GetSet("Background", nil)
Markup:GetSet("AdaptColors", false)
Markup:GetSet("Halo", nil)
Markup:GetSet("AdaptContrast", 4.5)
Markup.ResetColor = {}

function Markup:OnFirstCreated()
	event.AddListener("OnFontsChanged", "markup_layout", function()
		for _, markup in ipairs(Markup.Instances) do
			markup.need_layout = true
		end
	end)
end

function Markup:OnLastRemoved()
	event.RemoveListener("OnFontsChanged", "markup_layout")
end

function Markup:SetDefaultColor(color)
	self.DefaultColor = color
	self.need_layout = true
end

function Markup:SetDefaultFont(font)
	self.DefaultFont = font
	self.need_layout = true
end

function Markup:SetBackground(color)
	self.Background = color
	self.adapt_cache = nil
end

function Markup:SetAdaptColors(b)
	self.AdaptColors = b
	self.adapt_cache = nil
end

function Markup:SetAdaptContrast(ratio)
	self.AdaptContrast = ratio
	self.adapt_cache = nil
end

local function move_editor_vertically(markup, delta)
	local caret = markup.caret_pos or markup:CaretFromSubPos(markup.editor.Cursor)

	if not caret or not caret.char or not caret.char.data then return end

	local data = caret.char.data
	local target_x = (markup.real_x or data.x) + data.w / 2
	local target_y = data.y + data.h * delta + 1
	local next_caret = markup:CaretFromPixels(target_x, target_y)

	if next_caret then
		markup.editor.Cursor = next_caret.i
		markup.caret_pos = next_caret
	end

	markup:ResetCaretBlink()
end

function Markup.New(str, skip_invalidate)
	local self = Markup:CreateObject{
		w = 0,
		h = 0,
		prepared_chunks = {},
		cull_x = 0,
		cull_y = 0,
		cull_w = math.huge,
		cull_h = math.huge,
		blink_offset = 0,
		started_tags = {},
	}
	self.editor = SequenceEditor.New(MarkupBuffer.New(nil, self))
	self.editor.OnMoveUp = function()
		move_editor_vertically(self, -1)
	end
	self.editor.OnMoveDown = function()
		move_editor_vertically(self, 1)
	end
	self.editor.OnPageUp = function()
		move_editor_vertically(self, -10)
	end
	self.editor.OnPageDown = function()
		move_editor_vertically(self, 10)
	end

	if str then self:SetText(str) end

	if not skip_invalidate then self:Invalidate() end

	return self
end

function Markup:SetMaxWidth(w)
	self.MaxWidth = w

	if self.lastmw ~= w then
		self.need_layout = true
		self.lastmw = w
	end
end

function Markup:SetLineWrap(b)
	self.LineWrap = b
	self.need_layout = true
end

function Markup:SetEditable(b)
	self.Editable = b
	self:Unselect()
end

function Markup:Clear(skip_invalidate)
	self.editor.Buffer:Clear()
	table.clear(self.prepared_chunks)
	table.clear(self.started_tags)

	if not skip_invalidate then self:Invalidate() end
end

function Markup:SetTable(tbl, tags)
	self.Table = tbl
	self:Clear()

	for _, var in ipairs(tbl) do
		self:Add(var, tags)
	end
end

function Markup:AddTable(tbl, tags)
	for _, var in ipairs(tbl) do
		self:Add(var, tags)
	end
end

function Markup:BeginLifeTime(time, fade_time)
	fade_time = fade_time or 2
	table.insert(
		self.editor.Buffer.chunks,
		{
			type = "start_fade",
			val = system.GetUnscaledElapsedTime() + time + fade_time,
			fade_time = fade_time,
			time = time,
		}
	)
end

function Markup:EndLifeTime()
	table.insert(self.editor.Buffer.chunks, {type = "end_fade", val = true})
end

function Markup:AddTagStopper()
	self.editor.Buffer:AddTagStopper()
	self.need_layout = true
end

function Markup:AddColor(color)
	self.editor.Buffer:AddColor(color)
	self.need_layout = true
end

function Markup:AddResetColor()
	self.editor.Buffer:AddResetColor()
	self.need_layout = true
end

function Markup:AddString(str, tags)
	self.editor.Buffer:AddString(str, tags)
	self.need_layout = true
end

function Markup:AddFont(font)
	self.editor.Buffer:AddFont(font)
	self.need_layout = true
end

function Markup:Add(var, tags)
	if var == Markup.ResetColor then
		self:AddResetColor()
		return
	end

	local t = typex(var)

	if t == "color" then
		self:AddColor(var)
	elseif t == "string" or t == "number" then
		self:AddString(var, tags)
	elseif t == "table" and var.type and var.val then
		table.insert(self.editor.Buffer.chunks, var)
	elseif t ~= "cdata" then
		llog("tried to parse unknown type %q", t)
	end

	self.need_layout = true
end

function Markup:TagPanic()
	for _, v in ipairs(self.prepared_chunks) do
		if v.type == "custom" then v.panic = true end
	end
end

function Markup:CallTagFunction(chunk, name, ...)
	if not chunk.val.tag then return end

	if chunk.type == "custom" and not chunk.panic then
		local func = chunk.val.tag and chunk.val.tag[name]

		if func then
			local args = {self, chunk, ...}

			for i, t in ipairs(chunk.val.tag.arg_types) do
				local val = chunk.val.args[i]

				if type(val) == "function" then
					local ok, v = pcall(val, chunk.exp_env)

					if ok then val = v else wlog(v) end
				end

				if type(val) ~= t then
					val = chunk.val.tag.arguments[i]

					if type(val) == "table" then val = val.default end
				end

				list.insert(args, val)
			end

			args = {pcall(func, unpack(args))}

			if not args[1] then llog("tag error %s", args[2]) end

			return unpack(args)
		end
	end
end

function Markup:GetNextCharacterClassPosition(delta, next_space)
	if next_space == nil then next_space = not self.caret_shift_pos end

	local pos = self.caret_pos.i

	if delta > 0 then pos = pos + 1 end

	if delta > 0 then
		if pos > 0 and self.chars[pos - 1] then
			local type = string.get_char_type(self.chars[pos - 1].str)

			while pos > 0 and self.chars[pos] and string.get_char_type(self.chars[pos].str) == type do
				pos = pos + 1
			end
		end

		if pos >= #self.chars then return pos, self.chars[#self.chars].y end

		if next_space then
			while
				pos > 0 and
				self.chars[pos] and
				string.get_char_type(self.chars[pos].str) == "space" and
				self.chars[pos].str ~= "\n"
			do
				pos = pos + 1
			end
		end

		return self.chars[pos - 1].x, self.chars[pos - 1].y
	else
		if next_space then
			while
				pos > 1 and
				string.get_char_type(self.chars[pos - 1].str) == "space" and
				self.chars[pos - 1].str ~= "\n"
			do
				pos = pos - 1
			end
		end

		if self.chars[pos - 1] then
			local type = string.get_char_type(self.chars[pos - 1].str)

			while pos > 1 and string.get_char_type(self.chars[pos - 1].str) == type do
				pos = pos - 1
			end
		end

		if pos == 1 then return 0, 1 end

		return self.chars[pos + 1].x, self.chars[pos + 1].y
	end
end

function Markup:InsertString(str, skip_move, start_offset, stop_offset)
	start_offset = start_offset or 0
	stop_offset = stop_offset or 0

	if start_offset ~= 0 or stop_offset ~= 0 then
		local x, y = self.caret_pos.x, self.caret_pos.y
		local start_x, start_y = x, y

		for _ = 1, start_offset do
			start_x = start_x - 1

			if start_x < 0 then
				start_y = start_y - 1
				start_x = self.lines[start_y] and utf8.length(self.lines[start_y]) or 0
			end
		end

		local stop_x, stop_y = x, y

		for _ = 1, stop_offset do
			stop_x = stop_x + 1

			if stop_x > (self.lines[stop_y] and utf8.length(self.lines[stop_y]) or 0) then
				stop_y = stop_y + 1
				stop_x = 0
			end
		end

		self:SelectStart(start_x, start_y)
		self:SelectStop(stop_x, stop_y)
	end

	self.editor:Insert(str)
	self:Invalidate()
	self:InvalidateEditedText()
	self.caret_shift_pos = nil
end

function Markup:InvalidateEditedText()
	if self.text ~= self.last_text and self.OnTextChanged then
		self:OnTextChanged(self.text)
		self.last_text = self.text
	end
end

function Markup:GetSubPosFromPosition(x, y)
	if x == math.huge and y == math.huge then return #self.chars end

	if x == 0 and y == 0 then return 0 end

	for sub_pos, char in ipairs(self.chars) do
		if char.x == x and char.y == y then return sub_pos end
	end

	if x == math.huge then
		for sub_pos, char in ipairs(self.chars) do
			if char.y == y and char.str == "\n" then return sub_pos - 1 end
		end

		return self.chars[#self.chars]
	end

	if y == math.huge then
		for i = 1, self.chars do
			i = -i + #self.chars
			local char = self.chars[i]

			if char.x == x then return 1 end
		end
	end

	return 0
end

do
	local function set_font(self, font)
		if self.FixedSize == 0 then fonts.SetFont(font) end
	end

	Markup.tags.click = {
		arguments = {},
		mouse = function(markup, self, button, press, x, y)
			if button == "button_1" and press then
				local str = ""

				for i = self.i + 1, math.huge do
					local chunk = markup.prepared_chunks[i]

					if chunk.type == self.type or i > #markup.prepared_chunks then
						system.OpenURL(str)

						break
					elseif chunk.type == "string" then
						str = str .. chunk.val
					end
				end

				return false
			end
		end,
		post_draw_chunks = function(markup, self, chunk)
			local y_offset = markup.HeightSpacing - 5
			render2d.DrawLine(chunk.x - 2, chunk.top - y_offset, chunk.right + 2, chunk.top - y_offset)
		end,
	}
	Markup.tags.console = {
		arguments = {},
		mouse = function(markup, self, button, press, x, y)
			if button == "button_1" and press then
				local str = ""

				for i = self.i + 1, math.huge do
					local chunk = markup.prepared_chunks[i]

					if chunk.type == self.type or i > #markup.prepared_chunks then
						commands.RunString(str)

						break
					elseif chunk.type == "string" then
						str = str .. chunk.val
					end
				end

				return false
			end
		end,
		post_draw_chunks = function(markup, self, chunk)
			local y_offset = markup.HeightSpacing - 5
			render2d.DrawLine(chunk.x - 2, chunk.top - y_offset, chunk.right + 2, chunk.top - y_offset)
		end,
	}
	Markup.tags.nolinebreak = {
		arguments = {},
		post_init = function(markup, self)
			local ok = false

			for i = 1, #markup.prepared_chunks do
				local chunk = markup.prepared_chunks[i]

				if ok then chunk.nolinebreak = true end

				if chunk.type == "custom" and chunk.val.type == "nolinebreak" then
					if not chunk.val.stop_tag then
						ok = true
					else
						ok = false
					end
				end
			end
		end,
	}

	if string.anime then
		Markup.tags.anime = {
			arguments = {},
			modify_text = function(markup, self, str)
				return str:anime()
			end,
		}
	end

	Markup.tags.wrong = {
		arguments = {},
		post_draw_chunks = function(markup, self, chunk)
			render2d.PushColor(1, 0, 0, 1)
			local y_offset = markup.HeightSpacing - 5

			for x = chunk.x, chunk.right do
				render2d.DrawLine(x, chunk.top + math.sin(x) - y_offset, x + 1, chunk.top + math.sin(x) - y_offset)
			end

			render2d.PopColor()
		end,
	}
	Markup.tags.background = {
		arguments = {1, 1, 1, 1},
		pre_draw = function(markup, self, x, y, r, g, b, a)
			render2d.PushColor(r, g, b, a)
			local w, h = self.tag_width, self.tag_height

			if h > self.h then y = y - h end

			render2d.SetTexture()
			render2d.DrawRect(x, y, w, h)
			render2d.PopColor()
		end,
		post_draw = function() end,
	}
	Markup.tags.mark = {
		arguments = {},
		post_draw_chunks = function(markup, self, chunk)
			render2d.PushColor(1, 1, 0, 0.25)
			render2d.SetTexture()
			render2d.DrawRect(chunk.x, chunk.y, chunk.w, chunk.h)
			render2d.PopColor()
		end,
	}
	Markup.tags.hsv = {
		arguments = {0, 1, 1},
		pre_draw = function(markup, self, x, y, h, s, v)
			local c = Color.FromHSV(h, s, v)
			local r, g, b = c:Unpack()
			render2d.PushColor(r, g, b, 1)

			for i = self.i + 1, math.huge do
				local chunk = markup.prepared_chunks[i]

				if
					not chunk or
					(
						chunk.type == "custom" and
						chunk.val.type == "hsv"
					)
					or
					chunk.type == "tag_stopper"
				then
					break
				end

				if chunk.color then chunk.color = c end
			end
		end,
		post_draw = function()
			render2d.PopColor()
		end,
	}
	Markup.tags.color = {
		arguments = {1, 1, 1, 1},
		pre_draw = function(markup, self, x, y, r, g, b, a)
			local c = Color(r, g, b, a)
			render2d.PushColor(r, g, b, 1)

			for i = self.i + 1, math.huge do
				local chunk = markup.prepared_chunks[i]

				if
					not chunk or
					(
						chunk.type == "custom" and
						chunk.val.type == "hsv"
					)
					or
					chunk.type == "tag_stopper"
				then
					break
				end

				if chunk.color then chunk.color = c end
			end
		end,
		post_draw = function()
			render2d.PopColor()
		end,
	}
	Markup.tags.alpha = {
		arguments = {1},
		pre_draw = function(markup, self, x, y, alpha)
			render2d.PushAlphaMultiplier(alpha)
		end,
		post_draw = function(markup, self)
			render2d.PopAlphaMultiplier()
		end,
	}
	Markup.tags.blackhole = {
		arguments = {1},
		pre_draw = function(markup, self, x, y, force)
			local delta = system.GetUnscaledFrameTime() * 2

			for _, v in ipairs(markup.prepared_chunks) do
				if v ~= self and v.w > 0 and v.h > 0 then
					if not v.phys then
						v.phys = {
							pos = {x = v.x, y = v.y},
							vel = {x = 0, y = 0},
						}
					end

					local phys = v.phys
					phys.vel.x = phys.vel.x + ((self.x - phys.pos.x) * 0.01 * force)
					phys.vel.y = phys.vel.y + ((self.y - phys.pos.y) * 0.01 * force)
					phys.pos.x = phys.pos.x + (phys.vel.x * delta)
					phys.pos.y = phys.pos.y + (phys.vel.y * delta)
					phys.vel.x = phys.vel.x * 0.97
					phys.vel.y = phys.vel.y * 0.97
					v.x = phys.pos.x
					v.y = phys.pos.y
				end
			end
		end,
	}
	Markup.tags.physics = {
		arguments = {1, 0, 0, 0, 1, 0},
		draw_init = function(markup, self, gravity_y, gravity_x, vx, vy)
			self.part = {
				pos = {x = 0, y = 0},
				vel = {x = vx, y = vy},
				siz = {x = self.tag_width, y = self.tag_height},
			}
		end,
		pre_draw = function(markup, self, x, y, gravity_y, gravity_x, vx, vy, drag, rand_mult)
			local dt = math.min(system.GetUnscaledFrameTime(), 0.05)
			local part = self.part
			local bounds_width = markup.MaxWidth

			if bounds_width == math.huge then bounds_width = markup.width end

			local min_x = -self.x
			local min_y = -self.y
			local max_x = math.max(min_x, bounds_width - self.x - part.siz.x)
			local max_y = math.max(min_y, markup.height - self.y - part.siz.y)
			local keep = drag ^ (dt * 60)
			part.vel.x = (
					part.vel.x + gravity_x * 800 * dt + math.randomf(-1, 1) * rand_mult * 200 * dt
				) * keep
			part.vel.y = (
					part.vel.y + gravity_y * 800 * dt + math.randomf(-1, 1) * rand_mult * 200 * dt
				) * keep
			part.pos.x = part.pos.x + part.vel.x * dt
			part.pos.y = part.pos.y + part.vel.y * dt

			if part.pos.x < min_x then
				part.pos.x = min_x
				part.vel.x = math.abs(part.vel.x)
			elseif part.pos.x > max_x then
				part.pos.x = max_x
				part.vel.x = -math.abs(part.vel.x)
			end

			if part.pos.y < min_y then
				part.pos.y = min_y
				part.vel.y = math.abs(part.vel.y)
			elseif part.pos.y > max_y then
				part.pos.y = max_y
				part.vel.y = -math.abs(part.vel.y)
			end

			render2d.PushMatrix()
			render2d.Translate(part.pos.x, part.pos.y)
		end,
		post_draw = function()
			render2d.PopMatrix()
		end,
	}
	Markup.tags.font = {
		arguments = {"", 14},
	}
	Markup.tags.circle = {
		arguments = {{default = 16, min = 4, max = 128}},
		get_size = function(markup, self, size)
			return size, size
		end,
		pre_draw = function(markup, self, x, y, size)
			render2d.SetTexture(nil)
			render2d.DrawFilledCircle(x + size / 2, y + size / 2, size / 2)
		end,
	}
	Markup.tags.texture = {
		arguments = {"error", {default = 32, min = 4, max = 128}, {min = 4, max = 128}},
		init = function(markup, self, path)
			self.mat = Texture.New({path = path})
		end,
		get_size = function(markup, self, path, size_x, size_y)
			size_x = tonumber(size_x)
			size_y = tonumber(size_y) or size_x
			size_x = size_x or self.mat:GetSize().x
			size_y = size_y or self.mat:GetSize().y
			return size_x, size_y
		end,
		pre_draw = function(markup, self, x, y, path, size_x, size_y)
			size_x = tonumber(size_x)
			size_y = tonumber(size_y) or size_x
			size_x = size_x or self.mat:GetSize().x
			size_y = size_y or self.mat:GetSize().y
			render2d.SetTexture(self.mat)
			render2d.PushColor(1, 1, 1, 1)
			render2d.DrawRect(x, y, size_x, size_y)
			render2d.PopColor()
			render2d.SetTexture(nil)
		end,
	}
end

do
	local function set_cull_clockwise() end

	local function detM2x2(m11, m12, m21, m22)
		return m11 * m22 - m12 * m21
	end

	local function mulM2x2V2(m11, m12, m21, m22, v1, v2)
		return v1 * m11 + v2 * m12, v1 * m21 + v2 * m22
	end

	local function normalizeV2(x, y)
		local length = math.sqrt(x * x + y * y)
		return x / length, y / length
	end

	local function scaleV2(v1, v2, k)
		return v1 * k, v2 * k
	end

	local function eigenvector2(l, a, d)
		if a - l == 0 then return 1, 0 end

		if d == 0 then return 0, 1 end

		return normalizeV2(-d / (a - l), 1)
	end

	local function orthonormalM2x2ToVMatrix(m11, m12, m21, m22)
		local det = detM2x2(m11, m12, m21, m22)

		if det < 0 then render2d.Scale(1, -1) end

		local angle = math.atan2(m21, m11)
		render2d.Rotate(angle)
	end

	Markup.tags.translate = {
		arguments = {0, 0},
		pre_draw = function(markup, self, x, y, dx, dy)
			render2d.PushMatrix()
			render2d.Translate(dx, dy)
		end,
		post_draw = function()
			render2d.PopMatrix()
		end,
	}
	Markup.tags.scale = {
		arguments = {1, 1},
		init = function() end,
		pre_draw = function(markup, self, x, y, scaleX, scaleY)
			render2d.PushMatrix()
			self.matrixDeterminant = scaleX * scaleY

			if math.abs(self.matrixDeterminant) > 10 then
				scaleX, scaleY = normalizeV2(scaleX, scaleY)
				scaleX, scaleY = scaleV2(scaleX, scaleY, 10)
			end

			local centerY = y - self.tag_height / 2
			render2d.Translate(x, centerY)
			render2d.Scale(scaleX, scaleY)

			if scaleX < 0 then render2d.Translate(-self.tag_width, 0) end

			render2d.Translate(-x, -centerY)
			set_cull_clockwise(self.matrixDeterminant < 0)
		end,
		post_draw = function(markup, self)
			if self.matrixDeterminant < 0 then set_cull_clockwise(false) end

			render2d.PopMatrix()
		end,
	}
	Markup.tags.size = {
		arguments = {1},
		pre_draw = function(markup, self, x, y, size)
			markup.tags.scale.pre_draw(markup, self, x, y, size, size)
		end,
		post_draw = function(markup, self)
			markup.tags.scale.post_draw(markup, self)
		end,
	}
	Markup.tags.rotate = {
		arguments = {45},
		pre_draw = function(markup, self, x, y, deg)
			render2d.PushMatrix()
			local center_x = self.tag_center_x
			local center_y = self.tag_center_y
			render2d.Translate(center_x, center_y)
			render2d.Rotate(math.rad(deg))
			render2d.Translate(-center_x, -center_y)
		end,
		post_draw = function()
			render2d.PopMatrix()
		end,
	}
	Markup.tags.matrixez = {
		arguments = {0, 0, 1, 1, 0},
		pre_draw = function(markup, self, x, y, X, Y, scaleX, scaleY, angleInDegrees)
			self.matrixDeterminant = scaleX * scaleY

			if math.abs(self.matrixDeterminant) > 10 then
				scaleX, scaleY = normalizeV2(scaleX, scaleY)
				scaleX, scaleY = scaleV2(scaleX, scaleY, 10)
			end

			local centerX = self.tag_center_x
			local centerY = self.tag_center_y
			render2d.PushMatrix()
			render2d.Translate(x, centerY)
			render2d.Translate(X, Y)
			render2d.Scale(scaleX, scaleY)

			if scaleX < 0 then render2d.Translate(-self.tag_width, 0) end

			if angleInDegrees ~= 0 then
				render2d.Translate(centerX)
				render2d.Rotate(math.rad(angleInDegrees))
				render2d.Translate(-centerX)
			end

			render2d.Translate(x, -centerY)
			set_cull_clockwise(self.matrixDeterminant < 0)
		end,
		post_draw = function(markup, self)
			if self.matrixDeterminant < 0 then set_cull_clockwise(false) end

			render2d.PopMatrix()
		end,
	}
	Markup.tags.matrix = {
		arguments = {1, 0, 0, 1, 0, 0},
		pre_draw = function(markup, self, x, y, a11, a12, a21, a22, dx, dy)
			local b11 = a11 * a11 + a21 * a21
			local b12 = a11 * a12 + a21 * a22
			local b21 = a12 * a11 + a22 * a21
			local b22 = a12 * a12 + a22 * a22
			local trB = b11 + b22
			local detB = detM2x2(b11, b12, b21, b22)
			local sqrtInside = trB * trB - 4 * detB
			local eigenvalue1 = 0.5 * (trB + math.sqrt(sqrtInside))
			local eigenvalue2 = 0.5 * (trB - math.sqrt(sqrtInside))
			local q211, q221 = eigenvector2(eigenvalue1, b11, b12)
			local q212, q222 = eigenvector2(eigenvalue2, b11, b12)

			if eigenvalue1 == eigenvalue2 then q212, q222 = q221, -q211 end

			local scaleX = math.sqrt(eigenvalue1)
			local scaleY = math.sqrt(eigenvalue2)
			local q111, q121 = mulM2x2V2(a11, a12, a21, a22, q211, q221)
			local q112, q122 = mulM2x2V2(a11, a12, a21, a22, q212, q222)
			q111, q121 = scaleV2(q111, q121, (scaleX ~= 0) and (1 / scaleX) or 0)

			if scaleY == 0 then
				q112, q122 = q121, -q111
			else
				q112, q122 = scaleV2(q112, q122, (scaleY ~= 0) and (1 / scaleY) or 0)
			end

			q212, q221 = q221, q212
			self.matrixDeterminant = detM2x2(a11, a12, a21, a22)
			render2d.PushMatrix()
			render2d.Translate(x, y)
			render2d.Translate(dx, dy)
			orthonormalM2x2ToVMatrix(q211, q212, q221, q222)
			render2d.Scale(scaleX, scaleY)
			orthonormalM2x2ToVMatrix(q111, q112, q121, q122)
			render2d.Translate(-x, -y)
			set_cull_clockwise(self.matrixDeterminant < 0)
		end,
		post_draw = function(markup, self)
			if self.matrixDeterminant < 0 then set_cull_clockwise(false) end

			render2d.PopMatrix()
		end,
	}
end

do
	local tag_help = {
		click = {description = "Opens the wrapped text as a url when clicked", sample = "link"},
		console = {
			description = "Runs the wrapped text as a console command when clicked",
			sample = "command",
		},
		nolinebreak = {
			description = "Keeps the wrapped words together on one line",
			sample = "together",
		},
		wrong = {description = "Squiggly red underline", sample = "typo"},
		background = {
			description = "Color behind the text (r,g,b,a)",
			args = "1,0.9,0.4,1",
			sample = "highlight",
		},
		mark = {description = "Yellow highlighter", sample = "marked"},
		hsv = {
			description = "Text color from hue, saturation, value",
			args = "0.6,1,1",
			sample = "hue",
		},
		color = {description = "Text color (r,g,b,a)", args = "1,0.4,0.4,1", sample = "colored"},
		alpha = {description = "Text opacity", args = "0.5", sample = "faded"},
		blackhole = {
			description = "Pulls everything towards the tag",
			args = "1",
			sample = "a black hole",
		},
		physics = {
			description = "Bouncing text inside the message (gravity y, gravity x, vel x, vel y, drag, random)",
			args = "1,0,120,0,1,0",
			sample = "bounce",
			height = 48,
		},
		font = {description = "System font name and size", args = "dejavu,20", sample = "font"},
		circle = {description = "Filled circle, size in pixels", args = "16", void = true},
		texture = {
			description = "Inline sample_texture_bias(path, width, height)",
			args = "error,32",
			void = true,
		},
		translate = {description = "Moves the text (x,y)", args = "0,-4", sample = "raised"},
		scale = {description = "Scales the text (x,y)", args = "2,1", sample = "wide"},
		size = {description = "Scales the text uniformly", args = "1.5", sample = "big"},
		rotate = {description = "Rotates the text in degrees", args = "15", sample = "tilted"},
		matrixez = {
			description = "Offset, scale and rotation (x,y,scale x,scale y,degrees)",
			args = "0,0,1,1,15",
			sample = "twisted",
		},
		matrix = {
			description = "Arbitrary 2x2 matrix and offset (a11,a12,a21,a22,dx,dy)",
			args = "1,0.3,0,1,0,0",
			sample = "sheared",
		},
		anime = {description = "Anime-fies the wrapped text", sample = "anime"},
	}
	local tag_list

	function Markup.GetTagList()
		if tag_list then return tag_list end

		tag_list = {}

		for name, help in pairs(tag_help) do
			if Markup.tags[name] then
				local open = "<" .. name .. (help.args and ("=" .. help.args) or "") .. ">"
				local entry = {
					name = name,
					description = help.description,
					args = help.args,
					void = help.void or false,
					height = help.height,
					open = open,
					close = help.void and "" or ("</" .. name .. ">"),
				}

				if help.void then
					entry.example = "a " .. open .. " b"
				else
					entry.example = open .. help.sample .. entry.close
				end

				list.insert(tag_list, entry)
			end
		end

		table.sort(tag_list, function(a, b)
			return a.name < b.name
		end)

		return tag_list
	end

	local font_cache = {}

	local function get_tag_font(name, size)
		local key = name .. "@" .. size
		local font = font_cache[key]

		if not font then
			font = fonts.New{Path = name ~= "" and fonts.FindFontPath(name) or nil, Size = size}
			font_cache[key] = font
		end

		return font
	end

	local function parse_tag_arguments(self, arg_line)
		local out = {}
		local str = {}
		local in_lua = false

		for _, char in ipairs(utf8.to_list(arg_line)) do
			if char == "[" then
				in_lua = true
			elseif in_lua and char == "]" then
				in_lua = false
				local exp = list.concat(str, "")
				local ok, func = expression.Compile(exp)

				if ok then
					list.insert(out, func)
				else
					logf("%s\n", exp)
					logf("markup expression error: %s", func)
					system.OnError(func)
				end

				str = {}
			elseif char == "," and not in_lua then
				if #str > 0 then
					list.insert(out, list.concat(str, ""))
					str = {}
				end
			else
				list.insert(str, char)
			end
		end

		if #str > 0 then
			list.insert(out, list.concat(str, ""))
			str = {}
		end

		for k, v in ipairs(out) do
			if tonumber(v) then out[k] = tonumber(v) end
		end

		return out
	end

	function Markup:StringTagsToTable(str)
		str = tostring(str)
		str = str:gsub("<rep=(%d+)>(.-)</rep>", function(count, str)
			count = math.min(math.max(tonumber(count), 1), 500)

			if
				#str:rep(count):gsub("<(.-)=(.-)>", ""):gsub("</(.-)>", ""):gsub("%^%d", "") > 500
			then
				return "rep limit reached"
			end

			return str:rep(count)
		end)
		str = str:gsub("<foreach=\"(.-)\">(.-)</foreach>", function(replace, str)
			local tbl = {}
			local current_pos = 1

			for i = 1, #str do
				local start_pos, end_pos = str:find("%b<>", current_pos)

				if not start_pos then break end

				local res = str:sub(current_pos, start_pos - 1)

				if res ~= "" then list.insert(tbl, res) end

				local res = str:sub(start_pos, end_pos)

				if res ~= "" then list.insert(tbl, res) end

				current_pos = end_pos + 1
			end

			if current_pos > 1 then
				local res = str:sub(current_pos)

				if res ~= "" then list.insert(tbl, res) end
			else
				tbl[1] = str
			end

			for i, v in ipairs(tbl) do
				if v:starts_with("<") then
					tbl[i] = replace:replace("@", v)
				else
					tbl[i] = v:gsub("(.)", function(c)
						return replace:replace("@", c)
					end)
				end
			end

			return list.concat(tbl)
		end)
		local chunks = {}
		local found = false
		local in_tag = false
		local current_string = {}
		local current_tag = {}

		for _, char in ipairs(utf8.to_list(str)) do
			if char == "<" then
				if current_string then
					list.insert(chunks, {type = "string", val = list.concat(current_string, "")})
				end

				current_tag = {}
				in_tag = true
			elseif char == ">" and in_tag then
				if current_tag then
					local tag_str = list.concat(current_tag, "") .. ">"
					tag_str = tag_str:gsub("/>", ">")
					local tag, arg_str = tag_str:match("<(.-)=(.+)>")
					local stop_tag = false

					if not tag or not self.tags[tag] then
						tag = tag_str:match("<(.-)>")
					end

					if not tag or not self.tags[tag] then
						tag = tag_str:match("</(.-)>")
						stop_tag = true
					end

					local info = self.tags[tag]
					local is_expression = false

					if info then
						local args = {}

						if not stop_tag then
							info.arg_types = {}
							args = parse_tag_arguments(self, arg_str or "")

							for i = 1, #info.arguments do
								local arg = args[i]
								local default = info.arguments[i]
								local t = type(default)
								info.arg_types[i] = t == "table" and "number" or t

								if t == "number" then
									local num = tonumber(arg)

									if not num and type(arg) == "function" then
										is_expression = true
										num = arg
									end

									args[i] = num or default
								elseif t == "string" then
									if not arg or arg == "" then arg = default end

									args[i] = arg
								elseif t == "table" then
									if default.min or default.max or default.default then
										local num = tonumber(arg)

										if num then
											if default.min and default.max then
												args[i] = math.min(math.max(num, default.min), default.max)
											elseif default.min then
												args[i] = math.min(num, default.min)
											elseif default.max then
												args[i] = math.max(num, default.max)
											end
										else
											if type(arg) == "function" then
												if default.min and default.max then
													args[i] = function(...)
														return math.min(math.max(arg(...) or default.default, default.min), default.max)
													end
												elseif default.min then
													args[i] = function(...)
														return math.min(arg(...) or default.default, default.min)
													end
												elseif default.max then
													args[i] = function(...)
														return math.max(arg(...) or default.default, default.max)
													end
												end

												is_expression = true
											else
												args[i] = default.default
											end
										end
									end
								end
							end
						end

						found = true

						if not is_expression and tag == "font" then
							if stop_tag then
								list.insert(chunks, {type = "font", val = self.DefaultFont or fonts.GetDefaultFont()})
							else
								list.insert(chunks, {type = "font", val = get_tag_font(args[1], args[2])})
							end
						elseif not is_expression and tag == "color" then
							if stop_tag then
								list.insert(chunks, {type = "color", reset = true})
							else
								list.insert(chunks, {type = "color", val = Color(unpack(args))})
							end
						else
							list.insert(
								chunks,
								{
									type = "custom",
									val = {tag = info, type = tag, args = args, stop_tag = stop_tag},
								}
							)
						end
					end
				end

				current_string = {}
				in_tag = false
			end

			if in_tag then
				list.insert(current_tag, char)
			elseif char ~= ">" then
				list.insert(current_string, char)
			end
		end

		if found then
			list.insert(chunks, {type = "string", val = list.concat(current_string, "")})
		else
			chunks = {{type = "string", val = str}}
		end

		for i, chunk in ipairs(chunks) do
			if chunk.type == "custom" and self.tags[chunk.val.type].modify_text then
				local start_chunk = chunk
				local func = self.tags[start_chunk.val.type].modify_text

				for i = i, #chunks do
					local chunk = chunks[i]

					if chunk.type == "string" then
						chunk.val = func(self, chunk, chunk.val, unpack(start_chunk.val.args)) or chunk.val
					end

					if
						chunk.type == "tag_stopper" or
						(
							chunk.type == "custom" and
							chunk.val.type == start_chunk.val.type and
							chunk.val.stop_tag
						)
					then
						break
					end
				end
			end
		end

		return chunks
	end
end

do
	function string.luaescape(str)
		str = str:gsub("\n", "\\n")
		str = str:gsub("\r", "\\r")
		str = str:gsub("\t", "\\t")
		return str
	end

	function Markup:DumpState()
		for _, chunk in ipairs(self.prepared_chunks) do
			log(chunk.i, ": ")

			if chunk.internal then log(" INTERNAL ") end

			if chunk.type == "color" or chunk.type == "font" then
				logn("<", chunk.val, ">")
			else
				logn(
					"'",
					chunk.val:luaescape(),
					"' ",
					chunk.x,
					",",
					chunk.y,
					" ",
					chunk.w,
					",",
					chunk.h
				)
			end
		end
	end

	local function set_font(self, font)
		if self.FixedSize == 0 then fonts.SetFont(font) end
	end

	local function get_text_size(self, text)
		if self.FixedSize > 0 then
			return self.FixedSize, self.FixedSize
		else
			return fonts.GetFont():GetTextSize(text)
		end
	end

	local function add_chunk(self, out, chunk, pos)
		if chunk.type == "string" then
			local w, h = get_text_size(self, chunk.val)
			chunk.w = w
			chunk.h = h

			if chunk.internal then
				chunk.w = 0
				chunk.h = 0
				chunk.real_h = h
				chunk.real_w = w
			end
		elseif chunk.type == "newline" then
			local w, h = get_text_size(self, "|")
			chunk.w = w
			chunk.h = h
		elseif chunk.type == "custom" and not chunk.val.stop_tag then
			if not chunk.init_called and not chunk.val.stop_tag then
				self:CallTagFunction(chunk, "init")
				chunk.init_called = true
			end

			local _, w, h = self:CallTagFunction(chunk, "get_size")
			chunk.w = w
			chunk.h = h
			chunk.pre_called = false
		end

		chunk.x = chunk.x or 0
		chunk.y = chunk.y or 0
		chunk.w = chunk.w or 0
		chunk.h = chunk.h or 0

		if pos then
			list.insert(out, pos, chunk)
		else
			list.insert(out, chunk)
		end
	end

	local function prepare_chunks(self, input_chunks)
		local out = {}
		local found = {}
		local last_type
		set_font(self, self.DefaultFont or fonts.GetDefaultFont())

		for _, chunk in ipairs(input_chunks) do
			if chunk.type == "font" then set_font(self, chunk.val) end

			if not chunk.internal and (chunk.type ~= "string" or chunk.val ~= "") then
				if (last_type ~= chunk.type or (last_type ~= "font" or last_type ~= "color")) then
					local old = chunk.old_chunk

					if old then
						chunk = nil

						if not found[old] then
							chunk = old
							found[old] = true
						end
					end

					if chunk then
						if
							not chunk.internal and
							chunk.type == "string" and
							string.has_whitespace(chunk.val)
						then
							if self.LineWrap then
								local str = {}

								for _, char in ipairs(utf8.to_list(chunk.val)) do
									if string.is_whitespace(char) then
										if #str ~= 0 then
											add_chunk(self, out, {type = "string", val = list.concat(str)})
											table.clear(str)
										end

										if char == "\n" then
											add_chunk(self, out, {type = "newline", val = "\n"})
										else
											add_chunk(self, out, {type = "string", val = char, whitespace = true})
										end
									else
										list.insert(str, char)
									end
								end

								if #str ~= 0 then
									add_chunk(self, out, {type = "string", val = list.concat(str)})
								end
							else
								if chunk.val == "\n" then
									add_chunk(self, out, {type = "newline", val = "\n"})
								elseif chunk.val:find("\n", nil, true) then
									for _, line in ipairs(string.split(chunk.val, "\n")) do
										add_chunk(self, out, {type = "string", val = line})
										add_chunk(self, out, {type = "newline", val = "\n"})
									end
								else
									add_chunk(self, out, {type = "string", val = chunk.val})
								end
							end
						else
							add_chunk(self, out, chunk)
						end

						last_type = chunk.type
					end
				end
			end
		end

		add_chunk(
			self,
			out,
			{
				type = "font",
				val = self.DefaultFont or fonts.GetDefaultFont(),
				internal = true,
			},
			1
		)
		add_chunk(
			self,
			out,
			{type = "color", val = self.DefaultColor, reset = true, internal = true},
			1
		)
		add_chunk(self, out, {type = "string", val = "", internal = true})

		for _, chunk in ipairs(input_chunks) do
			if chunk.type == "custom" and not chunk.post_init_called then
				self:CallTagFunction(chunk, "post_init")
				chunk.post_init_called = true
			end
		end

		return out
	end

	local function additional_split(self, word, max_width, out)
		out = out or {}
		local _, line_height = get_text_size(self, "|")
		local prepared = pretext.prepare(
			word,
			{
				MeasureText = function(_, text)
					return get_text_size(self, text)
				end,
				GetLineHeight = function()
					return line_height
				end,
				GetSpaceAdvance = function(_)
					return (get_text_size(self, " "))
				end,
				GetTabAdvance = function(_, space_width, tab_size)
					return (space_width or 0) * (tab_size or 4)
				end,
				GetGlyphAdvance = function(_, text)
					return (get_text_size(self, text))
				end,
			}
		)
		local result = pretext.layout_with_lines(prepared, max_width, line_height)

		if #result.lines == 0 then
			local width, height = get_text_size(self, word)
			out[#out + 1] = {
				type = "string",
				w = width,
				h = height,
				val = word,
			}
			return out
		end

		for _, line in ipairs(result.lines) do
			local width, height = get_text_size(self, line.text)
			out[#out + 1] = {
				type = "string",
				w = width,
				h = height,
				val = line.text,
			}
		end

		return out
	end

	local function solve_max_width(self, chunks)
		for i, chunk in ipairs(chunks) do
			if chunk.type == "font" then set_font(self, chunk.val) end

			if chunk.type == "string" and not chunk.val:find("^%s+$") then
				if chunk.val:utf8_length() > 1 then
					if not chunk.nolinebreak and chunk.w >= self.MaxWidth then
						list.remove(chunks, i)

						for offset, new_chunk in ipairs(additional_split(self, chunk.val, self.MaxWidth)) do
							new_chunk.old_chunk = chunk
							new_chunk.h = chunk.h
							list.insert(chunks, i + offset - 1, new_chunk)
						end
					end
				end
			end
		end

		local x = 0
		local y = 0
		local prev_line_i = 1
		local chunk_height = 0

		for i, chunk in ipairs(chunks) do
			if chunk.type == "font" then set_font(self, chunk.val) end

			if chunk.h > chunk_height then chunk_height = chunk.h end

			if
				not (
					chunk.type == "string" and
					chunk.val:find("^%s*$")
				) and
				chunk.type ~= "newline"
			then
				if x + chunk.w > self.MaxWidth then
					local left_over_space = x - self.MaxWidth

					if not chunk.nolinebreak then
						y = y + chunk_height + self.HeightSpacing
						x = 0
						chunk_height = 0
					end
				end
			end

			chunk.x = x
			chunk.y = y

			if chunk.type == "newline" then
				if not chunk.nolinebreak then
					y = y + chunk_height + self.HeightSpacing
					x = 0
					chunk_height = 0
				end

				chunk.w = 0
			end

			x = x + chunk.w
		end

		return chunks
	end

	local function build_chars(chunk)
		if not chunk.chars then
			set_font(chunk.markup, chunk.font)
			chunk.chars = {}
			local width = 0
			local str = chunk.val

			if str == "" and chunk.internal then str = " " end

			for i, char in ipairs(utf8.to_list(str)) do
				local char_width, char_height = get_text_size(chunk.markup, char)
				local x = chunk.x + width
				local y = chunk.y
				chunk.chars[i] = {
					x = x,
					y = y,
					w = char_width,
					h = char_height,
					right = x + char_width,
					top = y + char_height,
					char = char,
					i = i,
					chunk = chunk,
				}

				if chunk.internal then chunk.chars[i].internal = true end

				chunk.chars[i].unicode = #char > 1
				chunk.chars[i].length = #char
				width = width + char_width
			end

			if str == " " and chunk.internal then chunk.chars[1].char = "" end
		end
	end

	local function store_tag_info(self, chunks)
		local line = 0
		local width = 0
		local height = 0
		local last_y
		local font = self.DefaultFont or fonts.GetDefaultFont()
		local color = self.DefaultColor
		local chunk_line = {}
		local line_height = 0
		local line_width = 0
		self.chars = {}
		self.lines = {}
		local char_line = 1
		local char_line_pos = 0
		local char_line_str = {}

		for i, chunk in ipairs(chunks) do
			if chunk.type == "font" then
				font = chunk.val
			elseif chunk.type == "color" then
				color = chunk.reset and self.DefaultColor or chunk.val
			elseif chunk.type == "string" then
				chunk.font = font
				chunk.color = color
			end

			local w = chunk.x + chunk.w

			if w > width then width = w end

			local h = chunk.y + chunk.h

			if h > height then height = h end

			local prev_line_height = line_height

			if chunk.h > line_height then line_height = chunk.h end

			line_width = line_width + chunk.w

			if chunk.y ~= last_y then
				line = line + 1
				last_y = chunk.y

				for _, chunk in ipairs(chunk_line) do
					chunk.line_height = prev_line_height
					chunk.line_width = line_width
				end

				table.clear(chunk_line)
				line_height = chunk.h
				line_width = chunk.w
			end

			chunk.line = line
			chunk.markup = self
			chunk.build_chars = build_chars
			chunk.i = i
			chunk.real_i = chunk.real_i or i
			chunk.exp_env = {
				i = chunk.real_i,
				w = chunk.w,
				h = chunk.h,
				x = chunk.x,
				y = chunk.y,
				rand = math.random(),
			}

			if chunk.type == "custom" and not chunk.val.stop_tag then
				if
					self.tags[chunk.val.type].post_draw or
					self.tags[chunk.val.type].post_draw_chunks or
					self.tags[chunk.val.type].pre_draw_chunks
				then
					local current_width = 0
					local current_height = 0
					local width = 0
					local height = 0
					local last_y
					local tag_type = chunk.val.type
					local line = {}
					local start_found = 1
					local stops = {}
					local tag_chunk = chunk

					for i = i + 1, #chunks do
						local chunk = chunks[i]

						if chunk then
							chunk.tag_chunks = chunk.tag_chunks or {}
							chunk.tag_chunks[tag_chunk] = tag_chunk

							if not last_y then last_y = chunk.y end

							current_width = current_width + chunk.w

							if chunk.h > current_height then current_height = chunk.h end

							if last_y ~= chunk.y then
								if current_width > width then width = current_width end

								height = height + current_height
								current_height = 0
								current_width = 0
								last_y = chunk.y
							end

							chunk.i = i

							if chunk.type == "tag_stopper" then
								break
							elseif chunk.type == "custom" and chunk.val.type == tag_type then
								if not chunk.val.stop_tag then
									start_found = start_found + 1
								else
									list.insert(stops, chunk)

									if start_found == 1 then break end
								end
							else
								list.insert(line, chunk)
							end
						else
							break
						end
					end

					height = height + current_height

					if current_width > width then width = current_width end

					local stop_chunk = stops[start_found] or line[#line]

					if stop_chunk then
						stop_chunk.chunks_inbetween = line
						stop_chunk.start_chunk = chunk
						stop_chunk.tag_stop_draw = true
						local center_x = chunk.x + width / 2
						local center_y = chunk.y + height / 2
						chunk.tag_start_draw = true
						chunk.tag_center_x = center_x
						chunk.tag_center_y = center_y
						chunk.tag_height = height
						chunk.tag_width = width
						chunk.chunks_inbetween = line

						for _, chunk in ipairs(line) do
							chunk.tag_center_x = center_x
							chunk.tag_center_y = center_y
							chunk.tag_height = height
							chunk.tag_width = width
							chunk.chunks_inbetween = line
						end
					end
				else
					chunk.tag_start_draw = true
				end
			end

			do
				chunk.chars = nil

				if chunk.type == "string" then
					chunk:build_chars()

					for _, char in ipairs(chunk.chars) do
						list.insert(
							self.chars,
							{
								chunk = chunk,
								i = i,
								str = char.char,
								data = char,
								y = char_line,
								x = char_line_pos,
								unicode = char.unicode,
								length = char.length,
								internal = char.internal,
							}
						)
						char_line_pos = char_line_pos + 1
						list.insert(char_line_str, char.char)
					end
				elseif chunk.type == "newline" then
					local data = {}
					data.w = chunk.w
					data.h = line_height
					data.x = chunk.x
					data.y = chunk.y
					data.right = chunk.x + chunk.w
					data.top = chunk.y + chunk.h
					list.insert(
						self.chars,
						{
							chunk = chunk,
							i = i,
							str = "\n",
							data = data,
							y = char_line,
							x = char_line_pos,
						}
					)
					char_line = char_line + 1
					char_line_pos = 0
					list.insert(self.lines, list.concat(char_line_str, ""))
					table.clear(char_line_str)
				elseif chunk.w > 0 and chunk.h > 0 then
					list.insert(
						self.chars,
						{
							chunk = chunk,
							i = i,
							str = " ",
							data = {
								char = " ",
								w = chunk.w,
								h = chunk.h,
								x = chunk.x,
								y = chunk.y,
								top = chunk.y + chunk.h,
								right = chunk.x + chunk.w,
							},
							y = char_line,
							x = char_line_pos,
							unicode = 0,
							length = 0,
						}
					)
					char_line_pos = char_line_pos + 1
					list.insert(char_line_str, " ")
				end

				chunk.tag_center_x = chunk.tag_center_x or 0
				chunk.tag_center_y = chunk.tag_center_y or 0
				chunk.tag_width = chunk.tag_width or 0
				chunk.tag_height = chunk.tag_height or 0
			end

			list.insert(chunk_line, chunk)
		end

		for _, chunk in ipairs(chunk_line) do
			chunk.line_height = line_height
			chunk.line_width = line_width
		end

		for _, chunk in ipairs(chunks) do
			chunk.y = chunk.y + chunk.line_height - chunk.h

			if chunk.chars then
				for _, char in ipairs(chunk.chars) do
					char.top = char.y + chunk.line_height
					char.h = chunk.line_height
				end
			end

			chunk.right = chunk.x + chunk.w
			chunk.top = chunk.y + chunk.h
		end

		list.insert(self.lines, list.concat(char_line_str, ""))
		self.text = list.concat(self.lines, "\n")
		self.line_count = line
		self.width = width
		self.height = height

		if self.height < self.MinimumHeight then
			self.height = self.MinimumHeight
		end
	end

	function Markup:SuppressLayout(b)
		self.suppress_layout = b
	end

	function Markup:Invalidate()
		self.cached_gettext_tags = nil
		self.cached_gettext_tags = nil

		if self.suppress_layout then return end

		local chunks = prepare_chunks(self, self.editor.Buffer.chunks)
		solve_max_width(self, chunks)
		store_tag_info(self, chunks)
		self.prepared_chunks = chunks

		if self.editor.Cursor then
			self.caret_pos = self:CaretFromSubPos(self.editor.Cursor)
		end

		if self.select_start then
			self:SelectStart(self.select_start.x, self.select_start.y)
		end

		if self.select_stop then
			self:SelectStop(self.select_stop.x, self.select_stop.y)
		end

		if self.LightMode or self.SuperLightMode then
			self.light_mode_obj = self:CompileString()
		end

		if self.OnInvalidate then self:OnInvalidate() end
	end

	function Markup:CompileString()
		local last_font
		local strings = {}
		local data

		for _, chunk in ipairs(self.prepared_chunks) do
			if chunk.type == "string" or chunk.type == "newline" then
				if chunk.font then
					if chunk.font ~= last_font then
						data = {}
						list.insert(strings, {font = chunk.font, data = data})
					end
				end

				if data then
					list.insert(data, Vec2(chunk.x, chunk.y))
					list.insert(data, chunk.color)
					list.insert(data, chunk.val or "\n")
				end

				if chunk.font then last_font = chunk.font end
			end
		end

		local W, H = 0, 0

		for i, v in ipairs(strings) do
			local obj, w, h = v.font:CompileString(v.data)
			strings[i] = obj
			W = math.max(W, w)
			H = H + h
		end

		local obj = {}

		function obj:Draw(max_w)
			for _, v in ipairs(strings) do
				v:Draw(0, 0, max_w)
			end
		end

		self.width = W
		self.height = H
		return obj
	end
end

do
	function Markup:Backspace()
		self.editor:Backspace()
	end

	function Markup:Delete()
		self.editor:Delete()
	end

	function Markup:Indent(back)
		self.editor:Indent(back)
	end

	function Markup:Enter()
		self.editor:Enter()
	end
end

do
	function Markup:ResetCaretBlink()
		self.blink_offset = system.GetUnscaledElapsedTime() - 0.251
	end

	function Markup:SetCaretPosition(x, y)
		local caret = self:CaretFromPosition(x, y)

		if caret then
			self.editor.Cursor = caret.i
			self.caret_pos = caret
		end
	end

	function Markup:GetCaretPosition()
		return self.editor.Cursor
	end

	function Markup:SetCaretSubPosition(pos)
		self.editor.Cursor = pos
		self.caret_pos = self:CaretFromSubPos(pos)
	end

	function Markup:GetCaretSubPosition()
		return self.editor.Cursor
	end

	function Markup:CaretFromSubPos(i)
		local char = self.chars[i]

		if not char then
			if i > #self.chars and #self.chars > 0 then
				char = self.chars[#self.chars]
				local data = char.data
				local x = char.x + 1
				local y = char.y

				if char.str == "\n" then
					x = 0
					y = y + 1
				end

				return {
					px = data.right,
					py = data.y,
					x = x,
					y = y,
					h = data.h,
					w = data.w,
					i = i,
					char = char,
				}
			end

			return nil
		end

		local data = char.data
		return {
			px = data.x,
			py = data.y,
			x = char.x,
			y = char.y,
			h = data.h,
			w = data.w,
			i = i,
			char = char,
		}
	end

	function Markup:CaretFromPixels(x, y)
		local CHAR
		local POS
		local line_candidates = {}

		for i, char in ipairs(self.chars) do
			local data = char.data
			local line = line_candidates[char.y]

			if not line then
				line = {
					dist = math.huge,
					chars = {},
				}
				line_candidates[char.y] = line
			end

			local dist = 0

			if y < data.y then
				dist = data.y - y
			elseif y > data.top then
				dist = y - data.top
			end

			if dist < line.dist then line.dist = dist end

			list.insert(line.chars, {i, char})

			if x >= data.x and x <= data.right and y >= data.y and y <= data.top then
				POS = i
				CHAR = char

				break
			end
		end

		if not CHAR then
			local line = {}
			local best_line_dist = math.huge

			for _, candidate in pairs(line_candidates) do
				if candidate.dist < best_line_dist then
					best_line_dist = candidate.dist
					line = candidate.chars
				end
			end

			if #line > 0 then
				if x > line[#line][2].data.right then
					POS, CHAR = unpack(line[#line])
				elseif x < line[1][2].data.x then
					POS, CHAR = unpack(line[1])
				end
			end

			if not CHAR then
				for _, v in ipairs(line) do
					local i, char = unpack(v)

					if x < char.data.right then
						POS = i
						CHAR = self.chars[POS]

						break
					end
				end
			end
		end

		if not CHAR then
			POS = #self.chars
			CHAR = self.chars[POS]
		end

		local data = CHAR.data
		return {
			px = data.x,
			py = data.y,
			x = CHAR.x,
			y = CHAR.y,
			w = data.w,
			h = data.h,
			i = POS,
			char = CHAR,
			sub_pos = self:GetSubPosFromPosition(CHAR.x, CHAR.y),
		}
	end

	function Markup:CaretFromPosition(x, y)
		x = x or 0
		y = y or 0
		y = math.clamp(y, 1, #self.lines)
		x = math.clamp(x, 0, self.lines[y] and utf8.length(self.lines[y]) or 0)
		local CHAR
		local POS

		for i, char in ipairs(self.chars) do
			if char.y == y and char.x == x then
				CHAR = char
				POS = i

				break
			end
		end

		if not CHAR then
			if x == utf8.length(self.lines[#self.lines]) then
				POS = #self.chars - 1
				CHAR = self.chars[POS]
			end
		end

		if not CHAR then
			if y <= 1 then
				if x <= 0 then
					CHAR = self.chars[1]
					POS = 1
				else
					CHAR = self.chars[x + 1]
					POS = x + 1
				end
			elseif y >= #self.lines then
				local i = #self.chars - utf8.length(self.lines[#self.lines]) + x + 1
				CHAR = self.chars[i]
				POS = i
			end
		end

		local data = CHAR.data
		return {
			px = data.x,
			py = data.y,
			x = CHAR.x,
			y = CHAR.y,
			h = data.h,
			w = data.w,
			i = POS,
			char = CHAR,
			sub_pos = self:GetSubPosFromPosition(CHAR.x, CHAR.y),
		}
	end

	function Markup:AdvanceCaret(X, Y)
		if self.ControlDown then
			if X < 0 then
				self:SetCaretPosition(self:GetNextCharacterClassPosition(-1))
			elseif X > 0 then
				self:SetCaretPosition(self:GetNextCharacterClassPosition(1))
			end
		end

		local line = self.lines[self.caret_pos.y]
		local x, y = self.caret_pos.x or 0, self.caret_pos.y or 0

		if Y ~= 0 then
			local pixel_y = self.caret_pos.char.data.y

			if self.caret_pos.char.internal then
				pixel_y = self.chars[#self.chars - 1].data.y
			end

			if pixel_y > 0 or Y > 0 then
				local h = self.caret_pos.char.data.h

				if h == 0 and Y > 0 then return end

				if Y > 0 then
					pixel_y = pixel_y + h * Y + 1
				else
					pixel_y = pixel_y + h * Y + 1
				end

				if pixel_y <= self.height + 1 then
					local pcaret = self:CaretFromPixels(
						(self.real_x or self.caret_pos.char.data.x) + self.caret_pos.char.data.w / 2,
						pixel_y
					)
					y = pcaret.y
					x = pcaret.x
				end
			end
		elseif X ~= math.huge and X ~= -math.huge then
			x = x + X
			self.real_x = self:CaretFromPosition(x, y).char.data.x

			if X > 0 and x > utf8.length(line) and y < #self.lines and #self.lines > 1 then
				x = 0
				y = y + 1
			elseif X < 0 and x < 0 and y > 0 and self.lines[self.caret_pos.y - 1] then
				x = utf8.length(self.lines[self.caret_pos.y - 1])
				y = y - 1
			end
		else
			if X == math.huge then
				x = utf8.length(line)
				self.real_x = math.huge
			elseif X == -math.huge then
				local pos = #(line:match("^(%s*)") or "")

				if x == pos then pos = 0 end

				x = pos
				self.real_x = 0
			end
		end

		if x ~= self.caret_pos.x or y ~= self.caret_pos.y then
			if x < self.caret_pos.x then self.suppress_end_char = true end

			self:SetCaretPosition(x, y)
			self.suppress_end_char = false
		end

		self:ResetCaretBlink()
	end
end

do
	function Markup:SelectStart(x, y)
		local caret = self:CaretFromPixels(x, y)

		if caret then
			self.editor.SelectionStart = caret.i
			self.editor.Cursor = caret.i
		end
	end

	function Markup:SelectStop(x, y)
		local caret = self:CaretFromPixels(x, y)

		if caret then self.editor.Cursor = caret.i end
	end

	function Markup:GetSelectStart()
		local start, stop = self.editor:GetSelection()

		if start then return self:CaretFromSubPos(start) end
	end

	function Markup:GetSelectStop()
		local start, stop = self.editor:GetSelection()

		if stop then return self:CaretFromSubPos(stop) end
	end

	function Markup:SelectAll()
		self.editor:SelectAll()
	end

	function Markup:SelectCurrentWord()
		local caret = self.caret_pos

		if caret then
			local start = self.editor.Buffer:GetNextWordBoundary(caret.i, -1)
			local stop = self.editor.Buffer:GetNextWordBoundary(caret.i, 1)
			self.editor.SelectionStart = start
			self.editor.Cursor = stop
		end
	end

	function Markup:SelectCurrentLine()
		local caret = self.caret_pos

		if caret then
			local start = self.editor.Buffer:GetLineStart(caret.i)
			local stop = self.editor.Buffer:GetLineEnd(caret.i)
			self.editor.SelectionStart = start
			self.editor.Cursor = stop + 1
		end
	end

	function Markup:Unselect()
		self.editor.SelectionStart = nil
	end

	function Markup:GetText(tags)
		if tags then return self.editor.Buffer:GetFullText() end

		return self.editor:GetText()
	end

	function Markup:GetWrappedText()
		return self.text
	end

	function Markup:SetText(str, tags)
		self:Clear()
		self:AddString(str, tags)
		self:Invalidate()
	end

	function Markup:GetSelection(tags, start, stop)
		local START, STOP = self.editor:GetSelection()

		if not START then return "" end

		if tags then
			return self.editor.Buffer:GetFullTextSub(START, STOP)
		else
			return self.editor.Buffer:Sub(START, STOP - 1)
		end
	end

	function Markup:Undo()
		self.editor:Undo()
		self:Invalidate()
	end

	function Markup:DeleteSelection(skip_move)
		local res = self.editor:DeleteSelection()

		if res then self:Invalidate() end

		return res
	end
end

do
	function Markup:Copy(tags)
		return self:GetSelection(tags)
	end

	function Markup:Cut()
		local str = self:GetSelection()
		self:DeleteSelection()
		return str
	end

	function Markup:Paste(str)
		self.editor:Paste(str)
	end
end

do
	function Markup:OnCharInput(char)
		if not self.Editable then return end

		self.editor:OnCharInput(char)
		self:Invalidate()
	end

	function Markup:OnKeyInput(key)
		if not self.Editable then return end

		self.editor:SetShiftDown(self.ShiftDown)
		self.editor:SetControlDown(self.ControlDown)

		if self.ControlDown and key == "t" then
			local str = self:GetSelection(true)
			self:DeleteSelection()
			local pos = self.editor.Cursor
			local chunks = self:StringTagsToTable(str)
			self.editor.Buffer:InsertChunks(pos, chunks)
			self:Invalidate()
			return
		end

		self.editor:OnKeyInput(key)
		self:Invalidate()
		self:ResetCaretBlink()
	end

	function Markup:OnMouseInput(button, press)
		if not self.prepared_chunks then return end

		if button == "mwheel_up" or button == "mwheel_down" then return end

		local x, y = self:GetMousePosition():Unpack()
		local caret = self:CaretFromPixels(x, y)
		local chunk = caret.char.chunk

		if chunk.type == "custom" then
			if self:CallTagFunction(chunk, "mouse", button, press, x, y) == false then
				return
			end
		elseif chunk.tag_chunks then
			for chunk in pairs(chunk.tag_chunks) do
				if self:CallTagFunction(chunk, "mouse", button, press, x, y) == false then
					return
				end
			end
		end

		if button == "button_1" then
			if press then
				if self.last_click and self.last_click > system.GetUnscaledElapsedTime() then
					self.times_clicked = (self.times_clicked or 1) + 1
				else
					self.times_clicked = 1
				end

				if self.times_clicked == 2 then
					self.editor.Cursor = caret.i
					self.caret_pos = caret
					self:ResetCaretBlink()
					self:SelectCurrentWord()
				elseif self.times_clicked == 3 then
					self:SelectCurrentLine()
				end

				self.last_click = system.GetUnscaledElapsedTime() + 0.2

				if self.times_clicked > 1 then return end
			end

			if press then
				self.mouse_selecting = true
				self.editor.SelectionStart = caret.i
				self.editor.Cursor = caret.i
				self.caret_pos = caret
				self:ResetCaretBlink()
			else
				if self.mouse_selecting and caret then
					self.editor.Cursor = caret.i
					self.caret_pos = caret
					self:ResetCaretBlink()
				end

				if not self.Editable then
					local str = self:Copy(self.CopyTags)

					if str ~= "" then
						clipboard.Set(str)
						self:Unselect()
					end
				end

				self.mouse_selecting = false
			end
		end
	end
end

do
	local function set_font(self, font)
		if self.FixedSize == 0 then fonts.SetFont(font) end
	end

	function Markup:Update()
		local remove_start = nil
		local remove_stop = nil

		for i, chunk in ipairs(self.prepared_chunks) do
			if chunk.type == "start_fade" then
				if chunk.alpha <= 0 then
					remove_start = chunk

					for i = i + 1, #self.prepared_chunks do
						local chunk = self.prepared_chunks[i]

						if chunk.type == "end_fade" then
							remove_stop = chunk

							break
						end
					end

					break
				end
			end
		end

		if remove_start and remove_stop then
			self.need_layout = true
			local remove = false

			for i = #self.editor.Buffer.chunks, 1, -1 do
				local chunk = self.editor.Buffer.chunks[i]

				if chunk == remove_stop then
					table.remove(self.editor.Buffer.chunks, i)
					remove = true
				elseif chunk == remove_start then
					table.remove(self.editor.Buffer.chunks, i)

					break
				elseif remove then
					table.remove(self.editor.Buffer.chunks, i)
				end
			end
		end

		if self.need_layout and not self.suppress_layout then
			self:Invalidate()
			self.need_layout = false
		end

		if self.mouse_selecting then
			local x, y = self:GetMousePosition():Unpack()
			local caret = self:CaretFromPixels(x, y)

			if caret then
				self.editor.Cursor = caret.i
				self.caret_pos = caret
				self:ResetCaretBlink()
			end
		end
	end

	local started_tags = false

	function Markup:GetAdaptedColor(color)
		local cache = self.adapt_cache

		if not cache then
			cache = {count = 0}
			self.adapt_cache = cache
		end

		local key = math.floor(color.r * 255 + 0.5) * 16777216 + math.floor(color.g * 255 + 0.5) * 65536 + math.floor(color.b * 255 + 0.5) * 256 + math.floor(color.a * 255 + 0.5)
		local adapted = cache[key]

		if not adapted then
			if cache.count > 256 then
				table.clear(cache)
				cache.count = 0
			end

			adapted = color:GetAdjustedForBackground(self.Background, {target_contrast = self.AdaptContrast})
			cache[key] = adapted
			cache.count = cache.count + 1
		end

		return adapted
	end

	function Markup:Draw(max_w)
		if (self.LightMode or self.SuperLightMode) and self.light_mode_obj then
			render2d.SetColor(1, 1, 1, 1)
			self.light_mode_obj:Draw(max_w)

			if self.Selectable then self:DrawSelection() end

			if self.SuperLightMode then return end
		end

		if not self.prepared_chunks[1] then return end

		set_font(self, self.DefaultFont or fonts.GetDefaultFont())
		local default_color = self.DefaultColor
		render2d.SetColor(default_color.r, default_color.g, default_color.b, default_color.a)
		started_tags = false

		for i, chunk in ipairs(self.prepared_chunks) do
			if not chunk.internal then
				if not chunk.x then return end

				if
					(
						chunk.x + chunk.w >= self.cull_x and
						chunk.y + chunk.h >= self.cull_y and
						chunk.x - self.cull_x <= self.cull_w and
						chunk.y - self.cull_y <= self.cull_h
					)
					or
					(
						chunk.type == "start_fade" or
						chunk.type == "end_fade"
					)
				then
					if chunk.type == "start_fade" then
						local time = chunk.val - system.GetUnscaledElapsedTime()

						if time <= chunk.fade_time then
							chunk.alpha = math.clamp(time / chunk.fade_time, 0, 1)
						else
							chunk.alpha = 1
						end

						render2d.PushAlphaMultiplier(chunk.alpha)
					end

					if chunk.type == "string" and not self.LightMode then
						set_font(self, chunk.font)
						local c = chunk.color

						if c and self.AdaptColors and self.Background then
							c = self:GetAdaptedColor(c)
						end

						if self.Halo then
							render2d.DrawTextHalo(fonts.GetFont(), chunk.val, chunk.x, chunk.y, self.Halo, max_w)
						end

						if c then render2d.PushColor(c.r, c.g, c.b, c.a) end

						fonts.GetFont():DrawText(chunk.val, chunk.x, chunk.y, max_w)

						if c then render2d.PopColor() end
					elseif chunk.type == "custom" then
						if not chunk.draw_init_called and not chunk.val.stop_tag then
							self:CallTagFunction(chunk, "draw_init")
							chunk.draw_init_called = true
						end

						self.started_tags[chunk.val.type] = self.started_tags[chunk.val.type] or {}
						started_tags = true

						if chunk.tag_start_draw then
							if self:CallTagFunction(chunk, "pre_draw", chunk.x, chunk.y) then
								if self.tags[chunk.val.type].post_draw then
									list.insert(self.started_tags[chunk.val.type], chunk)
								end
							end

							if chunk.chunks_inbetween then
								for _, other_chunk in ipairs(chunk.chunks_inbetween) do
									self:CallTagFunction(chunk, "pre_draw_chunks", other_chunk)
								end
							end
						end

						if chunk.tag_stop_draw then
							if list.remove(self.started_tags[chunk.val.type]) then
								self:CallTagFunction(chunk.start_chunk, "post_draw", chunk.start_chunk.x, chunk.start_chunk.y)
							end
						end
					end

					if chunk.tag_stop_draw then
						if
							self.started_tags[chunk.start_chunk.val.type] and
							list.remove(self.started_tags[chunk.start_chunk.val.type])
						then
							self:CallTagFunction(chunk.start_chunk, "post_draw", chunk.start_chunk.x, chunk.start_chunk.y)
						end

						for _, other_chunk in ipairs(chunk.chunks_inbetween) do
							self:CallTagFunction(chunk.start_chunk, "post_draw_chunks", other_chunk)
						end
					end

					if chunk.type == "end_fade" then render2d.PopAlphaMultiplier() end

					if started_tags then
						if chunk.type == "tag_stopper" then
							for _, chunks in pairs(self.started_tags) do
								for _, chunk in ipairs(chunks) do
									self:CallTagFunction(chunk, "post_draw", chunk.x, chunk.y)
								end
							end

							table.clear(self.started_tags)
							started_tags = false
						end
					end

					chunk.culled = false
				else
					chunk.culled = true
				end
			end
		end

		if started_tags then
			for _, chunks in pairs(self.started_tags) do
				for _, chunk in ipairs(chunks) do
					self:CallTagFunction(chunk, "post_draw", chunk.x, chunk.y)
				end
			end

			table.clear(self.started_tags)
		end

		if self.Selectable then self:DrawSelection() end
	end

	local bands = {}

	function Markup:DrawSelection()
		local START = self:GetSelectStart()
		local END = self:GetSelectStop()

		if START and END then
			local color = self.SelectionColor
			render2d.SetTexture()
			render2d.SetColor(color.r, color.g, color.b)
			render2d.SetAlphaMultiplier(color.a)
			render2d.PushBorderRadius(2)
			local line, left, right, top, bottom
			local band_count = 0

			for i = START.i, END.i do
				local char = i < END.i and self.chars[i]
				local data = char and char.data
				local char_line = char and char.y

				if line and (not data or char_line ~= line) then
					local width = right - left

					if i < END.i then width = math.max(width, 5) end

					local index = band_count * 4
					bands[index + 1] = left
					bands[index + 2] = top
					bands[index + 3] = width
					bands[index + 4] = bottom
					band_count = band_count + 1
					line = nil
				end

				if data then
					if not line then
						line = char_line
						left = data.x
						right = data.x + data.w
						top = math.huge
						bottom = -math.huge
					else
						if data.x < left then left = data.x end

						if data.x + data.w > right then right = data.x + data.w end
					end

					local font = char.chunk.font

					if font then
						local glyph_top = data.y - font:GetDescent() / 2

						if glyph_top < top then top = glyph_top end

						if glyph_top + font:GetLineHeight() > bottom then
							bottom = glyph_top + font:GetLineHeight()
						end
					end
				end
			end

			for band = 0, band_count - 1 do
				local index = band * 4
				local y = bands[index + 2]
				local y2 = bands[index + 4]

				if band < band_count - 1 and bands[index + 6] < y2 then y2 = bands[index + 6] end

				render2d.DrawRect(bands[index + 1], y, bands[index + 3], y2 - y)
			end

			render2d.PopBorderRadius()
			render2d.SetAlphaMultiplier(1)

			if self.Editable and self.select_stop then
				self:DrawLineHighlight(self.select_stop.y)
			end
		elseif self.Editable then
			self:DrawCaret()
			self:DrawLineHighlight(self.caret_pos.char.y)
		end
	end

	function Markup:DrawLineHighlight(y)
		do
			return
		end

		local start_chunk = self:CaretFromPosition(0, y).char.chunk
		render2d.SetColor(1, 1, 1, 0.1)
		render2d.DrawRect(start_chunk.x, start_chunk.y, self.width, start_chunk.line_height)
	end

	function Markup:IsCaretVisible()
		return self.Editable and
			(
				system.GetUnscaledElapsedTime() - self.blink_offset
			) % 0.5 > 0.25
	end

	function Markup:DrawCaret()
		if self.caret_pos then
			local x = self.caret_pos.px
			local y = self.caret_pos.py
			local h = self.caret_pos.h

			if h < self.MinimumHeight then h = self.MinimumHeight end

			render2d.SetTexture()
			render2d.PushColor(
				self.CaretColor.r,
				self.CaretColor.g,
				self.CaretColor.b,
				self:IsCaretVisible() and self.CaretColor.a or 0
			)
			render2d.DrawRect(x, y, 2, h)
			render2d.PopColor()
		end
	end
end

return Markup:Register()
