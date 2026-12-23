local event = import("goluwa/event.lua")
local impact_debris = import("lua/impact_debris.lua")
event.AddListener("Impact", "impact_debris", impact_debris.Show)
