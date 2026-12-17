local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local third_person = import("lua/third_person.lua")
local camera_modes = import("lua/camera_modes.lua")
local fishing = import("lua/fishing.lua")
-- fishingmod 2's name tags: whose line is whose far out on the water, yours too; a catch biting pops the tag and shakes it
local TAG_LINE_LENGTH = 3
local TAG_HEIGHT = 0.6
local TAG_SIZE = 20
local TAG_FADE_FROM = 40
local TAG_FADE_TO = 80
local BITE_SCALE = 1.4
local BITE_TIME = 0.5
local BITE_SHAKE = 6
local BITE_SHAKE_SPEED = 70
local bitten_at = setmetatable({}, {__mode = "k"})

event.AddListener("FishingFishBite", "fishing_hud", function(player)
	bitten_at[player] = system.GetElapsedTime()
end)

event.AddListener("DrawHUD", "fishing_hud", function()
	if third_person.IsHudHidden() or camera_modes.IsHudHidden() then return end

	local w, h = render2d.GetSize()
	local camera = render3d.GetMainCamera()
	local eye = camera:GetPosition()
	local active = theme.active
	local font, weight = active:GetTextStyle("body_strong")
	local now = system.GetElapsedTime()

	for _, rod in ipairs(fishing.GetRods()) do
		local player = rod:GetPlayer()
		local hook = rod:GetHook()

		if player and hook and rod.Length > TAG_LINE_LENGTH then
			local position = hook:GetPosition() + Vec3(0, TAG_HEIGHT, 0)
			local alpha = 1 - math.clamp(
					(position:Distance(eye) - TAG_FADE_FROM) / (TAG_FADE_TO - TAG_FADE_FROM),
					0,
					1
				)
			local screen = alpha > 0 and camera:WorldPositionToScreen(position, w, h)

			if screen then
				local since = now - (bitten_at[player] or -math.huge)
				local pop = math.max(1 - since / BITE_TIME, 0)
				local scale = h / 1080
				local shake_x, shake_y = 0, 0

				if pop > 0 then
					shake_x = math.sin(since * BITE_SHAKE_SPEED) * BITE_SHAKE * scale * pop
					shake_y = math.cos(since * BITE_SHAKE_SPEED * 1.3) * BITE_SHAKE * scale * pop
				end

				local text = player:GetName()
				local size = TAG_SIZE * scale * (1 + (BITE_SCALE - 1) * pop)
				local tw, th = render2d.GetTextSize(text, font, size, weight)
				render2d.DrawText{
					text = text,
					x = screen.x - tw / 2 + shake_x,
					y = screen.y - th + shake_y,
					font = font,
					weight = weight,
					size = size,
					foreground_color = active:GetColor("text_on_dark"),
					shadow_x = 2,
					alpha = alpha,
				}
			end
		end
	end
end)
