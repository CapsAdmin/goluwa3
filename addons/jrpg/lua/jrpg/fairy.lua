local npcs = import("lua/npcs.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
import("lua/components/fairy.lua")

local function numbered(format, first, last)
	local paths = {}

	for i = first, last do
		paths[#paths + 1] = format:format(i)
	end

	return paths
end

-- the gmod jrpg fairy: a small light that flies about and talks without a language (the zelda sounds of the original)
-- and giggles when something happens to another one. Its assets are mounted from gmod and the notagain workshop addons
npcs.Register(
	"fairy",
	{
		Motor = "fly",
		Faction = "friend",
		Health = 20,
		FearCap = 0,
		LoyaltyCap = 0,
		Drives = false,
		MinSpeed = 0.2,
		MaxSpeed = 1.6,
		HeightMin = 1,
		HeightMax = 3,
		KeepHeight = 2,
		AvoidLand = 10,
		Separation = 2,
		AttractMin = 1,
		AttractMax = 8,
		Size = Vec3(0.2, 0.2, 0.2),
		Center = Vec3(0, 0, 0),
		Sounds = {
			Idle = {Paths = numbered("alan/midna/speech%d.wav", 1, 47), Gain = 0.5, Pitch = 1.22},
			Alert = {Paths = numbered("alan/nymph/nymphgiggle_%02d.wav", 1, 9), Gain = 0.7},
			Laugh = {Paths = numbered("alan/nymph/nymphgiggle_%02d.wav", 1, 9), Gain = 0.7},
			Pain = {Paths = numbered("alan/nymph/nymphhit_%02d.wav", 1, 4), Gain = 0.8},
			Death = {Paths = numbered("alan/nymph/nymphhit_%02d.wav", 1, 4), Gain = 0.8},
		},
		Components = {
			fairy = {},
			light_point = {Range = 8, Lumen = 100, OcclusionMap = false},
		},
	}
)
