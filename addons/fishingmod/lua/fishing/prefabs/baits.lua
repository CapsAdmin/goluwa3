local fishing = import("lua/fishing.lua")

-- the first fishing mod's bait, one per set of bait models its catches named; the merchant sells them
local function bait(name, models, description)
	fishing.RegisterItem{
		Name = name,
		Kind = "bait",
		Models = models,
		Description = description,
	}
end

bait(
	"gibs",
	{
		"models/gibs/antlion_gib_large_1.mdl",
		"models/gibs/antlion_gib_large_2.mdl",
		"models/gibs/antlion_gib_large_3.mdl",
		"models/gibs/strider_gib1.mdl",
		"models/gibs/strider_gib2.mdl",
	},
	"Chunks of something big.\nSomething bigger likes them."
)
bait(
	"bugbait",
	{"models/weapons/w_bugbait.mdl"},
	"Squeeze it and dumb things\ncome running."
)
bait(
	"pulse_ammo",
	{"models/items/combine_rifle_ammo01.mdl"},
	"Combine machines can smell\ntheir own."
)
bait(
	"sandwich",
	{"models/weapons/c_models/c_sandwich/c_sandwich.mdl"},
	"Somebody big is hungry."
)
bait(
	"wrench",
	{"models/props_c17/tools_wrench01a.mdl"},
	"For what was built and sank."
)
bait(
	"pickaxe",
	{"models/props_2fort/pick001.mdl"},
	"Dig the bottom for stone\nand what is in it."
)
bait("pot", {"models/props_c17/metalpot002a.mdl"}, "A pot looking for its stove.")
bait(
	"explosives",
	{
		"models/props_explosive/explosive_butane_can.mdl",
		"models/props_explosive/explosive_butane_can02.mdl",
		"models/weapons/w_c4_planted.mdl",
	},
	"Like calls to like."
)
bait(
	"sphere",
	{"models/props/sphere.mdl"},
	"Something round and talkative\nis looking for company."
)
bait("skull", {"models/gibs/hgibs.mdl"}, "Headcrabs go for heads.")
bait(
	"cash_register",
	{"models/props_c17/cashregister01a.mdl"},
	"Money goes where money is."
)
bait("plug", {"models/props_lab/tpplug.mdl"}, "Radios want power.")
bait("gravestone", {"models/props_c17/gravestone003a.mdl"}, "Calls up the drowned.")
bait(
	"antenna",
	{"models/props_radiostation/radio_antenna01_stay.mdl"},
	"Radios want a signal."
)
bait(
	"bomb_scraps",
	{
		"models/combine_helicopter/bomb_debris_1.mdl",
		"models/combine_helicopter/bomb_debris_2.mdl",
		"models/combine_helicopter/bomb_debris_3.mdl",
	},
	"What is left of a bomb\nbrings up the rest."
)
bait("sawblade", {"models/props_junk/sawblade001a.mdl"}, "For furniture that sank.")
bait(
	"bottles",
	{
		"models/props_gameplay/bottle001.mdl",
		"models/props_junk/garbage_glassbottle001a.mdl",
		"models/props_junk/garbage_glassbottle002a.mdl",
		"models/props_junk/garbage_glassbottle003a.mdl",
		"models/props_junk/glassbottle01a.mdl",
		"models/props_junk/glassjug01.mdl",
		"models/weapons/w_bugbait.mdl",
		"models/weapons/w_models/w_bottle.mdl",
	},
	"Gnomes like a drink."
)
