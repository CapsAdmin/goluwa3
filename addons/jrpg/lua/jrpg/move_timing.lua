-- where the hits, the slams and the sounds of a move are in time next to what is seen of it, from a record of the blade and
-- the bodies in every frame, see examples/move_check.lua
local move_timing = {}
-- the parts of a body a blade can meet, as capsules between two bones
local CAPSULES = {
	{"body", "chest", 0.16},
	{"chest", "neck", 0.17},
	{"neck", "head", 0.12},
	{"thigh_r", "calf_r", 0.1},
	{"thigh_l", "calf_l", 0.1},
	{"calf_r", "foot_r", 0.08},
	{"calf_l", "foot_l", 0.08},
	{"upperarm_r", "forearm_r", 0.07},
	{"upperarm_l", "forearm_l", 0.07},
}
move_timing.Bones = {
	"body",
	"chest",
	"neck",
	"head",
	"thigh_r",
	"calf_r",
	"foot_r",
	"thigh_l",
	"calf_l",
	"foot_l",
	"upperarm_r",
	"forearm_r",
	"upperarm_l",
	"forearm_l",
}
-- half of how wide a blade is
move_timing.BladeRadius = 0.05
-- seconds a hit may come before the blade is there, and after it got there: a frame and two
move_timing.Early = 0.017
move_timing.Late = 0.038
-- metres a cut may pass by, what it hits is wider than its bones, and a thrust, which are spread around who is hit
move_timing.Reach = 0.12
move_timing.ThrustReach = 0.3
-- seconds around a hit in which its swing is looked for
move_timing.Window = 0.2
-- metres per second the tip of a blade has to reach within these seconds of a hit
move_timing.SlowSpeed = 10
move_timing.Swing = 0.07
-- seconds between a slam and what comes down for it
move_timing.Slam = 0.038
-- how high above the ground the blade, the feet of who lands and the middle of who is thrown down are then
move_timing.BladeHeight = 0.12
-- how near the blade is to as deep as it goes when it has dug in
move_timing.DigDepth = 0.05
move_timing.FeetHeight = 0.2
move_timing.BodyHeight = 0.4
-- how high the feet were before that if somebody lands
move_timing.JumpHeight = 0.45
-- how much of a move the swing of a blade takes at least
move_timing.LeastSwing = 0.002
local STEPS = 8

local function get_segment_distance(p1, q1, p2, q2)
	local d1, d2, r = q1 - p1, q2 - p2, p1 - p2
	local a, e, f = d1:Dot(d1), d2:Dot(d2), d2:Dot(r)
	local c, b = d1:Dot(r), d1:Dot(d2)
	local denominator = a * e - b * b
	local s = denominator > 1e-9 and math.clamp((b * f - c * e) / denominator, 0, 1) or 0
	local t = (b * s + f) / e

	if t < 0 then
		t = 0
		s = math.clamp(-c / a, 0, 1)
	elseif t > 1 then
		t = 1
		s = math.clamp((b - c) / a, 0, 1)
	end

	return ((p1 + d1 * s) - (p2 + d2 * t)):GetLength()
end

-- metres between the blade and the body, 0 or less while it is in it
local function get_gap(base, tip, from, to, t)
	local gap = math.huge

	for _, capsule in ipairs(CAPSULES) do
		local a = from[capsule[1]]:GetLerped(t, to[capsule[1]])
		local b = from[capsule[2]]:GetLerped(t, to[capsule[2]])
		gap = math.min(gap, get_segment_distance(base, tip, a, b) - capsule[3] - move_timing.BladeRadius)
	end

	return gap
end

local function get_lowest(bones)
	local low = math.huge

	for _, name in ipairs{"body", "chest", "head"} do
		low = math.min(low, bones[name].y)
	end

	return low
end

-- between two places seen from two centers, around them: a spin goes far between two frames
local function get_between(from_center, from, to_center, to, t)
	local a, b = from - from_center, to - to_center
	local length_a, length_b = a:GetLength(), b:GetLength()
	local angle = math.acos(math.clamp(a:Dot(b) / (length_a * length_b), -1, 1))
	local center = from_center:GetLerped(t, to_center)

	if angle < 0.05 or angle > 3 then return center + a:GetLerped(t, b) end

	local way = a * (math.sin((1 - t) * angle) / length_a) + b * (math.sin(t * angle) / length_b)
	return center + way * (math.lerp(t, length_a, length_b) / math.sin(angle))
end

-- the record in steps finer than a frame
local function get_samples(record)
	local samples = {}

	for i = 2, #record.Frames do
		local a, b = record.Frames[i - 1], record.Frames[i]
		local dt = b.Time - a.Time
		-- without what the whole body does, a dash is no swing
		local speed = ((b.Tip - b.Attacker.chest) - (a.Tip - a.Attacker.chest)):GetLength() / dt

		for step = 1, STEPS do
			local t = step / STEPS
			local base = get_between(a.Attacker.chest, a.Base, b.Attacker.chest, b.Base, t)
			local tip = get_between(a.Attacker.chest, a.Tip, b.Attacker.chest, b.Tip, t)
			samples[#samples + 1] = {
				Time = a.Time + dt * t,
				Gap = get_gap(base, tip, a.Victim, b.Victim, t),
				Low = math.min(base.y, tip.y),
				Body = math.lerp(t, get_lowest(a.Victim), get_lowest(b.Victim)),
				Feet = math.lerp(
					t,
					math.min(a.Attacker.foot_r.y, a.Attacker.foot_l.y),
					math.min(b.Attacker.foot_r.y, b.Attacker.foot_l.y)
				),
				Speed = speed,
				Held = b.Held,
				Airborne = b.Airborne and 1 or 0,
			}
		end
	end

	return samples
end

-- the time in ranges where test is true that is nearest to time, and the range
local function find_range(samples, time, window, test)
	local best, first, last, start

	for i, sample in ipairs(samples) do
		local on = test(sample)

		if on and not start then start = sample.Time end

		if start and (not on or i == #samples) then
			local stop = sample.Time
			local distance = math.max(start - time, time - stop, 0)

			if distance <= window and (not best or distance < best) then
				best, first, last = distance, start, stop
			end

			start = nil
		end
	end

	return first, last
end

local function ms(seconds)
	return string.format("%+.0f ms", seconds * 1000)
end

-- the phase that has it happen at another time
local function get_phase(at, from, to, move)
	return at + (to - from) / move.Duration
end

-- the moment nearest to time the blade is in the body, or passes by as near as it gets on its way
local function find_contact(samples, time, reach)
	local first, last = find_range(samples, time, move_timing.Window, function(sample)
		return sample.Gap <= 0
	end)
	local best = first and math.max(first - time, time - last, 0)

	for i = 2, #samples - 1 do
		local sample = samples[i]
		local distance = math.abs(sample.Time - time)

		if
			sample.Gap > 0 and
			sample.Gap <= reach and
			sample.Gap <= samples[i - 1].Gap and
			sample.Gap < samples[i + 1].Gap and
			distance <= move_timing.Window and
			(
				not best or
				distance < best
			)
		then
			best, first, last = distance, sample.Time, sample.Time
		end
	end

	return first, last
end

local function check_hit(samples, time, event, move, last_time)
	local closest = math.huge
	local near = 0
	local stuck = false

	for _, sample in ipairs(samples) do
		local distance = math.abs(sample.Time - time)

		if distance <= move_timing.Window then
			closest = math.min(closest, sample.Gap)

			if sample.Held then stuck = true end

			if distance <= move_timing.Swing then near = math.max(near, sample.Speed) end
		end
	end

	local thrust = math.abs(event.Cut.z) > 0.7 * event.Cut:GetLength()
	local first, last = find_contact(samples, time, thrust and move_timing.ThrustReach or move_timing.Reach)
	local row = {Kind = "hit", At = event.At}
	-- it is still in there from the hit before
	stuck = stuck or
		first and
		last_time and
		last_time > first - move_timing.Early and
		time < last + move_timing.Late

	if first then
		row.Text = string.format(
			"hit %.3f: the blade is there from %s to %s",
			event.At,
			ms(first - time),
			ms(last - time)
		)
		-- in who is stuck on the blade it is all along
		row.Bad = first - time > move_timing.Early or not stuck and time - first > move_timing.Late

		if row.Bad then
			row.Wanted = get_phase(event.At, time, first + math.min((last - first) / 2, 0.012), move)
			row.Text = row.Text .. string.format(", at %.3f", row.Wanted)
		end
	else
		row.Bad, row.Missed = true, true
		row.Text = string.format("hit %.3f: the blade is %.0f cm away", event.At, closest * 100)
	end

	if row.Bad then
		local passes = {}

		for i = 2, #samples - 1 do
			local sample = samples[i]

			if
				math.abs(sample.Time - time) <= move_timing.Window and
				sample.Gap <= samples[i - 1].Gap and
				sample.Gap < samples[i + 1].Gap
			then
				passes[#passes + 1] = string.format("%s %.0f cm", ms(sample.Time - time), sample.Gap * 100)
			end
		end

		row.Text = row.Text .. " (passes: " .. table.concat(passes, ", ") .. ")"
	end

	if not stuck and not move.Land and near < move_timing.SlowSpeed then
		row.Bad = true
		row.Text = row.Text .. string.format(", it moves at %.0f m/s", near)
	end

	return row
end

-- who is held or was just let go is thrown down, who jumped lands and the blade comes down or tears out of the ground:
-- one of them has to do it then
local function check_slam(samples, time, effect, move)
	local held, jumped = false, false

	for _, sample in ipairs(samples) do
		if sample.Time <= time and time - sample.Time < 0.3 then
			held = held or sample.Held
			jumped = jumped or sample.Airborne == 1 or sample.Feet > move_timing.JumpHeight
		end
	end

	local best, what

	local function add(name, key, height, tears)
		local first, last = find_range(
			samples,
			time,
			move_timing.Window,
			function(sample)
				return sample[key] <= height
			end
		)

		if not first then return end

		-- what was there all along does not come down
		if
			first > samples[1].Time and
			(
				not best or
				math.abs(first - time) < math.abs(best - time)
			)
		then
			best, what = first, name .. " comes down"
		end

		if tears and (not best or math.abs(last - time) < math.abs(best - time)) then
			best, what = last, name .. " tears out"
		end
	end

	if held then add("the victim", "Body", move_timing.BodyHeight) end

	add("the blade", "Low", move_timing.BladeHeight, true)
	local deepest = math.huge

	for _, sample in ipairs(samples) do
		if math.abs(sample.Time - time) <= move_timing.Window then
			deepest = math.min(deepest, sample.Low)
		end
	end

	-- one that is low already digs in
	if deepest < 0 then add("the blade", "Low", deepest + move_timing.DigDepth) end

	if jumped then
		add("who jumped", "Feet", move_timing.FeetHeight)
		add("who jumped", "Airborne", 0)
	end

	local row = {Kind = "slam", At = effect[1]}
	row.Bad = not best or math.abs(best - time) > move_timing.Slam

	if best then
		row.Wanted = get_phase(effect[1], time, best, move)
		row.Text = string.format(
			"%s %.3f: %s %s%s",
			effect[2],
			effect[1],
			what,
			ms(best - time),
			row.Bad and string.format(", at %.3f", row.Wanted) or ""
		)
	else
		local low = math.huge

		for _, sample in ipairs(samples) do
			if math.abs(sample.Time - time) < 0.1 then
				low = math.min(low, held and sample.Body or sample.Low)
			end
		end

		row.Text = string.format(
			"%s %.3f: %s does not come down, %.0f cm up",
			effect[2],
			effect[1],
			held and "the victim" or "the blade",
			low * 100
		)
	end

	return row
end

function move_timing.Check(move, record)
	local samples = get_samples(record)
	local rows = {}
	local last_time

	for _, fired in ipairs(record.Events) do
		-- a cut without a swing of its own shows up on who was cut before
		if
			fired.Event.Type == "hit" and
			fired.Event.Swing[2] - fired.Event.Swing[1] > move_timing.LeastSwing
		then
			rows[#rows + 1] = check_hit(samples, fired.Time, fired.Event, move, last_time)
			last_time = fired.Time
		end
	end

	for _, effect in ipairs(move.Effects or {}) do
		if effect[2] == "slam" and effect.At == "ground" then
			for _, frame in ipairs(record.Frames) do
				if frame.Phase and frame.Phase >= effect[1] then
					rows[#rows + 1] = check_slam(samples, frame.Time, effect, move)

					break
				end
			end
		end
	end

	return rows
end

return move_timing
