-- npcs fight each other headless and faster than time, in several processes, and what came of it is printed:
-- luajit glw --headless --no-audio lua ./addons/jrpg/lua/examples/jrpg_duels.lua
-- BUDGET (seconds it takes), JOBS (processes), SEED, HEALTH, LIMIT (seconds until a fight is a draw) and
-- WEAPONS ("sword,sword+shield") are read from the environment
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local physics = import("goluwa/physics.lua")
local Entity = import("goluwa/entities/entity.lua")
local npcs = import("lua/npcs.lua")
local duelist = import("lua/jrpg/duelist.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
import("lua/components/character_movement.lua")
import("lua/components/weapon_holder.lua")

-- the addons are there already unless physics is off
if not import("lua/weapons.lua").Definitions.weapon_staff then
	import("addons/game/lua/autorun/characters.lua")
	import("addons/jrpg/lua/autorun/weapons.lua")
	import("addons/jrpg/lua/autorun/jrpg.lua")
end

local function setting(name, default)
	return tonumber(os.getenv(name)) or default
end

local JOBS = setting("JOBS", 10)
-- a process that fights for another one, which adds it all up
local WORKER = os.getenv("WORKER") == "1"
local SEED = setting("SEED", 1)
local HEALTH = setting("HEALTH", 200)
local LIMIT = setting("LIMIT", 90)
local WEAPONS = (
	os.getenv("WEAPONS") or
	"sword,sword+shield,greatsword,rapier,rapier+shield,reaper,shovel,staff"
):split(",")
local KIND = os.getenv("KIND") or "alyx"
local DT = 1 / 60
local DISTANCE = 5
local PLAIN = {rarity = "common", bonus = 0, names = {}}
local START_LIMIT = 10
local BUDGET = setting("BUDGET", 45)
local clock = 0
local stats, wins, met = {}, {}, {}
local by_entity = {}
local causes = {}
local traits = {}

for _, name in ipairs(WEAPONS) do
	stats[name] = {
		fights = 0,
		wins = 0,
		draws = 0,
		endless = 0,
		seconds = 0,
		alive = 0,
		attacks = 0,
		hits = 0,
		blocked = 0,
		parried = 0,
		breaks = 0,
		dealt = 0,
		stunned = 0,
		guard = 0,
		tired = 0,
		left = 0,
	}
	wins[name], met[name] = {}, {}
end

local function create_fighter(name, position, yaw)
	local entity = npcs.Spawn(KIND, position, yaw, {Faction = "ffa", FearCap = 0, Health = HEALTH})
	entity.ai_controller:SetWander(false)
	local holder = entity.weapon_holder
	local blade, shield = name:match("^(.-)%+(.+)$")
	holder:Equip(holder:Give("weapon_" .. (blade or name), PLAIN), "right")

	if shield then
		holder:Equip(holder:Give("weapon_" .. shield, PLAIN), "left")
	else
		holder:EmptyLeftHand()
	end

	local fighter = {entity = entity, name = name, stats = stats[name]}
	by_entity[entity] = fighter
	return fighter
end

local function start(a, b)
	local arena = {time = 0}

	-- who is made first thinks first, so they take turns at it
	if math.random() < 0.5 then a, b = b, a end

	arena.a = create_fighter(a, Vec3(0, 0.05, DISTANCE / 2), 0)
	arena.b = create_fighter(b, Vec3(0, 0.05, -DISTANCE / 2), math.pi)
	arena.a.entity.ai_controller:SetGrudge(arena.b.entity)
	arena.b.entity.ai_controller:SetGrudge(arena.a.entity)
	return arena
end

local function finish(arena, winner)
	local a, b = arena.a, arena.b

	for _, fighter in ipairs{a, b} do
		local own = fighter.stats
		own.fights = own.fights + 1
		own.seconds = own.seconds + arena.time

		if not winner then own.draws = own.draws + 1 end
	end

	-- whether it is any good to guard more or to react faster than the other
	if winner then
		local mind, other = winner.entity.ai_controller.duel, (winner == a and b or a).entity.ai_controller.duel

		if mind and other then
			for trait in pairs(duelist.Traits) do
				local row = traits[trait] or {name = trait, fights = 0, higher = 0}
				traits[trait] = row
				row.fights = row.fights + 1
				row.higher = row.higher + (mind[trait] > other[trait] and 1 or 0)
			end
		end
	elseif not a.entity.health:IsDead() then
		a.stats.endless = a.stats.endless + 1
		b.stats.endless = b.stats.endless + 1

		if os.getenv("DEBUG") then
			for _, fighter in ipairs{a, b} do
				local e = fighter.entity
				local ai, runner = e.ai_controller, e.move_runner
				logn(
					"endless ",
					fighter.name,
					" health ",
					e.health:GetHealth(),
					" at ",
					e.transform:GetPosition(),
					" mood ",
					ai.Mood,
					" fear ",
					ai.Fear,
					" anger ",
					ai.Anger,
					" target ",
					ai.target,
					" move ",
					runner and runner.move and runner.move.Name,
					" stamina ",
					e.rpg and e.rpg:GetStamina(),
					" tired ",
					ai.duel and ai.duel.tired,
					" limp ",
					e.ragdoll.Limp,
					" action ",
					(e.character_pose:GetActiveAction()),
					" far ",
					ai.far
				)
			end
		end
	end

	met[a.name][b.name] = (met[a.name][b.name] or 0) + 1

	if a.name ~= b.name then
		met[b.name][a.name] = (met[b.name][a.name] or 0) + 1
	end

	if winner then
		local loser = winner == a and b or a
		winner.stats.wins = winner.stats.wins + 1
		winner.stats.left = winner.stats.left + winner.entity.health:GetHealth() / HEALTH
		wins[winner.name][loser.name] = (wins[winner.name][loser.name] or 0) + 1
	end

	for _, fighter in ipairs{a, b} do
		by_entity[fighter.entity] = nil
		fighter.entity:Remove()
	end
end

local function get_cause(fighter, info)
	local runner = fighter.entity.move_runner
	local move = runner and runner.move
	local name = fighter.name:match("^[^+]+") .. " " .. (
			move and
			move.Name or
			info.Status and
			"status" or
			"other"
		)
	local cause = causes[name] or {name = name, hits = 0, dealt = 0, used = 0, blocked = 0}
	causes[name] = cause
	return cause
end

event.AddListener(
	"ModifyDamage",
	"duels",
	function(victim, info)
		local fighter = by_entity[victim]
		local attacker = info.Attacker and by_entity[info.Attacker]

		if not fighter or not attacker or attacker == fighter then return end

		local own, cause = attacker.stats, get_cause(attacker, info)

		if info.Block == "parry" then
			own.parried = own.parried + 1
		elseif info.Block == "block" then
			own.blocked = own.blocked + 1
			cause.blocked = cause.blocked + 1
		elseif info.Block == "broken" then
			own.breaks = own.breaks + 1
		elseif not info.Cancel and not info.Status then
			own.hits = own.hits + 1
			cause.hits = cause.hits + 1
		end

		if not info.Cancel then
			local dealt = math.min(info.Damage, victim.health:GetHealth())
			own.dealt = own.dealt + dealt
			cause.dealt = cause.dealt + dealt

			if victim.rpg and victim.rpg:IsStunned() and info.Block ~= "broken" then
				own.stunned = own.stunned + dealt
			end
		end
	end,
	{priority = -1000}
)

local function track(fighter)
	local entity, own = fighter.entity, fighter.stats
	local runner = entity.move_runner
	own.alive = own.alive + DT

	if entity.character_pose:IsBlocking() then own.guard = own.guard + DT end

	if entity.ai_controller.duel and entity.ai_controller.duel.tired then
		own.tired = own.tired + DT
	end

	if runner and runner.move and runner.rewind_origin ~= fighter.swing then
		fighter.swing = runner.rewind_origin
		own.attacks = own.attacks + 1
		local cause = get_cause(fighter, {})
		cause.used = cause.used + 1
	end
end

local function count_duels()
	local count = 0

	for _, own in pairs(stats) do
		count = count + own.fights / 2
	end

	return count
end

local function report()
	local function percent(a, b)
		return b > 0 and ("%.0f%%"):format(a / b * 100) or "-"
	end

	logn(
		(
			"%d duels, %d health, seed %d, %.0f s of fighting"
		):format(count_duels(), HEALTH, SEED, clock)
	)
	logn(
		(
			"%-15s %6s %6s %7s %7s %6s %7s %7s %7s %7s %7s %7s %8s %7s"
		):format(
			"",
			"wins",
			"draws",
			"endless",
			"seconds",
			"dps",
			"landed",
			"blocked",
			"parried",
			"breaks",
			"guard",
			"tired",
			"stunned",
			"left"
		)
	)

	table.sort(WEAPONS, function(a, b)
		return stats[a].wins / stats[a].fights > stats[b].wins / stats[b].fights
	end)

	for _, name in ipairs(WEAPONS) do
		local own = stats[name]
		local swings = own.hits + own.blocked + own.parried + own.breaks
		logn(
			(
				"%-15s %6s %6s %7s %7.1f %6.1f %7s %7s %7s %7.2f %7s %7s %8s %7s"
			):format(
				name,
				percent(own.wins, own.fights),
				percent(own.draws, own.fights),
				percent(own.endless, own.fights),
				own.seconds / own.fights,
				own.dealt / own.alive,
				percent(own.hits, swings),
				percent(own.blocked, swings),
				percent(own.parried, swings),
				own.breaks / own.fights,
				percent(own.guard, own.alive),
				percent(own.tired, own.alive),
				percent(own.stunned, own.dealt),
				percent(own.left, own.wins)
			)
		)
	end

	logn("\nwins of the row against the column")
	local header = {("%-15s"):format("")}

	for _, name in ipairs(WEAPONS) do
		header[#header + 1] = ("%15s"):format(name)
	end

	logn(table.concat(header))

	for _, a in ipairs(WEAPONS) do
		local row = {("%-15s"):format(a)}

		for _, b in ipairs(WEAPONS) do
			row[#row + 1] = ("%15s"):format(a == b and "" or percent(wins[a][b] or 0, met[a][b] or 0))
		end

		logn(table.concat(row))
	end

	logn("\nhow often the one with more of it wins")

	for name, row in pairs(traits) do
		logn(("%-15s %s"):format(name, percent(row.higher, row.fights)))
	end

	logn(("\n%-34s %6s %6s %8s %8s"):format("move", "used", "hits", "blocked", "dealt"))
	local sorted = {}

	for _, cause in pairs(causes) do
		sorted[#sorted + 1] = cause
	end

	table.sort(sorted, function(a, b)
		return a.dealt > b.dealt
	end)

	for i = 1, math.min(#sorted, 40) do
		local cause = sorted[i]
		logn(
			(
				"%-34s %6d %6d %8d %8.0f"
			):format(cause.name, cause.used, cause.hits, cause.blocked, cause.dealt)
		)
	end
end

local MARK = "duels "

local function write_table(kind, values)
	for name, row in pairs(values) do
		for key, value in pairs(row) do
			if type(value) == "number" then
				io.write(MARK, table.concat({kind, name, key, ("%.6f"):format(value)}, ";"), "\n")
			end
		end
	end
end

local function work()
	math.randomseed(SEED)
	physics.Initialize()
	system.SetFrameTime(DT)
	Entity.New{
		transform = {Position = Vec3(0, -0.5, 0), Scale = Vec3(400, 1, 400)},
		rigid_body = {
			MotionType = "static",
			WorldGeometry = true,
			Friction = 1,
			Shape = BoxShape.New(Vec3(1, 1, 1)),
		},
	}
	local pairings = {}

	for i, a in ipairs(WEAPONS) do
		for j = i + 1, #WEAPONS do
			pairings[#pairings + 1] = {a, WEAPONS[j]}
		end
	end

	local began = system.GetTime()
	-- every process begins with another pair, so that all of them have met as often when the time is up
	local next_pair = math.floor((SEED % JOBS) * #pairings / JOBS)
	local arena

	while true do
		if not arena then
			if system.GetTime() - began > BUDGET then break end

			arena = start(unpack(pairings[next_pair % #pairings + 1]))
			next_pair = next_pair + 1
		end

		clock = clock + DT
		arena.time = arena.time + DT
		system.SetElapsedTime(system.GetElapsedTime() + DT)
		physics.UpdateFixed(DT)
		event.Call("Update", DT)
		local a, b = arena.a, arena.b
		track(a)
		track(b)
		local dead_a, dead_b = a.entity.health:IsDead(), b.entity.health:IsDead()

		if dead_a or dead_b or arena.time > LIMIT then
			finish(arena, dead_a ~= dead_b and (dead_a and b or a) or nil)
			arena = nil
		elseif
			arena.time > START_LIMIT and
			not a.entity.move_runner and
			not b.entity.move_runner
		then
			error("nobody attacks: " .. a.name .. " and " .. b.name)
		end
	end

	write_table("stats", stats)
	write_table("wins", wins)
	write_table("met", met)
	write_table("causes", causes)
	write_table("traits", traits)
	write_table("clock", {all = {clock = clock}})
end

local function gather()
	local workers = {}

	for i = 1, JOBS do
		workers[i] = assert(
			io.popen(
				(
					"WORKER=1 JOBS=%d SEED=%d luajit glw --headless --no-audio --exit-on-error lua ./addons/jrpg/lua/examples/jrpg_duels.lua 2>&1"
				):format(JOBS, SEED * JOBS + i)
			)
		)
	end

	local into = {
		stats = stats,
		wins = wins,
		met = met,
		causes = causes,
		traits = traits,
		clock = {all = {}},
	}

	for i, worker in ipairs(workers) do
		local output = worker:read("*all")
		worker:close()
		local found = false

		for kind, name, key, value in output:gmatch(MARK .. "([^;\n]+);([^;\n]+);([^;\n]+);([^;\n]+)") do
			found = true
			local values = into[kind]
			values[name] = values[name] or {name = name}
			values[name][key] = (values[name][key] or 0) + tonumber(value)
		end

		if not found then
			error("process " .. i .. " did not finish:\n" .. output:sub(-2000))
		end
	end

	clock = into.clock.all.clock
	report()
end

if WORKER then work() else gather() end

system.ShutDown(0)
