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
local lances = import("goluwa/render3d/vfx/lances.lua")
local sigils = import("goluwa/render3d/vfx/sigils.lua")
local magic_stream = import("lua/jrpg/magic_stream.lua")
local physics = import("goluwa/physics.lua")
local bolts = import("goluwa/render3d/vfx/bolts.lua")
local event = import("goluwa/event.lua")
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
	local Beam = {}
	Beam.__index = Beam
	-- metres a second that its end leaves the staff at once it is let go
	local TAIL = 55
	-- emitters take one burst a frame, so every kind has a few to be in more places
	local PLACES = 3
	local MAX_RATE = 260
	-- metres a second its particles are taken along
	local CARRY = 9
	-- it does nothing where it should end while it is still swinging over there
	local NEAR = 0.6
	local RISE, FALL = 8, 5
	-- the circles it goes through as it leaves the staff: how far along, how large, how fast they open
	local CIRCLES = {{0.22, 0.3, 5}, {0.5, 0.17, 3.5}}
	local IMPACT_EVERY = 0.22
	local IMPACT_STRENGTH = 0.5
	local ORB = 0.13
	local LUMEN = 22
	local BOLT_EVERY = 0.035
	local LINGER = 3
	-- what let go of its staff and fades
	local fading = {}

	local function create_light(color)
		local light = Entity.New{
			Name = "magic_beam_light",
			transform = {},
			light_point = {
				Range = 8,
				OcclusionMap = false,
				Lumen = 0,
				Color = Color(color.r, color.g, color.b, 1),
			},
		}
		light:SetTransient(true)
		return light
	end

	local function is_level(entity)
		return not entity.ragdoll_part and not entity.character_movement
	end

	local function scale_size(size, scale)
		if type(size) == "number" then return size * scale end

		return {size[1] * scale, size[2] * scale}
	end

	-- what a staff pours out: a shaft through two small circles in the air, and what it does where it ends
	function magic_visuals.NewBeam(types)
		local definition = damage_types.Get(types[1])
		local color = damage_types.MixColor(types)
		local self = setmetatable(
			{
				types = types,
				definition = definition,
				color = color,
				time = 0,
				level = 0,
				reach = 0,
				impact = 0,
				bolt = 0,
				turn = 1,
				circles = {},
			},
			Beam
		)
		local config = table.shallow_copy(definition.Beam)
		local last = definition.EndColor or color
		config.Color = {color.r, color.g, color.b}
		config.EndColor = {last.r, last.g, last.b}
		self.lances = {{lance = lances.Acquire(config)}}

		for _, wind in ipairs(config.Winds or {}) do
			local thin = table.shallow_copy(config)
			thin.Core = config.Core * wind.Core
			thin.Brightness = (config.Brightness or 1) * 0.6
			thin.Strands = 0
			thin.Sheath = config.Sheath * 0.5
			self.lances[#self.lances + 1] = {
				lance = lances.Acquire(thin),
				wind = {
					Radius = wind.Radius,
					Turns = wind.Turns,
					phase = (wind.Phase or 0) * math.pi * 2,
				},
			}
		end

		self.stream = magic_stream.New(definition.Flight, {
			Stiff = config.Stiff,
			Damping = config.Damping,
			Drift = config.Drift,
			Wild = config.Wild,
			Restless = config.Restless,
		}, function(from, to)
			local way = to - from
			local length = way:GetLength()

			if length < 0.01 then return 1 end

			local hit = physics.RayCast(from, way / length, length, nil, is_level)
			return hit and hit.distance / length or 1
		end)
		self.emitters = {}

		for i, entry in ipairs(config.Emitters or {}) do
			local places = {}

			for j = 1, PLACES do
				local properties = emitters.Get(entry[1])
				properties.Rate = 0
				properties.RatePerMeter = 0
				properties.InheritVelocity = 0.35

				if entry.Size then properties.Size = scale_size(properties.Size, entry.Size) end

				places[j] = vfx.CreateEmitter("magic_beam_" .. entry[1], properties)
			end

			self.emitters[i] = {places = places, rate = entry[2], carry = 0}
		end

		for i = 1, #CIRCLES do
			local figure = definition.Sigil
			self.circles[i] = sigils.Acquire{
				color = config.Color,
				folds = figure[1],
				step = figure[2],
				twist = figure[3],
				floating = true,
			}
		end

		self.lights = {create_light(color), create_light(color)}
		return self
	end

	-- out is the way it leaves the staff by, reach how much of its way it went so far (0 to 1), normal that of what it meets
	function Beam:Update(dt, from, out, to, reach, normal)
		self.time = self.time + dt
		self.level = math.min(self.level + dt * RISE, 1)
		self.reach = reach
		self.tail = 0
		self.from, self.out, self.to = from:Copy(), out:Copy(), to:Copy()

		if not self.sound then self.sound = flight_sounds.New(self.types, from) end

		self.sound:Update(dt, from)
		self.stream:Update(dt, from, out, to)
		self:Draw()
		self:EmitAlong(dt)
		self:StrikeAlong(dt)
		local tip = self.stream:GetPosition(1)
		local there = normal and reach >= 1 and (tip - to):GetLength() < NEAR
		self.lights[2].light_point:SetLumen(there and LUMEN * self.definition.Light or 0)

		if not there then
			self:HideOrb()
			return
		end

		self:UpdateOrb(dt, tip + normal * 0.05)
		self.impact = self.impact - dt

		-- it went over to something else
		if self.met and (self.met - to):GetLength() > NEAR then self.impact = 0 end

		self.met = to:Copy()

		if self.impact <= 0 then
			self.impact = IMPACT_EVERY
			self.turn = self.turn % #self.types + 1
			local way = self.stream:GetDirection(1)
			local back = (normal * 0.7 + (way - normal * (2 * way:GetDot(normal))) * 0.5):GetNormalized()
			effects.ShowImpact(to, normal, self.types[self.turn], IMPACT_STRENGTH, nil, back)
		end
	end

	function Beam:GetRandomPlace()
		return self.tail + (self.reach - self.tail) * math.random()
	end

	function Beam:EmitAlong(dt)
		local stream = self.stream
		local long = stream.distance * (self.reach - self.tail)

		for _, emitter in ipairs(self.emitters) do
			emitter.carry = emitter.carry + math.min(emitter.rate * long, MAX_RATE) * dt

			for _, place in ipairs(emitter.places) do
				local count = math.min(math.ceil(emitter.carry / PLACES), math.floor(emitter.carry))

				if count > 0 then
					emitter.carry = emitter.carry - count
					local u = self:GetRandomPlace()
					local way = stream:GetDirection(u)
					place.particle_emitter_gpu:BurstAt(count, stream:GetPosition(u), way, way * CARRY)
				end
			end
		end
	end

	-- arcs that jump from one place on it to another
	function Beam:StrikeAlong(dt)
		if not self.definition.Beam.Bolts then return end

		self.bolt = self.bolt - dt

		if self.bolt > 0 then return end

		self.bolt = BOLT_EVERY
		local stream = self.stream
		local part = math.randomf(0.15, 0.4) * self.reach
		local at = math.random() * (self.reach - part)
		local from, to = stream:GetPosition(at), stream:GetPosition(at + part)
		bolts.Strike(
			from,
			to,
			{
				Bow = stream:GetPosition(at + part * 0.5) - (from + to) * 0.5,
				Branches = {1, 4},
				Brightness = {0.5, 1},
				Reach = 0.3,
				Rough = 0.07,
				Strokes = {1, 2},
				Width = {0.002, 0.005},
			}
		)
	end

	function Beam:Draw()
		local level, stream = self.level, self.stream
		local last = lances.POINTS - 1

		for _, entry in ipairs(self.lances) do
			local lance = entry.lance

			if lance then
				lance.alpha = math.min(self.time * RISE, 1)

				for i = 0, last do
					local x, y, z = stream:Get(self.tail + (self.reach - self.tail) * i / last, entry.wind)
					lance:SetPoint(i, x, y, z, self.tail * stream.distance)
				end
			end
		end

		for i, circle in ipairs(CIRCLES) do
			local sigil = self.circles[i]

			if sigil then
				local u = math.min(circle[1] / stream.distance, 1)
				local open = 1 - (1 - math.min(self.time * circle[3], 1)) ^ 3
				sigil.position = stream:GetPosition(u)
				sigil.normal = stream:GetDirection(u)
				sigil.radius = circle[2] * (0.4 + 0.6 * open) * (1.35 - 0.35 * level)
				sigil.reveal = open
				sigil.charge = open
				sigil.flare = 0.25
				sigil.alpha = level * 0.55
			end
		end

		self.lights[1].transform:SetPosition(stream:GetPosition(0.1))
		self.lights[1].light_point:SetLumen(LUMEN * 0.6 * self.definition.Light * level)
		self.lights[2].transform:SetPosition(stream:GetPosition(0.96))
	end

	function Beam:UpdateOrb(dt, position)
		if not self.orb then
			self.orb = clips.Play(
				"jrpg_" .. get_clips(self.definition).Projectile,
				{
					position = position:Copy(),
					ahead = position:Copy(),
					color = self.definition.Color,
					scale = ORB / ORB_SIZE,
					size = 0,
					fade = 1,
				},
				true
			)
		end

		local p = self.orb.params
		p.position:Set(position.x, position.y, position.z)
		p.ahead:Set(position.x, position.y, position.z)
		p.size = ORB * self.level * math.randomf(0.85, 1.15)
		self.orb:Update(0, dt)
	end

	function Beam:HideOrb()
		if not self.orb then return end

		self.orb:Remove()
		self.orb = nil
	end

	function Beam:Remove()
		self:HideOrb()

		if self.sound then self.sound:Stop() end

		fading[#fading + 1] = self
	end

	event.AddListener("Update", "jrpg_fading_beams", function(dt)
		for i = #fading, 1, -1 do
			local self = fading[i]
			self.level = math.max(self.level - dt * FALL, 0)

			-- the rest of it flies on to where it went
			if self.from then
				self.stream:Update(dt, self.from, self.out, self.to)
				self.tail = self.tail + dt * TAIL / self.stream.distance
			end

			if self.from and self.tail < self.reach then
				self.lights[2].light_point:SetLumen(0)
				self:Draw()
				self:EmitAlong(dt)
			else
				table.remove(fading, i)

				for _, entry in ipairs(self.lances) do
					if entry.lance then entry.lance:Release() end
				end

				for _, emitter in ipairs(self.emitters) do
					for _, place in ipairs(emitter.places) do
						vfx.StopEmitter(place, LINGER)
					end
				end

				for _, sigil in pairs(self.circles) do
					sigil:Release()
				end

				for _, light in ipairs(self.lights) do
					light:Remove()
				end
			end
		end
	end)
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

	-- something still pours out of it
	function Held:Burn()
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
