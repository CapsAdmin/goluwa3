local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local sounds = import("lua/sounds.lua")
local fishing = import("lua/fishing.lua")
-- something precious: glow sprites along it, sparkles rising off it and a wind chime every so often.
-- The glow pulses in size with GlowPulse and in strength with GlowFlicker, both from the original's sine waves
local META = objects.CreateTemplate("fishing_glint")
META:StartStorable()
-- where the glows sit, in the item's frame
META:GetSet("GlowOffsets", {Vec3()}, {type = "table"})
META:GetSet("GlowRadius", fishing.Units(12.5))
META:GetSet("GlowPulse", fishing.Units(2.5))
META:GetSet("GlowPulseRate", 6)
META:IsSet("GlowFlicker", true)
META:GetSet("GlowColor", Color(1, 1, 1, 1))
META:GetSet("GlowStrength", 12)
-- seconds between sparkles, none at 0
META:GetSet("SparkleInterval", 0)
META:GetSet("SparkleColor", Color(1, 1, 1, 1))
META:GetSet("SparkleSize", fishing.Units(6))
META:GetSet("SparkleCount", 1)
META:GetSet("SparkleSpread", fishing.Units(5))
-- seconds between chimes, none at 0
META:GetSet("ChimeInterval", 0)
META:EndStorable()
local sprites, vfx

local function visual_enabled()
	return RENDER_3D and import("goluwa/render/render.lua").IsInitialized()
end

local function get_burst(color, size)
	local key = string.format("fishing_glint_%.2f_%.2f_%.2f_%.3f", color.r, color.g, color.b, size)

	if not vfx.HasBurst(key) then
		vfx.DefineBurst(
			key,
			{
				Spread = 70,
				Speed = {fishing.Units(10), fishing.Units(25)},
				Lifetime = {3, 4},
				Size = {Keys = {{0, size / 6}, {1, size}}},
				Drag = 0.3,
				GravityScale = 0.04,
				Sparkle = 1,
				Lit = false,
				Collision = "none",
				MaxParticles = 256,
				Emissive = 5e4,
				Color = {
					Keys = {
						{0, Color(color.r, color.g, color.b, 1)},
						{1, Color(color.r, color.g, color.b, 0)},
					},
				},
			}
		)
	end

	return key
end

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.next_chime = system.GetElapsedTime() + math.random() * self.ChimeInterval
	self.next_sparkle = 0
	self:AddGlobalEvent("Update")
end

function META:OnUpdate()
	local now = system.GetElapsedTime()

	if network.HasAuthority() and self.ChimeInterval > 0 and now >= self.next_chime then
		self.next_chime = now + self.ChimeInterval
		sounds.Emit(
			self.Owner,
			"ambient/levels/canals/windchime4.wav",
			75,
			math.random(100, 255) / 100
		)
	end

	if not visual_enabled() then return end

	sprites = sprites or import("goluwa/render3d/vfx/sprites.lua")
	vfx = vfx or import("goluwa/render3d/vfx/vfx.lua")
	local transform = self.Owner.transform
	local matrix = transform:GetWorldMatrix()
	local scale = transform:GetScale().x
	local radius = (self.GlowRadius + math.sin(now * self.GlowPulseRate) * self.GlowPulse) * scale
	local alpha = self.GlowFlicker and math.clamp(100 + math.sin(now) * 100, 50, 255) / 255 or 1
	local color = self.GlowColor
	local strength = self.GlowStrength * alpha
	local batch = sprites.GetBatch(vfx.GetTexture("flare"))

	for _, offset in ipairs(self.GlowOffsets) do
		local x, y, z = matrix:TransformVector(offset):Unpack()
		batch:Add(x, y, z, radius, color.r * strength, color.g * strength, color.b * strength, 1)
	end

	if self.SparkleInterval > 0 and now >= self.next_sparkle then
		self.next_sparkle = now + self.SparkleInterval
		local position = transform:GetWorldPosition()
		local spread = self.SparkleSpread * scale

		for _ = 1, self.SparkleCount do
			vfx.Burst(
				get_burst(self.SparkleColor, self.SparkleSize * scale),
				position + Vec3(math.randomf(-1, 1), math.randomf(-1, 1), math.randomf(-1, 1)) * spread,
				Vec3(0, 1, 0),
				1
			)
		end
	end
end

return META:Register()
