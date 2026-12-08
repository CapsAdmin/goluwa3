local ffi = require("ffi")
local Texture = import("goluwa/render/texture.lua")
local rain_phase = {}
rain_phase.ENTRIES = 1024
rain_phase.ORDERS = 6
rain_phase.IMPACT_SAMPLES = 40000
rain_phase.HISTOGRAM_BINS = 2880
-- the sun disc (0.53 degrees across) and the spread of drop sizes and shapes about the geometric optics caustics
rain_phase.BLUR_DEGREES = 0.3

function rain_phase.GetWaterIndex(wavelength_nm)
	local l = wavelength_nm
	return 1.31405 + 15.868 / l - 4382 / (l * l) + 1.1455e6 / (l * l * l)
end

-- the scattering phase function (per steradian, over scattering angle 0..pi in HISTOGRAM_BINS bins) of a large water
-- sphere by geometric optics: reflection, transmission and the rays leaving after 1 to ORDERS - 2 internal reflections,
-- unpolarized light as the mean of its two polarizations. the diffraction peak is left out, it stays in the direct beam
function rain_phase.BuildSpectralPhase(wavelength_nm)
	local n = rain_phase.GetWaterIndex(wavelength_nm)
	local bins = rain_phase.HISTOGRAM_BINS
	local energy = ffi.new("double[?]", bins)
	local samples = rain_phase.IMPACT_SAMPLES
	local total = 0

	for k = 0, samples - 1 do
		local b = math.sqrt((k + 0.5) / samples)
		local i = math.asin(b)
		local r = math.asin(b / n)
		local cos_i = math.cos(i)
		local cos_r = math.cos(r)
		local rs = ((cos_i - n * cos_r) / (cos_i + n * cos_r)) ^ 2
		local rp = ((cos_r - n * cos_i) / (cos_r + n * cos_i)) ^ 2
		local ws, wp = rs, rp

		for p = 0, rain_phase.ORDERS - 1 do
			local deviation

			if p == 0 then
				deviation = math.pi - 2 * i
			else
				if p == 1 then
					ws, wp = (1 - rs) * (1 - rs), (1 - rp) * (1 - rp)
				else
					ws, wp = ws * rs, wp * rp
				end

				deviation = 2 * (i - r) + (p - 1) * (math.pi - 2 * r)
			end

			local weight = 0.5 * (ws + wp)
			local angle = math.acos(math.cos(deviation))
			local bin = math.min(math.floor(angle / math.pi * bins), bins - 1)
			energy[bin] = energy[bin] + weight
			total = total + weight
		end
	end

	local sigma = rain_phase.BLUR_DEGREES / 180 * bins
	local radius = math.ceil(sigma * 3)
	local kernel = {}
	local kernel_sum = 0

	for o = -radius, radius do
		kernel[o] = math.exp(-0.5 * (o / sigma) ^ 2)
		kernel_sum = kernel_sum + kernel[o]
	end

	local phase = ffi.new("double[?]", bins)

	for j = 0, bins - 1 do
		local sum = 0

		for o = -radius, radius do
			local s = j + o

			if s < 0 then s = -s - 1 elseif s >= bins then s = 2 * bins - s - 1 end

			sum = sum + energy[s] * kernel[o]
		end

		local solid_angle = 2 * math.pi * (math.cos(j / bins * math.pi) - math.cos((j + 1) / bins * math.pi))
		phase[j] = sum / kernel_sum / total / solid_angle
	end

	return phase
end

-- the phase folded into the rgb channels by per wavelength weights (each channel's weights sum to one, so a phase that
-- is the same at every wavelength stays the same), at ENTRIES scattering angles from 0 to pi
function rain_phase.Build(wavelengths, weights)
	local entries = rain_phase.ENTRIES
	local bins = rain_phase.HISTOGRAM_BINS
	local data = ffi.new("float[?]", entries * 4)

	for w, wavelength in ipairs(wavelengths) do
		local phase = rain_phase.BuildSpectralPhase(wavelength)

		for e = 0, entries - 1 do
			local x = (e + 0.5) / entries * bins - 0.5
			local j = math.max(math.min(math.floor(x), bins - 2), 0)
			local t = math.min(math.max(x - j, 0), 1)
			local value = phase[j] + (phase[j + 1] - phase[j]) * t

			for c = 1, 3 do
				data[e * 4 + c - 1] = data[e * 4 + c - 1] + weights[c][w] * value
			end
		end
	end

	for e = 0, entries - 1 do
		for c = 0, 2 do
			data[e * 4 + c] = math.max(data[e * 4 + c], 0)
		end

		data[e * 4 + 3] = 1
	end

	return data
end

function rain_phase.GetTexture(wavelengths, weights)
	if rain_phase.texture then return rain_phase.texture end

	rain_phase.texture = Texture.New{
		width = rain_phase.ENTRIES,
		height = 1,
		format = "r32g32b32a32_sfloat",
		buffer = rain_phase.Build(wavelengths, weights),
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
	rain_phase.texture:SetDebugName("rain phase")
	return rain_phase.texture
end

if HOTRELOAD then rain_phase.texture = nil end

return rain_phase
