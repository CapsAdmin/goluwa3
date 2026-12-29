local ffi = require("ffi")
local flex_rules = import("goluwa/render3d/animation/flex_rules.lua")
-- the faces of source models on those of makehuman people: the scenes, the speech and the expressions of the game move sliders of
-- the same names as on its characters, and these say how much of each flex of makehuman (face.lua) one of its characters would have
local source_flexes = {}
-- How the sliders pull at the muscles, by their numbers in the facial action coding system, in the language of flex_rules.lua. Those that
-- pull at the same place share it, in the same way as on source models, or the same scene would look different. smile is one with
-- open lips and takes the place of what else is at the corners of the mouth
local UNITS = [[
open$ = smile @part 1 smile - * + @puckerer + @funneler + @upper_raiser 0.5 * + lower_lip 0.5 * +
free = 1 presser - 1 bite - *
AU10$ = @upper_raiser @upper_raiser 0.5 * * %free * %open$ /
AU25$ = @part @part * %free * %open$ / 1 smile - *
AU12AU25$ = smile smile * %free * %open$ /
AU18$ = @puckerer @puckerer * %free * %open$ /
AU22$ = @funneler @funneler * %free * %open$ /
AU17$ = chin_raiser 1 jaw_drop 0.5 * - * 1 bite - * 1 0.6 %AU25$ %AU18$ + %AU22$ + * - 0 max * 1 smile - *
pulled$ = %AU18$ 0.8 * %AU22$ 0.8 * + %AU17$ + bite + @corner_puller + @stretcher + @corner_depressor +
kept = 1 jaw_drop 0.5 * -
AU12$ = @corner_puller @corner_puller * %pulled$ / %kept * 1 smile - *
AU20$ = @stretcher @stretcher * %pulled$ / %kept * 1 smile - *
AU15$ = @corner_depressor @corner_depressor * %pulled$ / %kept * 1 smile 0.5 * - *
AU24 = presser 1 presser - tightener * +
AU31 = jaw_clencher jaw_clencher * jaw_clencher jaw_drop + /
AU26 = jaw_drop jaw_drop * jaw_clencher jaw_drop + /
AU27$ = @mouth_drop @mouth_drop * 0.5 %open$ * @mouth_drop + / %free * %AU26 *
AU27 = %AU27R %AU27L + 0.5 *
AU16 = lower_lip lower_lip 0.5 * * %free * %openR %openL + 0.5 * / 1 %AU27 - *
]]
-- how much there is of each flex of makehuman. How much of it is as far as a source model goes was measured on breen
local SHAPES = [[
browInnerUp& = @inner_raiser
browOuterUp& = @outer_raiser
browDown& = @lowerer
cheekSquint& = @cheek_raiser 0.5 *
eyeSquint& = @cheek_raiser @lid_tightener max
eyeWide& = @lid_raiser
eyeBlink& = @lid_closer blink max @lid_droop 0.35 * max
noseSneer& = wrinkler
mouthUpperUp& = %AU10$ wrinkler 0.4 * + %AU12AU25$ 0.45 * + %AU25$ 0.15 * + %AU22$ 0.25 * +
mouthLowerDown& = %AU25$ %AU16 + %AU12AU25$ 1.2 * + %AU22$ +
mouthSmile& = %AU12$ 0.75 * %AU12AU25$ 1.1 * +
mouthFrown& = %AU15$ 0.9 *
mouthStretch& = %AU20$
mouthPress& = %AU24 0.6 *
mouthDimple& = @dimpler
mouthPucker& = %AU18$
mouthFunnel& = %AU22$ 0.8 *
mouthShrugLower& = %AU17$ %AU31 0.5 * +
mouthShrugUpper& = %AU17$ 0.5 * %AU12AU25$ 0.6 * + %AU10$ 0.35 * +
mouthRollLower = bite %AU24 0.4 * max
mouthRollUpper = %AU24 0.3 *
jawOpen = %AU26 0.42 0.1 %AU27 * + *
mouthClose = %AU26 %AU27 - 0.42 *
jawForward = jaw_forward
jawLeft = jaw_sideways neg 0 max
jawRight = jaw_sideways 0 max
mouthLeft = mouth_sideways neg 0 max
mouthRight = mouth_sideways 0 max
cheekPuff& = @cheek_puffer
tongueOut = tongue_out
]]
local rules = flex_rules.New()
local shapes = {}
-- these go to both sides of 0
rules:AddController("jaw_sideways", -1, 1)
rules:AddController("mouth_sideways", -1, 1)

flex_rules.EachRule(UNITS, function(name, text)
	rules:AddRule(name, text)
end)

flex_rules.EachRule(SHAPES, function(name, text)
	shapes[name] = rules:AddRule(name, text)
end)

local sliders = ffi.new("float[?]", #rules.ControllerNames)
local amounts = ffi.new("float[?]", rules.DescCount)

-- the names of the sliders that it knows
function source_flexes.GetNames()
	return rules.ControllerNames
end

-- whether a rig has the flexes of makehuman
function source_flexes.IsFor(rig)
	return rig:HasFlex("mouthSmileLeft")
end

-- values has sliders of source models by name, out gets those of makehuman that are not 0. Those that makehuman has nothing for, as the
-- pupils, are left out
function source_flexes.Translate(values, out)
	ffi.fill(sliders, ffi.sizeof(sliders))

	for name, value in pairs(values) do
		local index = rules.controllers[name]

		if index then sliders[index] = value end
	end

	rules:Compute(sliders, amounts)

	for name, index in pairs(shapes) do
		if amounts[index] ~= 0 then out[name] = amounts[index] end
	end

	return out
end

return source_flexes
