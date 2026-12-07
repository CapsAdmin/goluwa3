import("lua/props/textures.lua")
local props = import("goluwa/render3d/procedural/library.lua").New("props")
import.loaded["lua/props/props.lua"] = props
import("lua/props/materials.lua")
import("lua/props/decals.lua")
import("lua/props/generators/ac_unit.lua")
import("lua/props/generators/awning.lua")
import("lua/props/generators/bench.lua")
import("lua/props/generators/brick.lua")
import("lua/props/generators/brick_stack.lua")
import("lua/props/generators/corrugated_sheet.lua")
import("lua/props/generators/crate.lua")
import("lua/props/generators/drain_pipe.lua")
import("lua/props/generators/fan.lua")
import("lua/props/generators/flag.lua")
import("lua/props/generators/flag_pole.lua")
import("lua/props/generators/flag_string.lua")
import("lua/props/generators/foam_box.lua")
import("lua/props/generators/folding_table.lua")
import("lua/props/generators/food_stall.lua")
import("lua/props/generators/lighthouse.lua")
import("lua/props/generators/louver_panel.lua")
import("lua/props/generators/market_umbrella.lua")
import("lua/props/generators/plastic_chair.lua")
import("lua/props/generators/plastic_stool.lua")
import("lua/props/generators/plastic_table.lua")
import("lua/props/generators/pot.lua")
import("lua/props/generators/power_line.lua")
import("lua/props/generators/railing_segment.lua")
import("lua/props/generators/ramp.lua")
import("lua/props/generators/round_stool.lua")
import("lua/props/generators/shop_door.lua")
import("lua/props/generators/sign.lua")
import("lua/props/generators/sign_light.lua")
import("lua/props/generators/sign_stand.lua")
import("lua/props/generators/slotted_bin.lua")
import("lua/props/generators/step_ramp.lua")
import("lua/props/generators/stone_bench.lua")
import("lua/props/generators/street_strip.lua")
import("lua/props/generators/tarp.lua")
import("lua/props/generators/tissue_box.lua")
import("lua/props/generators/tree_grate.lua")
import("lua/props/generators/tree_planter.lua")
import("lua/props/generators/tree_stakes.lua")
import("lua/props/generators/tube_house.lua")
import("lua/props/generators/utility_cabinet.lua")
import("lua/props/generators/water_tank.lua")
import("lua/props/generators/wheelie_bin.lua")
props.gallery_blocks = {
	{category = "furniture", spacing = 2.4, columns = 8},
	{category = "household", spacing = 0.8, columns = 8},
	{category = "street", spacing = 20, columns = 1, gap = 6},
	{category = "building", spacing = 4, columns = 6},
	{category = "garden", spacing = 1.2, columns = 8},
	{category = "appliance", spacing = 1.2, columns = 6},
	{category = "construction", spacing = 4, columns = 4},
}
props.RegisterAll()
return props
