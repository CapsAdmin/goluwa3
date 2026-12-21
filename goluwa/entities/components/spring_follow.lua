local objects = import("goluwa/objects/objects.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- its entity lags behind where it is held and swings past it like a weight on a spring: the place it had under
-- its parent when the component was made is where it is pulled to, and everything under it swings with it
local SpringFollow = objects.CreateTemplate("spring_follow")
SpringFollow.Is3D = true
SpringFollow:StartStorable()
SpringFollow:GetSet("Enabled", true)
-- how fast it is pulled
SpringFollow:GetSet("Speed", 1)
-- how much of its speed it keeps from one step to the next: 0 is stiff, near 1 swings for long
SpringFollow:GetSet("Strain", 0.5, {min = 0, max = 1})
-- in meters: nearer than this to where it is held it stays where it is
SpringFollow:GetSet("StopRadius", 0, {min = 0})
SpringFollow:EndStorable()
-- steps a second, whatever the frame rate
local RATE = 66
local MAX_STEPS = 8

function SpringFollow:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

-- moves where it is held, a place under its parent
function SpringFollow:SetHeldPosition(position)
	self.held = position:Copy()
end

function SpringFollow:OnLateUpdate(dt)
	if not self.Enabled then return end

	dt = dt or 1 / RATE
	local transform = self.Owner.transform
	self.held = self.held or transform:GetPosition():Copy()
	local target = transform:GetParentWorldMatrix():TransformVector(self.held)

	if not self.position then
		self.position = target:Copy()
		self.velocity = Vec3(0, 0, 0)
	end

	local stop = self.StopRadius

	if stop ~= 0 and (self.position - target):GetLength() < stop then
		self.velocity = Vec3(0, 0, 0)
	else
		self.step = math.min((self.step or 0) + dt * RATE, MAX_STEPS)

		while self.step >= 1 do
			self.step = self.step - 1
			self.velocity = self.velocity + (target - self.position)
			self.position = self.position + self.velocity * (self.Speed / RATE)
			self.velocity = self.velocity * self.Strain
		end
	end

	transform:SetPosition(transform:WorldToLocalPosition(self.position))
end

return SpringFollow:Register()
