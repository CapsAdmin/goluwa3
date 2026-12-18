local conditions = import("goluwa/conditions.lua")
local npc_motor = import("lua/npc_motor.lua")
-- what an npc needs and how its body is, each 0..1, changing with time, with what it does and with the weather. A
-- kind lists its drives in its definition's Drives: a drive's name with true, or with a table of settings (Rate scales
-- how fast it changes, Start is the range it starts in), or with false to leave out one every kind has by default.
-- Drives = false leaves out all of them. A drive's Default(agent) says whether a kind that does not list it has it. What a drive reads from the agent: posture ("sleep", "sit", "bask", "groom",
-- "bathe" or nil), flying, in_water and drive_rates[name], which an npc may change for itself
local drives = {}
drives.Order = {}
drives.Registered = {}
local NO_SETTINGS = {}

function drives.Register(name, drive)
	if not drives.Registered[name] then list.insert(drives.Order, name) end

	drive.Name = name
	drives.Registered[name] = drive
	return drive
end

function drives.Setup(agent, definition)
	local values, rates, active = agent.drives or {}, {}, {}
	local listed = definition.Drives

	if listed ~= false then
		listed = listed or NO_SETTINGS

		for name in pairs(listed) do
			if not drives.Registered[name] then error("unknown drive " .. name) end
		end

		for _, name in ipairs(drives.Order) do
			local drive = drives.Registered[name]
			local settings = listed[name]

			if settings == nil then settings = drive.Default and drive.Default(agent) end

			if settings then
				settings = settings == true and NO_SETTINGS or settings
				local start = settings.Start or drive.Start
				values[name] = values[name] or math.randomf(start[1], start[2])
				rates[name] = settings.Rate or 1
				list.insert(active, drive)
			end
		end
	end

	agent.drives = values
	agent.drive_rates = rates
	agent.active_drives = active
end

function drives.Update(agent, dt)
	local active = agent.active_drives

	if not active[1] then return end

	local level = npc_motor.GetWaterLevel(agent)
	agent.in_water = level ~= nil and level > agent.y - agent.radius - 0.02
	local values = agent.drives

	for _, drive in ipairs(active) do
		local name = drive.Name
		values[name] = math.clamp(drive.Update(agent, values[name], dt, conditions), 0, 1)
	end
end

function drives.Pack(agent)
	local parts = {}

	for _, drive in ipairs(agent.active_drives) do
		local name = drive.Name
		list.insert(parts, string.format("%s %.2f", name, agent.drives[name]))
	end

	return table.concat(parts, " ")
end

function drives.Unpack(agent, str)
	local values = agent.drives or {}
	agent.drives = values

	for name, value in str:gmatch("(%a+) ([%d.]+)") do
		values[name] = tonumber(value)
	end
end

do
	local RESTING = {sleep = 1 / 25, sit = 1 / 40, bask = 1 / 40}
	drives.Register(
		"Energy",
		{
			Start = {0.4, 1},
			Default = function(agent)
				return not agent.motor or agent.motor.Holds == true
			end,
			Update = function(agent, value, dt)
				return value + dt * (
						RESTING[agent.posture] or
						agent.flying and
						-1 / 300 or
						-1 / 200
					) * agent.drive_rates.Energy
			end,
		}
	)
end

drives.Register(
	"Upkeep",
	{
		Start = {0, 0.6},
		Update = function(agent, value, dt)
			return value + dt * (
					agent.posture == "groom" and
					-1 / 12 or
					agent.drive_rates.Upkeep / 150
				)
		end,
	}
)
drives.Register(
	"Thirst",
	{
		Start = {0, 0.4},
		Default = function(agent)
			return not agent.motor or not agent.motor.Aquatic
		end,
		Update = function(agent, value, dt, c)
			value = math.min(
				value + dt / 600 * (
						1 + (
							agent.drives.Heat or
							0
						) * 2 + (
							agent.flying and
							0.5 or
							0
						)
					) * agent.drive_rates.Thirst,
				1
			)

			if c.Rain > 0.5 then value = value - dt / 120 end

			return value
		end,
	}
)
drives.Register(
	"Heat",
	{
		Start = {0, 0},
		Update = function(agent, value, dt, c)
			local heat = 0

			if not agent.in_water then
				local temperature = c.Temperature
				heat = math.clamp((temperature - 24) / 10, 0, 1) + (
						temperature > 18 and
						math.max(c.SunDirection.y, 0) * 0.3 or
						0
					) + (
						agent.flying and
						0.1 or
						0
					)
			end

			return value + (heat - value) * math.min(dt / (agent.in_water and 5 or 30), 1)
		end,
	}
)
drives.Register(
	"Wet",
	{
		Start = {0, 0},
		Update = function(agent, value, dt, c)
			if agent.in_water and agent.posture == "bathe" then return 1 end

			if c.Rain > 0.5 then return math.max(value, math.min(c.Rain / 5, 1)) end

			return value - dt / 240 * (
					1 + math.max(c.SunDirection.y, 0) + (
						agent.drives.Heat or
						0
					) + (
						agent.posture == "bask" and
						2 or
						0
					)
				)
		end,
	}
)
return drives
