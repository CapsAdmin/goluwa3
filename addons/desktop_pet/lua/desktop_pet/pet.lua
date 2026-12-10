local Vec2 = import("goluwa/structs/vec2.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local input = import("goluwa/input.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local system = import("goluwa/system.lua")
local definition = import("lua/desktop_pet/definition.lua")
local open_debug_menu = import("lua/desktop_pet/debug_menu.lua")
local META = Panel:CreateTemplate("desktop_pet")
META.CMP.transform = {}
META.CMP.visual = {}
META.CMP.mouse_input = {}
META.CMP.layout = {Floating = true}
META:GetSet("Definition", nil)

META:GetSet("SpriteScale", 1, function(self, scale)
	local def = self.Definition
	self.transform:SetSize(Vec2(def.sprite_w * scale, def.sprite_h * scale))
end)

local MAX_PETS = 50
local MAX_CHILD_DEPTH = 5
local MAX_TICKS_PER_FRAME = 8
local MIN_RESIZE_PIXELS = 8

local function now_ms()
	return system.GetElapsedTime() * 1000
end

local function truncate(v)
	return v >= 0 and math.floor(v) or math.ceil(v)
end

local function is_obstacle(self, child)
	return child ~= self and child.visual and child.visual.Visible
end

function META:OnCreate()
	local def = self.Definition
	self.transform:SetSize(Vec2(def.sprite_w * self.SpriteScale, def.sprite_h * self.SpriteScale))
	self._pos_x = 0
	self._pos_y = 0
	self._offset_y = 0
	self._opacity = 0
	self._step = 0
	self._skin = 0
	self._frame = nil
	self._moving_left = true
	self._window = nil
	self._window_x = 0
	self._window_y = 0
	self._window_w = 0
	self._dragging = false
	self._resizing = false
	self._tossing = false
	self._leaving = false
	self._interval = 1000
	self._next_tick = math.huge
	self._child_depth = 0
	self._motion = {from_x = 0, from_y = 0, to_x = 0, to_y = 0, start = 0, duration = 0}
	self._drag_samples = {}
	self:AddGlobalEvent("Update")
end

function META:GetSpriteSize()
	local size = self.transform.Size
	return size.x, size.y
end

function META:GetScreen()
	local size = self:GetParent().transform.Size
	return size.x, size.y
end

function META:Evaluate(expr)
	local w, h = self:GetScreen()
	return definition.Evaluate(
		expr,
		self.Definition,
		w,
		h,
		self.SpriteScale,
		self._parent_x,
		self._parent_y,
		self._parent_flipped
	)
end

function META:IsChild()
	return self._child_depth > 0
end

function META:GetAnimationID()
	return self._anim and self._anim.id or 0
end

do
	function META:ResetMotion()
		local m = self._motion
		m.from_x, m.from_y = self._pos_x, self._pos_y + self._offset_y
		m.to_x, m.to_y = m.from_x, m.from_y
		m.duration = 0
		self:ApplyMotion(now_ms())
	end

	function META:SampleMotion(now)
		local m = self._motion
		local t = m.duration <= 0 and 1 or math.clamp((now - m.start) / m.duration, 0, 1)
		return m.from_x + (m.to_x - m.from_x) * t, m.from_y + (m.to_y - m.from_y) * t
	end

	function META:QueueMotion(duration)
		local now = now_ms()
		local m = self._motion
		m.from_x, m.from_y = self:SampleMotion(now)
		m.to_x, m.to_y = self._pos_x, self._pos_y + self._offset_y
		m.start = now
		m.duration = math.max(1, duration)
	end

	function META:IsMoving(now)
		local m = self._motion
		return now < m.start + m.duration and (m.from_x ~= m.to_x or m.from_y ~= m.to_y)
	end

	function META:ApplyMotion(now)
		local x, y = self:SampleMotion(now)
		local pos = self.transform.Position

		if pos.x ~= math.round(x) or pos.y ~= math.round(y) then
			self.transform:SetPosition(Vec2(x, y))
		end
	end
end

function META:PickSkin()
	local skins = self.Definition.skins

	if skins <= 1 then return end

	local taken = {}
	local taken_count = 0

	for _, other in ipairs(self:GetParent():GetChildren()) do
		if
			other ~= self and
			other.Name == "desktop_pet" and
			other.Definition == self.Definition and
			not other:IsChild()
			and
			other:GetAnimationID() ~= self.Definition.kill_id
		then
			taken[other._skin] = true
			taken_count = taken_count + 1
		end
	end

	local skin = math.random(0, skins - 1)

	if taken_count < skins then
		for _ = 1, skins do
			if taken[skin] then skin = (skin + 1) % skins end
		end
	end

	self._skin = skin
end

function META:Play(spawn)
	local def = self.Definition
	self:PickSkin()
	self._step = 0
	self._window = nil
	spawn = spawn or definition.GetRandomSpawn(def)
	local spawn_x = spawn and self:Evaluate(spawn.x) or 0
	self._pos_y = spawn and self:Evaluate(spawn.y) or 0
	self._pos_x = spawn_x

	if not self._moving_left then
		local screen_w = self:GetScreen()
		local w = self:GetSpriteSize()
		self._pos_x = screen_w - spawn_x - w
	end

	self._offset_y = 0
	self._leaving = false
	self:ResetMotion()
	self:SetNewAnimation(spawn and spawn.next or next(def.animations))
	self._opacity = 0
end

function META:PlayChild(child)
	self._step = 0
	self._window = nil
	self._pos_y = self:Evaluate(child.y)
	self._pos_x = self:Evaluate(child.x)
	self._offset_y = 0
	self._opacity = 1
	self._leaving = false
	self:ResetMotion()
	self:SetNewAnimation(child.next)
end

function META:Kill()
	for _, child in ipairs(list.copy(self:GetParent():GetChildren())) do
		if child.Name == "desktop_pet" and child._spawner == self then child:Remove() end
	end

	if self.Definition.kill_id > 1 then
		self:SetNewAnimation(self.Definition.kill_id)
	else
		self:Remove()
	end
end

function META:SpawnChildren(id)
	local children = self.Definition.children[id]

	if not children or self._child_depth >= MAX_CHILD_DEPTH then return end

	local parent = self:GetParent()

	for _, info in ipairs(children) do
		local count = 0

		for _, other in ipairs(parent:GetChildren()) do
			if other.Name == "desktop_pet" then count = count + 1 end
		end

		if count >= MAX_PETS then break end

		local child = META.New{Parent = parent, Definition = self.Definition, SpriteScale = self.SpriteScale}
		child._child_depth = self._child_depth + 1
		child._spawner = self
		child._parent_x = self._pos_x
		child._parent_y = self._pos_y + self._offset_y
		child._parent_flipped = not self._moving_left
		child._moving_left = self._moving_left
		child._skin = self._skin
		child:PlayChild(info)
	end
end

function META:SetNewAnimation(id)
	self._pending_id = nil

	if self:GetAnimationID() == self.Definition.kill_id then return end

	local settled = not self._dragging and
		not self._resizing and
		not self._tossing and
		not self._leaving

	if settled then self:ResetMotion() end

	if id < 0 then
		self:Play()
		return
	end

	local def = self.Definition
	local anim = def.animations[id] or
		error("desktop_pet: " .. def.title .. " has no animation " .. id)
	local scale = self.SpriteScale
	local frames = #anim.frames
	local repeat_count = self:Evaluate(anim.repeat_count)
	local total_steps

	if anim.repeat_count.dynamic then
		total_steps = frames + (frames - anim.repeat_from) * repeat_count
	elseif anim.repeat_from > 0 then
		total_steps = frames + (frames - anim.repeat_from - 1) * repeat_count
	else
		total_steps = frames + frames * repeat_count
	end

	self._step = -1
	self._kill_fade = nil
	self._anim = {
		id = id,
		def = anim,
		total_steps = total_steps,
		start_x = self:Evaluate(anim.start.x) * scale,
		start_y = self:Evaluate(anim.start.y) * scale,
		start_interval = self:Evaluate(anim.start.interval),
		start_offset = anim.start.offset_y * scale,
		start_opacity = anim.start.opacity,
		end_x = self:Evaluate(anim["end"].x) * scale,
		end_y = self:Evaluate(anim["end"].y) * scale,
		end_interval = self:Evaluate(anim["end"].interval),
		end_offset = anim["end"].offset_y * scale,
		end_opacity = anim["end"].opacity,
	}

	if settled then
		self._offset_y = self._anim.start_offset
		self:ResetMotion()
	end

	self:SpawnChildren(id)
	self._interval = self._anim.start_interval
	self._next_tick = now_ms() + self._interval
end

function META:SkinOffset(frame)
	local skins = self.Definition.skins

	if skins <= 1 then return frame end

	local range = math.floor(self.Definition.tile_count / skins)

	if frame < range then return frame + range * self._skin end

	return frame
end

function META:CompleteNaturalTransition(id, landed_on_window)
	self:SetNewAnimation(id)

	if id < 0 or not self:IsValid() then return end

	if landed_on_window and self._anim.start_y ~= 0 then self._window = nil end

	self._interval = 1
	self._frame = self:SkinOffset(self._anim.def.frames[1])
end

function META:IsWindowMoved(window)
	local pos = window.transform.Position
	return pos.y ~= self._window_y or
		pos.x ~= self._window_x or
		window.transform.Size.x ~= self._window_w
end

function META:StoreWindowRect(window)
	local pos = window.transform.Position
	self._window_x = pos.x
	self._window_y = pos.y
	self._window_w = window.transform.Size.x
end

function META:IsCovered(window, check_moved)
	if not window:IsValid() or not window.visual.Visible then return true end

	if check_moved and self:IsWindowMoved(window) then return true end

	local top = window.transform.Position.y
	local w = self:GetSpriteSize()
	local above = false

	for _, other in ipairs(self:GetParent():GetChildren()) do
		if above and other.Name ~= "desktop_pet" and is_obstacle(self, other) then
			local pos = other.transform.Position
			local size = other.transform.Size

			if
				pos.y < top and
				pos.y + size.y > top and
				pos.x < self._pos_x and
				pos.x + size.x > self._pos_x + w
			then
				return true
			end
		end

		if other == window then above = true end
	end

	return false
end

function META:FollowWindow()
	local window = self._window

	if not window:IsValid() or not window.visual.Visible then return false end

	if not self:IsWindowMoved(window) then return false end

	local pos = window.transform.Position
	local old_w = self._window_w
	local ratio = old_w > 0 and window.transform.Size.x / old_w or 1
	local dy = pos.y - self._window_y
	local old_x = self._window_x
	self._pos_x = pos.x + (self._pos_x - old_x) * ratio
	self._pos_y = self._pos_y + dy
	local m = self._motion
	m.from_x = pos.x + (m.from_x - old_x) * ratio
	m.to_x = pos.x + (m.to_x - old_x) * ratio
	m.from_y = m.from_y + dy
	m.to_y = m.to_y + dy
	self:StoreWindowRect(window)
	return true
end

function META:IsWindowSideHit(x, y, window)
	if x == 0 then return false end

	local pos = window.transform.Position
	local size = window.transform.Size
	local w, h = self:GetSpriteSize()
	local screen_w = self:GetScreen()
	local left, top, right, bottom = pos.x, pos.y, pos.x + size.x, pos.y + size.y

	if
		self._pos_y + y >= bottom or
		self._pos_y + y + h <= top or
		self:IsCovered(window, false)
	then
		return false
	end

	if x < 0 then
		return self._pos_x + x <= right and
			self._pos_x + x >= right + x and
			right < screen_w - w
	end

	return self._pos_x + x + w >= left and self._pos_x + x + w <= left + x and left > w
end

function META:FallDetect(y)
	if y <= 0 then return -1 end

	local w, h = self:GetSpriteSize()
	local children = self:GetParent():GetChildren()

	for i = #children, 1, -1 do
		local other = children[i]

		if is_obstacle(self, other) then
			local pos = other.transform.Position
			local size = other.transform.Size

			if
				self._pos_y + h < pos.y and
				self._pos_y + h + y >= pos.y and
				self._pos_x >= pos.x - w / 2 and
				self._pos_x + w <= pos.x + size.x + w / 2 and
				self._pos_y > 20
			then
				self._window = other
				self:StoreWindowRect(other)

				if not self:IsCovered(other, false) then return pos.y end

				self._window = nil
			end
		end
	end

	return -1
end

do
	local function interact_matches(entry, only, horizontal_plus)
		return entry.only == only or
			entry.only == "none" or
			entry.only == "petSide" or
			entry.only == "vertical+" or
			(
				horizontal_plus and
				entry.only == "horizontal+"
			)
	end

	local function is_side_border(entry)
		return entry.probability ~= 0 and
			(
				entry.only == "petSide" or
				entry.only == "none" or
				entry.only == "vertical+"
			)
	end

	local function collect_interactions(out, anim, trigger_id, only, direction)
		local horizontal_plus = only == "horizontal" or only == "window" or only == "taskbar"

		for _, entry in ipairs(anim.def.interact) do
			if
				entry.probability ~= 0 and
				entry.trigger == trigger_id and
				interact_matches(entry, only, horizontal_plus) and
				(
					entry.direction == direction or
					entry.direction == "any"
				)
			then
				out[#out + 1] = entry
			end
		end

		return out
	end

	local function get_direction(a, b)
		local aw = a:GetSpriteSize()
		local bw = b:GetSpriteSize()

		if
			(
				a._moving_left and
				b._pos_x < a._pos_x
			)
			or
			(
				not a._moving_left and
				b._pos_x + bw > a._pos_x + aw
			)
		then
			return "infront"
		end

		return "behind"
	end

	function META:InteractWith(other, only)
		local anim = self._anim
		local other_anim = other._anim
		local mine = collect_interactions({}, anim, other_anim.id, only, get_direction(self, other))
		local theirs = collect_interactions({}, other_anim, anim.id, only, get_direction(other, self))
		local id = #mine > 0 and definition.PickNext(mine, "none") or -1
		local other_id = #theirs > 0 and definition.PickNext(theirs, "none") or -1

		if id >= 0 and other_id >= 0 then
			other:SetNewAnimation(other_id)
			return id
		end

		local same_direction = self._moving_left == other._moving_left or
			(
				self._moving_left and
				other._pos_x > self._pos_x
			)
			or
			(
				not self._moving_left and
				other._pos_x < self._pos_x
			)
		local common = {}

		if
			not same_direction and
			#mine + #theirs == 0 and
			anim.def.border and
			other_anim.def.border
		then
			for _, entry in ipairs(anim.def.border) do
				if is_side_border(entry) then
					for _, other_entry in ipairs(other_anim.def.border) do
						if other_entry.id == entry.id and is_side_border(other_entry) then
							common[#common + 1] = entry

							break
						end
					end
				end
			end
		end

		if #common > 0 then
			id = definition.PickNext(common, "petSide")

			if id >= 0 then other_id = id end
		else
			if #mine == 0 then id = definition.PickNext(anim.def.border, "petSide") end

			if #theirs == 0 and not same_direction then
				other_id = definition.PickNext(other_anim.def.border, "petSide")
			end
		end

		if other_id >= 0 then other:SetNewAnimation(other_id) end

		return id
	end
end

function META:NextStep()
	if self._pending_id then
		self:CompleteNaturalTransition(self._pending_id, self._pending_window_landing)
		return
	end

	local anim = self._anim
	local def = anim.def
	local frames = #def.frames
	local step = self._step
	local total = anim.total_steps
	local sprite_step = step

	if not self._dragging and not self._tossing and anim.id ~= self.Definition.kill_id then
		sprite_step = math.min(sprite_step, total - 1)
	end

	if sprite_step < frames then
		self._frame = self:SkinOffset(def.frames[sprite_step + 1])
	else
		local index = (
				sprite_step - frames + def.repeat_from
			) % (
				frames - def.repeat_from
			) + def.repeat_from
		self._frame = self:SkinOffset(def.frames[index + 1])
	end

	if not self._tossing then
		self._interval = anim.start_interval + truncate((anim.end_interval - anim.start_interval) * step / total)
	end

	local movement_duration = self._interval
	self._opacity = anim.start_opacity + (anim.end_opacity - anim.start_opacity) * step / total
	self._offset_y = anim.start_offset + truncate((anim.end_offset - anim.start_offset) * step / total)

	if self._dragging or self._resizing or self._tossing then return end

	local x = anim.start_x
	local y = anim.start_y

	if total > 1 then
		x = x + (anim.end_x - anim.start_x) * step / (total - 1)
		y = y + (anim.end_y - anim.start_y) * step / (total - 1)
	end

	local new_animation = false
	local next_animation = -1
	local landed_on_window = false
	local leaving_screen = false

	if not self._moving_left then x = -x end

	local w, h = self:GetSpriteSize()
	local screen_w, screen_h = self:GetScreen()
	local hitting_taskbar = self._pos_y + y >= screen_h - h
	local hitting_top = self._pos_y + y < 0

	if x ~= 0 then
		if (x < 0 and self._pos_x + x <= 0) or (x > 0 and self._pos_x + x >= screen_w - w) then
			local border = definition.PickNext(def.border, "vertical")

			if border >= 0 then
				self._pos_x = x < 0 and 0 or screen_w - w
				x = 0
				next_animation = border
				new_animation = true
			else
				leaving_screen = true
			end
		else
			for _, other in ipairs(self:GetParent():GetChildren()) do
				if is_obstacle(self, other) and self:IsWindowSideHit(x, y, other) then
					local border

					if other.Name == "desktop_pet" then
						local only = "none"

						if hitting_taskbar then
							only = "taskbar"
						elseif hitting_top then
							only = "horizontal"
						elseif self._window then
							only = "window"
						end

						border = self:InteractWith(other, only)
					else
						border = definition.PickNext(def.border, "windowSide")
					end

					if border >= 0 and border ~= anim.id then
						local pos = other.transform.Position
						self._pos_x = x < 0 and pos.x + other.transform.Size.x or pos.x - w
						x = 0
						next_animation = border
						new_animation = true
					end

					break
				end
			end
		end

		local window = self._window

		if window and window:IsValid() then
			local left = window.transform.Position.x
			local right = left + window.transform.Size.x

			if (x < 0 and self._pos_x + x < left) or (x > 0 and self._pos_x + x + w > right) then
				local border = definition.PickNext(def.border, "window")

				if border >= 0 then
					self._pos_x = x < 0 and left or right - w
					x = 0
					next_animation = border
					new_animation = true
				else
					self._window = nil
				end
			end
		end
	end

	if new_animation or leaving_screen then

	elseif y > 0 then
		if hitting_taskbar then
			local border = definition.PickNext(def.border, "taskbar")

			if border >= 0 then
				self._pos_y = screen_h - h
				self._offset_y = 0
				y = 0
				next_animation = border
				new_animation = true
			end
		else
			local window_top = self:FallDetect(truncate(y))

			if window_top > 0 then
				local border = definition.PickNext(def.border, "window")

				if border >= 0 then
					self._pos_y = window_top - h
					self._offset_y = 0
					y = 0
					next_animation = border
					new_animation = true
					landed_on_window = true
				end
			end
		end
	elseif y < 0 and hitting_top then
		local border = definition.PickNext(def.border, "horizontal")

		if border >= 0 then
			self._pos_y = 0
			y = 0
			next_animation = border
			new_animation = true
		else
			leaving_screen = true
		end
	end

	if not new_animation and step >= total then
		if def.action == "flip" then self._moving_left = not self._moving_left end

		local next_id

		if self._window then
			next_id = definition.PickNext(def.next, "window")
		elseif
			self._pos_x < -w or
			self._pos_x > screen_w or
			self._pos_y < -h or
			self._pos_y > screen_h
		then
			next_id = -1
		else
			next_id = definition.PickNext(def.next, self._pos_y + h + y >= screen_h - 2 and "taskbar" or "none")
		end

		if anim.id == self.Definition.kill_id then
			local fade = self._kill_fade or 1
			self._kill_fade = fade - 0.1
			self._opacity = fade

			if fade <= 0.1 then
				self:Remove()
				return
			end
		elseif next_id >= 0 then
			next_animation = next_id
			new_animation = true
		elseif self:IsChild() then
			self:Remove()
			return
		else
			self:Play()
			return
		end
	elseif not new_animation and def.gravity then
		if not self._window then
			if not hitting_taskbar then
				if self._pos_y + y + 3 >= screen_h - h then
					y = screen_h - truncate(self._pos_y) - h
				else
					next_animation = definition.PickNext(def.gravity, "none")
					new_animation = true
				end
			end
		elseif step > 0 and self:IsCovered(self._window, true) then
			if not self:FollowWindow() then
				self._window = nil
				next_animation = definition.PickNext(def.gravity, "window")
				new_animation = true
			end
		end
	end

	self._pos_x = self._pos_x + x
	self._pos_y = self._pos_y + y

	if leaving_screen then
		self._leaving = true

		if
			self._pos_x + w < 0 or
			self._pos_x > screen_w or
			self._pos_y + self._offset_y + h < 0
		then
			self._step = self._step + math.floor(frames / 3)
		end

		self:ResetMotion()
	elseif self._leaving then
		self._leaving = false
		self:ResetMotion()
	else
		self:QueueMotion(movement_duration)
	end

	if new_animation then
		if not self._leaving and self:IsMoving(now_ms()) then
			self._pending_id = next_animation
			self._pending_window_landing = landed_on_window
			self._interval = movement_duration
		else
			self:CompleteNaturalTransition(next_animation, landed_on_window)
		end
	end
end

function META:Tick()
	if self._step < 0 then self._step = 0 end

	self:NextStep()

	if not self:IsValid() then return end

	self._step = self._step + 1
	self._next_tick = now_ms() + self._interval
end

do
	function META:AddDragSample(now)
		local samples = self._drag_samples
		local last = samples[#samples]

		if last and now <= last.time then return end

		samples[#samples + 1] = {time = now, x = self._pos_x, y = self._pos_y}

		while #samples > 2 and samples[2].time <= now - 80 do
			list.remove(samples, 1)
		end
	end

	function META:GetTossForce(now)
		local samples = self._drag_samples

		if #samples < 2 then return 0, 0 end

		local first, last = samples[1], samples[#samples]
		local elapsed = last.time - first.time

		if elapsed < 8 or now - last.time > 80 then return 0, 0 end

		return (last.x - first.x) / elapsed * 10, (last.y - first.y) / elapsed * 10
	end

	function META:UpdateDrag(now)
		local mouse = self:GetParent().transform:GlobalToLocal(self.mouse_input:GetGlobalMousePosition())
		self._pos_x = mouse.x - self._drag_anchor_x
		self._pos_y = mouse.y - self._drag_anchor_y
		self._offset_y = 0
		self:AddDragSample(now)
		self:ResetMotion()
	end

	function META:OnMouseInput(button, press, local_pos)
		local now = now_ms()

		if button == "button_2" and press then
			self._menu = open_debug_menu(self)
			return true
		end

		if button ~= "button_1" or self:IsChild() then return end

		if press and input.IsControlDown() and self:IsOverResizeHandle(local_pos) then
			self._resizing = true
			self._pos_x, self._pos_y = self:SampleMotion(now)
			self._resize_bottom = self._pos_y + select(2, self:GetSpriteSize())
			self._offset_y = 0
			self:ResetMotion()
			self.mouse_input:SetCursorOverride("top_right_resize")
		elseif press then
			self._window = nil
			self._pos_x, self._pos_y = self:SampleMotion(now)
			self._offset_y = 0
			self:MoveTo(Panel.World)
			self:BringToFront()
			self._dragging = true
			self._tossing = false
			self._drag_anchor_x = local_pos.x
			self._drag_anchor_y = local_pos.y
			list.clear(self._drag_samples)
			self:AddDragSample(now)
			self:SetNewAnimation(self.Definition.drag_id)
		elseif self._dragging then
			self:UpdateDrag(now)
			local fx, fy = self:GetTossForce(now)
			local target = self.mouse_input:GetHoveredObjectBelow(self.mouse_input:GetGlobalMousePosition())

			while target.Name == "desktop_pet" do
				target = target:GetParent()
			end

			self:MoveTo(target)
			self:BringToFront()

			if math.sqrt(fx * fx + fy * fy) > 5 then
				if self.Definition.toss_id ~= -1 then
					self:SetNewAnimation(self.Definition.toss_id)
				end

				self._tossing = true
				self._toss_x = fx
				self._toss_vy = fy
				self._toss_time = now
				self._interval = 30
				self._next_tick = now + 30
			else
				self:SetNewAnimation(self.Definition.fall_id)
			end

			self._dragging = false
			self:ResetMotion()
		elseif self._resizing then
			self._resizing = false
			self.mouse_input:ClearCursorOverride()
		end

		return true
	end
end

function META:TossWindowSide()
	if self._toss_x == 0 then return 0 end

	local w = self:GetSpriteSize()

	for _, other in ipairs(self:GetParent():GetChildren()) do
		if
			is_obstacle(self, other) and
			self:IsWindowSideHit(self._toss_x, self._toss_vy, other)
		then
			local pos = other.transform.Position

			if self._toss_x < 0 then return pos.x + other.transform.Size.x end

			return pos.x - w
		end
	end

	return 0
end

function META:AdvanceToss(now)
	local dt = math.clamp(now - self._toss_time, 0, 50) / 30
	self._toss_time = now

	if dt == 0 then return end

	local w, h = self:GetSpriteSize()
	local screen_w, screen_h = self:GetScreen()
	local window_side = self:TossWindowSide()
	local next_x = self._pos_x + self._toss_x * dt
	local area_right = screen_w - w

	if next_x < 0 or next_x > area_right or window_side ~= 0 then
		local edge

		if next_x < 0 then
			edge = 0
		elseif next_x > area_right then
			edge = area_right
		else
			edge = window_side
		end

		next_x = edge - (next_x - edge) * 0.5
		self._toss_x = self._toss_x * -0.5
	end

	self._pos_x = math.clamp(next_x, 0, area_right)
	local dy = self._toss_vy * dt + 0.75 * dt * dt
	self._toss_vy = self._toss_vy + 1.5 * dt
	local window_top = dy > 0 and self:FallDetect(math.ceil(dy)) or -1
	local ground = screen_h - h
	local land = self._pos_y + dy >= ground

	if window_top ~= -1 and window_top - h <= ground then
		ground = window_top - h
		land = true
	end

	self._pos_y = land and ground or self._pos_y + dy
	self._offset_y = 0
	self:ResetMotion()

	if land then
		if
			(
				self._toss_x < 0 and
				not self._moving_left
			)
			or
			(
				self._toss_x > 0 and
				self._moving_left
			)
		then
			self._moving_left = not self._moving_left
		end

		self._tossing = false
		self:SetNewAnimation(
			self._toss_vy < 40 and
				self.Definition.fall_soft_id or
				self.Definition.fall_hard_id
		)
	end
end

function META:MoveTo(parent)
	local global = self:GetParent().transform:LocalToGlobal(Vec2(self._pos_x, self._pos_y))
	self:SetParent(parent)
	local pos = self:GetParent().transform:GlobalToLocal(global)
	self._pos_x, self._pos_y = pos.x, pos.y
	self:ResetMotion()
end

function META:IsOverResizeHandle(local_pos)
	local w, h = self:GetSpriteSize()
	return local_pos.y / h <= local_pos.x / w
end

function META:UpdateResize()
	local def = self.Definition
	local mouse = self:GetParent().transform:GlobalToLocal(self.mouse_input:GetGlobalMousePosition())
	self:SetSpriteScale(
		math.max(
			(mouse.x - self._pos_x) / def.sprite_w,
			(self._resize_bottom - mouse.y) / def.sprite_h,
			MIN_RESIZE_PIXELS / math.min(def.sprite_w, def.sprite_h)
		)
	)
	self._pos_y = self._resize_bottom - select(2, self:GetSpriteSize())
	self:ResetMotion()
end

function META:Clone()
	local pet = META.New{
		Parent = self:GetParent(),
		Definition = self.Definition,
		SpriteScale = self.SpriteScale,
	}
	pet:Play()
	return pet
end

function META:Flip()
	self._moving_left = not self._moving_left
end

function META:OnUpdate()
	local now = now_ms()

	if self._menu then
		if self._menu:IsValid() then
			self._next_tick = now + 1
			return
		end

		self._menu = nil
	end

	if self.mouse_input.Hovered and not self._dragging and not self:IsChild() then
		local over_handle = input.IsControlDown() and
			self:IsOverResizeHandle(self.mouse_input:GetMousePosition())
		self.mouse_input:SetCursor(over_handle and "top_right_resize" or "arrow")
	end

	if self._resizing then
		self:UpdateResize()
	elseif self._dragging then
		self:UpdateDrag(now)
	elseif self._tossing then
		self:AdvanceToss(now)
	else
		if self._window and not self._leaving then self:FollowWindow() end

		self:ApplyMotion(now)
	end

	for _ = 1, MAX_TICKS_PER_FRAME do
		if now < self._next_tick then break end

		self:Tick()

		if not self:IsValid() then return end
	end
end

function META:OnDraw()
	local frame = self._frame
	local def = self.Definition
	local texture = def.texture

	if not frame or self._opacity <= 0 or not texture:IsReady() then return end

	local tw, th = texture:GetWidth(), texture:GetHeight()
	local u1 = (frame % def.tiles_x) * def.sprite_w / tw
	local u2 = u1 + def.sprite_w / tw
	local v1 = 1 - math.floor(frame / def.tiles_x) * def.sprite_h / th
	local v2 = v1 - def.sprite_h / th

	if not self._moving_left then u1, u2 = u2, u1 end

	local w, h = self:GetSpriteSize()
	render2d.PushMargin(0)
	render2d.SetTexture(texture)
	render2d.SetColor(1, 1, 1, math.min(self._opacity, 1))
	render2d.SetColorUV(u1, v2, u2, v1)
	render2d.DrawRectf(0, 0, w, h)
	render2d.SetColorUV()
	render2d.SetTexture(nil)
	render2d.PopMargin()
end

return META:Register()
