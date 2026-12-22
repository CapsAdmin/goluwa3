local objects = import("goluwa/objects/objects.lua")
local assets = import("goluwa/assets.lua")
local system = import("goluwa/system.lua")
local Color = import("goluwa/structs/color.lua")
local ffi = require("ffi")
-- a strip that faces the camera from its entity to another node of its prefab instance: a cable, a ray, a blade.
-- The line between the two bows out along where each end faces, and the strip can be wider in the middle than at
-- its ends. It is not drawn while its entity is hidden or the other node is not there
local Beam = objects.CreateTemplate("beam")
Beam.Is3D = true
Beam:StartStorable()
Beam:GetSet("Enabled", true)
-- the prefab node (a record's guid) of the entity it ends at, in the same prefab instance
Beam:GetSet("Target", "", {callback = "OnTargetChanged"})
-- what it is drawn with, a plain white surface without one
Beam:GetSet("Material", "", {asset = "materials", callback = "OnMaterialChanged"})
-- how wide it is, in meters, and how much wider where it bows out the most
Beam:GetSet("Width", 0.02)
Beam:GetSet("WidthBend", 0)
-- above 1 the extra width is gathered around the middle
Beam:GetSet("WidthBendSize", 1)
-- what the width is multiplied by at its start and end, and how soon it goes from one to the other
Beam:GetSet("StartWidth", 1)
Beam:GetSet("EndWidth", 1)
Beam:GetSet("WidthPower", 1)
-- how far it bows out along where its ends face, in meters, and how many half waves it does that in
Beam:GetSet("Bend", 0.2)
Beam:GetSet("Frequency", 1)
-- how many pieces it is drawn in
Beam:GetSet("Resolution", 16, {callback = "OnResolutionChanged"})
-- how many pieces one repeat of the texture covers, where the texture starts, and how fast it moves, in
-- repeats a second
Beam:GetSet("TextureStretch", 1)
Beam:GetSet("TextureScroll", 0)
Beam:GetSet("ScrollRate", 0)
Beam:GetSet("StartColor", Color(1, 1, 1, 1))
Beam:GetSet("EndColor", Color(1, 1, 1, 1))
Beam:EndStorable()
local MAX_RESOLUTION = 256
local left = ffi.new("double[?]", 3 * (MAX_RESOLUTION + 1))
local right = ffi.new("double[?]", 3 * (MAX_RESOLUTION + 1))
local middle = ffi.new("double[?]", 3 * (MAX_RESOLUTION + 1))

function Beam:Initialize()
	self.scrolled = 0
	self:AddGlobalEvent("LateUpdate")
end

function Beam:OnTargetChanged()
	self.target = nil
end

function Beam:OnMaterialChanged()
	self:RemoveRibbon()
end

function Beam:OnResolutionChanged()
	self:RemoveRibbon()
end

function Beam:RemoveRibbon()
	if self.ribbon then
		self.ribbon:Remove()
		self.ribbon = nil
	end
end

function Beam:OnRemove()
	self:RemoveRibbon()
end

-- the entity it ends at
function Beam:GetTargetEntity()
	if not (self.target and self.target:IsValid()) then
		local instance = self.Owner.prefab_owner or self.Owner.prefab
		self.target = instance and self.Target ~= "" and instance:GetNode(self.Target) or nil
	end

	return self.target
end

function Beam:GetPieces()
	return math.clamp(math.floor(self.Resolution), 1, MAX_RESOLUTION)
end

-- what draws it: a copy of the material that is seen from both sides, as the strip turns with the camera
function Beam:GetRibbon()
	if self.ribbon then return self.ribbon end

	local Material = import("goluwa/render3d/material/material.lua")
	local material

	if self.Material ~= "" then
		local ok, found = pcall(assets.GetMaterial, self.Material)
		found = ok and found and (found.value or found)
		material = found and found.Copy and found:Copy()
	end

	material = material or Material.New{Roughness = 0.8, Metallic = 0}
	material:SetDoubleSided(true)
	-- the strip's own colours, from StartColor to EndColor, tint it
	material:SetVertexTint(true)
	self.ribbon = import("goluwa/render3d/vfx/beam.lua").New{
		Points = self:GetPieces() + 1,
		Ribbon = true,
		Material = material,
	}
	return self.ribbon
end

-- where the strip's middle is at each of its points, and how wide it is there: (count, widths)
function Beam:GetPoints(out, widths)
	local target = self:GetTargetEntity()

	if not target then return nil end

	local a = self.Owner.transform:GetWorldMatrix()
	local b = target.transform:GetWorldMatrix()
	local ax, ay, az = a.m30, a.m31, a.m32
	local bx, by, bz = b.m30, b.m31, b.m32
	-- where each end faces
	local adx, ady, adz = -a.m20, -a.m21, -a.m22
	local bdx, bdy, bdz = -b.m20, -b.m21, -b.m22
	local length = math.sqrt(adx * adx + ady * ady + adz * adz)

	if length > 1e-9 then
		adx, ady, adz = adx / length, ady / length, adz / length
	end

	length = math.sqrt(bdx * bdx + bdy * bdy + bdz * bdz)

	if length > 1e-9 then
		bdx, bdy, bdz = bdx / length, bdy / length, bdz / length
	end

	local pieces = self:GetPieces()
	local bend, frequency = self.Bend, self.Frequency
	local width, width_bend, width_size = self.Width, self.WidthBend, self.WidthBendSize
	local width_start, width_end, width_power = self.StartWidth, self.EndWidth, self.WidthPower

	for i = 0, pieces do
		local t = i / pieces
		local wave = math.sin(t * math.pi * frequency)
		local bow = wave * bend
		local o = i * 3
		out[o] = ax + (bx - ax) * t + (adx + (bdx - adx) * t) * bow
		out[o + 1] = ay + (by - ay) * t + (ady + (bdy - ady) * t) * bow
		out[o + 2] = az + (bz - az) * t + (adz + (bdz - adz) * t) * bow
		widths[i] = (
				width + math.abs(wave) ^ width_size * width_bend
			) * (
				width_start + (
					width_end - width_start
				) * t ^ width_power
			)
	end

	return pieces + 1
end

local widths = ffi.new("double[?]", MAX_RESOLUTION + 1)

function Beam:OnLateUpdate()
	if not RENDER_3D then return end

	local count = self.Enabled and
		not self.Owner.visibility_hidden and
		self:GetPoints(middle, widths)

	if not count then
		if self.ribbon then self.ribbon:SetVisible(false) end

		return
	end

	local ribbon = self:GetRibbon()
	local camera = import("goluwa/render3d/render3d.lua").GetCamera():GetPosition()
	local cx, cy, cz = camera.x, camera.y, camera.z

	for i = 0, count - 1 do
		local o = i * 3
		local before = (i > 0 and i - 1 or i) * 3
		local after = (i < count - 1 and i + 1 or i) * 3
		local tx, ty, tz = middle[after] - middle[before],
		middle[after + 1] - middle[before + 1],
		middle[after + 2] - middle[before + 2]
		local vx, vy, vz = cx - middle[o], cy - middle[o + 1], cz - middle[o + 2]
		local sx, sy, sz = ty * vz - tz * vy, tz * vx - tx * vz, tx * vy - ty * vx
		local length = math.sqrt(sx * sx + sy * sy + sz * sz)

		if length < 1e-9 then sx, sy, sz, length = 1, 0, 0, 1 end

		local half = widths[i] * 0.5 / length
		left[o], left[o + 1], left[o + 2] = middle[o] - sx * half, middle[o + 1] - sy * half, middle[o + 2] - sz * half
		right[o], right[o + 1], right[o + 2] = middle[o] + sx * half, middle[o + 1] + sy * half, middle[o + 2] + sz * half
	end

	self.scrolled = self.scrolled + system.GetFrameTime() * self.ScrollRate
	local from, to = self.StartColor, self.EndColor
	ribbon:SetTint(from.r, from.g, from.b, from.a)
	ribbon:SetTintEnd(to.r, to.g, to.b, to.a)
	ribbon:SetVisible(true)
	ribbon:SetStripFlat(
		left,
		right,
		self.TextureScroll - self.scrolled,
		(count - 1) / math.max(self.TextureStretch, 1e-6)
	)
end

return Beam:Register()
