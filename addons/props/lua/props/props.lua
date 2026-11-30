import("lua/props/textures.lua")
local props = import("lua/procedural/library.lua").New("props")
import.loaded["lua/props/props.lua"] = props
import("lua/props/materials.lua")
import("lua/props/furniture.lua")
props.gallery_blocks = {
	{category = "furniture", spacing = 2.4, columns = 8},
}
props.RegisterAll()
return props
