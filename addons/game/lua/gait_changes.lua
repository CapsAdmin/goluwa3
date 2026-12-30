-- the clips between two ways to stand or move: getting down into a crouch and up again, breaking into a sprint, stopping out
-- of one and stepping around on the spot. They are only for show, whoever moves on just blends out of them
local biped_clips = import("lua/biped_clips.lua")
local gait_changes = {}
local STILL_SPEED = 0.5
local CROUCH_TIME = 0.36
-- a sprint is broken into when it comes this soon after standing or walking, in seconds
local BURST_WITHIN = 0.3
local BURST_FROM = 2.5
local BURST_TIME = 0.32
-- and stopped out of when it slows down to that speed this soon after it, a run is faster than that
local STOP_WITHIN = 0.4
local STOP_SPEED = 3.1
local STOP_TIME = 0.75
-- it goes on instead of stopping once it gets that much faster again
local REGRET = 0.4
local FORWARD = 0.7
-- how much of the lean clips there is, by how hard it accelerates to a side
local LEAN_ACCELERATION = 14

local function new_change(blend)
	local change = {phase = 0}
	change.def = {
		Loop = false,
		Blend = blend,
		Cycle = function()
			return change.phase
		end,
	}
	return change
end

function gait_changes.New()
	return {
		crouch = 0,
		since_slow = math.huge,
		since_sprint = math.huge,
		slowest = math.huge,
		lean = 0,
		crouching = new_change(0.08),
		burst = new_change(0.08),
		stop = new_change(0.12),
		turn = new_change(0.1),
	}
end

-- where it is without having gone through any change, for whatever does something else
function gait_changes.Reset(state, crouched)
	state.crouch = crouched and 1 or 0
	state.active = nil
	state.since_slow, state.since_sprint = math.huge, math.huge
end

function gait_changes.GetLean(state, pose, dt)
	local target = math.clamp(pose.acceleration_right / LEAN_ACCELERATION, -1, 1)
	state.lean = state.lean + (target - state.lean) * math.min(dt * 6, 1)
	return state.lean
end

-- the clip to play and the instance that says where in it the character is, or nothing
function gait_changes.Update(state, pose, speed, forward_speed, sprinting, crouched, suffix, clips, dt)
	state.since_slow = speed < BURST_FROM and 0 or state.since_slow + dt
	local forward = forward_speed > speed * FORWARD

	if sprinting and forward then
		if state.since_sprint > STOP_WITHIN and state.since_slow < BURST_WITHIN then
			state.active, state.burst.phase = "burst", 0
		end

		state.since_sprint = 0
	else
		state.since_sprint = state.since_sprint + dt
	end

	if speed > STILL_SPEED then
		state.crouch = crouched and 1 or 0
	else
		state.crouch = math.clamp(state.crouch + (crouched and dt or -dt) / CROUCH_TIME, 0, 1)
	end

	if state.active == "burst" then
		local change = state.burst
		change.phase = change.phase + dt / BURST_TIME

		if change.phase >= 1 or not sprinting then
			state.active = nil
		else
			local name = biped_clips.GetChange("biped_sprint_start", "run_" .. suffix, suffix, clips)

			if name then return name, change end
		end
	elseif crouched then
		state.active = nil
	elseif
		state.active ~= "stop" and
		speed < STOP_SPEED and
		state.since_sprint > 0 and
		state.since_sprint < STOP_WITHIN
	then
		state.active, state.stop.phase, state.slowest = "stop", 0, speed
		state.since_sprint = math.huge
	end

	if state.active == "stop" then
		local change = state.stop
		change.phase = change.phase + dt / STOP_TIME
		state.slowest = math.min(state.slowest, speed)

		if change.phase >= 1 or speed > state.slowest + REGRET then
			state.active = nil
		else
			local name = biped_clips.GetChange("biped_sprint_stop", "idle_" .. suffix, suffix, clips)

			if name then return name, change end
		end
	end

	if state.crouch > 0 and state.crouch < 1 then
		local change = state.crouching
		change.phase = crouched and state.crouch or 1 - state.crouch
		local name = biped_clips.GetChange(
			crouched and "biped_crouch_down" or "biped_crouch_up",
			(crouched and "cidle_" or "idle_") .. suffix,
			suffix,
			clips
		)

		if name then return name, change end
	end

	local turn = pose.turn

	if turn.phase and not crouched then
		state.turn.phase = turn.phase
		local name = biped_clips.GetChange("biped_turn_" .. turn.side, "idle_" .. suffix, suffix, clips)

		if name then return name, state.turn end
	end
end

return gait_changes
