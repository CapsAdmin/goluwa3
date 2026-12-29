-- what one actor does in a choreographed scene (source_loader/scene_image.lua): the events of the part that is played, where its voice is and
-- what is on its face at a time. definition is one of npc_cutscenes.lua
local vfs = import("goluwa/filesystem/vfs.lua")
local scene_image = import("lua/source_loader/scene_image.lua")
local scene_acting = {}
-- how long a scene goes on after its last event
local TAIL = 0.3
-- the lines of the episodes are not in the folder that their name says, these have where they are
local VOICE_SCRIPTS = {
	ep_01 = "scripts/level_voices_episode_01.txt",
	ep_02 = "scripts/level_voices_episode_02.txt",
}
-- the tracks of a flex event that turn something instead, in degrees
scene_acting.Turns = {
	head_rightleft = true,
	head_updown = true,
	head_tilt = true,
	chest_rightleft = true,
	body_rightleft = true,
}

local function is_null(name)
	return name == "" or name:lower():starts_with("null")
end

local function find_actor(scene, name)
	for _, actor in ipairs(scene.Actors) do
		if actor.Name == name then return actor end
	end
end

-- the events and when it is over, or nil and why. Valve puts events that do nothing at the start of a channel
function scene_acting.GetEvents(definition)
	local path = "scenes/" .. definition.Scene .. ".vcd"
	local scene = scene_image.Load(path)

	if not scene then return nil, path .. " is not in any mounted game" end

	local actor = assert(find_actor(scene, definition.Actor), path .. " has no actor " .. definition.Actor)
	local from, to = definition.From or 0, definition.To or math.huge
	local events, last = {}, from

	for _, event in ipairs(actor.Events) do
		if
			event.Start < to and
			(
				event.End > from or
				event.Start >= from
			)
			and
			(
				event.Type == "flex" or
				not is_null(event.Parameter)
			)
		then
			events[#events + 1] = event
			last = math.max(last, event.End)
		end
	end

	return events, math.min(to, last + TAIL)
end

do
	local scripts = {}

	-- the sounds by their names and the folders that they are in
	local function read_script(path)
		local waves, folders = {}, {}

		for name, body in (vfs.Read(path) or ""):gmatch("\"([^\"]+)\"%s*(%b{})") do
			local wave = body:match("\"wave\"%s+\"([^\"]+)\"")

			if wave then
				-- what is before the path says how it is mixed
				wave = wave:gsub("^[^%w]+", ""):gsub("\\", "/"):lower()
				waves[name:lower()] = wave
				folders[wave:match("^(.*/)") or ""] = true
			end
		end

		return {waves = waves, folders = folders}
	end

	-- the sound of a speak event, below sound/
	function scene_acting.GetVoice(event)
		local name = event.Parameter:lower()
		local place, line = name:match("^([^%.]+)%.(.+)$")
		local direct = "vo/" .. name:gsub("%.", "/", 1) .. ".wav"

		if not place or vfs.IsFile("sound/" .. direct) then return direct end

		local path = VOICE_SCRIPTS[place] or "scripts/level_sounds_" .. place .. ".txt"

		if not scripts[path] then
			-- its game may be mounted later
			if not vfs.IsFile(path) then return direct end

			scripts[path] = read_script(path)
		end

		if scripts[path].waves[name] then return scripts[path].waves[name] end

		-- a few lines have a file but no name
		for folder in pairs(scripts[path].folders) do
			if vfs.IsFile("sound/" .. folder .. line .. ".wav") then
				return folder .. line .. ".wav"
			end
		end

		return direct
	end
end

-- mixes what a flex event does at a time into flexes, by slider of a source model, and into turns
function scene_acting.AddFlexes(event, time, flexes, turns)
	local weight = scene_image.GetIntensity(event, time)

	for _, track in ipairs(event.Tracks) do
		if track.Active then
			local value, left = scene_image.GetTrackValue(event, track, time)

			if scene_acting.Turns[track.Name] then
				turns[track.Name] = math.lerp(weight, turns[track.Name] or 0, value)
			elseif left then
				local right_name, left_name = "right_" .. track.Name, "left_" .. track.Name
				flexes[right_name] = math.lerp(weight, flexes[right_name] or 0, value)
				flexes[left_name] = math.lerp(weight, flexes[left_name] or 0, left)
			else
				flexes[track.Name] = math.lerp(weight, flexes[track.Name] or 0, value)
			end
		end
	end
end

-- a mouth from lip_sync.lua goes on top of what the scene does with it
function scene_acting.AddMouth(flexes, mouth)
	for name, value in pairs(mouth) do
		flexes[name] = math.min((flexes[name] or 0) + value, 1)
	end
end

return scene_acting
