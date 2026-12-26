-- a wheel of things the player can do, held open by a key: the mouse points at one and letting go does it.
-- What is on it comes from sources, so anything can put its commands, taunts and so on there
local Vec2 = import("goluwa/structs/vec2.lua")
local action_wheel = {}
action_wheel.PageSize = 8
-- how far the mouse is moved to reach the rim, and how much of that points at nothing
action_wheel.Radius = 100
action_wheel.DeadZone = 30
local sources = {}
local source_order = {}
local state = {open = false, entries = {}, page = 1, cursor = Vec2()}

-- collect(rig) returns what the source has for the player's rig now: {Name, Select = function(rig),
-- Active = it is on, Dim = it is there but not meant to be picked much}. A source added again takes its
-- old place
function action_wheel.AddSource(id, collect)
	if not sources[id] then source_order[#source_order + 1] = id end

	sources[id] = collect
end

function action_wheel.RemoveSource(id)
	if not sources[id] then return end

	sources[id] = nil

	for i, other in ipairs(source_order) do
		if other == id then
			table.remove(source_order, i)

			break
		end
	end
end

function action_wheel.GetEntries(rig)
	local out = {}

	for _, id in ipairs(source_order) do
		for _, entry in ipairs(sources[id](rig)) do
			out[#out + 1] = entry
		end
	end

	return out
end

function action_wheel.IsOpen()
	return state.open
end

-- {open, entries, page, cursor (from the middle, up to Radius long), hovered = index into entries or nil}
function action_wheel.GetState()
	return state
end

function action_wheel.GetPageCount()
	return math.max(math.ceil(#state.entries / action_wheel.PageSize), 1)
end

-- the first and last entry of the page that is shown
function action_wheel.GetPageRange()
	local first = (state.page - 1) * action_wheel.PageSize + 1
	return first, math.min(first + action_wheel.PageSize - 1, #state.entries)
end

local function update_hovered()
	state.hovered = nil
	local first, last = action_wheel.GetPageRange()
	local count = last - first + 1

	if count <= 0 or state.cursor:GetLength() < action_wheel.DeadZone then return end

	-- the first is at the top and they go around clockwise
	local turn = (math.atan2(state.cursor.x, -state.cursor.y) / (math.pi * 2)) % 1
	state.hovered = first + math.floor(turn * count + 0.5) % count
end

function action_wheel.Open(rig)
	state.open = true
	state.rig = rig
	state.entries = action_wheel.GetEntries(rig)
	state.page = math.clamp(state.page, 1, action_wheel.GetPageCount())
	state.cursor = Vec2()
	state.hovered = nil
end

-- with select, what is pointed at is done
function action_wheel.Close(select)
	if not state.open then return end

	state.open = false
	local entry = select and state.entries[state.hovered]

	if entry then entry.Select(state.rig) end
end

-- once a frame by what reads the player's input. held: the key is down, mouse: how far the mouse moved,
-- scroll: wheel steps, which turn the pages
function action_wheel.Update(rig, held, mouse, scroll)
	if not held then
		action_wheel.Close(true)
		return
	end

	if not state.open then action_wheel.Open(rig) end

	if scroll ~= 0 then
		state.page = (state.page - 1 + scroll) % action_wheel.GetPageCount() + 1
	end

	local cursor = state.cursor + mouse
	local length = cursor:GetLength()

	if length > action_wheel.Radius then
		cursor = cursor * (action_wheel.Radius / length)
	end

	state.cursor = cursor
	update_hovered()
end

return action_wheel
