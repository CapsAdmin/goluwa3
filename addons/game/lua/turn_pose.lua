-- the feet of whoever stands stay where they are while it looks around, and step after it once the body is twisted too far.
-- The body of a character always faces where it looks, so what is kept here is how far its legs are behind that
local turn_pose = {}
-- how far the legs can be behind before they step, and before they are dragged along
local START = math.rad(55)
local MAX = math.rad(105)
-- a smaller twist is stepped out of too after a while
local REST_START = math.rad(18)
local REST_TIME = 0.9
local TIME = 0.55
-- the part of the clip the legs turn in, it only settles after that
local TURNED = 0.88
-- who moves has its legs under it again this fast, per second
local RELEASE = 12
-- they go after the body while it turns, slower than that
local TRAIL = 8
local TRAIL_MAX = math.rad(35)
local STILL_SPEED = 0.3
local LEVEL = 1e-3

function turn_pose.New()
	-- offset: from where the body faces to where the legs do, left is positive
	return {offset = 0, rest = 0, phase = nil, side = nil, seen_yaw = nil}
end

function turn_pose.Reset(state)
	state.offset, state.rest = 0, 0
	state.phase, state.side, state.seen_yaw = nil, nil, nil
end

local function wrap(angle)
	return (angle + math.pi) % (math.pi * 2) - math.pi
end

-- trails: whether the legs of who moves are behind while it turns, or right under it
function turn_pose.Update(state, yaw, speed, allowed, trails, dt)
	local turned = state.seen_yaw and wrap(yaw - state.seen_yaw) or 0
	state.seen_yaw = yaw

	if not allowed or speed > STILL_SPEED then
		state.phase, state.side, state.rest = nil, nil, 0

		if allowed and trails then
			local offset = state.offset - turned

			-- further than that is from standing and only gets less
			if math.abs(offset) > TRAIL_MAX then
				offset = math.clamp(
					offset,
					-math.max(math.abs(state.offset), TRAIL_MAX),
					math.max(math.abs(state.offset), TRAIL_MAX)
				)
			end

			state.offset = offset * math.exp(-TRAIL * dt)
		else
			state.offset = state.offset * math.exp(-RELEASE * dt)
		end

		if math.abs(state.offset) < LEVEL then state.offset = 0 end

		return
	end

	state.offset = math.clamp(state.offset - turned, -MAX, MAX)
	local twist = math.abs(state.offset)

	if not state.phase then
		state.rest = twist > REST_START and state.rest + dt or 0

		if twist < START and state.rest < REST_TIME then return end

		state.phase, state.rest = 0, 0
		-- the legs are behind on the right when it turned left
		state.side = state.offset < 0 and "left" or "right"
	end

	local before = math.min(state.phase / TURNED, 1)
	state.phase = state.phase + dt / TIME
	local after = math.min(state.phase / TURNED, 1)

	-- whatever is left of the way over what is left of the time, so it ends there even if the view turns on
	if before < 1 then
		state.offset = state.offset * (1 - (after - before) / (1 - before))
	end

	if state.phase >= 1 then state.phase, state.side = nil, nil end
end

return turn_pose
