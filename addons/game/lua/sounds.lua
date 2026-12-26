local event = import("goluwa/event.lua")
local new_event = import("goluwa/network/replicated_event.lua")
local vfs = import("goluwa/filesystem/vfs.lua")
local resource = import("goluwa/resource.lua")
local assets = import("goluwa/assets.lua")
local pvars = import("goluwa/cli/pvars.lua")
local audio = AUDIO and import("goluwa/audio.lua")
local render3d = RENDER_3D and import("goluwa/render3d/render3d.lua")
local sounds = {}
local VOICES = 3
local REFERENCE_DISTANCE = 2
local AUDIBLE = 10 ^ (-45 / 20)
local voices = {}
local missing = {}
local missing_generation = vfs.mount_generation

function sounds.CreateSource(path)
	if missing_generation ~= vfs.mount_generation then
		missing = {}
		missing_generation = vfs.mount_generation
	end

	if missing[path] then return end

	local full_path = (
			path:starts_with("sounds/") or
			vfs.IsPathAbsolute(path)
		) and
		path or
		"sound/" .. path

	if not (assets.virtual_assets[full_path] or vfs.IsFile(full_path)) then
		missing[path] = true

		-- silent until it is there
		if resource.repository then
			resource.repository:Get(full_path, function()
				missing[path] = nil
			end, function() end)
		end

		return
	end

	resource.skip_providers = true
	local source = audio.CreateSource(full_path)
	resource.skip_providers = false
	source:SetNormalized(true)
	source:SetReferenceDistance(REFERENCE_DISTANCE)
	return source
end

function sounds.SPLToVolume(spl_at_1m)
	if not audio then return 0 end

	return audio.SPLToVolume(spl_at_1m - 20 * math.log10(REFERENCE_DISTANCE))
end

do
	local SPEECH_SPL = 78
	local dialog_gain = pvars.Setup2{
		key = "audio_dialog_gain",
		category = "Engine",
		group = "Audio",
		prefix = "audio_",
		default = 14,
		min = 0,
		max = 30,
		friendly = "dialog gain",
		help = "how many dB louder than a real voice characters speak, so they are heard over a fight. It is the speaker that is louder: distance, walls and rooms still shape the voice. 0 is a real voice",
	}

	-- the volume of any character that speaks
	function sounds.GetSpeechVolume()
		return sounds.SPLToVolume(SPEECH_SPL + dialog_gain:Get())
	end
end

function sounds.GetLevel(position, volume)
	return volume * REFERENCE_DISTANCE / math.max(position:Distance(audio.GetListenerPosition()), REFERENCE_DISTANCE)
end

function sounds.IsAudible(position, volume)
	return sounds.GetLevel(position, volume) >= AUDIBLE
end

local function get_voices(path)
	local entry = voices[path]

	if not entry then
		local first = sounds.CreateSource(path)

		if not first then return end

		entry = {first, next = 1}

		for i = 2, VOICES do
			entry[i] = sounds.CreateSource(path)
		end

		voices[path] = entry
	end

	return entry
end

-- loads a sound's voices ahead of its first play
function sounds.Preload(path)
	return get_voices(path) ~= nil
end

event.AddListener("GeneratedSoundChanged", "sounds_voices", function(path)
	local value = path:sub(#"sound/" + 1)
	voices[value] = nil
	missing[value] = nil
end)

local function get_voice(path)
	local entry = get_voices(path)

	if not entry then return end

	local voice = entry[entry.next]
	entry.next = entry.next % VOICES + 1
	return voice
end

function sounds.Play(path, position, volume, pitch, start_fraction, fade_in, fade_in_fraction, keep)
	if not audio or not CLIENT then return end

	volume = volume or 1

	if not sounds.IsAudible(position, volume) then return end

	local voice = get_voice(path)

	if not voice then return end

	voice:SetGain(volume)
	voice:SetPitch(pitch or 1)
	voice:SetPosition(position:Copy())
	voice:SetFadeIn(fade_in or 0)
	voice:SetFadeInFraction(fade_in_fraction or 0)
	voice:SetFadeOut(keep and math.max(voice:GetDuration() - keep, 0) or 0)
	voice:Play(start_fraction or 0, "fraction")
end

function sounds.PlayRandom(paths, position, volume, pitch, keep)
	if paths then
		sounds.Play(paths[math.random(#paths)], position, volume, pitch, nil, nil, nil, keep)
	end
end

do
	local function enabled()
		return AUDIO and CLIENT
	end

	-- replicated: the authority calls these and every client plays the sound, spl is dB SPL at 1 m
	sounds.Emit = new_event(
		"sounds_emit",
		function(entity, path, spl, pitch, keep)
			if entity:IsValid() then
				sounds.Play(
					path,
					entity.transform:GetWorldPosition(),
					sounds.SPLToVolume(spl),
					pitch,
					nil,
					nil,
					nil,
					keep
				)
			end
		end,
		enabled
	)
	sounds.EmitAt = new_event(
		"sounds_emit_at",
		function(position, path, spl, pitch, keep)
			sounds.Play(path, position, sounds.SPLToVolume(spl), pitch, nil, nil, nil, keep)
		end,
		enabled
	)

	function sounds.EmitRandom(entity, paths, spl, keep)
		sounds.Emit(entity, paths[math.random(#paths)], spl, math.randomf(0.95, 1.05), keep)
	end
end

if audio and RENDER_3D then
	event.AddListener("Update", "sounds_listener", function()
		local camera = render3d.GetCamera()
		local rotation = camera:GetRotation()
		audio.SetListenerPosition(camera:GetPosition():Copy())
		audio.SetListenerOrientation(rotation:GetForward(), rotation:GetUp())
	end)
end

return sounds
