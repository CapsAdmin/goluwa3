local Vec3 = import("goluwa/structs/vec3.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local media = {}
media.MOLECULAR_SCATTERING = Vec3(0.00114, 0.00191, 0.00454)
media.PARTICLE_PHASE_G = 0.92

local function water(absorption, scattering)
	return {
		Absorption = absorption,
		Scattering = scattering,
		Molecular = media.MOLECULAR_SCATTERING,
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = media.PARTICLE_PHASE_G,
		IOR = 1.333,
		AbbeNumber = 55.8,
	}
end

media.presets = {
	ice = {
		Absorption = Vec3(0.19, 0.058, 0.012),
		Scattering = Vec3(1, 1, 1),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(150, 150, 150),
		PhaseG = 0.8,
		IOR = 1.31,
		AbbeNumber = 55.8,
		Skin = {
			tint_ratio = {1.0, 0.7, 0.55},
			deep_color = {0.02, 0.21, 0.71},
			porous_color = {0.92, 0.96, 1.0},
		},
	},
	cloud = {
		Absorption = Vec3(0.0001, 0.0001, 0.0001),
		Scattering = Vec3(1, 1, 1),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.8,
		PhaseBackG = -0.25,
		PhaseBackShare = 0.25,
		IOR = 1.33,
		AbbeNumber = 55.8,
	},
	fog = {
		Absorption = Vec3(0, 0, 0),
		Scattering = Vec3(1, 1, 1),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.6,
		IOR = 1.0003,
		AbbeNumber = 0,
	},
	smoke = {
		Absorption = Vec3(0.55, 0.55, 0.6),
		Scattering = Vec3(0.45, 0.45, 0.4),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.4,
		IOR = 1.0003,
		AbbeNumber = 0,
	},
	dust = {
		Absorption = Vec3(0.08, 0.14, 0.32),
		Scattering = Vec3(0.7, 0.55, 0.4),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.65,
		IOR = 1.0003,
		AbbeNumber = 0,
	},
	poison = {
		Absorption = Vec3(0.3, 0.07, 0.95),
		Scattering = Vec3(0.35, 0.45, 0.25),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.5,
		IOR = 1.0003,
		AbbeNumber = 0,
	},
	steam = {
		Absorption = Vec3(0.01, 0.01, 0.01),
		Scattering = Vec3(1, 1, 1),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.5,
		IOR = 1.0003,
		AbbeNumber = 0,
	},
	rain = {
		Absorption = Vec3(0, 0, 0),
		Scattering = Vec3(1, 1, 1),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.81,
		IOR = 1.333,
		AbbeNumber = 55.8,
	},
	snow = {
		Absorption = Vec3(0, 0, 0),
		Scattering = Vec3(1, 1, 1),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		-- a flake is a clump of crystals that scatters light many times inside, so it reflects like a matte sphere
		PhaseG = -0.44,
		IOR = 1.31,
		AbbeNumber = 55.8,
	},
	effects = {
		Absorption = Vec3(0, 0, 0),
		Scattering = Vec3(1, 1, 1),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.3,
		IOR = 1.0003,
		AbbeNumber = 0,
	},
	conditions = {
		Absorption = Vec3(0, 0, 0),
		Scattering = Vec3(1, 1, 1),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.35,
		IOR = 1.0003,
		AbbeNumber = 0,
	},
	leaf = {
		Absorption = Vec3(7000, 1800, 8000),
		Scattering = Vec3(3000, 3000, 3000),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.6,
		IOR = 1.4,
		AbbeNumber = 0,
	},
	fabric = {
		Absorption = Vec3(500, 500, 500),
		Scattering = Vec3(8000, 8000, 8000),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.3,
		IOR = 1.5,
		AbbeNumber = 0,
	},
	flame = {
		Absorption = Vec3(2.78, 2.78, 2.78),
		Scattering = Vec3(0, 0, 0),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0,
		IOR = 1.0003,
		AbbeNumber = 0,
	},
	charcoal = {
		Absorption = Vec3(9200, 9800, 10300),
		Scattering = Vec3(2000, 2000, 2000),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.5,
		IOR = 1.5,
		AbbeNumber = 0,
	},
	ash = {
		Absorption = Vec3(1320, 1417, 1536),
		Scattering = Vec3(3000, 3000, 3000),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.3,
		IOR = 1.5,
		AbbeNumber = 0,
	},
	skin = {
		Absorption = Vec3(32, 170, 480),
		Scattering = Vec3(3700, 4400, 5050),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.8,
		IOR = 1.4,
		AbbeNumber = 0,
	},
	marble = {
		Absorption = Vec3(2.1, 4.1, 7.1),
		Scattering = Vec3(10950, 13100, 15000),
		Molecular = Vec3(0, 0, 0),
		PorousScattering = Vec3(0, 0, 0),
		PhaseG = 0.8,
		IOR = 1.5,
		AbbeNumber = 0,
	},
	ocean = water(Vec3(0.45, 0.065, 0.021), Vec3(0.030, 0.034, 0.042)),
	open_ocean = water(Vec3(0.46, 0.072, 0.051), Vec3(0.126, 0.142, 0.174)),
	temperate_sea = water(Vec3(0.47, 0.089, 0.137), Vec3(0.342, 0.386, 0.472)),
	tropical = water(Vec3(0.42, 0.058, 0.024), Vec3(0.064, 0.072, 0.088)),
	coastal = water(Vec3(0.5, 0.1, 0.13), Vec3(0.09, 0.13, 0.11)),
	lake = water(Vec3(0.5, 0.11, 0.19), Vec3(0.025, 0.035, 0.03)),
	pond = water(Vec3(0.95, 0.42, 0.85), Vec3(0.3, 0.42, 0.24)),
	swamp = water(Vec3(0.9, 1.4, 2.6), Vec3(0.32, 0.22, 0.08)),
	glacial = water(Vec3(0.48, 0.075, 0.07), Vec3(0.55, 0.7, 0.78)),
	pool = water(Vec3(0.34, 0.052, 0.016), Vec3(0.003, 0.003, 0.003)),
}
local EMPTY_SKIN = {tint_ratio = {0, 0, 0}, deep_color = {0, 0, 0}, porous_color = {0, 0, 0}}
media.MAX_SLOTS = 255
media.SLOT_STRIDE = 6
media.TERRAIN_MEDIUM = "ice"
media.slots = {}
media.generation = 0
local slot_ids = {}

do
	local absorbing = {}

	function media.GetAbsorbing(color, distance)
		local key = string.format("absorbing_%.6f_%.6f_%.6f_%.6f", color[1], color[2], color[3], distance)

		if not absorbing[key] then
			absorbing[key] = true
			media.presets[key] = {
				Absorption = Vec3(
					-math.log(color[1]) / distance,
					-math.log(color[2]) / distance,
					-math.log(color[3]) / distance
				),
				Scattering = Vec3(0, 0, 0),
				Molecular = Vec3(0, 0, 0),
				PorousScattering = Vec3(0, 0, 0),
				PhaseG = 0,
				IOR = 1.5,
				AbbeNumber = 0,
			}
		end

		return key
	end
end

function media.Acquire(name, density)
	assert(media.presets[name], "unknown medium " .. tostring(name))
	assert(density > 0, "medium density must be above 0")
	local key = name .. "@" .. density
	local id = slot_ids[key]

	if id then return id end

	id = #media.slots + 1
	assert(id <= media.MAX_SLOTS, "too many media in use")
	media.slots[id] = {name = name, density = density, key = key}
	slot_ids[key] = id
	media.generation = media.generation + 1
	return id
end

function media.SetDensity(id, density)
	local slot = media.slots[id]
	assert(density > 0, "medium density must be above 0")
	slot_ids[slot.key] = nil
	slot.density = density
	slot.key = slot.name .. "@" .. density
	slot_ids[slot.key] = id
	media.generation = media.generation + 1
end

function media.WriteSlots(out)
	for id, slot in ipairs(media.slots) do
		local preset = media.presets[slot.name]
		local skin = preset.Skin or EMPTY_SKIN
		local density = slot.density
		local base = id * media.SLOT_STRIDE
		local extinction = out[base]
		extinction[0] = preset.Absorption.x * density
		extinction[1] = preset.Absorption.y * density
		extinction[2] = preset.Absorption.z * density
		extinction[3] = density
		local scattering = out[base + 1]
		scattering[0] = preset.Scattering.x * density
		scattering[1] = preset.Scattering.y * density
		scattering[2] = preset.Scattering.z * density
		scattering[3] = preset.PhaseG
		local porous_scattering = out[base + 2]
		porous_scattering[0] = preset.PorousScattering.x * density
		porous_scattering[1] = preset.PorousScattering.y * density
		porous_scattering[2] = preset.PorousScattering.z * density
		local tint = out[base + 3]
		tint[0], tint[1], tint[2] = skin.tint_ratio[1], skin.tint_ratio[2], skin.tint_ratio[3]
		local deep = out[base + 4]
		deep[0], deep[1], deep[2] = skin.deep_color[1], skin.deep_color[2], skin.deep_color[3]
		local porous = out[base + 5]
		porous[0], porous[1], porous[2] = skin.porous_color[1], skin.porous_color[2], skin.porous_color[3]
	end
end

function media.Define(absorption, scattering)
	local name = string.format(
		"custom:%.5f,%.5f,%.5f:%.5f,%.5f,%.5f",
		absorption.x,
		absorption.y,
		absorption.z,
		scattering.x,
		scattering.y,
		scattering.z
	)
	media.presets[name] = water(absorption, scattering)
	return name
end

setmetatable(
	media.presets,
	{
		__index = function(presets, name)
			if type(name) ~= "string" or name:sub(1, 7) ~= "custom:" then return nil end

			local numbers = {}

			for number in name:gmatch("[-%d.e]+") do
				numbers[#numbers + 1] = tonumber(number)
			end

			assert(#numbers == 6, "malformed custom medium " .. name)
			local preset = water(
				Vec3(numbers[1], numbers[2], numbers[3]),
				Vec3(numbers[4], numbers[5], numbers[6])
			)
			rawset(presets, name, preset)
			return preset
		end,
	}
)

function media.GetTint(name)
	local preset = media.presets[name]
	local total = preset.Absorption + preset.Scattering
	return total / ((total.x + total.y + total.z) / 3)
end

function media.GetAlbedo(name)
	local preset = media.presets[name]
	local total = preset.Absorption + preset.Scattering
	return Vec3(preset.Scattering.x / total.x, preset.Scattering.y / total.y, preset.Scattering.z / total.z)
end

local function get_diffusion_length(name, density)
	local preset = media.presets[name]
	local reduced = preset.Scattering * (1 - preset.PhaseG) * density
	local absorption = preset.Absorption * density
	return Vec3(
			1 / math.sqrt(3 * absorption.x * (absorption.x + reduced.x)),
			1 / math.sqrt(3 * absorption.y * (absorption.y + reduced.y)),
			1 / math.sqrt(3 * absorption.z * (absorption.z + reduced.z))
		) * 1000
end

local function luminance(color)
	return 0.2126 * color.x + 0.7152 * color.y + 0.0722 * color.z
end

-- the subsurface pass takes the relative per channel scatter distance as a tint and the mean distance as a radius where 1 is the distance of skin
function media.GetSubsurface(name, density)
	local length = get_diffusion_length(name, density)
	local reference = luminance(get_diffusion_length("skin", 1))
	local mean = luminance(length)
	return length / mean, mean / reference
end

function media.GetF0(name)
	local ior = media.presets[name].IOR
	return ((ior - 1) / (ior + 1)) ^ 2
end

-- a thin sheet of the medium: the transmitted tint, the transmitted fraction and the chance that the light scattered inside
function media.GetTransmission(name, thickness)
	local preset = media.presets[name]
	local attenuation = preset.Absorption + preset.Scattering * (1 - preset.PhaseG)
	local transmitted = Vec3(
		math.exp(-attenuation.x * thickness),
		math.exp(-attenuation.y * thickness),
		math.exp(-attenuation.z * thickness)
	)
	local amount = luminance(transmitted)
	local mean_scattering = (preset.Scattering.x + preset.Scattering.y + preset.Scattering.z) / 3
	return transmitted / amount, amount, 1 - math.exp(-mean_scattering * thickness)
end

function media.GetOpacity(name, thickness)
	local preset = media.presets[name]
	local total = preset.Absorption + preset.Scattering
	return 1 - math.exp(-(total.x + total.y + total.z) / 3 * thickness)
end

function media.GetExtinction(name)
	local preset = media.presets[name]
	return preset.Absorption + preset.Molecular + preset.Scattering
end

function media.MediumFromFog(color, extinction, albedo_scale)
	local brightest = math.max(color.x, color.y, color.z, 1e-4)
	local absorption = Vec3()
	local scattering = Vec3()

	for _, c in ipairs({"x", "y", "z"}) do
		local channel_extinction = extinction * math.lerp(color[c] / brightest, 1.8, 0.7)
		scattering[c] = channel_extinction * math.clamp(color[c] * albedo_scale, 0.005, 0.9)
		absorption[c] = channel_extinction - scattering[c]
	end

	return absorption, scattering
end

function media.MediumFromColor(color, extinction, albedo)
	assert(extinction > 0, "medium extinction must be above zero")
	local brightest = math.max(color.x, color.y, color.z)
	assert(brightest > 0, "medium color must not be black")
	local scattering = color / brightest * extinction * albedo
	return Vec3(extinction, extinction, extinction) - scattering, scattering
end

function media.GetTransmissionPhaseGLSL()
	return glsl_common.GetPhaseGLSL() .. [[
		#ifndef MEDIA_TRANSMISSION_PHASE
		#define MEDIA_TRANSMISSION_PHASE
		float transmission_phase(float3 V, float3 L, float cos_incidence, float scattering) {
			const float g = ]] .. string.format("%.4f", media.presets.leaf.PhaseG) .. [[;
			float henyey_greenstein = phase_henyey_greenstein(-dot(V, L), g);
			float c = saturate(cos_incidence);
			float lobe_flux = 0.37707 + c * (0.58701 + c * (0.57085 + c * (-0.29538 + c * 0.06498)));
			return lerp(1.0 / PI, 2.0 * henyey_greenstein / lobe_flux, scattering);
		}
		#endif
	]]
end

return media
