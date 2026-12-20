-- Runs the shallow water simulation (nearshore.lua) as part of the world. A
-- square patch of it is kept on the coast nearest the camera, turned to face the
-- sea, fed at its open edges by the ocean's own waves. What it works out goes to
--   the water pass, as a surface texture (height above sea level, slope, depth)
--     and a foam texture (foam cover, wetness of the sand, turbulence)
--   physics, as a coarse copy read back from the gpu (fluid.grid)
--   sound, as SurfBreak events where the water breaks
--   effects, which throw drops off the breakers' lips and where water strikes things (GetSpray)
--
-- It starts by itself in any scene with an ocean, finding the sea floor and what
-- stands on it by casting rays into the scene (scene_bed.lua).
local ffi = require("ffi")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local planet = import("goluwa/planet.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local nearshore = import("goluwa/render3d/water/nearshore.lua")
local ocean_waves = import("goluwa/render3d/water/nearshore_waves.lua")
local placement = import("goluwa/render3d/water/nearshore_placement.lua")
local export = import("goluwa/render3d/water/nearshore_export.lua")
local shading = import("goluwa/render3d/water/nearshore_shading.lua")
local foam_bake = import("goluwa/render3d/water/foam_bake.lua")
local bore_face = import("goluwa/render3d/water/bore_face.lua")
local surf_foam = import("goluwa/render3d/water/surf_foam.lua")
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
local GRID_SIZE = nearshore.GRID_SIZE
-- from this far above the sea the patch starts to fade away, and here it is gone
local FADE_HEIGHT, GONE_HEIGHT = 25, 70
local config, sim
-- a finer patch inside the patch, kept near the camera and fed at its rim by the one around it, and what each of the
-- two is exported into
local fine, drawn_coarse, drawn_fine
-- how far the camera gets from the middle of the finer patch before that follows, and the steps it is put down in: whole
-- cells of both patches and whole steps of the seabed's lattice, so that their beds agree
local FINE_SLACK, FINE_STEP = 12, 8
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

local function smoothstep(from, to, x)
	local t = math.clamp((x - from) / (to - from), 0, 1)
	return t * t * (3 - 2 * t)
end

local function reset()
	sim, fine = nil, nil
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
--   fine_size, fine_cell: the finer patch near the camera, no cells for none
function nearshore_world.Start(new_config)
	config = new_config or {}
	config.size = config.size or 768
	config.cell = config.cell or 0.25
	config.fine_size = config.fine_size or 768
	config.fine_cell = config.fine_cell or 0.125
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

-- what the surf has to throw spray from, for effects, as buffers on the gpu with the frame they are in. nil while there is
-- nothing to show, else
--   lips  the breakers' lips: buffer and the strips of it across the patch, the patch's width
--   hits  the cells where water is striking something: buffer, the cell size, the cells across, and what to add to the
--         simulation's heights for the world's
--   heard    what is heard of the surf round the eye, see bore_face.GetHeard
--   rollers  the blocks where the face of a bore is turning over: the list of them, see bore_face.GetList
-- lips and hits with the patch's corner (min_x, min_z) and axis (axis_x, axis_z) along the shore
function nearshore_world.GetSpray()
	if not (sim and drawn) then return end

	local spray = {rollers = bore_face.GetList(), heard = bore_face.GetHeard()}
	local buffer, strips = breaker_lip.GetBuffer()

	if buffer then
		spray.lips = {
			buffer = buffer,
			strips = strips,
			extent = sim.size * sim.cell,
			min_x = sim.min_x,
			min_z = sim.min_z,
			axis_x = sim.axis_x,
			axis_z = sim.axis_z,
		}
	end

	spray.hits = {
		buffer = sim:GetHitBuffer(),
		cell = sim.cell,
		size = sim.size,
		lift = render3d.GetOceanLevel() - sim.sea_level,
		min_x = sim.min_x,
		min_z = sim.min_z,
		axis_x = sim.axis_x,
		axis_z = sim.axis_z,
	}
	return spray
end

-- step the simulation on by this much at the next frame, for captures while the wave time is frozen
function nearshore_world.Advance(seconds)
	queued = queued + seconds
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

	if
		not drawn_coarse or
		drawn_coarse.size ~= config.size or
		drawn_coarse.faces.cell ~= config.cell
	then
		drawn_coarse = export.New(config.size, config.cell)
	end

	return new
end

-- where the finer patch should be: about the camera and a little ahead of it, inside the patch
local function place_fine()
	local extent = config.size * config.cell
	local side = config.fine_size * config.fine_cell
	local camera = render3d.GetCamera()
	local position = camera:GetPosition()
	local forward = camera:GetRotation():GetForward()
	local x, z = position.x + forward.x * side * 0.2 - sim.min_x,
	position.z + forward.z * side * 0.2 - sim.min_z
	local u = x * sim.axis_x + z * sim.axis_z - side / 2
	local v = z * sim.axis_x - x * sim.axis_z - side / 2
	-- it is for the surf, not the sand: no further up the beach than the waves can reach, about where the camera is
	local limit = 0
	local top = sim.sea_level + (sim.reach or 1)

	for along = -24, 24, 8 do
		local column = math.clamp(math.floor((u + side / 2 + along) / config.cell), 0, config.size - 1)

		for row = config.size - 1, 0, -1 do
			if sim.bed_values[row * config.size + column] <= top then
				limit = math.max(limit, (row + 1) * config.cell)

				break
			end
		end
	end

	v = math.min(v, limit + FINE_STEP - side)

	local function snap(at)
		return math.clamp(math.floor(at / FINE_STEP + 0.5) * FINE_STEP, 0, extent - side)
	end

	local known = fine and fine.within

	if
		known and
		known.sim == sim and
		known.min_x == sim.min_x and
		known.min_z == sim.min_z and
		known.axis_x == sim.axis_x and
		known.axis_z == sim.axis_z
	then
		-- it stays while the camera is about its middle
		if math.abs(u - known.u) < FINE_SLACK and math.abs(v - known.v) < FINE_SLACK then
			return
		end

		if snap(u) == known.u and snap(v) == known.v then return end
	else
		known = nil
	end

	u, v = snap(u), snap(v)
	local min_x = sim.min_x + sim.axis_x * u - sim.axis_z * v
	local min_z = sim.min_z + sim.axis_z * u + sim.axis_x * v
	local within = {
		sim = sim,
		min_x = sim.min_x,
		min_z = sim.min_z,
		axis_x = sim.axis_x,
		axis_z = sim.axis_z,
		u = u,
		v = v,
	}
	return min_x, min_z, within, known ~= nil
end

-- step the finer patch after the one it lies in, moving it first if the camera has left its middle
local function update_fine(cmd, dt)
	if config.fine_size <= 0 then
		fine = nil
		return
	end

	local min_x, min_z, within, same = place_fine()

	if not fine then
		fine = nearshore.New{
			size = config.fine_size,
			cell = config.fine_cell,
			min_x = min_x,
			min_z = min_z,
			axis_x = sim.axis_x,
			axis_z = sim.axis_z,
			get_bed = sim.get_bed,
			get_wave = function() end,
			parent = sim,
		}
		fine.within = within

		if
			not drawn_fine or
			drawn_fine.size ~= config.fine_size or
			drawn_fine.faces.cell ~= config.fine_cell
		then
			drawn_fine = export.New(config.fine_size, config.fine_cell)
		end
	elseif min_x then
		fine.parent = sim
		fine:Reframe(cmd, min_x, min_z, sim.axis_x, sim.axis_z, sim.get_bed)
		fine.within = within
		-- the patch around it has moved or is another one: none of its own water is to be kept
		fine.adopt = fine.adopt or not same
	end

	fine.sea_level = sim.sea_level
	fine.time = sim.time - dt
	fine.reach, fine.wave_power = sim.reach, sim.wave_power
	fine:Update(cmd, dt)
end

-- how much the patch is shown at all: not from high up, where it would only be a square in the sea
local function get_presence()
	local height = render3d.GetCamera():GetPosition().y - render3d.GetOceanLevel()
	return 1 - smoothstep(FADE_HEIGHT, GONE_HEIGHT, height)
end

-- how far around the camera the coast is looked for in the scene, and how finely
local PROBE_HALF, PROBE_SPACING = 384, 4
local BED_SPACING = 0.5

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
				local request = placement.ChooseFrame(config, sim, placement.OrKnown(get), position, stale)

				if not request then
					-- the coast the patch was on is gone
					if stale then reset() end

					return
				end

				asked = request
				local min_x, min_z, side = placement.GetSquare(config, request)

				scene_bed.Request(
					min_x,
					min_z,
					side,
					BED_SPACING,
					level,
					function(fine)
						local height = placement.OrKnown(fine)

						ask(request, function(x, z)
							return math.max(height(x, z) + planet.GetDrop(x, z) - level, -MAX_DEPTH)
						end)
					end
				)
			end
		)

		return
	end

	local request = placement.ChooseFrame(config, sim, source, position)

	if not request then return end

	asked = request
	local min_x, min_z, side = placement.GetSquare(config, request)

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

local function export_patch(cmd)
	-- the rollers are listed from the patch that is drawn at each place: the finer one well inside it, the other elsewhere
	local square = fine and
		{fine.min_x, fine.min_z, fine.size * fine.cell, nearshore.NEST_RIM + 1.5}
	-- what is heard of the surf is summed round the eye
	local eye = render3d.GetCamera():GetPosition()
	export.Run(
		cmd,
		sim,
		drawn_coarse,
		{begin = true, mode = fine and 2 or 0, square = square, ear = {eye.x, eye.z}}
	)

	if fine then
		export.Run(cmd, fine, drawn_fine, {patch = 1, mode = 1, square = square})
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
	-- foam is drawn on any sea
	if render3d.IsOceanEnabled() then foam_bake.Update(render.GetCommandBuffer()) end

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
	local stepped = queued

	if queued > 0 then
		sim:Update(cmd, queued)
		queued = 0
	else
		local dt = water.GetStepTime()

		if dt > 0 then
			dt = math.min(dt, 1 / 20)

			if not frozen then sim.time = water.GetWaveTime() - dt end

			sim:Update(cmd, dt)
			stepped = dt
		elseif not moved then
			gpu_timing.EndScope(cmd, "nearshore")
			return
		else
			-- time stands still, but the textures have to show the patch where it now is
			sim:Update(cmd, 0.001)
			stepped = 0.001
		end
	end

	update_fine(cmd, stepped)
	export_patch(cmd)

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
		-- the faces of the bores: how hard each turns over, how fast its front runs
		{"near_face_tex", "int"},
		-- the same of the finer patch inside it: its corner, its width, and how far in from its edge it is drawn in full
		{"fine_surface_tex", "int"},
		{"fine_foam_tex", "int"},
		{"fine_drift_tex", "int"},
		{"fine_face_tex", "int"},
		{"fine_rect", "vec4"},
		-- what foam is drawn from, see foam_look.lua
		{"foam_lace_tex", "int"},
		{"foam_response_tex", "int"},
		{"foam_raft_tex", "int"},
		{"foam_dome_tex", "int"},
		{"foam_still", "float"},
		{"near_rect", "vec4"},
		{"near_axis", "vec4"},
		-- the frame the patch is moving from or to (corner, axis), and how far its edge is drawn back to what they share
		{"near_other", "vec4"},
		{"near_mix", "float"},
	}
end

function nearshore_world.WriteBlock(self, block)
	block.foam_lace_tex = foam_bake.lace and self:GetTextureIndex(foam_bake.lace) or -1
	block.foam_response_tex = foam_bake.response and self:GetTextureIndex(foam_bake.response) or -1
	block.foam_raft_tex = foam_bake.raft and self:GetTextureIndex(foam_bake.raft) or -1
	block.foam_still = surf_foam.GetStill()
	block.foam_dome_tex = foam_bake.dome and self:GetTextureIndex(foam_bake.dome) or -1
	local presence = drawn and get_presence() or 0

	if presence <= 0 then
		block.near_surface_tex, block.near_foam_tex, block.near_drift_tex = -1, -1, -1
		block.near_face_tex, block.fine_surface_tex = -1, -1
		return
	end

	block.near_surface_tex = self:GetTextureIndex(drawn_coarse.surface)
	block.near_foam_tex = self:GetTextureIndex(drawn_coarse.foam)
	block.near_drift_tex = self:GetTextureIndex(drawn_coarse.drift)
	block.near_face_tex = self:GetTextureIndex(drawn_coarse.faces.face)
	block.fine_surface_tex = -1

	if fine and drawn_fine.faces.cells then
		block.fine_surface_tex = self:GetTextureIndex(drawn_fine.surface)
		block.fine_foam_tex = self:GetTextureIndex(drawn_fine.foam)
		block.fine_drift_tex = self:GetTextureIndex(drawn_fine.drift)
		block.fine_face_tex = self:GetTextureIndex(drawn_fine.faces.face)
		block.fine_rect[0], block.fine_rect[1] = fine.min_x, fine.min_z
		block.fine_rect[2] = fine.size * fine.cell
		block.fine_rect[3] = nearshore.NEST_RIM + 1.5
	end

	block.near_rect[0], block.near_rect[1] = sim.min_x, sim.min_z
	block.near_rect[2], block.near_rect[3] = config.size * config.cell, sim:GetDriftWeight()
	block.near_axis[0], block.near_axis[1] = sim.axis_x, sim.axis_z
	block.near_axis[2], block.near_axis[3] = render3d.GetOceanLevel(), presence
	local from = other or sim
	block.near_other[0], block.near_other[1] = from.min_x, from.min_z
	block.near_other[2], block.near_other[3] = from.axis_x, from.axis_z
	block.near_mix = other and mix * mix * (3 - 2 * mix) or 0
end

-- the shader side, for the water pass and the g-buffer
nearshore_world.GetGLSL = shading.GetGLSL
nearshore_world.GetSurfaceGLSL = shading.GetSurfaceGLSL
return nearshore_world
