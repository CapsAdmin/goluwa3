local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local input = import("goluwa/input.lua")
local META = objects.CreateTemplate("key_input")
local suppressed = {}
local claimed = {}
local last_focused

-- keys held down while the focus moved belong to the old focus, except the key being pressed now
local function get_focused(pressed_key)
	local focused = objects.GetFocusedObject()

	if focused ~= last_focused then
		last_focused = focused
		suppressed = {}

		for _, key in ipairs(input.GetDownKeys("Key")) do
			if key ~= pressed_key then suppressed[key] = true end
		end
	end

	if focused and focused:IsValid() and focused.key_input then return focused end
end

local function is_typing(focused)
	return focused.text and focused.text:GetEditable() or false
end

function META:KeyInput(key, press)
	return self.Owner:CallLocalEvent("OnKeyInput", key, press)
end

function META:KeyInputRepeat(key)
	return self.Owner:CallLocalEvent("OnKeyInputRepeat", key)
end

function META:CharInput(char)
	return self.Owner:CallLocalEvent("OnCharInput", char)
end

function META:OnFirstCreated()
	event.AddListener(
		"KeyInput",
		"ecs_key_input_system",
		function(key, press)
			local focused = get_focused(press and key)

			if not press then suppressed[key] = nil end

			-- a text field being typed in owns the whole keyboard, keys it has no use for included,
			-- so nothing behind it acts on them or sees them held, until they are released
			if not press and claimed[key] then
				claimed[key] = nil

				if focused and not suppressed[key] then
					focused.key_input:KeyInput(key, press)
				end

				return true
			end

			if focused and not suppressed[key] then
				local typing = press and is_typing(focused)
				local b = focused.key_input:KeyInput(key, press)

				if typing then
					input.CaptureKey(key)
					claimed[key] = true
					return true
				end

				return b
			end
		end,
		{priority = 101}
	)

	event.AddListener(
		"KeyInputRepeat",
		"ecs_key_input_system",
		function(key)
			local focused = get_focused()

			if focused and not suppressed[key] then
				local b = focused.key_input:KeyInputRepeat(key)

				if is_typing(focused) then return true end

				return b
			end
		end,
		{priority = 101}
	)

	event.AddListener(
		"CharInput",
		"ecs_key_input_system",
		function(char)
			local focused = get_focused()

			if focused and not suppressed[char:lower()] then
				return focused.key_input:CharInput(char)
			end
		end,
		{priority = 101}
	)
end

function META:OnLastRemoved()
	event.RemoveListener("KeyInput", "ecs_key_input_system")
	event.RemoveListener("CharInput", "ecs_key_input_system")
end

return META:Register()
