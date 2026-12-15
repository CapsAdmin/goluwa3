-- The ocean's own longer waves as they arrive at the edges of the surf patch, damped by depth the way they are drawn: what
-- feeds the simulation from the sea
local water = import("goluwa/render3d/water/water.lua")
local G = 9.81
-- waves shorter than this are left to the renderer's detail, and only the tallest are followed
local MIN_WAVELENGTH = 10
local MAX_WAVES = 48
-- the simulation carries waves all the way in without the losses of a real sea floor, so they come in this much lower
local WAVE_GAIN = 0.65

local function smoothstep(from, to, x)
	local t = math.clamp((x - from) / (to - from), 0, 1)
	return t * t * (3 - 2 * t)
end

local ocean_waves

do
	local source, picked

	function ocean_waves(x, z, time, nx, nz, depth, seaward)
		local waves = water.GetOceanWaves()

		if waves ~= source then
			source, picked = waves, {}

			for _, wave in ipairs(waves.main) do
				if wave.wavelength >= MIN_WAVELENGTH then picked[#picked + 1] = wave end
			end

			table.sort(picked, function(a, b)
				return a.amplitude > b.amplitude
			end)

			for i = #picked, MAX_WAVES + 1, -1 do
				picked[i] = nil
			end
		end

		-- the other edges only take waves in where they are open sea that the waves come across
		if not seaward then
			local angle = waves.dominant_angle

			if depth < 1.5 or math.cos(angle) * nx + math.sin(angle) * nz < 0.35 then
				return
			end
		end

		time = time % water.WAVE_PERIOD
		local height, across_x, across_z = 0, 0, 0

		for i = 1, #picked do
			local wave = picked[i]

			if wave.dir_x * nx + wave.dir_z * nz > 0.2 then
				local eta = wave.amplitude * math.cos(wave.kx * x + wave.kz * z - wave.omega * time + wave.phase)
				height = height + eta
				across_x = across_x + eta * wave.dir_x
				across_z = across_z + eta * wave.dir_z
			end
		end

		-- a real sea comes in peaks and gaps along its crests, which the few long waves followed here do not: swell it and
		-- slack it along the shore, the pattern drifting slowly
		local angle = waves.dominant_angle
		local across = z * math.cos(angle) - x * math.sin(angle)
		local turn = time * math.pi * 2 / water.WAVE_PERIOD
		local peaks = 1 + 0.35 * math.sin(
				across * math.pi * 2 / 34 + turn * math.floor(water.WAVE_PERIOD / 41 + 0.5) + 2 * math.sin(across / 23)
			) + 0.25 * math.sin(across * math.pi * 2 / 79 - turn * math.floor(water.WAVE_PERIOD / 67 + 0.5) + 1.7)
		peaks = math.max(peaks, 0.45)
		height, across_x, across_z = height * peaks, across_x * peaks, across_z * peaks
		local ratio = height / math.max(0.8 * depth, 1e-3)
		local damping = smoothstep(0, water.GetOcean().ShoalDepth, depth) * (
				math.abs(ratio) < 1e-3 and
				1 or
				math.tanh(ratio) / ratio
			)
		local speed = math.sqrt(G / math.max(depth, 0.5)) * damping
		return height * damping * WAVE_GAIN,
		across_x * speed * WAVE_GAIN,
		across_z * speed * WAVE_GAIN
	end
end

return ocean_waves
