local render = import("goluwa/render/render.lua")
local ray_reorder = {}

function ray_reorder.IsSupported()
	return render.GetDevice().ray_reorder ~= nil
end

return ray_reorder
