local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local list = import("goluwa/list.lua")
local ribbons = import("goluwa/render3d/vfx/blade_ribbons.lua")
-- places where the finished picture is broken: it rots away in holes with frayed edges, is dragged along and shows what was
-- there a moment ago. A place is a sphere in the world, or a blade ribbon with Corrupt, which breaks what is seen through it
local corruption = {}
corruption.MAX = 8
corruption.fields = {}
-- how often a second the picture that lags behind is renewed
corruption.HOLD_RATE = 8
corruption.holding = false
local DEFAULTS = {
	Duration = 0.35,
	Radius = 0.9,
	-- metres it is dragged aside at most
	Slip = 0.5,
	-- how much of it is eaten away, or the share of the blocks that are broken
	Drain = 0.5,
	-- the part of its duration it shows the past for
	Lag = 0,
	-- metres: above 0 it breaks into square blocks that show the picture this coarse, instead of rotting
	Pixels = 0,
	-- metres red and blue come apart by
	Split = 0,
}
local next_hold = 0

function corruption.Add(config)
	local field = {age = 0, position = config.Position:Copy(), seed = math.random() * 64}

	for key, default in pairs(DEFAULTS) do
		field[key] = config[key] == nil and default or config[key]
	end

	local fields = corruption.fields

	if #fields >= corruption.MAX then table.remove(fields, 1) end

	fields[#fields + 1] = field
	return field
end

function corruption.Remove(field)
	list.remove_value(corruption.fields, field)
end

function corruption.Clear()
	table.clear(corruption.fields)
end

function corruption.GetIntensity(field)
	return math.sqrt(math.max(1 - field.age / field.Duration, 0))
end

function corruption.IsLagging(field)
	return field.age < field.Duration * field.Lag
end

function corruption.IsActive()
	return corruption.fields[1] ~= nil or ribbons.IsCorrupting()
end

event.AddListener("Update", "corruption", function(dt)
	local fields = corruption.fields
	local lagging = false

	for i = #fields, 1, -1 do
		local field = fields[i]
		field.age = field.age + dt

		if field.age >= field.Duration then
			table.remove(fields, i)
		elseif corruption.IsLagging(field) then
			lagging = true
		end
	end

	local now = system.GetElapsedTime()
	corruption.holding = lagging and now >= next_hold

	if corruption.holding then
		next_hold = now + 1 / corruption.HOLD_RATE
	elseif not lagging then
		next_hold = 0
	end
end)

return corruption
