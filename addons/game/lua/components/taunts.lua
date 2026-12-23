local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local spatial = import("goluwa/entities/spatial.lua")
local movesets = import("lua/movesets.lua")
local PlayerController = import("lua/components/player_controller.lua")
local NO_LINES = {}
local GAP_MIN, GAP_MAX = 1.5, 4
local LINE_GAP = 0.3
local HEAVY_HIT = 0.35
local HEAVY_HIT_PAUSE = 0.8
local REVIVE_DELAY = 0.7
local RARE_CHANCE = 0.08
local CROWD_CHANCE = 0.15
local CROWD_SIZE = 3
local CROWD_RADIUS = 8
local LOOK_INTERVAL = 0.5
local MEET_RADIUS = 8
local MEET_AGAIN = 120
local PHYSGUN_AGAIN = 60
local MISS_RANGE = 40
local MISS_ANGLE = math.cos(math.rad(12))
local MISS_REACH = 4
local HIT_BEFORE_SHOT = 0.1
local MISS_DELAY = 0.4
local IDLE_AFTER = 6
local IDLE_MIN, IDLE_MAX = 8, 14
local IDLE_LINES = 3
local IDLE_RANGE = 20
local ATTENTION_TIME = 10
local aim_forward = Vec3()
local META = objects.CreateTemplate("taunts")
META:GetSet("Lines", NO_LINES)

function META:Initialize()
	self.time = 0
	self.next_line = 0
	self.next_look = 0
	self.last_attack = -math.huge
	self.last_hurt = -math.huge
	self.last_met = -math.huge
	self.last_physgun = -math.huge
	self.next_idle = 0
	self.idle_lines = 0
	self.said = {}
	self.queue = {}
	self.partner = NULL
	self.swinging = table.weak("k")
	self:AddGlobalEvent("Update")
	self:AddGlobalEvent("WeaponFired")
end

function META:Taunt(role)
	local pool = self.Lines[role]

	if not pool or self.Owner.health:IsDead() then return false end

	if self.Owner.speech:IsSpeaking() or self.queue[1] or self.time < self.next_line then
		return false
	end

	local count = 0

	for _, taunt in ipairs(pool) do
		if not self.said[taunt] then count = count + 1 end
	end

	local choice

	if count > 0 then
		local pick = math.random(count)

		for _, taunt in ipairs(pool) do
			if not self.said[taunt] then
				pick = pick - 1

				if pick == 0 then
					choice = taunt

					break
				end
			end
		end
	else
		-- everything was said: forget the older half
		local oldest, recent = math.huge, -math.huge

		for _, taunt in ipairs(pool) do
			oldest = math.min(oldest, self.said[taunt])
			recent = math.max(recent, self.said[taunt])
		end

		for _, taunt in ipairs(pool) do
			if self.said[taunt] <= (oldest + recent) / 2 then
				self.said[taunt] = nil
				choice = choice or taunt
			end
		end
	end

	self.said[choice] = self.time

	for _, path in ipairs(choice) do
		self.queue[#self.queue + 1] = path
	end

	self.talked = true
	self.Owner.speech:Say(table.remove(self.queue, 1))
	return true
end

function META:Provoke(role)
	local roll = math.random()

	if roll < RARE_CHANCE then
		role = "Rare"
	elseif roll < RARE_CHANCE + CROWD_CHANCE then
		local position = self.Owner.transform:GetPosition()
		local _, count = spatial.Gather("health", position.x, position.z, CROWD_RADIUS)

		if count / 4 - 1 >= CROWD_SIZE then role = "Crowd" end
	end

	return self:Taunt(role)
end

function META:Hush(pause)
	self.queue = {}
	self.talked = false
	self.Owner.speech:Silence()
	self.next_line = self.time + pause
end

function META:OnAttacked(attacker)
	self.last_attack = self.time
	self.next_idle = self.time + IDLE_AFTER
	self.idle_lines = IDLE_LINES
	self.partner = attacker
end

function META:OnTakeDamage(info)
	local attacker = info.Attacker
	local owner = self.Owner

	if
		not network.HasAuthority() or
		info.Damage <= 0 or
		not attacker or
		attacker == owner or
		not attacker:IsValid()
		or
		not attacker.character_movement
	then
		return
	end

	local met = self.time - self.last_met < MEET_AGAIN
	self.last_hurt = self.time
	self.last_met = self.time
	self.missed_at = nil
	self:OnAttacked(attacker)

	if info.Damage >= owner.health:GetMaxHealth() * HEAVY_HIT then
		self:Hush(HEAVY_HIT_PAUSE)
		return
	end

	if met then self:Provoke("Hurt") else self:Taunt("Greet") end
end

function META:OnDeath()
	if network.HasAuthority() then self:Hush(0) end

	self.died = true
end

function META:OnMissed(attacker)
	self:OnAttacked(attacker)
	self.missed_at = nil
	self:Provoke("Miss")
end

function META:OnWeaponFired(_, shooter)
	if
		not network.HasAuthority() or
		shooter == self.Owner or
		not shooter.character_pose or
		self.time - self.last_hurt < HIT_BEFORE_SHOT
	then
		return
	end

	local offset = self.Owner.transform:GetPosition() - shooter.transform:GetPosition()
	local distance = offset:GetLength()
	Quat.SetForwardAxis(aim_forward, shooter.character_pose:GetAimRotation())

	if
		distance > 1e-3 and
		distance < MISS_RANGE and
		aim_forward:Dot(offset) / distance > MISS_ANGLE
	then
		self.missed_at = self.time + MISS_DELAY
		self.misser = shooter
	end
end

local function can_hit(move)
	for _, event in ipairs(move.Events) do
		if event.Type == "hit" or event.Type == "strike" then return true end
	end

	return false
end

-- a swing nearby that ends without having hurt this one was a miss
function META:WatchSwing(player, distance)
	local swing = self.swinging[player]
	local move = movesets.GetActive(player.character_pose)

	if swing and swing.move == move then return end

	self.swinging[player] = nil

	if swing and distance < MISS_REACH and self.last_hurt < swing.time then
		self:OnMissed(player)
	end

	if move and distance < MISS_REACH and can_hit(move) then
		self.swinging[player] = {move = move, time = self.time}
	end
end

function META:OnUpdate(dt)
	if not network.HasAuthority() then return end

	local owner = self.Owner
	local agent = owner.ai_controller
	local speech = owner.speech
	self.time = self.time + dt

	if owner.health:IsDead() then
		agent:StopTalking()
		return
	end

	if self.died then
		self.died = nil
		self.reviving = true
		self.next_line = self.time + REVIVE_DELAY
	end

	if self.talked and not speech:IsSpeaking() then
		if self.queue[1] then
			self.gap = (self.gap or LINE_GAP) - dt

			if self.gap <= 0 then
				self.gap = nil
				speech:Say(table.remove(self.queue, 1))
			end
		else
			self.talked = false
			self.next_line = self.time + math.randomf(GAP_MIN, GAP_MAX)
		end
	end

	if self.reviving and self:Taunt("Revive") then self.reviving = nil end

	if self.missed_at and self.time >= self.missed_at then
		if self.misser:IsValid() then self:OnMissed(self.misser) end

		self.missed_at = nil
	end

	local position = owner.transform:GetPosition()
	local look = self.time >= self.next_look

	if look then self.next_look = self.time + LOOK_INTERVAL end

	for _, controller in ipairs(PlayerController.Instances) do
		local player = controller.Owner

		if player.character_pose and player.health and not player.health:IsDead() then
			local distance = position:Distance(player.transform:GetPosition())
			self:WatchSwing(player, distance)

			if look and distance < MEET_RADIUS then
				if self.time - self.last_met > MEET_AGAIN then
					self.partner = player

					if self:Taunt("Greet") then self.last_met = self.time end
				else
					self.last_met = self.time
				end

				local weapon = player.weapon_holder and player.weapon_holder:GetWeapon("right")

				if
					weapon and
					weapon:GetName() == "weapon_physgun" and
					self.time - self.last_physgun > PHYSGUN_AGAIN and
					self:Taunt("Physgun")
				then
					self.last_physgun = self.time
					self.partner = player
				end
			end
		end
	end

	if
		self.idle_lines > 0 and
		self.time >= self.next_idle and
		self.partner:IsValid() and
		position:Distance(self.partner.transform:GetPosition()) < IDLE_RANGE and
		self:Provoke("Idle")
	then
		self.idle_lines = self.idle_lines - 1
		self.next_idle = self.time + math.randomf(IDLE_MIN, IDLE_MAX)
	end

	if
		self.partner:IsValid() and
		(
			speech:IsSpeaking() or
			self.time - self.last_attack < ATTENTION_TIME
		)
	then
		agent:TalkTo(self.partner)
	else
		agent:StopTalking()
	end
end

return META:Register()
