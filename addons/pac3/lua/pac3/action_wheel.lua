-- the commands the events of a worn pac3 outfit wait for, on the action wheel: picking one toggles it
local action_wheel = import("lua/action_wheel.lua")
local pac_event = import("lua/pac3/event.lua")

-- found: name = whether pac3 would leave it off its own wheel (the third argument of the event)
local function add_events(found, events)
	for _, event in ipairs(events or {}) do
		if event.Event == "command" then
			local arguments = (event.Arguments or ""):split("@@")
			local hidden = arguments[3] == "1" or arguments[3] == "true"

			for _, name in ipairs((arguments[1] or ""):lower():split(";")) do
				if name ~= "" then
					-- one event that shows it is enough
					found[name] = hidden and found[name] ~= false
				end
			end
		end
	end
end

local function collect(rig)
	local found = {}

	for _, node in ipairs(rig:GetChildrenList()) do
		if node.pac_events then add_events(found, node.pac_events.Events) end

		if node.pac_bones then
			for _, part in ipairs(node.pac_bones.Bones.Parts) do
				add_events(found, part.Events)
			end
		end

		local wearer = node.component_map["script:pac_wearer"]

		if wearer and wearer.instance then
			for _, animation in ipairs(wearer.instance.Animations or {}) do
				add_events(found, animation.Events)
			end
		end
	end

	local names = {}

	for name in pairs(found) do
		names[#names + 1] = name
	end

	table.sort(names)
	local out = {}

	for i, name in ipairs(names) do
		local command = pac_event.commands[name]
		out[i] = {
			Name = name,
			Dim = found[name],
			Active = command ~= nil and command.on == 1,
			Select = function()
				pac_event.Command(name, 2)
			end,
		}
	end

	return out
end

action_wheel.AddSource("pac3", collect)
