local new_event = import("goluwa/network/replicated_event.lua")
local Color = import("goluwa/structs/color.lua")
local clients = import("goluwa/network/clients.lua")
local emitters = import("lua/emitters.lua")
local impacts = import("lua/impacts.lua")
local splashes = import("lua/splashes.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local weapon_effects = {}
local TOOL_COLOR = Color(0.3, 0.7, 1, 1)
local TOOL_TRACE_TIME = 0.15
local TOOL_TRACE_RADIUS = 0.012
local STRIKE_STRENGTH = 0.7
local vfx
local sounds
local sprites
local Beam
weapon_effects.Muzzles = {}

function weapon_effects.RegisterMuzzle(name, config)
	config.SPL = config.SPL or 120
	config.Keep = config.Keep or 0.12
	config.Size = config.Size or 1
	config.Lumen = config.Lumen or 40
	config.Color = config.Color or Color(1, 0.65, 0.3, 1)
	config.Pitch = config.Pitch or 0.03
	weapon_effects.Muzzles[name] = config
end

weapon_effects.RegisterMuzzle(
	"pistol",
	{
		Sounds = {"weapons/alyx_gun/alyx_gun_fire5.wav", "weapons/alyx_gun/alyx_gun_fire6.wav"},
	}
)

local function get_owner_client(weapon)
	return weapon.network and
		clients.GetByUniqueID(weapon.network:GetNetworkOwner()) or
		NULL
end

local function enabled()
	return RENDER_3D and import("goluwa/render/render.lua").IsInitialized()
end

local function init()
	if vfx then return end

	vfx = import("goluwa/render3d/vfx/vfx.lua")
	sprites = import("goluwa/render3d/vfx/sprites.lua")
	sounds = import("lua/sounds.lua")
	Beam = import("goluwa/render3d/vfx/beam.lua")
	event.AddListener("Update", "weapon_effects", weapon_effects.Draw)
end

weapon_effects.Init = init
local MUZZLE_TIME = 0.05
local TRACER_SPEED = 220
local TRACER_LENGTH = 2.2
local TRACER_WIDTH = 0.014
local TRACER_BRIGHTNESS = 150
local muzzles = {}
local tracers = {}
local tracer_pool = {}

function weapon_effects.Draw(dt)
	local now = system.GetElapsedTime()
	local flash_batch = sprites.GetBatch(vfx.GetTexture("muzzle_flash"))
	local flame_batch = sprites.GetBatch(vfx.GetTexture("muzzle_flame"))
	local tracer_batch = sprites.GetBatch(vfx.GetTexture("tracer"))

	for i = #muzzles, 1, -1 do
		local m = muzzles[i]
		local age = now - m.time

		if age > MUZZLE_TIME or not m.node:IsValid() then
			table.remove(muzzles, i)
		else
			local f = 1 - age / MUZZLE_TIME
			local position = m.node.transform:GetWorldPosition()
			local d = m.direction
			local size = m.size
			local c = m.color
			local brightness = m.brightness * f
			flash_batch:Add(
				position.x + d.x * size * 0.03,
				position.y + d.y * size * 0.03,
				position.z + d.z * size * 0.03,
				size * 0.055,
				c.r * brightness,
				c.g * brightness,
				c.b * brightness,
				f,
				nil,
				m.roll
			)
			flame_batch:AddStreak(
				position.x + d.x * size * 0.08,
				position.y + d.y * size * 0.08,
				position.z + d.z * size * 0.08,
				d.x,
				d.y,
				d.z,
				size * 0.08,
				size * 0.03,
				c.r * brightness,
				c.g * brightness,
				c.b * brightness,
				f
			)
		end
	end

	for i = #tracers, 1, -1 do
		local t = tracers[i]
		t.age = t.age + dt
		local travelled = t.age * TRACER_SPEED
		local head = math.min(travelled, t.distance)
		local tail = math.max(travelled - TRACER_LENGTH, 0)

		if tail >= t.distance then
			tracers[i] = tracers[#tracers]
			tracers[#tracers] = nil
			tracer_pool[#tracer_pool + 1] = t
		else
			local middle = (head + tail) * 0.5
			local s, d = t.start, t.direction
			tracer_batch:AddStreak(
				s.x + d.x * middle,
				s.y + d.y * middle,
				s.z + d.z * middle,
				d.x,
				d.y,
				d.z,
				(head - tail) * 0.5,
				TRACER_WIDTH,
				TRACER_BRIGHTNESS,
				TRACER_BRIGHTNESS * 0.8,
				TRACER_BRIGHTNESS * 0.5,
				1
			)
		end
	end
end

local function add_tracer(start, finish)
	local t = table.remove(tracer_pool) or {start = Vec3(), direction = Vec3()}
	local dx, dy, dz = finish.x - start.x, finish.y - start.y, finish.z - start.z
	local distance = math.sqrt(dx * dx + dy * dy + dz * dz)

	if distance < 0.5 then
		tracer_pool[#tracer_pool + 1] = t
		return
	end

	t.start:Set(start.x, start.y, start.z)
	t.direction:Set(dx / distance, dy / distance, dz / distance)
	t.distance = distance
	t.age = 0
	tracers[#tracers + 1] = t
end

function weapon_effects.GetSurface(hit)
	return hit.entity and hit.entity.rigid_body and impacts.GetSurface(hit) or "default"
end

weapon_effects.MuzzleFlash = new_event(
	"weapon_muzzle_flash",
	function(weapon, direction, kind)
		init()
		local config = weapon_effects.Muzzles[kind]
		local node = weapon.weapon:GetMuzzle()
		local position = node.transform:GetWorldPosition()
		emitters.Burst("muzzle_flash", position, direction, math.ceil(18 * config.Size))
		vfx.Flash(position, config.Color, config.Lumen * config.Size, 0.06)
		muzzles[#muzzles + 1] = {
			node = node,
			direction = direction:Copy(),
			time = system.GetElapsedTime(),
			size = config.Size * math.randomf(0.85, 1.15),
			color = config.Color,
			brightness = config.Brightness or 14,
			roll = math.randomf(0, math.pi * 2),
		}

		if config.Sounds then
			sounds.Play(
				config.Sounds[math.random(#config.Sounds)],
				position,
				sounds.SPLToVolume(config.SPL),
				math.randomf(1 - config.Pitch, 1 + config.Pitch),
				nil,
				nil,
				nil,
				config.Keep
			)
		end
	end,
	enabled,
	get_owner_client
)
-- something held or thrown strikes something, for all but bullets
weapon_effects.Hit = new_event(
	"weapon_hit",
	function(weapon, position, normal, force, surface)
		event.Call(
			"Impact",
			{
				Kind = "strike",
				Strength = STRIKE_STRENGTH,
				Surface = surface,
				Position = position,
				Normal = normal,
				Force = force,
			}
		)
	end,
	enabled,
	get_owner_client
)

local function shot(origin, position, normal, force, target, surface, size)
	init()
	add_tracer(origin, position)
	splashes.Bullet(origin, position)
	event.Call(
		"Impact",
		{
			Kind = "bullet",
			Strength = size,
			Other = target,
			Surface = surface,
			Position = position,
			Normal = normal,
			Force = force,
			Size = size,
		}
	)
end

weapon_effects.Bullet = new_event(
	"weapon_bullet",
	function(weapon, ...)
		shot(weapon.weapon:GetMuzzle().transform:GetWorldPosition(), ...)
	end,
	enabled,
	get_owner_client
)
-- a bullet from a world position, for shooters that are not held weapons (turrets, props)
weapon_effects.Shot = new_event("weapon_shot", shot, enabled)
weapon_effects.Tracer = new_event(
	"weapon_tracer",
	function(weapon, position)
		init()
		local origin = weapon.weapon:GetMuzzle().transform:GetWorldPosition()
		add_tracer(origin, position)
		splashes.Bullet(origin, position)
	end,
	enabled,
	get_owner_client
)
weapon_effects.TracerFrom = new_event(
	"weapon_tracer_from",
	function(origin, position)
		init()
		add_tracer(origin, position)
		splashes.Bullet(origin, position)
	end,
	enabled
)

do
	local pool = {}
	local Trace = {}
	Trace.__index = Trace

	function Trace:Update(f)
		self.beam:SetRadius(TOOL_TRACE_RADIUS * (1 - f))
		self.beam:SetPoints(self.points)
		return true
	end

	function Trace:Remove()
		self.beam:SetVisible(false)
		pool[#pool + 1] = self
	end

	weapon_effects.ToolTrace = new_event(
		"weapon_tool_trace",
		function(weapon, position, normal)
			init()
			local trace = table.remove(pool) or
				setmetatable(
					{
						beam = Beam.New{
							Points = 2,
							Radius = TOOL_TRACE_RADIUS,
							Material = Beam.CreateMaterial(TOOL_COLOR, 40),
						},
						points = Beam.NewPoints(2),
					},
					Trace
				)
			Beam.Line(weapon.weapon:GetMuzzle().transform:GetWorldPosition(), position, trace.points)
			trace.duration = TOOL_TRACE_TIME
			trace.beam:SetVisible(true)
			vfx.AddTimed(trace)
			emitters.Burst("tool_hit", position, normal, 14)
		end,
		enabled,
		get_owner_client
	)
end

do
	local SIGNALS = {
		clap = {build = "Clap", gain = 10 ^ (-6 / 20)},
		boom = {build = "Boom", gain = 10 ^ (6 / 20)},
	}
	local SAMPLE_RATE = 48000

	local function audio_enabled()
		return AUDIO and CLIENT
	end

	if audio_enabled() then
		local generated = import("goluwa/audio/generated.lua")
		local signals = import("goluwa/audio/signals.lua")

		for kind, signal in pairs(SIGNALS) do
			signal.path = generated.Register(
				"generated/signals/" .. kind .. ".lua",
				{
					sample_rate = SAMPLE_RATE,
					sources = {generated.SourceOf(signals[signal.build])},
					make = function()
						return signals[signal.build](SAMPLE_RATE)
					end,
				}
			):sub(#"sound/" + 1)
		end
	end

	weapon_effects.TestSound = new_event(
		"weapon_test_sound",
		function(weapon, kind)
			local signal = SIGNALS[kind]
			sounds = sounds or import("lua/sounds.lua")
			sounds.Play(
				signal.path,
				weapon.weapon:GetMuzzle().transform:GetWorldPosition(),
				signal.gain
			)
		end,
		audio_enabled,
		get_owner_client
	)
end

do
	local surface_conditions

	local function visual_enabled()
		return RENDER_3D and import("goluwa/render/render.lua").IsInitialized()
	end

	function weapon_effects.GetSurfaceConditionNames()
		local names = {}

		if not visual_enabled() then return names end

		surface_conditions = surface_conditions or import("goluwa/render3d/surfaces/conditions.lua")

		for _, kind in ipairs(surface_conditions.kinds) do
			names[#names + 1] = kind.name
		end

		return names
	end

	weapon_effects.TestSurfaceCondition = new_event(
		"weapon_test_surface_condition",
		function(kind, position, normal, radius, amount)
			surface_conditions = surface_conditions or import("goluwa/render3d/surfaces/conditions.lua")
			surface_conditions.Apply(kind, position, radius, amount, normal)
		end,
		visual_enabled
	)
	weapon_effects.ClearSurfaceConditions = new_event(
		"weapon_clear_surface_conditions",
		function()
			surface_conditions = surface_conditions or import("goluwa/render3d/surfaces/conditions.lua")
			surface_conditions.Clear()
		end,
		visual_enabled
	)
end

return weapon_effects
