local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local emitters = import("lua/emitters.lua")
local actors = import("lua/actors.lua")
local effects = import("lua/jrpg/effects.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
local blade_effects = import("lua/jrpg/blade_effects.lua")
local blade_sounds = import("lua/jrpg/blade_sounds.lua")
local sounds = import("lua/sounds.lua")
local flight_sounds = import("lua/jrpg/flight_sounds.lua")
-- what a spell looks and sounds like in the head of a staff, when it is thrown and in the air. It is the clips the element has for
-- blades: Trail is drawn behind whatever moves, Pierce leaves the staff with it, Blade burns around the head
local magic_visuals = {}
-- what has no clips of its own
local PLAIN = {
	Pierce = "magic_release",
	Projectile = "projectile",
	Trail = "magic_trail",
}
-- the size that the emitters of the orbs are made for
local ORB_SIZE = 0.16
local UP = Vec3(0, 1, 0)

local function get_clips(definition)
	return definition.Clips or PLAIN
end

-- it starts out where it is: what is thrown out along the way would come from the last place otherwise
local function play_trail(definition, power, position)
	return clips.Play(
		"jrpg_" .. get_clips(definition).Trail,
		{
			color = definition.Color,
			color_end = definition.EndColor or definition.Color,
			power = power,
			base = position:Copy(),
			tip = position:Copy(),
			center = position:Copy(),
			position = position:Copy(),
		},
		true
	)
end

do
	local Projectile = {}
	Projectile.__index = Projectile
	local APPEAR = 16
	local LUMEN = 14
	-- half of how wide the ribbon behind it is, and how fast it turns around its way
	local WIDTH = 0.11
	local TWIST = 7
	-- what the ribbon is bent around between two frames: far enough to be straight
	local FAR = Vec3(0, -40, 0)
	local LINGER = 1.5
	local DEBRIS_LINGER = 4

	function magic_visuals.NewProjectile(types)
		local self = setmetatable(
			{
				time = 0,
				types = types,
				definition = damage_types.Get(types[1]),
				emitters = {},
				debris = {},
				twist = math.random() * math.pi * 2,
				across = Vec3(1, 0, 0),
			},
			Projectile
		)
		local color = damage_types.MixColor(types)
		self.light = Entity.New{
			Name = "magic_projectile_light",
			transform = {},
			light_point = {
				Range = 10,
				OcclusionMap = false,
				Lumen = 0,
				Color = Color(color.r, color.g, color.b, 1),
			},
		}
		self.light:SetTransient(true)

		for _, type_name in ipairs(types) do
			local definition = damage_types.Get(type_name)

			if definition.ProjectileEmitter then
				self.emitters[#self.emitters + 1] = vfx.CreateEmitter("magic_projectile_" .. type_name, emitters.Get(definition.ProjectileEmitter))
			end

			if definition.Debris and definition.Debris.Trail then
				self.debris[#self.debris + 1] = effects.CreateDebrisEmitter(type_name, definition.Debris.Trail)
			end
		end

		return self
	end

	function Projectile:Start(position)
		local definition = self.definition
		self.last = position:Copy()
		self.shown = position:Copy()
		self.center = position + FAR
		self.trail = play_trail(definition, 1, position)
		self.sound = flight_sounds.New(self.types, position)
		self.orb = clips.Play(
			"jrpg_" .. get_clips(definition).Projectile,
			{
				position = position:Copy(),
				ahead = position:Copy(),
				color = definition.Color,
				scale = 1,
				size = 0,
				fade = 1,
			},
			true
		)
	end

	function Projectile:Update(dt, position)
		if not self.trail then self:Start(position) end

		self.time = self.time + dt
		local last, across = self.last, self.across
		local dx, dy, dz = position.x - last.x, position.y - last.y, position.z - last.z

		if dx * dx + dy * dy + dz * dz > 1e-4 then
			local forward = Vec3(dx, dy, dz):GetNormalized()
			local eye = render3d.GetCamera():GetPosition()
			-- as wide as it gets for who looks at it, half of the time
			local side = forward:GetCross(eye - position):GetNormalized()
			local up = side:GetCross(forward)
			local angle = math.sin(self.time * TWIST + self.twist)
			local c, s = math.cos(angle), math.sin(angle)
			across:Set(side.x * c + up.x * s, side.y * c + up.y * s, side.z * c + up.z * s)
			last:Set(position.x, position.y, position.z)
		end

		local appear = math.min(self.time * APPEAR, 1)
		local wide = WIDTH * self.definition.Glow * appear
		local p = self.trail.params
		p.base:Set(position.x - across.x * wide, position.y - across.y * wide, position.z - across.z * wide)
		p.tip:Set(position.x + across.x * wide, position.y + across.y * wide, position.z + across.z * wide)
		p.center:Set(self.center.x, self.center.y, self.center.z)
		p.position:Set(position.x, position.y, position.z)
		self.trail:Update(0, dt)
		local orb = self.orb.params
		-- the ribbon and the particles are drawn where they were a frame ago
		orb.ahead:Set(position.x, position.y, position.z)
		orb.position:Set(self.shown.x, self.shown.y, self.shown.z)
		self.shown:Set(position.x, position.y, position.z)
		orb.size = ORB_SIZE * appear
		self.orb:Update(0, dt)

		for _, emitter in ipairs(self.emitters) do
			emitter.transform:SetPosition(position:Copy())
		end

		for _, emitter in ipairs(self.debris) do
			emitter.transform:SetPosition(position:Copy())
		end

		self.sound:Update(dt, position)
		self.light.transform:SetPosition(position:Copy())
		self.light.light_point:SetLumen(LUMEN * self.definition.Light * appear)
	end

	function Projectile:Remove(position)
		if self.trail then
			if position then self:Update(0, position) end

			self.trail:Remove()
			self.orb:Remove()
			self.sound:Stop()
		end

		self.light:Remove()

		for _, emitter in ipairs(self.emitters) do
			emitter.particle_emitter_gpu:SetPlaying(false)
			vfx.RemoveDelayed(emitter, LINGER)
		end

		for _, emitter in ipairs(self.debris) do
			emitter.particle_emitter_cpu:SetPlaying(false)
			vfx.RemoveDelayed(emitter, DEBRIS_LINGER)
		end
	end
end

do
	local Mark = {}
	Mark.__index = Mark
	-- the part of its clip after which it lands
	local LANDS = 0.6

	-- where a spell is about to land. What gathers there sounds like the orb of its element. grow is how much larger it gets
	-- as it burns out
	function magic_visuals.NewMark(types, position, normal, radius, time, grow)
		local definition = damage_types.Get(types[1])
		local color = damage_types.MixColor(types)
		local self = setmetatable({position = position, left = time}, Mark)
		self.sound = flight_sounds.New(types, position)
		self.clip = clips.Play(
			"jrpg_strike_mark",
			{
				position = position,
				normal = normal,
				radius = radius,
				grow = grow or 0,
				duration = time / LANDS,
				color = color,
				light = definition.Light,
				sigil = definition.Sigil,
			}
		)
		vfx.Flash(position + normal * 0.5, color, 12 * definition.Light, time)
		return self
	end

	function Mark:Update(dt)
		self.left = self.left - dt
		self.sound:Update(dt, self.position)
	end

	function Mark:Move(position, normal)
		self.position = position
		self.clip.params.position = position
		self.clip.params.normal = normal
	end

	-- it burns out by itself after it landed
	function Mark:Remove()
		self.sound:Stop()

		if self.left > 0.1 then self.clip:Stop() end
	end
end

do
	local Held = {}
	Held.__index = Held
	local SIZE = 0.055
	-- the length of the blade that the head stands for
	local SPAN = 0.06
	local HEAT_IDLE = 0.3
	local HEAT_CAST = 1
	local HEAT_FALL = 3
	local WIELD_TIME = 0.42
	local WIELD_RADIUS = 0.75

	function magic_visuals.NewHeld(element)
		return setmetatable({definition = damage_types.Get(element), sweeps = {}, heat = 0, grow = 0}, Held)
	end

	-- a ribbon of the element that winds in on the head from a radius around another place
	function Held:Sweep(from, hand, radius, turns, time, width, angle, power)
		self.sweeps[#self.sweeps + 1] = {
			trail = play_trail(
				self.definition,
				power,
				Vec3(from.x + math.cos(angle) * radius, from.y, from.z + math.sin(angle) * radius)
			),
			from = from,
			radius = radius,
			turns = turns,
			time = 0,
			duration = time,
			width = width,
			angle = angle,
		}
	end

	function Held:UpdateSweeps(dt, hand)
		local sweeps = self.sweeps

		for i = #sweeps, 1, -1 do
			local sweep = sweeps[i]
			sweep.time = sweep.time + dt
			local t = math.min(sweep.time / sweep.duration, 1)
			local along = t * t * (3 - 2 * t)
			local radius = sweep.radius * (1 - along) ^ 0.8 + 0.03
			local inner = math.max(radius - sweep.width * (1 - along * 0.7), 0)
			local angle = sweep.angle + along * sweep.turns * math.pi * 2
			local c, s = math.cos(angle), math.sin(angle)
			local from = sweep.from
			local x = from.x + (hand.x - from.x) * along
			local y = from.y + (hand.y - from.y) * along
			local z = from.z + (hand.z - from.z) * along
			local p = sweep.trail.params
			p.base:Set(x + c * inner, y, z + s * inner)
			p.tip:Set(x + c * radius, y + sweep.width * 0.4, z + s * radius)
			p.center:Set(x, y, z)
			p.position:Set(p.tip.x, p.tip.y, p.tip.z)
			sweep.trail:Update(0, dt)

			if t == 1 then
				sweep.trail:Remove()
				table.remove(sweeps, i)
			end
		end
	end

	function Held:Wield(caster, hand)
		local feet = caster.transform:GetPosition() + UP * 0.1
		local angle = math.random() * math.pi * 2

		for i = 1, 2 do
			self:Sweep(feet, hand, WIELD_RADIUS, 1.2, WIELD_TIME, 0.2, angle + i * math.pi, 0.9)
		end

		self.grow = -WIELD_TIME * 0.7
	end

	function Held:WindUp(hand, time)
		self:Sweep(hand:Copy(), hand, 0.32, 0.9, time, 0.1, math.random() * math.pi * 2, 0.45)
		self.heat = HEAT_CAST
	end

	function Held:Release(caster, hand, forward)
		local definition = self.definition
		local p = blade_effects.GetParams(
			{
				Color = definition.Color,
				EndColor = definition.EndColor or definition.Color,
				Size = 0.22,
				Volume = 0.5,
				Pitch = 1.2,
			},
			forward,
			hand,
			actors.GetCenter(caster),
			caster.transform:GetPosition()
		)
		p.forward = forward
		p.direction = forward
		p.burst = forward
		p.strength = p.size
		p.wide = 20
		clips.Play("jrpg_" .. get_clips(definition).Pierce, p)
		vfx.Flash(hand, definition.Color, 25 * definition.Light, 0.15)
		blade_sounds.Play("cast", hand, 0.8)
		-- it left with the projectile and grows again
		self.grow = -0.08
	end

	function Held:Update(dt, position, shown)
		self:UpdateSweeps(dt, position)
		self.heat = math.max(self.heat - dt * HEAT_FALL, HEAT_IDLE)
		self.grow = math.min(self.grow + dt * 4, 1)

		if not shown or self.grow <= 0 then
			if self.orb then self:Hide() end

			return
		end

		local definition = self.definition
		local list = get_clips(definition)

		if not self.orb then
			self.orb = clips.Play(
				"jrpg_" .. list.Projectile,
				{
					position = position:Copy(),
					ahead = position:Copy(),
					color = definition.Color,
					scale = SIZE / ORB_SIZE,
					size = 0,
					fade = 1,
				},
				true
			)

			if list.Blade then
				self.burn = clips.Play(
					"jrpg_" .. list.Blade,
					{
						base = position - UP * (SPAN / 2),
						tip = position + UP * (SPAN / 2),
						center = position:Copy(),
						position = position:Copy(),
						color = definition.Color,
						heat = 0,
						wind = 0,
					},
					true
				)
			end
		end

		local p = self.orb.params
		p.position:Set(position.x, position.y, position.z)
		p.ahead:Set(position.x, position.y, position.z)
		p.size = SIZE * self.grow
		self.orb:Update(0, dt)

		if self.burn then
			p = self.burn.params
			p.base:Set(position.x, position.y - SPAN / 2, position.z)
			p.tip:Set(position.x, position.y + SPAN / 2, position.z)
			p.center:Set(position.x, position.y, position.z)
			p.position:Set(position.x, position.y, position.z)
			p.heat = self.heat * self.grow
			self.burn:Update(0, dt)
		end
	end

	function Held:Hide()
		self.orb:Remove()
		self.orb = nil

		if self.burn then
			self.burn:Remove()
			self.burn = nil
		end
	end

	function Held:Remove()
		if self.orb then self:Hide() end

		for _, sweep in ipairs(self.sweeps) do
			sweep.trail:Remove()
		end
	end
end

return magic_visuals
