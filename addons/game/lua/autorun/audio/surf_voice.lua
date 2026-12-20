if not CLIENT or not AUDIO then return end

-- the surf's voice (lua/surf_voice.lua) as a stream: made from what the water round the camera is doing, already as the
-- two ears hear it, so it is not placed in the world by the mixer. While it sounds, the single recorded breaks and
-- swashes of autorun/audio/surf_sounds.lua stay silent
local audio = import("goluwa/audio.lua")
local event = import("goluwa/event.lua")
local pvars = import("goluwa/cli/pvars.lua")
local system = import("goluwa/system.lua")
local voice = import("lua/surf_voice.lua")
-- what is made is heard this much later, and a frame may take no longer
local BUFFER_SECONDS = 0.1
-- how fast it comes and goes, and how much of it is left with the head under water
local FADE = 0.4
local SUBMERGED = 0.15
-- the sea is rougher the more wind there is
local SEA_CALM, SEA_WIND = 0.3, 15
pvars.StartGroup("Engine", "Audio", {prefix = "audio_"})
local volume = pvars.Setup2{
	key = "audio_surf",
	default = 1,
	min = 0,
	friendly = "surf",
	help = "level of the surf's sound made from the water itself, 0 gives the recorded breaks back",
}
pvars.EndGroup()
local gain = 0
local ear = {}
local sound
local last = system.GetElapsedTime()

local function fill(data, from, count)
	if gain < 1e-4 then
		for n = from * 2, (from + count) * 2 - 1 do
			data[n] = 0
		end

		return
	end

	voice.Render(data, from, count, gain)
end

event.AddListener("Update", "surf_voice", function()
	if not audio.initialized or not RENDER_3D then return end

	local now = system.GetElapsedTime()
	local dt = math.min(now - last, 0.1)
	last = now
	local level = volume:Get()
	local spray = level > 0 and import("goluwa/render3d/water/nearshore_world.lua").GetSpray()
	local heard = spray and spray.heard
	voice.active = heard ~= nil
	local target = 0

	if heard then
		local position = audio.GetListenerPosition()
		local forward, up = audio.GetListenerOrientation()

		if position and forward and up then
			local right = forward:GetCross(up)
			local flat = math.sqrt(right.x * right.x + right.z * right.z)
			local velocity = audio.GetListenerVelocity()
			local wind = audio.wind and audio.wind:GetLength() or 0
			ear.x, ear.z = position.x, position.z
			ear.y = position.y - import("goluwa/render3d/render3d.lua").GetOceanLevel()
			ear.forward_x, ear.forward_y, ear.forward_z = forward.x, forward.y, forward.z

			if flat > 1e-3 then ear.right_x, ear.right_z = right.x / flat, right.z / flat end

			ear.speed = velocity and velocity:GetLength() or 0
			ear.sea = math.min(SEA_CALM + wind / SEA_WIND, 1.2)

			if ear.right_x then
				voice.Feed(heard, ear)
				target = level * (audio.IsListenerSubmerged() and SUBMERGED or 1)
			end
		end
	end

	gain = gain + (target - gain) * (1 - math.exp(-dt / FADE))

	if not sound and target > 0 then
		sound = audio.CreateStream(fill, BUFFER_SECONDS, voice.SAMPLE_RATE, 2)
		sound:SetSpatial(false)
		sound:Play()
	end
end)
