-- Motion blur the slow way, to compare the filter (post/motion_blur_pass.lua) against: while it is on, every picture
-- shown is the average of `samples` real frames stepping through the shutter time, and the game advances by the shutter
-- time a picture, so it runs in slow motion. `motion_blur_reference [samples] [shutter]` turns it on, the same command
-- again off. Turning the view is not slowed, so it blurs more here than it would at full speed.
local system = import("goluwa/system.lua")
local commands = import("goluwa/cli/commands.lua")
local pvars = import("goluwa/cli/pvars.lua")
local event = import("goluwa/event.lua")
local readiness = import("goluwa/readiness.lua")
local reference = {}
local DEFAULT_SAMPLES = 32
local DEFAULT_SHUTTER = 1 / 30
local active

-- "off", "waiting" (for the anti-aliasing to change), "accumulating" (the first picture) or "showing"
function reference.GetState()
	if not active then return "off" end

	if active.waiting then return "waiting" end

	return active.pictures == 0 and "accumulating" or "showing"
end

-- whether the averages are what is shown
function reference.IsSampling()
	return active ~= nil and not active.waiting
end

-- the frame time that steps a sub frame through the shutter, whatever the time scale is now. a frozen game stays so
local function set_step()
	local time_scale = system.GetTimeScale()

	if time_scale > 0 then
		system.SetFixedFrameTime(active.shutter / active.samples / time_scale)
	end
end

function reference.Start(samples, shutter)
	reference.Stop()
	samples = math.max(math.floor(samples or DEFAULT_SAMPLES), 1)

	if not shutter or shutter <= 0 then
		shutter = import("goluwa/render3d/post/filters/engine.lua").motion_blur:Get("shutter")

		if shutter <= 0 then shutter = DEFAULT_SHUTTER end
	end

	active = {
		samples = samples,
		shutter = shutter,
		count = 0,
		pictures = 0,
		fixed_dt = system.GetFixedFrameTime(),
	}
	local render3d = import("goluwa/render3d/render3d.lua")

	-- sub frames are not to be blended with each other by a temporal resolve. without one nothing changes
	if not render3d.IsTemporalAntiAliasingEnabled() then
		set_step()
		return
	end

	-- changing it builds pipelines, which frames are not sampled through
	local started = active
	started.waiting = true
	started.aa = pvars.Get("r_aa")
	pvars.SetSession("r_aa", "none")

	readiness.WhenReady(function()
		if active ~= started then return end

		started.waiting = false
		set_step()
	end)
end

function reference.Stop()
	if not active then return end

	system.SetFixedFrameTime(active.fixed_dt)

	if active.aa then pvars.SetSession("r_aa", active.aa) end

	active = nil
end

-- once per drawn frame: the weight this frame has in the average, and whether to show the average with it
function reference.TakeSample()
	local frame = system.GetFrameNumber()

	if active.frame ~= frame then
		active.frame = frame
		active.count = active.count % active.samples + 1
		-- the first picture is shown as it builds up, there is none before it
		active.publish = active.count == active.samples or active.pictures == 0

		if active.count == active.samples then
			active.pictures = active.pictures + 1
		end

		set_step()
	end

	return 1 / active.count, active.publish
end

event.AddListener("Draw2D", "motion_blur_reference", function()
	if not active then return end

	local text = active.waiting and
		"preparing" or
		string.format(
			"%d sub frames over %g s a picture, sampling %d",
			active.samples,
			active.shutter,
			active.count
		)
	import("goluwa/debug_draw.lua").DrawTextBlock({"motion_blur_reference: " .. text}, 8, 40, {padding = 6, background_alpha = 0.6})
end)

-- spaces or a comma between the two, commands split only on commas
commands.Add("motion_blur_reference=string|nil,string|nil", function(first, second)
	if active then return reference.Stop() end

	local numbers = {}

	for word in ((first or "") .. " " .. (second or "")):gmatch("%S+") do
		numbers[#numbers + 1] = tonumber(word) or error("motion_blur_reference: " .. word .. " is not a number")
	end

	reference.Start(numbers[1], numbers[2])
end)

return reference
