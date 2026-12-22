local objects = import("goluwa/objects/objects.lua")
local Polygon2D = import("goluwa/render2d/polygon_2d.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local META = objects.CreateTemplate("render2d_sprite_batch")
META:GetSet("AutoFlush", true)

function META.New(count)
	local self = META:CreateObject()
	self.count = count
	self.poly = Polygon2D.New(6 * count)
	self.poly:SetWorldMatrixMultiply(true)
	self.i = 1
	return self
end

function META:Draw(i)
	render2d.PushMatrix()
	render2d.LoadIdentity()
	self.poly:Draw(i or ((self.i - 1) * 6))
	render2d.PopMatrix()
end

function META:Flush()
	render2d.PushTexture(self.last_tex)
	render2d.PushColor(1, 1, 1, 1)
	-- the alpha multiplier is in the vertex colors already
	local alpha_multiplier = render2d.GetAlphaMultiplier()
	render2d.SetAlphaMultiplier(1)
	self:Draw()
	render2d.SetAlphaMultiplier(alpha_multiplier)
	render2d.PopColor()
	render2d.PopTexture()
	self.last_tex = render2d.GetTexture()
	self.i = 1
end

function META:AddRectangle(x, y, w, h, a, ox, oy)
	if render2d.GetTexture() ~= self.last_tex or self.i > self.count then
		if self.AutoFlush then self:Flush() end
	end

	render2d.PushMatrix()

	if x and y then render2d.Translate(x, y) end

	if a then render2d.Rotate(a) end

	if ox then render2d.Translate(-ox, -oy) end

	if w and h then render2d.Scale(w, h) end

	local r, g, b, a = render2d.GetColor()
	a = a * (render2d.GetAlphaMultiplier() or 1)
	self.poly:SetColor(r, g, b, a)
	self.poly:SetUV(render2d.GetColorUV())
	self.poly:SetRect(self.i, 0, 0, 1, 1)
	self.i = self.i + 1
	render2d.PopMatrix()
end

META:Register()
return META
