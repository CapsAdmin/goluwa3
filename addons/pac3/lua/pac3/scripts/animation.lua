-- the source of the script that plays the sequence of a pac3 part's model as its animation part says
return [=[
local objects = import("goluwa/objects/objects.lua")
local pac_part = import("lua/pac3/part.lua")
local META = objects.CreateTemplate("pac_animation")
META:StartStorable()
-- the model of the part is put where in its animator's sequence pac3's animation part says: the part of the
-- sequence from Min to Max (0 to 1) is played at Rate times its own speed, starting Offset in, back and forth
-- with PingPong, held at its end without Loop, backwards with Invert. A rate of 0 holds the pose at the offset
META:GetSet("Rate", 1)
META:GetSet("Offset", 0)
META:GetSet("Min", 0)
META:GetSet("Max", 1)
META:GetSet("PingPong", false)
META:GetSet("Loop", true)
META:GetSet("Invert", false)
-- proxies on the animation part's Offset
pac_part.DeclareProxies(META, {"anim_offset"})
META:EndStorable()
META.Icon = "play"

function META:Describe()
	return "plays its model's sequence at " .. tostring(self.Rate) .. " times its speed"
end

function META:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function META:OnLateUpdate(dt)
	dt = dt or 1 / pac_part.FrameRate

	if self.Proxies then
		local offset = pac_part.RunProxies(self, dt).anim_offset

		if offset then self.Offset = offset[1] end
	end

	if not (self.model and self.model:IsValid()) then
		self.model = pac_part.FindModel(self.Owner)

		if not self.model then return end
	end

	local animator = self.model.animator
	local clip = animator and animator:GetClip()

	if not clip or clip.Duration <= 0 then return end

	local min, max = self.Min, self.Max
	local range = max - min
	local cycle = min

	if range ~= 0 then
		local frame = (self.frame or 0) + self.Rate / clip.Duration / math.abs(range) * dt

		if self.Loop then
			frame = frame % 2
		else
			frame = math.clamp(frame, 0, self.PingPong and 2 or 1)
		end

		self.frame = frame

		if self.PingPong then
			cycle = min + math.abs(1 - (frame + 1 + self.Offset) % 2) * range
		else
			cycle = min + (frame + self.Offset) % 1 * range
		end
	end

	if self.Invert then cycle = 1 - cycle end

	animator:SetTime(math.clamp(cycle, 0, 1) * clip.Duration)
end

return META:Register()
]=]
