local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local expressions = import("lua/expressions.lua")
-- what somebody feels, on their face and in their eyes. There can be several at once, each fades in and out on its own. They are the lowest
-- layer of the flex component, so an animation or speech goes on top:
--	entity.expression:Show("sad", 0.6, 1)
--	entity.flex:GetLayer("wink", {Order = 1}):FadeTo({eyeBlinkLeft = 1}, 0.1)
local META = objects.CreateTemplate("expression")
META.Is3D = true
META:StartStorable()
-- whose they are: somebody shows the same feeling in the same way each time, but not like others do. Empty for one that is even
META:GetSet("Seed", "")
META:EndStorable()
local FADE = 0.4

function META:Initialize()
	-- by name: how much there is and where that goes
	self.feelings = {}
	self.faces = {}
	self.mood = {}
	self.values = {}
end

function META:SetSeed(seed)
	objects.CommitProperty(self, "Seed", seed)
	self.faces = {}
	self.is_changed = true
end

-- there is this much of a feeling after some seconds, 0 to 1, next to the others
function META:SetAmount(name, amount, seconds)
	if not expressions.List[name] then
		error("unknown expression " .. tostring(name), 2)
	end

	local feeling = self.feelings[name]

	if not feeling then
		if amount == 0 then return end

		feeling = {amount = 0}
		self.feelings[name] = feeling
	end

	seconds = seconds or FADE
	feeling.from, feeling.to = feeling.amount, amount
	feeling.time, feeling.seconds = 0, seconds
	self.is_changed = true

	-- there at once
	if seconds <= 0 then feeling.amount, feeling.seconds = amount, nil end
end

-- how much there is of one now
function META:GetAmount(name)
	return self.feelings[name] and self.feelings[name].amount or 0
end

-- goes over to only this one from whatever there is
function META:Show(name, amount, seconds)
	self:SetAmount(name, amount or 1, seconds)

	for other, feeling in pairs(self.feelings) do
		if other ~= name and (feeling.amount ~= 0 or feeling.seconds) then
			self:SetAmount(other, 0, seconds)
		end
	end
end

function META:Clear(seconds)
	for name in pairs(self.feelings) do
		self:SetAmount(name, 0, seconds)
	end
end

function META:Update(dt)
	local flex, eyes = self.Owner.flex, self.Owner.eyes

	for name, feeling in pairs(self.feelings) do
		if feeling.seconds then
			feeling.time = feeling.time + dt
			local share = feeling.time / feeling.seconds
			feeling.amount = feeling.from + (feeling.to - feeling.from) * math.smoothstep(0, 1, share)
			self.is_changed = true

			if share >= 1 then feeling.amount, feeling.seconds = feeling.to, nil end
		elseif feeling.amount == 0 then
			self.feelings[name] = nil
		end
	end

	if not self.is_changed or not flex then return end

	self.is_changed = false
	local values, mood, total = self.values, self.mood, 0
	table.clear(values)
	table.clear(mood)

	for _, feeling in pairs(self.feelings) do
		total = total + feeling.amount
	end

	-- several strong ones share the face
	local share = 1 / math.max(total, 1)

	for name, feeling in pairs(self.feelings) do
		local amount = feeling.amount * share
		local shape = self.faces[name]

		if not shape then
			shape = expressions.Get(name, self.Seed ~= "" and self.Seed or nil)
			self.faces[name] = shape
		end

		for key, value in pairs(shape.Flex) do
			values[key] = (values[key] or 0) + value * amount
		end

		for key, value in pairs(shape.Eyes) do
			mood[key] = (mood[key] or 0) + value * amount
		end
	end

	flex:GetLayer("expression", {Order = -10}):SetValues(values)

	if eyes then eyes:SetMood(mood) end
end

function META:OnRemove()
	local owner = self.Owner

	if owner and owner:IsValid() then
		if owner.flex then owner.flex:RemoveLayer("expression") end

		if owner.eyes then owner.eyes:SetMood(nil) end
	end
end

function META:OnFirstCreated()
	event.AddListener("Update", "expression", function(dt)
		for _, expression in ipairs(META.Instances) do
			expression:Update(dt)
		end
	end)
end

function META:OnLastRemoved()
	event.RemoveListener("Update", "expression")
end

return META:Register()
