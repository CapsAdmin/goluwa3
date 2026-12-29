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
	-- only this lowers the outer end alone
	["browOuterDown@"] = {["@squint"] = 0.7},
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
	["browOuterDown@"] = "squints as well",
	["cheekSquint@"] = "moves the skin below the eye, ours the whole cheek and four times as far",
	["mouthPress@"] = "one for the outer half of the lips and one for the inner",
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

-- the other way, for a recorded face on one of ours: what is there of our flexes for a slider that is up, and for one that is down
source2_flexes.Back = {
	["@innerBrowRaiser"] = {{["browInnerUp@"] = 1}},
	["@outerBrowRaiser"] = {{["browOuterUp@"] = 1}},
	-- it mostly pulls the brows together
	["@innerBrowLowerer"] = {{["browDown@"] = 0.35}},
	["@outerBrowLowerer"] = {{["browDown@"] = 0.55}},
	-- these push the cheek up and out as well as the lower lid, by as many millimeters as ours do then
	["@cheekRaiser"] = {{["cheekSquint@"] = 0.45, ["eyeSquint@"] = 0.3}},
	["@lidTightener"] = {{["eyeSquint@"] = 0.6}},
	-- and this the outer end of the brow down
	["@squint"] = {{["cheekSquint@"] = 0.38, ["eyeSquint@"] = 0.5, ["browOuterDown@"] = 0.9}},
	["@upperCheekDownAndUp"] = {{["cheekSquint@"] = 0.5}},
	["@eyeClosedAndLidRaiser"] = {{["eyeWide@"] = 1}, {["eyeBlink@"] = 1}},
	["@noseWrinkler"] = {{["noseSneer@"] = 1, ["cheekSquint@"] = 0.4}},
	["@upperLipRaiser"] = {{["mouthUpperUp@"] = 1.5}},
	["@lowerLipDepressorAndChinRaiser"] = {{["mouthShrugLower@"] = 0.8}, {["mouthLowerDown@"] = 1.1}},
	["@lipCornerPuller"] = {{["mouthSmile@"] = 0.9}},
	["@lipCornerDepressorAndSharpLipPuller"] = {{["mouthSmile@"] = 0.3}, {["mouthFrown@"] = 1}},
	["@lipStretcher"] = {{["mouthStretch@"] = 1.5}},
	["@dimpler"] = {{["mouthDimple@"] = 1.5}},
	["@outerLipPressor"] = {{["mouthPress@"] = 0.7}},
	["@innerLipPressor"] = {{["mouthPress@"] = 0.7}},
	["@lipPuckerer"] = {{["mouthPucker@"] = 1.2}},
	["@upperLipSuckAndFunneler"] = {{["mouthFunnel@"] = 0.6}, {mouthRollUpper = 0.5}},
	["@lowerLipSuckAndFunneler"] = {{["mouthFunnel@"] = 0.4}, {mouthRollLower = 0.7}},
	["@upperLipsTowardAndPart"] = {{["mouthUpperUp@"] = 0.6}, {mouthClose = 0.12}},
	["@lowerLipsTowardAndPart"] = {{["mouthLowerDown@"] = 0.6}, {mouthClose = 0.25}},
	["@cheekSuckAndPuff"] = {{["cheekPuff@"] = 1.2}},
	-- their jaw goes further down, and their upper lip is higher over the teeth
	jawDrop = {{jawOpen = 1.25, mouthUpperUpLeft = 0.4, mouthUpperUpRight = 0.4}},
	jawSuckAndThrust = {{jawForward = 1}},
	jawSideways = {{jawLeft = 1.2}, {jawRight = 1.2}},
	lipSideways = {{mouthLeft = 1.5}, {mouthRight = 1.5}},
	-- ours comes further out
	tongueInAndOut = {{tongueOut = 0.4}},
}
local back = {}
-- how much of what lowers a brow is gone when something else raises it all the way, and the other way around
local KNIT = 0.85
-- how fast a squint of the lids goes away as the upper ones go down
local SQUINT_HANGING = 2

for name, ways in pairs(source2_flexes.Back) do
	for _, side in ipairs(name:find("@", 1, true) and sides or {{"", ""}}) do
		local out = {{}, {}}

		for i, amounts in ipairs(ways) do
			for flex, amount in pairs(amounts) do
				out[i][#out[i] + 1] = {(flex:gsub("@", side[1])), amount}
			end
		end

		back[(name:gsub("@", side[2]))] = out
	end
end

-- values has sliders by name, returns the flexes of ARKit they come to. Where the eyes look is left out, as it is no flex of ours
function source2_flexes.TranslateBack(values, out)
	out = out or {}

	for slider, value in pairs(values) do
		local ways = back[slider]

		for _, entry in ipairs(ways and ways[value > 0 and 1 or 2] or {}) do
			out[entry[1]] = (out[entry[1]] or 0) + entry[2] * math.abs(value)
		end
	end

	-- what lowers their brows also pulls them together, which with the inner ends up is a worried look. Ours would be an angry one
	for _, side in ipairs(sides) do
		local down, inner, outer = "browDown" .. side[1], "browInnerUp" .. side[1], "browOuterUp" .. side[1]
		out[down] = (out[down] or 0) * (1 - KNIT * math.min(out[inner] or 0, 1))
		-- theirs are still quite open where ours are half shut
		local blink = "eyeBlink" .. side[1]
		out[blink] = (out[blink] or 0) ^ 1.5
		-- lids that hang are close to the lower ones already, which a squint pushes up. Ours would shut
		local squint = "eyeSquint" .. side[1]
		out[squint] = math.min(out[squint] or 0, 1) * (
				1 - math.clamp((values[side[2] .. "eyeClosedAndLidRaiser"] or 0) * -SQUINT_HANGING, 0, 1)
			)
		out[outer] = (
				out[outer] or
				0
			) * (
				1 - KNIT * math.min(values[side[2] .. "outerBrowLowerer"] or 0, 1)
			)
	end

	for flex, value in pairs(out) do
		out[flex] = math.min(value, 1)
	end

	return out
end

-- whether a rig has the sliders
function source2_flexes.IsFor(rig)
	return rig:HasFlex("jawDrop")
end

return source2_flexes
