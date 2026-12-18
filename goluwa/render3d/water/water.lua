local ffi = require("ffi")
local bit = require("bit")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local system = import("goluwa/system.lua")
local event = import("goluwa/event.lua")
local media = import("goluwa/render3d/media/media.lua")
local ocean = import("goluwa/physics/ocean.lua")
local water = {}
water.GRAVITY = 9.81
water.MAX_VOLUMES = 64
water.WAVE_TEXELS_PER_WAVELENGTH = 3
water.NEAR_TEXEL_SIZE = 64 * 2 / 512
water.WAVE_PERIOD = ocean.WAVE_PERIOD
water.ocean = {
	WindSpeed = 7,
	WindDirection = 30,
	WindFromClimate = true,
	WindOffset = 0,
	Choppiness = 1.1,
	RippleStrength = 1,
	Development = 1,
	SwellHeight = 0.35,
	SwellWavelength = 140,
	SwellDirection = 50,
	Directionality = 1,
	ShoalDepth = 0.4,
	Surf = 1,
	Medium = "ocean",
	Foam = 1,
	GustAmount = 1,
	SlickAmount = 1,
	StreakAmount = 1,
	Caustics = 1,
	Seed = 1,
}
water.volumes = {}
local building_thread
local BUILD_ROWS_PER_STEP = 32

local function apply_ocean_params(params)
	for key, value in pairs(params) do
		if water.ocean[key] == nil then error("unknown ocean parameter " .. key, 3) end

		water.ocean[key] = value
	end
end

-- the sea follows the world's wind unless told otherwise: setting its wind without saying whether it follows sets it
-- apart from the world's
local function override_wind(params)
	if
		params.WindFromClimate == nil and
		(
			params.WindSpeed ~= nil or
			params.WindDirection ~= nil
		)
	then
		water.ocean.WindFromClimate = false
	end
end

function water.SetOcean(params)
	override_wind(params)
	apply_ocean_params(params)
	building_thread = nil
	water.ocean_waves = nil
	event.Call("OceanChanged")
end

local function set_ocean_gradually(params)
	apply_ocean_params(params)
	event.Call("OceanChanged")

	if not water.ocean_waves then return end

	building_thread = coroutine.create(function()
		water.BuildOceanWaves()
	end)
end

function water.SetOceanGradually(params)
	override_wind(params)
	set_ocean_gradually(params)
end

function water.GetOcean()
	return water.ocean
end

function water.AddVolume(volume)
	list.insert(water.volumes, volume)
end

function water.RemoveVolume(volume)
	for i, other in ipairs(water.volumes) do
		if other == volume then
			list.remove(water.volumes, i)

			break
		end
	end
end

function water.GetVolumes()
	return water.volumes
end

do
	local nearest = {}
	local distances = {}

	local function by_distance(a, b)
		return distances[a] < distances[b]
	end

	function water.GetNearestVolumes(camera_position)
		local volumes = water.volumes

		if #volumes <= water.MAX_VOLUMES then return volumes end

		list.clear(nearest)

		for i, volume in ipairs(volumes) do
			local position = volume.Owner.transform:GetWorldPosition()
			local size = volume:GetSize()
			distances[volume] = math.max(
				math.sqrt(
						(
								position.x - camera_position.x
							) ^ 2 + (
								position.y - camera_position.y
							) ^ 2 + (
								position.z - camera_position.z
							) ^ 2
					) - math.sqrt(size.x * size.x + size.z * size.z) / 2,
				0
			)
			nearest[i] = volume
		end

		table.sort(nearest, by_distance)
		return nearest
	end
end

function water.HasVolumes()
	return water.volumes[1] ~= nil
end

water.FFT_SIZE = 256
water.FFT_CASCADES = {{size = 1000}, {size = 167}, {size = 37.3}}
water.FFT_BAND_WAVELENGTHS = {
	water.NEAR_TEXEL_SIZE * water.WAVE_TEXELS_PER_WAVELENGTH * 16,
	water.NEAR_TEXEL_SIZE * water.WAVE_TEXELS_PER_WAVELENGTH * 4,
	water.NEAR_TEXEL_SIZE * water.WAVE_TEXELS_PER_WAVELENGTH,
}
water.PHYSICS_WAVES = 128
water.spectrum_version = 0
-- The ripples, the wind waves from RIPPLE_LONGEST down to the capillary ripples of about a centimetre, are the same for
-- all water: eight octaves in four textures of two octaves each, made once with the saturated spectrum (equal slope in each octave) and a unit
-- slope variance in each octave, along +x. Each body draws them turned to its wind, each octave scaled by its own
-- gain: the sea from its spectrum, a water volume from its fetch, both by the wind and surface film where they are.
-- The sizes are no multiples of each other, so that the textures do not repeat together
water.RIPPLE_LONGEST = water.FFT_BAND_WAVELENGTHS[2]
water.RIPPLE_OCTAVES = 8
water.RIPPLE_CASCADES = {{size = 41.3}, {size = 9.71}, {size = 2.37}, {size = 0.587}}
-- the sea's own textures hold the waves down to its third band, the ripple octaves from this one on are drawn over them
water.OCEAN_RIPPLE_OCTAVE = math.floor(math.log(water.RIPPLE_LONGEST / water.FFT_BAND_WAVELENGTHS[3], 2) + 0.5)
assert(
	water.RIPPLE_LONGEST * 0.5 ^ water.OCEAN_RIPPLE_OCTAVE == water.FFT_BAND_WAVELENGTHS[3]
)
assert(#water.RIPPLE_CASCADES * 2 == water.RIPPLE_OCTAVES)

-- the longest wavelength of a ripple octave, counted from 0
function water.GetRippleOctaveWavelength(octave)
	return water.RIPPLE_LONGEST * 0.5 ^ octave
end

do
	local PI = math.pi
	local BASE_OMEGA = 2 * PI / water.WAVE_PERIOD
	local N = water.FFT_SIZE

	local function multiply(a, b)
		local ah, al = bit.rshift(a, 16), bit.band(a, 0xffff)
		local bh, bl = bit.rshift(b, 16), bit.band(b, 0xffff)
		return bit.tobit(al * bl + bit.lshift(bit.tobit(ah * bl + al * bh), 16))
	end

	local function hash(x)
		x = bit.bxor(x, bit.rshift(x, 16))
		x = multiply(x, 0x7feb352d)
		x = bit.bxor(x, bit.rshift(x, 15))
		x = multiply(x, 0x846ca68b)
		return bit.bxor(x, bit.rshift(x, 16))
	end

	local function to_unit(x)
		return (x % 4294967296 + 0.5) / 4294967296
	end

	local function pierson_moskowitz(omega, peak_omega)
		return 0.0081 * water.GRAVITY ^ 2 * omega ^ -5 * math.exp(-1.25 * (peak_omega / omega) ^ 4)
	end

	local function gaussians(seed, cascade, u, r)
		local key = hash(bit.bxor(hash(r * N + u), hash(seed * 131 + cascade * 17 + 5)))
		local u1 = to_unit(hash(key + 1))
		local u2 = to_unit(hash(key + 2))
		local radius = math.sqrt(-2 * math.log(u1))
		return radius * math.cos(2 * PI * u2), radius * math.sin(2 * PI * u2)
	end

	local function wrap_angle(angle)
		return math.atan2(math.sin(angle), math.cos(angle))
	end

	local mode_re = ffi.new("double[?]", N * N)
	local mode_im = ffi.new("double[?]", N * N)

	local function push_candidate(heap, count, candidate, limit)
		if count == limit then
			if candidate.amplitude <= heap[1].amplitude then return count end

			heap[1] = candidate
		else
			count = count + 1
			heap[count] = candidate
			local i = count

			while i > 1 do
				local parent = math.floor(i / 2)

				if heap[parent].amplitude <= heap[i].amplitude then return count end

				heap[parent], heap[i] = heap[i], heap[parent]
				i = parent
			end

			return count
		end

		local i = 1

		while true do
			local smallest = i
			local left, right = i * 2, i * 2 + 1

			if left <= count and heap[left].amplitude < heap[smallest].amplitude then
				smallest = left
			end

			if right <= count and heap[right].amplitude < heap[smallest].amplitude then
				smallest = right
			end

			if smallest == i then return count end

			heap[smallest], heap[i] = heap[i], heap[smallest]
			i = smallest
		end
	end

	local function slope_variance_between(waves, k_from, k_to)
		if k_to <= k_from then return 0 end

		local steps = 400
		local ratio = (k_to / k_from) ^ (1 / steps)
		local variance = 0
		local k = k_from

		for _ = 1, steps do
			local k_next = k * ratio
			local mid = math.sqrt(k * k_next)
			variance = variance + waves.wind_spectrum(mid) * mid * mid * (k_next - k)
			k = k_next
		end

		return variance
	end

	local RIPPLE_SEED = 7331
	local SURFACE_TENSION = 0.074e-3

	-- the unit ripple textures' spectra (see RIPPLE_CASCADES): the modes of a texture's first octave have a positive
	-- omega index, those of its second a negative one, as the two are drawn as the real and imaginary parts of one field
	function water.GetRippleWaves()
		if water.ripple_waves then return water.ripple_waves end

		local g = water.GRAVITY
		local cascades = {}
		local octave_of = ffi.new("int8_t[?]", N * N)
		-- its own, as the sea's may be half built in its coroutine
		local ripple_re = ffi.new("double[?]", N * N)
		local ripple_im = ffi.new("double[?]", N * N)

		for cascade_index, cascade in ipairs(water.RIPPLE_CASCADES) do
			local dk = 2 * PI / cascade.size
			local longest = water.GetRippleOctaveWavelength((cascade_index - 1) * 2)
			local k_edges = {2 * PI / longest, 4 * PI / longest, 8 * PI / longest}
			assert(k_edges[3] < PI * N / cascade.size * 0.5, "ripple cascade too coarse for its octaves")
			local h0 = ffi.new("float[?]", N * N * 4)
			local omega_index = ffi.new("float[?]", N * N)
			local sums = {0, 0}

			for r = 0, N - 1 do
				local m = r < N / 2 and r or r - N

				for u = 0, N - 1 do
					local n = u < N / 2 and u or u - N
					local kx, kz = n * dk, m * dk
					local k = math.sqrt(kx * kx + kz * kz)
					local index = r * N + u
					local octave = k > k_edges[1] and
						k <= k_edges[2] and
						1 or
						k > k_edges[2] and
						k <= k_edges[3] and
						2 or
						0
					octave_of[index] = octave
					ripple_re[index] = 0
					ripple_im[index] = 0

					if octave > 0 then
						-- short waves spread wider around the wind than long ones, a few run against it
						local global_octave = (cascade_index - 1) * 2 + octave - 1
						local spread = 4 - 3 * global_octave / (water.RIPPLE_OCTAVES - 1)
						local angle = math.atan2(kz, kx)
						local directional = math.abs(math.cos(angle / 2)) ^ (2 * spread) + 0.04
						local deviation = math.sqrt(k ^ -4 * directional) * dk
						local re, im = gaussians(RIPPLE_SEED, cascade_index, u, r)
						re, im = re * deviation / math.sqrt(2), im * deviation / math.sqrt(2)
						ripple_re[index] = re
						ripple_im[index] = im
						local omega = math.sqrt(g * k + SURFACE_TENSION * k * k * k)
						local j = math.max(math.round(omega / BASE_OMEGA), 1)
						omega_index[index] = octave == 1 and j or -j
						sums[octave] = sums[octave] + 2 * (re * re + im * im) * k * k
					end
				end
			end

			local scale = {1 / math.sqrt(sums[1]), 1 / math.sqrt(sums[2])}

			for r = 0, N - 1 do
				for u = 0, N - 1 do
					local index = r * N + u
					local octave = octave_of[index]

					if octave > 0 then
						local partner = ((N - r) % N) * N + (N - u) % N
						local s = scale[octave]
						h0[index * 4] = ripple_re[index] * s
						h0[index * 4 + 1] = ripple_im[index] * s
						h0[index * 4 + 2] = ripple_re[partner] * s
						h0[index * 4 + 3] = ripple_im[partner] * s
					end
				end
			end

			cascades[cascade_index] = {h0 = h0, omega_index = omega_index}
		end

		water.ripple_waves = {cascades = cascades}
		return water.ripple_waves
	end

	function water.BuildOceanWaves()
		local params = water.ocean
		local g = water.GRAVITY
		local seed = params.Seed
		local wind_sea = math.smoothstep(1, 3, params.WindSpeed)
		local wind = math.max(params.WindSpeed, 3)
		local development = math.clamp(params.Development, 0.05, 1)
		local peak_omega = 0.855 * g / wind / math.sqrt(development)
		local omega_from = peak_omega * 0.6
		local energy = development * wind_sea
		local wind_angle = math.rad(params.WindDirection)
		local waves = {wind_angle = wind_angle}

		function waves.wind_spectrum(k)
			local omega = math.sqrt(g * k)

			if energy <= 0 or omega < omega_from then return 0 end

			return pierson_moskowitz(omega, peak_omega) * energy * omega / (2 * k)
		end

		local swell_sigma = params.SwellHeight / 4
		local swell_k = 2 * PI / (params.SwellWavelength * 1.2)
		local swell_angle = math.rad(params.SwellDirection)
		local swell_spread = math.rad(8)
		local swell_width = swell_k * 0.25
		local directionality = params.Directionality
		assert(directionality >= 0, "ocean Directionality must not be negative")
		local swell_isotropy = (1 - directionality) * swell_spread * math.sqrt(2 * PI) / (2 * PI)

		local function swell_angular(angle)
			return directionality * math.exp(-0.5 * (angle / swell_spread) ^ 2) + swell_isotropy
		end

		local band_edges = {}

		for i, wavelength in ipairs(water.FFT_BAND_WAVELENGTHS) do
			band_edges[i] = 2 * PI / wavelength
		end

		local first_dk = 2 * PI / water.FFT_CASCADES[1].size
		local swell_raw = 0

		if swell_sigma > 0 then
			for r = 0, N - 1 do
				if
					r % BUILD_ROWS_PER_STEP == BUILD_ROWS_PER_STEP - 1 and
					building_thread and
					coroutine.running() == building_thread
				then
					coroutine.yield()
				end

				local m = r < N / 2 and r or r - N

				for u = 0, N - 1 do
					local n = u < N / 2 and u or u - N
					local kx, kz = n * first_dk, m * first_dk
					local k = math.sqrt(kx * kx + kz * kz)

					if k > 0 and k <= band_edges[1] then
						local weight = math.exp(-0.5 * ((k - swell_k) / swell_width) ^ 2) * swell_angular(wrap_angle(math.atan2(kz, kx) - swell_angle))
						swell_raw = swell_raw + weight
					end
				end
			end
		end

		local swell_scale = swell_raw > 0 and swell_sigma * swell_sigma / (swell_raw * 1) or 0
		local height_variance = 0
		local gradient_variance = 0
		local candidates = {}
		local candidate_count = 0
		waves.cascades = {}

		for cascade_index, cascade in ipairs(water.FFT_CASCADES) do
			local dk = 2 * PI / cascade.size
			local k_low = cascade_index == 1 and 0 or band_edges[cascade_index - 1]
			local k_high = band_edges[cascade_index]
			local h0 = ffi.new("float[?]", N * N * 4)
			local omega_index = ffi.new("float[?]", N * N)

			local function mode(u, r)
				local n = u < N / 2 and u or u - N
				local m = r < N / 2 and r or r - N
				local kx, kz = n * dk, m * dk
				local k = math.sqrt(kx * kx + kz * kz)

				if k <= k_low or k > k_high then return 0, 0, kx, kz, k end

				local omega = math.sqrt(g * k)
				local angle = wrap_angle(math.atan2(kz, kx) - wind_angle)
				local sigma = math.rad(math.clamp(20 + 45 * math.log(omega / peak_omega) / math.log(4), 20, 75)) * 0.5
				local spectrum = waves.wind_spectrum(k) / k * (
						directionality * math.exp(-0.5 * (angle / sigma) ^ 2) / (
							sigma * math.sqrt(2 * PI)
						) + (
							1 - directionality
						) / (
							2 * PI
						)
					)

				if swell_scale > 0 then
					local weight = math.exp(-0.5 * ((k - swell_k) / swell_width) ^ 2) * swell_angular(wrap_angle(math.atan2(kz, kx) - swell_angle))
					spectrum = spectrum + weight * swell_scale / (dk * dk)
				end

				local deviation = math.sqrt(spectrum * dk * dk / 2)
				local re, im = gaussians(seed, cascade_index, u, r)
				return re * deviation / math.sqrt(2), im * deviation / math.sqrt(2), kx, kz, k
			end

			for r = 0, N - 1 do
				if
					r % BUILD_ROWS_PER_STEP == BUILD_ROWS_PER_STEP - 1 and
					building_thread and
					coroutine.running() == building_thread
				then
					coroutine.yield()
				end

				for u = 0, N - 1 do
					local re, im, kx, kz, k = mode(u, r)
					mode_re[r * N + u] = re
					mode_im[r * N + u] = im

					if k > k_low and k <= k_high then
						local j = math.max(math.round(math.sqrt(g * k) / BASE_OMEGA), 1)
						omega_index[r * N + u] = j
						local amplitude = 2 * math.sqrt(re * re + im * im)
						height_variance = height_variance + amplitude * amplitude / 2
						gradient_variance = gradient_variance + (k * amplitude) ^ 2 / 2

						if
							cascade_index <= 2 and
							(
								candidate_count < water.PHYSICS_WAVES or
								amplitude > candidates[1].amplitude
							)
						then
							candidate_count = push_candidate(
								candidates,
								candidate_count,
								{
									kx = kx,
									kz = kz,
									amplitude = amplitude,
									phase = math.atan2(im, re),
									k = k,
									omega = j * BASE_OMEGA,
								},
								water.PHYSICS_WAVES
							)
						end
					end
				end
			end

			for r = 0, N - 1 do
				if
					r % BUILD_ROWS_PER_STEP == BUILD_ROWS_PER_STEP - 1 and
					building_thread and
					coroutine.running() == building_thread
				then
					coroutine.yield()
				end

				for u = 0, N - 1 do
					local index = (r * N + u) * 4
					local partner = ((N - r) % N) * N + (N - u) % N
					h0[index] = mode_re[r * N + u]
					h0[index + 1] = mode_im[r * N + u]
					h0[index + 2] = mode_re[partner]
					h0[index + 3] = mode_im[partner]
				end
			end

			waves.cascades[cascade_index] = {h0 = h0, omega_index = omega_index}
		end

		table.sort(candidates, function(a, b)
			return a.amplitude > b.amplitude
		end)

		local main = {}

		for i = 1, candidate_count do
			local wave = candidates[i]
			wave.dir_x = wave.kx / wave.k
			wave.dir_z = wave.kz / wave.k
			wave.wavelength = 2 * PI / wave.k
			main[i] = wave
		end

		table.sort(main, function(a, b)
			return a.wavelength > b.wavelength
		end)

		waves.main = main
		waves.height_std = math.sqrt(height_variance)
		waves.max_height = waves.height_std * 3.5
		waves.choppiness = params.Choppiness * math.min(1, 0.3 / math.max(math.sqrt(gradient_variance), 1e-4))
		waves.total_slope_variance = 0.003 + 0.00512 * params.WindSpeed * development
		waves.swell_variance = swell_sigma * swell_sigma
		waves.swell_k = swell_k
		local swell_dominates = swell_sigma > 0.21 * wind * wind / g / 4 * math.sqrt(energy)
		waves.dominant_angle = swell_dominates and swell_angle or wind_angle
		waves.dominant_wavelength = swell_dominates and 2 * PI / swell_k or 2 * PI * g / (peak_omega * peak_omega)
		-- the slope variance of each ripple octave, from the sea's own spectrum
		waves.ripple_variance = {}

		-- (the octaves the sea's textures hold as well are drawn where the surf simulation stands in for them)
		for octave = 0, water.RIPPLE_OCTAVES - 1 do
			local longest = water.GetRippleOctaveWavelength(octave)
			waves.ripple_variance[octave] = slope_variance_between(waves, 2 * PI / longest, 4 * PI / longest)
		end

		water.spectrum_version = water.spectrum_version + 1
		water.ocean_waves = waves
		return waves
	end

	function water.GetResolvedSlopeVariance(waves, texel_size)
		local k_max = 2 * PI / (texel_size * water.WAVE_TEXELS_PER_WAVELENGTH)
		local variance = slope_variance_between(waves, 2 * PI / water.FFT_CASCADES[1].size, k_max)

		if waves.swell_k <= k_max then
			variance = variance + waves.swell_variance * waves.swell_k ^ 2
		end

		return variance
	end
end

-- The waves the wind raises on a water volume. Its ripples are as rough as the open sea's in the same wind (Cox and
-- Munk's mean square slope), shared evenly over the octaves the sea would have between its peak and capillary
-- ripples, since the short waves are saturated and do not depend on fetch. Below about a metre a second the wind raises
-- no ripples at all, so the water is still in a calm. How long the longest of them are and how much they hold does
-- depend on how far the wind has blown over the water, up to the sea's once it is fully developed: the peak follows
-- Kahma and Calkoen's growth law, fitted down to short fetches (JONSWAP's, fitted to kilometres, gives a pond waves
-- of half the length), and the longest octave holds at least the energy of JONSWAP's growth law at it, as young waves
-- are steeper than the saturated slope. All of it is for the wind 10 m above the water
water.RIPPLE_ONSET = {0.7, 2.0}
water.RIPPLE_SHORTEST = 0.01
water.RIPPLE_LONGEST_MIN = 0.03
-- f_p U / g = FETCH_PEAK[1] * (g F / U^2) ^ FETCH_PEAK[2], Kahma and Calkoen (1992)
water.FETCH_PEAK = {2.18, -0.27}
-- g^2 variance / U^4 = FETCH_ENERGY * g F / U^2 (JONSWAP), up to the fully developed sea's (Pierson-Moskowitz,
-- significant height 0.21 U^2 / g)
water.FETCH_ENERGY = 1.6e-7
water.FULLY_DEVELOPED_ENERGY = (0.21 / 4) ^ 2
-- the mean of (length / longest)^2 over the waves of an octave, drawn evenly in log length
water.OCTAVE_SQUARE_SHARE = 0.75 / (2 * math.log(2))
-- A surface film (oil, pollen, the slicks of calm water) damps the shortest ripples most, and holds them down until the
-- wind is stronger, by RIPPLE_FILM_ONSET_SHIFT m/s where it is thickest. The weights are how much each octave feels it
water.RIPPLE_FILM_ONSET_SHIFT = 2.5
water.RIPPLE_FILM_DAMPING = 0.6
water.RIPPLE_FILM_WEIGHT = {0.3, 0.45, 0.6, 0.8, 1, 1, 1, 1}
-- how far each octave follows the wind where it is rather than its mean: the short ones build up and die down within
-- moments of a gust, the long ones take it in over a longer while
water.RIPPLE_RESPONSE = {0.25, 0.35, 0.5, 0.7, 0.9, 1, 1, 1}
assert(
	#water.RIPPLE_FILM_WEIGHT == water.RIPPLE_OCTAVES and
		#water.RIPPLE_RESPONSE == water.RIPPLE_OCTAVES
)

local function ripple_onset(speed, film)
	local shift = film * water.RIPPLE_FILM_ONSET_SHIFT
	return math.smoothstep(water.RIPPLE_ONSET[1] + shift, water.RIPPLE_ONSET[2] + shift, speed) * (
			1 - water.RIPPLE_FILM_DAMPING * film
		)
end

-- slope variance of each octave of ripples in wind of this speed, under a film this thick (0 to 1)
function water.GetRippleOctaveVariance(speed, film)
	local onset = ripple_onset(speed, film or 0)

	if onset <= 0 then return 0 end

	local octaves = math.log(math.max(0.876 * speed * speed, 4 * water.RIPPLE_SHORTEST) / water.RIPPLE_SHORTEST, 2)
	return onset * (0.003 + 0.00512 * speed) / octaves
end

-- peak wavelength of the waves wind of this speed raises over this fetch, metres
function water.GetFetchWavelength(speed, fetch)
	if speed <= 0 or fetch <= 0 then return water.RIPPLE_LONGEST_MIN end

	local g = water.GRAVITY
	local frequency = math.max(
		water.FETCH_PEAK[1] * g / speed * (
				g * fetch / (
					speed * speed
				)
			) ^ water.FETCH_PEAK[2],
		0.136 * g / speed
	)
	return math.max(g / (2 * math.pi * frequency * frequency), water.RIPPLE_LONGEST_MIN)
end

-- what the octaves shorter than the peak take of its energy, in its octave's (length / 2 pi)^2
water.RIPPLE_PEAK_SHORTER = 0.25 + 0.0625 + 0.015625

-- slope variance of the longest octave of ripples, whose wavelength the fetch set: the energy of waves that long in
-- wind of this speed, less what the shorter octaves hold, and no less than the saturated slope
function water.GetRipplePeakVariance(speed, wavelength, film)
	film = film or 0
	local saturated = water.GetRippleOctaveVariance(speed, film)

	if saturated <= 0 then return 0 end

	local g = water.GRAVITY
	local peak = math.sqrt(g / (2 * math.pi * wavelength)) * speed / g
	local fetch = (peak / water.FETCH_PEAK[1]) ^ (1 / water.FETCH_PEAK[2])
	local energy = math.min(water.FETCH_ENERGY * fetch, water.FULLY_DEVELOPED_ENERGY) * speed ^ 4 / (
			g * g
		) * ripple_onset(speed, film)
	local k = 2 * math.pi / wavelength
	return math.max(
		energy * k * k / water.OCTAVE_SQUARE_SHARE - saturated * water.RIPPLE_PEAK_SHORTER,
		saturated
	)
end

local function overlap(a0, a1, b0, b1)
	return math.max(math.min(a1, b1) - math.max(a0, b0), 0)
end

-- the slope variance of each ripple octave (out[0] the longest) on water whose longest waves are peak_wavelength long:
-- the octave below the peak holds GetRipplePeakVariance, the shorter ones the saturated slope and the longer ones
-- none, shared out over the fixed octaves by how much of each they cover in log wavelength. Waves longer than the
-- ripples are drawn as the longest of them. Also returns the variance of the ripples finer than the octaves
function water.GetRippleOctaveVariances(speed, peak_wavelength, scale, film, out)
	out = out or {}
	peak_wavelength = math.min(peak_wavelength, water.RIPPLE_LONGEST)
	local top = math.log(peak_wavelength, 2)
	local saturated = water.GetRippleOctaveVariance(speed, film) * scale
	local peak = water.GetRipplePeakVariance(speed, peak_wavelength, film) * scale

	for octave = 0, water.RIPPLE_OCTAVES - 1 do
		local high = math.log(water.GetRippleOctaveWavelength(octave), 2)
		out[octave] = peak * overlap(high - 1, high, top - 1, top) + saturated * overlap(high - 1, high, -math.huge, top - 1)
	end

	local finest = math.log(water.GetRippleOctaveWavelength(water.RIPPLE_OCTAVES - 1), 2) - 1
	return out,
	saturated * overlap(math.log(water.RIPPLE_SHORTEST, 2), finest, -math.huge, top - 1)
end

-- how far wind blowing along (dir_x, dir_z) in a box's own frame crosses it, the box half extents half_x, half_z
function water.GetBoxFetch(dir_x, dir_z, half_x, half_z)
	local across_x = math.abs(dir_x) > 1e-6 and 2 * half_x / math.abs(dir_x) or math.huge
	local across_z = math.abs(dir_z) > 1e-6 and 2 * half_z / math.abs(dir_z) or math.huge
	return math.min(across_x, across_z)
end

-- a bound on how far the ripples raise or lower the surface, for wind of this mean speed: gusts reach about twice it
do
	local variances = {}

	function water.GetRippleHeightBound(speed, wavelength, scale)
		water.GetRippleOctaveVariances(speed * 2, wavelength, scale, 0, variances)
		local height = 0

		for octave = 0, water.RIPPLE_OCTAVES - 1 do
			height = height + variances[octave] * water.OCTAVE_SQUARE_SHARE * (
					water.GetRippleOctaveWavelength(octave) / (
						2 * math.pi
					)
				) ^ 2
		end

		return 3 * math.sqrt(height)
	end
end

do
	local FOLLOW_SPEED_STEP = 0.5
	local FOLLOW_ANGLE_STEP = 5
	local FOLLOW_INTERVAL = 0.5
	local climate_wind
	local followed_at = -math.huge

	function water.SetClimateWind(velocity)
		climate_wind = velocity
	end

	local function follow_climate_wind()
		local params = water.ocean

		if not params.WindFromClimate or not climate_wind then return end

		local now = system.GetElapsedTime()

		if now - followed_at < FOLLOW_INTERVAL then return end

		local speed = math.max(
			math.sqrt(climate_wind.x * climate_wind.x + climate_wind.z * climate_wind.z) + params.WindOffset,
			0
		)
		local direction = math.deg(math.atan2(climate_wind.z, climate_wind.x))
		local turned = (direction - params.WindDirection + 180) % 360 - 180

		if
			math.abs(speed - params.WindSpeed) < FOLLOW_SPEED_STEP and
			math.abs(turned) < FOLLOW_ANGLE_STEP
		then
			return
		end

		followed_at = now
		set_ocean_gradually{WindSpeed = speed, WindDirection = direction}
	end

	local resumed_frame = -1

	function water.GetOceanWaves()
		follow_climate_wind()

		if
			building_thread and
			coroutine.running() ~= building_thread and
			resumed_frame ~= system.GetFrameNumber()
		then
			resumed_frame = system.GetFrameNumber()
			local thread = building_thread
			local ok, err = coroutine.resume(thread)

			if not ok then
				building_thread = nil
				error(err, 0)
			end

			if coroutine.status(thread) == "dead" and building_thread == thread then
				building_thread = nil
			end
		end

		return water.ocean_waves or water.BuildOceanWaves()
	end
end

-- whitecaps come from the wind and from steep swell, which breaks in a calm as well
function water.GetWhitecapFactor(wind_speed, swell_height, swell_wavelength)
	local from_wind = math.clamp((wind_speed - 2) / 9, 0, 1) ^ 1.1
	local steepness = (swell_height or 0) / math.max(swell_wavelength or 1, 1)
	local from_swell = math.clamp((steepness - 0.012) / 0.03, 0, 1) ^ 1.1
	return math.max(from_wind, from_swell)
end

function water.SetFrozenTime(time)
	water.frozen_time = time
end

function water.GetWaveTime()
	return water.frozen_time or system.GetGameTime() % water.WAVE_PERIOD
end

function water.GetSurfaceTime()
	return water.frozen_time or system.GetElapsedTime()
end

function water.GetStepTime()
	if water.frozen_time then return 0 end

	return math.min(system.GetFrameTime(), 0.1)
end

function water.SampleOcean(x, z, time, min_wavelength, out)
	ocean.Sample(water.GetOceanWaves(), x, z, time, min_wavelength, out)

	if water.shallow_sampler then
		water.shallow_sampler(x, z, time % water.WAVE_PERIOD, out)
	end

	return out
end

function water.SetShallowSampler(sampler)
	water.shallow_sampler = sampler
end

return water
