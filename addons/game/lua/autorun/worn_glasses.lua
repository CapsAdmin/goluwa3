local event = import("goluwa/event.lua")
local Quat = import("goluwa/structs/quat.lua")
local heads = import("lua/body/heads.lua")
-- the head bone in a head that faces forward with y up, as in worn_fit.lua of source_loader
local HEAD = Quat(0.4353, 0.4353, -0.5572, 0.5572)
local glasses = heads.List.kleiner.glasses

-- glasses that are added in the character editor are put in front of the eyes, where kleiner has them
event.AddListener("GetModelWornFit", "glasses", function(path)
	if path ~= glasses.model then return end

	return "head", HEAD * glasses.rotation, HEAD:VecMul(glasses.position)
end)
