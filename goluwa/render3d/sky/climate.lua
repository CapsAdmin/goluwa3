local event = import("goluwa/event.lua")
local commands = import("goluwa/cli/commands.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local clouds = import("goluwa/render3d/sky/clouds.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local climate = {}
climate.BLEND_TIME = 2
climate.DEFAULTS = {
	clouds = {},
	rain = 0,
	snow = 0,
	wetness = 0,
	puddles = 0,
	snow_depth = 0,
	temperature = 15,
	wind = atmosphere.DEFAULT_WIND,
	aerosol_visibility = atmosphere.DEFAULT_AEROSOL_VISIBILITY,
	ground_fog_visibility = atmosphere.DEFAULT_GROUND_FOG_VISIBILITY,
	aerosol_angstrom = atmosphere.DEFAULT_AEROSOL.angstrom,
	aerosol_albedo = atmosphere.DEFAULT_AEROSOL.albedo,
	aerosol_g = atmosphere.DEFAULT_AEROSOL.g,
	aerosol_height = atmosphere.DEFAULT_AEROSOL.scale_height,
}
climate.presets = {
	clear = {
		aerosol_visibility = atmosphere.DEFAULT_AEROSOL_VISIBILITY,
		ground_fog_visibility = atmosphere.DEFAULT_GROUND_FOG_VISIBILITY,
	},
	haze = {
		aerosol_visibility = 12000,
		ground_fog_visibility = 60000,
	},
	hanoi = {
		aerosol_visibility = 3000,
		ground_fog_visibility = 20000,
		aerosol_angstrom = 1.8,
		aerosol_albedo = 0.88,
		aerosol_g = 0.62,
		aerosol_height = 0.7,
	},
	fog = {
		aerosol_visibility = atmosphere.DEFAULT_AEROSOL_VISIBILITY,
		ground_fog_visibility = 300,
	},
	fair = {
		clouds = {
			{
				name = "low",
				bottom = 1300,
				thickness = 900,
				coverage = 0.3,
				density = 0.06,
				type = 1,
				shape_scale = 3500,
				detail_scale = 250,
				base_variation = 150,
			},
		},
	},
	cumulus = {
		clouds = {
			{
				name = "low",
				bottom = 1400,
				thickness = 2000,
				coverage = 0.42,
				density = 0.07,
				type = 1,
				detail_scale = 250,
				base_variation = 200,
			},
			{
				name = "high",
				bottom = 9000,
				thickness = 400,
				coverage = 0.35,
				density = 0.25,
				flat = true,
				weather_scale = 30000,
				shape_scale = 6000,
				wind_scale = 6,
			},
		},
	},
	congestus = {
		clouds = {
			{
				name = "low",
				bottom = 1200,
				thickness = 4500,
				coverage = 0.5,
				density = 0.08,
				type = 1,
				erosion = 0.3,
				shape_scale = 7000,
				detail_scale = 300,
				weather_scale = 50000,
				base_variation = 250,
			},
		},
	},
	stratocumulus = {
		clouds = {
			{
				name = "low",
				bottom = 900,
				thickness = 700,
				coverage = 0.72,
				density = 0.045,
				type = 0.5,
				shape_scale = 2500,
				detail_scale = 250,
				variation = 0.35,
				base_variation = 60,
			},
		},
	},
	altocumulus = {
		clouds = {
			{
				name = "mid",
				bottom = 4200,
				thickness = 500,
				coverage = 0.55,
				density = 0.04,
				type = 0.6,
				shape_scale = 1400,
				detail_scale = 150,
				erosion = 0.5,
				wind_scale = 4,
			},
			{
				name = "high",
				bottom = 9500,
				thickness = 400,
				coverage = 0.3,
				density = 0.2,
				flat = true,
				wind_scale = 6,
			},
		},
	},
	altostratus = {
		clouds = {
			{
				name = "mid",
				bottom = 3500,
				thickness = 1500,
				coverage = 0.97,
				density = 0.004,
				type = 0,
				shape_scale = 8000,
				variation = 0.25,
				wind_scale = 4,
			},
		},
	},
	overcast = {
		clouds = {
			{
				name = "low",
				bottom = 600,
				thickness = 900,
				coverage = 1,
				density = 0.03,
				type = 0.15,
				shape_scale = 4000,
				detail_scale = 300,
				variation = 0.3,
			},
		},
	},
	rain = {
		clouds = {
			{
				name = "low",
				bottom = 500,
				thickness = 3000,
				coverage = 1,
				density = 0.05,
				type = 0.2,
				shape_scale = 6000,
				erosion = 0.5,
				variation = 0.3,
			},
		},
		rain = 4,
		wetness = 1,
		puddles = 0.5,
	},
	storm = {
		clouds = {
			{
				name = "low",
				bottom = 700,
				thickness = 700,
				coverage = 0.6,
				density = 0.05,
				type = 0.4,
				shape_scale = 2500,
				erosion = 0.6,
				wind_scale = 3,
			},
			{
				name = "tower",
				bottom = 1000,
				thickness = 10000,
				coverage = 0.45,
				density = 0.1,
				type = 1,
				anvil = 1,
				shape_scale = 6000,
				detail_scale = 400,
				weather_scale = 60000,
				erosion = 0.5,
				variation = 0.8,
				wind_scale = 1.5,
				base_variation = 200,
			},
		},
		rain = 20,
		wetness = 1,
		puddles = 0.9,
	},
	snow = {
		clouds = {
			{
				name = "low",
				bottom = 500,
				thickness = 2000,
				coverage = 1,
				density = 0.04,
				type = 0.2,
				shape_scale = 6000,
				erosion = 0.5,
				variation = 0.3,
			},
		},
		snow = 1,
		snow_depth = 0.1,
		temperature = -5,
	},
	cirrus = {
		clouds = {
			{
				name = "high",
				bottom = 9000,
				thickness = 400,
				coverage = 0.6,
				density = 0.5,
				flat = true,
				weather_scale = 30000,
				shape_scale = 6000,
				wind_scale = 6,
			},
		},
	},
	cirrostratus = {
		clouds = {
			{
				name = "high",
				bottom = 8500,
				thickness = 400,
				coverage = 1,
				density = 0.2,
				flat = true,
				weather_scale = 40000,
				shape_scale = 8000,
				variation = 0.15,
				wind_scale = 6,
			},
		},
	},
	mixed = {
		clouds = {
			{
				name = "low",
				bottom = 1400,
				thickness = 1500,
				coverage = 0.35,
				density = 0.07,
				type = 1,
				base_variation = 150,
			},
			{
				name = "mid",
				bottom = 4500,
				thickness = 500,
				coverage = 0.4,
				density = 0.035,
				type = 0.6,
				shape_scale = 1600,
				detail_scale = 150,
				wind_scale = 4,
			},
			{
				name = "high",
				bottom = 9500,
				thickness = 400,
				coverage = 0.45,
				density = 0.25,
				flat = true,
				wind_scale = 6,
			},
		},
	},
	windy = {
		wind = Vec3(1, 0, 0.35):GetNormalized() * 4,
		clouds = {
			{
				name = "low",
				bottom = 1300,
				thickness = 1400,
				coverage = 0.4,
				density = 0.06,
				type = 0.8,
				erosion = 0.5,
				detail_scale = 250,
				base_variation = 150,
				wind_scale = 4,
			},
			{
				name = "mid",
				bottom = 4800,
				thickness = 500,
				coverage = 0.4,
				density = 0.035,
				type = 0.6,
				shape_scale = 2000,
				detail_scale = 150,
				wind_scale = 6,
			},
		},
	},
}
climate.preset = nil
climate.from = nil
climate.to = nil
climate.blend_time = 0
climate.blend_elapsed = 0

function climate.GetCoverPreset(cover)
	if cover <= 0 then return {} end

	local spread = math.smoothstep(0.5, 1, cover)
	return {
		clouds = {
			{
				name = "low",
				bottom = math.lerp(spread, 1400, 700),
				thickness = math.lerp(cover, 900, 1400),
				coverage = cover,
				density = math.lerp(spread, 0.07, 0.035),
				type = math.lerp(spread, 1, 0.2),
				shape_scale = math.lerp(spread, 4000, 3500),
				variation = math.lerp(spread, 0.5, 0.3),
				base_variation = math.lerp(spread, 150, 50),
			},
		},
	}
end

local function fill_layers(list)
	local out = {}

	for i, params in ipairs(list) do
		local layer = {}

		for k, v in pairs(clouds.LAYER_DEFAULTS) do
			layer[k] = v
		end

		for k, v in pairs(params) do
			if clouds.LAYER_DEFAULTS[k] == nil then
				error("unknown cloud layer field " .. tostring(k), 4)
			end

			layer[k] = v
		end

		layer.name = layer.name or "#" .. i
		out[i] = layer
	end

	return out
end

local function get_state()
	local layers = {}

	for i, layer in ipairs(weather.GetCloudLayers()) do
		layers[i] = {}

		for k in pairs(clouds.LAYER_DEFAULTS) do
			layers[i][k] = layer[k]
		end
	end

	local aerosol = weather.GetAerosol()
	return {
		clouds = fill_layers(layers),
		aerosol_angstrom = aerosol.angstrom,
		aerosol_albedo = aerosol.albedo,
		aerosol_g = aerosol.g,
		aerosol_height = aerosol.scale_height,
		rain = weather.GetRain(),
		snow = weather.GetSnow(),
		wetness = weather.GetWetness(),
		puddles = weather.GetPuddles(),
		snow_depth = weather.GetSnowDepth(),
		temperature = weather.GetTemperature(),
		aerosol_visibility = weather.GetAerosolVisibility(),
		ground_fog_visibility = weather.GetGroundFogVisibility(),
		wind = weather.GetWind():Copy(),
	}
end

do
	local function differs(a, b)
		if type(a) == "number" and type(b) == "number" then
			return math.abs(a - b) > 1e-9 * math.max(1, math.abs(a), math.abs(b))
		end

		return a ~= b
	end

	function climate.Capture()
		local state = get_state()
		local out = {}

		for key, default in pairs(climate.DEFAULTS) do
			if key == "clouds" then
				for i, layer in ipairs(state.clouds) do
					out.clouds = out.clouds or {}
					out.clouds[i] = {name = layer.name}

					for field, default_value in pairs(clouds.LAYER_DEFAULTS) do
						if field ~= "name" and differs(layer[field], default_value) then
							out.clouds[i][field] = layer[field]
						end
					end
				end
			elseif differs(state[key], default) then
				out[key] = state[key]
			end
		end

		return out
	end
end

local function resolve(preset)
	if type(preset) == "string" then
		preset = climate.presets[preset] or error("unknown climate preset " .. preset, 3)
	end

	local state = {}

	for k, v in pairs(preset) do
		local default = climate.DEFAULTS[k]

		if default == nil then error("unknown climate field " .. tostring(k), 3) end

		if type(v) ~= type(default) or getmetatable(v) ~= getmetatable(default) then
			error(
				(
					"climate field %s is a %s, expected the type of %s"
				):format(k, type(v), tostring(default)),
				3
			)
		end
	end

	for k, v in pairs(climate.DEFAULTS) do
		if preset[k] ~= nil then state[k] = preset[k] else state[k] = v end
	end

	state.clouds = fill_layers(state.clouds)
	return state
end

local function blend_layers(a, b, t)
	local out = {}
	local matched = {}

	for _, from in ipairs(a) do
		matched[from.name] = from
	end

	for _, to in ipairs(b) do
		local from = matched[to.name]
		local layer = table.copy(to)

		if from then
			matched[to.name] = nil

			if from.flat ~= to.flat then
				error("cloud layer " .. to.name .. " is flat on only one side of the blend", 3)
			end

			for k, v in pairs(to) do
				if type(v) == "number" then layer[k] = math.lerp(t, from[k], v) end
			end
		else
			layer.coverage = layer.coverage * t
		end

		if layer.coverage > 0 then list.insert(out, layer) end
	end

	for _, from in ipairs(a) do
		if matched[from.name] and t < 1 then
			local layer = table.copy(from)
			layer.coverage = layer.coverage * (1 - t)

			if layer.coverage > 0 then list.insert(out, layer) end
		end
	end

	return out
end

local function apply(a, b, t)
	weather.SetRain(math.lerp(t, a.rain, b.rain))
	weather.SetSnow(math.lerp(t, a.snow, b.snow))
	weather.SetWetness(math.lerp(t, a.wetness, b.wetness))
	weather.SetPuddles(math.lerp(t, a.puddles, b.puddles))
	weather.SetSnowDepth(math.lerp(t, a.snow_depth, b.snow_depth))
	weather.SetTemperature(math.lerp(t, a.temperature, b.temperature))
	weather.SetAerosolVisibility(1 / math.lerp(t, 1 / a.aerosol_visibility, 1 / b.aerosol_visibility))
	weather.SetAerosol{
		angstrom = math.lerp(t, a.aerosol_angstrom, b.aerosol_angstrom),
		albedo = math.lerp(t, a.aerosol_albedo, b.aerosol_albedo),
		g = math.lerp(t, a.aerosol_g, b.aerosol_g),
		scale_height = math.lerp(t, a.aerosol_height, b.aerosol_height),
	}
	weather.SetGroundFogVisibility(1 / math.lerp(t, 1 / a.ground_fog_visibility, 1 / b.ground_fog_visibility))
	weather.SetWind(a.wind:GetLerped(t, b.wind))
	weather.SetCloudLayers(blend_layers(a.clouds, b.clouds, t))
end

local function update(dt)
	climate.blend_elapsed = climate.blend_elapsed + dt
	local t = climate.blend_time > 0 and
		math.min(climate.blend_elapsed / climate.blend_time, 1) or
		1
	apply(climate.from, climate.to, math.smoothstep(0, 1, t))

	if t >= 1 then
		climate.from = nil
		climate.to = nil
		event.RemoveListener("Update", "climate")
	end
end

function climate.SetPreset(preset, seconds)
	climate.preset = preset
	climate.from = get_state()
	climate.to = resolve(preset)
	climate.blend_time = seconds or climate.BLEND_TIME
	climate.blend_elapsed = 0

	if climate.blend_time <= 0 then
		update(0)
	else
		event.AddListener("Update", "climate", update)
	end
end

function climate.GetPreset()
	return climate.preset
end

function climate.IsBlending()
	return climate.from ~= nil
end

function climate.Stop()
	climate.preset = nil
	climate.from = nil
	climate.to = nil
	event.RemoveListener("Update", "climate")
end

function climate.Blend(a, b, t)
	climate.Stop()
	apply(resolve(a), resolve(b), t)
end

commands.Add("climate=string", function(name)
	climate.SetPreset(name)
end)

commands.Add("cloud_cover=number", function(cover)
	climate.SetPreset(climate.GetCoverPreset(cover))
end)

return climate
