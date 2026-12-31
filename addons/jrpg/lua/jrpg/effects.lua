local players = import("goluwa/network/players.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local new_event = import("goluwa/network/replicated_event.lua")
local system = import("goluwa/system.lua")
local timer = import("goluwa/timer.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
local status_effects = import("lua/jrpg/status_effects.lua")
local actors = import("lua/actors.lua")
local data_files = import("goluwa/data_files.lua")
local effects = {}
local visual = RENDER_3D and import("goluwa/render/render.lua").IsInitialized()
effects.Visual = visual

local function enabled()
	return visual
end

local fire_impact = new_event(
	"jrpg_impact",
	function(position, normal, type_name, strength, cut, direction, damage, color, pitch, back)
		effects.ShowImpact(position, normal, type_name, strength, cut, direction, damage, color, pitch, back)
	end,
	enabled
)

-- color and pitch are those of the blade when it was one, a pitch of 0 is one that makes the sounds of its hits itself
-- back is the way to who struck, given when it was a character that was hit
function effects.Impact(position, normal, type_name, strength, cut, direction, damage, color, pitch, back)
	fire_impact(
		position,
		normal,
		type_name,
		strength,
		cut or false,
		direction or normal,
		damage or false,
		color or false,
		pitch or 1,
		back or false
	)
end

effects.HitOverlay = new_event(
	"jrpg_hit_overlay",
	function(entity, type_name)
		effects.ShowHitOverlay(entity, type_name)
	end,
	enabled
)
effects.Damage = new_event(
	"jrpg_damage",
	function(entity, type_name, amount, max_health, raw_amount, position, multiplier)
		effects.ShowDamage(entity, type_name, amount, max_health, raw_amount, position, multiplier)
	end,
	enabled
)
-- types are the elements of the spell, with commas between them
effects.Strike = new_event(
	"jrpg_strike",
	function(position, normal, types, radius)
		effects.ShowStrike(position, normal, types, radius)
	end,
	enabled
)
effects.Nova = new_event(
	"jrpg_nova",
	function(position, normal, types, radius)
		effects.ShowNova(position, normal, types, radius)
	end,
	enabled
)
effects.Text = new_event(
	"jrpg_text",
	function(entity, text, color)
		effects.ShowText(entity, text, color)
	end,
	enabled
)
-- kind is block, parry or break
effects.Guard = new_event(
	"jrpg_guard",
	function(weapon, kind, normal, direction, strength)
		effects.ShowGuard(weapon, kind, normal, direction, strength)
	end,
	enabled
)
-- a blade that went through. direction is the way of the cut, strength 1 for a plain swing, move the name of the move
effects.Landed = new_event(
	"jrpg_landed",
	function(attacker, victim, direction, strength, move, amount)
		effects.ShowLanded(attacker, victim, direction, strength, move, amount)
	end,
	enabled
)
effects.LevelUp = new_event(
	"jrpg_level_up",
	function(entity, level)
		effects.ShowLevelUp(entity, level)
	end,
	enabled
)
effects.Stagger = new_event(
	"jrpg_stagger",
	function(victim, attacker, hitstop, direction)
		effects.ShowStagger(victim, attacker, hitstop, direction)
	end,
	enabled
)

if not visual then return effects end

local render3d = import("goluwa/render3d/render3d.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Beam = import("goluwa/render3d/vfx/beam.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local screen_fields = import("goluwa/render3d/post/screen_fields.lua")
local surface_overlays = import("goluwa/render3d/surfaces/overlays.lua")
effects.vfx = vfx
vfx.ClearBursts("jrpg_")
local sprites = import("goluwa/render3d/vfx/sprites.lua")
local hitmarkers = import("lua/hitmarkers.lua")
local particle_shader_library = import("lua/particle_shader_library.lua")
local emitters = import("lua/emitters.lua")
local particle_emitter = import("goluwa/render3d/vfx/particle_emitter.lua")
particle_shader_library.Init()
local screen_shake = import("lua/screen_shake.lua")
local sounds = import("lua/sounds.lua")
local StatusEffects = import("lua/components/status_effects.lua")
local Health = import("lua/components/health.lua")
local Rpg = import("lua/components/rpg.lua")
local biped = import("lua/biped.lua")
local WHITE = Color(1, 1, 1, 1)
local UP = Vec3(0, 1, 0)
local effect_exposure = import("lua/jrpg/effect_exposure.lua")
local blade_effects = import("lua/jrpg/blade_effects.lua")
import("lua/jrpg/fire_tendrils.lua")
import("lua/jrpg/ice_crystals.lua")
import("lua/jrpg/goo_strands.lua")
import("lua/jrpg/holy_light.lua")
import("lua/jrpg/lightning_arcs.lua")
import("lua/jrpg/wind_wisps.lua")
import("lua/jrpg/water_jets.lua")
import("lua/jrpg/dark_rot.lua")
import("lua/jrpg/magic_orbs.lua")
import("lua/jrpg/tech_burst.lua")

for category, amount in pairs(effect_exposure) do
	vfx.SetExposureCompensation(category, amount)
end

do
	local overlay_materials = {}

	function effects.AcquireOverlayMaterial()
		return table.remove(overlay_materials) or
			Material.New{
				Translucent = true,
				ColorMultiplier = Color(0, 0, 0, 0),
				RimColor = Color(0, 0, 0, 0),
				RimPower = 2.6,
				OcclusionRadius = 0.2,
				OcclusionSoftness = 0.1,
			}
	end

	function effects.ReleaseOverlayMaterial(material)
		overlay_materials[#overlay_materials + 1] = material
	end
end

do
	function effects.GetParticles(definition)
		local particles = table.shallow_copy(definition.ParticleBase or {})

		if definition.Particles.Emitter then
			table.merge(particles, emitters.Get(definition.Particles.Emitter))
		end

		table.merge(particles, definition.Particles)
		particles.Emitter = nil
		return particles
	end

	function effects.GetParticleProperties(definition, overrides)
		local properties = {
			MaxParticles = 512,
			Playing = false,
			Rate = 0,
			Lit = false,
			Collision = "none",
			Emissive = 2.5e5,
			SaturationJitter = 0.35,
			Color = {
				Keys = {
					{0, Color(definition.Color.r, definition.Color.g, definition.Color.b, 1)},
					{
						1,
						Color(
							(definition.EndColor or definition.Color).r,
							(definition.EndColor or definition.Color).g,
							(definition.EndColor or definition.Color).b,
							0
						),
					},
				},
			},
		}

		for key, value in pairs(effects.GetParticles(definition)) do
			properties[key] = value
		end

		for key, value in pairs(overrides or {}) do
			properties[key] = value
		end

		return properties
	end

	local DEFAULT_SHADER_PREVIEW = {Emitter = "shader_preview", Offset = {0, 1, 0}}

	function effects.PlayParticleShader(position, name, preview)
		preview = table.merge(table.copy(DEFAULT_SHADER_PREVIEW), preview or {})
		local properties = emitters.Get(preview.Emitter)
		properties.Shader = name
		properties.ShaderParams = table.merge(table.copy(particle_shader_library.GetDefaults(name)), preview.ShaderParams or {})
		local emitter = vfx.CreateEmitter("jrpg_shader_" .. name, properties)
		emitter.transform:SetPosition(position + Vec3(unpack(preview.Offset)))

		timer.Delay(preview.Duration or 3, function()
			if emitter:IsValid() then
				emitter.particle_emitter_gpu:SetPlaying(false)
				vfx.RemoveDelayed(emitter, 4)
			end
		end)

		return emitter
	end

	local SPARK_SIZE = 0.012
	local SPARK_GRAVITY = 0.3
	local CUT_DRAG = 4
	local CUT_FIZZLE = 1
	local CUT_FIZZLE_START = 0.55
	local CUT_LIFETIME_SCALE = 4
	local CUT_GRAVITY = 0.03
	local CUT_FLOW = 0.5
	local CUT_FLOW_SCALE = 1
	local debris_emitters = {}
	local debris_materials = {}

	function effects.CreateDebrisEmitter(type_name, settings)
		local definition = damage_types.Get(type_name)

		if not debris_materials[type_name] then
			local config = table.merge({Color = definition.Color}, definition.Debris.Material)

			if type(config.AlbedoTexture) == "string" then
				config.AlbedoTexture = vfx.GetTexture(config.AlbedoTexture)
			end

			debris_materials[type_name] = Material.New(config)
		end

		local entity = Entity.New{
			Name = "jrpg_debris_" .. type_name,
			transform = {},
			particle_emitter_cpu = table.merge(
				{
					Material = debris_materials[type_name],
					Playing = false,
					Rate = 0,
					MaxParticles = 128,
					Shape = "point",
				},
				settings
			),
		}
		entity:SetTransient(true)
		return entity
	end

	function effects.BurstDebris(type_name, position, direction, count)
		local entity = debris_emitters[type_name]

		if not entity or not entity:IsValid() then
			entity = effects.CreateDebrisEmitter(type_name, damage_types.Get(type_name).Debris.Emitter)
			debris_emitters[type_name] = entity
		end

		entity.particle_emitter_cpu:BurstAt(count, position, direction)
	end

	function effects.ResetType(type_name)
		vfx.ClearBursts("jrpg_" .. type_name)
		local emitter = debris_emitters[type_name]

		if emitter and emitter:IsValid() then emitter:Remove() end

		debris_emitters[type_name] = nil
		debris_materials[type_name] = nil
	end

	function effects.BurstType(type_name, position, direction, count, speed_scale, spread, cut, cut_scale)
		local key = "jrpg_" .. type_name .. (
				speed_scale and
				"_fast" or
				""
			) .. (
				spread and
				"_cone" .. spread or
				""
			) .. (
				cut and
				"_cut" or
				""
			) .. (
				cut_scale and
				"_s" .. cut_scale or
				""
			)

		if not vfx.HasBurst(key) then
			local definition = damage_types.Get(type_name)
			local color = definition.Color
			local overrides = {
				Spread = spread,
				Size = {Keys = {{0, SPARK_SIZE}, {1, 0}}},
				Sparkle = 1,
				GravityScale = SPARK_GRAVITY,
				Color = {
					Keys = {{0, WHITE:GetLerped(0.4, color)}, {1, Color(color.r, color.g, color.b, 0)}},
				},
			}
			local speed = (speed_scale or 1) * (cut_scale or 1)
			local particles = effects.GetParticles(definition)

			if speed ~= 1 then
				overrides.Speed = particle_emitter.ScaleRange(particles.Speed, speed)
			end

			if cut then
				overrides.MaxParticles = 1024
				overrides.GravityScale = CUT_GRAVITY
				overrides.Flow = CUT_FLOW * (cut_scale or 1)
				overrides.FlowScale = CUT_FLOW_SCALE
				overrides.Drag = CUT_DRAG
				overrides.Fizzle = CUT_FIZZLE
				overrides.FizzleStart = CUT_FIZZLE_START
				overrides.Lifetime = particle_emitter.ScaleRange(particles.Lifetime, CUT_LIFETIME_SCALE * (cut_scale or 1))
			end

			vfx.DefineBurst(key, effects.GetParticleProperties(definition, overrides))
		end

		vfx.Burst(key, position, direction, count)
	end
end

local TRAIL_LINGER = 1 / 0.6
local TRAIL_STEP_ANGLE = 0.04
clips.RegisterScript(
	"jrpg_magic_circle",
	{
		Follow = function(p)
			clips.FollowEntity(p)
			p.body_y = p.entity:IsValid() and actors.GetCenter(p.entity).y or p.position.y
		end,
	}
)
clips.RegisterScript(
	"jrpg_magic_orbits",
	{
		Init = function(p, i)
			local phase = i / 8 * math.pi * 2
			local x = math.sin(phase + math.randomf(-1, 1))
			local y = math.cos(phase + math.randomf(-1, 1))
			local z = math.sin(-phase + math.randomf(-1, 1))
			local length = math.sqrt(x * x + y * y + z * z)
			local speed = math.randomf(3, 7.5)
			return {
				x = x / length,
				y = y / length,
				z = z / length,
				speed = speed,
				rate_x = speed * math.randomf(0.3, 1) * (math.random() < 0.5 and -1 or 1),
				rate_y = speed * math.randomf(0.3, 1) * (math.random() < 0.5 and -1 or 1),
				rate_z = speed * math.randomf(0.3, 1) * (math.random() < 0.5 and -1 or 1),
				radius = math.randomf(0.45, 0.75),
			}
		end,
		Push = function(p, v, trail, orbit, dt)
			local position = p.position
			local cx, cz = position.x, position.z
			local radius = p.size * orbit.radius * v.diameter
			local steps = math.clamp(math.ceil(orbit.speed * dt / TRAIL_STEP_ANGLE), 1, 16)

			for step = 1, steps do
				local t = v.time - dt * (steps - step) / steps
				local ax, ay, az = t * orbit.rate_x, t * orbit.rate_y, t * orbit.rate_z
				local sx, cx2, sy, cy2, sz, cz2 = math.sin(ax),
				math.cos(ax),
				math.sin(ay),
				math.cos(ay),
				math.sin(az),
				math.cos(az)
				local y1 = orbit.y * cx2 - orbit.z * sx
				local z1 = orbit.y * sx + orbit.z * cx2
				local x2 = orbit.x * cy2 + z1 * sy
				local z2 = -orbit.x * sy + z1 * cy2
				trail:ShiftXYZ(
					cx + (x2 * cz2 - y1 * sz) * radius,
					p.body_y + (x2 * sz + y1 * cz2) * radius,
					cz + z2 * radius
				)
			end
		end,
	}
)
clips.RegisterScript(
	"jrpg_magic_pillar",
	{
		Setup = function(p, state)
			state.pillar = vfx.AcquireBeam(p.color, p.strength * 30, 1, vfx.GetTexture("beam"))
			state.points = Beam.NewPoints(2)
		end,
		Update = function(p, v, state)
			local position = p.position
			state.points[1]:Set(position.x, position.y, position.z)
			state.points[2]:Set(position.x, position.y + 1.5 * v.diameter, position.z)
			state.pillar:SetRadius(p.size * 0.35 * (1 - v.main * 0.5))
			state.pillar:SetAlpha(v.fade * 0.4)
			state.pillar:SetPoints(state.points)
		end,
		Remove = function(p, state)
			state.pillar:Release()
		end,
	}
)

function effects.ShowMagicCircle(entity, color, size, duration, strength, pillar)
	return clips.Play(
		"jrpg_magic_circle",
		{
			entity = entity,
			position = entity.transform:GetPosition():Copy(),
			color = color,
			size = size,
			strength = strength,
			pillar = pillar,
			cast_time = duration,
			duration = duration * TRAIL_LINGER,
			spin = math.random() * math.pi * 2,
		}
	)
end

local IMPACT_SPREAD = 55
local SLASH_SPREAD = 2
local SLASH_DAMAGE = 40
local SLASH_MIN_SCALE = 0.025
local SLASH_MAX_SCALE = 2
local SLASH_SOUNDS = {
	"weapons/blade_slice_2.wav",
	"weapons/blade_slice_3.wav",
	"weapons/blade_slice_4.wav",
}
clips.RegisterScript(
	"jrpg_impact_bursts",
	{
		Event = function(p)
			local spread = p.cut and SLASH_SPREAD or IMPACT_SPREAD
			local sides = p.cut and 2 or 1

			for side = 1, sides do
				local direction = side == 1 and p.direction or p.direction * -1
				effects.BurstType(
					p.type_name,
					p.position,
					direction,
					math.floor(p.count / sides),
					nil,
					spread,
					p.cut,
					p.cut_bucket
				)
				effects.BurstType(
					p.type_name,
					p.position,
					direction,
					math.floor(p.count * 0.6 / sides),
					2.5,
					spread,
					p.cut,
					p.cut_bucket
				)
			end

			if p.debris then
				effects.BurstDebris(p.type_name, p.position, p.direction, p.debris)
			end
		end,
	}
)
clips.RegisterScript(
	"fire_burst_tendrils",
	{
		Event = function(p)
			clips.Play(
				"jrpg_fire_tendrils",
				{
					position = p.position,
					burst = p.burst,
					reach = math.min(4.5 * p.strength, 2.5 + 2 * p.strength),
				}
			)
		end,
	}
)
clips.RegisterScript(
	"jrpg_impact_debris",
	{
		Event = function(p)
			effects.BurstDebris(p.type_name, p.position, p.burst, p.debris)
		end,
	}
)

do
	local SHED_SPACING = 0.8
	-- a feather comes loose from the blade now and then
	clips.RegisterScript(
		"holy_shed",
		{
			Setup = function(p, state)
				state.last = p.tip:Copy()
				state.left = SHED_SPACING * math.random()
			end,
			Update = function(p, v, state)
				state.left = state.left - (p.tip - state.last):GetLength() * p.power
				state.last = p.tip:Copy()

				if state.left > 0 then return end

				state.left = SHED_SPACING
				effects.BurstDebris("holy", p.base + (p.tip - p.base) * math.randomf(0.5, 1), UP, 1)
			end,
			Remove = function() end,
		}
	)
	clips.RegisterScript(
		"holy_descend",
		{
			Event = function(p)
				if not p.heavy then return end

				clips.Play("jrpg_holy_shaft", {position = p.position:Copy(), color = p.color, up = UP})
				effects.BurstDebris("holy", p.position + UP * 2.4, UP, 9)
			end,
		}
	)
end

do
	local files = data_files.New(
		"lua/jrpg/clips/",
		{"Duration", "Loop", "Follow", "Tracks", "Events", "Layers", "Type", "Preview"}
	)
	effects.ClipFiles = files
	effects.ClipNames = {
		"projectile",
		"magic_trail",
		"magic_release",
		"impact",
		"magic_circle",
		"strike_mark",
		"nova_wave",
		"fire_blade",
		"fire_trail",
		"fire_impact",
		"fire_slam",
		"fire_finish",
		"fire_pierce",
		"fire_projectile",
		"fire_tendrils",
		"fire_lick",
		"ice_blade",
		"ice_trail",
		"ice_impact",
		"ice_slam",
		"ice_finish",
		"ice_pierce",
		"ice_cut",
		"ice_slash",
		"ice_tail_break",
		"ice_projectile",
		"poison_blade",
		"poison_trail",
		"poison_impact",
		"poison_slam",
		"poison_finish",
		"poison_pierce",
		"poison_slash",
		"poison_cut",
		"poison_strands",
		"poison_projectile",
		"holy_blade",
		"holy_trail",
		"holy_impact",
		"holy_slam",
		"holy_finish",
		"holy_pierce",
		"holy_slash",
		"holy_cut",
		"holy_shaft",
		"holy_projectile",
		"lightning_blade",
		"lightning_trail",
		"lightning_impact",
		"lightning_slam",
		"lightning_finish",
		"lightning_pierce",
		"lightning_slash",
		"lightning_cut",
		"lightning_arc",
		"lightning_projectile",
		"wind_blade",
		"wind_trail",
		"wind_impact",
		"wind_slam",
		"wind_finish",
		"wind_pierce",
		"wind_slash",
		"wind_cut",
		"wind_curl",
		"wind_curls",
		"wind_whirl",
		"wind_projectile",
		"water_blade",
		"water_trail",
		"water_impact",
		"water_slam",
		"water_finish",
		"water_pierce",
		"water_slash",
		"water_cut",
		"water_jets",
		"water_geyser",
		"water_projectile",
		"dark_blade",
		"dark_trail",
		"dark_impact",
		"dark_slam",
		"dark_finish",
		"dark_pierce",
		"dark_slash",
		"dark_cut",
		"dark_roots",
		"dark_collapse",
		"dark_ground",
		"dark_projectile",
		"tech_blade",
		"tech_trail",
		"tech_impact",
		"tech_slam",
		"tech_finish",
		"tech_pierce",
		"tech_slash",
		"tech_cut",
		"tech_crash",
		"tech_projectile",
	}

	for _, name in ipairs(blade_effects.Names) do
		effects.ClipNames[#effects.ClipNames + 1] = "blade_" .. name
	end

	for _, name in ipairs(blade_effects.GuardNames) do
		effects.ClipNames[#effects.ClipNames + 1] = name
	end

	function effects.UpdateClip(name, data)
		files:Remember(name, data)
		clips.Define("jrpg_" .. name, data)
	end

	function effects.ReloadClip(name)
		effects.UpdateClip(name, files:Read(name))
	end

	function effects.SaveClip(name)
		return files:Save(name)
	end

	for _, name in ipairs(effects.ClipNames) do
		effects.UpdateClip(name, import("lua/jrpg/clips/" .. name .. ".lua"))
	end
end

-- as many times a plain swing as a slam or the end of a combo does
local HEAVY = 1.5
local RIGHT = Vec3(1, 0, 0)
local FORWARD = Vec3(0, 0, 1)

function effects.ShowImpact(position, normal, type_name, strength, cut, direction, damage, color, pitch, back)
	local definition = damage_types.Get(type_name)

	if cut and color then
		blade_effects.Hit(
			position,
			normal,
			cut,
			direction,
			definition.Physical and color or definition.Color,
			math.clamp(strength, 0.3, 2.5),
			definition.Clips and definition.Clips.Cut,
			definition.SteelVolume,
			pitch,
			back,
			not definition.Physical and definition.Color
		)

		if definition.Physical then return end
	end

	if definition.Clips then
		local heavy = strength >= HEAVY
		strength = math.clamp(strength, 0.3, 2)
		clips.Play(
			"jrpg_" .. (cut and definition.Clips.Slash or definition.Clips.Impact),
			{
				position = position:Copy(),
				normal = normal,
				up = UP,
				burst = (normal + UP):GetNormalized(),
				direction = direction,
				cut = cut,
				-- the way what a cut throws out goes
				lean = cut and (cut + normal * 0.15):GetNormalized(),
				spread = 26,
				right = RIGHT,
				forward = FORWARD,
				heavy = heavy,
				type_name = type_name,
				debris = definition.Debris and
					math.ceil(definition.Debris.Count * strength * (cut and 0.75 or 1.5)),
				color = definition.Color,
				strength = strength,
				volume = pitch == 0 and 0 or 0.5 + 0.3 * strength,
				lumen = 30 * strength * definition.Light,
			}
		)
		return
	end

	local cut_scale = math.clamp((damage or SLASH_DAMAGE) / SLASH_DAMAGE, SLASH_MIN_SCALE, SLASH_MAX_SCALE)
	strength = math.clamp(strength or 1, 0.3, 2)
	clips.Play(
		"jrpg_impact",
		{
			position = position:Copy(),
			normal = normal,
			direction = direction,
			cut = cut or nil,
			cut_bucket = cut and
				2 ^ math.floor(math.log(math.max(cut_scale, 0.125)) / math.log(2) + 0.5)
				or
				nil,
			type_name = type_name,
			color = definition.Color,
			size = 0.35 * strength * definition.Glow,
			count = math.floor(40 + 60 * strength),
			debris = definition.Debris and math.floor(definition.Debris.Count * strength),
			lumen = 30 * strength * definition.Light,
		}
	)

	if cut then
		sounds.PlayRandom(SLASH_SOUNDS, position, sounds.SPLToVolume(102), math.randomf(0.9, 1.2))

		if definition.Physical or type_name == "generic" then return end
	end

	sounds.PlayRandom(definition.HitSounds, position, sounds.SPLToVolume(101), 1)
end

do
	local STRENGTH = 2
	-- the size of the slam in the middle, whose wave runs out to about the rim, and of those around it, for a radius of 1
	local MIDDLE, AROUND = 0.42, 0.3
	local COUNT = 7
	local STAGGER = 0.025

	-- only the middle one has a wave, all of them together are a tangle of rings
	local function slam(definition, position, normal, size, no_arcs)
		local p = blade_effects.GetParams(
			{
				Color = definition.Color,
				EndColor = definition.EndColor or definition.Color,
				Size = size,
			},
			FORWARD,
			position + normal * 0.05,
			position,
			position
		)
		p.burst = normal
		p.strength = size
		p.wide = 80
		p.no_arcs = no_arcs
		clips.Play("jrpg_" .. definition.Clips.Slam, p)
	end

	local function burst(definition, position, normal, size)
		if definition.Clips and definition.Clips.Slam then
			slam(definition, position, normal, size, true)
		else
			effects.BurstType(definition.Name, position, normal, 40, nil, 25)
		end
	end

	-- the element comes up in rings around someone, the outer one last, behind a wave that bends the picture: at how much of
	-- the radius, how many, how large for a radius of 1 and after how many seconds
	local RINGS = {{0.42, 5, 0.17, 0.01}, {0.82, 9, 0.2, 0.08}}

	function effects.ShowNova(position, normal, types, radius)
		types = types:split(",")
		local right = normal:GetCross(math.abs(normal.z) < 0.9 and FORWARD or RIGHT):GetNormalized()
		local forward = normal:GetCross(right)
		local turn = math.random() * math.pi * 2
		local first = damage_types.Get(types[1])
		effects.ShowImpact(position + normal * 0.1, normal, types[1], 2, nil, normal)

		if first.Clips and first.Clips.Slam then
			slam(first, position, normal, radius * MIDDLE)
		end

		clips.Play(
			"jrpg_nova_wave",
			{
				position = position + normal * 0.1,
				normal = normal,
				color = damage_types.MixColor(types),
				forward = forward,
				right = right,
				size = radius,
				plain = not first.Clips or nil,
			}
		)

		for _, ring in ipairs(RINGS) do
			local out, count, size, delay = unpack(ring)

			timer.Delay(delay, function()
				for i = 1, count do
					local angle = turn + (i + out) / count * math.pi * 2
					burst(
						damage_types.Get(types[i % #types + 1]),
						position + right * (
								math.cos(angle) * out * radius
							) + forward * (
								math.sin(angle) * out * radius
							),
						normal,
						radius * size
					)
				end
			end)
		end

		vfx.Flash(position + normal, first.Color, 120 * first.Light, 0.35)
	end

	-- a heavy hit of each element in the middle, and its slams all over the place that was marked
	function effects.ShowStrike(position, normal, types, radius)
		types = types:split(",")
		local right = normal:GetCross(math.abs(normal.z) < 0.9 and FORWARD or RIGHT):GetNormalized()
		local forward = normal:GetCross(right)
		local turn = math.random() * math.pi * 2

		for i, type_name in ipairs(types) do
			local definition = damage_types.Get(type_name)
			effects.ShowImpact(position + normal * 0.1, normal, type_name, i == 1 and STRENGTH or 1, nil, normal)

			if definition.Clips and definition.Clips.Slam then
				slam(definition, position, normal, radius * MIDDLE)
			end

			-- what comes down on it, light when the element has nothing of its own
			local strike = not definition.Clips and "holy_shaft" or definition.Clips.Strike

			if strike then
				clips.Play(
					"jrpg_" .. strike,
					{position = position + UP * 1.2, color = definition.Color, up = UP}
				)
			end
		end

		for i = 1, COUNT do
			local definition = damage_types.Get(types[i % #types + 1])
			local angle = turn + i / COUNT * math.pi * 2
			local out = radius * math.randomf(0.5, 0.8)
			local place = position + right * (math.cos(angle) * out) + forward * (math.sin(angle) * out)

			timer.Delay(i * STAGGER, function()
				burst(definition, place, normal, radius * AROUND)
			end)
		end

		local first = damage_types.Get(types[1])
		vfx.Flash(position + normal, first.Color, 120 * first.Light, 0.35)
	end
end

local overlays = {}

local function collect_visuals(entity, out)
	if entity.weapon then return end

	if entity.visual then out[#out + 1] = entity.visual end

	for _, child in ipairs(entity:GetChildren()) do
		collect_visuals(child, out)
	end
end

do
	local FLASH_TIME = 0.04
	-- a hit is told of by what lands it and by the damage it deals, which is one flash
	local SAME_HIT = 0.05
	local flashes = setmetatable({}, {__mode = "k"})

	function effects.ShowHitOverlay(entity, type_name)
		if not entity:IsValid() then return end

		local time = system.GetElapsedTime()

		if flashes[entity] and time - flashes[entity] < SAME_HIT then return end

		flashes[entity] = time
		local definition = damage_types.Get(type_name)
		effects.PlayOverlay(
			entity,
			"hit_flash",
			{
				Duration = FLASH_TIME,
				ColorA = definition.Physical and WHITE or definition.Color,
			}
		)

		if definition.Snap then effects.PlaySnap(entity, definition.Snap) end

		if definition.HitOverlay then
			effects.PlayOverlay(entity, definition.HitOverlay.Kind, {Duration = definition.HitOverlay.Time})
		end
	end
end

do
	local BEATS = 15
	local snaps = {}

	-- the vertices of what is hit jump onto a coarse grid that gets finer in uneven steps until they are back
	function effects.PlaySnap(entity, config)
		local visuals = {}
		collect_visuals(entity, visuals)

		for _, visual in ipairs(visuals) do
			local animator = visual.Owner.animator

			if animator then
				snaps[animator] = {start = system.GetElapsedTime(), size = config.Size, time = config.Time}
			end
		end
	end

	event.AddListener("Update", "jrpg_snap", function()
		local now = system.GetElapsedTime()

		for animator, snap in pairs(snaps) do
			if not animator:IsValid() then
				snaps[animator] = nil
			else
				local beat = math.floor((now - snap.start) * BEATS)

				if beat ~= snap.beat then
					snap.beat = beat
					local left = 1 - beat / BEATS / snap.time
					snap.cell = left > 0 and snap.size * (1 - (1 - left) ^ 2) * math.randomf(0.55, 1.1) or 0
				end

				animator:SetSnap(snap.cell)

				if snap.cell == 0 then snaps[animator] = nil end
			end
		end
	end)
end

function effects.PlayOverlay(entity, kind, config)
	local visuals = {}
	local handles = {}
	collect_visuals(entity, visuals)

	for _, visual in ipairs(visuals) do
		handles[#handles + 1] = surface_overlays.Add(visual, kind, config)
	end

	return handles
end

local function set_overlay(record, material)
	for _, visual in ipairs(record.visuals) do
		if visual:IsValid() and visual.OverlayMaterial ~= material then
			visual:SetOverlayMaterial(material)
		end
	end
end

function effects.AddOverlay(entity, color, amount, fill)
	local record = overlays[entity]

	if not record then
		record = {
			entity = entity,
			material = effects.AcquireOverlayMaterial(),
			rim = Color(0, 0, 0, 0),
			fill = Color(0, 0, 0, 0),
			visuals = {},
			r = 0,
			g = 0,
			b = 0,
			strength = 0,
			fill_amount = 0,
		}
		overlays[entity] = record
	end

	record.r = record.r + color.r * amount
	record.g = record.g + color.g * amount
	record.b = record.b + color.b * amount
	record.strength = record.strength + amount
	record.fill_amount = math.max(record.fill_amount, fill)
end

event.AddListener("LateUpdate", "jrpg_overlays", function()
	for entity, record in pairs(overlays) do
		local strength = record.strength

		if not entity:IsValid() or strength < 0.01 then
			if record.applied and entity:IsValid() then set_overlay(record, nil) end

			effects.ReleaseOverlayMaterial(record.material)
			overlays[entity] = nil
		else
			local inverse = 1 / strength
			record.rim:Set(
				record.r * inverse * 3,
				record.g * inverse * 3,
				record.b * inverse * 3,
				math.min(strength, 1) * 0.85
			)
			record.fill:Set(record.r * inverse, record.g * inverse, record.b * inverse, record.fill_amount)
			record.material:SetRimColor(record.rim)
			record.material:SetColorMultiplier(record.fill)
			record.material:Touch()
			local children = entity:GetChildrenList()

			if record.source ~= children then
				record.source = children
				table.clear(record.visuals)
				collect_visuals(entity, record.visuals)
				record.applied = false
			end

			if not record.applied then
				set_overlay(record, record.material)
				record.applied = true
			end

			record.r, record.g, record.b, record.strength, record.fill_amount = 0, 0, 0, 0, 0
		end
	end
end)

do
	local LOW_HEALTH = 0.25
	local LOW_HEALTH_COLOR = Color(1, 0.1, 0.05, 1)
	local low_health_clips = {}
	clips.RegisterScript(
		"jrpg_low_health",
		{
			Update = function(p)
				local f = p.health:GetFraction() / LOW_HEALTH
				local rate = (1 - f) * 10 + 1
				local t = 1 - (system.GetElapsedTime() * rate) % 1
				effects.AddOverlay(p.entity, LOW_HEALTH_COLOR, t ^ 0.5 * 1.2, 0)
			end,
		}
	)
	effects.ClipNames[#effects.ClipNames + 1] = "low_health"
	effects.UpdateClip("low_health", import("lua/jrpg/clips/low_health.lua"))

	event.AddListener("Update", "jrpg_low_health", function()
		local rpg = Rpg.IsLocal()

		for health, clip in pairs(low_health_clips) do
			if not health:IsValid() then
				clip:Stop()
				low_health_clips[health] = nil
			end
		end

		for _, health in ipairs(Health.Instances) do
			local low = rpg and health.Health > 0 and health:GetFraction() < LOW_HEALTH
			local clip = low_health_clips[health]

			if low and not clip then
				low_health_clips[health] = clips.Play("jrpg_low_health", {entity = health.Owner, health = health})
			elseif clip and not low then
				clip:Stop()
				low_health_clips[health] = nil
			end
		end
	end)
end

-- multiplier is what a stagger made of it, false without one
function effects.ShowDamage(entity, type_name, amount, max_health, raw_amount, position, multiplier)
	if not entity:IsValid() then return end

	local fraction = math.abs(amount) / math.max(max_health, 1)

	if Rpg.IsLocal() then
		effects.ShowHitOverlay(entity, type_name)

		if players.IsLocal(entity) and amount > 0 then
			screen_shake.Add(math.min(fraction * 0.6, 0.12), 1, 0.4)
		end
	end

	hitmarkers.Add(
		entity,
		raw_amount,
		max_health,
		system.GetElapsedTime(),
		position,
		multiplier
	)
end

function effects.ShowText(entity, text, color)
	if entity:IsValid() then
		hitmarkers.AddText(entity, text, color, system.GetElapsedTime())
	end
end

do
	-- how far from the middle of a guard blows meet it, in parts of its length
	local GUARD_SCATTER = 0.18
	local GUARD_FACE = 0.1
	local BREAK_COLOR = Color(1, 0.4, 0.3, 1)

	-- weapon is what holds the guard, normal the way to who struck and direction the way of the blow, false without one
	function effects.ShowGuard(weapon, kind, normal, direction, strength)
		if not weapon:IsValid() then return end

		local base = Vec3(weapon.prefab:GetNode("blade_base").transform:GetWorldMatrix():GetTranslation())
		local tip = Vec3(weapon.prefab:GetNode("blade_tip").transform:GetWorldMatrix():GetTranslation())
		local at = 0.5 + math.randomf(-GUARD_SCATTER, GUARD_SCATTER)
		local script = weapon.weapon_shield or weapon.weapon_melee
		local color = script:GetGuardColor()
		blade_effects.Guard(
			"guard_" .. kind,
			base + (tip - base) * at + normal * GUARD_FACE,
			normal,
			direction or normal,
			color,
			math.clamp(strength, 0.3, 2),
			script.GuardPitch,
			#script.Owner.weapon.Attributes > 0 and color
		)
		script:OnGuardHit(kind)

		if kind == "break" then
			effects.ShowText(weapon:GetParent(), "Guard break", BREAK_COLOR)
		end
	end
end

local PUNCH_DISTANCE = 6
local PUNCH_ZOOM = 0.07
local PUNCH_BLUR = 45
local PUNCH_ABERRATION = 8

function effects.ShowStagger(victim, attacker, hitstop, direction)
	if not victim:IsValid() then return end

	local center = actors.GetCenter(victim)
	vfx.Flash(center, Color(1, 0.95, 0.85, 1), 25, 0.15)
	sounds.Play(
		"physics/body/body_medium_impact_hard" .. math.random(1, 6) .. ".wav",
		center,
		sounds.SPLToVolume(100),
		math.randomf(0.8, 1)
	)
	local rig = players.GetLocal()

	if rig and (rig == victim or rig == attacker) then
		local camera = render3d.GetCamera()
		local amplitude = 0.06 + hitstop * 0.4

		if rig == victim then
			screen_shake.Add(amplitude, 1.4, 0.3)
		else
			local local_direction = camera:GetRotation():GetConjugated():VecMul(direction)
			local length = math.sqrt(local_direction.x ^ 2 + local_direction.y ^ 2)

			if length > 1e-3 then
				screen_shake.Add(amplitude, 1.4, 0.3, local_direction.x / length, local_direction.y / length)
			end
		end

		local strength = math.clamp(hitstop / 0.16, 0.5, 1)
		screen_fields.Add{
			Position = rig == victim and
				camera:GetPosition() + camera:GetRotation():GetForward() * PUNCH_DISTANCE or
				center,
			Duration = 0.4,
			Attack = 0.2,
			Radius = 200,
			Expand = false,
			Thickness = 1,
			Zoom = PUNCH_ZOOM * strength,
			Blur = PUNCH_BLUR * strength,
			Aberration = PUNCH_ABERRATION * strength,
		}
	end
end

do
	local KICK = 0.022
	local KICK_TIME = 0.16
	local HEAVY_HIT = 1.6
	local MAX_KICK = 3

	-- whoever swung sees the view thrown along with the cut
	function effects.ShowLanded(attacker, victim, direction, strength, move, amount)
		event.Call("BladeLanded", attacker, victim, move, amount)

		if not attacker:IsValid() or players.GetLocal() ~= attacker then return end

		local way = render3d.GetCamera():GetRotation():GetConjugated():VecMul(direction)
		local length = math.sqrt(way.x ^ 2 + way.y ^ 2)

		if length < 0.2 then way, length = UP, 1 end

		screen_shake.Add(
			KICK * math.min(strength, MAX_KICK),
			1.1,
			KICK_TIME,
			way.x / length,
			way.y / length
		)

		if strength >= HEAVY_HIT and victim:IsValid() then
			screen_fields.Add{
				Position = actors.GetCenter(victim),
				Duration = 0.22,
				Attack = 0.15,
				Radius = 200,
				Expand = false,
				Thickness = 1,
				Zoom = PUNCH_ZOOM * 0.6,
				Blur = PUNCH_BLUR * 0.4,
				Aberration = PUNCH_ABERRATION * 0.5,
			}
		end
	end
end

function effects.ShowLevelUp(entity, level)
	if not entity:IsValid() then return end

	local gold = Color(1, 0.8, 0.35, 1)
	effects.ShowMagicCircle(entity, gold, 1.1, 2.5, 1.6, true)
	effects.ShowText(entity, "LEVEL UP", gold)
	sounds.Play(
		"garrysmod/save_load" .. math.random(1, 4) .. ".wav",
		entity.transform:GetPosition(),
		1,
		1
	)
end

do
	local records = {}
	local SPAWN_RATE = 70
	local EMITTER_BUDGET = 16
	local emitter_count = 0
	local LIMBS = {
		{"head", "neck", 0.07},
		{"back", "chest", 0.13},
		{"chest", "body", 0.13},
		{"forearm_r", "upperarm_r", 0.05},
		{"hand_r", "forearm_r", 0.04},
		{"forearm_l", "upperarm_l", 0.05},
		{"hand_l", "forearm_l", 0.04},
		{"calf_r", "thigh_r", 0.07},
		{"foot_r", "calf_r", 0.05},
		{"calf_l", "thigh_l", 0.07},
		{"foot_l", "calf_l", 0.05},
	}
	local from_matrix, to_matrix = Matrix44(), Matrix44()

	-- somewhere on the outside of a random limb, or around the center of what has none
	local function get_body_point(entity, center)
		local parts = entity.ragdoll and entity.ragdoll.parts

		if parts and parts[1] then return table.random(parts).body:GetPosition() end

		local rig = entity.animator and entity.animator:GetRig()
		local angle = math.random() * math.pi * 2

		if not rig or not biped.HasBone(rig, "calf_r") then
			return center + Vec3(math.cos(angle) * 0.2, math.randomf(-0.3, 0.3), math.sin(angle) * 0.2)
		end

		local limb = LIMBS[math.random(#LIMBS)]
		local from = Vec3(biped.GetBone(rig, limb[1], from_matrix):GetTranslation())
		local to = Vec3(biped.GetBone(rig, limb[2], to_matrix):GetTranslation())
		local point = from:GetLerped(math.random(), to)
		point.x = point.x + math.cos(angle) * limb[3]
		point.z = point.z + math.sin(angle) * limb[3]
		return entity.transform:GetWorldMatrix():TransformVector(point)
	end

	local function release_status_overlays(state)
		for _, handle in ipairs(state.handles) do
			handle:Remove()
		end

		table.clear(state.handles)
		table.clear(state.visuals)
	end

	local layers = {
		{
			Update = function(p, v, state)
				local children = p.entity:GetChildrenList()

				if state.source ~= children then
					state.source = children
					release_status_overlays(state)
					collect_visuals(p.entity, state.visuals)

					for _, visual in ipairs(state.visuals) do
						state.handles[#state.handles + 1] = surface_overlays.Add(visual, p.definition.Overlay, {ColorA = p.color, Intensity = state.intensity})
					end
				end

				local intensity = math.min(p.amount, 1)

				if math.abs(intensity - state.intensity) > 0.01 then
					state.intensity = intensity

					for _, handle in ipairs(state.handles) do
						handle:SetIntensity(intensity)
					end
				end
			end,
			Remove = function(p, state)
				release_status_overlays(state)
			end,
			Setup = function(p, state)
				state.handles = {}
				state.visuals = {}
				state.intensity = math.min(p.amount, 1)
			end,
		},
		{
			When = "particles",
			Update = function(p, v, state)
				local definition = p.definition
				local emitter = state.emitter

				if emitter and state.emitter_definition ~= definition then
					emitter.particle_emitter_gpu:SetPlaying(false)
					vfx.RemoveDelayed(emitter, 2)
					emitter_count = emitter_count - 1
					emitter = nil
					state.emitter = nil
				end

				if not emitter and emitter_count < EMITTER_BUDGET then
					emitter_count = emitter_count + 1
					local shape = {
						Shape = "sphere",
						ShapeSize = p.entity.ragdoll and Vec3(0.12, 0.12, 0.12) or Vec3(0.3, 0.6, 0.3),
					}

					for key in pairs(effects.GetParticles(definition)) do
						shape[key] = nil
					end

					local properties = effects.GetParticleProperties(definition, shape)
					properties.Playing = true
					properties.MaxParticles = 256
					emitter = vfx.CreateEmitter("jrpg_status_" .. definition.Name, properties)
					state.emitter = emitter
					state.emitter_definition = definition
				end

				if emitter then
					local parts = p.entity.ragdoll and p.entity.ragdoll.parts
					emitter.transform:SetPosition(
						parts and
							parts[1] and
							table.random(parts).body:GetPosition() or
							p.position:Copy()
					)
					local rate = SPAWN_RATE * math.min(p.amount, 1)

					if definition.Flicker then rate = rate * (math.random() > 0.6 and 3 or 0) end

					emitter.particle_emitter_gpu:SetRate(rate)
				end
			end,
			Remove = function(p, state)
				if state.emitter then
					state.emitter.particle_emitter_gpu:SetPlaying(false)
					vfx.RemoveDelayed(state.emitter, 2)
					emitter_count = emitter_count - 1
				end
			end,
		},
	}
	layers[#layers + 1] = {
		When = "body_emitters",
		Setup = function(p, state)
			state.emitters = {}
			state.carry = {}
			state.last = p.position:Copy()
			state.velocity = Vec3()

			for i, entry in ipairs(p.body_emitters) do
				if entry.Emitter then
					state.emitters[i] = vfx.CreateEmitter("jrpg_status_" .. entry.Emitter, emitters.Get(entry.Emitter))
				end

				state.carry[i] = math.random()
			end
		end,
		-- an emitter takes one burst a frame, so what a frame asks for comes from one place on the body
		Update = function(p, v, state, dt)
			local amount = math.min(p.amount, 1)

			if dt > 0 then
				state.velocity = state.velocity:GetLerped(math.min(dt * 20, 1), (p.position - state.last) / dt)
				state.last = p.position:Copy()
			end

			for i, entry in ipairs(p.body_emitters) do
				local carry = state.carry[i] + entry.Rate * (0.55 + 0.45 * amount) * dt
				local count = math.floor(carry)
				state.carry[i] = carry - count

				if count > 0 then
					local point = get_body_point(p.entity, p.position)

					if entry.Clip then
						clips.Play(
							"jrpg_" .. entry.Clip,
							{
								position = point,
								burst = UP,
								reach = entry.Reach,
								-- moves with the body for as long as the status lasts
								center = p.position,
								other = entry.Pair and get_body_point(p.entity, p.position),
							}
						)
					else
						state.emitters[i].particle_emitter_gpu:BurstAt(count, point, UP, state.velocity)
					end
				end
			end
		end,
		Remove = function(p, state)
			for _, emitter in pairs(state.emitters) do
				vfx.StopEmitter(emitter, 2)
			end
		end,
	}

	for i = 1, 3 do
		layers[#layers + 1] = {
			Type = "sprite",
			Texture = "flare",
			When = "orbit",
			Radius = 0.06,
			Brightness = 3,
			Alpha = function(p)
				local alpha = math.min(p.amount * 2, 1)
				return alpha * alpha
			end,
			Offset = function(p, v)
				local angle = v.time * 4 + i * math.pi * 2 / 3
				return math.cos(angle) * 0.25,
				p.height * 0.55 + math.sin(v.time * 3 + i) * 0.04,
				math.sin(angle) * 0.25
			end,
		}
	end

	clips.Define(
		"jrpg_status",
		{
			Duration = math.huge,
			EndWithEntity = true,
			Follow = function(p)
				local center = actors.GetCenter(p.entity)
				p.position:Set(center.x, center.y, center.z)
				p.height = p.entity.character_movement and p.entity.character_movement:GetHeight() or 1.6
			end,
			Layers = layers,
		}
	)

	event.AddListener("Update", "jrpg_status_visuals", function()
		for component, record in pairs(records) do
			if not component:IsValid() then records[component] = nil end
		end

		for _, component in ipairs(StatusEffects.Instances) do
			local entity = component.Owner
			local record = records[component]

			if not record then
				record = {}
				records[component] = record
			end

			local pose = entity.character_pose
			local animation_speed = 1

			for name, amount in pairs(component.amounts) do
				local definition = status_effects.Registered[name]

				if definition.AnimationSpeed then
					animation_speed = math.min(animation_speed, definition.AnimationSpeed(amount))
				end

				local clip = record[name]

				if not clip then
					clip = clips.Play(
						"jrpg_status",
						{
							entity = entity,
							definition = definition,
							color = definition.Color,
							amount = amount,
							particles = definition.Particles,
							body_emitters = definition.BodyEmitters,
							orbit = definition.Orbit,
							position = Vec3(),
						}
					)
					record[name] = clip
				end

				clip.params.amount = amount
			end

			if pose then pose.animation_speed = animation_speed end

			for name, clip in pairs(record) do
				if not component.amounts[name] then
					clip:Stop()
					record[name] = nil
				end
			end
		end
	end)
end

return effects
