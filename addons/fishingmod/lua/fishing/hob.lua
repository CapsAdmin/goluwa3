-- the state of an induction touch hob and its rules, without the entity: what each touch does, and what time and the
-- zones' loads do to it. Like a real one it wants a level within seconds of a zone being switched on, gives up on a
-- zone with nothing on it, drops to a lower level for sharing power while the other zone boosts, switches a zone off
-- that has not been touched for long, locks only when the key is held and shuts down when something rests on its
-- controls
local hob = {}
hob.MaxLevel = 9
hob.SelectTimeout = 10
hob.NoPanTimeout = 10
hob.BlockedTimeout = 3
hob.BoostTime = 30
hob.BoostPower = 1.4
hob.SharedLevel = 5
hob.LockHold = 3
hob.LockShown = 2
hob.HeatRate = 3
hob.ResidualRate = 0.04
hob.ResidualShown = 0.1

function hob.AutoOffTime(level)
	return 60 + (hob.MaxLevel - level) * 30
end

function hob.New(zone_count)
	local state = {Locked = false, Fault = false, Blocked = 0, LockShown = 0, Zones = {}}

	for i = 1, zone_count do
		state.Zones[i] = {
			On = false,
			Level = 0,
			Boost = 0,
			Idle = 0,
			NoPan = 0,
			Untouched = 0,
			Heat = 0,
			Residual = 0,
		}
	end

	return state
end

local function switch_off(zone)
	zone.On = false
	zone.Level = 0
	zone.Boost = 0
	zone.Idle = 0
	zone.NoPan = 0
	zone.Untouched = 0
end

local function is_boosting(state, except)
	for i, zone in ipairs(state.Zones) do
		if i ~= except and zone.Boost > 0 then return true end
	end

	return false
end

function hob.GetMaxLevel(state, index)
	return is_boosting(state, index) and hob.SharedLevel or hob.MaxLevel
end

function hob.GetPower(zone)
	if not zone.On then return 0 end

	if zone.Boost > 0 then return hob.BoostPower end

	return zone.Level / hob.MaxLevel
end

-- a touch on a zone's button (power, minus, plus, boost) or the lock key; returns the beep it makes, "beep" when the
-- hob took it and "deny" when it did not
function hob.Press(state, button, index)
	if button == "lock" then return "beep" end

	if state.Fault then
		if button == "power" and state.Blocked == 0 then
			state.Fault = false
			return "beep"
		end

		return "deny"
	end

	if state.Locked then
		state.LockShown = hob.LockShown
		return "deny"
	end

	local zone = state.Zones[index]

	if button == "power" then
		if zone.On then switch_off(zone) else zone.On = true end

		return "beep"
	end

	if not zone.On then return "deny" end

	zone.Idle = 0
	zone.Untouched = 0

	if button == "plus" then
		if zone.Boost > 0 or zone.Level >= hob.GetMaxLevel(state, index) then
			return "deny"
		end

		zone.Level = zone.Level + 1
	elseif button == "minus" then
		if zone.Boost > 0 then
			zone.Boost = 0
			zone.Level = hob.MaxLevel
		elseif zone.Level == 0 then
			-- from nothing straight to the top, as hobs do
			zone.Level = hob.GetMaxLevel(state, index)
		else
			zone.Level = zone.Level - 1
		end
	elseif button == "boost" then
		if zone.Boost > 0 then
			zone.Boost = 0
			zone.Level = hob.MaxLevel
		else
			if is_boosting(state, index) then return "deny" end

			zone.Boost = hob.BoostTime

			for i, other in ipairs(state.Zones) do
				if i ~= index then other.Level = math.min(other.Level, hob.SharedLevel) end
			end
		end
	end

	return "beep"
end

function hob.ToggleLock(state)
	state.Locked = not state.Locked
	state.LockShown = 0
end

-- loads[i] is true when something sits on zone i, blocked when something rests on the controls. Returns the beep the
-- hob gives on its own this step, if any
function hob.Step(state, dt, loads, blocked)
	local sound
	state.LockShown = math.max(state.LockShown - dt, 0)

	if blocked then
		state.Blocked = state.Blocked + dt

		if state.Blocked >= hob.BlockedTimeout and not state.Fault then
			state.Fault = true
			state.Locked = false

			for _, zone in ipairs(state.Zones) do
				switch_off(zone)
			end

			sound = "alarm"
		end
	else
		state.Blocked = 0
	end

	for i, zone in ipairs(state.Zones) do
		if zone.On then
			zone.Untouched = zone.Untouched + dt

			if zone.Boost > 0 then
				zone.Boost = zone.Boost - dt

				if zone.Boost <= 0 then
					zone.Boost = 0
					zone.Level = hob.MaxLevel
					sound = sound or "beep"
				end
			end

			if zone.Level == 0 and zone.Boost == 0 then
				zone.Idle = zone.Idle + dt

				if zone.Idle >= hob.SelectTimeout then
					switch_off(zone)
					sound = "alarm"
				end
			elseif not loads[i] then
				zone.NoPan = zone.NoPan + dt

				if zone.NoPan >= hob.NoPanTimeout then
					switch_off(zone)
					sound = "alarm"
				end
			else
				zone.NoPan = 0
			end

			if zone.On and zone.Untouched >= hob.AutoOffTime(zone.Level) then
				switch_off(zone)
				sound = "alarm"
			end
		end

		-- induction heats only what is on the zone; the glass under it warms and cools far slower
		local target = loads[i] and hob.GetPower(zone) or 0
		zone.Heat = zone.Heat + (target - zone.Heat) * math.min(dt * hob.HeatRate, 1)
		zone.Residual = zone.Residual + (zone.Heat - zone.Residual) * math.min(dt * hob.ResidualRate, 1)
	end

	return sound
end

-- what the display shows, sent to every side: the state without its timers
function hob.Snapshot(state)
	local zones = {}

	for i, zone in ipairs(state.Zones) do
		zones[i] = {
			On = zone.On,
			Level = zone.Level,
			Boost = zone.Boost > 0,
			NoPan = zone.NoPan > 0,
			Hot = zone.Residual > hob.ResidualShown,
		}
	end

	return {
		Locked = state.Locked,
		Fault = state.Fault,
		LockShown = state.LockShown > 0,
		Zones = zones,
	}
end

-- the two characters of a zone's display from a snapshot, blinking with time
function hob.GetDisplay(snapshot, index, time)
	local zone = snapshot.Zones[index]
	local blink = time % 1 < 0.5

	if snapshot.Fault then return blink and "E3" or "  " end

	if snapshot.LockShown then return " L" end

	if not zone.On then return zone.Hot and " H" or "  " end

	if zone.NoPan and blink then return "E0" end

	if zone.Boost then return " P" end

	return " " .. zone.Level
end

-- how many of the dashes over a zone's slider are lit
function hob.GetBar(snapshot, index)
	local zone = snapshot.Zones[index]

	if snapshot.Fault or not zone.On then return 0 end

	if zone.Boost then return hob.MaxLevel end

	return zone.Level
end

return hob
