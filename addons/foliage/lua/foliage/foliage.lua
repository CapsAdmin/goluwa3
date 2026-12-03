import("lua/foliage/textures.lua")
local foliage = import("goluwa/render3d/procedural/library.lua").New("foliage")
import.loaded["lua/foliage/foliage.lua"] = foliage
import("lua/foliage/materials.lua")
import("lua/foliage/generators/banana.lua")
import("lua/foliage/generators/banyan.lua")
import("lua/foliage/generators/barringtonia.lua")
import("lua/foliage/generators/berry_bush.lua")
import("lua/foliage/generators/birch.lua")
import("lua/foliage/generators/branches.lua")
import("lua/foliage/generators/bush.lua")
import("lua/foliage/generators/cycad.lua")
import("lua/foliage/generators/dead_tree.lua")
import("lua/foliage/generators/delonix.lua")
import("lua/foliage/generators/dong.lua")
import("lua/foliage/generators/fern.lua")
import("lua/foliage/generators/flowers.lua")
import("lua/foliage/generators/grass_dry.lua")
import("lua/foliage/generators/grass_lawn.lua")
import("lua/foliage/generators/grass_meadow.lua")
import("lua/foliage/generators/grass_tussock.lua")
import("lua/foliage/generators/grass_wild.lua")
import("lua/foliage/generators/juniper.lua")
import("lua/foliage/generators/litter.lua")
import("lua/foliage/generators/log.lua")
import("lua/foliage/generators/mushrooms.lua")
import("lua/foliage/generators/oak.lua")
import("lua/foliage/generators/palm.lua")
import("lua/foliage/generators/peltophorum.lua")
import("lua/foliage/generators/pine.lua")
import("lua/foliage/generators/ravenala.lua")
import("lua/foliage/generators/reeds.lua")
import("lua/foliage/generators/rocks.lua")
import("lua/foliage/generators/stump.lua")
import("lua/foliage/generators/tree_lights.lua")
import("lua/foliage/generators/willow.lua")
foliage.gallery_blocks = {
	{category = "grass", spacing = 1.6, columns = 10},
	{category = "plants", spacing = 3, columns = 11},
	{category = "rocks", spacing = 4.5, columns = 12},
	{category = "trees", spacing = 15, columns = 8},
}
foliage.RegisterAll()
return foliage
