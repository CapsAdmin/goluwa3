local event = import("goluwa/event.lua")
local bullet_impacts = import("lua/bullet_impacts.lua")

event.AddListener("Impact", "bullet_impacts", function(info)
	if info.Kind == "bullet" then bullet_impacts.Show(info) end
end)
