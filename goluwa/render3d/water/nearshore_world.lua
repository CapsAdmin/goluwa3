-- Runs the shallow water simulation (nearshore.lua) as part of the world. A
-- square patch of it is kept on the coast nearest the camera, turned to face the
-- sea, fed at its open edges by the ocean's own waves. What it works out goes to
--   the water pass, as a surface texture (height above sea level, slope, depth)
--     and a foam texture (foam cover, wetness of the sand, turbulence)
--   physics, as a coarse copy read back from the gpu (fluid.grid)
--   sound, as SurfBreak events where the water breaks
--   effects, which throw drops off the breakers' lips (GetLips)
--
-- It starts by itself in any scene with an ocean, finding the sea floor and what
-- stands on it by casting rays into the scene (scene_bed.lua).
local ffi = require("ffi")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local planet = import("goluwa/planet.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Texture = import("goluwa/render/texture.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local nearshore = import("goluwa/render3d/water/nearshore.lua")
local breaker_lip = import("goluwa/render3d/water/breaker_lip.lua")
local surf_mist = import("goluwa/render3d/water/surf_mist.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local water = import("goluwa/render3d/water/water.lua")
local water_field = import("goluwa/render3d/water/field.lua")
local fluid = import("goluwa/physics/fluid.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local readiness = import("goluwa/readiness.lua")
local scene_bed = import("goluwa/render3d/water/scene_bed.lua")
local scene_loading = import("goluwa/render3d/core/scene_loading.lua")
local nearshore_world = {}
local G = 9.81
-- the patch starts as still water and needs this long before the surf has settled in
local WARMUP = 45
local WARMUP_STEP = 1 / 15
local WARMUP_STEPS_PER_FRAME = 8
-- fewer while another patch is shown, which has to be stepped as well
local WARMUP_STEPS_BESIDE = 4
-- how long the patch's edge takes to draw back from what it is about to leave, and to reach out over what is new
local BLEND_OUT, BLEND_IN = 1.5, 2.5
-- nowhere: a frame that covers nothing
local NOWHERE = {min_x = 1e9, min_z = 1e9, axis_x = 1, axis_z = 0}
-- as fine as the foam pieces are counted
local FOAM_SIZE = nearshore.SPLAT_SIZE
local GRID_SIZE = nearshore.GRID_SIZE
-- waves shorter than this are left to the renderer's detail, and only the tallest are followed
local MIN_WAVELENGTH = 10
local MAX_WAVES = 48
-- the simulation carries waves all the way in without the losses of a real sea floor, so they come in this much lower
local WAVE_GAIN = 0.65
-- the coast: how far the camera looks for it, and the radius that settles which way it faces
local SHORE_RANGE = 200
local FACING_RADIUS = 40
local DIRECTIONS = 32
local ANGLE_STEP = math.pi / 8
-- from this far above the sea the patch starts to fade away, and here it is gone
local FADE_HEIGHT, GONE_HEIGHT = 25, 70
-- a new square is wanted when the shore by the camera leaves the middle of the old one
local ALONG_SLACK = 24
local config, sim, pipeline, surface_texture, foam_texture, drift_texture
local warmed, queued = 0, 0
local drawn = false
local stopped = false
-- the scene was loading at the last look, so what stands on the seabed may have changed since it was taken
local loading, refresh = false, false
-- the patch being moved to: asked for, then waiting with its seabed
local asked, arrived
-- a patch being settled out of sight, to take over once it has
local incoming, incoming_warmed
-- the patch moves without a jump: its edge is first drawn back to what the old and new places share, then reaches out
-- from there, or where another simulation takes over, all the way back and out again. other is the frame blended towards or from, mix how much of that sharing is applied
local blend, other, mix = nil, nil, 0
local looked_x, looked_z = math.huge, math.huge
local published = ffi.new("float[?]", GRID_SIZE * GRID_SIZE * 8)
-- the seabed is never taken deeper than this: far out the sea is deep enough that its waves do not feel the ground, and
-- the simulation carries them from the edge as if it were shallow
local MAX_DEPTH = 8
-- how far under the ground the water of dry cells is kept
local DRY_DROP = nearshore.DRY_DROP

local function smoothstep(from, to, x)
	local t = math.clamp((x - from) / (to - from), 0, 1)
	return t * t * (3 - 2 * t)
end

local function reset()
	sim = nil
	asked, arrived = nil, nil
	incoming, incoming_warmed = nil, nil
	blend, other, mix = nil, nil, 0
	looked_x, looked_z = math.huge, math.huge
	warmed, queued, drawn = 0, 0, false
	fluid.grid = nil
end

-- config, all optional: size (cells), cell (m), and
--   request_bed(min_x, min_z, extent, callback): calls back with get_bed(x, z) covering that square, above sea level 0,
--     now or a few frames later. Without it rays are cast into the scene, or where those are not supported the water
--     field's height source is used
--   get_wave: see nearshore.lua, instead of the ocean's waves
function nearshore_world.Start(new_config)
	config = new_config or {}
	config.size = config.size or 768
	config.cell = config.cell or 0.25
	stopped = false
	reset()
end

-- what Start was last given, nil while stopped
function nearshore_world.GetConfig()
	return config
end

-- until Start is called again, also not by itself
function nearshore_world.Stop()
	stopped = true
	config = nil
	reset()
end

function nearshore_world.IsReady()
	return drawn and warmed >= WARMUP
end

-- a patch on its way, or one still settling. With no coast in reach there is neither
readiness.AddSource("surf", function()
	return asked ~= nil or
		arrived ~= nil or
		incoming ~= nil or
		blend ~= nil or
		(
			sim ~= nil and
			not nearshore_world.IsReady()
		)
end)

-- the patch's corner and the way along the shore
function nearshore_world.GetFrame()
	if sim then return sim.min_x, sim.min_z, sim.axis_x, sim.axis_z end
end

-- is this spot the simulation's to speak for
function nearshore_world.Covers(x, z)
	if not (sim and drawn) then return false end

	local dx, dz = x - sim.min_x, z - sim.min_z
	local u = dx * sim.axis_x + dz * sim.axis_z
	local v = dz * sim.axis_x - dx * sim.axis_z
	local extent = sim.size * sim.cell
	return u > 8 and u < extent - 8 and v > 8 and v < extent
end

-- the breakers' lips, for what is thrown off them: the buffer and its strips across the patch, the patch's corner,
-- its axis along the shore and its width
-- the cells where water is striking something, for effects: nil while there is nothing to show
function nearshore_world.GetHits()
	if not (sim and drawn) then return end

	return sim:GetHitBuffer(),
	sim.min_x,
	sim.min_z,
	sim.axis_x,
	sim.axis_z,
	sim.cell,
	sim.size,
	-- what to add to the simulation's heights for the world's
	render3d.GetOceanLevel() - sim.sea_level
end

function nearshore_world.GetLips()
	if not (sim and drawn) then return end

	local buffer, strips = breaker_lip.GetBuffer()

	if not buffer then return end

	return buffer,
	strips,
	sim.min_x,
	sim.min_z,
	sim.axis_x,
	sim.axis_z,
	sim.size * sim.cell
end

-- step the simulation on by this much at the next frame, for captures while the wave time is frozen
function nearshore_world.Advance(seconds)
	queued = queued + seconds
end

-- the ocean's own longer waves as they arrive at the patch's edges, damped by depth the way they are drawn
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

-- height of the ground above sea level as the water field knows it
local function ground(source, x, z)
	return source(x, z) + planet.GetDrop(x, z) - render3d.GetOceanLevel()
end

-- the shore nearest a point and the direction that leads inland there
local function find_shore(source, x, z)
	local wet = ground(source, x, z) < 0
	local best, best_x, best_z

	for i = 0, DIRECTIONS - 1 do
		local angle = i / DIRECTIONS * math.pi * 2
		local dx, dz = math.cos(angle), math.sin(angle)

		for distance = 4, math.min(best or SHORE_RANGE, SHORE_RANGE), 4 do
			if (ground(source, x + dx * distance, z + dz * distance) < 0) ~= wet then
				best, best_x, best_z = distance, x + dx * (distance - 2), z + dz * (distance - 2)

				break
			end
		end
	end

	if not best then return end

	local inland_x, inland_z = 0, 0

	for dz = -FACING_RADIUS, FACING_RADIUS, 8 do
		for dx = -FACING_RADIUS, FACING_RADIUS, 8 do
			local height = math.clamp(ground(source, best_x + dx, best_z + dz), -2, 2)
			inland_x, inland_z = inland_x + dx * height, inland_z + dz * height
		end
	end

	local length = math.sqrt(inland_x * inland_x + inland_z * inland_z)

	if length < 1 then return end

	return best_x, best_z, inland_x / length, inland_z / length
end

-- where the patch belongs for this camera position, nil while the one there is still does
-- again says the same square is wanted too, for a new look at its seabed
local function choose_frame(source, position, again)
	local shore_x, shore_z, inland_x, inland_z = find_shore(source, position.x, position.z)

	if not shore_x then return end

	local extent = config.size * config.cell
	local angle = math.floor(math.atan2(inland_z, inland_x) / ANGLE_STEP + 0.5) * ANGLE_STEP
	local bx, bz = math.cos(angle), math.sin(angle)
	local ax, az = bz, -bx

	if sim and not again then
		local dx, dz = shore_x - sim.min_x, shore_z - sim.min_z
		local u = dx * sim.axis_x + dz * sim.axis_z
		local v = dz * sim.axis_x - dx * sim.axis_z
		local turned = sim.axis_x * ax + sim.axis_z * az

		if
			turned > math.cos(ANGLE_STEP * 1.4) and
			math.abs(u - extent / 2) < ALONG_SLACK and
			v > extent * 0.4 and
			v < extent * 0.85
		then
			return
		end
	end

	-- the shore sits five eighths of the way in, further if the sea's edge would be too shallow to carry waves
	local x, z = shore_x - bx * extent / 8, shore_z - bz * extent / 8

	for _ = 1, 5 do
		if ground(source, x - bx * extent / 2, z - bz * extent / 2) < -2.5 then break end

		x, z = x - bx * 8, z - bz * 8
	end

	x, z = x - (ax + bx) * extent / 2, z - (az + bz) * extent / 2
	-- whole steps in the patch's own directions, so that it covers the same ground each time it comes by
	local along = math.floor((x * ax + z * az) / 16 + 0.5) * 16
	local inward = math.floor((x * bx + z * bz) / 8 + 0.5) * 8
	x, z = ax * along + bx * inward, az * along + bz * inward

	-- the axes of a straight shore are exact
	if math.abs(ax) < 1e-9 then ax = 0 end

	if math.abs(az) < 1e-9 then az = 0 end

	if
		not again and
		sim and
		math.abs(x - sim.min_x) < 0.01 and
		math.abs(z - sim.min_z) < 0.01 and
		ax == sim.axis_x and
		az == sim.axis_z
	then
		return
	end

	return {min_x = x, min_z = z, axis_x = ax, axis_z = az}
end

local function frame_of(patch)
	return {
		min_x = patch.min_x,
		min_z = patch.min_z,
		axis_x = patch.axis_x,
		axis_z = patch.axis_z,
	}
end

-- a simulation for the patch that has arrived, and what it is exported into
local function create()
	local new = nearshore.New{
		size = config.size,
		cell = config.cell,
		min_x = arrived.min_x,
		min_z = arrived.min_z,
		axis_x = arrived.axis_x,
		axis_z = arrived.axis_z,
		time = water.GetWaveTime() - WARMUP,
		get_bed = arrived.get_bed,
		get_wave = config.get_wave or ocean_waves,
	}
	arrived = nil

	if not surface_texture or surface_texture:GetWidth() ~= config.size then
		surface_texture = Texture.New{
			width = config.size,
			height = config.size,
			format = "r32g32b32a32_sfloat",
			image = {usage = {"storage", "sampled", "transfer_src", "transfer_dst"}},
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			},
		}
		drift_texture = Texture.New{
			width = config.size,
			height = config.size,
			format = "r16g16b16a16_sfloat",
			image = {usage = {"storage", "sampled", "transfer_src", "transfer_dst"}},
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			},
		}
		foam_texture = Texture.New{
			width = FOAM_SIZE,
			height = FOAM_SIZE,
			format = "r8g8b8a8_unorm",
			image = {usage = {"storage", "sampled", "transfer_src", "transfer_dst"}},
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			},
		}
	end

	pipeline = pipeline or
		EasyPipelineCompute.New{
			Name = "nearshore_export",
			LocalSize = {x = 8, y = 8, z = 1},
			StorageImages = {
				{Name = "out_surface", Format = "rgba32f"},
				{Name = "out_foam", Format = "rgba8"},
				{Name = "out_drift", Format = "rgba16f"},
			},
			Block = {
				{"state", "uint64_t"},
				{"bed", "uint64_t"},
				{"extra", "uint64_t"},
				{"splat", "uint64_t"},
				{"drift", "uint64_t"},
				{"size", "int"},
				{"cell", "float"},
				{"sea_level", "float"},
				Write = function(self, block)
					block.state = sim:GetStateBuffer():GetDeviceAddress()
					block.bed = sim:GetBedBuffer():GetDeviceAddress()
					block.extra = sim:GetFoamBuffer():GetDeviceAddress()
					block.splat = sim:GetSplatBuffer():GetDeviceAddress()
					block.drift = sim:GetDriftBuffer():GetDeviceAddress()
					block.size = sim.size
					block.cell = sim.cell
					block.sea_level = sim.sea_level
				end,
			},
			Shader = [[
				#define FOAM_SIZE ]] .. FOAM_SIZE .. [[

				#define DRY_DROP ]] .. DRY_DROP .. [[


				struct Cells_t { float4 c[]; }; typealias Cells = Ptr<Cells_t>;
				struct Floats_t { float f[]; }; typealias Floats = Ptr<Floats_t>;
				struct Uints_t { uint d[]; }; typealias Uints = Ptr<Uints_t>;

				int cell_index(int2 p) {
					p = clamp(p, int2(0), int2(compute.size - 1));
					return p.y * compute.size + p.x;
				}

				// the water level where there is water, else the neighbour's own
				float level_at(int2 p, float fallback) {
					int i = cell_index(p);
					float h = Cells(compute.state).c[i].x;
					return h > 0.005 ? Floats(compute.bed).f[i] + h : fallback;
				}

				float4 spline(float t) {
					float u = 1.0 - t;
					return float4(u * u * u, 3.0 * t * t * t - 6.0 * t * t + 4.0, 3.0 * u * u * u - 6.0 * u * u + 4.0, t * t * t) / 6.0;
				}

				void main() {
					int2 pixel = int2(thread_id.xy);

					if (all((pixel < int2(compute.size)))) {
						int i = cell_index(pixel);
						float h = Cells(compute.state).c[i].x;
						float bed = Floats(compute.bed).f[i];
						bool wet = h > 0.005;
						// dry ground hides its water under itself, as far down as the seabed can be off from the ground it stands for: it
						// is sampled coarsely, and furniture and decks are more or less than it says. Ground this high is no beach but whatever stands on one, roofs and
						// the crowns of trees that the seabed counts as ground: their water goes down to the sea, not up to float above what
						// is really there
						float high = smoothstep(]] .. nearshore.HIGH_FROM .. [[, ]] .. nearshore.HIGH_TO .. [[, bed - compute.sea_level);
						float level = wet ? bed + h : lerp(bed, compute.sea_level, high) - DRY_DROP;
						float here = bed + h;
						float2 slope = wet ? float2(
							level_at(pixel + int2(1, 0), here) - level_at(pixel - int2(1, 0), here),
							level_at(pixel + int2(0, 1), here) - level_at(pixel - int2(0, 1), here)
						) / (2.0 * compute.cell) : float2(0.0);
						out_surface[pixel] = float4(level - compute.sea_level, clamp(slope, float2(-1.0), float2(1.0)), h);
						out_drift[pixel] = Cells(compute.drift).c[i];
					}

					if (pixel.x >= FOAM_SIZE || pixel.y >= FOAM_SIZE) return;

					float2 uv = (float2(pixel) + 0.5) / float(FOAM_SIZE);
					float pieces = float(Uints(compute.splat).d[pixel.y * FOAM_SIZE + pixel.x]) / 256.0;

					// wetness rounded over the cells
					float2 g = uv * float(compute.size) - 0.5;
					int2 base = int2(floor(g));
					float4 wx = spline(g.x - floor(g.x));
					float4 wy = spline(g.y - floor(g.y));
					float soaked = 0.0;

					for (int y = 0; y < 4; y++) {
						for (int x = 0; x < 4; x++) {
							soaked += wx[x] * wy[y] * Cells(compute.extra).c[cell_index(base + int2(x - 1, y - 1))].y;
						}
					}

					float churned = Cells(compute.extra).c[cell_index(int2(uv * float(compute.size)))].x;
					// the faintest trace of water, which outlasts the wetness by minutes
					out_foam[pixel] = float4(1.0 - exp(-pieces * 0.34), soaked, churned, smoothstep(0.002, 0.02, soaked));
				}
			]],
		}
	return new
end

-- how much the patch is shown at all: not from high up, where it would only be a square in the sea
local function get_presence()
	local height = render3d.GetCamera():GetPosition().y - render3d.GetOceanLevel()
	return 1 - smoothstep(FADE_HEIGHT, GONE_HEIGHT, height)
end

-- how far around the camera the coast is looked for in the scene, and how finely
local PROBE_HALF, PROBE_SPACING = 384, 4
local BED_SPACING = 0.5

-- the square the patch and its seabed take up
local function get_square(request)
	local extent = config.size * config.cell
	local ax, az = request.axis_x, request.axis_z
	local min_x = request.min_x + math.min(ax * extent, 0) + math.min(-az * extent, 0)
	local min_z = request.min_z + math.min(az * extent, 0) + math.min(ax * extent, 0)
	return math.floor(min_x),
	math.floor(min_z),
	math.ceil(extent * (math.abs(ax) + math.abs(az))) + 2
end

-- what the scene was not found to have: the water field's ground if it knows any, or else deep water
local function or_known(get)
	local known = water_field.GetHeightSource()
	local deep = render3d.GetOceanLevel() - 10
	return function(x, z)
		return get(x, z) or known and known(x, z) or deep
	end
end

-- ask for the seabed of where the patch should be once the camera's shore has left it
local function follow()
	local was_loading = loading
	loading = scene_loading.IsLoading()

	if loading then return end

	if was_loading then refresh = true end

	-- and it stays where it is while out of sight
	if asked or arrived or incoming or blend or (sim and get_presence() <= 0) then
		return
	end

	-- rays into the scene see all that stands in the water. A scene can bring its own seabed instead
	local probes = not config.request_bed and scene_bed.IsSupported()
	local source = water_field.GetHeightSource()

	if not probes and not source then return end

	local position = render3d.GetCamera():GetPosition()
	local moved = (position.x - looked_x) ^ 2 + (position.z - looked_z) ^ 2
	local stale = probes and refresh

	if moved < (probes and 256 or 16) and not stale then return end

	if probes and scene_bed.IsBusy() then return end

	looked_x, looked_z = position.x, position.z
	refresh = false
	local owner = config
	local level = render3d.GetOceanLevel()

	local function ask(request, get_bed)
		if config ~= owner or asked ~= request then return end

		request.get_bed = get_bed
		asked, arrived = nil, request
	end

	if probes then
		local looking = {}
		asked = looking
		local x, z = math.floor(position.x / 16) * 16 - PROBE_HALF,
		math.floor(position.z / 16) * 16 - PROBE_HALF

		scene_bed.Request(
			x,
			z,
			PROBE_HALF * 2,
			PROBE_SPACING,
			level,
			function(get)
				if config ~= owner or asked ~= looking then return end

				asked = nil
				local request = choose_frame(or_known(get), position, stale)

				if not request then
					-- the coast the patch was on is gone
					if stale then reset() end

					return
				end

				asked = request
				local min_x, min_z, side = get_square(request)

				scene_bed.Request(
					min_x,
					min_z,
					side,
					BED_SPACING,
					level,
					function(fine)
						local height = or_known(fine)

						ask(request, function(x, z)
							return math.max(height(x, z) + planet.GetDrop(x, z) - level, -MAX_DEPTH)
						end)
					end
				)
			end
		)

		return
	end

	local request = choose_frame(source, position)

	if not request then return end

	asked = request
	local min_x, min_z, side = get_square(request)

	if config.request_bed then
		config.request_bed(min_x, min_z, side, function(get_bed)
			ask(request, get_bed)
		end)
	else
		ask(request, function(x, z)
			return source(x, z) + planet.GetDrop(x, z) - level
		end)
	end
end

-- hand the coarse copy to physics and listen to it for breaking water
local heard = {}

local function listen(grid)
	local now = system.GetElapsedTime()
	local extent = grid.extent
	local ax, az = grid.axis_x, grid.axis_z
	local spacing = extent / GRID_SIZE
	local level = render3d.GetOceanLevel()
	local block = 24

	for by = 0, GRID_SIZE - block, block do
		for bx = 0, GRID_SIZE - block, block do
			local breaking, uprush = 0, 0
			local break_at, rush_at

			for j = by, by + block - 1 do
				for i = bx, bx + block - 1 do
					local at = (j * GRID_SIZE + i) * 8
					local strength, depth = published[at + 4], published[at + 3]

					if strength > breaking then breaking, break_at = strength, {i, j, at} end

					if depth > 0.01 and depth < 0.12 then
						-- speed towards the shore
						local speed = published[at + 2] * ax - published[at + 1] * az

						if speed > uprush then uprush, rush_at = speed, {i, j, at} end
					end
				end
			end

			local found = breaking > 1.2 and break_at or uprush > 1.1 and rush_at

			if found then
				local u, v = (found[1] + 0.5) * spacing, (found[2] + 0.5) * spacing
				local x, z = grid.min_x + ax * u - az * v, grid.min_z + az * u + ax * v
				local kind = found == break_at and "break" or "swash"
				-- one of each kind from a stretch of water now and then, however its loudest spot wanders
				local key = kind .. bx .. ":" .. by

				if now - (heard[key] or -math.huge) > 9 then
					heard[key] = now
					local depth = published[found[3] + 3]
					event.Call(
						"SurfBreak",
						{
							Kind = kind,
							Height = kind == "break" and
								math.clamp(depth * 0.45, 0.05, 1.2) or
								math.clamp(uprush * 0.15, 0.05, 0.5),
							Plunge = kind == "break" and math.clamp((breaking - 1.8) / 1.2, 0, 1) or 0,
							X = x,
							Y = level + published[found[3]],
							Z = z,
							DirectionX = -az,
							DirectionZ = ax,
							Speed = math.sqrt(G * math.max(depth, 0.1)),
						}
					)
				end
			end
		end
	end
end

local function read_back(cmd)
	local grid = sim:ReadGrid(cmd)

	if not grid then return end

	ffi.copy(published, grid.data, GRID_SIZE * GRID_SIZE * 32)
	local old = fluid.grid

	if
		not old or
		old.min_x ~= grid.min_x or
		old.min_z ~= grid.min_z or
		old.axis_x ~= grid.axis_x or
		old.axis_z ~= grid.axis_z
	then
		fluid.grid = {
			address = tonumber(ffi.cast("uintptr_t", published)),
			size = GRID_SIZE,
			min_x = grid.min_x,
			min_z = grid.min_z,
			axis_x = grid.axis_x,
			axis_z = grid.axis_z,
			extent = grid.extent,
		}
	end

	listen(grid)
end

local function export(cmd)
	local slot = render.GetCurrentFrame() or 1
	pipeline:BindStorageImage(cmd, slot, "out_surface", surface_texture)
	pipeline:BindStorageImage(cmd, slot, "out_foam", foam_texture)
	pipeline:BindStorageImage(cmd, slot, "out_drift", drift_texture)
	local groups = math.ceil(math.max(config.size, FOAM_SIZE) / 8)
	pipeline:Dispatch(cmd, groups, groups, 1, slot)

	for _, texture in ipairs{surface_texture, foam_texture, drift_texture} do
		render.TransitionResourceFrom(
			texture,
			"shader_read_only_optimal",
			{
				cmd = cmd,
				srcStage = "compute",
				dstStage = "all_commands",
				srcAccess = "shader_write",
				dstAccess = "shader_read",
			}
		)
	end

	drawn = true
end

-- settle a new patch out of sight, and move the shown one over to where it should be. Says whether it moved
local function advance_patch(cmd)
	local extent = config.size * config.cell

	if arrived and not blend and not incoming then
		-- too far off or turned too much to have anything in common: settle another one beside it
		if
			not sim or
			math.abs(arrived.min_x - sim.min_x) >= extent or
			math.abs(arrived.min_z - sim.min_z) >= extent or
			arrived.axis_x * sim.axis_x + arrived.axis_z * sim.axis_z < 0.7
		then
			incoming, incoming_warmed = create(), 0
		else
			blend, other = "out", frame_of(arrived)
		end
	end

	if incoming and incoming_warmed < WARMUP then
		for _ = 1, sim and WARMUP_STEPS_BESIDE or WARMUP_STEPS_PER_FRAME do
			incoming.time = water.GetWaveTime() - WARMUP + incoming_warmed
			incoming:Update(cmd, WARMUP_STEP)
			incoming_warmed = incoming_warmed + WARMUP_STEP
		end

		if incoming_warmed >= WARMUP and sim then
			-- its water has nothing to do with what is shown, so that one is let go of entirely first
			blend, other = "out", NOWHERE
		end

		return false
	end

	-- the first patch has nothing to take over from
	if incoming and not sim then
		sim, incoming = incoming, nil
		warmed = WARMUP
		blend, other, mix = "in", NOWHERE, 1
		return true
	end

	if blend == "out" then
		-- with nothing of it in view there is nothing to be careful about
		local position = render3d.GetCamera():GetPosition()
		local half = extent / 2
		local x = sim.min_x + (sim.axis_x - sim.axis_z) * half - position.x
		local z = sim.min_z + (sim.axis_z + sim.axis_x) * half - position.z
		local unseen = x * x + z * z > extent * extent
		mix = unseen and 1 or math.min(mix + system.GetFrameTime() / BLEND_OUT, 1)

		if mix < 1 then return false end

		blend = "in"

		if incoming then
			sim, incoming = incoming, nil
		else
			other = frame_of(sim)
			sim:Reframe(
				cmd,
				arrived.min_x,
				arrived.min_z,
				arrived.axis_x,
				arrived.axis_z,
				arrived.get_bed
			)
			arrived = nil
		end

		return true
	end

	if blend == "in" then
		mix = math.max(mix - system.GetFrameTime() / BLEND_IN, 0)

		if mix == 0 then blend, other = nil, nil end
	end

	return false
end

event.AddListener("PreRenderPass", "nearshore_world", function()
	-- any sea gets it, with no scene having to ask
	if not config then
		if stopped or not render3d.IsOceanEnabled() or not scene_bed.IsSupported() then
			return
		end

		nearshore_world.Start()
	end

	scene_bed.Update(render.GetCommandBuffer())

	if not render3d.IsOceanEnabled() then
		if sim then reset() end

		return
	end

	follow()
	local cmd = render.GetCommandBuffer()
	gpu_timing.BeginScope(cmd, "nearshore")
	local moved = advance_patch(cmd)

	if not sim then
		gpu_timing.EndScope(cmd, "nearshore")
		return
	end

	-- the waves at the edges are kept in step with the sea that is drawn around the patch
	local frozen = water.frozen_time ~= nil

	if queued > 0 then
		sim:Update(cmd, queued)
		queued = 0
	else
		local dt = water.GetStepTime()

		if dt > 0 then
			dt = math.min(dt, 1 / 20)

			if not frozen then sim.time = water.GetWaveTime() - dt end

			sim:Update(cmd, dt)
		elseif not moved then
			gpu_timing.EndScope(cmd, "nearshore")
			return
		else
			-- time stands still, but the textures have to show the patch where it now is
			sim:Update(cmd, 0.001)
		end
	end

	export(cmd)

	do
		breaker_lip.Update(cmd, sim)
		local camera = render3d.GetCamera()
		local position = camera:GetPosition()
		local forward = camera:GetRotation():GetForward()
		local length = math.max(math.sqrt(forward.x * forward.x + forward.z * forward.z), 0.01)
		surf_mist.Update(
			cmd,
			sim,
			position.x,
			position.z,
			forward.x / length,
			forward.z / length,
			directional_shadows.GetPrimarySunDirection(render3d.GetLights())
		)
		read_back(cmd)
	end

	gpu_timing.EndScope(cmd, "nearshore")
end)

-- the block fields, their values and the shader functions for whoever draws the water
function nearshore_world.GetFields()
	return {
		{"near_surface_tex", "int"},
		{"near_foam_tex", "int"},
		{"near_drift_tex", "int"},
		{"near_rect", "vec4"},
		{"near_axis", "vec4"},
		-- the frame the patch is moving from or to (corner, axis), and how far its edge is drawn back to what they share
		{"near_other", "vec4"},
		{"near_mix", "float"},
	}
end

function nearshore_world.WriteBlock(self, block)
	local presence = drawn and get_presence() or 0

	if presence <= 0 then
		block.near_surface_tex, block.near_foam_tex, block.near_drift_tex = -1, -1, -1
		return
	end

	block.near_surface_tex = self:GetTextureIndex(surface_texture)
	block.near_foam_tex = self:GetTextureIndex(foam_texture)
	block.near_drift_tex = self:GetTextureIndex(drift_texture)
	block.near_rect[0], block.near_rect[1] = sim.min_x, sim.min_z
	block.near_rect[2], block.near_rect[3] = config.size * config.cell, sim:GetDriftWeight()
	block.near_axis[0], block.near_axis[1] = sim.axis_x, sim.axis_z
	block.near_axis[2], block.near_axis[3] = render3d.GetOceanLevel(), presence
	local from = other or sim
	block.near_other[0], block.near_other[1] = from.min_x, from.min_z
	block.near_other[2], block.near_other[3] = from.axis_x, from.axis_z
	block.near_mix = other and mix * mix * (3 - 2 * mix) or 0
end

-- where the patch is and how much it speaks for a spot, the start of both shaders below
local PATCH_GLSL = [[
	// along the shore and towards it, from the patch's corner
	float2 nearshore_local(float2 world_xz) {
		float2 rel = world_xz - $B.near_rect.xy;
		float2 axis = $B.near_axis.xy;
		return float2(dot(rel, axis), dot(rel, float2(-axis.y, axis.x)));
	}

	float2 nearshore_uv(float2 world_xz) {
		return nearshore_local(world_xz) / $B.near_rect.z;
	}

	// how much a patch in a place speaks for the water here: it takes over from the open sea across the seaward edge and
	// gives back to the older surf model across the sides
	float nearshore_window(float2 m, float2 world_xz) {
		float size = $B.near_rect.z;

		if (any((m <= float2(0.0))) || any((m >= float2(size)))) return 0.0;

		// a wide fade with round corners, its line wandering so that no straight edge shows
		float2 inside = max(float2(min(m.x, size - m.x) / 48.0, (m.y - 1.0) / 40.0), float2(0.0));
		inside *= 1.0 + 0.3 * sin(world_xz.x * 0.13 + 2.0 * sin(world_xz.y * 0.071)) * sin(world_xz.y * 0.11 + 2.0 * sin(world_xz.x * 0.053));
		float short_of = length(max(1.0 - inside, float2(0.0)));
		return (1.0 - smoothstep(0.0, 1.0, short_of)) * smoothstep(0.0, 4.0, size - m.y);
	}

	float nearshore_weight(float2 world_xz) {
		if ($B.near_surface_tex < 0) return 0.0;

		float weight = nearshore_window(nearshore_local(world_xz), world_xz);

		if ($B.near_mix > 0.0 && weight > 0.0) {
			float2 rel = world_xz - $B.near_other.xy;
			float2 axis = $B.near_other.zw;
			float there = nearshore_window(float2(dot(rel, axis), dot(rel, float2(-axis.y, axis.x))), world_xz);
			weight = lerp(weight, min(weight, there), $B.near_mix);
		}

		return weight * $B.near_axis.w;
	}

	// height above sea level, slope along world x and z, depth
	float4 nearshore_surface(float2 world_xz) {
		float4 surface = TEXTURE($B.near_surface_tex).SampleLevel(nearshore_uv(world_xz), 0.0);
		float2 axis = $B.near_axis.xy;
		return float4(surface.x, axis * surface.y + float2(-axis.y, axis.x) * surface.z, surface.w);
	}
]]

-- for the water pass
function nearshore_world.GetGLSL(block_name)
	return (
		PATCH_GLSL .. [[
		// the white water the flow carries with it, made where waves break and slow to go
		float nearshore_churned(float2 world_xz) {
			return TEXTURE($B.near_foam_tex).SampleLevel(nearshore_uv(world_xz), 0.0).b;
		}

		// where the water that is here now was when each layer of its travel started, for drawing things that ride on it
		void nearshore_drift(float2 world_xz, out float2 first, out float2 second) {
			float4 travel = TEXTURE($B.near_drift_tex).SampleLevel(nearshore_uv(world_xz), 0.0);
			float2 axis = $B.near_axis.xy;
			float2 side = float2(-axis.y, axis.x);
			first = world_xz - axis * travel.x - side * travel.y;
			second = world_xz - axis * travel.z - side * travel.w;
		}

		float nearshore_foam(float2 world_xz, float footprint) {
			float2 uv = nearshore_uv(world_xz);
			float soften = max(footprint * 0.5, 0.04) / $B.near_rect.z;
			return 0.4 * TEXTURE($B.near_foam_tex).SampleLevel(uv, 0.0).r + 0.15 * (
				TEXTURE($B.near_foam_tex).SampleLevel(uv + float2(soften, 0.0), 0.0).r + TEXTURE($B.near_foam_tex).SampleLevel(uv - float2(soften, 0.0), 0.0).r +
				TEXTURE($B.near_foam_tex).SampleLevel(uv + float2(0.0, soften), 0.0).r + TEXTURE($B.near_foam_tex).SampleLevel(uv - float2(0.0, soften), 0.0).r
			);
		}
	]]
	):gsub("%$B", block_name)
end

-- for the g-buffer: the sand (and whatever else stands there) is wetted as a material, before it is lit. To follow
-- surface_weather.GetGLSL
function nearshore_world.GetSurfaceGLSL(block_name)
	return (
		planet.GLSL .. PATCH_GLSL .. [[
		float nearshore_noise(float2 p) {
			int2 i = int2(floor(p));
			float2 f = p - floor(p);
			f = f * f * (3.0 - 2.0 * f);
			uint2 a = uint2(i + 32768) * uint2(1597334677u, 3812015801u);
			uint2 b = uint2(i + 32769) * uint2(1597334677u, 3812015801u);
			float4 corners = float4(uint4(a.x ^ a.y, b.x ^ a.y, a.x ^ b.y, b.x ^ b.y) * 2246822519u >> 8u) / 16777215.0;
			return lerp(lerp(corners.x, corners.y, f.x), lerp(corners.z, corners.w, f.x), f.y);
		}

		// soaked sand is dark, sand the water has just left is covered by a film that mirrors the sky until it drains, and a
		// faint damp stays as far up as the waves of the last minutes reached
		void apply_beach_wetness(inout Surface s, inout SurfaceWeather w) {
			float2 xz = s.world_pos.xz;
			float near = nearshore_weight(xz);

			if (near <= 0.0) return;

			float4 water = nearshore_surface(xz);
			// only what the water can have reached
			near *= 1.0 - smoothstep(0.15, 0.4, s.world_pos.y + planet_drop(xz) - $B.near_axis.z - water.x - (]] .. DRY_DROP .. [[ - 0.06));

			if (near <= 0.0) return;

			// an edge that wanders down to the size of a few grains
			float2 wander = float2(nearshore_noise(xz / 0.6), nearshore_noise(xz / 0.6 + 41.0)) - 0.5;
			wander += (float2(nearshore_noise(xz / 0.17 + 13.0), nearshore_noise(xz / 0.17 + 29.0)) - 0.5) * 0.35;
			float4 ground = TEXTURE($B.near_foam_tex).SampleLevel(nearshore_uv(xz + wander * 0.45), 0.0);
			float wet = ground.g + (nearshore_noise(xz / 0.07) - 0.5) * 0.11 * saturate(ground.g * 4.0) * saturate((1.0 - ground.g) * 4.0);
			float under = smoothstep(0.004, 0.02, water.w);
			float dark = max(max(smoothstep(0.08, 0.7, wet), ground.a * 0.3), under) * near;

			if (dark > w.wet) {
				float darkest = lerp(1.0, 0.38, w.porosity);
				s.albedo *= lerp(1.0, darkest, dark) / lerp(1.0, darkest, w.wet);
				w.wet = dark;
			}

			float sheen = smoothstep(0.5, 0.95, wet) * (1.0 - under) * near;

			if (sheen > 0.0) {
				// the film fills the grain
				s.N = normalize(lerp(s.N, s.geometric_N, sheen * 0.8));
				// kept under half: a film stronger than that has its reflections traced, which shows stripes across the flat sand
				add_surface_film(w, sheen * 0.49, 0.01);
			}
		}
	]]
	):gsub("%$B", block_name)
end

return nearshore_world
