import("lua/props/textures.lua")
local props = import("lua/procedural/library.lua").New("props")
import.loaded["lua/props/props.lua"] = props
import("lua/props/materials.lua")
import("lua/props/furniture.lua")
import("lua/props/household.lua")
import("lua/props/street.lua")
import("lua/props/building.lua")
import("lua/props/house.lua")
import("lua/props/utility.lua")
import("lua/props/signs.lua")
import("lua/props/garden.lua")
import("lua/props/appliance.lua")
import("lua/props/flags.lua")
import("lua/props/stalls.lua")
props.gallery_blocks = {
	{category = "furniture", spacing = 2.4, columns = 8},
	{category = "household", spacing = 0.8, columns = 8},
	{category = "street", spacing = 20, columns = 1, gap = 6},
	{category = "building", spacing = 4, columns = 6},
	{category = "garden", spacing = 1.2, columns = 8},
	{category = "appliance", spacing = 1.2, columns = 6},
}
props.RegisterAll()
return props
