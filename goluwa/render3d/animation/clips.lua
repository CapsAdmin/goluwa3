local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local track = import("goluwa/math/track.lua")
local sprites = import("goluwa/render3d/vfx/sprites.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local trails = import("goluwa/render3d/vfx/trails.lua")
local emitter_data = import("goluwa/render3d/vfx/emitter_data.lua")
local data_files = import("goluwa/data_files.lua")
local ribbons = import("goluwa/render3d/vfx/blade_ribbons.lua")
local screen_fields = import("goluwa/render3d/post/screen_fields.lua")
local sigils = import("goluwa/render3d/vfx/sigils.lua")
local corruption = import("goluwa/render3d/post/corruption.lua")
local system = import("goluwa/system.lua")
local clips = {}
local definitions = {}
local WHITE = Color(1, 1, 1, 1)
local BLACK = Color(0, 0, 0, 1)
local UP = Vec3(0, 1, 0)
local ONE = {1, 1}
clips.Source = {}
clips.Scripts = {}

function clips.RegisterScript(name, script)
	clips.Scripts[name] = script
end

clips.EventTypes = {}

-- what an event with this key does: make(entry) returns the function that gets the clip's params
function clips.RegisterEvent(key, make)
	clips.EventTypes[key] = make
end

clips.RegisterScript("entity", {
	Follow = function(p)
		clips.FollowEntity(p)
	end,
})

local function get(prop, p, v)
	local kind = type(prop)

	if kind == "number" then return prop end

	if kind == "string" then
		local value = v[prop]

		if value == nil then return p[prop] end

		return value
	end

	return prop(p, v)
end

local compile

do
	local env = setmetatable({pi = math.pi}, {__index = math})
	local cache = {}

	function clips.IsExpression(source)
		return type(source) == "string" and not source:find("^[%a_][%w_]*$")
	end

	function compile(source, arguments)
		local key = arguments .. "|" .. source
		local fn = cache[key]

		if not fn then
			fn = assert(loadstring("local " .. arguments .. " = ...\nreturn " .. source, "=" .. source))
			setfenv(fn, env)
			cache[key] = fn
		end

		return fn
	end
end

local EXPRESSION_KEYS = {
	"Alpha",
	"Length",
	"Width",
	"Travel",
	"Radius",
	"Brightness",
	"Scale",
	"Yaw",
	"Size",
	"Flicker",
	"LensScale",
	"RateScale",
	"Strength",
	"Offset",
	"Reveal",
	"Charge",
	"Flare",
	"Dissolve",
}
local LAYERS = {}

do
	local SPRITE = {}

	function SPRITE.Setup(layer, p, state)
		state.batch = layer.batch

		if not state.batch then
			state.batch = sprites.GetBatch(layer.Texture and vfx.GetTexture(layer.Texture), layer.Extra)
			layer.batch = state.batch
		end

		local color = p[layer.Color or "color"]
		local tint = layer.Tint and WHITE:GetLerped(layer.Tint, color) or color
		state.r, state.g, state.b = tint.r, tint.g, tint.b
	end

	function SPRITE.Update(layer, p, v, state)
		local alpha = get(layer.Alpha, p, v)

		if alpha <= 0.002 then return end

		local radius = get(layer.Radius, p, v)

		if layer.ScaleBy then radius = radius * p[layer.ScaleBy] end

		local brightness = get(layer.Brightness, p, v)
		local position = p.position
		local lift = layer.Lift or 0
		local ox, oy, oz = 0, 0, 0

		if layer.Offset then ox, oy, oz = layer.Offset(p, v) end

		if layer.Axial then
			local axis = p[layer.Axial]
			state.batch:AddAxial(
				position.x + ox,
				position.y + oy,
				position.z + oz,
				axis.x,
				axis.y,
				axis.z,
				radius,
				state.r * brightness,
				state.g * brightness,
				state.b * brightness,
				alpha
			)
		elseif layer.Flat then
			local normal = p.normal
			state.batch:AddFlat(
				position.x + ox + normal.x * lift,
				position.y + oy + normal.y * lift,
				position.z + oz + normal.z * lift,
				normal.x,
				normal.y,
				normal.z,
				radius,
				state.r * brightness,
				state.g * brightness,
				state.b * brightness,
				alpha
			)
		else
			state.batch:Add(
				position.x + ox,
				position.y + oy + lift,
				position.z + oz,
				radius,
				state.r * brightness,
				state.g * brightness,
				state.b * brightness,
				alpha
			)
		end
	end

	function SPRITE.Remove() end

	LAYERS.sprite = SPRITE
end

do
	local QUAD = {}

	function QUAD.Setup(layer, p, state)
		state.quad = vfx.AcquireQuad(
			layer.Color or BLACK,
			layer.Strength or 0,
			vfx.GetTexture(layer.Texture),
			layer.Material
		)
	end

	function QUAD.Update(layer, p, v, state)
		local transform = state.quad.transform
		local position = p.position
		local size = get(layer.Scale, p, v) * p[layer.ScaleBy]
		transform:SetPosition(Vec3(position.x, position.y + layer.Lift, position.z))
		transform:SetRotation(Quat():Identity():RotateYaw(get(layer.Yaw, p, v)))
		transform:SetScale(Vec3(size, 1, size))
		state.quad:SetAlpha(get(layer.Alpha, p, v))
	end

	function QUAD.Remove(layer, p, state)
		state.quad:Release()
	end

	LAYERS.quad = QUAD
end

do
	-- a magic circle on the ground, see sigils.lua. Figure or the param sigil is {folds, step, twist}
	local SIGIL = {}

	function SIGIL.Setup(layer, p, state)
		local figure = p.sigil or layer.Figure
		local color = p.color
		state.sigil = sigils.Acquire{
			color = {color.r, color.g, color.b},
			folds = figure[1],
			step = figure[2],
			twist = figure[3],
		}
	end

	function SIGIL.Update(layer, p, v, state)
		local sigil = state.sigil

		-- there were too many
		if not sigil then return end

		sigil.position = p.position
		sigil.normal = p.normal
		sigil.radius = get(layer.Radius, p, v)
		sigil.alpha = get(layer.Alpha, p, v)
		sigil.reveal = get(layer.Reveal, p, v)
		sigil.charge = get(layer.Charge, p, v)
		sigil.flare = get(layer.Flare, p, v)
		sigil.dissolve = get(layer.Dissolve, p, v)
	end

	function SIGIL.Remove(layer, p, state)
		if state.sigil then state.sigil:Release() end
	end

	LAYERS.sigil = SIGIL
end

do
	local CUSTOM = {}

	function CUSTOM.Setup(layer, p, state)
		if layer.Setup then layer.Setup(p, state) end
	end

	function CUSTOM.Update(layer, p, v, state, dt)
		layer.Update(p, v, state, dt)
	end

	function CUSTOM.Remove(layer, p, state)
		if layer.Remove then layer.Remove(p, state) end
	end

	LAYERS.custom = CUSTOM
end

do
	local ORB = {}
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
	local batches

	function ORB.Setup(layer, p, state)
		if not batches then
			LENS.NormalTexture = vfx.GetTexture("lens")
			batches = {
				core = sprites.GetBatch(),
				halo = sprites.GetBatch(nil, {IgnoreZ = true, OcclusionRadius = 0.3, OcclusionSoftness = 0.25}),
				flare = sprites.GetBatch(vfx.GetTexture("flare")),
			}
		end

		state.core = WHITE:GetLerped(0.4, p.color)
		state.lens = sprites.GetBatch(vfx.GetTexture("lens_mask"), LENS, WHITE:GetLerped(0.85, p.color))
	end

	function ORB.Update(layer, p, v, state)
		local size = get(layer.Size, p, v)
		local alpha = get(layer.Alpha, p, v)

		if alpha <= 0.002 or size <= 0 then return end

		local flicker = layer.Flicker and get(layer.Flicker, p, v) or 1
		local position = p.position
		local x, y, z = position.x, position.y, position.z
		local core, color = state.core, p.color
		batches.core:Add(x, y, z, size * 0.7, core.r * 8, core.g * 8, core.b * 8, alpha * alpha)
		batches.halo:Add(
			x,
			y,
			z,
			size * (2.2 + math.sin(system.GetElapsedTime() * 9) * 0.2),
			color.r * 2,
			color.g * 2,
			color.b * 2,
			0.6 * flicker * alpha
		)
		batches.flare:Add(
			x,
			y,
			z,
			size * 1.6 * flicker,
			color.r * 5,
			color.g * 5,
			color.b * 5,
			0.64 * alpha * alpha
		)
		state.lens:Add(
			x,
			y,
			z,
			size * 2 * (layer.LensScale and get(layer.LensScale, p, v) or 1) * alpha,
			1,
			1,
			1,
			1
		)
	end

	function ORB.Remove() end

	LAYERS.orb = ORB
end

do
	local TRAIL = {}

	local function setup_value(prop, p)
		if type(prop) == "function" then return prop(p, p) end

		if type(prop) == "string" then return p[prop] end

		return prop
	end

	local function get_trail_color(value, p)
		if type(value) == "function" then return value(p) end

		if type(value) == "string" then return p[value] end

		if type(value) == "table" then return Color(value[1], value[2], value[3], 1) end

		return value
	end

	-- most are close to the short one, few get near the long one. Spread over the trails, so that every play has some of both
	local function get_trail_life(range, i, count)
		return range[1] + (range[2] - range[1]) * ((i - math.random()) / count) ^ 3.5
	end

	function TRAIL.Setup(layer, p, state)
		local color = get_trail_color(layer.Color, p) or p.color
		local strength = setup_value(layer.Strength, p)
		local radius = setup_value(layer.Radius, p)
		local texture = vfx.GetTexture(layer.Texture)
		local count = math.min(layer.Count or 1, trails.GetFreeCount())
		state.trails = {}
		state.data = {}
		state.lives = layer.Life and {}

		for i = 1, count do
			if layer.Life then state.lives[i] = get_trail_life(layer.Life, i, count) end

			state.trails[i] = vfx.AcquireGpuTrail{
				Color = color,
				Strength = strength,
				Points = layer.Points,
				Radius = radius * (1 + math.randomf(-1, 1) * (layer.RadiusJitter or 0)),
				Texture = texture,
				UVScale = layer.UVScale,
				-- a texture that repeats along the trail starts somewhere else on every one
				UVOffset = layer.UVScale and math.random(),
				ExposureCompensation = layer.ExposureCompensation,
				Drift = layer.Drift,
				EndColor = get_trail_color(layer.EndColor, p),
				Flicker = layer.Flicker,
				Taper = layer.Taper,
				Hide = layer.Hide,
			}

			if layer.Init then state.data[i] = layer.Init(p, i) end
		end
	end

	function TRAIL.Update(layer, p, v, state, dt)
		local alpha = get(layer.Alpha, p, v)
		local position = p.position

		for i, trail in ipairs(state.trails) do
			local age = state.lives and v.time / state.lives[i] or 0

			if age < 1 then
				if layer.Push then
					layer.Push(p, v, trail, state.data[i], dt)
				else
					trail:ShiftXYZ(position.x, position.y, position.z)
				end

				trail:SetAlpha(alpha * (1 - age * age * age))
			elseif trail then
				trail:Release()
				state.trails[i] = false
			end
		end
	end

	function TRAIL.Remove(layer, p, state)
		for _, trail in ipairs(state.trails) do
			if trail then trail:Release() end
		end
	end

	LAYERS.gpu_trail = TRAIL
end

do
	local SLASH = {}

	function SLASH.Setup(layer, p, state)
		local config = layer.OverlayConfig

		if p.overlay_color then
			config = table.shallow_copy(config)
			config.ColorA = p.overlay_color
		end

		state.trail = vfx.AcquireSlashTrail(p.color, layer.Strength, layer.Points, p.overlay or layer.Overlay, config)
	end

	function SLASH.Update(layer, p, v, state)
		state.trail:Push(p.base, p.tip)
		state.trail:SetAlpha(get(layer.Alpha, p, v))
	end

	function SLASH.Remove(layer, p, state)
		state.trail:Release()
	end

	LAYERS.slash = SLASH
end

do
	local EMITTER = {}

	function EMITTER.Setup(layer, p, state)
		local inputs

		if layer.Inputs then
			inputs = {}

			for input_name, param in pairs(layer.Inputs) do
				inputs[input_name] = type(param) == "string" and p[param] or param
			end
		end

		state.entity = vfx.CreateEmitter("clip_emitter", emitter_data.Get(layer.emitter_key, inputs))
		state.rate = state.entity.particle_emitter_gpu:GetRate()
		state.shape = state.entity.particle_emitter_gpu:GetShapeSize()
		EMITTER.Update(layer, p, nil, state)
	end

	-- Along = {from, to} lays a box emitter between two points, its ShapeSize y in parts of the distance
	function EMITTER.Update(layer, p, v, state)
		if v and layer.RateScale then
			state.entity.particle_emitter_gpu:SetRate(state.rate * get(layer.RateScale, p, v))
		end

		if layer.Along then
			local from, to = p[layer.Along[1]], p[layer.Along[2]]
			local length = (to - from):GetLength()
			local along = (to - from) / length
			local shape = state.shape
			state.entity.particle_emitter_gpu:SetShapeSize(Vec3(shape.x, length * shape.y, shape.z))
			local across = UP:GetCross(along)
			local transform = state.entity.transform
			transform:SetPosition((from + to) / 2)

			if across:GetLength() > 1e-3 then
				transform:SetRotation(QuatFromAxis(math.acos(math.clamp(along.y, -1, 1)), across:GetNormalized()))
			end

			return
		end

		local at = p[layer.At or "position"]
		state.entity.transform:SetPosition(Vec3(at.x, at.y, at.z))
	end

	function EMITTER.Remove(layer, p, state)
		vfx.StopEmitter(state.entity, layer.Linger or 2)
	end

	LAYERS.emitter = EMITTER
end

local function get_color(value, p)
	if value == nil then return p.color end

	if type(value) == "string" then return p[value] end

	return value
end

do
	local RIBBON = {}

	function RIBBON.Setup(layer, p, state)
		local config = table.shallow_copy(layer)
		config.Color = get_color(layer.Color, p)
		config.EndColor = layer.EndColor and get_color(layer.EndColor, p)
		config.CoreColor = layer.CoreColor and get_color(layer.CoreColor, p) or nil
		config.ExposureCompensation = layer.ExposureCompensation or vfx.exposure_compensation.trails

		if layer.ScaleBy then config.Strength = config.Strength * p[layer.ScaleBy] end

		state.ribbon = ribbons.Acquire(config)
		state.from, state.to = unpack(layer.Reach or {0, 1})
		state.base, state.tip = Vec3(), Vec3()
	end

	function RIBBON.Update(layer, p, v, state)
		if v.release < 1 then
			if not state.finished then
				state.finished = true
				state.ribbon:Finish()
			end

			return
		end

		local base, tip = p.base, p.tip
		local dx, dy, dz = tip.x - base.x, tip.y - base.y, tip.z - base.z
		state.base:Set(base.x + dx * state.from, base.y + dy * state.from, base.z + dz * state.from)
		state.tip:Set(base.x + dx * state.to, base.y + dy * state.to, base.z + dz * state.to)
		state.ribbon:Push(state.base, state.tip, p.center, layer.Alpha and get(layer.Alpha, p, v) or 1)
	end

	function RIBBON.Remove(layer, p, state)
		if not state.finished then state.ribbon:Finish() end
	end

	LAYERS.blade_ribbon = RIBBON
end

do
	local STREAK = {}

	-- a few around the param instead of one along it, each of its own length and width
	local function make_rays(rays, axis)
		local count = rays.Count
		local spread = math.tan(math.rad(math.min(rays.Cone or 30, 85)))
		local length, width = rays.Length or ONE, rays.Width or ONE
		axis = axis:GetNormalized()
		local across = axis:GetCross(math.abs(axis.y) < 0.99 and UP or Vec3(1, 0, 0)):GetNormalized()
		local up = across:GetCross(axis)
		local made = {}

		for i = 1, type(count) == "table" and math.random(count[1], count[2]) or count do
			local angle = math.randomf(0, math.pi * 2)
			local out = math.sqrt(math.random()) * spread
			made[i] = {
				along = (axis + across * (math.cos(angle) * out) + up * (math.sin(angle) * out)):GetNormalized(),
				length = math.randomf(length[1], length[2]),
				width = math.randomf(width[1], width[2]),
			}
		end

		return made
	end

	function STREAK.Setup(layer, p, state)
		state.batch = sprites.GetBatch(layer.Texture and vfx.GetTexture(layer.Texture), layer.Extra)
		local color = get_color(layer.Color, p)
		state.color = layer.Tint and
			WHITE:GetLerped(layer.Tint, Color(color.r or color[1], color.g or color[2], color.b or color[3], 1)) or
			color

		if layer.Rays then state.rays = make_rays(layer.Rays, p[layer.Along]) end
	end

	local function add(layer, p, v, state, alpha, along, length_scale, width_scale)
		local scale = layer.ScaleBy and p[layer.ScaleBy] or 1
		local brightness = get(layer.Brightness, p, v)
		local position, color = p.position, state.color
		local out = layer.Travel and
			get(layer.Travel, p, v) * scale * length_scale / along:GetLength()
			or
			0
		state.batch:AddStreak(
			position.x + along.x * out,
			position.y + along.y * out + (layer.Lift or 0),
			position.z + along.z * out,
			along.x,
			along.y,
			along.z,
			get(layer.Length, p, v) * scale * length_scale,
			get(layer.Width, p, v) * scale * width_scale,
			(color.r or color[1]) * brightness,
			(color.g or color[2]) * brightness,
			(color.b or color[3]) * brightness,
			alpha
		)
	end

	function STREAK.Update(layer, p, v, state)
		local alpha = get(layer.Alpha, p, v)

		if alpha <= 0.002 then return end

		if state.rays then
			for _, ray in ipairs(state.rays) do
				add(layer, p, v, state, alpha, ray.along, ray.length, ray.width)
			end
		else
			add(layer, p, v, state, alpha, p[layer.Along], 1, 1)
		end
	end

	function STREAK.Remove() end

	LAYERS.streak = STREAK
end

-- a sweep of light in the frame of the clip: its plane holds forward and what Roll turns right into around it, the angle
-- 0 is to the right and 90 forward. Cut lays it along the clip's cut instead, from 180 to 0 the way the blade went. Sparks =
-- {Emitter, PerMeter, When} are thrown off its outer edge as it goes by, that many for every meter
clips.RegisterEvent("Arc", function(entry)
	local arc = entry.Arc
	local sparks = arc.Sparks
	local count = arc.Count or 1
	local jitter = arc.Jitter or {}
	local offset = arc.Offset or {0, 0, 0}
	local speed = arc.Speed
	return function(p)
		if entry.When and not p[entry.When] or p.no_arcs then return end

		local size = (arc.ScaleBy and p[arc.ScaleBy] or 1)
		local forward, right = p.forward, p.right
		local cut = arc.Cut and p.cut

		for i = 1, count do
			local config = table.shallow_copy(arc)
			local scale = size * (1 + math.randomf(-1, 1) * (jitter.Scale or 0))
			local roll = math.rad(
				(
						arc.Roll or
						0
					) + (
						arc.RollStep or
						0
					) * (
						i - 1
					) + math.randomf(-1, 1) * (
						jitter.Roll or
						0
					)
			)
			local pitch = math.rad((arc.Pitch or 0) + math.randomf(-1, 1) * (jitter.Pitch or 0))
			local shift = math.randomf(-1, 1) * (jitter.Angle or 0)

			if cut then
				roll = roll + math.atan2(cut.y, cut.x * right.x + cut.z * right.z)
			end

			local c, s = math.cos(roll), math.sin(roll)
			local across = Vec3(right.x * c, s, right.z * c)
			local normal = across:GetCross(forward)
			local ahead = forward * math.cos(pitch) + normal * math.sin(pitch)
			local spread = jitter.Offset or 0
			local ox, oy, oz = offset[1] * size + math.randomf(-spread, spread),
			offset[2] * size + math.randomf(-spread, spread),
			offset[3] * size + math.randomf(-spread, spread)
			local from = p[arc.At or "position"]
			local position = Vec3(
				from.x + right.x * ox + forward.x * oz,
				from.y + oy + forward.y * oz,
				from.z + right.z * ox + forward.z * oz
			)
			config.Color = get_color(arc.Color, p)
			config.EndColor = arc.EndColor and get_color(arc.EndColor, p)
			config.CoreColor = arc.CoreColor and get_color(arc.CoreColor, p) or nil
			config.ExposureCompensation = arc.ExposureCompensation or vfx.exposure_compensation.trails
			config.From = (arc.From or 170) + shift
			config.To = (arc.To or 10) + shift
			config.Delay = (
					arc.Delay or
					0
				) + (
					arc.DelayStep or
					0
				) * (
					i - 1
				) + math.random() * (
					jitter.Delay or
					0
				)
			config.Spread = (arc.Spread or 0) * size
			local inner, outer = arc.Inner or 0.6, arc.Outer or 1
			config.Inner = type(inner) == "table" and
				{inner[1] * scale, inner[2] * scale} or
				inner * scale
			config.Outer = type(outer) == "table" and
				{outer[1] * scale, outer[2] * scale} or
				outer * scale

			if speed then
				config.Velocity = right * speed[1] + UP * speed[2] + forward * speed[3]
			else
				config.Velocity = nil
			end

			ribbons.Arc(config, position, across, ahead)

			if sparks and (not sparks.When or p[sparks.When]) then
				local radius = type(config.Outer) == "table" and
					(
						config.Outer[1] + config.Outer[2]
					) / 2 or
					config.Outer
				local from, to = math.rad(config.From), math.rad(config.To)
				emitter_data.Burst(
					sparks.Emitter,
					position,
					normal,
					math.ceil(math.abs(to - from) * radius * sparks.PerMeter),
					nil,
					config.Velocity,
					{
						Right = across,
						Up = ahead,
						From = from,
						To = to,
						Radius = radius,
						Width = 0.12,
						Spread = config.Spread,
						Start = system.GetElapsedTime() + config.Delay,
						Time = config.Time or 0.1,
					}
				)
			end
		end
	end
end)

clips.RegisterEvent("Field", function(entry)
	return function(p)
		if entry.When and not p[entry.When] then return end

		local config = table.shallow_copy(entry.Field)
		config.Position = p[entry.At or "position"]
		local scale = entry.ScaleBy and p[entry.ScaleBy] or 1

		for _, key in ipairs{"Ring", "Zoom", "Blur", "Aberration", "Haze"} do
			if config[key] then config[key] = config[key] * scale end
		end

		screen_fields.Add(config)
	end
end)

clips.RegisterEvent("Corrupt", function(entry)
	return function(p)
		local config = table.shallow_copy(entry.Corrupt)
		config.Position = p[entry.At or "position"]
		corruption.Add(config)
	end
end)

function clips.FollowEntity(p)
	if p.entity:IsValid() then
		local position = p.entity.transform:GetPosition()
		p.position:Set(position.x, position.y, position.z)
	end
end

local function make_burst_event(key, count, direction)
	return function(p)
		vfx.Burst(key, p.position, p[direction], count)
	end
end

local function make_emitter_event(key, entry)
	local count, direction, when, inputs_map = entry.Count, entry.Direction, entry.When, entry.Inputs
	local side, tint = entry.Side, entry.Tint
	local at = entry.At or "position"
	local get_count = type(count) == "string" and compile(count, "p")
	return function(p)
		if when and not p[when] then return end

		local count = get_count and math.floor(get_count(p)) or count
		local inputs

		if inputs_map then
			inputs = {}

			for input_name, param in pairs(inputs_map) do
				inputs[input_name] = p[param]
			end
		end

		emitter_data.Burst(
			key,
			p[at],
			p[direction],
			count,
			inputs,
			nil,
			nil,
			side and p[side],
			tint and p[tint]
		)
	end
end

local function make_debris_event(key, count, direction)
	return function(p)
		vfx.Debris(key, p.position, p[direction], count)
	end
end

local function make_flash_event(entry)
	local lumen = compile(tostring(entry.Lumen), "p")
	local time = compile(tostring(entry.Time), "p")
	local ox, oy, oz = unpack(entry.Offset or {0, 0, 0})
	local normal_offset = entry.NormalOffset or 0
	local color = entry.Color or "color"
	local temp = Vec3()
	return function(p)
		local normal = p.normal
		temp:Set(
			p.position.x + ox + normal.x * normal_offset,
			p.position.y + oy + normal.y * normal_offset,
			p.position.z + oz + normal.z * normal_offset
		)
		vfx.Flash(temp, p[color], lumen(p), time(p))
	end
end

local function resolve_script(name)
	return clips.Scripts[name] or error("unknown clip script " .. tostring(name))
end

-- compiles the expressions in spec in place
local function make_track(spec)
	if type(spec) == "string" then
		spec = compile(spec, "f")
	elseif type(spec) == "table" then
		for _, entry in ipairs(spec) do
			if clips.IsExpression(entry[3]) then entry[3] = compile(entry[3], "f") end
		end
	end

	return track.New(spec)
end

-- a track as it is in the file, to look at its values. Errors if it is not valid
function clips.CompileTrack(spec)
	return make_track(type(spec) == "table" and table.copy(spec) or spec)
end

function clips.Define(name, source)
	clips.Source[name] = source
	local definition = table.copy(source)

	if definition.Loop then definition.Duration = math.huge end

	local tracks = {}
	local names = {}

	for key, spec in pairs(definition.Tracks or {}) do
		tracks[#tracks + 1] = make_track(spec)
		names[#names + 1] = key
	end

	local events = {}

	for key, properties in pairs(definition.Bursts or {}) do
		vfx.DefineBurst(key, properties)
	end

	for key, debris in pairs(definition.Debris or {}) do
		vfx.DefineDebris(
			key,
			data_files.Realize(table.copy(debris.Material)),
			data_files.Realize(table.copy(debris.Emitter))
		)
	end

	for i, entry in ipairs(definition.Events or {}) do
		if entry.Emitter then
			local key = entry.Emitter

			if type(key) == "table" then
				emitter_data.Set(name .. ":event" .. i, key)
				key = name .. ":event" .. i
			end

			entry = {entry[1], make_emitter_event(key, entry)}
		elseif entry.Debris then
			entry = {entry[1], make_debris_event(entry.Debris, entry.Count, entry.Direction)}
		elseif entry.Burst then
			entry = {entry[1], make_burst_event(entry.Burst, entry.Count, entry.Direction)}
		elseif entry.Flash then
			entry = {entry[1], make_flash_event(entry)}
		elseif entry.Call then
			entry = {entry[1], resolve_script(entry.Call).Event}
		else
			for key, make in pairs(clips.EventTypes) do
				if entry[key] then
					entry = {entry[1], make(entry)}

					break
				end
			end
		end

		events[i] = entry
	end

	table.sort(events, function(a, b)
		return a[1] < b[1]
	end)

	for i, layer in ipairs(definition.Layers or {}) do
		if layer.Type == "emitter" then
			layer.emitter_key = layer.Emitter

			if type(layer.Emitter) == "table" then
				layer.emitter_key = name .. ":layer" .. i
				emitter_data.Set(layer.emitter_key, layer.Emitter)
			end
		end

		layer.type = LAYERS[layer.Type or
			"custom"] or
			error("unknown layer type " .. tostring(layer.Type))

		if layer.Script then
			for key, value in pairs(resolve_script(layer.Script)) do
				layer[key] = value
			end
		end

		for _, key in ipairs(EXPRESSION_KEYS) do
			if clips.IsExpression(layer[key]) then
				layer[key] = compile(layer[key], "p, v")
			end
		end
	end

	local follow = definition.Follow

	if type(follow) == "string" then follow = resolve_script(follow).Follow end

	definitions[name] = {
		Duration = definition.Duration,
		Follow = follow,
		EndWithEntity = definition.EndWithEntity,
		Layers = definition.Layers or {},
		events = events,
		tracks = tracks,
		names = names,
	}
end

local CLIP = {}
CLIP.__index = CLIP

function CLIP:FireEvents(f)
	local events = self.definition.events
	local i = self.next_event

	while events[i] and events[i][1] <= f do
		events[i][2](self.params)
		i = i + 1
	end

	self.next_event = i
end

function CLIP:Update(f, dt)
	local definition = self.definition
	local p = self.params

	if definition.EndWithEntity and not p.entity:IsValid() then return false end

	if definition.Follow then definition.Follow(p) end

	local v = self.values
	local tracks, names = definition.tracks, definition.names

	for i = 1, #tracks do
		v[names[i]] = tracks[i]:Get(f)
	end

	if self.manual then self.time = self.time + dt end

	if self.release_duration then
		self.release_elapsed = self.release_elapsed + dt
		v.release = 1 - self.release_elapsed / self.release_duration

		if v.release <= 0 then return false end
	else
		v.release = 1
	end

	v.f = f
	v.time = self.time
	self:FireEvents(f)
	local layers, states = definition.Layers, self.states

	for i = 1, #layers do
		local layer = layers[i]
		local state = states[i]

		if state then layer.type.Update(layer, p, v, state, dt) end
	end

	return true
end

function CLIP:End(duration)
	self.release_duration = duration
	self.release_elapsed = 0
end

function CLIP:Stop()
	self.duration = 0
end

function CLIP:Remove()
	local layers, states = self.definition.Layers, self.states

	for i = 1, #layers do
		if states[i] then layers[i].type.Remove(layers[i], self.params, states[i]) end
	end
end

function clips.Play(name, params, manual)
	local definition = definitions[name] or error("unknown clip " .. name)
	params.duration = params.duration or definition.Duration
	params.normal = params.normal or UP
	local self = setmetatable(
		{
			definition = definition,
			params = params,
			values = {},
			states = {},
			next_event = 1,
			time = 0,
			manual = manual,
		},
		CLIP
	)
	local layers = definition.Layers

	for i = 1, #layers do
		local layer = layers[i]

		if not layer.When or params[layer.When] then
			self.states[i] = {}
			layer.type.Setup(layer, params, self.states[i])
		end
	end

	self:FireEvents(0)
	self.duration = params.duration

	if not manual then vfx.AddTimed(self) end

	return self
end

return clips
