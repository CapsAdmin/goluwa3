-- plays the choreographed scenes of a Source game on a face alone: the curves of the face, the lines with their lips, where the eyes look and how
-- the head turns. components/choreography.lua does it for a whole npc. Goes with flex and eyes, whose layer "scene" it is while
-- it plays:
--	entity.scene_face:Play(cutscenes.alyx[1])
local objects = import("goluwa/objects/objects.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local lip_sync = import("lua/lip_sync.lua")
local sounds = import("lua/sounds.lua")
local vfs = import("goluwa/filesystem/vfs.lua")
local scene_acting = import("lua/scene_acting.lua")
local source_flexes = import("lua/body/source_flexes.lua")
local META = objects.CreateTemplate("scene_face")
-- who the actor means with the player, a point in the world or nil
META:GetSet("Viewer", nil)
META:GetSet("Paused", false)
local FADE = 0.3
-- those who the actor looks at and that are not here are this far to a side, in degrees
local ASIDE_MIN, ASIDE_MAX = 10, 22
local LOOK_AT_SELF = -16
-- the bones that turn the head and how much of it each does
local HEAD = {{"valvebiped.bip01_neck1", 0.4}, {"valvebiped.bip01_head1", 0.6}}

function META:Initialize()
	self.voices = {}
	self.flexes, self.turns, self.values = {}, {}, {}
	self.amount = 0
	self:AddGlobalEvent("Update")
end

function META:IsPlaying()
	return self.scene ~= nil
end

function META:GetScene()
	return self.scene
end

-- how much the scene has of the face and the head, 0 to 1
function META:GetAmount()
	return self.amount
end

-- in seconds from where the part of the scene begins
function META:GetTime()
	return self.scene and self.time - self.from or 0
end

function META:GetDuration()
	return self.scene and self.stop - self.from or 0
end

-- what is said now
function META:GetText()
	for i = #self.voices, 1, -1 do
		local voice = self.voices[i]

		if self.scene and voice.is_said and voice.sentence.Text ~= "" then
			return voice.sentence.Text
		end
	end
end

-- whether any of what is said was found
function META:HasVoice()
	return self.voices[1] ~= nil
end

-- returns whether there is such a scene, and why not
function META:Play(definition)
	self:StopVoices()
	local events, stop = scene_acting.GetEvents(definition)

	if not events then
		self:Stop()
		return false, stop
	end

	self.scene, self.events = definition, events
	self.from, self.stop = definition.From or 0, stop
	self.time = self.from
	self.voices = {}
	self.has_look = false

	for _, event in ipairs(events) do
		if event.Type == "look" then self.has_look = true end

		for _, track in ipairs(event.Tracks) do
			if track.Active and track.Name:starts_with("eyes_") then self.has_look = true end
		end

		if event.Type == "speak" then
			local path = scene_acting.GetVoice(event)

			-- effects are among them too
			if vfs.IsFile("sound/" .. path) then
				self.voices[#self.voices + 1] = {
					start = event.Start,
					path = path,
					sentence = lip_sync.Load("sound/" .. path),
					source = AUDIO and CLIENT and sounds.CreateSource(path) or nil,
					mouth = {},
				}
			end
		end
	end

	table.sort(self.voices, function(a, b)
		return a.start < b.start
	end)

	local eyes = self.Owner.eyes

	if eyes and self.blinks == nil then
		self.blinks, self.looks = eyes:GetAutoBlink(), eyes:GetAutoLook()
		eyes:SetAutoBlink(true)
		eyes:SetAutoLook(false)
	end

	return true
end

function META:StopVoices()
	for _, voice in ipairs(self.voices) do
		if voice.source then voice.source:Stop() end

		voice.is_on = false
	end
end

function META:Stop()
	self:StopVoices()
	self.scene = nil
	local eyes = self.Owner.eyes

	if eyes and self.blinks ~= nil then
		eyes:SetAutoBlink(self.blinks)
		eyes:SetAutoLook(self.looks)
		eyes:SetLookTarget(nil)
		eyes:SetLookYaw(0)
		eyes:SetLookPitch(0)
	end

	self.blinks = nil
end

function META:SetPaused(paused)
	self.Paused = paused

	if paused then self:StopVoices() end
end

-- goes on from there, in seconds as GetTime
function META:Seek(time)
	if not self.scene then return end

	self:StopVoices()
	self.time = math.clamp(self.from + time, self.from, self.stop)
end

function META:UpdateVoices()
	for _, voice in ipairs(self.voices) do
		local time = self.time - voice.start
		-- what was already going on where the part begins is not said from its middle
		local is_on = time >= 0 and time < voice.sentence.Duration and voice.start >= self.from

		if voice.source then
			if is_on and not voice.is_on and not self.Paused then
				voice.source:SetGain(sounds.GetSpeechVolume())
				voice.source:SetPosition(self:GetMouthPosition())
				voice.source:Play(time / voice.sentence.Duration, "fraction")
			elseif voice.is_on and not is_on then
				voice.source:Stop()
			elseif is_on and voice.source:IsPlaying() then
				voice.source:SetPosition(self:GetMouthPosition())
				-- the lips are with what is heard
				time = voice.source:Tell()
			end
		end

		voice.is_said = is_on
		voice.is_on = is_on and not self.Paused

		if is_on then
			lip_sync.Sample(voice.sentence, time, voice.mouth)
			scene_acting.AddMouth(self.flexes, voice.mouth)
		end
	end
end

function META:GetMouthPosition()
	local rig = self.Owner.animator:GetRig()
	local position = Vec3(0, 0, 0)

	if rig and rig.bone_indices[HEAD[2][1]] then
		position = Vec3(rig:GetBonePosition(HEAD[2][1]))
	end

	return self.Owner.transform:GetWorldMatrix():TransformVector(position)
end

-- the same one is always at the same side
local function get_aside(name)
	local sum = 0

	for i = 1, #name do
		sum = sum + name:byte(i) * i
	end

	return (ASIDE_MIN + sum % 7 / 6 * (ASIDE_MAX - ASIDE_MIN)) * (sum % 2 == 0 and 1 or -1)
end

function META:UpdateEyes(look)
	local eyes = self.Owner.eyes

	if not eyes then return end

	local target = look and look.Parameter:lower()
	local at_viewer = not self.has_look or
		(
			target and
			(
				target:find("!player", 1, true) or
				target:find("camera", 1, true)
			)
		)
	-- source turns down and to the left
	local yaw, pitch = self.flexes.eyes_rightleft or 0, -(self.flexes.eyes_updown or 0)

	if target == "!self" then
		pitch = pitch + LOOK_AT_SELF
	elseif target and not at_viewer then
		yaw = yaw + get_aside(target)
	end

	eyes:SetLookTarget(at_viewer and self.Viewer or nil)
	eyes:SetLookYaw(yaw)
	eyes:SetLookPitch(pitch)
end

do
	local function set_axis(q, axis, angle)
		local s = math.sin(angle / 2)
		q.x, q.y, q.z, q.w = axis.x * s, axis.y * s, axis.z * s, math.cos(angle / 2)
		return q
	end

	-- m turned around a point
	local function turn(m, q, pivot)
		local x = q:VecMul(Vec3(m.m00, m.m01, m.m02))
		local y = q:VecMul(Vec3(m.m10, m.m11, m.m12))
		local z = q:VecMul(Vec3(m.m20, m.m21, m.m22))
		local p = q:VecMul(Vec3(m.m30, m.m31, m.m32) - pivot) + pivot
		m.m00, m.m01, m.m02 = x.x, x.y, x.z
		m.m10, m.m11, m.m12 = y.x, y.y, y.z
		m.m20, m.m21, m.m22 = z.x, z.y, z.z
		m.m30, m.m31, m.m32 = p.x, p.y, p.z
	end

	-- the head turns around where its bones are when no scene turns them
	function META:UpdateHead(rig)
		local eye = rig.skeleton.Eyes and rig.skeleton.Eyes[1]

		if not eye or not rig.bone_indices[HEAD[1][1]] then return end

		if rig ~= self.turned_rig then
			self.turned_rig = nil

			if self.amount == 0 then return end

			self.turned_rig = rig
			self.rest = {}

			for i, part in ipairs(HEAD) do
				self.rest[i] = rig:GetBone(part[1])
			end
		end

		if self.amount == 0 then
			for _, part in ipairs(HEAD) do
				rig:ClearBone(part[1])
			end

			self.turned_rig = nil
			return
		end

		local turns = self.turns
		local forward, up = Vec3(unpack(eye.forward)), Vec3(unpack(eye.up))
		local right = forward:GetCross(up)
		local bones = {}

		for i in ipairs(HEAD) do
			bones[i] = self.rest[i]:Copy()
		end

		-- from the head down, so that each turns around where it is
		for i = #HEAD, 1, -1 do
			local share = math.rad(HEAD[i][2]) * self.amount
			local pivot = Vec3(bones[i].m30, bones[i].m31, bones[i].m32)
			-- source pitches down, turns to the left and rolls to the right
			local q = set_axis(Quat(), up, (turns.head_rightleft or 0) * share) * set_axis(Quat(), right, -(turns.head_updown or 0) * share) * set_axis(Quat(), forward, (turns.head_tilt or 0) * share)

			for k = i, #HEAD do
				turn(bones[k], q, pivot)
			end
		end

		for i, part in ipairs(HEAD) do
			rig:SetBone(part[1], bones[i], "model")
		end
	end
end

function META:OnUpdate(dt)
	local flex, animator = self.Owner.flex, self.Owner.animator
	local rig = animator and animator:GetRig()

	if not flex or not rig then return end

	if self.scene then
		if not self.Paused then self.time = self.time + dt end

		if self.time >= self.stop then self:Stop() end
	end

	if not self.scene and self.amount == 0 then return end

	self.amount = math.clamp(self.amount + (self.scene and dt or -dt) / FADE, 0, 1)
	local layer = flex:GetLayer("scene", {Order = 5, Replace = true, Strength = 0})

	-- when it is over, what was there last goes away
	if self.scene then
		table.clear(self.flexes)
		table.clear(self.turns)
		local look

		for _, event in ipairs(self.events) do
			if self.time >= event.Start and self.time < event.End then
				if event.Type == "flex" then
					scene_acting.AddFlexes(event, self.time, self.flexes, self.turns)
				elseif event.Type == "look" and (not look or event.Start > look.Start) then
					look = event
				end
			end
		end

		self:UpdateVoices()
		self:UpdateEyes(look)
		table.clear(self.values)
		layer:SetValues(source_flexes.IsFor(rig) and source_flexes.Translate(self.flexes, self.values) or self.flexes)
	end

	layer:SetStrength(self.amount)
	self:UpdateHead(rig)
end

function META:OnRemove()
	self:StopVoices()
end

return META:Register()
