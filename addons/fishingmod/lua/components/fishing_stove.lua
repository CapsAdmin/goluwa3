local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local hob = import("lua/fishing/hob.lua")
local FishingItem = import("lua/components/fishing_item.lua")
local constraints = import("goluwa/physics/constraints.lua")
-- the stove caught with a pot: an old stove with a black glass induction top. Its two zones cook what rests on them,
-- set from touch buttons along the front edge (each a child with its own prompt) and shown by red LEDs under the
-- glass. The rules are lua/fishing/hob.lua's; the authority runs them and sends every side a snapshot to draw
local META = objects.CreateTemplate("fishing_stove")
META.Network = {State = {"table", 0.1, "reliable"}}
-- how much cooked a catch gets per second on a zone at full heat (fishing.BurntAt is burnt)
META.CookRate = 35
META.ScanInterval = 0.2
-- what lands on a zone is welded there, as fishingmod 1 did, until pulled off harder than this
META.HoldForce = 150
-- how slow and for how long a catch must rest on a zone before it is snapped to its center
META.RestSpeed = 0.15
META.RestTime = 0.4
META.AlarmInterval = 1
-- the glass in its own frame, the stove's turned half way round so its front (+z) is the base stove's, its zones and
-- its controls. The touch keys are hidden boxes
-- between the stove's top and the glass, which the use trace passes through
META.Top = 0.382
META.GlassCenter = Vec2(-0.006, 0)
META.GlassSize = Vec2(0.98, 0.65)
META.ZoneRadius = 0.17
META.Zones = {Vec2(-0.235, -0.07), Vec2(0.235, -0.07)}
-- what rests in front of this line sits on the controls
META.PanelZ = 0.165
META.ButtonSize = 0.045
META.DisplayZ = 0.205
META.BarZ = 0.245
META.ButtonZ = 0.285
META.Buttons = {
	{Button = "power", Offset = -0.17, Prompt = "power"},
	{Button = "minus", Offset = -0.1, Prompt = "-"},
	{Button = "plus", Offset = 0.1, Prompt = "+"},
	{Button = "boost", Offset = 0.17, Prompt = "booster"},
}
META:GetSet("State", hob.Snapshot(hob.New(2)))

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.next_scan = 0
	self.next_alarm = 0
	self.loads = {}
	self.on_zone = {}
	self.welds = {}
	self.resting = {}
	self:AddGlobalEvent("Update")
end

function META:OnEntityConstructed()
	if network.HasAuthority() then self.hob = hob.New(#self.Zones) end

	self.buttons = {}

	for i, zone in ipairs(self.Zones) do
		for _, button in ipairs(self.Buttons) do
			self:AddButton(button.Button, i, Vec2(zone.x + button.Offset, self.ButtonZ), button.Prompt)
		end
	end

	self:AddButton("lock", 0, Vec2(0, self.ButtonZ), "hold to lock")

	if RENDER_3D and import("goluwa/render/render.lua").IsInitialized() then
		self:CreateGlass()
	end
end

function META:AddButton(button, zone, at, prompt)
	local size = self.ButtonSize
	local entity = Entity.New{
		Name = "stove_" .. button .. zone,
		Parent = self.Owner,
		Transient = true,
		transform = {Position = self:ToStove(Vec3(at.x, self.Top + 0.0007, at.y))},
		model = {ModelPath = "models/box.lua", ModelOptions = {size = Vec3(size, 0.001, size)}},
		usable = {Prompt = prompt},
		fishing_stove_button = {Button = button, Zone = zone},
	}
	self.buttons[#self.buttons + 1] = entity
end

function META:ToStove(at)
	return Vec3(-at.x, at.y, -at.z)
end

-- where a world position is in the glass's frame
function META:ToLocal(position)
	local transform = self.Owner.transform
	return self:ToStove(
		transform:GetRotation():GetConjugated():VecMul(position - transform:GetPosition())
	)
end

-- which zones have something on them, and whether something rests on the controls
function META:Scan()
	local loads, on_zone, blocked, resting = {}, {}, false, {}
	local radius = self.ZoneRadius * self.ZoneRadius

	for i in ipairs(self.Zones) do
		loads[i] = false
		on_zone[i] = {}
	end

	for _, item in ipairs(FishingItem.FindInRadius(self.Owner.transform:GetPosition(), 1.5)) do
		if item.Owner ~= self.Owner and item.Hook == "" then
			local at = self:ToLocal(item:GetPosition())

			if at.y > self.Top - 0.05 and at.y < self.Top + 0.6 then
				for i, zone in ipairs(self.Zones) do
					if (at.x - zone.x) ^ 2 + (at.z - zone.y) ^ 2 < radius then
						loads[i] = true
						on_zone[i][#on_zone[i] + 1] = item
						resting[item] = self:Hold(item, zone, at)
					end
				end

				if at.z > self.PanelZ and math.abs(at.x - self.GlassCenter.x) < self.GlassSize.x / 2 then
					blocked = true
				end
			end
		end
	end

	self.loads, self.on_zone, self.blocked, self.resting = loads, on_zone, blocked, resting
end

-- once a catch has come to rest on a zone it is moved to the zone's center and welded there, asleep, until pulled
-- off. Returns how long it has rested
function META:Hold(item, zone, at)
	local weld = self.welds[item]

	if weld and weld:IsValid() then return end

	local body, stove = item:GetBody(), self.Owner.rigid_body

	if not (body and stove) then return end

	if
		body:GetVelocity():GetLength() > self.RestSpeed or
		body:GetAngularVelocity():GetLength() > self.RestSpeed * 10
	then
		return 0
	end

	local rested = (self.resting[item] or 0) + self.ScanInterval

	if rested < self.RestTime then return rested end

	local transform = self.Owner.transform
	local center = transform:GetPosition() + transform:GetRotation():VecMul(self:ToStove(Vec3(zone.x, at.y, zone.y)))
	item.Owner.transform:SetPosition(center)
	body:SynchronizeFromTransform()
	self.welds[item] = constraints.Weld(stove, body, body:GetPosition():Copy(), {BreakForce = self.HoldForce})
	body:Sleep()
end

function META:Beep(kind)
	if kind then
		sounds.Emit(self.Owner, "generated/fishing/hob_" .. kind .. ".lua", 62, 1)
	end
end

function META:Press(user, button, zone)
	if button == "lock" then self.lock_user, self.lock_time = user, 0 end

	self:Beep(hob.Press(self.hob, button, zone))
	self:SendState()
end

local function is_holding_use(user)
	local movement = user:IsValid() and user.character_movement
	return movement and
		usercmd.HasButton(movement:GetCommand(), usercmd.BUTTON.USE) or
		false
end

function META:UpdateHob(dt)
	-- catches are debris to each other; things are put on a stove
	if not self.solid and self.Owner.rigid_body then
		self.solid = true
		self.Owner.rigid_body:SetCollisionGroup(1)
		self.Owner.rigid_body:SetCollisionMask(-1)
	end

	self.next_scan = self.next_scan - dt

	if self.next_scan <= 0 then
		self.next_scan = self.ScanInterval
		self:Scan()
	end

	self:Beep(hob.Step(self.hob, dt, self.loads, self.blocked))

	if self.blocked then
		self.next_alarm = self.next_alarm - dt

		if self.next_alarm <= 0 then
			self.next_alarm = self.AlarmInterval
			self:Beep("deny")
		end
	else
		self.next_alarm = 0
	end

	if self.lock_user then
		if not is_holding_use(self.lock_user) then
			self.lock_user = nil
		else
			self.lock_time = self.lock_time + dt

			if self.lock_time >= hob.LockHold then
				self.lock_user = nil
				hob.ToggleLock(self.hob)
				self:Beep("alarm")
			end
		end
	end

	for i, items in ipairs(self.on_zone) do
		local heat = self.hob.Zones[i].Heat

		if heat > 0.01 then
			for _, item in ipairs(items) do
				if item:IsValid() then item:Cook(dt * heat * self.CookRate) end
			end
		end
	end

	self:SendState()
end

local function state_key(snapshot)
	local out = {
		tostring(snapshot.Locked),
		tostring(snapshot.Fault),
		tostring(snapshot.LockShown),
	}

	for _, zone in ipairs(snapshot.Zones) do
		out[#out + 1] = string.format(
			"%s%d%s%s%s",
			tostring(zone.On),
			zone.Level,
			tostring(zone.Boost),
			tostring(zone.NoPan),
			tostring(zone.Hot)
		)
	end

	return table.concat(out, ",")
end

function META:SendState()
	local snapshot = hob.Snapshot(self.hob)
	local key = state_key(snapshot)

	if key == self.state_key then return end

	self.state_key = key
	self:SetState(snapshot)
end

function META:OnUpdate(dt)
	if self.hob then self:UpdateHob(dt) end

	if self.glass then self:UpdateDisplay() end
end

function META:OnRemove()
	if self.glass then self:RemoveGlass() end
end

if AUDIO and CLIENT then
	local ffi = require("ffi")
	local generated = import("goluwa/audio/generated.lua")
	local SAMPLE_RATE = 48000

	-- the hob's piezo: a square wave with soft edges, as beeps separated by silences
	local function piezo(name, frequency, beeps)
		generated.Register(
			"generated/fishing/hob_" .. name .. ".lua",
			{
				sample_rate = SAMPLE_RATE,
				make = function()
					local total = 0

					for _, beep in ipairs(beeps) do
						total = total + beep[1] + beep[2]
					end

					local frames = math.floor(total * SAMPLE_RATE)
					local data = ffi.new("float[?]", frames)
					local i = 0

					for _, beep in ipairs(beeps) do
						local on = math.floor(beep[1] * SAMPLE_RATE)

						for j = 0, on - 1 do
							local edge = math.min(j / 96, (on - j) / 96, 1)
							local phase = (j * frequency / SAMPLE_RATE) % 1
							data[i + j] = (phase < 0.5 and 0.6 or -0.6) * edge
						end

						i = i + on + math.floor(beep[2] * SAMPLE_RATE)
					end

					return data, frames
				end,
			}
		)
	end

	piezo("beep", 3100, {{0.08, 0.02}})
	piezo("deny", 2600, {{0.06, 0.05}, {0.06, 0.02}})
	piezo("alarm", 3100, {{0.6, 0.02}})
end

if RENDER_3D then
	local render = import("goluwa/render/render.lua")
	local render2d = import("goluwa/render2d/render2d.lua")
	local render3d = import("goluwa/render3d/render3d.lua")
	local fonts = import("goluwa/render2d/fonts.lua")
	local event = import("goluwa/event.lua")
	local system = import("goluwa/system.lua")
	local shapes = import("goluwa/entities/shapes.lua")
	local Material = import("goluwa/render3d/material/material.lua")
	local Color = import("goluwa/structs/color.lua")
	local PIXELS_PER_METER = 1024 / META.GlassSize.x
	local WIDTH = 1024
	local HEIGHT = math.floor(META.GlassSize.y * PIXELS_PER_METER + 0.5)
	local LED_NITS = 6000
	local LED = {1, 0.06, 0.02}
	local PRINT = {0.72, 0.72, 0.72}
	local GLASS = {0.012, 0.012, 0.014}
	local DIGIT_W, DIGIT_H, SEGMENT, DIGIT_GAP = 12, 22, 3, 5
	local GLYPHS = {
		["0"] = "abcdef",
		["1"] = "bc",
		["2"] = "abdeg",
		["3"] = "abcdg",
		["4"] = "bcfg",
		["5"] = "acdfg",
		["6"] = "acdefg",
		["7"] = "abc",
		["8"] = "abcdefg",
		["9"] = "abcdfg",
		E = "adefg",
		H = "bcefg",
		P = "abefg",
		L = "def",
	}
	local active = {}
	local print_texture

	-- a position on the glass in the stove's frame to pixels, the back left corner first
	local function px(x, z)
		return (x - META.GlassCenter.x + META.GlassSize.x / 2) * PIXELS_PER_METER,
		(z - META.GlassCenter.y + META.GlassSize.y / 2) * PIXELS_PER_METER
	end

	local function meters(m)
		return m * PIXELS_PER_METER
	end

	local function rect(x, y, w, h)
		render2d.DrawRect(x, y, w, h)
	end

	local function draw_glyph(char, x, y)
		local lit = GLYPHS[char]

		if not lit then return end

		local w, h, t = DIGIT_W, DIGIT_H, SEGMENT
		local m = math.floor((h - t) / 2)

		for segment in lit:gmatch(".") do
			if segment == "a" then
				rect(x + t, y, w - t * 2, t)
			elseif segment == "b" then
				rect(x + w - t, y + t, t, m - t)
			elseif segment == "c" then
				rect(x + w - t, y + m + t, t, h - m - t * 2)
			elseif segment == "d" then
				rect(x + t, y + h - t, w - t * 2, t)
			elseif segment == "e" then
				rect(x, y + m + t, t, h - m - t * 2)
			elseif segment == "f" then
				rect(x, y + t, t, m - t)
			elseif segment == "g" then
				rect(x + t, y + m, w - t * 2, t)
			end
		end
	end

	local function get_font(size)
		return fonts.New{
			Path = fonts.FindFontPath("DejaVuSans.ttf") or fonts.GetDefaultSystemFontPath(),
			Size = size,
		}
	end

	local function line(x1, z1, x2, z2, width)
		local ax, ay = px(x1, z1)
		local bx, by = px(x2, z2)
		render2d.DrawLine(ax, ay, bx, by, width or 1.5)
	end

	local function circle(x, z, radius, width)
		local cx, cy = px(x, z)
		render2d.DrawCircle(cx, cy, meters(radius), width or 1.5, 32)
	end

	local function text(font, str, x, z)
		local cx, cy = px(x, z)
		local w, h = font:GetTextSize(str)
		font:DrawText(str, cx - w / 2, cy - h / 2)
	end

	local ICONS = {
		power = function(x, z)
			circle(x, z, 0.008)
			line(x, z - 0.011, x, z)
		end,
		minus = function(x, z)
			line(x - 0.006, z, x + 0.006, z)
		end,
		plus = function(x, z)
			line(x - 0.006, z, x + 0.006, z)
			line(x, z - 0.006, x, z + 0.006)
		end,
		boost = function(x, z)
			circle(x, z, 0.009)
			circle(x, z, 0.004)
		end,
		lock = function(x, z)
			circle(x - 0.006, z, 0.004)
			line(x - 0.002, z, x + 0.01, z)
			line(x + 0.007, z, x + 0.007, z + 0.004)
		end,
	}

	local function draw_print()
		local small, label = get_font(11), get_font(9)
		render2d.SetTexture(nil)
		render2d.SetColor(GLASS[1], GLASS[2], GLASS[3], 1)
		rect(0, 0, WIDTH, HEIGHT)
		render2d.SetColor(PRINT[1], PRINT[2], PRINT[3], 1)

		for _, zone in ipairs(META.Zones) do
			local x0, x1 = zone.x - 0.17, zone.x + 0.17
			local z0, z1 = zone.y - 0.15, zone.y + 0.15
			local c = 0.05

			for _, corner in ipairs{{x0, z0, 1, 1}, {x1, z0, -1, 1}, {x0, z1, 1, -1}, {x1, z1, -1, -1}} do
				line(corner[1], corner[2], corner[1] + c * corner[3], corner[2])
				line(corner[1], corner[2], corner[1], corner[2] + c * corner[4])
			end

			for k = 0, 2 do
				line(zone.x - 0.03, zone.y - 0.03 - k * 0.006, zone.x + 0.03, zone.y - 0.03 - k * 0.006, 1)
				line(zone.x - 0.03, zone.y + 0.03 + k * 0.006, zone.x + 0.03, zone.y + 0.03 + k * 0.006, 1)
			end

			text(label, "INDUCTION", zone.x, zone.y)

			for _, button in ipairs(META.Buttons) do
				ICONS[button.Button](zone.x + button.Offset, META.ButtonZ)
			end

			line(zone.x - 0.07, META.ButtonZ, zone.x + 0.07, META.ButtonZ, 1)
			text(label, "Booster", zone.x + 0.17, META.ButtonZ + 0.022)

			for k, mode in ipairs{"Steam", "Stewing", "Stir fry", "Power"} do
				text(label, mode, zone.x - 0.15, META.DisplayZ - 0.02 + k * 0.011)
			end
		end

		ICONS.lock(0, META.ButtonZ)
		render2d.SetColor(PRINT[1] * 0.5, PRINT[2] * 0.5, PRINT[3] * 0.5, 1)
		line(
			META.GlassCenter.x - META.GlassSize.x / 2 + 0.02,
			META.PanelZ,
			META.GlassCenter.x + META.GlassSize.x / 2 - 0.02,
			META.PanelZ,
			1
		)
		render2d.SetColor(PRINT[1], PRINT[2], PRINT[3], 1)
		text(small, "TOUCH CONTROL", 0, -0.29)
	end

	-- shared by every stove, drawn before the first frame that shows one
	local function get_print_texture()
		if not print_texture then
			print_texture = render2d.CreateFramebuffer(WIDTH, HEIGHT, {name = "stove print"})
			print_texture.dirty = true
		end

		return print_texture.color_texture
	end

	local drawing

	local function draw_leds()
		local self = drawing
		local snapshot = self.State
		local time = system.GetElapsedTime()
		render2d.SetTexture(nil)
		render2d.SetColor(0, 0, 0, 1)
		rect(0, 0, WIDTH, HEIGHT)
		render2d.SetColor(LED[1], LED[2], LED[3], 1)

		for i, zone in ipairs(self.Zones) do
			local display = hob.GetDisplay(snapshot, i, time)
			local x, y = px(zone.x, self.DisplayZ)
			x = x - DIGIT_W - DIGIT_GAP / 2
			y = y - DIGIT_H / 2

			for k = 1, 2 do
				draw_glyph(display:sub(k, k), x + (k - 1) * (DIGIT_W + DIGIT_GAP), y)
			end

			for k = 1, hob.GetBar(snapshot, i) do
				local dx, dy = px(zone.x - 0.07 + (k - 0.5) * 0.14 / hob.MaxLevel, self.BarZ)
				rect(dx - 4, dy - 1, 8, 2)
			end

			if snapshot.Zones[i].On then
				local dx, dy = px(zone.x + self.Buttons[1].Offset + 0.016, self.ButtonZ - 0.014)
				render2d.DrawFilledCircle(dx, dy, 2.5)
			end
		end

		if snapshot.Locked then
			local dx, dy = px(0, self.BarZ)
			render2d.DrawFilledCircle(dx, dy, 3)
		end

		-- the keys are lit from under the glass: a zone's keys while it is on, only power in standby
		local awake = false

		for i, zone in ipairs(self.Zones) do
			local on = snapshot.Zones[i].On
			awake = awake or on

			for _, button in ipairs(self.Buttons) do
				if on or button.Button == "power" then
					local level = on and 1 or 0.35
					render2d.SetColor(LED[1] * level, LED[2] * level, LED[3] * level, 1)
					ICONS[button.Button](zone.x + button.Offset, self.ButtonZ)
				end
			end
		end

		if awake or snapshot.Locked then
			render2d.SetColor(LED[1], LED[2], LED[3], 1)
			ICONS.lock(0, self.ButtonZ)
		end
	end

	function META:CreateGlass()
		self.leds = render2d.CreateFramebuffer(WIDTH, HEIGHT, {clear_color = {0, 0, 0, 1}, name = "stove leds"})
		local material = Material.New()
		material:SetAlbedoTexture(get_print_texture())
		material:SetRoughnessMultiplier(0.06)
		material:SetMetallicMultiplier(0)
		material:SetEmissiveTexture(self.leds.color_texture)
		material:SetEmissiveTextureIsColor(true)
		material:SetEmissiveMultiplier(Color(1, 1, 1, LED_NITS / render3d.EMISSIVE_REFERENCE_LUMINANCE))
		material:SetReactive(1)
		local half_x, half_z = self.GlassSize.x / 2, self.GlassSize.y / 2
		local up = Vec3(0, 1, 0)
		local tangent = {x = -1, y = 0, z = 0, w = 1}
		self.glass = shapes.Polygon{
			Name = "stove glass",
			Parent = self.Owner,
			Position = self:ToStove(Vec3(self.GlassCenter.x, self.Top + 0.0015, self.GlassCenter.y)),
			Material = material,
			Collision = false,
			Polygon = function(poly)
				local back_left = {pos = Vec3(-half_x, 0, -half_z), uv = Vec2(0, 0)}
				local back_right = {pos = Vec3(half_x, 0, -half_z), uv = Vec2(1, 0)}
				local front_right = {pos = Vec3(half_x, 0, half_z), uv = Vec2(1, 1)}
				local front_left = {pos = Vec3(-half_x, 0, half_z), uv = Vec2(0, 1)}

				for _, corner in ipairs{front_left, back_right, front_right, front_left, back_left, back_right} do
					poly:AddVertex{pos = self:ToStove(corner.pos), uv = corner.uv, normal = up, tangent = tangent}
				end
			end,
		}
		self.glass.visual:SetRaycast(false)
		self.display_key = nil
		active[self] = true
	end

	function META:RemoveGlass()
		active[self] = nil
		self.glass:Remove()
		self.glass = nil
	end

	function META:UpdateDisplay()
		local time = system.GetElapsedTime()
		local key = {time % 1 < 0.5 and "1" or "0"}

		for i in ipairs(self.Zones) do
			key[#key + 1] = hob.GetDisplay(self.State, i, time) .. hob.GetBar(self.State, i)
		end

		key[#key + 1] = tostring(self.State.Locked)

		for _, zone in ipairs(self.State.Zones) do
			key[#key + 1] = tostring(zone.On)
		end

		key = table.concat(key)

		if key ~= self.display_key then
			self.display_key = key
			self.display_dirty = true
		end
	end

	event.AddListener(
		"PreRenderPass",
		"fishing_stoves",
		function()
			if not next(active) then return end

			local cmd = render.GetCommandBuffer()

			if print_texture.dirty then
				print_texture.dirty = false
				render2d.DrawToFramebuffer(cmd, print_texture, draw_print)
			end

			for stove in pairs(active) do
				if stove.display_dirty then
					stove.display_dirty = false
					drawing = stove
					render2d.DrawToFramebuffer(cmd, stove.leds, draw_leds)
					drawing = nil
				end
			end
		end,
		{priority = 1}
	)
end

return META:Register()
