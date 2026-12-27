-- plays the choreographed scenes of a Source game on an npc: what it says, the gestures and sequences over it, its face,
-- where it looks, turns and walks to. Whoever uses the npc starts the next one and can go on walking around it. The
-- time of a scene is run by every machine on its own, only its start is sent
local objects = import("goluwa/objects/objects.lua")
local system = import("goluwa/system.lua")
local network = import("goluwa/network/network.lua")
local new_event = import("goluwa/network/replicated_event.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local gaze = import("lua/gaze.lua")
local vital_pose = import("lua/vital_pose.lua")
local scene_image = import("lua/source_loader/scene_image.lua")
local NO_SCENES = {}
local FACE_FADE = 0.3
-- it goes back to its place first when it is this far from it
local HOME_RADIUS = 0.35
local HOME_YAW = math.rad(8)
local APPROACH_TIMEOUT = 8
local WALK_INTERVAL = 1.5
-- how long a scene goes on after its last event
local TAIL = 0.3
local LOOK_DISTANCE = 4
-- where the head and spine tracks turn which bones, and how much of it
local TURNS = {
	head_rightleft = {{"neck", 0.4}, {"head", 0.6}},
	head_updown = {{"neck", 0.4}, {"head", 0.6}},
	head_tilt = {{"neck", 0.4}, {"head", 0.6}},
	chest_rightleft = {{"chest", 1}},
	body_rightleft = {{"waist", 1}},
}
local META = objects.CreateTemplate("choreography")
-- {Scene = path under scenes/ without the extension, Name, Actor, From and To = the part of it that is played, in seconds,
-- Idle = the sequence under it, Seat = {Model, Offset, Yaw} is there while it plays and has it start from its place. With
-- Roll it is pushed that far from RollFrom to RollTo, Held = a model in its right hand while it plays,
-- Marks = {name of a mark = Vec3 from its place, x to its right and z behind it}}
META:GetSet("Scenes", NO_SCENES)
META:GetSet("Idle", "")
-- models with sequences the scenes need, on the same skeleton
META:GetSet("Donors", NO_SCENES)
META.Broadcast = new_event("choreography", function(entity, index, user)
	if not entity:IsValid() or network.HasAuthority() then return end

	if index == 0 then
		entity.choreography:End()
	else
		entity.choreography:Begin(index, user)
	end
end)

function META:Initialize()
	self.gestures = {}
	self.gesture_pool = {}
	self.flexes, self.next_flexes = {}, {}
	self.turns = {}
	self.face_amount = 0
	self.deck = {}
	self.next_walk = 0
	self:AddGlobalEvent("Update")
end

function META:IsPlaying()
	return self.scene ~= nil
end

function META:GetScene()
	return self.scene
end

function META:GetTime()
	return self.time
end

do
	local function is_null(name)
		return name == "" or name:lower():starts_with("null")
	end

	local function find_actor(scene, name)
		for _, actor in ipairs(scene.Actors) do
			if actor.Name == name then return actor end
		end
	end

	-- the events of the part of the scene that is played. Valve puts events that do nothing at the start of a channel
	local function get_events(definition)
		local path = "scenes/" .. definition.Scene .. ".vcd"
		local scene = scene_image.Load(path)

		if not scene then return nil, path .. " is not in any mounted game" end

		local actor = assert(find_actor(scene, definition.Actor), path .. " has no actor " .. definition.Actor)
		local from, to = definition.From or 0, definition.To or math.huge
		local events, last = {}, from

		for _, event in ipairs(actor.Events) do
			if
				event.Start < to and
				(
					event.End > from or
					event.Start >= from
				)
				and
				(
					event.Type == "flex" or
					not is_null(event.Parameter)
				)
			then
				events[#events + 1] = event
				last = math.max(last, event.End)
			end
		end

		return events, math.min(to, last + TAIL)
	end

	local function get_voice(event)
		return "vo/" .. event.Parameter:lower():gsub("%.", "/", 1) .. ".wav"
	end

	function META:Begin(index, user)
		self:End()
		local definition = self.Scenes[index]
		local events, stop = get_events(definition)

		if not events then return wlog("%s", stop) end

		self.scene = definition
		self.events = events
		self.stop = stop
		self.time = definition.From or 0
		self.user = user
		self.started = {}

		for _, event in ipairs(events) do
			if event.Type == "speak" then self.Owner.speech:Prepare(get_voice(event)) end
		end

		local owner = self.Owner
		-- what the scene has a camera for is where whoever started it was, or straight ahead in a seat
		self.camera = not definition.Seat and
			user:IsValid() and
			gaze.GetEyePosition(user):Copy() or
			nil

		if definition.Held then self:Hold(definition.Held) end

		local seat = definition.Seat

		if seat then
			local rotation = Quat():Identity():RotateYaw(self.home_yaw or self:GetYaw())
			self.seat_position = owner.transform:GetPosition() + rotation:VecMul(seat.Offset or Vec3(0, 0, 0))
			self.seat_roll = seat.Roll and rotation:VecMul(seat.Roll)
			self.seat = Entity.New{
				Name = "seat",
				transform = {
					Position = self.seat_position,
					Rotation = rotation * Quat():Identity():RotateYaw(seat.Yaw or 0),
				},
				visual = {ModelPath = seat.Model},
			}
		end
	end

	local HAND = "ValveBiped.Anim_Attachment_RH"

	function META:Hold(path)
		self.held = Entity.New{
			Name = "held",
			Parent = self.Owner,
			transform = {Attachment = HAND},
			visual = {ModelPath = path},
		}
	end

	-- a seat on wheels is pushed back by who gets up from it
	function META:UpdateSeat()
		if not self.seat_roll or not self.seat or not self.seat:IsValid() then return end

		local seat = self.scene.Seat
		local t = math.clamp((self.time - seat.RollFrom) / (seat.RollTo - seat.RollFrom), 0, 1)
		self.seat.transform:SetPosition(self.seat_position + self.seat_roll * (1 - (1 - t) ^ 2))
	end

	-- an event that does something once, when its time comes
	function META:StartEvent(event)
		if event.Type == "speak" then
			self.Owner.speech:Begin(get_voice(event))
		elseif event.Type == "move" then
			local mark = self.scene.Marks and self.scene.Marks[event.Parameter:lower()]
			local agent = self.Owner.ai_controller

			if mark and agent:HasAuthority() then
				agent:StopTalking()
				agent:MoveTo(self:GetHomePoint(mark), event.Parameter2:lower():find("run", 1, true) ~= nil)
			end
		end
	end
end

function META:End()
	if self.seat and self.seat:IsValid() then self.seat:Remove() end

	self.seat = nil

	if self.held and self.held:IsValid() then self.held:Remove() end

	self.held = nil

	if not self.scene then return end

	self.scene = nil
	self.look = nil
	table.clear(self.gestures)
	table.clear(self.turns)
	self.Owner.speech:End()

	if self.Owner.animator then self.Owner.animator:SetGestures(nil) end

	local agent = self.Owner.ai_controller

	if agent:HasAuthority() then
		self.Owner.character_pose:SetState("sequence", nil)
		agent:StopTalking()
	end
end

function META:Play(index, user)
	self:Begin(index, user)

	if self.Owner.network then META.Broadcast(self.Owner, index, user) end
end

function META:Stop()
	self.pending = nil
	self:End()

	if self.Owner.network then META.Broadcast(self.Owner, 0, NULL) end
end

function META:GetYaw()
	local forward = self.Owner.transform:GetRotation():GetForward()
	return math.atan2(-forward.x, -forward.z)
end

function META:GetHomePoint(offset)
	return self.home + Quat():Identity():RotateYaw(self.home_yaw):VecMul(offset)
end

function META:GetHomeDistance()
	local position = self.Owner.transform:GetPosition()
	return math.sqrt((position.x - self.home.x) ^ 2 + (position.z - self.home.z) ^ 2)
end

-- every scene once in a random order, and then again in another
function META:Draw()
	local deck = self.deck

	if not deck[1] then
		for i = 1, #self.Scenes do
			table.insert(deck, math.random(#deck + 1), i)
		end

		-- not the same one twice in a row
		if deck[2] and deck[#deck] == self.last_index then
			deck[1], deck[#deck] = deck[#deck], deck[1]
		end
	end

	self.last_index = table.remove(deck)
	return self.last_index
end

-- plays a scene once the npc is where it has to be for it
function META:Request(index, user)
	if not self.home then
		self.home = self.Owner.transform:GetPosition():Copy()
		self.home_yaw = self:GetYaw()
	end

	self:Stop()
	self.Owner.ai_controller:Stop()
	self.pending = {index = index, user = user, time = 0}
end

function META:OnUsed(user)
	if not self.Scenes[1] or not self.Owner.ai_controller:HasAuthority() then
		return
	end

	self:Request(self:Draw(), user)
	return true
end

-- walks to its place and turns the way it faces there. True once it is there
function META:GoHome()
	local agent = self.Owner.ai_controller

	if self:GetHomeDistance() > HOME_RADIUS then
		local now = system.GetElapsedTime()

		-- the way there can be blocked
		if not agent:IsMoving() and now >= self.next_walk then
			self.next_walk = now + WALK_INTERVAL
			agent:MoveTo(self.home, false)
		end

		return false
	end

	if agent:IsMoving() then agent:Stop() end

	agent:TurnTo(self.home_yaw)
	return math.abs(math.normalizeangle(self:GetYaw() - self.home_yaw)) < HOME_YAW
end

function META:UpdatePending(dt)
	local pending = self.pending
	pending.time = pending.time + dt
	local user = pending.user
	local agent = self.Owner.ai_controller

	if self.Scenes[pending.index].Seat then
		if not self:GoHome() then
			if pending.time < APPROACH_TIMEOUT then return end

			agent:Stop()
			agent:Teleport(self.home, self.home_yaw)
		end
	elseif user:IsValid() then
		local offset = user.transform:GetPosition() - self.Owner.transform:GetPosition()
		agent:TurnTo(math.atan2(-offset.x, -offset.z))
	end

	self.pending = nil
	self:Play(pending.index, user)
end

function META:GetSkeleton()
	local animator = self.Owner.animator
	local rig = animator and animator:GetRig()

	if not rig then return end

	local skeleton = rig.skeleton

	if self.skeleton ~= skeleton then
		self.skeleton = skeleton
		-- the model is bound to its own clips by now, those of the donors come after them
		local mdl_decoder = import("lua/model_decoders/mdl.lua")

		for _, path in ipairs(self.Donors) do
			mdl_decoder.AddAnimations(skeleton, path)
		end
	end

	return skeleton
end

-- the sequence the whole body is in, by the last sequence event that is on, or else the idle one
function META:UpdateSequence(skeleton, sequence)
	local pose = self.Owner.character_pose
	local agent = self.Owner.ai_controller
	local name = sequence and sequence.Parameter or self.scene.Idle or self.Idle
	local clip = skeleton:GetClip(name)

	if agent:HasAuthority() then
		-- it is held where the scene is, see below
		pose:SetState("sequence", clip and not agent:IsMoving() and clip.Name .. "|0" or nil)
	end

	if not clip then return end

	local cycle = clip.Duration > 0 and
		(
			self.time - (
				sequence and
				sequence.Start or
				0
			)
		) / clip.Duration or
		0

	for _, instance in ipairs(pose.anims) do
		if instance.def.Name == "sequence" and instance.arg == clip.Name .. "|0" then
			instance.live_offset = clip.Loop ~= false and cycle % 1 or math.clamp(cycle, 0, 0.9999)
		end
	end
end

function META:AddGesture(skeleton, event)
	local clip = skeleton:GetLayerClip(event.Parameter)

	if not clip then return end

	local index = #self.gestures + 1
	local gesture = self.gesture_pool[index] or {}
	self.gesture_pool[index] = gesture
	gesture.Clip = clip
	gesture.Cycle = scene_image.GetGestureCycle(event, self.time)
	gesture.Weight = scene_image.GetIntensity(event, self.time)
	self.gestures[index] = gesture
end

function META:AddFlexes(event)
	local time = self.time
	local weight = scene_image.GetIntensity(event, time)

	for _, track in ipairs(event.Tracks) do
		if track.Active then
			local value, left = scene_image.GetTrackValue(event, track, time)

			if TURNS[track.Name] then
				self.turns[track.Name] = math.lerp(weight, self.turns[track.Name] or 0, value)
			elseif left then
				local flexes = self.next_flexes
				local right_name, left_name = "right_" .. track.Name, "left_" .. track.Name
				flexes[right_name] = math.lerp(weight, flexes[right_name] or 0, value)
				flexes[left_name] = math.lerp(weight, flexes[left_name] or 0, left)
			else
				self.next_flexes[track.Name] = math.lerp(weight, self.next_flexes[track.Name] or 0, value)
			end
		end
	end
end

-- who or what the npc looks at and turns to
function META:UpdateAttention(look, face)
	local target = look and look.Parameter:lower()
	self.look = target and
		(
			target:find("camera", 1, true) and
			"camera" or
			target == "!self" and
			"self" or
			"user"
		)
	local agent = self.Owner.ai_controller

	if not agent:HasAuthority() then return end

	if face and not self.scene.Seat and self.user:IsValid() and not agent:IsMoving() then
		agent:TalkTo(self.user)
	else
		agent:StopTalking()
	end
end

-- the entity it looks at, or a point
function META:GetLook()
	if not self.scene or not self.look then return end

	if self.look == "user" then return self.user:IsValid() and self.user or nil end

	if self.look == "camera" and self.camera then return nil, self.camera end

	local forward = self.Owner.transform:GetRotation():GetForward()
	local eye = gaze.GetEyePosition(self.Owner)

	if self.look == "self" then return nil, eye + forward * 0.6 - Vec3(0, 0.5, 0) end

	return nil, eye + forward * LOOK_DISTANCE
end

-- the shape of the whole face by flex controller, with the mouth of what it says. nil when no scene has a hold of it.
-- It is another table each time
function META:GetFlexes()
	if self.face_amount > 0 then return self.flexes end
end

function META:ApplyBones(bones)
	local turns = self.turns
	local amount = self.face_amount

	if amount <= 0 then return end

	for name, value in pairs(turns) do
		local angle = math.rad(value) * amount

		if math.abs(angle) > 1e-3 then
			for _, part in ipairs(TURNS[name]) do
				local share = angle * part[2]

				-- Source pitches down and rolls to the right
				if name == "head_updown" then
					vital_pose.Turn(bones, part[1], -share, 0, 0)
				elseif name == "head_tilt" then
					vital_pose.Turn(bones, part[1], 0, 0, -share)
				else
					vital_pose.Turn(bones, part[1], 0, share, 0)
				end
			end
		end
	end
end

function META:UpdateScene(dt)
	local skeleton = self:GetSkeleton()

	if not skeleton then return end

	self.time = self.time + dt
	local time = self.time
	local agent = self.Owner.ai_controller

	-- it gets to where the scene sent it
	if time >= self.stop and not (agent:HasAuthority() and agent:IsMoving()) then
		return self:End()
	end

	local sequence, look, face
	table.clear(self.gestures)
	table.clear(self.turns)
	table.clear(self.next_flexes)

	for _, event in ipairs(self.events) do
		if time >= event.Start then
			if not self.started[event] then
				self.started[event] = true
				-- what was already going on where an excerpt begins is not said from its start
				local begin = self.scene.From

				if not begin or event.Start >= begin then self:StartEvent(event) end
			end

			if time < event.End then
				local kind = event.Type

				if kind == "gesture" then
					self:AddGesture(skeleton, event)
				elseif kind == "flex" then
					self:AddFlexes(event)
				elseif kind == "sequence" then
					if not sequence or event.Start > sequence.Start then sequence = event end
				elseif kind == "look" then
					if not look or event.Start > look.Start then look = event end
				elseif kind == "face" then
					face = event
				end
			end
		end
	end

	self:UpdateSeat()
	self:UpdateSequence(skeleton, sequence)
	self:UpdateAttention(look, face)
	self.Owner.animator:SetGestures(self.gestures)
	local flexes = self.next_flexes
	local mouth = self.Owner.speech:GetMouth()

	if mouth then
		for name, value in pairs(mouth) do
			flexes[name] = math.min((flexes[name] or 0) + value, 1)
		end
	end

	self.next_flexes, self.flexes = self.flexes, flexes
end

function META:OnUpdate(dt)
	local health = self.Owner.health

	if (self.scene or self.pending) and health and health:IsDead() then
		self.pending = nil
		return self:End()
	end

	if self.pending then self:UpdatePending(dt) end

	local step = dt / FACE_FADE
	self.face_amount = math.clamp(self.face_amount + (self.scene and step or -step), 0, 1)

	if self.scene then
		self:UpdateScene(dt)
	else
		if self.face_amount > 0 then
			-- the face lets go of the scene
			local flexes = self.next_flexes
			table.clear(flexes)
			local keep = math.max(1 - step, 0)

			for name, value in pairs(self.flexes) do
				flexes[name] = value * keep
			end

			self.next_flexes, self.flexes = self.flexes, flexes
		end

		local agent = self.Owner.ai_controller

		if self.home and not self.pending and agent:HasAuthority() then
			self:GoHome()
		end
	end
end

function META:OnRemove()
	self:End()
end

return META:Register()
