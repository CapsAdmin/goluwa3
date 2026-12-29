-- mixes what several things want a face to do: a mood, an animation, speech. Each is a layer with an amount for every flex it has, which it
-- can fade over from one face to another, and a strength. They are worked out from the lowest Order up. One adds to what is below it, or
-- with Replace takes its place, by its strength. With Parts it only has a part of the face, as speech has the mouth:
--	local mood = stack:GetLayer("mood", {Order = 1})
--	mood:FadeTo({mouthSmileLeft = 1}, 0.5)
--	stack:GetLayer("speech", {Order = 2, Replace = true, Parts = flex_layers.MOUTH}):SetValues(visemes)
--	stack:Update(dt)
local flex_layers = {}
-- patterns for the names that are in a part of the face
flex_layers.BROWS = {"^brow"}
flex_layers.EYES = {"^eye", "^cheekSquint"}
flex_layers.MOUTH = {"^mouth", "^jaw", "^tongue", "^cheekPuff"}
local Layer = {}
Layer.__index = Layer

local function is_in(parts, name)
	for _, pattern in ipairs(parts) do
		if name:find(pattern) then return true end
	end

	return false
end

function Layer:HasFlex(name)
	if not self.Parts then return true end

	local known = self.known[name]

	if known == nil then
		known = is_in(self.Parts, name)
		self.known[name] = known
	end

	return known
end

-- values has the amounts by flex and is copied. This is for what changes all the time, as an animation
function Layer:SetValues(values)
	table.clear(self.to)

	for name, value in pairs(values) do
		self.to[name] = value
	end

	self.fade = nil
	self.is_changed = true
end

-- goes over to other values from what there is now, in seconds
function Layer:FadeTo(values, seconds)
	if not seconds or seconds <= 0 then return self:SetValues(values) end

	local now = self.from
	table.clear(now)

	for name in pairs(self.now) do
		now[name] = self.now[name]
	end

	self:SetValues(values)
	self.fade = {time = 0, seconds = seconds}
end

function Layer:SetStrength(strength, seconds)
	if seconds and seconds > 0 then
		self.strength_fade = {time = 0, seconds = seconds, from = self.strength, to = strength}
	else
		self.strength_fade = nil
		self.strength = strength
	end

	self.is_changed = true
end

-- what it is at now, which is not what it was set to while it fades
function Layer:GetStrength()
	return self.strength
end

function Layer:IsFading()
	return self.fade ~= nil or self.strength_fade ~= nil
end

-- how far a fade is, 0 to 1, and nil when it is over
local function step(fade, dt)
	fade.time = fade.time + dt

	if fade.time >= fade.seconds then return 1, nil end

	return math.smoothstep(0, 1, fade.time / fade.seconds), fade
end

-- returns whether anything is different
function Layer:Update(dt)
	if not self.is_changed and not self:IsFading() then return false end

	self.is_changed = false

	if self.strength_fade then
		local info = self.strength_fade
		local share
		share, self.strength_fade = step(info, dt)
		self.strength = info.from + (info.to - info.from) * share
	end

	local share = 1

	if self.fade then share, self.fade = step(self.fade, dt) end

	local now, from, to = self.now, self.from, self.to
	table.clear(now)

	if share < 1 then
		for name, value in pairs(from) do
			now[name] = value * (1 - share)
		end
	end

	for name, value in pairs(to) do
		if self:HasFlex(name) then now[name] = (now[name] or 0) + value * share end
	end

	return true
end

local Stack = {}
Stack.__index = Stack

function flex_layers.New()
	return setmetatable({layers = {}, by_name = {}, values = {}}, Stack)
end

-- config is for the first time that there is a layer of this name: {Order, Replace, Parts, Strength}
function Stack:GetLayer(name, config)
	local layer = self.by_name[name]

	if layer or not config then return layer end

	layer = setmetatable(
		{
			Name = name,
			Order = config.Order or 0,
			Replace = config.Replace or false,
			Parts = config.Parts,
			strength = config.Strength or 1,
			known = {},
			-- what it fades from and to, and what it is at
			from = {},
			to = {},
			now = {},
		},
		Layer
	)
	self.by_name[name] = layer
	-- after those of the same order
	local index = #self.layers + 1

	while index > 1 and self.layers[index - 1].Order > layer.Order do
		index = index - 1
	end

	table.insert(self.layers, index, layer)
	return layer
end

function Stack:RemoveLayer(name)
	local layer = self.by_name[name]

	if not layer then return end

	self.by_name[name] = nil

	for i, other in ipairs(self.layers) do
		if other == layer then
			table.remove(self.layers, i)

			break
		end
	end

	self.is_changed = true
end

-- mixes them again if any is different. Returns the amounts by flex, the same table each time, and whether they are new
function Stack:Update(dt)
	local is_changed = self.is_changed or false
	self.is_changed = false

	for _, layer in ipairs(self.layers) do
		is_changed = layer:Update(dt) or is_changed
	end

	local values = self.values

	if not is_changed then return values, false end

	table.clear(values)

	for _, layer in ipairs(self.layers) do
		local strength = layer.strength

		if strength ~= 0 then
			if layer.Replace then
				for name, value in pairs(values) do
					if layer:HasFlex(name) then values[name] = value * (1 - strength) end
				end
			end

			for name, value in pairs(layer.now) do
				values[name] = (values[name] or 0) + value * strength
			end
		end
	end

	return values, true
end

return flex_layers
