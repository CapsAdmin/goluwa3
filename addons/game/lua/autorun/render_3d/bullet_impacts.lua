local event = import("goluwa/event.lua")
local bullet_impacts = import("lua/bullet_impacts.lua")

event.AddListener("Impact", "bullet_impacts", function(info)
	if info.Kind == "bullet" then
		bullet_impacts.Show(info)
	elseif info.Kind == "strike" then
		bullet_impacts.ShowStrike(info)
	end
end)
