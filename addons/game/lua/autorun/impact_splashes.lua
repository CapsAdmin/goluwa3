if not CLIENT then return end

local event = import("goluwa/event.lua")
local splashes = import("lua/splashes.lua")
event.AddListener("Impact", "splashes", splashes.Show)
