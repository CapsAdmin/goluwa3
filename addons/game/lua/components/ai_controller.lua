local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local damage = import("lua/damage.lua")
local physics = import("goluwa/physics.lua")
local GridNav = import("goluwa/navigation/grid_nav.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local UNIT = import("goluwa/static_world/units.lua").meters
local CharacterMovement = import("lua/components/character_movement.lua")
local simulation_lod = import("lua/simulation_lod.lua")
local movesets = import("lua/movesets.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local timer = import("goluwa/timer.lua")
local perception = import("lua/npc_perception.lua")
local spatial = import("goluwa/entities/spatial.lua")
local npc_motor = import("lua/npc_motor.lua")
local definitions = import("lua/npc_definitions.lua")
local drives = import("lua/npc_drives.lua")
local activities = import("lua/npc_activities.lua")
local memory = import("lua/npc_memory.lua")
local dialog = import("lua/dialog.lua")
local gaze = import("lua/gaze.lua")
import("lua/dialog_scripts.lua")
import("lua/npc_ambient.lua")
import("lua/npc_motors/ground.lua")
import("lua/npc_motors/fly.lua")
import("lua/npc_motors/swim.lua")
import("lua/npc_motors/hop.lua")
import("lua/npc_motors/wings.lua")
import("lua/npc_motors/fins.lua")
import("lua/npc_motors/hover.lua")
import("lua/npc_motors/boat.lua")
local BUTTON = usercmd.BUTTON
local NO_ATTACKS = {}
local NO_DEFINITION = {}
local NO_DRIVES = {}
local AMBIENT = {"ambient"}
local MELEE_STAND_SHARE = 0.8
-- seconds a button is held for a move that goes on for as long as it is
local CHANNEL_TIME = {0.8, 2}
local MELEE_BUTTONS = {BUTTON.ATTACK1, BUTTON.ATTACK1, BUTTON.ATTACK3, BUTTON.RELOAD}
local IDLE_MIN = 5
local IDLE_MAX = 14
local THINK_INTERVAL = 0.1
local FEAR_DECAY = 0.95 ^ 30
local ANGER_DECAY = 0.85
local LOYALTY_DECAY = 0.98
local SCARED = 0.5
local CALM = 0.1
local ACT_FEELING = 0.35
local KEEP_FEELING = 0.25
local MOOD_MARGIN = 0.1
local SPREAD = 0.8
local PANIC_FOLLOW = 1
local SIGHT_FEAR = 2
local STRENGTH_COURAGE = 0.7
local SIGHT_ANGER = 0.75
local HURT_ANGER = 0.6
local HURT_RAGE = 2
local HURT_FEAR = 0.5
local FEAR_DRAIN = 0.2
local HURT_PANIC = 3
local NOISE_FEAR = 1
local NOISE_ANGER = 0.5
-- how fast an npc grows angry at something its kind hates that it sees, by how close it is
local HATE_RAGE = 2
-- what a noise does to an npc whose kind does not say: "fear", "anger" at whoever made it, or "ignore"
local NOISE_REACTIONS = {hurt = "fear", death = "fear", gunshot = "fear", splash = "ignore"}
local DEATH_FEAR = 0.5
local ALLY_HURT_ANGER = 0.6
local LOYALTY_START = 0.5
local LOYALTY_GROWTH = 0.02
local LOYALTY_HURT = 0.1
local LOYALTY_HURT_RAGE = 2
local LOYALTY_SHARED_FIGHT = 0.1
local BETRAYAL_MARGIN = 0.1
local UNARMED_THREAT = 0.3
local SIGHT_RAGE = 3
local HUNGER_START_MIN = 0.4
local FOOD_APPETITE = 0.5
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
META:GetSet("WanderRadius", 30)
META:GetSet("WanderMinDelay", 1)
META:GetSet("WanderMaxDelay", 6)
META:GetSet("PhysicsDistance", 15)
META:GetSet("AttackRange", 12)
META:GetSet("FireInterval", 0.8)
META:GetSet("AimError", 0.035)
META:GetSet("Faction", "friend")
META:IsSet("FriendlyFire", false)
META:GetSet("Moveset", "")
META:GetSet("Alert", "")
META:GetSet("Kind", "")
META:GetSet("Motor", "character")
META:GetSet("FearCap", 1)
META:GetSet("AngerCap", 1)
META:GetSet("LoyaltyCap", 1)
META:GetSet("FearResponse", "flee")
META:GetSet("HungerCap", 0)
META:GetSet("Strength", 0)
META:EndStorable()
META:GetSet("Fear", 0)
META:GetSet("Anger", 0)
META:GetSet("Loyalty", 0)
META:GetSet("Mood", "calm")
META:GetSet("Grudge", NULL)
META:GetSet("Following", NULL)
META:GetSet("Hunger", 0)
META:GetSet("Craving", NULL)
META.Network = {
	Faction = {"string", 0.5, "reliable"},
	Fear = {"number", 0.5, "sequenced"},
	Anger = {"number", 0.5, "sequenced"},
	Loyalty = {"number", 0.5, "sequenced"},
	Mood = {"string", 0.1, "reliable"},
	Grudge = {"entity", 0.1, "reliable"},
	Following = {"entity", 0.1, "reliable"},
	Hunger = {"number", 0.5, "sequenced"},
	Craving = {"entity", 0.1, "reliable"},
	PackedDrives = {"string", 0.5, "sequenced"},
}
META:GetSet("Attacks", NO_ATTACKS)
META.active_drives = NO_DRIVES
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
local PARTIAL_LIMIT = 4
-- friction takes a fixed share of the stop speed every tick, a slow walker has to be able to out accelerate it
local STOP_SPEED_SHARE = 0.5
local WANDER_MIN_DISTANCE = 4
local WANDER_TRIES = 6
local TARGET_INTERVAL = 0.25
local TARGET_CHEST = 0.6
local AIM_TOLERANCE = 0.04
local PLAYER_FACTION = "friend"
local TALK_TIMEOUT = 600
local FREE_FOR_ALL = "ffa"
local WILD = "wild"
local HOSTILE_FACTIONS = {friend = {enemy = true}, enemy = {friend = true}}
local FOLLOW_START_DISTANCE = 4
local PURSUE_START_DISTANCE = 2.5
local FOLLOW_STAND_DISTANCE = 2
local FOLLOW_RUN_DISTANCE = 9
local FOLLOW_REPATH_DISTANCE = 3.5
local FOLLOW_PATH_INTERVAL = 0.5
local SEEK_REACH = 1
local SEEK_MOVED = 0.5
local GOAL_OPTIONS = {radius = 0}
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
	self.scared = false
	self.heard = perception.GetLastNoise()
	self.think_time = math.randomf(0, THINK_INTERVAL)
	self.radius = 0
	self.next_water = 0
	self.seeking = false
	memory.Setup(self)

	if self.Motor ~= "character" then
		self.kinematic = true
		self.motor = npc_motor.Get(self.Motor)
		local definition = self:GetDefinition()
		drives.Setup(self, definition)
		npc_motor.InitSteering(self)

		if not definition.Behave and definition.Activities ~= false then
			self.mind = {}
			activities.Attach(self.mind, definition.Activities or AMBIENT)
		end

		self.herd = definition.Herd or (definition.Model ~= "" and definition.Model) or self.Kind
		self.ax, self.ay, self.az = 0, 0, 0
		self.wander_yaw = self.yaw
		self.wander_pitch = 0
		self.resting = false
		self.energy = math.random()
		self.stamina = math.randomf(MIN_WALK_TIME, MAX_WALK_TIME)
		self.rest_need = math.randomf(MIN_REST_TIME, MAX_REST_TIME)
		self.next_attack = 0
		self.Hunger = self.HungerCap * math.randomf(HUNGER_START_MIN, 1)
		self:Place(transform:GetPosition(), self.yaw)
		return
	end

	self.herd = self.Kind
	local definition = definitions[self.Kind] or NO_DEFINITION
	drives.Setup(self, definition)

	if definition.Activities ~= false then
		self.mind = {}
		activities.Attach(self.mind, definition.Activities or AMBIENT)
	end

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

	if network.HasAuthority() and not owner.character_movement then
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

function META:GetPackedDrives()
	return drives.Pack(self)
end

function META:SetPackedDrives(str)
	drives.Unpack(self, str)
end

-- goes to a spot, the way its motor or its paths go: returns the acceleration it wants and whether it is there
function META:Seek(x, y, z, options)
	if self.kinematic then
		return self.motor.Seek(self, self.definition, x, y, z, options)
	end

	local reach = options and options.radius or SEEK_REACH
	local dx, dz = x - self.x, z - self.z

	if dx * dx + dz * dz < reach * reach then
		if self.seeking then self:Stop() end

		return 0, 0, 0, true
	end

	if self.give_up then return 0, 0, 0, false end

	local goal = self.goal

	if
		not self.seeking or
		not goal or
		(
			goal.x - x
		) ^ 2 + (
			goal.z - z
		) ^ 2 > SEEK_MOVED * SEEK_MOVED
	then
		self:MoveTo(Vec3(x, y, z), options and options.run)
		self.seeking = true
	end

	return 0, 0, 0, false
end

-- stays where it is
function META:Hold()
	if self.kinematic then return self.motor.Hold(self, self.definition) end

	if self.seeking then self:Stop() end

	return 0, 0, 0
end

-- what it does with its time when nothing else is going on: a kinematic npc wanders about its home, a character walks
-- to somewhere it can reach now and then
function META:Roam(definition, dt, ax, ay, az)
	if self.kinematic then
		local flat = self.motor.Flat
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
		local dx, dy, dz = self.home_x - self.x, flat and 0 or self.home_y - self.y, self.home_z - self.z
		local w = definition.OriginFactor * math.sqrt(dx * dx + dy * dy + dz * dz) / math.max(self.WanderRadius, 0.0001)
		ax, ay, az = ax + dx * w, ay + dy * w, az + dz * w
		return ax, ay, az
	end

	if not self.goal and self.time >= self.wander_time then
		self.wander_time = self.time + 1
		local position = Vec3(self.x, self.y, self.z)
		local point = self:GetNav():GetRandomPoint(position, self.WanderRadius, WANDER_TRIES)

		if point and point:Distance(position) >= WANDER_MIN_DISTANCE then
			self:MoveTo(point)
		end
	end

	return 0, 0, 0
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

	if not self.motor.Physical then npc_motor.SetPose(self, 0) end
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
	self.seeking = false
	self.goal = position:Copy()
	self.path = nil
	self.search = nil
	self.partial_count = 0
	self.stuck_failures = 0

	if running ~= nil then self:SetRunning(running) end
end

-- turns on the spot, until it has somewhere to go or somebody to look at
function META:TurnTo(yaw)
	self.wanted_yaw = yaw
end

function META:Stop()
	self.seeking = false
	self.goal = nil
	self.path = nil
	self.search = nil
end

function META:GetLeader()
	return self.leader
end

function META:SetLeader(leader)
	self.leader = leader
	self:SetFollowing(leader or NULL)

	if leader then
		self:SetLoyalty(math.max(self.Loyalty, self.LoyaltyCap * LOYALTY_START))
	end

	self.next_follow_path = 0
	self:Stop()

	if not leader then self:SetRunning(false) end
end

function META:SetFollowing(entity)
	self.Following = entity
	local usable = self.Owner.usable

	if usable and not self:GetDialog() then
		usable:SetPrompt(entity:IsValid() and "stay" or "follow")
	end
end

function META:OnCanUse()
	return self.Faction == PLAYER_FACTION and not self.Owner.health:IsDead()
end

local function get_threat(entity)
	local agent = entity.ai_controller

	if not agent then
		return (entity.player_controller or entity.character_movement) and 1 or 0
	end

	local definition = agent.Kind ~= "" and agent:GetDefinition()

	if definition and definition.Threat then return definition.Threat end

	if agent.kinematic then return definition.Attack and agent:GetStrength() or 0 end

	return agent:CanFight() and 1 or UNARMED_THREAT
end

function META:GetStrength()
	local health = self.Owner.health
	local fraction = health and health:GetFraction() or 1

	if self.kinematic then return self.Strength * fraction end

	if not self:CanFight() then return 0 end

	return fraction
end

function META:FindFood(definition)
	local eats = definition.Eats

	if not eats then return end

	local owner = self.Owner
	local x, y, z = self.x, self.y, self.z
	local list, count = perception.Gather(x, z, definition.FoodRange)
	local range2 = definition.FoodRange * definition.FoodRange
	local nearest, food = range2

	for i = 1, count, 4 do
		local entity = list[i]

		if entity ~= owner then
			local dx, dy, dz = list[i + 1] - x, list[i + 2] - y, list[i + 3] - z
			local distance2 = dx * dx + dy * dy + dz * dz

			if distance2 < nearest and eats(self, entity) then
				nearest = distance2
				food = entity
			end
		end
	end

	return food
end

-- something frightens it as much as amount, and it runs from source while afraid
function META:Startle(source, amount)
	self:SetFear(math.min(self.Fear + amount, self.FearCap))

	if source then self.dread = source end
end

function META:GetValidCraving()
	local craving = self.Craving

	if craving:IsValid() and craving.health and not craving.health:IsDead() then
		return craving
	end
end

function META:GetValidGrudge()
	local grudge = self.Grudge

	if grudge:IsValid() and grudge.health and not grudge.health:IsDead() then
		return grudge
	end
end

function META:OnTakeDamage(info)
	if not self:HasAuthority() then return end

	local owner = self.Owner
	local fraction = info.Damage / math.max(owner.health.MaxHealth, 1)
	local attacker = info.Attacker
	local known = attacker and attacker ~= owner and attacker:IsValid() and attacker.health
	local strength = self:GetStrength()
	local threat = known and math.max(get_threat(attacker), UNARMED_THREAT) or 1
	local odds = strength / math.max(strength + threat, 0.0001)
	self:SetFear(math.min(self.Fear + (HURT_FEAR + fraction * HURT_PANIC) * (1 - odds), self.FearCap))

	if not known then return end

	self.dread = attacker
	local rage = (HURT_ANGER + fraction * HURT_RAGE) * (1 - self.Fear)

	if attacker == self.leader then
		rage = rage * (1 - self.Loyalty)
		self:SetLoyalty(math.max(self.Loyalty - LOYALTY_HURT - fraction * LOYALTY_HURT_RAGE, 0))
	end

	if self.AngerCap > 0 then
		self:SetAnger(math.min(self.Anger + rage, self.AngerCap))
		self:SetGrudge(attacker)
	end
end

function META:GetDialog()
	local definition = definitions[self.Kind]
	return definition and definition.Dialog
end

function META:GetFaceBone()
	local definition = definitions[self.Kind]
	return definition and definition.FaceBone
end

function META:ToggleLeader(user)
	self:SetLeader(self.leader ~= user and user or nil)
end

function META:IsTalking()
	return self.talking ~= nil and
		self.talking:IsValid() and
		system.GetElapsedTime() - self.talking_time < TALK_TIMEOUT
end

-- stands still, faces the entity and looks it in the eyes until StopTalking
function META:TalkTo(entity)
	self.talking = entity
	self.talking_time = system.GetElapsedTime()
end

function META:StopTalking()
	self.talking = nil
end

function META:OnUsed(user)
	if self.Faction ~= PLAYER_FACTION or not self:HasAuthority() then return end

	-- it has something else to do when it is used
	if self.Owner.choreography then return end

	local script = self:GetDialog()

	if not script then
		self:ToggleLeader(user)
		return true
	end

	self:Stop()
	self:TalkTo(user)
	dialog.Begin(self.Owner, user, script)
	return true
end

event.AddListener("DialogEnded", "ai_controller", function(npc)
	local agent = npc:IsValid() and npc.ai_controller

	if agent then agent:StopTalking() end
end)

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
	if self.seeking and event_name == "OnNPCPathFailed" then self.give_up = true end

	self.seeking = false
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

function META:StepSearch()
	return self:GetNav():StepWithinBudget(self.search)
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
	local pursued = self.Mood == "angry" and self:GetValidGrudge()
	local leader = pursued or self.leader

	if leader then
		if leader:IsValid() and not leader.health:IsDead() then
			if
				not self:FollowLeader(position, leader, pursued and PURSUE_START_DISTANCE or FOLLOW_START_DISTANCE)
			then
				return
			end
		else
			self:SetLeader(nil)
		end
	end

	if not self.goal or self.seeking then
		if self.Wander and not self.leader then
			if not self.mind then
				self:Roam(NO_DEFINITION, dt, 0, 0, 0)
			elseif self.think_now then
				self.think_now = false
				activities.Think(self.mind, self, definitions[self.Kind] or NO_DEFINITION, THINK_INTERVAL, 0, 0, 0)
			end
		end

		if not self.goal then return end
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

-- what an npc is up to with a melee weapon beyond walking up and swinging, see lua/jrpg/duelist.lua
function META:PlanMelee(target, melee, reach) end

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

do
	local candidates, offsets, distances = {}, {}, {}

	-- the nearest first, so the first one that can be seen is it and nobody further away costs a sweep
	local function get_nearest_visible(eye, owner, count)
		while count > 0 do
			local nearest = 1

			for i = 2, count do
				if distances[i] < distances[nearest] then nearest = i end
			end

			local candidate = candidates[nearest]

			if damage.CanReach(eye, offsets[nearest], owner, candidate) then
				return candidate
			end

			candidates[nearest], candidates[count] = candidates[count], nil
			offsets[nearest], distances[nearest] = offsets[count], distances[count]
			count = count - 1
		end
	end

	function META:GetNearestVisibleHostile(eye)
		local owner = self.Owner
		-- a chest is straight above its feet, so everything within reach of the eye stands within this column
		local healths, found = spatial.Gather("health", eye.x, eye.z, self.AttackRange)
		local count = 0

		for i = 1, found, 4 do
			local candidate = healths[i].Owner
			local controller = candidate.player_controller or candidate.ai_controller

			if
				controller and
				candidate ~= owner and
				candidate.character_movement and
				not controller.far and
				not candidate.health:IsDead()
				and
				self:IsHostileTo(candidate)
			then
				local offset = candidate.transform:GetPosition() + Vec3(0, candidate.character_movement:GetHeight() * TARGET_CHEST, 0) - eye
				local distance = offset:GetLength()

				if distance < self.AttackRange then
					count = count + 1
					candidates[count], offsets[count], distances[count] = candidate, offset, distance
				end
			end
		end

		local seen = get_nearest_visible(eye, owner, count)
		table.clear(candidates)
		return seen
	end
end

function META:LookForHostiles(position)
	if self.time < self.next_target then return end

	self.next_target = self.time + TARGET_INTERVAL

	if self.AngerCap <= 0 or not self:CanFight() then return end

	local eye = position + self.Owner.character_movement:GetViewOffset()
	local seen = self:GetNearestVisibleHostile(eye)

	if not seen then return end

	self:SetAnger(math.min(self.Anger + SIGHT_ANGER * (1 - self.Fear), self.AngerCap))

	if not self:GetValidGrudge() then self:SetGrudge(seen) end
end

function META:UpdateMood()
	local mood = self.Mood
	local fear, anger = self.Fear, self.Anger
	local grudge = self:GetValidGrudge()
	local leader = self.leader
	local loyalty = leader and self.Loyalty or 0

	if leader and grudge == leader then
		if anger > loyalty + BETRAYAL_MARGIN then
			self:SetLeader(nil)
			loyalty = 0
		else
			grudge = nil
		end
	end

	local next_mood, best = "calm", ACT_FEELING

	if grudge and anger >= best then next_mood, best = "angry", anger end

	if fear > loyalty and fear > best then next_mood, best = "afraid", fear end

	local hunger = self.Hunger

	if hunger > best and self:GetValidCraving() then
		next_mood, best = "hungry", hunger
	end

	if next_mood ~= mood then
		local current = mood == "angry" and
			grudge and
			anger or
			mood == "afraid" and
			fear or
			mood == "hungry" and
			self:GetValidCraving() and
			hunger or
			0

		if current >= KEEP_FEELING and best < current + MOOD_MARGIN then
			next_mood = mood
		end

		if next_mood ~= mood then self:SetMood(next_mood) end
	end

	return next_mood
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
	perception.Advance(self, dt)

	if self.think_time <= 0 then
		self.think_time = self.think_time + THINK_INTERVAL
		self.flee_x, _, self.flee_z, self.space_x, self.space_z = self:Sense(self.senses, THINK_INTERVAL, true)
		drives.Update(self, THINK_INTERVAL)
		self.posture = nil
		self.think_now = true
	end

	local previous_buttons = cmd.buttons
	simulation_lod.Update(META.Instances)
	local far = self.far
	self.dir_x, self.dir_z = nil, nil
	self.chasing = false

	if not far then self:LookForHostiles(position) end

	local mood = self:UpdateMood()
	local target = not far and mood == "angry" and self:GetValidGrudge() or nil
	self.target = target
	local pose = owner.character_pose
	local stunned = pose ~= nil and (pose:IsStunned() or pose:IsFrozen())
	local back_x, back_z
	local runner = owner.move_runner
	local melee, melee_reach, intent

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
					intent = self:PlanMelee(target, melee, melee_reach)

					if intent and intent.Move then
						-- it goes on looking at the target, so the way there is not a way to turn to
						if distance > 1e-3 then
							local x, z = offset.x / distance, offset.z / distance

							if intent.Move == "back" then
								back_x, back_z = -x, -z
							elseif intent.Move == "left" then
								back_x, back_z = z, -x
							elseif intent.Move == "right" then
								back_x, back_z = -z, x
							end
						end
					elseif melee_reach > melee.Range * MELEE_STAND_SHARE and distance > 1e-3 then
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

		if mood == "afraid" then
			local length = math.sqrt(flee_x * flee_x + flee_z * flee_z)
			self.stuck_position = nil

			if length > 1e-3 and self.FearResponse == "flee" then
				self.dir_x, self.dir_z = flee_x / length, flee_z / length
				self.chasing = true
			end
		else
			if not self:IsTalking() then self:Think(dt, position) end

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

	if dir_x or target or self:IsTalking() then
		self.wanted_yaw = nil
	elseif self.wanted_yaw then
		local step = self.TurnSpeed * dt
		yaw = yaw + math.clamp(math.normalizeangle(self.wanted_yaw - yaw), -step, step)
		self.yaw = yaw
	end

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
	local focus = target or self:IsTalking() and self.talking

	-- too dazed to follow anybody
	if pose and pose:IsWeakened() then focus = nil end

	self.focus = focus

	if focus then
		local fighting = target ~= nil and self:CanFight()
		local eye = position + movement:GetViewOffset()
		local aim = fighting and
			focus.transform:GetPosition() + Vec3(0, focus.character_movement:GetHeight() * TARGET_CHEST, 0)
			or
			gaze.GetEyePosition(focus)

		if back_x then
			local sin, cos = math.sin(yaw), math.cos(yaw)
			cmd.forward = -back_x * sin - back_z * cos
			cmd.side = back_x * cos - back_z * sin
		end

		if intent and intent.Guard then
			cmd.buttons = bit.bor(cmd.buttons, intent.Guard)
		end

		-- with somewhere to go it is a roll
		if back_x and intent.Roll then
			cmd.buttons = bit.bor(cmd.buttons, BUTTON.CROUCH)
		elseif back_x and intent.Step then
			cmd.buttons = bit.bor(cmd.buttons, BUTTON.JUMP)
		end

		if runner and runner.move and runner.move.Speed then aim = runner.frame.point end

		local dx, dy, dz = aim.x - eye.x, aim.y - eye.y, aim.z - eye.z
		local delta = math.normalizeangle(math.atan2(-dx, -dz) - yaw)
		local step = self.TurnSpeed * dt
		yaw = yaw + math.clamp(delta, -step, step)
		self.yaw = yaw
		local aim_yaw = yaw
		local pitch = math.atan2(dy, math.sqrt(dx * dx + dz * dz))

		if
			fighting and
			not stunned and
			not (
				intent and
				intent.Wait
			)
			and
			math.abs(delta) < AIM_TOLERANCE and
			self.time >= self.next_fire and
			(
				not melee or
				melee_reach <= melee.Range
			)
		then
			self.next_fire = self.time + self.FireInterval * math.randomf(0.7, 1.3)
			self.fire_button = intent and
				intent.Button or
				melee and
				MELEE_BUTTONS[math.random(#MELEE_BUTTONS)] or
				BUTTON.ATTACK1
			self.hold_until = self.time + math.randomf(CHANNEL_TIME[1], CHANNEL_TIME[2])
			cmd.buttons = bit.bor(cmd.buttons, self.fire_button)
			aim_yaw = aim_yaw + math.randomf(-self.AimError, self.AimError)
			pitch = pitch + math.randomf(-self.AimError, self.AimError)
		elseif fighting and not stunned and self.fire_button and self.time < self.hold_until then
			local runner = self.Owner.move_runner

			if runner and runner.move and runner.move.Channel then
				cmd.buttons = bit.bor(cmd.buttons, self.fire_button)
			end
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

function META:IsKin(other)
	return other.herd == self.herd and other.Faction == self.Faction
end

-- neutral, wild and free for all are not sides: nobody is an ally for sharing one of those
function META:IsSameSide(entity)
	local faction = self.Faction
	return HOSTILE_FACTIONS[faction] ~= nil and get_faction(entity) == faction
end

function META:IsAlly(entity)
	local other = entity.ai_controller

	if other and self:IsKin(other) then return true end

	return self:IsSameSide(entity)
end

function META:IsHostileTo(entity)
	if entity == self.leader then return false end

	local faction = self.Faction

	if faction == FREE_FOR_ALL then return true end

	local other = entity.ai_controller

	if other and self:IsKin(other) then return false end

	if faction == WILD then return true end

	local other_faction = get_faction(entity)

	if other_faction == FREE_FOR_ALL then return true end

	local hostile = HOSTILE_FACTIONS[faction]
	return hostile ~= nil and hostile[other_faction] == true
end

function META:Sense(senses, dt, flat)
	local owner = self.Owner
	local x, y, z = self.x, self.y, self.z
	local hx, hy, hz = self.hx, self.hy, self.hz
	local scare = senses.ScareDistance
	local scare2 = scare * scare
	local min2, max2 = senses.AttractMin * senses.AttractMin, senses.AttractMax * senses.AttractMax
	local cos_fov = math.cos(math.rad(senses.FieldOfView / 2))
	local separation = senses.Separation
	local courage = 1 - STRENGTH_COURAGE * self:GetStrength()
	local fear = self.Fear * FEAR_DECAY ^ dt
	local anger = self.Anger
	local grudge = self:GetValidGrudge()
	local loyalty = self.Loyalty
	local leader = self.leader

	if grudge then
		local position = grudge.transform:GetPosition()
		local dx, dz = position.x - x, position.z - z

		if dx * dx + dz * dz > self.AttackRange * self.AttackRange then
			anger = anger * ANGER_DECAY ^ dt
		else
			anger = anger * FEAR_DRAIN ^ (fear * dt)
		end
	else
		anger = anger * ANGER_DECAY ^ dt
	end

	local ax, ay, az, sx, sy, sz = 0, 0, 0, 0, 0, 0
	local ex, ey, ez = 0, 0, 0
	local strength = self:GetStrength()
	local rage = self.kinematic and
		self.definition.Attack and
		self.AngerCap > 0 and
		strength * SIGHT_RAGE * dt or
		0
	local alx, aly, alz, cx, cy, cz, px, py, pz = 0, 0, 0, 0, 0, 0, 0, 0, 0
	local mates, panicked = 0, 0
	local hates = senses.Hates
	local hate_range = senses.HateRange or senses.AttractMax
	local hate2 = hate_range * hate_range
	local list, count = perception.Gather(x, z, math.max(scare, senses.AttractMax, hates and hate_range or 0))

	for i = 1, count, 4 do
		local entity = list[i]

		if entity ~= owner then
			local dx, dy, dz = list[i + 1] - x, flat and 0 or list[i + 2] - y, list[i + 3] - z
			local distance2 = dx * dx + dy * dy + dz * dz

			if distance2 < min2 and distance2 > 0 then
				local distance = math.sqrt(distance2)
				local w = (1 - distance2 / min2) * separation / distance
				sx, sy, sz = sx - dx * w, sy - dy * w, sz - dz * w
			end

			if hates and distance2 < hate2 and hates(self, entity) then
				anger = anger + HATE_RAGE * dt * (1 - distance2 / hate2) * (1 - fear)

				if not grudge then grudge = entity end
			end

			local other = entity.ai_controller

			if other and self:IsKin(other) then
				if distance2 < max2 and distance2 > 0 then
					local distance = math.sqrt(distance2)

					if (hx * dx + hy * dy + hz * dz) / distance > cos_fov then
						local speed = other.speed
						mates = mates + 1
						alx, aly, alz = alx + other.hx * speed, aly + other.hy * speed, alz + other.hz * speed
						cx, cy, cz = cx + dx, cy + dy, cz + dz

						if other.Fear > SCARED then
							fear = math.max(fear, other.Fear * SPREAD)
							panicked = panicked + 1
							px, py, pz = px + other.hx * speed, py + other.hy * speed, pz + other.hz * speed
						end

						local fury = other.Anger * SPREAD
						local target = fury > anger and other:GetValidGrudge()

						if target and target ~= owner and not self:IsAlly(target) then
							anger = fury
							grudge = target
						end
					end
				end
			elseif distance2 < scare2 and self:IsHostileTo(entity) then
				local threat = get_threat(entity)

				if threat > 0 then
					local closeness = 1 - distance2 / scare2
					local fx, fy, fz = -dx + math.randomf(-2, 2), -dy, -dz + math.randomf(-2, 2)
					local w = closeness * FLEE_FORCE / (math.sqrt(fx * fx + fy * fy + fz * fz) + 0.0001)
					ex, ey, ez = ex + fx * w, ey + fy * w, ez + fz * w
					fear = math.max(fear, closeness * threat * courage * SIGHT_FEAR)

					if rage > 0 then
						anger = anger + rage * closeness * (1 - fear)

						if not grudge then grudge = entity end
					end
				end
			end
		end
	end

	if mates > 0 then
		local align = senses.Align / mates
		ax, ay, az = ax + alx * align, ay + aly * align, az + alz * align
		local center2 = (cx * cx + cy * cy + cz * cz) / (mates * mates)

		if center2 > min2 then
			local w = math.min((center2 - min2) / math.max(max2 - min2, 0.0001), 1) * senses.Cohesion / (
					math.sqrt(center2) * mates
				)
			ax, ay, az = ax + cx * w, ay + cy * w, az + cz * w
		end
	end

	local dread = self.dread

	if dread then
		if not dread:IsValid() or fear < CALM then
			self.dread = nil
		elseif fear > SCARED then
			local position = dread.transform:GetPosition()
			local dx, dy, dz = x - position.x, flat and 0 or y - position.y, z - position.z
			local w = FLEE_FORCE / (math.sqrt(dx * dx + dy * dy + dz * dz) + 0.0001)
			ex, ey, ez = ex + dx * w, ey + dy * w, ez + dz * w
		end
	end

	if panicked > 0 and self.FearCap > 0 then
		local w = PANIC_FOLLOW / panicked
		ax, ay, az = ax + px * w, ay + py * w, az + pz * w
	end

	local noises, noise_count = perception.GetNoises()
	local reactions = senses.Noises or NOISE_REACTIONS
	local stride = perception.NoiseStride
	local now = perception.Time
	local heard = self.heard

	for i = 1, noise_count, stride do
		local victim = noises[i + 5]
		local attacker = noises[i + 6]
		local friendly = attacker and
			attacker ~= owner and
			attacker:IsValid() and
			(
				attacker == leader or
				self:IsAlly(attacker)
			)

		if
			noises[i + 4] > now and
			victim ~= owner and
			attacker ~= owner and
			not (
				not victim and
				friendly
			)
		then
			local dx, dy, dz = x - noises[i], flat and 0 or y - noises[i + 1], z - noises[i + 2]
			local distance2 = dx * dx + dy * dy + dz * dz
			local radius2 = noises[i + 3] * noises[i + 3]

			if distance2 < radius2 then
				local closeness = 1 - distance2 / radius2
				local kind = noises[i + 7]
				local reaction = not friendly and reactions[kind] or "ignore"
				local serial = noises[i + 8]

				if reaction == "fear" then
					local w = closeness * FLEE_FORCE / (math.sqrt(distance2) + 0.0001)
					ex, ey, ez = ex + dx * w, ey + dy * w, ez + dz * w
				end

				if serial > self.heard then
					heard = math.max(heard, serial)

					if reaction == "fear" then
						fear = fear + closeness * courage * (
								kind == "death" and
								NOISE_FEAR + DEATH_FEAR or
								NOISE_FEAR
							)
					elseif
						reaction == "anger" and
						attacker and
						attacker:IsValid() and
						attacker.health and
						self.AngerCap > 0
					then
						anger = anger + closeness * NOISE_ANGER * (1 - fear)

						if not grudge then grudge = attacker end
					end

					if
						victim and
						attacker and
						attacker ~= victim and
						attacker:IsValid() and
						attacker.health
					then
						if victim == leader then
							anger = anger + ALLY_HURT_ANGER * (1 + loyalty)
							grudge = attacker
						elseif victim:IsValid() and self:IsAlly(victim) and not self:IsAlly(attacker) then
							anger = anger + ALLY_HURT_ANGER * closeness
							grudge = attacker
						end

						if attacker == leader and victim == grudge then
							loyalty = loyalty + LOYALTY_SHARED_FIGHT
						end
					end
				end
			end
		end
	end

	self.heard = heard

	if leader then
		local position = leader.transform:GetPosition()
		local dx, dz = position.x - x, position.z - z

		if dx * dx + dz * dz < FOLLOW_RUN_DISTANCE * FOLLOW_RUN_DISTANCE then
			loyalty = loyalty + LOYALTY_GROWTH * dt
		end
	else
		loyalty = loyalty * LOYALTY_DECAY ^ dt
	end

	local hunger_cap = self.HungerCap

	if hunger_cap > 0 then
		local craving = self:FindFood(senses)
		local hunger = self.Hunger + (senses.HungerGrowth or 0) * dt

		if craving then hunger = hunger + FOOD_APPETITE * dt end

		self:SetHunger(math.min(hunger, hunger_cap))
		self:SetCraving(craving or NULL)
	end

	fear = math.min(fear, self.FearCap)
	anger = math.min(anger, self.AngerCap)

	if anger < 0.02 then grudge = nil end

	self:SetFear(fear)
	self:SetAnger(anger)
	self:SetLoyalty(math.min(loyalty, self.LoyaltyCap))
	self:SetGrudge(grudge or NULL)
	local scared = fear > SCARED

	if scared and not self.scared then owner:CallLocalEvent("OnNPCScared") end

	self.scared = scared

	-- what cannot be frightened does not run from anything
	if self.FearCap <= 0 then ex, ey, ez = 0, 0, 0 end

	self.flee_ax, self.flee_ay, self.flee_az = ex, ey, ez
	return ax + sx + ex, ay + sy + ey, az + sz + ez, sx, sz
end

-- an animal or a physical npc with a leader keeps near it, FollowDistance away (at FollowHeight above its feet)
function META:IsFollowingLeader()
	local leader = self.leader
	return leader and
		leader:IsValid() and
		not (
			leader.health and
			leader.health:IsDead()
		)
		or
		false
end

function META:Perceive(definition, dt)
	local motor = self.motor
	local flat = motor.Flat

	if self.mind then
		if self.held then
			self.held = false
			self.resting = false
		end

		self.posture = nil
	end

	local was_scared = self.Mood == "afraid"
	local ax, ay, az = self:Sense(definition, dt, flat)
	local x, y, z = self.x, self.y, self.z
	local mood = self:UpdateMood()
	local scared = mood == "afraid"
	local chase = mood == "hungry" and
		self:GetValidCraving() or
		mood == "angry" and
		(
			definition.Attack or
			definition.Pursues
		)
		and
		self:GetValidGrudge()
	-- how far off what it makes for is, so a motor that feels for obstacles does not shy from what it is next to
	self.feel_reach = nil

	if chase then
		local attack = mood == "angry" and definition.Attack

		if attack then
			ax, ay, az = ax - self.flee_ax, ay - self.flee_ay, az - self.flee_az
		end

		local position = chase.transform:GetPosition()
		local dx, dy, dz = position.x - x, flat and 0 or position.y - y, position.z - z
		local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
		local reach = (attack and attack.Range or definition.EatRange) + (self.reach or 0)
		self.feel_reach = distance

		if distance < reach then
			if attack then
				self:Strike(chase, attack)
			elseif mood == "hungry" then
				self:Eat(chase, definition)
			end
		elseif distance > 0 then
			ax, ay, az = ax + dx / distance * SEEK_FORCE,
			ay + dy / distance * SEEK_FORCE,
			az + dz / distance * SEEK_FORCE
		end
	elseif self:IsFollowingLeader() then
		local position = self.leader.transform:GetPosition()
		local follow = definition.FollowDistance or FOLLOW_STAND_DISTANCE
		local dx, dy, dz = position.x - x,
		flat and 0 or position.y + (definition.FollowHeight or 0) - y,
		position.z - z
		local distance = math.sqrt(dx * dx + dy * dy + dz * dz)

		if distance > follow then
			local w = SEEK_FORCE * math.min((distance - follow) / follow, 1) / distance
			ax, ay, az = ax + dx * w, ay + dy * w, az + dz * w
		end
	elseif self.goal then
		local goal = self.goal
		GOAL_OPTIONS.radius = math.max(GOAL_RADIUS, definition.Size.z)
		local sx, sy, sz, arrived = self:Seek(goal.x, goal.y, goal.z, GOAL_OPTIONS)

		if arrived then
			self:Finish("OnNPCArrived")
		elseif self.give_up then
			self.give_up = false
			self:Finish("OnNPCPathFailed")
		else
			ax, ay, az = ax + sx, ay + sy, az + sz
		end
	elseif self.Wander then
		if self.mind and mood == "calm" then
			ax, ay, az = activities.Think(self.mind, self, definition, dt, ax, ay, az)
		else
			ax, ay, az = self:Roam(definition, dt, ax, ay, az)
		end
	end

	local brake = (
			self.speed - math.lerp(math.max(motor.CruiseFraction, self.Fear), definition.MinSpeed, definition.MaxSpeed)
		) * SPEED_GAIN
	ax, ay, az = ax - self.hx * brake, ay - self.hy * brake, az - self.hz * brake

	if motor.Rests and not self.held then
		if scared then
			self.resting = self.FearResponse == "freeze"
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

	drives.Update(self, dt)

	-- a kind with behaviour of its own steers from the shared senses and feelings
	if definition.Behave then
		ax, ay, az = definition.Behave(self, definition, dt, ax, ay, az)
	end

	self.ax, self.ay, self.az = ax, ay, az
end

function META:Eat(food, definition)
	if self.Owner:CallLocalEvent("OnNPCEat", food) == false then return end

	self:SetHunger(math.max(self.Hunger - (definition.Satiety or 1), 0))
	self:SetCraving(NULL)
end

function META:Strike(target, attack)
	local now = perception.Time

	if now < self.next_attack then return end

	self.next_attack = now + attack.Interval
	local owner = self.Owner

	if attack.Ranged then
		owner:CallLocalEvent("OnNPCAttack", target)
		return
	end

	local position = target.transform:GetPosition()
	local direction = position - owner.transform:GetPosition()
	direction:Normalize()
	damage.Deal(
		target,
		{
			Damage = math.randomf(attack.MinDamage, attack.MaxDamage),
			Type = attack.Type or "club",
			Attacker = owner,
			Inflictor = owner,
			Position = position,
			Force = direction * (attack.Force or 0),
		}
	)
	owner:CallLocalEvent("OnNPCAttack", target)
end

do
	local function remove_entity(entity)
		entity:Remove()
	end

	function META:OnDeath(info)
		if not self.kinematic then return end

		if self.motor.Physical then
			if self.motor.Release then self.motor.Release(self) end

			return
		end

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

	perception.Advance("frame", dt)

	for _, agent in ipairs(META.Instances) do
		if agent.kinematic and not agent.motor.Physical and not agent.Owner.health:IsDead() then
			agent.think_time = agent.think_time - dt

			if agent.think_time <= 0 then
				agent.think_time = agent.think_time + THINK_INTERVAL
				agent:Perceive(agent.definition, THINK_INTERVAL)
			end

			agent.motor.Step(agent, agent.definition, dt)
		end
	end
end

function META.UpdateBodies(dt)
	if not network.HasAuthority() then return end

	for _, agent in ipairs(META.Instances) do
		local motor = agent.motor

		if
			agent.kinematic and
			motor.Physical and
			not agent.Owner.health:IsDead()
			and
			motor.Sync(agent, agent.definition)
		then
			perception.Advance(agent, dt)
			agent.think_time = agent.think_time - dt

			if agent.think_time <= 0 then
				agent.think_time = agent.think_time + THINK_INTERVAL
				agent:Perceive(agent.definition, THINK_INTERVAL)
			end

			motor.Step(agent, agent.definition, dt)
		end
	end
end

event.AddListener("Update", "ai_controller_kinematic", META.UpdateKinematic)
event.AddListener("PhysicsUpdate", "ai_controller_bodies", META.UpdateBodies)
CharacterMovement.RegisterController("ai_controller")
return META:Register()
