-- what feelings look like on the faces of makehuman people (body/face.lua). The expression component (components/expression.lua) shows them
local face = import("lua/body/face.lua")
local expressions = {}
-- each at its strongest. A flex without a side is on both. Eyes is what Eyes:SetMood takes
expressions.List = {
	happy = {
		Flex = {
			mouthSmile = 0.8,
			cheekSquint = 0.45,
			eyeSquint = 0.4,
			mouthLowerDown = 0.12,
			mouthUpperUp = 0.12,
			mouthDimple = 0.2,
			browOuterUp = 0.15,
			browInnerUp = 0.15,
		},
		Eyes = {Away = -0.2},
	},
	laughing = {
		Flex = {
			mouthSmile = 1,
			cheekSquint = 0.6,
			eyeSquint = 0.75,
			eyeBlink = 0.2,
			mouthLowerDown = 0.35,
			mouthUpperUp = 0.45,
			jawOpen = 0.35,
			browInnerUp = 0.15,
			browOuterUp = 0.25,
			noseSneer = 0.15,
		},
		Eyes = {Wet = 0.15, Blink = 0.5},
	},
	sad = {
		Flex = {
			browInnerUp = 0.8,
			browDown = 0.25,
			eyeBlink = 0.18,
			mouthFrown = 0.55,
			mouthShrugLower = 0.25,
			mouthPress = 0.1,
		},
		Eyes = {Wet = 0.12, Away = 0.6, Down = 11, Blink = 0.2},
	},
	crying = {
		Flex = {
			browInnerUp = 1,
			browDown = 0.55,
			eyeBlink = 0.25,
			eyeSquint = 0.55,
			cheekSquint = 0.4,
			noseSneer = 0.35,
			mouthFrown = 0.75,
			mouthStretch = 0.45,
			mouthShrugLower = 0.4,
			mouthLowerDown = 0.2,
			mouthUpperUp = 0.15,
			jawOpen = 0.06,
		},
		Eyes = {Wet = 1, Red = 0.15, Away = 0.8, Down = 13, Blink = 0.9},
	},
	angry = {
		Flex = {
			browDown = 1,
			browOuterUp = 0.12,
			eyeWide = 0.25,
			eyeSquint = 0.45,
			noseSneer = 0.5,
			mouthUpperUp = 0.12,
			mouthFrown = 0.35,
			mouthPress = 0.5,
			mouthRollLower = 0.2,
			mouthShrugLower = 0.25,
			jawForward = 0.3,
		},
		Eyes = {Away = -1, Blink = -0.8},
	},
	afraid = {
		Flex = {
			browInnerUp = 0.95,
			browOuterUp = 0.5,
			browDown = 0.35,
			eyeWide = 0.85,
			mouthStretch = 0.65,
			mouthFrown = 0.2,
			mouthLowerDown = 0.2,
			jawOpen = 0.12,
		},
		Eyes = {Wet = 0.08, Away = 0.2, Blink = 0.3},
	},
	surprised = {
		Flex = {
			browInnerUp = 0.85,
			browOuterUp = 0.9,
			eyeWide = 0.7,
			jawOpen = 0.3,
			mouthFunnel = 0.15,
		},
		Eyes = {Away = -0.6, Blink = -0.6},
	},
	disgusted = {
		Flex = {
			browDown = 0.6,
			eyeSquint = 0.55,
			cheekSquint = 0.35,
			noseSneer = 1,
			mouthUpperUp = 0.5,
			mouthFrown = 0.4,
			mouthShrugLower = 0.35,
		},
		Eyes = {Away = 0.5},
	},
	smug = {
		Flex = {
			mouthSmileRight = 0.65,
			mouthDimpleRight = 0.5,
			mouthSmileLeft = 0.12,
			mouthPress = 0.2,
			cheekSquintRight = 0.25,
			eyeSquint = 0.3,
			eyeBlink = 0.12,
			browOuterUpLeft = 0.45,
			browInnerUpLeft = 0.2,
			browDownRight = 0.2,
		},
		Eyes = {Away = -0.4, Blink = -0.3},
	},
	tired = {
		Flex = {
			eyeBlink = 0.38,
			browInnerUp = 0.25,
			browOuterUp = 0.1,
			mouthFrown = 0.15,
			jawOpen = 0.04,
		},
		Eyes = {Red = 0.25, Away = 0.4, Down = 7, Blink = 0.5},
	},
}
expressions.Names = {
	"happy",
	"laughing",
	"sad",
	"crying",
	"angry",
	"afraid",
	"surprised",
	"disgusted",
	"smug",
	"tired",
}
-- no two people have the same smile, and nobody one that is even: how much more or less of each flex somebody uses, and how much more on one
-- side than on the other
local OWN, UNEVEN = 0.18, 0.08

-- the same number for the same text, from -1 to 1
local function get_chance(text)
	local hash = 5381

	for i = 1, #text do
		hash = (hash * 33 + text:byte(i)) % 4294967296
	end

	-- texts that only differ at the end are far apart after this
	hash = (hash * 69069 + 12345) % 4294967296
	hash = (hash * 69069 + 12345) % 4294967296
	return hash / 4294967295 * 2 - 1
end

-- one that people can show: {Flex, Eyes}, with a side on every flex that has one. seed is whose it is, any number or text, or nil for one that
-- is even
function expressions.Get(name, seed)
	local info = expressions.List[name] or error("unknown expression " .. tostring(name), 2)
	local flex = face.GetFlex()
	local out = {Flex = {}, Eyes = info.Eyes or {}}

	for key, value in pairs(info.Flex) do
		local own = seed and 1 + get_chance(seed .. name .. key) * OWN or 1

		if flex.controllers[key] then
			out.Flex[key] = math.min(value * own, 1)
		else
			local lean = seed and get_chance(seed .. "side" .. key) * UNEVEN or 0
			assert(flex.controllers[key .. "Right"], key)
			out.Flex[key .. "Right"] = math.min(value * own * (1 + lean), 1)
			out.Flex[key .. "Left"] = math.min(value * own * (1 - lean), 1)
		end
	end

	return out
end

return expressions
