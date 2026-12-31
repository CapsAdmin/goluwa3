local event = import("goluwa/event.lua")
local network = import("goluwa/network/network.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local movesets = import("lua/movesets.lua")
local move_guide = import("lua/jrpg/move_guide.lua")
-- what the inventory shows about a blade: how it compares to the others, its combos, and the one who holds it doing one.
-- weapons.Guide, the game addon knows it only by that name
local weapon_guide = {}
-- what fills a bar
local MOST_DAMAGE, MOST_RANGE, MOST_SPEED, MOST_WEIGHT = 45, 2.6, 4, 15
local JUMP = Vec3(0, 6, 0)
-- when somebody who jumped for a combo in the air begins it
local JUMP_TIME = 0.24
local playing

local function get_melee(weapon)
	return weapon.weapon_melee
end

-- hits a second in the string of light attacks
local function get_speed(set)
	local hits, time = 0, 0

	for _, move in ipairs(set.Combo) do
		time = time + move.Duration * move.Cancel

		for _, move_event in ipairs(move.Events) do
			if move_event.Type == "hit" then hits = hits + 1 end
		end
	end

	return hits / time
end

-- {label, text, how much of the bar is filled}
function weapon_guide.GetStats(weapon)
	local melee = get_melee(weapon)

	-- what a spell does is the same with any staff
	if not melee or movesets.GetEvent(movesets.Get(melee.Moveset).Combo[1], "spell") then
		return
	end

	local damage = melee.Damage * weapon.weapon:GetDamageScale()
	local speed = get_speed(movesets.Get(melee.Moveset)) * weapon.weapon.RateMultiplier
	return {
		{"Damage", (
			"%i"
		):format(math.round(damage)), damage / MOST_DAMAGE},
		{"Reach", (
			"%.1f m"
		):format(melee.Range), melee.Range / MOST_RANGE},
		{"Speed", (
			"%.1f hits/s"
		):format(speed), speed / MOST_SPEED},
		{
			"Weight",
			(
				"%.1f kg"
			):format(weapon.weapon.Weight),
			weapon.weapon.Weight / MOST_WEIGHT,
		},
	}
end

function weapon_guide.GetCombos(weapon)
	local melee = get_melee(weapon)
	return melee and move_guide.GetCombos(movesets.Get(melee.Moveset))
end

function weapon_guide.CanPlay()
	return network.HasAuthority()
end

function weapon_guide.Play(holder, weapon, combo)
	weapon_guide.Stop()
	playing = {holder = holder, weapon = weapon, combo = combo, step = 0, time = 0}

	if combo.Group == move_guide.AIR and holder.character_movement:GetGrounded() then
		holder.character_movement:Push(JUMP)
		playing.wait = JUMP_TIME
	end
end

function weapon_guide.Stop()
	if not playing then return end

	local runner = playing.holder:IsValid() and playing.holder.move_runner

	if runner and runner:IsPlaying() then runner:Interrupt() end

	playing = nil
end

-- who does which combo, and at which step of it
function weapon_guide.GetPlaying()
	if playing then return playing.holder, playing.combo, playing.step end
end

event.AddListener("Update", "weapon_guide", function(dt)
	if not playing then return end

	local holder, weapon = playing.holder, playing.weapon

	if
		not holder:IsValid() or
		not weapon:IsValid()
		or
		weapon.weapon.Equipped ~= "right" or
		holder.health:IsDead()
	then
		playing = nil
		return
	end

	playing.time = playing.time + dt

	if playing.wait and playing.time < playing.wait then return end

	local runner = holder.move_runner
	local steps = playing.combo.Steps

	if not steps[playing.step + 1] then
		if not runner or not runner:IsPlaying() then playing = nil end
	elseif
		playing.step == 0 or
		not runner:IsPlaying()
		or
		runner.time / runner.duration >= runner.move.Cancel
	then
		playing.step = playing.step + 1

		if not weapon.weapon_melee:StartMove(steps[playing.step].Move, true) then
			playing = nil
		end
	end
end)

return weapon_guide
