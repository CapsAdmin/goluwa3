local T = import("test/environment.lua")
local face = import("lua/body/face.lua")
local faces = import("lua/faces.lua")
local source_flexes = import("lua/body/source_flexes.lua")

T.Test("sliders of source models become flexes that makehuman faces have", function()
	local flex = face.GetFlex()

	for name, preset in pairs(faces.Presets) do
		for controller, value in pairs(source_flexes.Translate(preset.Flex, {})) do
			T(flex.controllers[controller] ~= nil)["=="](true)
			T(value >= 0)["=="](true)
		end
	end

	local out = source_flexes.Translate({right_corner_puller = 1, jaw_sideways = -0.5, dilator = 1}, {})
	T(out.mouthSmileRight > 0.5)["=="](true)
	T(out.mouthSmileLeft)["=="](nil)
	T(out.jawLeft)["=="](0.5)
	T(out.jawRight)["=="](nil)
end)
