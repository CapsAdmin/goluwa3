-- glw: --headless --physics --no-audio --exit-on-error
-- npcs with rolled magic weapons and creatures fight all against all in a large closed arena, whoever dies is replaced.
-- luajit glw --3d --background --no-audio lua test/benchmarks/jrpg_arena.lua draws the same fight with all of its effects
-- (bench always takes the flags above).
-- in 3d the local player fights in the middle on autopilot and the camera is theirs, ARENA_PLAYER=0 looks from a corner instead.
-- ARENA_REALTIME=1 lets a frame cover the time it took like in the game, so slow frames also pay for the steps they owe
-- ARENA_NPCS, ARENA_SIZE (meters), ARENA_WARMUP and ARENA_FRAMES (frames of 1/60 s), ARENA_SEED, ARENA_TOP (rows) and
-- ARENA_ASYNC=1 (physics next to the frame, always so in 3d) are read from the environment.
-- With the jit.log fork (local_stuff/LuaJIT-Profiler/src/luajit) it also counts the garbage and what the collector costs, and
-- ARENA_JITLOG=path writes a log of the measured frames, with ARENA_ALLOC=1 of the allocations instead of the time and with
-- ARENA_QUERIES=1 of what the physics state does for the rays and sweeps of the main one
local ffi = require("ffi")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local physics = import("goluwa/physics.lua")
local cpu_timing = import("goluwa/cpu_timing.lua")
local gpu_timing = RENDER_3D and import("goluwa/render/gpu_timing.lua")
local benchmark_results = import("goluwa/benchmark_results.lua")
local steam = import("goluwa/steam/steam.lua")
local Entity = import("goluwa/entities/entity.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
steam.MountSourceGame("gmod")
local npcs = import("lua/npcs.lua")
local weapon_stats = import("lua/jrpg/weapon_stats.lua")
local simulation_lod = import("lua/simulation_lod.lua")
local AIController = import("lua/components/ai_controller.lua")

local function setting(name, default)
	return tonumber(os.getenv(name)) or default
end

local NPCS = setting("ARENA_NPCS", 48)
local SIZE = setting("ARENA_SIZE", 80)
local WARMUP = setting("ARENA_WARMUP", 900)
local FRAMES = setting("ARENA_FRAMES", 1800)
local TOP = setting("ARENA_TOP", 15)
local JITLOG = os.getenv("ARENA_JITLOG")
local PLAYER = RENDER_3D and os.getenv("ARENA_PLAYER") ~= "0"
local REALTIME = os.getenv("ARENA_REALTIME") == "1"
local QUERIES = os.getenv("ARENA_QUERIES") == "1"
local DT = 1 / 60
local HEIGHT = 12
local WALL = 1
local HALF = SIZE / 2
local MARGIN = 3
local PILLARS = 4
local HEALTH = 200
local CREATURE_EVERY = 4
local SHIELD_EVERY = 5
local SPAWN_EVERY = 3
local WEAPONS = {
	"weapon_staff",
	"weapon_sword",
	"weapon_greatsword",
	"weapon_staff",
	"weapon_rapier",
	"weapon_reaper",
	"weapon_shovel",
}
local ONE_HANDED = {weapon_sword = true, weapon_rapier = true}
local PLAIN = {rarity = "common", bonus = 0, names = {}}
local has_log, log = pcall(require, "jit.log")
math.randomseed(setting("ARENA_SEED", 1))
pvars.SetSession("phys_async", RENDER_3D or os.getenv("ARENA_ASYNC") == "1")
simulation_lod.MaxSimulated = 1000
local bipeds, creatures, elements = {}, {}, {}

for _, name in ipairs(npcs.GetNames()) do
	local info = npcs.Definitions[name]

	if info.Biped and info.Player and not info.Dummy and info.Sounds then
		bipeds[#bipeds + 1] = name
	elseif not info.Biped and info.Attacks and info.Moveset then
		creatures[#creatures + 1] = name
	end
end

for _, name in ipairs(weapon_stats.Names) do
	if weapon_stats.Statuses[name].Elemental then elements[#elements + 1] = name end
end

do
	local Material = RENDER_3D and import("goluwa/render3d/material/material.lua")
	local shapes = RENDER_3D and import("goluwa/entities/shapes.lua")
	local floor = Material and
		Material.FromConfig{Color = Color(0.35, 0.33, 0.3, 1), Roughness = 0.8, Metallic = 0}
	local walls = Material and
		Material.FromConfig{Color = Color(0.6, 0.6, 0.62, 1), Roughness = 0.9, Metallic = 0}

	local function box(x, y, z, sx, sy, sz, material)
		local size = Vec3(sx, sy, sz)
		local body = {
			MotionType = "static",
			WorldGeometry = true,
			Friction = 1,
			Shape = BoxShape.New(size),
		}

		if RENDER_3D then
			body.Shape = nil
			shapes.Box{Position = Vec3(x, y, z), Size = size, Material = material, RigidBody = body}
		else
			Entity.New{transform = {Position = Vec3(x, y, z)}, rigid_body = body}
		end
	end

	local outer = SIZE + WALL * 2
	box(0, -WALL / 2, 0, outer, WALL, outer, floor)
	box(0, HEIGHT + WALL / 2, 0, outer, WALL, outer, walls)

	for side = -1, 1, 2 do
		box(side * (HALF + WALL / 2), HEIGHT / 2, 0, WALL, HEIGHT, outer, walls)
		box(0, HEIGHT / 2, side * (HALF + WALL / 2), outer, HEIGHT, WALL, walls)
	end

	for ix = 1, PILLARS do
		for iz = 1, PILLARS do
			box(
				(ix - (PILLARS + 1) / 2) * SIZE / PILLARS,
				HEIGHT / 2,
				(iz - (PILLARS + 1) / 2) * SIZE / PILLARS,
				2,
				HEIGHT,
				2,
				walls
			)
		end
	end

	if RENDER_3D then
		for x = -1, 1 do
			for z = -1, 1 do
				local light = Entity.New{Name = "arena_light"}
				light:AddComponent("transform"):SetPosition(Vec3(x * SIZE / 3, HEIGHT - 1.5, z * SIZE / 3))
				local point = light:AddComponent("light_point")
				point:SetColor(Color(1, 0.95, 0.85, 1))
				point:SetLumen(30000)
			end
		end

		if PLAYER then
			Entity.New{
				Name = "arena_start",
				transform = {Position = Vec3(0, 0.05, 0)},
				spawn_point = {Group = "start"},
			}
		else
			import("goluwa/render3d/core/view.lua").New{
				Priority = 100,
				Position = Vec3(-HALF + 2, HEIGHT - 2, -HALF + 2),
				Rotation = QuatDeg3(-20, -135, 0),
			}:Activate()
		end
	end
end

local fighters = {}
local counts = {
	spawned = 0,
	deaths = 0,
	hits = 0,
	blocked = 0,
	magic = 0,
	status = 0,
	dealt = 0,
}

local function create_roll(index)
	return {
		rarity = weapon_stats.Rarities[4 + index % 4].name,
		bonus = index % 6,
		names = {
			elements[index % #elements + 1],
			weapon_stats.Names[math.random(#weapon_stats.Names)],
		},
	}
end

local function spawn()
	local index = counts.spawned
	counts.spawned = index + 1
	local creature = index % CREATURE_EVERY == CREATURE_EVERY - 1
	local names = creature and creatures or bipeds
	local x, z

	repeat
		x, z = math.randomf(-HALF + MARGIN, HALF - MARGIN),
		math.randomf(-HALF + MARGIN, HALF - MARGIN)	
	until not physics.Sweep(Vec3(x, 1.5, z), Vec3(0, 0.01, 0), 1)

	local entity = npcs.Spawn(
		names[index % #names + 1],
		Vec3(x, 0.05, z),
		math.randomf(-math.pi, math.pi),
		{
			Faction = AIController.FreeForAll,
			FearCap = 0,
			Health = HEALTH,
		}
	)
	entity.ai_controller:SetAttackRange(SIZE * 2)
	entity.ai_controller:SetPhysicsDistance(SIZE * 4)

	if not creature then
		local weapon = WEAPONS[index % #WEAPONS + 1]
		local holder = entity.weapon_holder
		holder:Equip(holder:Give(weapon, create_roll(index)), "right")

		if ONE_HANDED[weapon] and index % SHIELD_EVERY == 0 then
			holder:Equip(holder:Give("weapon_shield", PLAIN), "left")
		end
	end

	fighters[#fighters + 1] = entity
end

-- nothing of what happens to the player here is saved
local function setup_player()
	local rig = import("goluwa/network/players.lua").GetLocal()
	local inventory
	import("lua/player_inventory.lua").SetStorage{
		Load = function()
			return inventory
		end,
		Save = function(_, data)
			inventory = data
		end,
	}
	import("lua/jrpg/jrpg.lua").SetEnabled(rig, true)
	rig.rpg.Save = function() end
	local holder = rig.weapon_holder
	holder:RemoveWeapons()
	holder:Equip(holder:Give("weapon_sword", create_roll(1)), "right")
	holder:Equip(holder:Give("weapon_shield", PLAIN), "left")
	import("lua/autopilot.lua").Enable(
		rig,
		{
			Faction = AIController.FreeForAll,
			FearCap = 0,
			AttackRange = SIZE * 2,
		}
	)
end

event.AddListener(
	"ModifyDamage",
	"arena",
	function(victim, info)
		if info.Block then
			counts.blocked = counts.blocked + 1
		elseif not info.Cancel then
			counts.hits = counts.hits + 1
			counts.dealt = counts.dealt + math.max(info.Damage, 0)

			if info.Status then
				counts.status = counts.status + 1
			elseif info.Type == "magic" then
				counts.magic = counts.magic + 1
			end
		end
	end,
	{priority = -1000}
)

local frame = 0
local frame_times, update_times, gc_times, alloc_counts, alloc_bytes = {}, {}, {}, {}, {}
local worst = {}
local update_start, last_frame_end
local measuring = false
local base
local gc_before = {}
local heap_before
local gpu_sum = 0
local steps, step_time, step_listeners, step_start = 0, 0, 0
local measured_time = 0

local function get_gc()
	local counters = {log.gc_counters()}
	return counters
end

local function get_listeners()
	local rows = {}

	for name, list in pairs(event.active) do
		for _, data in pairs(list) do
			if data.cpu_time then
				rows[#rows + 1] = {
					name = tostring(name) .. " " .. tostring(data.id),
					time = data.cpu_time,
					calls = data.cpu_calls,
					data = data,
				}
			end
		end
	end

	return rows
end

local function begin_measuring()
	measuring = true
	steps, step_time, step_listeners = 0, 0, 0
	base = table.shallow_copy(counts)
	cpu_timing.Enable()

	for _, row in ipairs(get_listeners()) do
		row.data.cpu_time, row.data.cpu_calls = 0, 0
	end

	collectgarbage()
	heap_before = collectgarbage("count")

	if has_log then
		log.gc_watch(true)

		if JITLOG then
			local options = os.getenv("ARENA_ALLOC") == "1" and
				{traces = false, profile = true, interval = 1000, alloc_count = 200} or
				{traces = true, profile = true, interval = setting("ARENA_INTERVAL", 5)}

			if QUERIES then
				physics.ExecInWorker(
					"local _, path, options = ... require('jit.log').start(path, options)",
					JITLOG,
					options
				)
			else
				log.start(JITLOG, options)
			end
		end

		gc_before = get_gc()
	end
end

local function percentile(sorted, share)
	return sorted[math.max(math.ceil(#sorted * share), 1)] or 0
end

local function average(list)
	local sum = 0

	for i = 1, #list do
		sum = sum + list[i]
	end

	return sum / math.max(#list, 1)
end

local function report()
	if JITLOG and has_log then
		if QUERIES then
			physics.ExecInWorker("require('jit.log').stop()")
		else
			log.stop()
		end
	end

	local gc_after = has_log and get_gc()
	collectgarbage()
	local heap_after = collectgarbage("count")
	local saved = benchmark_results.New(RENDER_3D and "jrpg arena 3d" or "jrpg arena")
	local mean, update_mean = average(frame_times), average(update_times)
	local third = math.floor(FRAMES / 3)
	local parts = {}

	for part = 0, 2 do
		local sum = 0

		for i = part * third + 1, (part + 1) * third do
			sum = sum + frame_times[i]
		end

		parts[part + 1] = ("%.2f"):format(sum / third)
	end

	local sorted = table.shallow_copy(frame_times)
	table.sort(sorted)
	logf(
		"[ARENA] %d npcs, %d frames: avg %.2f ms (thirds %s), p50 %.2f p95 %.2f p99 %.2f max %.2f ms, update %.2f ms\n",
		NPCS,
		FRAMES,
		mean,
		table.concat(parts, " "),
		percentile(sorted, 0.5),
		percentile(sorted, 0.95),
		percentile(sorted, 0.99),
		sorted[#sorted],
		update_mean
	)
	local seconds = measured_time
	logf(
		"[ARENA] %.2f physics updates a frame of %.1f ms each, their listeners take %.2f ms a frame, the game runs at %.0f%% of real time\n",
		steps / FRAMES,
		step_time / steps * 1000,
		step_listeners / FRAMES * 1000,
		step_time / (mean * FRAMES / 1000) * 100
	)
	logf(
		"[ARENA] per simulated second: %.1f hits, %.1f magic, %.1f status, %.1f blocked, %.0f damage, %.2f deaths, %.2f spawns\n",
		(counts.hits - base.hits) / seconds,
		(counts.magic - base.magic) / seconds,
		(counts.status - base.status) / seconds,
		(counts.blocked - base.blocked) / seconds,
		(counts.dealt - base.dealt) / seconds,
		(counts.deaths - base.deaths) / seconds,
		(counts.spawned - base.spawned) / seconds
	)

	if RENDER_3D then logf("[ARENA] gpu frame %.2f ms\n", gpu_sum / FRAMES) end

	saved:Add("frame/avg_ms", mean, mean * 0.05, "ms")
	saved:Add("frame/p95_ms", percentile(sorted, 0.95), mean * 0.1, "ms")
	saved:Add("update/avg_ms", update_mean, update_mean * 0.05, "ms")

	if has_log then
		local gc_ms = average(gc_times)
		local allocations, bytes = average(alloc_counts), average(alloc_bytes)
		table.sort(gc_times)
		logf(
			"[GC] %.0f allocations and %.1f KB a frame, collector %.2f ms a frame (p95 %.2f, max %.2f), %d cycles, live heap %.0f -> %.0f MB\n",
			allocations,
			bytes / 1024,
			gc_ms,
			percentile(gc_times, 0.95),
			gc_times[#gc_times],
			gc_after[4] - gc_before[4],
			heap_before / 1024,
			heap_after / 1024
		)
		saved:Add("gc/allocations", allocations, allocations * 0.05, "")
		saved:Add("gc/kilobytes", bytes / 1024, bytes / 1024 * 0.05, "KB")
		saved:Add("gc/collector_ms", gc_ms, gc_ms * 0.1, "ms")
	end

	table.sort(worst, function(a, b)
		return a.ms > b.ms
	end)

	for i = 1, math.min(5, #worst) do
		logf(
			"[ARENA] slow frame %d: %.1f ms, collector %.1f ms, spawned %s\n",
			worst[i].frame,
			worst[i].ms,
			worst[i].gc,
			worst[i].spawned
		)
	end

	local rows = get_listeners()

	table.sort(rows, function(a, b)
		return a.time > b.time
	end)

	for i = 1, math.min(TOP, #rows) do
		logf(
			"[LISTENER] %7.3f ms a frame %7.1f calls  %s\n",
			rows[i].time / FRAMES * 1000,
			rows[i].calls / FRAMES,
			rows[i].name
		)
	end

	saved:Finish()
	system.ShutDown(0)
end

local gc_last_ns, gc_last_bytes, gc_last_count = 0, 0, 0
local last_spawned = 0

if not REALTIME then system.SetFixedFrameTime(DT) end

if PLAYER then setup_player() end

event.AddListener(
	"PhysicsUpdate",
	"arena_start",
	function(dt)
		steps = steps + 1
		step_time = step_time + dt
		step_start = system.GetTime()
	end,
	{priority = 100000}
)

event.AddListener(
	"PhysicsUpdate",
	"arena_stop",
	function()
		step_listeners = step_listeners + system.GetTime() - step_start
	end,
	{priority = -100000}
)

event.AddListener(
	"PreUpdate",
	"arena",
	function()
		update_start = system.GetTime()

		for i = #fighters, 1, -1 do
			if not fighters[i]:IsValid() or fighters[i].health:IsDead() then
				table.remove(fighters, i)
				counts.deaths = counts.deaths + 1
			end
		end

		if frame % SPAWN_EVERY == 0 and #fighters < NPCS then spawn() end
	end,
	{priority = 1000}
)

event.AddListener(
	"LateUpdate",
	"arena",
	function()
		if measuring then
			update_times[#update_times + 1] = (system.GetTime() - update_start) * 1000
		end
	end,
	{priority = -1000}
)

event.AddListener(
	"PostUpdate",
	"arena",
	function()
		local now = system.GetTime()
		frame = frame + 1

		if measuring then
			local ms = (now - last_frame_end) * 1000
			measured_time = measured_time + system.GetFrameTime()
			local collector = 0
			frame_times[#frame_times + 1] = ms

			if has_log then
				local ns, bytes, count = log.gc_counters()
				collector = (ns - gc_last_ns) / 1e6
				gc_times[#gc_times + 1] = collector
				alloc_bytes[#alloc_bytes + 1] = bytes - gc_last_bytes
				alloc_counts[#alloc_counts + 1] = count - gc_last_count
			end

			if RENDER_3D then gpu_sum = gpu_sum + gpu_timing.GetMilliseconds("gpu_frame") end

			if ms > 25 then
				worst[#worst + 1] = {
					ms = ms,
					frame = #frame_times,
					gc = collector,
					spawned = counts.spawned - last_spawned,
				}
			end

			if #frame_times == FRAMES then
				event.RemoveListener("PostUpdate", "arena")
				report()
				return
			end
		elseif frame >= WARMUP then
			begin_measuring()
		end

		last_spawned = counts.spawned

		if has_log then gc_last_ns, gc_last_bytes, gc_last_count = log.gc_counters() end

		last_frame_end = system.GetTime()
	end,
	{priority = -1000}
)
