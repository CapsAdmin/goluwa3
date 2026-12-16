local T = import("test/environment.lua")
local handheld = import("lua/handheld.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")

local function angle_between(a, b)
	local q = a:GetConjugated() * b
	return math.deg(2 * math.acos(math.min(math.abs(q.w), 1)))
end

-- runs for seconds and returns how far the view is from the aim (degrees rms and largest) and how far it moves up and
-- down (meters, peak to peak)
local function run(camera, seconds, fps, speed)
	local aim = Quat(0, 0, 0, 1)
	local sum, largest, count, low, high = 0, 0, 0, math.huge, -math.huge

	for _ = 1, seconds * fps do
		local rotation, offset = camera:Update(1 / fps, aim, speed, true, 0)
		local angle = angle_between(aim, rotation)
		sum, largest, count = sum + angle ^ 2, math.max(largest, angle), count + 1
		low, high = math.min(low, offset.y), math.max(high, offset.y)
	end

	return math.sqrt(sum / count), largest, high - low
end

T.Test("handheld camera stays near the aim while standing, the same at any frame rate", function()
	local totals = {}

	for _, fps in ipairs{30, 144} do
		local total = 0

		for seed = 1, 4 do
			local rms, largest = run(handheld.New(seed * 977), 60, fps, 0)
			T(largest)["<"](4)
			total = total + rms
		end

		totals[#totals + 1] = total / 4
	end

	T(totals[1])[">"](0.5)
	T(totals[1])["<"](1.3)
	T(totals[2] / totals[1])["~"](1, 0.2)
end)

T.Test("handheld camera bounces when walking and more when running", function()
	local _, _, standing = run(handheld.New(5), 20, 60, 0)
	local _, _, walking = run(handheld.New(5), 20, 60, 1.6)
	local _, _, running = run(handheld.New(5), 20, 60, 5)
	T(walking)[">"](standing * 1.3)
	T(running)[">"](walking * 1.3)
	T(running)["<"](0.12)
end)

T.Test("handheld camera lags a pan, keeps up with a steady one and overshoots where it stops", function()
	local camera = handheld.New(11)
	-- only what following does, without the hand's own motion
	local pvars = import("goluwa/cli/pvars.lua")
	pvars.SetSession("r_handheld_strength", 0)
	local rate = math.rad(90)
	local yaw = 0
	local behind = {}

	local function frame(turning)
		if turning then yaw = yaw + rate / 60 end

		local aim = Quat(0, 0, 0, 1):RotateYaw(yaw)
		local rotation = camera:Update(1 / 60, aim, 0, true, 0)
		-- positive while the view is short of the aim
		local forward, wanted = rotation:GetForward(), aim:GetForward()
		return math.deg(math.asin(math.clamp(wanted:GetCross(forward).y, -1, 1))) * -1
	end

	frame(false)

	for i = 1, 90 do
		behind[i] = frame(true)
	end

	local onset, steady = math.abs(behind[8]), math.abs(behind[90])
	T(onset)[">"](3)
	T(steady)["<"](1)
	local after = {}

	for i = 1, 90 do
		after[i] = frame(false)
	end

	local low, high = 0, 0

	for _, value in ipairs(after) do
		low, high = math.min(low, value), math.max(high, value)
	end

	-- runs on to the other side of the aim, then settles
	T(behind[8] * (behind[8] > 0 and low or high))["<"](0)
	T(math.abs(after[90]))["<"](0.2)
	pvars.SetSession("r_handheld_strength", 1)
end)
