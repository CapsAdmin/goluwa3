-- states that put a character in a sequence or a stance of someone's choosing, set with
-- character_pose:SetState(name, arg). An outfit holds its wearer in a pose this way
local function parse(inst)
	if inst.parsed_for ~= inst.arg then
		inst.parsed_for = inst.arg
		local fields = {}

		for field in ((inst.arg or "") .. "|"):gmatch("(.-)|") do
			fields[#fields + 1] = field
		end

		inst.sequence = fields[1]
		inst.rate = tonumber(fields[2]) or 1
		inst.offset = tonumber(fields[3]) or 0
		inst.min = tonumber(fields[4]) or 0
		inst.max = tonumber(fields[5]) or 1
		inst.flags = fields[6] or ""
		inst.frame = 0
	end

	return inst
end

-- whether the sequence a character is held in is one it moves along the ground in, such as a run. That one is
-- not a pose to hold: it takes the place of what the character walks and runs in, in step with the ground and
-- with its legs and footsteps as they are. One that does not loop is always held, some acted ones end a step away
local FORWARD = {move_x = 1, move_y = 0}

local function get_moved(inst, clips)
	local clip = clips[parse(inst).sequence]

	if inst.moved_clip ~= clip then
		inst.moved_clip = clip
		inst.moved = clip ~= nil and clip.Loop ~= false and clip:GetGroundSpeed(FORWARD) > 0
	end

	return inst.moved
end

return {
	-- arg is "sequence|rate|offset|min|max|flags": the part of the sequence from min to max (0 to 1) plays at rate
	-- times its own speed starting offset in, and a rate of 0 holds the pose at the offset. flags are letters:
	-- p plays back and forth, o plays once and holds the end, i plays backwards. Only the sequence is needed.
	-- A sequence the model does not have leaves the character as it was
	sequence = {
		Kind = "state",
		Enter = 0.2,
		Exit = 0.25,
		Locomotion = false,
		Legs = false,
		Sequence = function(inst, suffix, clips)
			local name = parse(inst).sequence

			if clips[name] and not get_moved(inst, clips) then return name end
		end,
		-- the sequence the character moves in while the state is on, for one it moves along the ground in
		Gait = function(inst, clips)
			if get_moved(inst, clips) then return inst.sequence end
		end,
		-- where in the sequence the character is, 0 to 1
		Cycle = function(inst, duration, dt)
			parse(inst)
			-- whoever set the state can move the offset while it is on
			local offset = inst.live_offset or inst.offset
			local range = inst.max - inst.min
			local cycle = inst.min

			if range ~= 0 then
				local ping_pong = inst.flags:find("p", 1, true)
				local frame = inst.frame + inst.rate / duration / math.abs(range) * dt

				if inst.flags:find("o", 1, true) then
					frame = math.clamp(frame, 0, ping_pong and 2 or 1)
				else
					frame = frame % 2
				end

				inst.frame = frame

				if ping_pong then
					cycle = inst.min + math.abs(1 - (frame + 1 + offset) % 2) * range
				else
					cycle = inst.min + (frame + offset) % 1 * range
				end
			end

			if inst.flags:find("i", 1, true) then cycle = 1 - cycle end

			return math.clamp(cycle, 0, 1)
		end,
	},
	-- arg is the stance the character idles, walks and runs in ("pistol", "melee2", ...) whatever it holds. One
	-- the model has no idle for leaves the character as it was
	stance = {
		Kind = "state",
		Enter = 0.2,
		Exit = 0.25,
		Stance = function(inst, clips)
			if clips["idle_" .. inst.arg] then return inst.arg end
		end,
	},
}
