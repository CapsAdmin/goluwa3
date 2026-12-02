local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local pixel_history = {}
local History = {}
History.__index = History
local SAMPLE_BYTES = 16

local function attachment_names(pipeline, fb)
	local names = {}

	for i in ipairs(fb.color_textures) do
		local target = pipeline.name == "gbuffer" and gbuffer_layout.targets[i]
		names[i] = target and target.texture or ("color" .. i)
	end

	return names
end

local function component_layout(format)
	local layout = {}

	for channel, bits in format:gmatch("([rgbad])(%d+)") do
		layout[#layout + 1] = {channel, tonumber(bits)}
	end

	return layout, format:match("_(%a+)$")
end

local function small_float(v, mantissa_bits)
	local exponent = bit.rshift(v, mantissa_bits)
	local mantissa = bit.band(v, bit.lshift(1, mantissa_bits) - 1)

	if exponent == 0 then return mantissa / 2 ^ mantissa_bits * 2 ^ -14 end

	return (1 + mantissa / 2 ^ mantissa_bits) * 2 ^ (exponent - 15)
end

local function decode(format, bytes)
	if format:find("pack32", 1, true) then
		local word = ffi.cast("uint32_t *", bytes)[0]

		if format:find("b10g11r11_ufloat", 1, true) then
			return {
				small_float(bit.band(word, 0x7FF), 6),
				small_float(bit.band(bit.rshift(word, 11), 0x7FF), 6),
				small_float(bit.band(bit.rshift(word, 22), 0x3FF), 5),
			}
		end

		return {word}
	end

	local layout, kind = component_layout(format)
	local out = {}
	local offset = 0

	for i, component in ipairs(layout) do
		local channel, bits = component[1], component[2]
		local p = bytes + offset
		local v

		if bits == 8 then
			v = p[0]

			if kind == "unorm" or kind == "srgb" then v = v / 255 end
		elseif bits == 16 then
			v = ffi.cast("uint16_t *", p)[0]

			if kind == "sfloat" then
				v = math.half2float(v)
			elseif kind == "unorm" then
				v = v / 65535
			end
		elseif bits == 32 then
			v = kind == "sfloat" and ffi.cast("float *", p)[0] or ffi.cast("uint32_t *", p)[0]
		end

		out[i] = v
		out[channel] = v
		offset = offset + bits / 8

		if offset >= SAMPLE_BYTES then break end
	end

	-- a combined depth stencil format copies only the depth aspect
	if format:sub(1, 1) == "d" then return {out[1]} end

	if format:sub(1, 1) == "b" and out.r then out[1], out[3] = out.r, out.b end

	return out
end

local function bytes_per_texel(texture)
	local format = texture.format

	if format:sub(1, 1) == "d" then return format:find("d32", 1, true) and 4 or 2 end

	return render.GetVulkanFormatSize(format)
end

function pixel_history.Start(config)
	local self = setmetatable({}, History)
	self.pixels = config.pixels
	self.frames = config.frames or 16
	self.textures = config.textures or {}
	self.callback = config.callback
	self.samples = {}
	self.capacity = config.capacity or 8192
	self.frame = 0
	self.buffer = render.CreateBuffer{
		byte_size = self.capacity * SAMPLE_BYTES,
		buffer_usage = {"transfer_dst"},
		memory_property = {"host_visible", "host_coherent", "host_cached"},
		label = "pixel history",
	}

	if config.passes then
		self.pass_filter = {}

		for _, name in ipairs(config.passes) do
			self.pass_filter[name] = true
		end
	end

	self.id = "pixel_history_" .. tostring(self):match("0x%x+")
	local last_serial

	event.AddListener("Render3DPassDrawn", self.id, function(pipeline, stage)
		if render.frame_serial ~= last_serial then
			last_serial = render.frame_serial
			self.frame = self.frame + 1

			if self.frame > self.frames then
				self:Stop()
				return
			end
		end

		if self.pass_filter and not self.pass_filter[pipeline.name] then return end

		local fb = pipeline.framebuffers and pipeline:GetDrawFramebuffer()

		if fb then
			local names = attachment_names(pipeline, fb)

			for i, texture in ipairs(fb.color_textures) do
				self:Capture(pipeline.name, stage, names[i], texture)
			end

			if fb.depth_texture then
				self:Capture(pipeline.name, stage, "depth", fb.depth_texture)
			end
		end

		for name, texture in pairs(self.textures) do
			if type(texture) == "function" then texture = texture() end

			if texture then self:Capture(pipeline.name, stage, name, texture) end
		end
	end)

	return self
end

function History:Capture(pass, stage, name, texture)
	local image = texture:GetImage()
	local cmd = render.GetCommandBuffer()
	local depth = texture.format:sub(1, 1) == "d"
	local old_layout = render.TransitionResourceTo(
		texture,
		"transfer_src_optimal",
		{cmd = cmd, srcStage = "all_commands", dstStage = "transfer"}
	)
	local width, height = image:GetWidth(), image:GetHeight()

	for _, pixel in ipairs(self.pixels) do
		local x, y = pixel[1], pixel[2]

		if #self.samples < self.capacity and x < width and y < height then
			local index = #self.samples
			self.samples[index + 1] = {
				frame = self.frame,
				pass = pass,
				stage = stage,
				name = name,
				x = x,
				y = y,
				format = texture.format,
				offset = index * SAMPLE_BYTES,
				bytes = bytes_per_texel(texture),
			}
			cmd:CopyImageToBuffer{
				image = image,
				buffer = self.buffer,
				buffer_offset = index * SAMPLE_BYTES,
				aspect_mask = depth and "depth" or "color",
				x = x,
				y = y,
				width = 1,
				height = 1,
			}
		end
	end

	if old_layout ~= "transfer_src_optimal" then
		render.TransitionResourceFrom(
			texture,
			old_layout,
			{cmd = cmd, srcStage = "transfer", dstStage = "all_commands"}
		)
	end
end

function History:Stop()
	if self.stopped then return end

	self.stopped = true
	event.RemoveListener("Render3DPassDrawn", self.id)

	-- the last frame's copies are still recording, so the readback waits for them on the next update
	event.AddListener("Update", self.id, function()
		render.GetDevice():WaitIdle()
		local data = ffi.cast("uint8_t *", self.buffer:Map())

		for _, sample in ipairs(self.samples) do
			local bytes = ffi.new("uint8_t[?]", SAMPLE_BYTES)
			ffi.copy(bytes, data + sample.offset, sample.bytes)
			sample.raw = ffi.string(bytes, sample.bytes)
			sample.value = decode(sample.format, bytes)
		end

		self.buffer:Remove()
		self.buffer = nil
		event.RemoveListener("Update", self.id)

		if self.callback then self.callback(self) end

		return event.destroy_tag
	end)
end

function History:IsDone()
	return self.stopped and self.buffer == nil
end

local function format_value(sample, value)
	local hex = sample.format:find("uint", 1, true) and not sample.format:find("ufloat", 1, true)
	local parts = {}

	for i = 1, #value do
		parts[i] = hex and ("%08x"):format(value[i]) or ("%.4f"):format(value[i])
	end

	return table.concat(parts, ",")
end

function History:Format(filter)
	local lines = {}

	for _, s in ipairs(self.samples) do
		if not filter or filter(s) then
			lines[#lines + 1] = (
				"f%-3d %4d,%-4d %-24s %-8s %-12s %s"
			):format(s.frame, s.x, s.y, s.pass, s.stage, s.name, format_value(s, s.value))
		end
	end

	return table.concat(lines, "\n")
end

function History:Changes(period)
	local seen = {}
	local changes = {}

	for _, s in ipairs(self.samples) do
		local key = s.x .. "," .. s.y .. "," .. s.pass .. "," .. s.stage .. "," .. s.name
		local by_frame = seen[key] or {}
		seen[key] = by_frame
		by_frame[s.frame] = s
		local before = by_frame[s.frame - period]

		if before and before.raw ~= s.raw then
			changes[#changes + 1] = {before = before, after = s}
		end
	end

	return changes
end

function History:FormatChanges(period)
	local lines = {}

	for _, c in ipairs(self:Changes(period)) do
		local s = c.after
		lines[#lines + 1] = (
			"f%-3d %4d,%-4d %-24s %-8s %-12s %s -> %s"
		):format(
			s.frame,
			s.x,
			s.y,
			s.pass,
			s.stage,
			s.name,
			format_value(s, c.before.value),
			format_value(s, s.value)
		)
	end

	return table.concat(lines, "\n")
end

return pixel_history
