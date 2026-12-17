local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local damage = import("lua/damage.lua")
local physics = import("goluwa/physics.lua")
local GridNav = import("goluwa/navigation/grid_nav.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local UNIT = import("goluwa/static_world/units.lua").meters
local CharacterMovement = import("lua/components/character_movement.lua")
local PlayerController = import("lua/components/player_controller.lua")
local simulation_lod = import("lua/simulation_lod.lua")
local movesets = import("lua/movesets.lua")
local event = import("goluwa/event.lua")
local timer = import("goluwa/timer.lua")
local perception = import("lua/npc_perception.lua")
local npc_motor = import("lua/npc_motor.lua")
local definitions = import("lua/npc_definitions.lua")
import("lua/npc_motors/ground.lua")
import("lua/npc_motors/fly.lua")
import("lua/npc_motors/swim.lua")
import("lua/npc_motors/hop.lua")
local BUTTON = usercmd.BUTTON
local NO_ATTACKS = {}
local MELEE_STAND_SHARE = 0.8
local MELEE_BUTTONS = {BUTTON.ATTACK1, BUTTON.ATTACK1, BUTTON.ATTACK2, BUTTON.RELOAD}
local IDLE_MIN = 5
local IDLE_MAX = 14
local THINK_INTERVAL = 0.1
local ALARM_DECAY = 0.95 ^ 30
local SCARED_ALARM = 0.5
local PANIC_SPREAD = 0.8
local PANIC_FOLLOW = 1
local FLEE_FORCE = 10
local WANDER_FORCE = 1
local WANDER_TURN = 3
local MAX_WANDER_PITCH = 0.5
local SEEK_FORCE = 4
local SPEED_GAIN = 0.4
local MIN_WALK_TIME = 0.5
local MAX_WALK_TIME = 5
local MIN_REST_TIME = 2
local MAX_REST_TIME = 4
local CORPSE_TIME = 30
local DEATH_LIFT = 2
local DEATH_SPIN = 6
local CORPSE_FRICTION = 0.8
local CHARACTER_SCARE_DISTANCE = 8
local PERSONAL_SPACE = 4
local META = objects.CreateTemplate("ai_controller")
META:StartStorable()
META:GetSet("WalkSpeed", 80 * UNIT)
META:GetSet("RunSpeed", 210 * UNIT)
META:GetSet("TurnSpeed", 8)
META:GetSet("Radius", 16 * UNIT)
META:GetSet("Height", 72 * UNIT)
META:GetSet("StepHeight", 18 * UNIT)
META:GetSet("MaxDrop", 1.2)
META:IsSet("Running", false)
META:IsSet("Wander", true)
META:IsSet("Retaliate", false)
META:GetSet("WanderRadius", 30)
META:GetSet("WanderMinDelay", 1)
META:GetSet("WanderMaxDelay", 6)
META:GetSet("PhysicsDistance", 15)
META:GetSet("AttackRange", 12)
META:GetSet("FireInterval", 0.8)
META:GetSet("AimError", 0.035)
META:GetSet("Faction", "friend")
META:GetSet("Moveset", "")
META:GetSet("Alert", "")
META:GetSet("Kind", "")
META:GetSet("Motor", "character")
META:GetSet("Reaction", "fight")
META:EndStorable()
META:GetSet("Attacks", NO_ATTACKS)
META:GetSet("Settings", {})
local WAYPOINT_RADIUS = 0.5
local GOAL_RADIUS = 0.3
local TURN_FIRST = math.rad(100)
local TURN_RESUME = math.rad(50)
local STUCK_INTERVAL = 1
local STUCK_DISTANCE = 0.2
local STUCK_LIMIT = 3
local STUCK_PROBE = 0.6
local BLOCK_TIME = 10
local SEARCH_SLICE = 0.001
local SEARCH_STEP_BUDGET = 0.004
local PARTIAL_LIMIT = 4
-- friction takes a fixed share of the stop speed every tick, a slow walker has to be able to out accelerate it
local STOP_SPEED_SHARE = 0.5
local WANDER_MIN_DISTANCE = 4
local WANDER_TRIES = 6
local TARGET_INTERVAL = 0.25
local TARGET_CHEST = 0.6
local AIM_TOLERANCE = 0.04
local PLAYER_FACTION = "friend"
local FREE_FOR_ALL = "ffa"
local FOLLOW_START_DISTANCE = 4
local PURSUE_START_DISTANCE = 2.5
local FOLLOW_STAND_DISTANCE = 2
local FOLLOW_RUN_DISTANCE = 9
local FOLLOW_REPATH_DISTANCE = 3.5
local FOLLOW_PATH_INTERVAL = 0.5
local NO_CONTROLLERS = {}
local target_sources = {}
META.FreeForAll = FREE_FOR_ALL

function GridNav.IsObstacle(body)
	local owner = body.Owner
	return not owner.ragdoll_part and not owner.character_movement
end

function META:Initialize()
	-- an npc in a prefab is added while its entity is being built and initialized once more when the build ends
	if self.initialized then return end

	self.initialized = true
	local owner = self.Owner
	local transform = owner:EnsureComponent("transform")
	local forward = transform:GetRotation():GetForward()
	self.yaw = math.atan2(-forward.x, -forward.z)
	self.time = 0
	self.wander_time = 0
	self.blocked = {}
	self.stuck_failures = 0
	self.stuck_time = 0
	self.turning = false
	self.next_target = 0
	self.next_fire = 0
	self.attack_ready = {}
	self.idle_time = math.randomf(IDLE_MIN, IDLE_MAX)
	self.next_follow_path = 0
	self.aim_direction = Vec3()
	self.alarm = 0
	self.scared = false
	self.think_time = math.randomf(0, THINK_INTERVAL)

	if self.Motor ~= "character" then
		self.kinematic = true
		self.motor = npc_motor.Get(self.Motor)
		local definition = self:GetDefinition()
		self.herd = definition.Herd or (definition.Model ~= "" and definition.Model) or self.Kind
		self.ax, self.ay, self.az = 0, 0, 0
		self.wander_yaw = self.yaw
		self.wander_pitch = 0
		self.resting = false
		self.energy = math.random()
		self.stamina = math.randomf(MIN_WALK_TIME, MAX_WALK_TIME)
		self.rest_need = math.randomf(MIN_REST_TIME, MAX_REST_TIME)
		self.next_water = 0
		self:Place(transform:GetPosition(), self.yaw)
		return
	end

	self.herd = self.Kind
	local position = transform:GetPosition()
	self.x, self.y, self.z = position.x, position.y, position.z
	self.hx, self.hy, self.hz = -math.sin(self.yaw), 0, -math.cos(self.yaw)
	self.speed = 0
	self.flee_x, self.flee_z = 0, 0
	self.space_x, self.space_z = 0, 0
	self.senses = {
		ScareDistance = CHARACTER_SCARE_DISTANCE,
		AttractMin = self.Radius * PERSONAL_SPACE,
		AttractMax = self.Radius * PERSONAL_SPACE,
		FieldOfView = 360,
		Align = 0,
		Cohesion = 0,
		Separation = 1,
	}
	self.cmd = usercmd.New()
	self.cmd.mode = "walk"
	self.cmd.buttons = BUTTON.ACTIVE

	if network.HasAuthority() then
		owner:AddComponent(
			"character_movement",
			{
				Mode = "walk",
				Radius = self.Radius,
				Height = self.Height,
				EyeHeight = self.Height * 0.9,
				StepHeight = self.StepHeight,
				GroundSpeed = self.WalkSpeed,
			}
		)
	end
end

function META:HasAuthority()
	return self.kinematic or self.Owner.character_movement ~= nil
end

function META:GetDefinition()
	local definition = self.definition

	if not definition then
		definition = setmetatable(
			table.copy(self.Settings),
			{__index = definitions[self.Kind] or error("unknown npc kind " .. self.Kind)}
		)
		self.definition = definition
	end

	return definition
end

function META:SetHome(position)
	self.home_x, self.home_y, self.home_z = position.x, position.y, position.z
end

function META:GetHome()
	return Vec3(self.home_x, self.home_y, self.home_z)
end

function META:Place(position, yaw)
	self.yaw = yaw
	self.x, self.y, self.z = position.x, position.y, position.z
	self.hx, self.hy, self.hz = -math.sin(yaw), 0, -math.cos(yaw)
	self.speed = self:GetDefinition().MinSpeed
	self:SetHome(position)
	self.motor.Init(self, self.definition)
	npc_motor.SetPose(self, 0)
end

function META:Teleport(position, yaw)
	if self.kinematic then
		self:Place(position, yaw or self.yaw)
	else
		self.Owner.character_movement:TeleportTo(position)
		self.yaw = yaw or self.yaw
	end

	self:Stop()
end

function META:GetGoal()
	return self.goal
end

function META:GetPath()
	return self.path
end

function META:IsMoving()
	return self.goal ~= nil
end

function META:MoveTo(position, running)
	self.goal = position:Copy()
	self.path = nil
	self.search = nil
	self.partial_count = 0
	self.stuck_failures = 0

	if running ~= nil then self:SetRunning(running) end
end

function META:Stop()
	self.goal = nil
	self.path = nil
	self.search = nil
end

function META:GetLeader()
	return self.leader
end

function META:SetLeader(leader)
	self.leader = leader
	self.next_follow_path = 0
	self:Stop()

	if not leader then self:SetRunning(false) end

	local usable = self.Owner.usable

	if usable then usable:SetPrompt(leader and "stay" or "follow") end
end

function META:OnCanUse()
	return not self.Owner.health:IsDead()
end

function META:OnTakeDamage(info)
	local attacker = info.Attacker

	if
		not self.Retaliate or
		not self:HasAuthority()
		or
		not attacker or
		attacker == self.Owner or
		not attacker.health or
		not attacker.character_movement
	then
		return
	end

	self.provoker = attacker
end

function META:GetProvoker()
	local provoker = self.provoker

	if provoker and (not provoker:IsValid() or provoker.health:IsDead()) then
		self.provoker = nil
		provoker = nil
	end

	return provoker
end

function META:OnUsed(user)
	if self.Faction ~= PLAYER_FACTION or not self:HasAuthority() then return end

	self:SetLeader(self.leader ~= user and user or nil)
	return true
end

function META:FollowLeader(position, leader, start_distance)
	local leader_position = leader.transform:GetPosition()
	local dx, dz = position.x - leader_position.x, position.z - leader_position.z
	local distance = math.sqrt(dx * dx + dz * dz)
	local goal = self.goal

	if not goal then
		if distance < start_distance then return false end
	else
		local gx, gz = goal.x - leader_position.x, goal.z - leader_position.z

		if
			self.time < self.next_follow_path or
			gx * gx + gz * gz < FOLLOW_REPATH_DISTANCE * FOLLOW_REPATH_DISTANCE
		then
			return true
		end
	end

	self.next_follow_path = self.time + FOLLOW_PATH_INTERVAL
	local scale = distance > 1e-3 and FOLLOW_STAND_DISTANCE / distance or 0
	self:MoveTo(
		Vec3(leader_position.x + dx * scale, leader_position.y, leader_position.z + dz * scale),
		distance > FOLLOW_RUN_DISTANCE
	)
	return true
end

function META:Finish(event_name)
	self.goal = nil
	self.path = nil
	self.search = nil
	self.wander_time = self.time + math.randomf(self.WanderMinDelay, self.WanderMaxDelay)
	self.Owner:CallLocalEvent(event_name)
end

function META:GetNav()
	local scale = self.Owner.character_movement.Scale
	return GridNav.Get(
		self.Radius * scale,
		self.Height * scale,
		self.StepHeight * scale,
		self.MaxDrop * scale
	)
end

do
	local budget_step, budget_left = -1, 0

	function META:StepSearch()
		local step = physics.instance.StepIndex

		if step ~= budget_step then
			budget_step, budget_left = step, SEARCH_STEP_BUDGET
		end

		if budget_left <= 0 then return false end

		local started = os.clock()
		local done = self:GetNav():Step(self.search, math.min(SEARCH_SLICE, budget_left))
		budget_left = budget_left - (os.clock() - started)
		return done
	end
end

function META:BeginSearch(position)
	local blocked = self.blocked

	for key, expires in pairs(blocked) do
		if expires <= self.time then blocked[key] = nil end
	end

	self.search = self:GetNav():BeginSearch(position, self.goal, self.Owner, blocked)
end

function META:FinishSearch()
	local path = self.search.path
	self.search = nil

	if #path.points < 2 and not path.complete then
		return self:Finish("OnNPCPathFailed")
	end

	if path.exhausted and not path.complete then
		return self:Finish("OnNPCPathFailed")
	end

	self.path = path
	self.path_index = 2
	self.stuck_position = nil
	self.stuck_time = 0
end

function META:OnStuck(position)
	self.stuck_failures = self.stuck_failures + 1

	if self.stuck_failures > STUCK_LIMIT then
		return self:Finish("OnNPCPathFailed")
	end

	local ix, iz = self:GetNav():GetColumn(position.x + self.dir_x * STUCK_PROBE, position.z + self.dir_z * STUCK_PROBE)
	self.blocked[GridNav.ColumnKey(ix, iz)] = self.time + BLOCK_TIME
	self.path = nil
end

function META:Steer(position)
	local points = self.path.points
	local count = #points

	while self.path_index <= count do
		local point = points[self.path_index]
		local dx, dz = point.x - position.x, point.z - position.z
		local distance = math.sqrt(dx * dx + dz * dz)

		if distance > (self.path_index == count and GOAL_RADIUS or WAYPOINT_RADIUS) then
			return dx / distance, dz / distance
		end

		self.path_index = self.path_index + 1
	end
end

function META:Think(dt, position)
	self.time = self.time + dt
	local provoker = self:GetProvoker()
	local leader = provoker or self.leader

	if leader then
		if leader:IsValid() and not leader.health:IsDead() then
			if
				not self:FollowLeader(position, leader, provoker and PURSUE_START_DISTANCE or FOLLOW_START_DISTANCE)
			then
				return
			end
		else
			self:SetLeader(nil)
		end
	end

	if not self.goal then
		if self.Wander and not self.leader and self.time >= self.wander_time then
			self.wander_time = self.time + 1
			local point = self:GetNav():GetRandomPoint(position, self.WanderRadius, WANDER_TRIES)

			if point and point:Distance(position) >= WANDER_MIN_DISTANCE then
				self:MoveTo(point)
			end
		end

		return
	end

	if not self.path then
		if not self.search then self:BeginSearch(position) end

		if not self:StepSearch() then return end

		self:FinishSearch()
	end

	if not self.path then return end

	self.dir_x, self.dir_z = self:Steer(position)

	if not self.dir_x then
		if self.path.complete then return self:Finish("OnNPCArrived") end

		self.partial_count = self.partial_count + 1

		if self.partial_count > PARTIAL_LIMIT then
			return self:Finish("OnNPCPathFailed")
		end

		self.path = nil
		return
	end

	local stuck_position = self.stuck_position

	if not stuck_position then
		self.stuck_position = position:Copy()
		self.stuck_time = 0
	else
		self.stuck_time = self.stuck_time + dt

		if self.stuck_time >= STUCK_INTERVAL then
			local dx, dz = position.x - stuck_position.x, position.z - stuck_position.z

			if dx * dx + dz * dz < STUCK_DISTANCE * STUCK_DISTANCE then
				self:OnStuck(position)
			else
				self.stuck_failures = 0
			end

			self.stuck_position = nil
		end
	end
end

function META:Advance(position, dir_x, dir_z, distance)
	local x, z = position.x + dir_x * distance, position.z + dir_z * distance
	local nav = self:GetNav()
	local ix, iz = nav:GetColumn(x, z)
	local y = nav:GetGround(ix, iz, position.y) or position.y
	self.Owner.character_movement:MoveBodyBy(self.Owner.rigid_body, Vec3(x - position.x, y - position.y, z - position.z))
end

function META:IsSimulated()
	return not self.far
end

function META:IsArmed()
	local holder = self.Owner.weapon_holder
	return holder ~= nil and holder:GetWeapon("right") ~= nil
end

function META:GetMelee()
	local weapon = self.Owner.weapon_holder:GetWeapon("right")
	return weapon and weapon.weapon_melee
end

function META:CanFight()
	return self:IsArmed() or #self.Attacks > 0
end

function META:CastAt(target, element, amount)
	local owner = self.Owner
	local eye = owner.rigid_body:GetOriginPosition() + owner.character_movement:GetViewOffset()
	local aim = target.transform:GetPosition() + Vec3(0, target.character_movement:GetHeight() * TARGET_CHEST, 0)
	local direction = (aim - eye):GetNormalized()
	self:Cast(eye + direction * 0.6, direction, target, aim, element, amount)
end

function META:Cast(position, direction, target, aim, element, amount)
	damage.Deal(
		target,
		{
			Attacker = self.Owner,
			Inflictor = self.Owner,
			Damage = amount,
			Position = aim,
			Normal = direction * -1,
			Force = direction * 3,
		}
	)
end

function META:GetReach(position, target, flat_distance)
	local rise = target.transform:GetPosition().y + target.character_movement:GetHeight() * TARGET_CHEST - position.y - self.Owner.character_movement:GetHeight() * TARGET_CHEST
	return math.sqrt(flat_distance * flat_distance + rise * rise)
end

function META:Fight(target, position)
	local runner = self.Owner:EnsureComponent("move_runner")

	if runner:IsPlaying() then return end

	if self.alerted ~= target then
		self.alerted = target
		self.Owner:CallLocalEvent("OnNPCAlert", target)

		if self.Alert ~= "" then
			self:BeginMove(movesets.Get(self.Moveset).Moves[self.Alert], target)
			return
		end
	end

	local offset = target.transform:GetPosition() - position
	offset.y = 0
	local distance = offset:GetLength()
	local reach = self:GetReach(position, target, distance)
	local attacks = self.Attacks
	local ready = self.attack_ready

	for i = 1, #attacks do
		local attack = attacks[i]

		if
			self.time >= (
				ready[i] or
				0
			)
			and
			reach <= attack.Range and
			reach >= (
				attack.MinRange or
				0
			)
		then
			ready[i] = self.time + attack.Interval * math.randomf(0.8, 1.2)
			self:BeginMove(movesets.Get(self.Moveset).Moves[attack.Move], target)
			return
		end
	end

	if distance > attacks[1].Range then
		self.dir_x, self.dir_z = offset.x / distance, offset.z / distance
		self.chasing = true
	end
end

function META:BeginMove(move, target)
	self.Owner.move_runner:Begin(move, move.Duration, self, true, target)
end

function META:OnMoveEvent(move, event)
	local owner = self.Owner
	local target = owner.move_runner.frame.target

	if not target or not target:IsValid() or target.health:IsDead() then return end

	local offset = target.transform:GetPosition() - owner.transform:GetPosition()
	offset.y = 0
	local distance = offset:GetLength()

	if event.Type == "cast" then
		self:CastAt(target, event.Element, event.Damage)
	elseif self:GetReach(owner.transform:GetPosition(), target, distance) <= event.Range then
		local direction = distance > 1e-3 and offset / distance or Vec3(0, 0, -1)
		damage.Deal(
			target,
			{
				Attacker = owner,
				Inflictor = owner,
				Damage = event.Damage,
				Position = target.transform:GetPosition() + Vec3(0, target.character_movement:GetHeight() * TARGET_CHEST, 0),
				Normal = direction * -1,
				Force = direction * (event.Force or 3),
			}
		)
		owner:CallLocalEvent("OnNPCStrike", target)

		if event.Until then return "end" end
	end
end

function META:OnMoveInterrupted() end

function META:OnMoveCanceled() end

function META:UpdateTarget(position)
	local owner = self.Owner
	local target = self.target

	if target and (not target:IsValid() or target.health:IsDead()) then
		target = nil
	end

	if self.time >= self.next_target then
		self.next_target = self.time + TARGET_INTERVAL
		target = nil

		if self:CanFight() then
			local eye = position + owner.character_movement:GetViewOffset()
			local nearest = self.AttackRange
			local free_for_all = self.Faction == FREE_FOR_ALL
			target_sources[1] = PlayerController.Instances or NO_CONTROLLERS
			target_sources[2] = META.Instances

			for source_index = 1, 2 do
				for _, controller in ipairs(target_sources[source_index]) do
					local candidate = controller.Owner

					if
						controller ~= self and
						(
							free_for_all or
							(
								source_index == 1 and
								PLAYER_FACTION or
								controller.Faction
							) ~= self.Faction
						)
						and
						candidate.health and
						candidate.character_movement and
						not controller.far and
						not candidate.health:IsDead()
					then
						local offset = candidate.transform:GetPosition() + Vec3(0, candidate.character_movement:GetHeight() * TARGET_CHEST, 0) - eye
						local distance = offset:GetLength()

						if distance < nearest then
							local hit = damage.Sweep(eye, offset, owner)

							if not hit or (hit.entity and damage.GetVictim(hit.entity) == candidate) then
								nearest = distance
								target = candidate
							end
						end
					end
				end
			end
		end
	end

	target = target or self:GetProvoker()
	self.target = target
	return target
end

function META:NextCommand(dt)
	local owner = self.Owner
	local position = owner.rigid_body:GetOriginPosition()
	local cmd = self.cmd
	cmd.number = cmd.number + 1
	local health = owner.health

	if health and health:IsDead() then
		local runner = owner.move_runner

		if runner and runner:IsPlaying() then runner:Cancel() end

		self.target = nil
		self.alerted = nil
		cmd.forward, cmd.side = 0, 0
		cmd.buttons = 0
		cmd.pressed = 0
		return cmd
	end

	self.idle_time = self.idle_time - dt

	if self.idle_time <= 0 then
		self.idle_time = math.randomf(IDLE_MIN, IDLE_MAX)

		if not self.far and not self.target then owner:CallLocalEvent("OnNPCIdle") end
	end

	local velocity = owner.rigid_body:GetVelocity()
	self.x, self.y, self.z = position.x, position.y, position.z
	self.hx, self.hy, self.hz = -math.sin(self.yaw), 0, -math.cos(self.yaw)
	self.speed = math.sqrt(velocity.x * velocity.x + velocity.z * velocity.z)
	self.think_time = self.think_time - dt

	if self.think_time <= 0 then
		self.think_time = self.think_time + THINK_INTERVAL
		self.flee_x, _, self.flee_z, self.space_x, self.space_z = self:Sense(self.senses, THINK_INTERVAL, true)
	end

	local previous_buttons = cmd.buttons
	simulation_lod.Update(META.Instances)
	local far = self.far
	self.dir_x, self.dir_z = nil, nil
	self.chasing = false
	local target = not far and self:UpdateTarget(position)
	local pose = owner.character_pose
	local stunned = pose ~= nil and (pose:IsStunned() or pose:IsFrozen())
	local runner = owner.move_runner
	local melee, melee_reach

	if runner and runner:IsPlaying() and runner.listener == self then
		local state, ended = runner:Step(dt, true)

		if state == "blocked" then
			self:BeginMove(ended.Crash, self.target)
		elseif state == "finished" and ended.Next then
			self:BeginMove(ended.Next, self.target)
		end
	end

	if target and self:CanFight() then
		self.time = self.time + dt
		self.stuck_position = nil

		if not stunned then
			if not self:IsArmed() then
				self:Fight(target, position)
			else
				melee = self:GetMelee()

				if melee then
					local offset = target.transform:GetPosition() - position
					offset.y = 0
					local distance = offset:GetLength()
					melee_reach = self:GetReach(position, target, distance)

					if melee_reach > melee.Range * MELEE_STAND_SHARE and distance > 1e-3 then
						self.dir_x, self.dir_z = offset.x / distance, offset.z / distance
						self.chasing = true
					end
				end
			end
		end
	else
		if not target then
			self.target = nil
			self.alerted = nil
		end

		local flee_x, flee_z = self.flee_x, self.flee_z

		if
			self.scared and
			(
				self.Reaction == "flee" or
				not self:CanFight()
			)
			and
			not self:GetProvoker()
		then
			local length = math.sqrt(flee_x * flee_x + flee_z * flee_z)
			self.stuck_position = nil

			if length > 1e-3 then
				self.dir_x, self.dir_z = flee_x / length, flee_z / length
				self.chasing = true
			end
		else
			self:Think(dt, position)

			if self.dir_x then
				local dir_x, dir_z = self.dir_x + self.space_x, self.dir_z + self.space_z
				local length = math.sqrt(dir_x * dir_x + dir_z * dir_z)

				if length > 1e-3 then self.dir_x, self.dir_z = dir_x / length, dir_z / length end
			end
		end
	end

	if stunned then self.dir_x, self.dir_z = nil, nil end

	local dir_x, dir_z = self.dir_x, self.dir_z
	self.yaw = self.yaw + owner.character_movement:GetGroundYawVelocity() * dt
	local yaw = self.yaw
	cmd.mode = far and "fly" or "walk"
	cmd.buttons = far and 0 or BUTTON.ACTIVE
	cmd.forward, cmd.side = 0, 0
	local speed = (self.Running or self.chasing) and self.RunSpeed or self.WalkSpeed

	if dir_x then
		local delta = math.normalizeangle(math.atan2(-dir_x, -dir_z) - yaw)
		local step = self.TurnSpeed * dt
		yaw = yaw + math.clamp(delta, -step, step)
		self.yaw = yaw
		local remaining = math.abs(delta) - step
		self.turning = remaining > (self.turning and TURN_RESUME or TURN_FIRST)

		if not self.turning then
			if far then
				self:Advance(position, dir_x, dir_z, speed * dt)
			else
				local sin, cos = math.sin(yaw), math.cos(yaw)
				cmd.forward = -dir_x * sin - dir_z * cos
				cmd.side = dir_x * cos - dir_z * sin
			end
		end
	end

	local movement = owner.character_movement
	local view = cmd.view

	if target then
		local eye = position + movement:GetViewOffset()
		local target_movement = target.character_movement
		local aim = target.transform:GetPosition() + Vec3(
				0,
				self:CanFight() and
					target_movement:GetHeight() * TARGET_CHEST or
					target_movement:GetEyeOffset().y,
				0
			)

		if runner and runner.move and runner.move.Speed then aim = runner.frame.point end

		local dx, dy, dz = aim.x - eye.x, aim.y - eye.y, aim.z - eye.z
		local delta = math.normalizeangle(math.atan2(-dx, -dz) - yaw)
		local step = self.TurnSpeed * dt
		yaw = yaw + math.clamp(delta, -step, step)
		self.yaw = yaw
		local aim_yaw = yaw
		local pitch = math.atan2(dy, math.sqrt(dx * dx + dz * dz))

		if
			self:CanFight() and
			not stunned and
			math.abs(delta) < AIM_TOLERANCE and
			self.time >= self.next_fire and
			(
				not melee or
				melee_reach <= melee.Range
			)
		then
			self.next_fire = self.time + self.FireInterval * math.randomf(0.7, 1.3)
			cmd.buttons = bit.bor(cmd.buttons, melee and MELEE_BUTTONS[math.random(#MELEE_BUTTONS)] or BUTTON.ATTACK1)
			aim_yaw = aim_yaw + math.randomf(-self.AimError, self.AimError)
			pitch = pitch + math.randomf(-self.AimError, self.AimError)
		end

		local flat = math.cos(pitch)
		self.aim_direction:Set(-math.sin(aim_yaw) * flat, math.sin(pitch), -math.cos(aim_yaw) * flat)
		view:SetLookDirection(self.aim_direction)
	else
		local half = yaw / 2
		view.x, view.y, view.z, view.w = 0, math.sin(half), 0, math.cos(half)
	end

	cmd.aim:CopyFrom(view)
	cmd.pressed = bit.band(cmd.buttons, bit.bnot(previous_buttons))
	movement:SetGroundSpeed(speed * movement.Scale)
	movement:SetStopSpeed(self.WalkSpeed * STOP_SPEED_SHARE * movement.Scale)
	return cmd
end

local function get_faction(entity)
	local agent = entity.ai_controller

	if agent then return agent.Faction end

	if entity.player_controller then return PLAYER_FACTION end
end

function META:IsThreat(entity)
	if entity == self.leader then return false end

	local other = entity.ai_controller

	if other and other.Reaction ~= "fight" then return false end

	return self.Faction == FREE_FOR_ALL or get_faction(entity) ~= self.Faction
end

function META:Sense(senses, dt, flat)
	local x, y, z = self.x, self.y, self.z
	local hx, hy, hz = self.hx, self.hy, self.hz
	local senses_danger = self.Reaction ~= "ignore"
	local scare = senses.ScareDistance
	local scare2 = scare * scare
	local min2, max2 = senses.AttractMin * senses.AttractMin, senses.AttractMax * senses.AttractMax
	local cos_fov = math.cos(math.rad(senses.FieldOfView / 2))
	local separation = senses.Separation
	local herd = self.herd
	local alarm = self.alarm * ALARM_DECAY ^ dt
	local ax, ay, az, sx, sy, sz = 0, 0, 0, 0, 0, 0
	local alx, aly, alz, cx, cy, cz, px, py, pz = 0, 0, 0, 0, 0, 0, 0, 0, 0
	local mates, panicked = 0, 0
	local list, count = perception.Gather(x, z, math.max(scare, senses.AttractMax))

	for i = 1, count, 4 do
		local entity = list[i]

		if entity ~= self.Owner then
			local dx, dy, dz = list[i + 1] - x, flat and 0 or list[i + 2] - y, list[i + 3] - z
			local distance2 = dx * dx + dy * dy + dz * dz

			if distance2 < min2 and distance2 > 0 then
				local distance = math.sqrt(distance2)
				local w = (1 - distance2 / min2) * separation / distance
				sx, sy, sz = sx - dx * w, sy - dy * w, sz - dz * w
			end

			local other = entity.ai_controller

			if other and other.herd == herd then
				if distance2 < max2 and distance2 > 0 then
					local distance = math.sqrt(distance2)

					if (hx * dx + hy * dy + hz * dz) / distance > cos_fov then
						local speed = other.speed
						mates = mates + 1
						alx, aly, alz = alx + other.hx * speed, aly + other.hy * speed, alz + other.hz * speed
						cx, cy, cz = cx + dx, cy + dy, cz + dz

						if other.alarm > SCARED_ALARM then
							alarm = math.max(alarm, other.alarm * PANIC_SPREAD)
							panicked = panicked + 1
							px, py, pz = px + other.hx * speed, py + other.hy * speed, pz + other.hz * speed
						end
					end
				end
			elseif senses_danger and distance2 < scare2 and self:IsThreat(entity) then
				local fx, fy, fz = -dx + math.randomf(-2, 2), -dy, -dz + math.randomf(-2, 2)
				local w = (1 - distance2 / scare2) * FLEE_FORCE / (math.sqrt(fx * fx + fy * fy + fz * fz) + 0.0001)
				ax, ay, az = ax + fx * w, ay + fy * w, az + fz * w
				alarm = 1
			end
		end
	end

	if mates > 0 then
		local align = senses.Align / mates
		ax, ay, az = ax + alx * align, ay + aly * align, az + alz * align
		local center2 = (cx * cx + cy * cy + cz * cz) / (mates * mates)

		if center2 > min2 then
			local w = math.min((center2 - min2) / math.max(max2 - min2, 0.0001), 1) * senses.Cohesion / (math.sqrt(center2) * mates)
			ax, ay, az = ax + cx * w, ay + cy * w, az + cz * w
		end
	end

	if panicked > 0 then
		local w = PANIC_FOLLOW / panicked
		ax, ay, az = ax + px * w, ay + py * w, az + pz * w
	end

	if senses_danger then
		local noises, noise_count = perception.GetNoises()
		local now = perception.Time

		for i = 1, noise_count, 5 do
			if noises[i + 4] > now then
				local dx, dy, dz = x - noises[i], flat and 0 or y - noises[i + 1], z - noises[i + 2]
				local distance2 = dx * dx + dy * dy + dz * dz
				local radius2 = noises[i + 3] * noises[i + 3]

				if distance2 < radius2 then
					local w = (1 - distance2 / radius2) * FLEE_FORCE / (math.sqrt(distance2) + 0.0001)
					ax, ay, az = ax + dx * w, ay + dy * w, az + dz * w
					alarm = 1
				end
			end
		end
	end

	local scared = alarm > SCARED_ALARM

	if scared and not self.scared then self.Owner:CallLocalEvent("OnNPCScared") end

	self.scared = scared
	self.alarm = alarm
	return ax + sx, ay + sy, az + sz, sx, sz
end

function META:Perceive(definition, dt)
	local motor = self.motor
	local flat = motor.Flat
	local was_scared = self.scared
	local ax, ay, az = self:Sense(definition, dt, flat)
	local x, y, z = self.x, self.y, self.z
	local scared = self.scared

	if self.goal then
		local goal = self.goal
		local dx, dy, dz = goal.x - x, flat and 0 or goal.y - y, goal.z - z
		local distance = math.sqrt(dx * dx + dy * dy + dz * dz)

		if distance < math.max(GOAL_RADIUS, definition.Size.z) then
			self:Finish("OnNPCArrived")
		else
			ax, ay, az = ax + dx / distance * SEEK_FORCE, ay + dy / distance * SEEK_FORCE, az + dz / distance * SEEK_FORCE
		end
	elseif self.Wander then
		self.wander_yaw = self.wander_yaw + math.randomf(-WANDER_TURN, WANDER_TURN) * dt
		local wy = 0

		if not flat then
			self.wander_pitch = math.clamp(
				self.wander_pitch + math.randomf(-WANDER_TURN, WANDER_TURN) * dt,
				-MAX_WANDER_PITCH,
				MAX_WANDER_PITCH
			)
			wy = math.sin(self.wander_pitch)
		end

		ax, ay, az = ax - math.sin(self.wander_yaw) * WANDER_FORCE,
		ay + wy * WANDER_FORCE,
		az - math.cos(self.wander_yaw) * WANDER_FORCE
		local dx, dy, dz = self.home_x - x, flat and 0 or self.home_y - y, self.home_z - z
		local w = definition.OriginFactor * math.sqrt(dx * dx + dy * dy + dz * dz) / math.max(self.WanderRadius, 0.0001)
		ax, ay, az = ax + dx * w, ay + dy * w, az + dz * w
	end

	local brake = (self.speed - math.lerp(math.max(motor.CruiseFraction, self.alarm), definition.MinSpeed, definition.MaxSpeed)) * SPEED_GAIN
	ax, ay, az = ax - self.hx * brake, ay - self.hy * brake, az - self.hz * brake

	if motor.Rests then
		if scared then
			self.resting = self.Reaction == "freeze"
		elseif was_scared or self.goal then
			self.resting = false
		elseif self.resting then
			self.energy = self.energy + dt / self.rest_need

			if self.energy >= 1 then
				self.resting = false
				self.stamina = math.randomf(MIN_WALK_TIME, MAX_WALK_TIME)
			end
		else
			self.energy = self.energy - dt / self.stamina

			if self.energy <= 0 then
				self.energy = 0
				self.resting = true
				self.rest_need = math.randomf(MIN_REST_TIME, MAX_REST_TIME)
			end
		end
	end

	self.idle_time = self.idle_time - dt

	if self.idle_time <= 0 then
		self.idle_time = math.randomf(IDLE_MIN, IDLE_MAX) * (scared and 0.5 or 1)
		self.Owner:CallLocalEvent("OnNPCIdle")
	end

	self.ax, self.ay, self.az = ax, ay, az
end

do
	local function remove_entity(entity)
		entity:Remove()
	end

	function META:OnDeath(info)
		if not self.kinematic then return end

		local entity = self.Owner
		local animator = entity.animator

		if animator then animator:SetPlaying(false) end

		local body = entity.rigid_body
		body:SetMotionType("dynamic")
		body:SetCollisionMask(-1)
		body:SetCollideWorldOnly(true)
		body:SetFriction(CORPSE_FRICTION)
		body:SetFrictionCombineMode("max")
		body:SetVelocity(Vec3(self.hx * self.speed, DEATH_LIFT, self.hz * self.speed))
		body:SetAngularVelocity(
			Vec3(
				math.randomf(-DEATH_SPIN, DEATH_SPIN),
				math.randomf(-DEATH_SPIN, DEATH_SPIN),
				math.randomf(-DEATH_SPIN, DEATH_SPIN)
			)
		)

		if info.Force then body:ApplyImpulse(info.Force, info.Position) end

		timer.Delay(CORPSE_TIME, remove_entity, nil, entity, entity)
	end
end

function META.UpdateKinematic(dt)
	if dt <= 0 then return end

	perception.Advance(dt)

	for _, agent in ipairs(META.Instances) do
		if agent.kinematic and not agent.Owner.health:IsDead() then
			agent.think_time = agent.think_time - dt

			if agent.think_time <= 0 then
				agent.think_time = agent.think_time + THINK_INTERVAL
				agent:Perceive(agent.definition, THINK_INTERVAL)
			end

			agent.motor.Step(agent, agent.definition, dt)
		end
	end
end

event.AddListener("Update", "ai_controller_kinematic", META.UpdateKinematic)
CharacterMovement.RegisterController("ai_controller")
return META:Register()
