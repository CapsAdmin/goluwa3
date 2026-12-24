local event = import("goluwa/event.lua")
local input = import("goluwa/input.lua")
local system = import("goluwa/system.lua")
local players = import("goluwa/network/players.lua")
local new_event = import("goluwa/network/replicated_event.lua")
local sounds = import("lua/sounds.lua")
local camera_shots = import("lua/camera_shots.lua")
local dialog = {}
local TRAP_ID = "dialog"
local INPUT_GRACE = 0.3
local LINE_GAP = 0.25
local LOAD_TIMEOUT = 3
local SECONDS_PER_CHARACTER = 0.055
local MIN_TEXT_TIME = 1.2
local PAUSE_TIME = 0.35
local PAUSES = {["."] = true, ["!"] = true, ["?"] = true, [","] = true}
local state = {active = false, shot = 0, choices = {}, selected = 1, bars = 0}
dialog.scripts = {}

function dialog.Register(name, script)
	dialog.scripts[name] = script
end

function dialog.IsActive()
	return state.active
end

-- the black bars are still there for a moment after it ended
function dialog.HasBars()
	return state.active or state.bars > 0
end

function dialog.GetState()
	return state
end

local function get_text_time(text)
	return math.max(MIN_TEXT_TIME, 0.4 + #text * SECONDS_PER_CHARACTER)
end

local function resolve(value, context)
	if type(value) == "function" then return value(context) end

	return value
end

local context = {}

function dialog.GetContext()
	context.npc = state.npc
	context.user = state.user
	context.script = state.script
	context.node = state.node
	return context
end

do
	local voices = {}
	local cache = {}

	function dialog.RegisterVoice(name, paths)
		voices[name] = paths
	end

	local function get_source(path)
		local entry = cache[path]

		if not entry then
			entry = {next = 1}
			cache[path] = entry
		end

		local source = entry[entry.next]

		if source == nil then
			source = sounds.CreateSource(path) or false
			entry[entry.next] = source
		end

		entry.next = entry.next % 2 + 1
		return source or nil
	end

	local function play_source(source, position, pitch)
		source:SetGain(sounds.GetSpeechVolume())
		source:SetPitch(pitch or 1)
		source:SetPosition(position:Copy())
		source:Play(0, "fraction")
	end

	local function new_chunks(text, voice)
		local paths = voices[voice]
		local chunks = {}
		local pending = (" " .. text:lower() .. " "):gsub("%p", " %0 ")

		for word in pending:gmatch("%S+") do
			if PAUSES[word] then
				chunks[#chunks + 1] = {pause = PAUSE_TIME}
			elseif word:find("%w") then
				local hash = 5381

				for i = 1, #word do
					hash = (hash * 33 + word:byte(i)) % 4294967296
				end

				chunks[#chunks + 1] = {
					path = paths[1 + hash % #paths],
					pitch = 0.85 + (hash % 17) / 40,
					cut = 0.15 + 0.03 * #word,
				}
			end
		end

		return chunks
	end

	-- a speech is {Update(dt, position) -> done, Stop()}
	local Voiced = {}
	Voiced.__index = Voiced

	function Voiced:Update(dt, position)
		self.time = self.time + dt

		if not self.source then return self.time >= self.hold end

		if not self.started then
			play_source(self.source, position)
			self.started = true
			self.playing_seen = false
		end

		if self.source:IsPlaying() then
			self.playing_seen = true
			return false
		end

		if self.playing_seen then return true end

		return self.time > LOAD_TIMEOUT + self.hold
	end

	function Voiced:Stop()
		if self.source then self.source:Stop() end
	end

	local Babble = {}
	Babble.__index = Babble

	function Babble:Update(dt, position)
		self.wait = self.wait - dt

		if self.wait > 0 then return false end

		if self.current then self.current:Stop() end

		local chunk = table.remove(self.chunks, 1)

		if not chunk then return true end

		self.current = nil

		if chunk.pause then
			self.wait = chunk.pause
			return false
		end

		local source = get_source(chunk.path)

		if source then
			play_source(source, position, chunk.pitch)
			self.current = source
			local duration = source:GetDuration()
			self.wait = duration > 0 and math.max(duration / chunk.pitch - chunk.cut, 0.2) or 0.5
		else
			self.wait = 0.3
		end

		return false
	end

	function Babble:Stop()
		if self.current then self.current:Stop() end

		self.chunks = {}
	end

	function dialog.Speak(line, voice)
		local text = line.Text

		if line.Sound and AUDIO and CLIENT then
			return setmetatable(
				{
					source = sounds.CreateSource(line.Sound),
					time = 0,
					hold = get_text_time(text),
				},
				Voiced
			)
		end

		if voice and voices[voice] and AUDIO and CLIENT then
			return setmetatable({chunks = new_chunks(text, voice), wait = 0}, Babble)
		end

		return setmetatable({time = 0, hold = get_text_time(text)}, Voiced)
	end
end

local function enter_choose()
	local choices = {}
	local node = state.script.Nodes[state.node]
	local ctx = dialog.GetContext()

	for _, choice in ipairs(node.Choices or {}) do
		if choice.Show == nil or choice.Show(ctx) then
			choices[#choices + 1] = {
				Text = resolve(choice.Text, ctx),
				choice = choice,
			}
		end
	end

	if #choices == 0 then
		dialog.End()
		return
	end

	state.choices = choices
	state.selected = 1
	state.phase = "choose"
	state.text = nil
	state.speech = nil
end

local function start_line(line, speaker)
	if type(line) == "string" then line = {Text = line} end

	state.speaker = speaker
	state.text = line.Text
	state.text_time = 0
	state.shot = state.shot + 1
	state.phase = "speak"
	state.line_gap = nil
	state.speech = speaker == state.npc and
		dialog.Speak(line, state.script.Voice) or
		dialog.Speak({Text = line.Text}, nil)
	event.Call("DialogLine", speaker, line.Text)
end

local function next_line()
	local line = table.remove(state.queue, 1)

	if line then
		start_line(line, state.queue_speaker)
		return
	end

	if state.after then
		local after = state.after
		state.after = nil
		after()
		return
	end

	enter_choose()
end

function dialog.GoTo(node_id)
	local node = state.script.Nodes[node_id] or
		error("dialog " .. state.name .. " has no node " .. tostring(node_id))
	state.node = node_id
	state.queue = {}
	state.queue_speaker = state.npc

	for _, line in ipairs(node.Say or {}) do
		state.queue[#state.queue + 1] = line
	end

	state.after = nil

	if node.Do then node.Do(dialog.GetContext()) end

	next_line()
end

function dialog.Pick(index)
	local entry = state.choices[index]

	if not entry then return end

	local choice = entry.choice
	state.choices = {}
	state.queue = {{Text = choice.Say or entry.Text}}
	state.queue_speaker = state.user
	state.after = function()
		if choice.Do then choice.Do(dialog.GetContext()) end

		local next_node = resolve(choice.Next, dialog.GetContext())

		if choice.End then
			dialog.End()
		elseif next_node then
			dialog.GoTo(next_node)
		else
			enter_choose()
		end
	end
	next_line()
end

function dialog.Skip()
	if state.phase ~= "speak" or not state.speech then return end

	state.speech:Stop()
	state.speech = nil
	state.line_gap = 0
end

local function cancel_on_escape(key, press)
	if key ~= "escape" then return false end

	if press then dialog.End() end

	return true
end

function dialog.Start(npc, name)
	if state.active then return end

	local script = dialog.scripts[name] or error("no dialog " .. tostring(name))
	state.active = true
	state.npc = npc
	state.user = players.GetLocal()
	state.script = script
	state.name = name
	state.start_time = system.GetUnscaledElapsedTime()
	state.shot = state.shot + 1
	state.ending = false
	system.GetWindow():PushMouseTrapRequest(TRAP_ID, false)
	input.HijackKeyInput(cancel_on_escape)
	event.Call("DialogStarted", npc)
	dialog.GoTo(script.Start)
end

function dialog.End()
	if not state.active then return end

	if state.speech then state.speech:Stop() end

	state.active = false
	state.speech = nil
	state.text = nil
	state.choices = {}
	system.GetWindow():PopMouseTrapRequest(TRAP_ID)

	if input.key_hijack == cancel_on_escape then input.HijackKeyInput(nil) end

	event.Call("DialogEnded", state.npc)
end

dialog.Begin = new_event("dialog_begin", function(npc, user, name)
	if user == players.GetLocal() and npc:IsValid() then dialog.Start(npc, name) end
end, function()
	return CLIENT
end)

event.AddListener("Update", "dialog", function(dt)
	if not state.active then return end

	if not state.npc:IsValid() or not state.user:IsValid() or state.npc.health:IsDead() then
		dialog.End()
		return
	end

	if state.phase ~= "speak" then return end

	state.text_time = state.text_time + dt

	if state.line_gap then
		state.line_gap = state.line_gap - dt

		if state.line_gap <= 0 then next_line() end

		return
	end

	local speaker = state.speaker
	local done = state.speech:Update(dt, camera_shots.GetFace(speaker))

	if done then
		state.speech = nil
		state.line_gap = LINE_GAP
	end
end)

event.AddListener(
	"KeyInput",
	"dialog",
	function(key, press)
		if not state.active then return end

		if not press then return true end

		if system.GetUnscaledElapsedTime() - state.start_time < INPUT_GRACE then
			return true
		end

		if state.phase == "speak" then
			if key == "e" or key == "space" or key == "enter" then dialog.Skip() end
		elseif state.phase == "choose" then
			local count = #state.choices

			if key == "up" or key == "w" then
				state.selected = (state.selected - 2) % count + 1
			elseif key == "down" or key == "s" then
				state.selected = state.selected % count + 1
			elseif key == "e" or key == "space" or key == "enter" or key == "numpad_enter" then
				dialog.Pick(state.selected)
			else
				local number = tonumber(key)

				if number and number <= count then dialog.Pick(number) end
			end
		end

		return true
	end,
	{priority = 1e9}
)

return dialog
