local ocean = {}
ocean.WAVE_PERIOD = 1024
local UNDISPLACE_ITERATIONS = 4

function ocean.Sample(waves, x, z, time, min_wavelength, out)
	local main = waves.main
	local count = #main
	local choppiness = waves.choppiness
	time = time % ocean.WAVE_PERIOD
	local px, pz = x, z

	for _ = 1, UNDISPLACE_ITERATIONS do
		local dx, dz = 0, 0

		for i = 1, count do
			local wave = main[i]

			if wave.wavelength < min_wavelength then break end

			local shift = wave.amplitude * choppiness * math.sin(wave.kx * px + wave.kz * pz - wave.omega * time + wave.phase)
			dx = dx + wave.dir_x * shift
			dz = dz + wave.dir_z * shift
		end

		px, pz = x + dx, z + dz
	end

	local height, slope_x, slope_z = 0, 0, 0
	local velocity_x, velocity_y, velocity_z = 0, 0, 0

	for i = 1, count do
		local wave = main[i]

		if wave.wavelength < min_wavelength then break end

		local theta = wave.kx * px + wave.kz * pz - wave.omega * time + wave.phase
		local sin, cos = math.sin(theta), math.cos(theta)
		local amplitude = wave.amplitude
		local steepness = amplitude * wave.k * sin
		local orbit = amplitude * choppiness * wave.omega * cos
		height = height + amplitude * cos
		slope_x = slope_x - steepness * wave.dir_x
		slope_z = slope_z - steepness * wave.dir_z
		velocity_x = velocity_x + wave.dir_x * orbit
		velocity_z = velocity_z + wave.dir_z * orbit
		velocity_y = velocity_y + amplitude * wave.omega * sin
	end

	out.height = height
	out.slope_x = slope_x
	out.slope_z = slope_z
	out.velocity_x = velocity_x
	out.velocity_y = velocity_y
	out.velocity_z = velocity_z
	return out
end

local WAVE_FIELDS = {"wavelength", "amplitude", "kx", "kz", "omega", "phase", "dir_x", "dir_z", "k"}

function ocean.ToPlain(waves)
	local main = {}

	for i, wave in ipairs(waves.main) do
		local plain = {}

		for _, key in ipairs(WAVE_FIELDS) do
			plain[key] = wave[key]
		end

		main[i] = plain
	end

	return {main = main, choppiness = waves.choppiness, max_height = waves.max_height}
end

return ocean
