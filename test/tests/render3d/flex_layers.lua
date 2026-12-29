local T = import("test/environment.lua")
local flex_layers = import("goluwa/render3d/animation/flex_layers.lua")

local function is_near(a, b)
	T(math.abs((a or 0) - b))["<"](1e-6)
end

T.Test("layers of flexes add up, and one that replaces takes its part of the face", function()
	local stack = flex_layers.New()
	-- in another order than they are mixed in
	local speech = stack:GetLayer("speech", {Order = 2, Replace = true, Parts = flex_layers.MOUTH})
	local mood = stack:GetLayer("mood", {Order = 0})
	local animation = stack:GetLayer("animation", {Order = 1})
	mood:SetValues{mouthSmileLeft = 0.6, browDownLeft = 0.5}
	animation:SetValues{browDownLeft = 0.2, eyeBlinkLeft = 1}
	speech:SetValues{jawOpen = 0.4, browDownLeft = 1}
	speech:SetStrength(0.5)
	local values, is_new = stack:Update(0)
	T(is_new)["=="](true)
	is_near(values.mouthSmileLeft, 0.3)
	is_near(values.jawOpen, 0.2)
	-- the brows are not a part of speech
	is_near(values.browDownLeft, 0.7)
	is_near(values.eyeBlinkLeft, 1)
	T(select(2, stack:Update(0)))["=="](false)
	stack:RemoveLayer("speech")
	is_near(stack:Update(0).mouthSmileLeft, 0.6)
end)

T.Test("a layer fades from what it shows to other flexes, also in the middle of a fade", function()
	local stack = flex_layers.New()
	local layer = stack:GetLayer("mood", {})
	layer:SetValues{smile = 1}
	stack:Update(0)
	layer:FadeTo({frown = 1}, 1)
	local values = stack:Update(0.5)
	is_near(values.smile, 0.5)
	is_near(values.frown, 0.5)
	-- it goes on from there
	layer:FadeTo({smile = 1}, 1)
	is_near(stack:Update(0).smile, 0.5)
	values = stack:Update(1)
	is_near(values.smile, 1)
	is_near(values.frown, 0)
	T(layer:IsFading())["=="](false)
	layer:SetStrength(0, 2)
	is_near(stack:Update(1).smile, 0.5)
	is_near(stack:Update(1).smile, 0)
end)
