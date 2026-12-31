local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local players = import("goluwa/network/players.lua")
local movesets = import("lua/movesets.lua")
local move_guide = import("lua/jrpg/move_guide.lua")
-- what the local player has strung together: the moves that led to it, the hits, the damage and how stylish it was. It
-- only counts, nothing in the game goes by it
local combo = {}
combo.__index = combo
-- seconds without a hit until it is over, and how long it still shows then
combo.Window = 2.6
combo.Linger = 1.6
combo.MaxSteps = 40
combo.Ranks = {
	{Letter = "D", Word = "Decent", Points = 0},
	{Letter = "C", Word = "Clean", Points = 110},
	{Letter = "B", Word = "Brutal", Points = 250},
	{Letter = "A", Word = "Artful", Points = 420},
	{Letter = "S", Word = "Savage", Points = 620},
	{Letter = "SS", Word = "Sublime", Points = 850},
	{Letter = "SSS", Word = "Sin itself", Points = 1100},
}
-- for a hit, for one in the air on top of it and for a move that hits for the first time in a while
local HIT = 16
local AIRBORNE = 8
local FRESH = 55
local NAMED = 45
-- how many moves back one still counts as repeated
local MEMORY = 7
-- points a second that are lost, and the share that is left after being hit
local DECAY = 28
local HURT = 0.45
local MAX_POINTS = 1300

function combo.New()
	return setmetatable({steps = {}, moves = {}, hits = 0, damage = 0, points = 0, rank = 1}, combo)
end

function combo:Clear()
	table.clear(self.steps)
	table.clear(self.moves)
	self.hits, self.damage, self.points, self.rank = 0, 0, 0, 1
	self.last_hit, self.last_step, self.ended, self.rank_time = nil, nil, nil, nil
	self.named, self.named_step, self.named_time = nil, nil, nil
end

function combo:IsActive()
	return self.hits > 0 and not self.ended
end

-- a move begins. What was started long before anything hits did not lead to it
function combo:Start(set, move, now)
	if
		self.ended or
		self.hits == 0 and
		self.last_step and
		now - self.last_step > combo.Window
	then
		self:Clear()
	end

	local steps = self.steps
	local last = steps[#steps]
	local repeats = 0

	for i = math.max(#steps - MEMORY + 1, 1), #steps do
		if steps[i].move == move then repeats = repeats + 1 end
	end

	steps[#steps + 1] = {
		move = move,
		title = move.Title,
		keys = move_guide.GetKeys(set, move, last and last.move),
		time = now,
		hits = 0,
		fresh = 1 / (1 + repeats * 1.5),
	}
	self.moves[#self.moves + 1] = move
	self.set = set
	self.last_step = now

	if #steps > combo.MaxSteps then
		table.remove(steps, 1)
		table.remove(self.moves, 1)
	end
end

function combo:Hit(move_name, amount, airborne, now)
	if self.ended then return end

	local steps = self.steps
	local step

	for i = #steps, 1, -1 do
		if steps[i].move.Name == move_name then
			step = steps[i]

			break
		end
	end

	if not step then return end

	self.hits = self.hits + 1
	self.damage = self.damage + amount
	self.last_hit = now
	local points = HIT * step.fresh + (airborne and AIRBORNE or 0)

	if step.hits == 0 then
		points = points + FRESH * step.fresh

		if step == steps[#steps] then
			local named = move_guide.FindCombo(self.set, self.moves)

			if named then
				self.named, self.named_step, self.named_time = named, step, now
				points = points + NAMED * step.fresh
			end
		end
	end

	step.hits = step.hits + 1
	step.hit_time = now
	self.points = math.min(self.points + points, MAX_POINTS)
end

function combo:Hurt()
	self.points = self.points * HURT
end

function combo:Update(now, dt)
	if self.hits == 0 then return end

	if self.ended then
		if now - self.ended > combo.Linger then self:Clear() end

		return
	end

	self.points = math.max(self.points - DECAY * dt, 0)
	local rank = 1

	for i, info in ipairs(combo.Ranks) do
		if self.points >= info.Points then rank = i end
	end

	if rank ~= self.rank then
		self.rank_up = rank > self.rank
		self.rank, self.rank_time = rank, now
	end

	if now - self.last_hit > combo.Window then self.ended = now end
end

-- 1 right after a hit and 0 when it is over
function combo:GetTimeLeft(now)
	return self.last_hit and
		not self.ended and
		math.clamp(1 - (now - self.last_hit) / combo.Window, 0, 1) or
		0
end

-- how far it is from its rank to the next one
function combo:GetProgress()
	local from, to = combo.Ranks[self.rank], combo.Ranks[self.rank + 1]

	if not to then return 1 end

	return math.clamp((self.points - from.Points) / (to.Points - from.Points), 0, 1)
end

combo.Local = combo.New()

event.AddListener("MoveStarted", "jrpg_combo", function(holder, moveset, move)
	if holder ~= players.GetLocal() then return end

	combo.Local:Start(movesets.Get(moveset), move, system.GetElapsedTime())
end)

event.AddListener("BladeLanded", "jrpg_combo", function(attacker, victim, move_name, amount)
	local rig = players.GetLocal()

	if not rig then return end

	if victim == rig then combo.Local:Hurt() end

	if attacker ~= rig then return end

	local pose = victim:IsValid() and victim.character_pose
	combo.Local:Hit(move_name, amount, pose and pose.airborne, system.GetElapsedTime())
end)

return combo
