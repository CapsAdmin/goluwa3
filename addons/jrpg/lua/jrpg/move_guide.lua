local movesets = import("lua/movesets.lua")
-- how the moves of a moveset are done and what they lead to, worked out of its slots and follow-ups. For the combo on the
-- hud and the inventory
local move_guide = {}
local LIGHT, HEAVY, SPECIAL = {"LMB"}, {"F"}, {"R"}
move_guide.Slots = {
	{Name = "Heavy", Keys = HEAVY},
	{
		Name = "Dash",
		Keys = {"SHIFT", "LMB"},
		Hint = "while running, closes the distance",
	},
	{Name = "Crouch", Keys = {"CTRL", "LMB"}},
	{Name = "CrouchHeavy", Keys = {"CTRL", "F"}},
	{
		Name = "Vault",
		Keys = {"W", "SPACE"},
		Hint = "close to somebody, over their head",
	},
	{Name = "Evade", Keys = {"S", "SPACE"}, Hint = "away from them"},
	{Name = "Special", Keys = SPECIAL},
	{Name = "Air", Keys = LIGHT, Air = true},
	{
		Name = "AirHeavy",
		Keys = HEAVY,
		Air = true,
		Hint = "comes down with everything",
	},
	{Name = "Plunge", Keys = {"CTRL", "LMB"}, Air = true, Hint = "straight down"},
}
move_guide.AIR = "In the air"
local guides = table.weak("k")
-- how fast somebody has to go up for a hit to be there for that
local LAUNCH_SPEED = 4

-- what a move is for, by what it does
local function get_hint(move)
	if movesets.GetEvent(move, "latch") then return "grabs them" end

	if movesets.GetEvent(move, "spell") then return "a spell" end

	local hits = 0
	local launches = false

	for _, move_event in ipairs(move.Events) do
		if move_event.Type == "hit" then
			hits = hits + 1
			launches = launches or move_event.Knock ~= nil and move_event.Knock.y >= LAUNCH_SPEED
		end
	end

	if hits > 2 then return hits .. " hits" end

	return launches and "sends them up" or hits == 2 and "two hits" or "one hard hit"
end

local function add_step(steps, move, keys)
	local out = {unpack(steps)}
	out[#out + 1] = {Move = move, Title = move.Title, Keys = keys}
	return out
end

local function has_step(steps, move)
	for _, step in ipairs(steps) do
		if step.Move == move then return true end
	end

	return false
end

-- every way on from the last of the steps, each until nothing follows
local function follow(combos, steps, group, hint)
	local move = steps[#steps].Move
	local ended = true

	for _, way in ipairs{{move.Next, LIGHT}, {move.Branch, HEAVY}} do
		if way[1] and not has_step(steps, way[1]) then
			ended = false
			follow(combos, add_step(steps, way[1], way[2]), group, hint)
		end
	end

	if ended then
		combos[#combos + 1] = {Title = steps[#steps].Title, Group = group, Hint = hint, Steps = steps}
	end
end

local function build(set)
	local combos = {}
	local steps = {}

	for i, move in ipairs(set.Combo) do
		steps = add_step(steps, move, LIGHT)

		if move.Branch then
			follow(combos, add_step(steps, move.Branch, HEAVY), "Strings")
		end

		if i == #set.Combo then
			table.insert(
				combos,
				1,
				{Title = move.Title, Group = "Strings", Hint = get_hint(move), Steps = steps}
			)
		end
	end

	for _, slot in ipairs(move_guide.Slots) do
		local move = set[slot.Name]

		if move then
			follow(
				combos,
				add_step({}, move, slot.Keys),
				slot.Air and move_guide.AIR or "Openers",
				slot.Hint or get_hint(move)
			)
		end
	end

	return combos
end

-- {Title, Group, Hint = what its first move is for, Steps = {{Move, Title, Keys}, ...}}, those of one group next to each
-- other
function move_guide.GetCombos(set)
	local combos = guides[set]

	if not combos then
		combos = build(set)
		guides[set] = combos
	end

	return combos
end

-- what was pressed for a move that came after another one, nil when nothing did
function move_guide.GetKeys(set, move, previous)
	if previous then
		if previous.Next == move then return LIGHT end

		if previous.Branch == move then return HEAVY end
	end

	for _, other in ipairs(set.Combo) do
		if other == move then return LIGHT end
	end

	for _, slot in ipairs(move_guide.Slots) do
		if set[slot.Name] == move then return slot.Keys end
	end

	return LIGHT
end

-- the longest combo that the moves end with, nil when it is none of more than one move
function move_guide.FindCombo(set, moves)
	local best

	for _, combo in ipairs(move_guide.GetCombos(set)) do
		local count = #combo.Steps

		if count > 1 and count <= #moves and (not best or count > #best.Steps) then
			local same = true

			for i = 1, count do
				same = same and combo.Steps[i].Move == moves[#moves - count + i]
			end

			if same then best = combo end
		end
	end

	return best
end

return move_guide
