local event = import("goluwa/event.lua")
local new_event = import("goluwa/network/replicated_event.lua")
local vfs = import("goluwa/filesystem/vfs.lua")
local resource = import("goluwa/resource.lua")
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

	if not vfs.IsFile(full_path) then
		missing[path] = true
		return
	end

	resource.skip_providers = true
	local source = audio.CreateSource(full_path)
	resource.skip_providers = false
	source:SetNormalized(true)
	source:SetReferenceDistance(REFERENCE_DISTANCE)
	return source
end

function sounds.Register(name, data, frames, sample_rate)
	local entry = {next = 1}

	for i = 1, VOICES do
		entry[i] = audio.CreateSource{data = data, samples = frames, channels = 1, sample_rate = sample_rate}
		entry[i]:SetNormalized(true)
		entry[i]:SetReferenceDistance(REFERENCE_DISTANCE)
	end

	voices[name] = entry
end

function sounds.SPLToVolume(spl_at_1m)
	return audio.SPLToVolume(spl_at_1m - 20 * math.log10(REFERENCE_DISTANCE))
end

function sounds.GetLevel(position, volume)
	return volume * REFERENCE_DISTANCE / math.max(position:Distance(audio.GetListenerPosition()), REFERENCE_DISTANCE)
end

function sounds.IsAudible(position, volume)
	return sounds.GetLevel(position, volume) >= AUDIBLE
end

local function get_voice(path)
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
