-- the faces of half-life alyx with the flexes of ARKit, which ours have (face.lua): how much of its sliders each of them is. They have the
-- same names on all of its characters
local source2_flexes = {}
-- slider = amount, for one of a side @ is left_ or right_, and the name of ARKit goes on with Left or Right. Most sliders go both ways
-- from 0, as @lowerLipDepressorAndChinRaiser, whose two ends cannot be there together: what flexes want of one adds up.
-- What there is of each is so that the skin goes about as far as on ours, see source2_flexes.Poor for those that do not look the same
source2_flexes.Map = {
	["browInnerUp@"] = {["@innerBrowRaiser"] = 1},
	["browOuterUp@"] = {["@outerBrowRaiser"] = 0.9},
	["browDown@"] = {["@innerBrowLowerer"] = 0.5, ["@outerBrowLowerer"] = 0.7},
	["cheekSquint@"] = {["@cheekRaiser"] = 1},
	["cheekPuff@"] = {["@cheekSuckAndPuff"] = 0.75},
	["eyeSquint@"] = {["@lidTightener"] = 1},
	["eyeWide@"] = {["@eyeClosedAndLidRaiser"] = 0.7},
	["eyeBlink@"] = {["@eyeClosedAndLidRaiser"] = -1},
	["noseSneer@"] = {["@noseWrinkler"] = 1},
	["mouthUpperUp@"] = {["@upperLipRaiser"] = 0.5},
	["mouthLowerDown@"] = {["@lowerLipDepressorAndChinRaiser"] = -0.65},
	["mouthSmile@"] = {["@lipCornerPuller"] = 1, ["@lipCornerDepressorAndSharpLipPuller"] = 0.4},
	["mouthFrown@"] = {["@lipCornerDepressorAndSharpLipPuller"] = -1},
	["mouthStretch@"] = {["@lipStretcher"] = 0.55},
	["mouthDimple@"] = {["@dimpler"] = 0.45},
	["mouthPress@"] = {["@outerLipPressor"] = 0.7, ["@innerLipPressor"] = 0.7},
	["mouthPucker@"] = {["@lipPuckerer"] = 0.75},
	["mouthFunnel@"] = {["@upperLipSuckAndFunneler"] = 0.8, ["@lowerLipSuckAndFunneler"] = 0.8},
	["mouthShrugLower@"] = {["@lowerLipDepressorAndChinRaiser"] = 0.55},
	["mouthShrugUpper@"] = {["@upperLipsTowardAndPart"] = 0.6},
	mouthRollLower = {left_lowerLipSuckAndFunneler = -0.7, right_lowerLipSuckAndFunneler = -0.7},
	mouthRollUpper = {left_upperLipSuckAndFunneler = -1, right_upperLipSuckAndFunneler = -1},
	mouthClose = {
		left_upperLipsTowardAndPart = -2,
		right_upperLipsTowardAndPart = -2,
		left_lowerLipsTowardAndPart = -2,
		right_lowerLipsTowardAndPart = -2,
		jawDrop = -0.3,
	},
	mouthLeft = {lipSideways = 0.65},
	mouthRight = {lipSideways = -0.65},
	jawOpen = {jawDrop = 1},
	jawForward = {jawSuckAndThrust = 1},
	jawLeft = {jawSideways = 0.8},
	jawRight = {jawSideways = -0.8},
	tongueOut = {tongueInAndOut = 1, tongueTipInAndOut = 1},
}
-- what is a poor match, and why
source2_flexes.Poor = {
	["browDown@"] = "pulls the brows together more than down, ours go down",
	["cheekSquint@"] = "moves the skin below the eye, ours the whole cheek and four times as far",
	["mouthPress@"] = "goes up at the corners like a smirk, ours is pulled to the side",
	["mouthDimple@"] = "pulls the corner back into the cheek, ours to the side",
	["mouthStretch@"] = "pulls the corner back more than to the side",
	["mouthShrugUpper@"] = "there is none, this is the upper lip that parts from the lower one",
	["mouthLeft"] = "moves only the lips and the corners go forward",
	["mouthRight"] = "moves only the lips and the corners go forward",
	["mouthClose"] = "there is none, the lips are pushed together and the jaw goes up a bit, which closes them for a jaw that is open halfway but not one all the way down",
	["tongueOut"] = "the tongue goes forward onto the lower lip but not further out",
}
local sides = {{"Left", "left_"}, {"Right", "right_"}}
local sliders = {}

for name, amounts in pairs(source2_flexes.Map) do
	for _, side in ipairs(name:find("@", 1, true) and sides or {{"", ""}}) do
		local out = {}

		for slider, amount in pairs(amounts) do
			out[(slider:gsub("@", side[2]))] = amount
		end

		sliders[(name:gsub("@", side[1]))] = out
	end
end

-- the sliders for each flex of ARKit by its full name, as mouthSmileLeft
source2_flexes.Sliders = sliders

-- values has flexes of ARKit by name, returns the sliders they come to. Those that it does not know are left out
function source2_flexes.Translate(values)
	local out = {}

	for name, value in pairs(values) do
		for slider, amount in pairs(sliders[name] or {}) do
			out[slider] = (out[slider] or 0) + amount * value
		end
	end

	for slider, value in pairs(out) do
		out[slider] = math.clamp(value, -1, 1)
	end

	return out
end

return source2_flexes
