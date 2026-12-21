local objects = import("goluwa/objects/objects.lua")
local Entity = import("goluwa/entities/entity.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Ang3 = import("goluwa/structs/ang3.lua")
local Color = import("goluwa/structs/color.lua")
local Quat = import("goluwa/structs/quat.lua")
local Beam = import("goluwa/render3d/vfx/beam.lua")
local sounds = import("lua/sounds.lua")
local META = objects.CreateTemplate("fairy")
-- how a fairy of the gmod jrpg addon looks: a coloured glow, sparkles trailing it and four wings. What it does is the
-- npc's (a kinematic flier, see jrpg/fairy.lua); this is the body it is drawn with
META:StartStorable()
META:GetSet("Hue", -1)
META:GetSet("Size", 0)
META:EndStorable()
local UNIT = import("goluwa/static_world/units.lua").meters
local WING_MODEL = "models/python1320/wing.mdl"
local WING_MATERIAL = "materials/alan/wing.vmt"
-- radians a second; the original's 6.3 looks sluggish next to a real wing beat
local WING_SPEED = 45
local FLAP_DEGREES = 30
-- the glow covers only the orb the face is on: radii in meters at size 1
local HALO_RADIUS = 0.1
local CORE_RADIUS = 0.045
local TRAIL_POINTS = 14
local TRAIL_INTERVAL = 0.025
local TRAIL_RADIUS = 0.006
local HURT_TIME = 1.5
local sprites, vfx

local function visual_enabled()
	return RENDER_3D and import("goluwa/render/render.lua").IsInitialized()
end

local function hsv(hue, saturation, value)
	local h = (hue % 360) / 60
	local i = math.floor(h)
	local f = h - i
	local p, q, t = value * (1 - saturation),
	value * (1 - saturation * f),
	value * (1 - saturation * (1 - f))
	local r, g, b

	if i == 0 then
		r, g, b = value, t, p
	elseif i == 1 then
		r, g, b = q, value, p
	elseif i == 2 then
		r, g, b = p, value, t
	elseif i == 3 then
		r, g, b = p, q, value
	elseif i == 4 then
		r, g, b = t, p, value
	else
		r, g, b = value, p, q
	end

	return Color(r, g, b, 1)
end

-- a spark that drifts off the fairy, or falls when it is hurt
local function get_burst(color, hurt)
	local key = string.format("fairy_%.2f_%.2f_%.2f_%s", color.r, color.g, color.b, tostring(hurt))

	if not vfx.HasBurst(key) then
		vfx.DefineBurst(
			key,
			{
				Spread = 180,
				Speed = hurt and {0.4, 0.6} or {0.02, 0.1},
				Lifetime = {0.5, 2},
				Size = {Keys = {{0, 0.02}, {1, 0}}},
				Drag = hurt and 2 or 4,
				GravityScale = hurt and 0.3 or -0.02,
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

	-- each fairy has its own colour and size, rolled once
	if self.Hue < 0 then self.Hue = math.random() * 360 end

	if self.Size <= 0 then self.Size = 0.5 + math.random() end

	self.color = hsv(self.Hue, 0.75, 1)
	self.pulse = 1
	self.hurt_until = 0
	self.phase = math.random() * 10
	self.next_spark = 0
	self.last_position = self.Owner.transform:GetWorldPosition():Copy()
	self.velocity = Vec3()
	-- after the npc has moved this frame, or what is drawn at its position trails the wings, which follow its transform
	self:AddGlobalEvent("LateUpdate")

	if self.Owner.light_point then self.Owner.light_point:SetColor(self.color) end
end

function META:BuildWings()
	self.wings = {}
	-- pale, the wings are glass
	local tint = {0.5 + self.color.r * 0.5, 0.5 + self.color.g * 0.5, 0.5 + self.color.b * 0.5}
	local unit = self.Size * 0.019
	-- two big wings at the sides and two smaller ones behind them, as in the original. Mean is how far up they sit,
	-- sweep how far back they are held, in degrees; the wing model extends along +x
	local specs = {
		{
			side = 1,
			scale = Vec3(0.75, 1.25, 2.5),
			offset = 0,
			mean = 15,
			amplitude = 45,
			sweep = 25,
			tilt = 20,
			z = 0,
		},
		{
			side = -1,
			scale = Vec3(0.75, 1.25, 2.5),
			offset = 0,
			mean = 15,
			amplitude = 45,
			sweep = 25,
			tilt = 20,
			z = 0,
		},
		{
			side = 1,
			scale = Vec3(0.25, 0.75, 2),
			offset = math.pi,
			mean = 30,
			amplitude = 25,
			sweep = 35,
			tilt = 0,
			z = 0.5,
		},
		{
			side = -1,
			scale = Vec3(0.25, 0.75, 2),
			offset = math.pi,
			mean = 30,
			amplitude = 25,
			sweep = 35,
			tilt = 0,
			z = 0.5,
		},
	}

	for i, spec in ipairs(specs) do
		spec.entity = Entity.New{
			Name = "fairy_wing",
			Parent = self.Owner,
			Transient = true,
			transform = {Position = Vec3(0, 0, spec.z * unit), Scale = spec.scale * (self.Size * 0.3)},
			visual = {
				ModelPath = WING_MODEL,
				MaterialOverridePath = WING_MATERIAL,
				Tint = tint,
				CastShadows = false,
			},
		}
		self.wings[i] = spec
	end
end

-- two eyes and a mouth: dark sprites drawn after the glow, on the side the fairy looks to, hidden from behind
function META:DrawFace(position, hurt)
	local rotation = self.Owner.transform:GetWorldRotation()
	local forward = rotation:GetForward()
	local camera = import("goluwa/render3d/render3d.lua").GetCamera():GetPosition()
	local to = (camera - position):GetNormalized()
	local fade = math.clamp(forward:Dot(to), 0, 1)

	if fade <= 0 then return end

	self.face_batch = self.face_batch or
		sprites.GetBatch(
			nil,
			{
				Additive = false,
				Translucent = true,
				Unlit = true,
				DoubleSided = true,
				IgnoreZ = true,
				OcclusionRadius = 0.05,
				OcclusionSoftness = 0.03,
			},
			Color(0, 0, 0, 1)
		)
	local right, up = rotation:GetRight(), rotation:GetUp()
	local unit = self.Size * 0.019
	local open = 1.1 * unit * self.pulse ^ 1.25
	local eye = hurt and 1.5 * unit or 1 * unit
	local alpha = fade

	for i = 1, 3 do
		local side = i == 1 and 0.8 or i == 2 and -0.8 or 0
		local height = i == 3 and -0.7 or 0.7
		local p = position + right * (side * unit) + up * (height * unit) + forward * (unit * 1.1)
		self.face_batch:Add(p.x, p.y, p.z, i == 3 and open or eye, 0, 0, 0, alpha)
	end
end

-- the lens of the magic orbs (see the orb layer in goluwa/render3d/animation/clips.lua): a refracting sprite whose
-- normal map bends what is behind it, which gives the glow a body
local LENS = {
	Additive = false,
	Translucent = true,
	Roughness = 0.02,
	Metallic = 0,
	Refraction = 1,
	IndexOfRefraction = 1.5,
	AbbeNumber = 4,
	RefractionThickness = 0.3,
	NormalMapMultiplier = 6,
}
local LENS_RADIUS = 0.09
local WHITE = Color(1, 1, 1, 1)

function META:DrawLens(position)
	if not self.lens then
		LENS.NormalTexture = vfx.GetTexture("lens")
		self.lens = sprites.GetBatch(vfx.GetTexture("lens_mask"), LENS, WHITE:GetLerped(0.85, self.color))
	end

	local radius = LENS_RADIUS * self.Size * (0.9 + self.pulse * 0.1)
	self.lens:Add(position.x, position.y, position.z, radius, 1, 1, 1, 1)
end

local trail_material

-- a thin ribbon through where the core has been, white in a shared material and tinted per fairy
function META:DrawTrail(position, now, hurt)
	if not self.trail then
		trail_material = trail_material or
			Beam.CreateRibbonMaterial(Color(1, 1, 1, 1), 4, nil, {VertexTint = true})
		self.trail = Beam.New{
			Points = TRAIL_POINTS,
			Ribbon = true,
			Radius = TRAIL_RADIUS * self.Size,
			RadiusEnd = 0,
			Material = trail_material,
		}
		self.trail:SetTint(self.color.r, self.color.g, self.color.b, 1)
		self.trail_points = Beam.NewPoints(TRAIL_POINTS)
		self.history = {}

		for i = 1, TRAIL_POINTS do
			self.history[i] = position:Copy()
		end

		self.next_trail = 0
	end

	if now >= self.next_trail then
		self.next_trail = now + TRAIL_INTERVAL
		table.insert(self.history, 1, position:Copy())
		self.history[TRAIL_POINTS + 1] = nil
	end

	-- the newest point is always the core itself
	for i = 1, TRAIL_POINTS do
		local point = i == 1 and position or self.history[i]
		self.trail_points[i]:Set(point.x, point.y, point.z)
	end

	self.trail:SetRibbonPoints(self.trail_points, 0, 1)
end

function META:Pulse(amount)
	self.pulse = math.max(self.pulse, amount or math.randomf(1.3, 1.8))
end

-- the voice and hurt are the npc's events
function META:OnNPCIdle()
	self:Pulse()
end

function META:OnNPCAlert()
	self:Pulse()
end

function META:OnTakeDamage()
	self.hurt_until = system.GetElapsedTime() + HURT_TIME
	self:Pulse(1.8)

	-- the others laugh at it
	if self.Owner.npc_sounds then
		for _, other in ipairs(META.Instances or {}) do
			if other ~= self and math.random() < 1 / #META.Instances and other.Owner.npc_sounds then
				other.Owner.npc_sounds:Say("Laugh")
			end
		end
	end
end

function META:IsHurt()
	return system.GetElapsedTime() < self.hurt_until
end

function META:OnLateUpdate(dt)
	if not visual_enabled() then return end

	sprites = sprites or import("goluwa/render3d/vfx/sprites.lua")
	vfx = vfx or import("goluwa/render3d/vfx/vfx.lua")

	if not self.wings then self:BuildWings() end

	local now = system.GetElapsedTime()
	local transform = self.Owner.transform
	local position = transform:GetWorldPosition()
	dt = math.max(dt or 0.016, 0.0001)
	self.velocity = (position - self.last_position) / dt
	self.last_position = position:Copy()
	local speed = self.velocity:GetLength()
	self.pulse = math.clamp(self.pulse + (1 - self.pulse) * math.min(dt * 5, 1), 1, 3)
	local hurt = self:IsHurt()
	local color = self.color
	local size = self.Size
	local wobble = math.sin(now * 2 + self.phase) * 0.5 * 0.1
	-- the soft disc, not the flare texture, whose spikes show as streaks
	local glow = sprites.GetBatch()
	local radius = (HALO_RADIUS * size + wobble * 0.05) * (hurt and 0.6 or 1)
	local core = CORE_RADIUS * size * (0.7 + self.pulse * 0.3)
	glow:Add(
		position.x,
		position.y,
		position.z,
		radius,
		color.r * 1.5,
		color.g * 1.5,
		color.b * 1.5,
		1
	)
	-- the core is white hot, only the halo takes the colour
	glow:Add(position.x, position.y, position.z, core, 2, 2, 2, 1)

	if self.Owner.light_point then
		self.Owner.light_point:SetLumen((hurt and 30 or 100) * size * self.pulse)
		self.Owner.light_point:SetRange(8 * size)
	end

	if now >= self.next_spark then
		self.next_spark = now + 0.05 / (0.5 + self.pulse)
		local jitter = Vec3(math.randomf(-1, 1), math.randomf(-1, 1), math.randomf(-1, 1)) * (
				0.04 * size
			)
		vfx.Burst(get_burst(color, hurt), position + jitter, Vec3(0, 1, 0), 1)
	end

	-- wings flap and stop when it is hurt
	local rate = hurt and 0 or WING_SPEED
	self.flap = (self.flap or 0) + dt * rate
	self:DrawLens(position)
	self:DrawTrail(position, now, hurt)
	self:DrawFace(position, hurt)

	for _, wing in ipairs(self.wings) do
		local up = math.rad(wing.mean + math.sin(self.flap + wing.offset) * wing.amplitude)
		-- hold the wing out at its side, sweep it back, then raise it about the way the fairy looks
		local sweep = math.rad(wing.sweep)
		local yaw = wing.side == 1 and -sweep or math.pi + sweep
		local half_yaw = yaw / 2
		local half_up = up * wing.side / 2
		-- tilted about its own length, so its leading edge is higher than its trailing edge
		local half_tilt = math.rad(wing.tilt) / 2
		local rotation = Quat(0, 0, math.sin(half_up), math.cos(half_up)) * Quat(0, math.sin(half_yaw), 0, math.cos(half_yaw)) * Quat(math.sin(half_tilt), 0, 0, math.cos(half_tilt))
		wing.entity.transform:SetRotation(rotation)
	end

	self:UpdateSounds(speed, hurt, position)
end

local AUDIO_ON = AUDIO and CLIENT

-- the flap and the float of the original: two loops whose pitch and volume follow how fast it flies
function META:UpdateSounds(speed, hurt, position)
	if not AUDIO_ON then return end

	if not self.loops then
		self.loops = {
			flap = sounds.CreateSource("alan/flap.wav"),
			float = sounds.CreateSource("alan/float.wav"),
		}

		for _, loop in pairs(self.loops) do
			loop:SetLooping(true)
		end
	end

	local fast = speed / UNIT
	local flap, float = self.loops.flap, self.loops.float

	if float then
		float:SetPosition(position)
		float:SetGain(math.min(fast / 100, 1) * 0.5)
		float:SetPitch(1 + fast / 5000)

		if not float:IsPlaying() then float:Play(math.random(), "fraction") end
	end

	if flap then
		if hurt then
			if flap:IsPlaying() then flap:Stop() end
		else
			flap:SetPosition(position)
			flap:SetGain(math.min(0.1 + fast / 100, 1) * 0.4)
			flap:SetPitch(1 + fast / 5000 + (self.pulse - 1) * 0.2)

			if not flap:IsPlaying() then flap:Play(math.random(), "fraction") end
		end
	end
end

function META:OnRemove()
	if self.trail then self.trail:Remove() end

	for _, loop in pairs(self.loops or {}) do
		loop:Stop()
	end

	for _, wing in ipairs(self.wings or {}) do
		if wing.entity:IsValid() then wing.entity:Remove() end
	end
end

return META:Register()
