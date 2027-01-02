-- glw: --3d --background --no-audio --exit-on-error
-- a level being played in: npcs walk, fight and are replaced, props, lights and npcs come and go, a fast camera streams what it
-- passes. Ends with an error when the npcs stood still or when something made here is left in the end.
-- Every frame is 1/30 s of the game however long it took, so each run has the same amount of game in it, but not the same
-- fight: models and shaders finish on threads. Compare several runs, and the hits and deaths along with the times.
-- PLAY_LEVEL (island or hotel), PLAY_LINES (rows rendered before upscaling, 64 leaves the cpu alone), PLAY_FRAMES (frames of a
-- phase), PLAY_SEED, PLAY_TOP (rows of listeners, and of gpu passes when all lines are rendered) and PLAY_PHASES (names with commas, all by default) are read from the environment.
-- With the jit.log fork (local_stuff/LuaJIT-Profiler/src/luajit) PLAY_JITLOG=path logs the phases in PLAY_LOG_PHASES
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local commands = import("goluwa/cli/commands.lua")
local cpu_timing = import("goluwa/cpu_timing.lua")
local benchmark_results = import("goluwa/benchmark_results.lua")
local render = import("goluwa/render/render.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local startup_ready = import("goluwa/render3d/core/startup_ready.lua")
local View = import("goluwa/render3d/core/view.lua")
local Material = import("goluwa/render3d/material/material.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Entity = import("goluwa/entities/entity.lua")
local players = import("goluwa/network/players.lua")
local fluid = import("goluwa/physics/fluid.lua")
local RigidBody = import("goluwa/entities/components/rigid_body.lua")
local GridNav = import("goluwa/navigation/grid_nav.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local npcs = import("lua/npcs.lua")
local DT = 1 / 30
local LEVELS = {
	-- a beach with jungle behind it
	island = {
		map = "cry:island",
		center = Vec3(1746, 101.1, -3157),
		watch = {Vec3(1741, 103.5, -3145), Vec3(1745, 103.5, -3143)},
		walk = {
			Vec3(1742, 102.5, -3142),
			Vec3(1746, 102.7, -3158),
			Vec3(1749.5, 103.2, -3177),
			Vec3(1757.5, 105.5, -3194),
		},
		fly = {
			Vec3(1742, 106, -3142),
			Vec3(1700, 120, -3160),
			Vec3(1560, 135, -3200),
			Vec3(1430, 125, -3230),
			Vec3(1526, 135, -2640),
			Vec3(1727, 125, -2720),
		},
		animals = {"crab", "turtle", "chicken", "frog", "seagull"},
	},
	-- a street between houses, full of things lying about
	hotel = {
		map = "source:a3_hotel_street",
		center = Vec3(8, 1.9, -36.5),
		watch = {Vec3(-1, 3, -38.5), Vec3(-1, 3, -40)},
		walk = {
			Vec3(13.5, 3, -35.5),
			Vec3(8, 3.4, -36.5),
			Vec3(0.5, 3, -38),
			Vec3(-3, 3, -39.5),
			Vec3(-8, 3, -42),
		},
		fly = {
			Vec3(13.5, 3, -35.5),
			Vec3(-0.5, 3, -18),
			Vec3(-16, 6, -27),
			Vec3(-34, 8, -14),
			Vec3(27, 15, -44),
		},
		animals = {},
	},
}
local PEOPLE = {
	"citizen",
	"metrocop",
	"mannequin",
	"rebel",
	"combine_soldier",
	"mossman",
	"citizen_female",
	"combine_guard",
	"mannequin_female",
	"barney",
	"combine_elite",
	"person",
}
local WEAPONS = {
	"weapon_hl2_smg1",
	"weapon_hl2_ar2",
	"weapon_hl2_shotgun",
	"weapon_hl2_pistol",
	"weapon_hl2_crowbar",
	"weapon_hl2_357",
}
local PROPS = {
	"models/props_junk/wood_crate001a.mdl",
	"models/props_c17/oildrum001.mdl",
	"models/props_c17/furnituredrawer001a.mdl",
	"models/props_junk/wood_pallet001a.mdl",
}
local CROWD = 24
local REACH = 18
local ROOM = 6000
local SEA_REACH = 40
local SEA_DEPTH = 0.5
local SPAWN_EVERY = 10
local REPLACE_EVERY = 45
local PROP_EVERY = 3
local SEND_CHANCE = 0.02
local LIGHT_EVERY = 15
local KEPT_PROPS = 60
local KEPT_LIGHTS = 12
local SETTLE_TIME = 3
local LONG_FRAME = 3
local CLEAN_FRAMES = 90
local MIN_WALKED = 0.15

local function setting(name, default)
	return tonumber(os.getenv(name)) or default
end

local level_name = os.getenv("PLAY_LEVEL") or "island"
local level = assert(LEVELS[level_name], "PLAY_LEVEL is island or hotel")
local LINES = setting("PLAY_LINES", nil)
local FRAMES = setting("PLAY_FRAMES", 160)
local SEED = setting("PLAY_SEED", 1)
local TOP = setting("PLAY_TOP", 12)
local JITLOG = os.getenv("PLAY_JITLOG")
local LOG_PHASES = os.getenv("PLAY_LOG_PHASES") or "crowd,fight,churn,all"
-- what goes on in each: how fast the camera goes along which way, nil to watch the middle, and who and what comes and goes
local PHASES = {
	{name = "quiet", way = "walk", speed = 4},
	{name = "arrive", crowd = true, frames = CROWD * SPAWN_EVERY},
	{name = "crowd", crowd = true},
	{name = "fight", crowd = true, fight = true},
	{name = "churn", crowd = true, churn = true},
	{name = "all", way = "fly", speed = 25, crowd = true, fight = true, churn = true},
}
local agents, props, lights = {}, {}, {}
-- everything spawned here, also the bodies of who died
local made = setmetatable({}, {__mode = "k"})
local counts = {
	spawned = 0,
	walked = 0,
	arrived = 0,
	failed = 0,
	hits = 0,
	deaths = 0,
	props = 0,
	lights = 0,
}
local room, sea = {}, {}
local view, player
local phase_index, phase, phase_frame = 0, nil, 0
local sample
local note = ""
local results = benchmark_results.New("level play " .. level_name .. (LINES and " " .. LINES or ""))
math.randomseed(SEED)

local function pick(list)
	return list[math.random(#list)]
end

local function remove_agent(i)
	local agent = table.remove(agents, i)

	if agent.entity:IsValid() then agent.entity:Remove() end
end

do
	local function add_agent(entity, name)
		entity:AddLocalListener("OnNPCArrived", function()
			counts.arrived = counts.arrived + 1
		end)

		entity:AddLocalListener("OnNPCPathFailed", function()
			counts.failed = counts.failed + 1
		end)

		made[entity] = true
		agents[#agents + 1] = {entity = entity, name = name, position = entity.transform:GetPosition():Copy()}
		counts.spawned = counts.spawned + 1
	end

	function level.SpawnPerson(fight)
		local index = counts.spawned
		local name = PEOPLE[index % #PEOPLE + 1]
		local start = system.GetTime()
		add_agent(
			npcs.Spawn(
				name,
				pick(room) + Vec3(0, 0.05, 0),
				math.randomf(-math.pi, math.pi),
				{
					Faction = fight and (index % 2 == 0 and "friend" or "enemy") or "neutral",
					Weapon = fight and WEAPONS[index % #WEAPONS + 1] or nil,
					FearCap = fight and 0 or nil,
				}
			),
			name
		)
		note = note .. (
				" spawned %s in %.0f ms"
			):format(name, (system.GetTime() - start) * 1000)

		if fight then agents[#agents].entity.ai_controller:SetAttackRange(REACH * 2) end
	end

	function level.SpawnAnimals()
		for i, name in ipairs(level.animals) do
			for _ = 1, 2 do
				local spot = npcs.FindKinematicSpot(name, level.center, REACH)

				if spot then
					add_agent(npcs.Spawn(name, spot, 0, {Home = level.center}), name)
				end
			end
		end
	end
end

local function spawn_prop()
	local index = counts.props
	counts.props = index + 1
	local position = (sea[1] and index % 3 == 0 and pick(sea) or pick(room)) + Vec3(0, 3, 0)
	local entity

	if index % 2 == 0 then
		entity = shapes.Box{
			Position = position,
			Size = Vec3(0.5, 0.5, 0.5),
			Material = level.material,
			RigidBody = {MotionType = "dynamic"},
		}
	else
		local path = PROPS[index % #PROPS + 1]
		entity = Entity.New{
			Name = "level_play_prop",
			transform = {Position = position},
			visual = {ModelPath = path},
			rigid_body = {ShapeModelPath = path, RequireShapeModel = true, MotionType = "dynamic"},
		}
	end

	made[entity] = true
	props[#props + 1] = entity

	if #props > KEPT_PROPS then table.remove(props, 1):Remove() end
end

local function spawn_light()
	counts.lights = counts.lights + 1
	local entity = Entity.New{
		Name = "level_play_light",
		transform = {Position = pick(room) + Vec3(0, 2, 0)},
		light_point = {
			Color = Color(math.randomf(0.3, 1), math.randomf(0.3, 1), math.randomf(0.3, 1), 1),
			Lumen = 2000,
		},
	}
	made[entity] = true
	lights[#lights + 1] = entity

	if #lights > KEPT_LIGHTS then table.remove(lights, 1):Remove() end
end

local function play()
	if phase_frame == 1 and phase.crowd and #agents == 0 then
		level.SpawnAnimals()
	end

	for i = #agents, 1, -1 do
		local agent = agents[i]
		local entity = agent.entity

		if not entity:IsValid() or entity.health:IsDead() then
			-- the body goes by itself after a while, as in the game
			table.remove(agents, i)
			counts.deaths = counts.deaths + 1
		else
			local position = entity.transform:GetPosition()
			local dx, dz = position.x - agent.position.x, position.z - agent.position.z
			counts.walked = counts.walked + math.min(math.sqrt(dx * dx + dz * dz), 1)
			agent.position:CopyFrom(position)
			local ai = entity.ai_controller

			-- on its own an npc often picks a place it cannot get to
			if
				ai.Owner.character_movement and
				not phase.fight and
				not ai:IsMoving()
				and
				math.random() < SEND_CHANCE
			then
				ai:MoveTo(pick(room))
			end
		end
	end

	if phase.crowd and phase_frame % SPAWN_EVERY == 0 then
		if #agents < CROWD + #level.animals * 2 then
			level.SpawnPerson(phase.fight)
		elseif
			phase.fight and
			not agents[1].entity.weapon_holder or
			phase.fight and
			phase_frame <= CROWD * 3
		then
			remove_agent(1)
		end
	end

	if phase.churn then
		if phase_frame % PROP_EVERY == 0 then spawn_prop() end

		if phase_frame % LIGHT_EVERY == 0 then spawn_light() end

		if phase_frame % REPLACE_EVERY == 0 then remove_agent(math.random(#agents)) end
	end
end

local function get_point(way, distance)
	local count = #way
	local i = 1

	while true do
		local a, b = way[i], way[i % count + 1]
		local length = a:Distance(b)

		if distance <= length then return a + (b - a) * (distance / length), b - a end

		distance = distance - length
		i = i % count + 1
	end
end

local function aim_view()
	local position, direction

	if phase.way then
		position, direction = get_point(level[phase.way], phase_frame * DT * phase.speed)
	else
		local sway = math.sin(phase_frame * DT * 0.5) * 0.5 + 0.5
		position = level.watch[1] + (level.watch[2] - level.watch[1]) * sway
		direction = level.center + Vec3(0, 0.8, 0) - position
	end

	local flat = math.sqrt(direction.x ^ 2 + direction.z ^ 2)
	view:SetPosition(position)
	view:SetRotation(
		QuatDeg3(
			math.deg(math.atan2(direction.y, flat)),
			math.deg(math.atan2(-direction.x, -direction.z)),
			0
		)
	)
end

local function each_listener(fn)
	for name, list in pairs(event.active) do
		if type(name) == "string" then
			for _, data in pairs(list) do
				if data.cpu_time then fn(name, data) end
			end
		end
	end
end

local function start_sample()
	sample = {
		times = {},
		busy = {},
		gpu = 0,
		garbage = 0,
		long = {},
		counts = table.shallow_copy(counts),
		mark = system.GetTime(),
		wait = render.GetWaitTime(),
		heap = collectgarbage("count"),
	}

	if not LINES then gpu_timing.BeginCapture() end

	each_listener(function(_, data)
		data.cpu_time, data.cpu_calls, data.cpu_before = 0, 0, 0
	end)
end

local function take_sample()
	local now, wait, heap = system.GetTime(), render.GetWaitTime(), collectgarbage("count")
	local ms = (now - sample.mark) * 1000
	local waited = (wait - sample.wait) * 1000
	sample.times[#sample.times + 1] = ms
	sample.busy[#sample.busy + 1] = ms - waited
	sample.gpu = sample.gpu + gpu_timing.GetMilliseconds("gpu_frame")
	sample.garbage = sample.garbage + math.max(heap - sample.heap, 0)
	local most, by, by_data = 0, "?"

	each_listener(function(name, data)
		local time = data.cpu_time - (data.cpu_before or 0)
		data.cpu_before = data.cpu_time

		if time > most then most, by, by_data = time, name, data end
	end)

	sample.long[#sample.long + 1] = {
		frame = phase_frame,
		ms = ms,
		waited = waited,
		most = most * 1000,
		by = by_data and by .. " " .. tostring(by_data.id) or by,
		note = note,
	}
	note = ""
	sample.mark, sample.wait, sample.heap = system.GetTime(), wait, collectgarbage("count")
end

local function summarize(list)
	local sorted, sum = table.shallow_copy(list), 0
	table.sort(sorted)

	for i = 1, #sorted do
		sum = sum + sorted[i]
	end

	return sum / #sorted,
	sorted[math.ceil(#sorted * 0.5)],
	sorted[math.ceil(#sorted * 0.95)],
	sorted[#sorted]
end

local function finish_phase()
	local frames = #sample.times
	local seconds = frames * DT
	local average, median, p95, worst = summarize(sample.times)
	local busy_average, busy_median, busy_p95 = summarize(sample.busy)
	local name = phase.name
	logf(
		"[PLAY] %-7s %d frames: avg %.1f p50 %.1f p95 %.1f max %.0f ms, without waiting for the gpu avg %.1f p50 %.1f p95 %.1f, gpu %.1f ms, garbage %.0f KB a frame\n",
		name,
		frames,
		average,
		median,
		p95,
		worst,
		busy_average,
		busy_median,
		busy_p95,
		sample.gpu / frames,
		sample.garbage / frames
	)
	local before = sample.counts
	local walked = (counts.walked - before.walked) / seconds / math.max(#agents, 1)
	logf(
		"[PLAY]         %d npcs walking %.2f m/s on average, %d arrived and %d gave up, %d spawned, %d hits, %d deaths, %d props and %d lights made, %d bodies\n",
		#agents,
		walked,
		counts.arrived - before.arrived,
		counts.failed - before.failed,
		counts.spawned - before.spawned,
		counts.hits - before.hits,
		counts.deaths - before.deaths,
		counts.props - before.props,
		counts.lights - before.lights,
		#RigidBody.Instances
	)

	if name == "crowd" and walked < MIN_WALKED then
		error(("the npcs stand still: %.2f m/s on average"):format(walked))
	end

	table.sort(sample.long, function(a, b)
		return a.ms > b.ms
	end)

	for i = 1, 4 do
		local long = sample.long[i]

		if long and long.ms > median * LONG_FRAME then
			logf(
				"[PLAY]         frame %d took %.0f ms, %.0f of it waiting for the gpu, %.0f in %s.%s\n",
				long.frame,
				long.ms,
				long.waited,
				long.most,
				long.by,
				long.note
			)
		end
	end

	local rows = {}

	each_listener(function(event_name, data)
		rows[#rows + 1] = {
			time = data.cpu_time / frames * 1000,
			name = event_name .. " " .. tostring(data.id),
		}
	end)

	table.sort(rows, function(a, b)
		return a.time > b.time
	end)

	for i = 1, math.min(TOP, #rows) do
		logf("[PLAY]         %6.2f ms  %s\n", rows[i].time, rows[i].name)
	end

	if not LINES then
		local groups = gpu_timing.EndCapture().groups

		for i = 1, math.min(TOP, #groups) do
			logf("[PLAY]         %6.2f ms  gpu %s\n", groups[i].ms, groups[i].label)
		end
	end

	results:Add(name .. "/p50_ms", median, median * 0.04, "ms")
	results:Add(name .. "/busy_ms", busy_average, busy_average * 0.05, "ms")
	results:Add(name .. "/busy_p50_ms", busy_median, busy_median * 0.04, "ms")
	results:Add(name .. "/p95_ms", p95, p95 * 0.08, "ms")
	results:Add(name .. "/max_ms", worst, worst * 0.2, "ms")
	results:Add(name .. "/gpu_ms", sample.gpu / frames, sample.gpu / frames * 0.04, "ms")
	results:Add(
		name .. "/garbage_kb",
		sample.garbage / frames,
		sample.garbage / frames * 0.1,
		"KB"
	)
end

-- where there is room to walk from the middle, and where it is deep enough for crates to float
local function survey()
	local nav = GridNav.New(0.3, 1.4, 0.35, 1.2)
	nav.max_nodes = ROOM
	local search = nav:BeginSearch(level.center, level.center + Vec3(4000, 0, 0))
	nav:Step(search, math.huge)

	for _, node in pairs(search.nodes) do
		local point = Vec3(node.ix * nav.cell, node.y, node.iz * nav.cell)

		if node.closed then
			local distance = point:Distance(level.center)
			local depth = fluid.HasRegions() and fluid.GetDepth(point.x, point.y, point.z)

			if depth and depth > SEA_DEPTH then
				if distance < SEA_REACH then sea[#sea + 1] = point end
			elseif distance < REACH and (not depth or depth < 0) then
				room[#room + 1] = point
			end
		end
	end

	assert(#room > 100, "there is no room to walk")

	-- the nodes come in any order
	local function by_place(a, b)
		if a.x ~= b.x then return a.x < b.x end

		if a.z ~= b.z then return a.z < b.z end

		return a.y < b.y
	end

	table.sort(room, by_place)
	table.sort(sea, by_place)
end

local get_world

do
	local function add(entity, list)
		for _, child in ipairs(entity:GetChildren()) do
			list[child] = true
			list[1] = list[1] + 1
			add(child, list)
		end

		return list
	end

	function get_world()
		return add(Entity.World, {0})
	end
end

local world_before, bodies_before, heap_before

local function clean()
	for entity in pairs(made) do
		if entity:IsValid() then entity:Remove() end
	end
end

-- effects keep entities of their own to use again, so only the limbs, bodies and props of what was made here have to be gone
local function finish()
	collectgarbage()
	collectgarbage()
	local now, heap = get_world(), collectgarbage("count")
	local kinds, names, lost = {}, {}, {}

	for entity in pairs(now) do
		if entity ~= 1 and not world_before[entity] then
			local name = entity:GetName()
			kinds[name] = (kinds[name] or 0) + 1

			if made[entity] or entity.ragdoll_part then lost[#lost + 1] = name end
		end
	end

	for name, count in pairs(kinds) do
		names[#names + 1] = count .. " " .. name
	end

	table.sort(names)
	logf(
		"[PLAY] entities %d -> %d, bodies %d -> %d, lua memory %.0f -> %.0f MB\n",
		world_before[1],
		now[1],
		bodies_before,
		#RigidBody.Instances,
		heap_before / 1024,
		heap / 1024
	)
	logf("[PLAY] new since the start: %s\n", table.concat(names, ", "))
	results:Add("memory_kept_mb", (heap - heap_before) / 1024, 5, "MB")
	results:Finish()

	if lost[1] then error("still in the world: " .. table.concat(lost, ", ")) end

	system.ShutDown(0)
end

local function begin()
	player = players.GetLocal()
	player.health:SetUnkillable(true)
	player.character_movement:TeleportTo(level.center + Vec3(0, 0.1, 0))
	survey()
	level.material = Material.FromConfig{Color = Color(0.5, 0.35, 0.2, 1), Roughness = 0.8, Metallic = 0}
	view = View.New{Priority = 100, HideHud = true}:Activate()

	if LINES then pvars.SetSession("r_upscale_height", LINES) end

	system.SetFixedFrameTime(DT)
	cpu_timing.Enable()
	collectgarbage()
	collectgarbage()
	heap_before = collectgarbage("count")
	world_before, bodies_before = get_world(), #RigidBody.Instances
	logf(
		"[PLAY] %s: %d spots to walk on, %d in the sea, %d entities, %d bodies\n",
		level_name,
		#room,
		#sea,
		world_before[1],
		#RigidBody.Instances
	)
end

event.AddListener(
	"ModifyDamage",
	"level_play",
	function(_, info)
		if not info.Cancel then counts.hits = counts.hits + 1 end
	end,
	{priority = -1000}
)

local selected = os.getenv("PLAY_PHASES")
local frame, loaded_at = 0, nil
local has_log, jit_log = pcall(require, "jit.log")
local logging = false

local function next_phase()
	repeat
		phase_index = phase_index + 1
		phase = PHASES[phase_index]	
	until not phase or not selected or ("," .. selected .. ","):find("," .. phase.name .. ",", 1, true)

	phase_frame = 0

	if JITLOG and has_log then
		local wanted = phase and
			(
				"," .. LOG_PHASES .. ","
			):find("," .. phase.name .. ",", 1, true) ~= nil

		if wanted and not logging then
			jit_log.start(JITLOG, {traces = true, profile = true, interval = 5})
			logging = true
		elseif logging and not wanted then
			jit_log.stop()
			logging = false
		end
	end

	if phase then
		math.randomseed(SEED + phase_index)
		aim_view()
	else
		clean()
	end
end

event.AddListener(
	"PreUpdate",
	"level_play",
	function()
		frame = frame + 1

		if frame == 3 then commands.RunString("map " .. level.map) end

		if frame < 5 or not view and startup_ready.IsLoadingScene() then return end

		if not view then
			loaded_at = loaded_at or system.GetTime()

			if system.GetTime() - loaded_at > SETTLE_TIME then
				begin()
				next_phase()
			end

			return
		end

		phase_frame = phase_frame + 1

		if phase then
			aim_view()
			play()
		end
	end,
	{priority = 1000}
)

event.AddListener(
	"PostUpdate",
	"level_play",
	function()
		if not view then return end

		if not phase then
			if phase_frame > CLEAN_FRAMES then finish() end

			return
		end

		if phase_frame == 0 then return end

		if phase_frame == 1 then
			start_sample()
			return
		end

		take_sample()

		if phase_frame > (phase.frames or FRAMES) then
			finish_phase()
			next_phase()
		end
	end,
	{priority = -1000}
)
