import("lua/foliage/textures.lua")
local foliage = import("lua/procedural/library.lua").New("foliage")
import.loaded["lua/foliage/foliage.lua"] = foliage
import("lua/foliage/materials.lua")
import("lua/foliage/trees.lua")
import("lua/foliage/grass.lua")
import("lua/foliage/rocks.lua")
import("lua/foliage/plants.lua")
import("lua/foliage/banana.lua")
import("lua/foliage/dong.lua")
import("lua/foliage/ravenala.lua")
import("lua/foliage/cycad.lua")
import("lua/foliage/banyan.lua")
import("lua/foliage/fairy_lights.lua")
foliage.gallery_blocks = {
	{category = "grass", spacing = 1.6, columns = 10},
	{category = "plants", spacing = 3, columns = 11},
	{category = "rocks", spacing = 4.5, columns = 12},
	{category = "trees", spacing = 15, columns = 8},
}
foliage.RegisterAll()
return foliage
