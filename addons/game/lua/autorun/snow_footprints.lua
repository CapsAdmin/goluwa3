local event = import("goluwa/event.lua")
local snow_press = import("goluwa/render3d/weather/snow_press.lua")
local FOOT_HALF_LENGTH = 0.14
local FOOT_HALF_WIDTH = 0.055
local MIN_NORMAL_Y = 0.5

event.AddListener("Impact", "snow_footprints", function(info)
	-- snow lies on what is under the feet, not on a wall they jump off
	if info.Kind ~= "foot" or info.Normal.y < MIN_NORMAL_Y then return end

	local transform = info.Entity.transform
	local forward = transform:GetRotation():GetForward()
	local scale = transform:GetScale().y
	snow_press.Stamp(
		info.Position.x,
		info.Position.y,
		info.Position.z,
		FOOT_HALF_LENGTH * scale,
		FOOT_HALF_WIDTH * scale,
		math.atan2(forward.z, forward.x)
	)
end)
