local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local flex_layers = import("goluwa/render3d/animation/flex_layers.lua")
-- the flexes of a model that are set by hand, one by one. What else moves the face, as a mood or an animation, has a layer below them, see
-- flex_layers.lua: they are added to what those come to
local Flex = objects.CreateTemplate("flex")
Flex.Is3D = true

function Flex:Initialize()
	self.values = {}
end

function Flex:GetFlexNames()
	return self.rig and self.rig:GetFlexNames() or {}
end

function Flex:GetFlexRange(name)
	return self.rig:GetFlexRange(name)
end

function Flex:GetFlexByName(name)
	return self.values[name] or 0
end

-- the layer of a name, which is made with config if there is none yet
function Flex:GetLayer(name, config)
	if not self.layers and config then self.layers = flex_layers.New() end

	return self.layers and self.layers:GetLayer(name, config)
end

function Flex:RemoveLayer(name)
	if self.layers then self.layers:RemoveLayer(name) end
end

-- how much of it is there without what is set by hand
function Flex:GetLayeredFlex(name)
	return self.layers and self.layers.values[name] or 0
end

-- with both. The sum stays in the range of the flex
function Flex:GetShownFlex(name)
	local value = self:GetFlexByName(name)

	if not self.layers then return value end

	value = value + self:GetLayeredFlex(name)

	if not self.rig or not self.rig:HasFlex(name) then return value end

	local min, max = self:GetFlexRange(name)
	return math.clamp(value, min, max)
end

-- sets the one by hand so that this much is there
function Flex:SetShownFlex(name, value)
	self:SetFlexByName(name, value - self:GetLayeredFlex(name))
end

function Flex:SetFlexByName(name, value)
	local old = self.values[name]
	self.values[name] = value ~= 0 and value or nil

	if self.rig then self.rig:SetFlex(name, self:GetShownFlex(name)) end

	if self.property_change_listeners then
		objects.NotifyPropertyListeners(self, {var_name = "flex " .. name}, old or 0, value)
	end
end

function Flex:ClearFlexes()
	for name in pairs(self.values) do
		self:SetFlexByName(name, 0)
	end
end

function Flex:GetDynamicProperties()
	local out = {}

	for _, name in ipairs(self:GetFlexNames()) do
		local min, max = self:GetFlexRange(name)
		out[#out + 1] = {
			var_name = "flex " .. name,
			type = "number",
			default = 0,
			min = min,
			max = max,
			slider = true,
			get = function(flex)
				return flex:GetFlexByName(name)
			end,
			set = function(flex, value)
				flex:SetFlexByName(name, value)
			end,
		}
	end

	return out
end

function Flex:OnSerialize()
	return {values = table.copy(self.values)}
end

function Flex:OnDeserialize(data)
	for name, value in pairs(data and data.values or {}) do
		self:SetFlexByName(name, value)
	end
end

-- the face of the animation that plays, of models whose clips have one (SampleFlexes), is the lowest layer
function Flex:UpdateClip(animator)
	local clip = animator and not animator:IsRest() and animator:GetClip()

	if not clip or not clip.SampleFlexes then
		if self.clip then
			self.clip = nil
			self:RemoveLayer("clip")
		end

		return
	end

	local time = animator:GetTime()

	if clip == self.clip and time == self.clip_time then return end

	self.clip, self.clip_time = clip, time
	self.clip_values = self.clip_values or {}
	clip:SampleFlexes(clip.Duration > 0 and time / clip.Duration or 0, self.clip_values)
	self:GetLayer("clip", {Order = -100}):SetValues(self.clip_values)
end

function Flex:Update(dt)
	local animator = self.Owner.animator
	self:UpdateClip(animator)
	local rig = animator and animator.rig
	local is_new = rig ~= self.rig
	self.rig = rig

	if self.layers then
		local _, is_changed = self.layers:Update(dt or 0)

		if (is_changed or is_new) and rig then
			for _, name in ipairs(rig:GetFlexNames()) do
				local value = self:GetShownFlex(name)

				if value ~= rig:GetFlex(name) then rig:SetFlex(name, value) end
			end
		end
	end

	if not is_new then return end

	if rig and rig.skeleton.Flex and not self.layers then
		for name, value in pairs(self.values) do
			rig:SetFlex(name, value)
		end
	end

	-- a model that is made again has the same ones, and whoever shows them would make all its rows again
	local rows = {}

	for i, name in ipairs(self:GetFlexNames()) do
		local min, max = self:GetFlexRange(name)
		rows[i] = name .. " " .. min .. " " .. max
	end

	rows = table.concat(rows, "\n")

	if rows == self.rows then return end

	self.rows = rows
	objects.NotifyPropertyListeners(self, {var_name = "DynamicProperties"})
end

function Flex:OnFirstCreated()
	event.AddListener("Update", "flex", function(dt)
		for _, flex in ipairs(Flex.Instances) do
			flex:Update(dt)
		end
	end)
end

function Flex:OnLastRemoved()
	event.RemoveListener("Update", "flex")
end

return Flex:Register()
