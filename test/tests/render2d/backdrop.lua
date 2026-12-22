local T = import("test/environment.lua")
local render = import("goluwa/render/render.lua")
local render2d = import("goluwa/render2d/render2d.lua")

local function rect(r, g, b, x, y, w, h)
	render2d.SetTexture(nil)
	render2d.SetColor(r, g, b, 1)
	render2d.DrawRect(x, y, w, h)
end

local function glass(x, y, w, h, reuse)
	local ready = render2d.PrepareBackdrop(x, y, w, h, 8, reuse)

	if ready then
		render2d.SetColor(1, 1, 1, 1)
		render2d.DrawBackdrop(8, {x = x, y = y, w = w, h = h, int = true})
	end

	return ready
end

T.Test2D("backdrops are blurred again only over what was drawn since", function(width, height)
	render2d.BeginBackdrops(render.GetCommandBuffer(), render.target)
	rect(0.2, 0.6, 0.4, 0, 0, width, height)
	rect(1, 0, 0, 200, 0, 100, 200)
	-- what the pass had in its stencil is still there after a pause
	render2d.ClearStencil(0)
	render2d.SetStencilMode("write", 1)
	rect(0.2, 0.6, 0.4, 400, 300, 50, 50)
	render2d.SetStencilMode("none")
	T(glass(20, 20, 100, 100))["=="](true)
	T(render2d.GetBackdropCaptureCount())["=="](1)
	T(glass(150, 20, 200, 100))["=="](true)
	T(render2d.GetBackdropCaptureCount())["=="](1)
	-- over the first one
	T(glass(60, 60, 40, 40, true))["=="](false)
	rect(0, 0, 1, 20, 20, 100, 100)
	T(glass(40, 40, 60, 60))["=="](true)
	T(render2d.GetBackdropCaptureCount())["=="](2)
	T(glass(400, 100, 50, 50))["=="](true)
	T(render2d.GetBackdropCaptureCount())["=="](2)
	render2d.SetStencilMode("test", 1)
	rect(1, 1, 1, 380, 280, 100, 100)
	render2d.SetStencilMode("none")
	return function()
		T.AssertScreenPixel{pos = {425, 125}, color = {0.2, 0.6, 0.4, 1}, tolerance = 0.01}
		T.AssertScreenPixel{pos = {250, 50}, color = {1, 0, 0, 1}, tolerance = 0.02}
		T.AssertScreenPixel{pos = {70, 70}, color = {0, 0, 1, 1}, tolerance = 0.02}
		T.AssertScreenPixel{pos = {425, 325}, color = {1, 1, 1, 1}, tolerance = 0.01}
		T.AssertScreenPixel{pos = {390, 290}, color = {0.2, 0.6, 0.4, 1}, tolerance = 0.01}
	end
end)
