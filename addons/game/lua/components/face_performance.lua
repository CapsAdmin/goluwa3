-- plays the recorded acting of a character of half-life alyx on another face: how the mouth, the brows and the lids move, where the eyes look and
-- how the head turns, with the voices. It works on ours and on their own. Goes with flex and eyes, whose layer "performance" it is
-- while it plays:
--	entity.face_performance:Play(performances.gman[1])
local objects = import("goluwa/objects/objects.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local sounds = import("lua/sounds.lua")
local captions = import("lua/source_loader/captions.lua")
local source2_flexes = import("lua/body/source2_flexes.lua")
local META = objects.CreateTemplate("face_performance")
META:GetSet("Paused", false)
META:GetSet("Muted", false)
local FADE = 0.3
-- the bones that turn the head and how much of it each does, by what they are called on ours and on those of alyx
local HEADS = {
	{{"valvebiped.bip01_neck1", 0.4}, {"valvebiped.bip01_head1", 0.6}},
	{{"neck_0", 0.4}, {"head", 0.6}},
}
-- the head turns as it does on the chest
local CHEST, HEAD, EYES = "spine_3", "head", {"eye_r", "eye_l"}
-- how far the voice may be from the clip before the clip goes to where the voice is, in seconds
local DRIFT = 0.04

function META:Initialize()
	self.voices = {}
	self.values, self.flexes = {}, {}
	self.amount = 0
	self.turn = Quat(0, 0, 0, 1)
	self:AddGlobalEvent("Update")
end

-- also while its clip is loading
function META:IsPlaying()
	return self.performance ~= nil
end

function META:GetPerformance()
	return self.performance
end

-- how much it has of the face and the head, 0 to 1
function META:GetAmount()
	return self.amount
end

-- in seconds from where the part of the clip begins
function META:GetTime()
	return self.clip and self.time - self.from or 0
end

function META:GetDuration()
	return self.clip and self.stop - self.from or 0
end

-- what is said now
function META:GetText()
	for i = #self.voices, 1, -1 do
		local voice = self.voices[i]

		if voice.is_on and voice.text ~= "" then return voice.text end
	end
end

local function get_model_path(actor)
	return "models/characters/" .. actor .. "/" .. actor .. ".vmdl_c"
end

local get_bind

do
	-- in the space of the model, up to the root
	local function get_rotation(skeleton, data, bone)
		local out = Quat(0, 0, 0, 1)

		while bone >= 0 do
			local o = bone * 7
			out = Quat(data[o + 3], data[o + 4], data[o + 5], data[o + 6]) * out
			bone = skeleton.parents[bone]
		end

		return out
	end

	-- how the head is on the chest and the eyes in the head
	local function get_pose(skeleton, data)
		local head = get_rotation(skeleton, data, skeleton:GetBoneIndex(HEAD))
		local out = {
			head = get_rotation(skeleton, data, skeleton:GetBoneIndex(CHEST)):GetConjugated() * head,
			eyes = {},
		}

		for i, name in ipairs(EYES) do
			out.eyes[i] = head:GetConjugated() * get_rotation(skeleton, data, skeleton:GetBoneIndex(name))
		end

		return out
	end

	function get_bind(skeleton)
		return {
			chest = get_rotation(skeleton, skeleton.BindLocal, skeleton:GetBoneIndex(CHEST)),
			head = get_rotation(skeleton, skeleton.BindLocal, skeleton:GetBoneIndex(HEAD)),
		}
	end

	function META:SampleClip()
		local clip, bind = self.clip, self.bind
		local cycle = math.clamp(self.time / clip.Duration, 0, 1)
		clip:SampleFlexes(cycle, self.values)
		self.pose = self.pose or self.skeleton:CreatePose()
		clip:Sample(cycle, nil, self.pose)
		local pose = get_pose(self.skeleton, self.pose)
		self.turn = bind.chest * pose.head * bind.head:GetConjugated()
		local yaw, pitch = 0, 0

		-- the models look along -z, and so does an eye that looks ahead
		for _, eye in ipairs(pose.eyes) do
			local at = (bind.head * eye):VecMul(Vec3(0, 0, -1))
			yaw = yaw + math.deg(math.atan2(-at.x, -at.z)) / #pose.eyes
			pitch = pitch + math.deg(math.asin(math.clamp(at.y, -1, 1))) / #pose.eyes
		end

		self.yaw, self.pitch = yaw, pitch
	end
end

-- one of performances.lua. The game has to be mounted
function META:Play(performance)
	self:StopVoices()
	self.performance, self.clip = performance, nil
	self.voices = {}
	local path = get_model_path(performance.Actor)

	model_loader.LoadModel(
		path,
		function(model)
			if not self:IsValid() or self.performance ~= performance then return end

			local skeleton = model.skeleton
			local clip = assert(
				skeleton and skeleton:GetClip(performance.Clip),
				path .. " has no clip " .. performance.Clip
			)
			self.skeleton, self.clip, self.pose = skeleton, clip, nil
			self.bind = get_bind(skeleton)
			self.from, self.stop = performance.From or 0, math.min(performance.To or math.huge, clip.Duration)
			self.time = self.from

			for i, voice in ipairs(performance.Voices) do
				self.voices[i] = {
					start = voice[2],
					text = captions.Get("vo." .. voice[1]) or "",
					source = AUDIO and
						CLIENT and
						sounds.CreateSource("sounds/vo/" .. performance.Actor .. "/" .. voice[1] .. ".vsnd_c") or
						nil,
				}
			end

			local eyes = self.Owner.eyes

			-- the blinks are recorded too
			if eyes and self.blinks == nil then
				self.blinks, self.looks = eyes:GetAutoBlink(), eyes:GetAutoLook()
				eyes:SetAutoBlink(false)
				eyes:SetAutoLook(false)
				eyes:SetLookTarget(nil)
			end
		end,
		nil,
		function(reason)
			wlog("%s cannot be played: %s", performance.Clip, reason)

			if self:IsValid() and self.performance == performance then self:Stop() end
		end
	)
end

function META:StopVoices()
	for _, voice in ipairs(self.voices) do
		if voice.source then voice.source:Stop() end

		voice.is_on = false
	end
end

function META:Stop()
	self:StopVoices()
	self.performance, self.clip = nil, nil
	local eyes = self.Owner.eyes

	if eyes and self.blinks ~= nil then
		eyes:SetAutoBlink(self.blinks)
		eyes:SetAutoLook(self.looks)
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
	if not self.clip then return end

	self:StopVoices()
	self.time = math.clamp(self.from + time, self.from, self.stop)
end

-- whether something is to be said now that is still loading
function META:IsWaiting()
	for _, voice in ipairs(self.voices) do
		if voice.source and not voice.source:IsReady() and self.time >= voice.start then
			return true
		end
	end

	return false
end

function META:UpdateVoices()
	local heard

	for _, voice in ipairs(self.voices) do
		local source = voice.source
		local time = self.time - voice.start
		local is_on = source ~= nil and source:IsReady() and time >= 0 and time < source:GetDuration()

		if is_on and not self.Paused and not self.Muted then
			source:SetPosition(self:GetMouthPosition())

			if not voice.is_on then
				source:SetGain(sounds.GetSpeechVolume())
				source:Play(time / source:GetDuration(), "fraction")
			elseif source:IsPlaying() then
				-- of two at once the later one. Not before it begins, or it would begin again
				heard = voice.start + math.max(source:Tell(), 0)
			end
		elseif voice.is_on and not is_on then
			source:Stop()
		end

		voice.is_on = is_on
	end

	-- the lips are with what is heard
	if heard and math.abs(heard - self.time) > DRIFT then self.time = heard end
end

local function get_head(rig)
	for _, head in ipairs(HEADS) do
		if rig.bone_indices[head[1][1]] and rig.bone_indices[head[2][1]] then
			return head
		end
	end
end

function META:GetMouthPosition()
	local rig = self.Owner.animator:GetRig()
	local head = rig and get_head(rig)
	local position = head and Vec3(rig:GetBonePosition(head[2][1])) or Vec3(0, 0, 0)
	return self.Owner.transform:GetWorldMatrix():TransformVector(position)
end

do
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

	-- the head turns around where its bones are when nothing here turns them
	function META:UpdateHead(rig)
		local eye = rig.skeleton.Eyes and rig.skeleton.Eyes[1]
		local head = get_head(rig)

		if not eye or not head then return end

		if rig ~= self.turned_rig then
			self.turned_rig = nil

			if self.amount == 0 then return end

			self.turned_rig = rig
			self.rest = {}

			for i, part in ipairs(head) do
				self.rest[i] = rig:GetBone(part[1])
			end
		end

		if self.amount == 0 then
			for _, part in ipairs(head) do
				rig:ClearBone(part[1])
			end

			self.turned_rig = nil
			return
		end

		local forward, up = Vec3(unpack(eye.forward)), Vec3(unpack(eye.up))
		local right = forward:GetCross(up)
		local q = self.turn

		if q.w < 0 then q = Quat(-q.x, -q.y, -q.z, -q.w) end

		-- its axis is right, up and back
		local axis = right * q.x + up * q.y - forward * q.z
		local length = axis:GetLength()
		local angle = 2 * math.atan2(length, q.w)

		if length > 0 then axis = axis / length end

		local bones = {}

		for i in ipairs(head) do
			bones[i] = self.rest[i]:Copy()
		end

		-- from the head down, so that each turns around where it is
		for i = #head, 1, -1 do
			local half = angle * head[i][2] * self.amount / 2
			local s = math.sin(half)
			local share = Quat(axis.x * s, axis.y * s, axis.z * s, math.cos(half))
			local pivot = Vec3(bones[i].m30, bones[i].m31, bones[i].m32)

			for k = i, #head do
				turn(bones[k], share, pivot)
			end
		end

		for i, part in ipairs(head) do
			rig:SetBone(part[1], bones[i], "model")
		end
	end
end

function META:OnUpdate(dt)
	local flex, animator = self.Owner.flex, self.Owner.animator
	local rig = animator and animator:GetRig()

	if not flex or not rig then return end

	if self.clip then
		if not self.Paused and not self:IsWaiting() then self.time = self.time + dt end

		if self.time >= self.stop then self:Stop() end
	end

	if not self.clip and self.amount == 0 then return end

	self.amount = math.clamp(self.amount + (self.clip and dt or -dt) / FADE, 0, 1)
	local layer = flex:GetLayer("performance", {Order = 5, Replace = true, Strength = 0})

	-- when it is over, what was there last goes away
	if self.clip then
		self:UpdateVoices()
		self:SampleClip()

		if source2_flexes.IsFor(rig) then
			-- the eyes move these themselves
			for _, side in ipairs{"left_", "right_"} do
				self.values[side .. "eyeDownAndUp"] = nil
				self.values[side .. "eyeRightAndLeft"] = nil
			end

			-- not everybody has all of them
			for name in pairs(self.values) do
				if not rig:HasFlex(name) then self.values[name] = nil end
			end

			layer:SetValues(self.values)
		else
			table.clear(self.flexes)
			layer:SetValues(source2_flexes.TranslateBack(self.values, self.flexes))
		end

		local eyes = self.Owner.eyes

		if eyes then
			eyes:SetLookYaw(self.yaw)
			eyes:SetLookPitch(self.pitch)
		end
	end

	layer:SetStrength(self.amount)
	self:UpdateHead(rig)
end

function META:OnRemove()
	self:StopVoices()
end

return META:Register()
