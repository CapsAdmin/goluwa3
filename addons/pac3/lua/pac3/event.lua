-- what pac3's event parts ask about whoever wears an outfit, and whether an event's condition holds.
-- An event is {Event, Arguments, Operator, Invert}: the first of its "@@" separated arguments is what the
-- event's value is held against
local system = import("goluwa/system.lua")
local units = import("goluwa/static_world/units.lua")
local character_state = import("lua/character_state.lua")
local pac_event = {}
-- what the wearer is doing while nothing says otherwise: standing still on the ground with nothing in its hands.
-- An event that asks about something that is not here is not decided, and hides nothing
pac_event.DefaultState = {
	weapon_class = "none",
	speed = 0,
	owner_velocity_length = 0,
	is_in_noclip = false,
	is_flashlight_on = false,
	is_on_ground = true,
	is_crouching = false,
	is_voice_chatting = false,
	is_under_water = false,
	animation_event = false,
	command = false,
	say = false,
	health_lost = false,
	vehicle_class = "",
	vehicle_model = "",
	owner_health = 100,
	owner_armor = 0,
	sequence_name = "idle_all_01",
}
local compare = {
	["equal"] = function(a, b)
		return a == b
	end,
	["not equal"] = function(a, b)
		return a ~= b
	end,
	["above"] = function(a, b)
		return a > b
	end,
	["equal or above"] = function(a, b)
		return a >= b
	end,
	["below"] = function(a, b)
		return a < b
	end,
	["equal or below"] = function(a, b)
		return a <= b
	end,
}
local get_arguments, get_names

do
	local arguments, names = {}, {}

	local function split(cache, str, pattern)
		local out = {}

		for item in str:gmatch(pattern) do
			out[#out + 1] = item
		end

		cache[str] = out
		return out
	end

	-- the same table every time, do not modify
	function get_arguments(part)
		local str = (part.Arguments or "") .. "@@"
		return arguments[str] or split(arguments, str, "(.-)@@")
	end

	-- the ";" separated names in an argument, in lower case. The same table every time, do not modify
	function get_names(argument)
		local str = argument:lower() .. ";"
		return names[str] or split(names, str, "(.-);")
	end
end

local function compare_number(part, value, argument, default)
	local number = tonumber(argument)
	local test = compare[part.Operator or default]

	if not number or not test then return nil end

	return test(value, number)
end

-- a string is held against each of the ";" separated names in the argument
local function compare_string(operator, value, argument)
	value = value:lower()
	local test = compare[operator]
	local differs = operator == "not equal"

	for _, name in ipairs(get_names(argument)) do
		local met

		if test then
			met = test(value, name)
		else
			-- find and find simple: the argument is somewhere in the value
			met = value:find(name, 1, true) ~= nil
		end

		if differs and not met then return false end

		if not differs and met then return true end
	end

	return differs
end

-- the commands that were given with pac_event: name = {on = 1 (on), 0 (off) or nil (given once), time = when}
pac_event.commands = {}

-- pac3's pac_event console command: mode 1 turns the named command on, 0 off, 2 toggles it, and without a mode it
-- is given once, which an event sees for as long as its own time argument says
function pac_event.Command(name, mode)
	local command = pac_event.commands[name] or {}
	pac_event.commands[name] = command
	command.time = system.GetElapsedTime()

	if mode == 2 then
		command.on = command.on == 1 and 0 or 1
	else
		command.on = mode
	end
end

-- events that are about time or about what was asked for, not about the wearer. memory is the event's own, kept
-- by whoever asks
local timed = {
	timer = function(part, state)
		local arguments = get_arguments(part)
		local interval = tonumber(arguments[1]) or 1
		local offset = tonumber(arguments[2]) or 0

		if interval <= 0 then return false end

		return (state.time + offset) % interval > interval / 2
	end,
	-- a stopwatch from when the event was first asked, or was last reset (pac_event.Reset)
	timerx = function(part, state, memory)
		memory.start = memory.start or state.time
		return compare_number(part, state.time - memory.start, get_arguments(part)[1] or 0, "above") or
			false
	end,
	command = function(part, state)
		local arguments = get_arguments(part)
		local time = tonumber(arguments[2]) or 0

		for name, command in pairs(pac_event.commands) do
			if compare_string(part.Operator or "equal", name, arguments[1] or "") then
				if command.on == 1 then return true end

				if command.on == 0 then return false end

				return command.time + time > state.time
			end
		end

		return false
	end,
	-- the last thing the wearer's animation was told (state.animation: {name, time}), for as long as the
	-- event's own time argument says after it, or until the next one with a time of 0
	animation_event = function(part, state)
		local last = state.animation

		if not last then return false end

		local arguments = get_arguments(part)
		local time = tonumber(arguments[2]) or 0.1

		if not compare_string(part.Operator or "find simple", last.name, arguments[1] or "") then
			return false
		end

		return time == 0 or last.time + time > state.time
	end,
}

do
	local event = import("goluwa/event.lua")
	-- the states whose wearer's weapon is hidden, or was asked to be
	local hiding = {}
	local HIDER = "pac_outfit"

	local function show(state)
		local weapon = state.hidden_weapon
		state.hidden_weapon = nil

		if weapon and weapon:IsValid() and weapon.visibility then
			weapon.visibility:RemoveHider(HIDER)
		end
	end

	-- hides the weapon the wearer of state holds, for as long as this is asked every frame: an outfit that is
	-- taken off stops asking
	function pac_event.HideWeapon(state)
		if not state.held_weapon then return end

		state.hide_weapon_frame = system.GetFrameNumber()

		if next(hiding) == nil then
			event.AddListener("Update", "pac_hide_weapon", function()
				local frame = system.GetFrameNumber()

				for other in pairs(hiding) do
					local weapon = other.held_weapon
					local wanted = other.hide_weapon_frame >= frame - 1 and weapon and weapon:IsValid()

					if other.hidden_weapon and (not wanted or other.hidden_weapon ~= weapon) then
						show(other)
					end

					if wanted and not other.hidden_weapon then
						if not weapon.visibility then weapon:AddComponent("visibility") end

						weapon.visibility:AddHider(HIDER)
						other.hidden_weapon = weapon
					elseif not wanted then
						hiding[other] = nil
					end
				end

				if next(hiding) == nil then event.RemoveListener("Update", "pac_hide_weapon") end
			end)
		end

		hiding[state] = true
	end
end

-- starts an event's stopwatch again: what it is on was hidden by something else
function pac_event.Reset(memory)
	memory.start = nil
end

-- whether an event's condition holds in state, or nil when it cannot be told. With memory (a table kept for
-- this event) the events about time are answered too
function pac_event.IsMet(part, state, memory)
	if memory and timed[part.Event] then
		return timed[part.Event](part, state, memory)
	end

	local value = state[part.Event]

	if value == nil then return nil end

	if type(value) == "boolean" then return value end

	local arguments = get_arguments(part)
	local argument = arguments[1] or ""

	if type(value) == "number" then
		return compare_number(part, value, argument, "equal")
	end

	local met = compare_string(part.Operator or "", value, argument)

	-- a weapon class event whose second argument is set hides the weapon it names while the wearer holds it
	if
		met and
		part.Event == "weapon_class" and
		(
			arguments[2] == "1" or
			arguments[2] == "true"
		)
	then
		pac_event.HideWeapon(state)
	end

	return met
end

-- whether a list of events, outermost first, hides what it is on in state. memories is a table kept for the
-- list
function pac_event.IsHidden(events, state, memories)
	local hide = false

	for i, event in ipairs(events) do
		local memory = memories[i] or {}
		memories[i] = memory

		if hide then
			-- what is hidden by an event before it starts over when it is shown again
			pac_event.Reset(memory)
		else
			local met = pac_event.IsMet(event, state, memory)
			hide = met ~= nil and met ~= (event.Invert == true)
		end
	end

	return hide
end

local states = setmetatable({}, {__mode = "k"})
-- meters a second upwards that leaving the ground is a jump from
local JUMP_SPEED = 0.5
-- what the wearer is doing now, for IsMet: the default state with what its components say. Made once a frame
local scratch = {}

function pac_event.GetState(wearer)
	local now = system.GetElapsedTime()
	local frame = system.GetFrameNumber()
	local state = states[wearer]

	if state and state.frame == frame then return state end

	if not state then
		state = setmetatable({}, {__index = pac_event.DefaultState})
		states[wearer] = state
	end

	state.time = now
	state.frame = frame
	local now_state = character_state.Get(wearer, scratch)

	if wearer.character_pose then
		-- Source units a second
		state.speed = now_state.speed / units.meters
		state.owner_velocity_length = state.speed
		state.is_on_ground = now_state.on_ground
		state.is_crouching = now_state.crouching
		state.is_under_water = now_state.swimming
	end

	if wearer.character_pose then
		-- pac3's animation events are what Source tells a player's animation. Here a jump is leaving the ground
		-- upwards, and an attack is a shot or a swing
		local was = state.was

		if was then
			if was.on_ground and not now_state.on_ground and now_state.rising > JUMP_SPEED then
				state.animation = {name = "jump", time = now}
			elseif now_state.shots ~= was.shots then
				state.animation = {name = "attack primary", time = now}
			end
		else
			was = {}
			state.was = was
		end

		was.on_ground, was.shots = now_state.on_ground, now_state.shots
	end

	-- flying is this engine's noclip
	if wearer.character_movement then state.is_in_noclip = now_state.flying end

	if now_state.health then state.owner_health = now_state.health end

	if wearer.weapon_holder then
		-- the Half-Life 2 weapons are named after the ones pac3 outfits ask for ("weapon_hl2_ar2" is
		-- weapon_ar2), and the game's own pistol and physgun already are
		local name = now_state.weapon and now_state.weapon:gsub("^weapon_hl2_", "weapon_") or "none"

		-- empty hands are no weapon in pac3
		if name == "weapon_hands" then name = "none" end

		state.weapon_class = name
		state.held_weapon = wearer.weapon_holder:GetWeapon("right")
		state.is_flashlight_on = name == "weapon_flashlight"
	end

	if now_state.sequence then state.sequence_name = now_state.sequence end

	return state
end

do
	local commands = import("goluwa/cli/commands.lua")

	commands.Add("pac_event=string,number|nil", function(name, mode)
		pac_event.Command(name, mode)
	end)
end

do
	local is_met = pac_event.IsMet
	local WEARER = {self = true, [""] = true}

	-- the part nodes of an outfit that are not shown in state. The event parts hide them: an event hides the part it is under, or what is
	-- under itself with AffectChildrenOnly, while its condition holds, or while it does not with Invert. An
	-- event under an event is left out
	function pac_event.GetHidden(root, state)
		local hidden = {}

		local function walk(node)
			for _, child in ipairs(node.children or {}) do
				local part = child.self

				-- a part that is switched off, and a group worn by something else than the player (the things
				-- it shoots, its vehicle)
				if
					part.Hide == true or
					(
						part.ClassName == "group" and
						not WEARER[part.OwnerName or
						"self"]
					)
				then
					hidden[child] = true
				end

				if part.ClassName == "event" and not (node.self and node.self.ClassName == "event") then
					local met = is_met(part, state)

					if met ~= nil and met ~= (part.Invert == true) then
						if part.AffectChildrenOnly then
							for _, sub in ipairs(child.children or {}) do
								hidden[sub] = true
							end
						elseif node.self then
							hidden[node] = true
						end
					end
				end

				walk(child)
			end
		end

		walk(root)
		return hidden
	end

	-- what decides whether the part nodes of an outfit are shown while it is worn: the nodes that are never
	-- shown (switched off, or worn by something else than the player), and for each node the events that hide
	-- it, as {Event, Arguments, Operator, Invert}. GetHidden says the same for one state
	function pac_event.GetEvents(root)
		local off, events = {}, {}

		local function add(node, part)
			events[node] = events[node] or {}
			list.insert(
				events[node],
				{
					Event = part.Event,
					Arguments = part.Arguments,
					Operator = part.Operator,
					Invert = part.Invert == true or nil,
				}
			)
		end

		local function walk(node)
			for _, child in ipairs(node.children or {}) do
				local part = child.self

				if
					part.Hide == true or
					(
						part.ClassName == "group" and
						not WEARER[part.OwnerName or
						"self"]
					)
				then
					off[child] = true
				end

				if
					part.ClassName == "event" and
					part.Hide ~= true and
					part.Event and
					not (
						node.self and
						node.self.ClassName == "event"
					)
				then
					if part.AffectChildrenOnly then
						for _, sub in ipairs(child.children or {}) do
							add(sub, part)
						end
					elseif node.self then
						add(node, part)
					end
				end

				walk(child)
			end
		end

		walk(root)
		return off, events
	end
end

return pac_event
