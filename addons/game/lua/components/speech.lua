local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local new_event = import("goluwa/network/replicated_event.lua")
local lip_sync = import("lua/lip_sync.lua")
local sounds = import("lua/sounds.lua")
local camera_shots = import("lua/camera_shots.lua")
local taunts = import("lua/npc_taunts.lua")
local LOAD_TIMEOUT = 3
local FACE_FADE = 0.25
local META = objects.CreateTemplate("speech")
META:GetSet("Speaker", "")
META:GetSet("Face", "smirk")
META.Broadcast = new_event("speech", function(entity, path)
	if not entity:IsValid() or network.HasAuthority() then return end

	if path == "" then entity.speech:End() else entity.speech:Begin(path) end
end)

function META:Initialize()
	self.sources = {}
	self.mouth = {}
	self.time = 0
	self.face_amount = 0
	self:AddGlobalEvent("Update")
end

function META:IsSpeaking()
	return self.sentence ~= nil
end

function META:GetText()
	return self.text
end

-- the shape of the mouth, by flex controller, while speaking
function META:GetMouth()
	return self.sentence and self.mouth
end

-- the expression worn while speaking and how much of it, nil when none is left
function META:GetExpression()
	if self.face_amount > 0 then return self.Face, self.face_amount end
end

-- has the sound of a line that is said soon at hand
function META:Prepare(path)
	if AUDIO and CLIENT and not self.sources[path] then
		self.sources[path] = sounds.CreateSource(path)
	end
end

function META:Begin(path)
	self:End()
	local full_path = "sound/" .. path
	self.sentence = lip_sync.Load(full_path)
	self.text = taunts.Captions[path] or self.sentence.Text
	self.time = 0
	self.waited = 0
	self.heard = false
	self.pitch = 1 / self.Owner.transform:GetScale().y
	lip_sync.Sample(self.sentence, 0, self.mouth)

	if AUDIO and CLIENT then
		self:Prepare(path)
		local source = self.sources[path]
		self.source = source
		source:SetGain(sounds.GetSpeechVolume())
		source:SetPitch(self.pitch)
		source:SetPosition(camera_shots.GetFace(self.Owner))
		source:Play(0, "fraction")
	end
end

function META:End()
	if self.source then self.source:Stop() end

	self.source = nil
	self.sentence = nil
	self.text = nil
end

function META:Say(path)
	self:Begin(path)

	if self.Owner.network then META.Broadcast(self.Owner, path) end
end

function META:Silence()
	if not self.sentence then return end

	self:End()

	if self.Owner.network then META.Broadcast(self.Owner, "") end
end

function META:OnUpdate(dt)
	local step = dt / FACE_FADE
	self.face_amount = math.clamp(self.face_amount + (self.sentence and step or -step), 0, 1)

	if not self.sentence then return end

	local source = self.source

	if source and source:IsPlaying() then
		self.heard = true
		self.time = source:Tell()
		source:SetGain(sounds.GetSpeechVolume())
		source:SetPosition(camera_shots.GetFace(self.Owner))
	elseif source and self.heard then
		return self:End()
	elseif source and self.waited < LOAD_TIMEOUT then
		self.waited = self.waited + dt
	else
		self.time = self.time + dt * self.pitch
	end

	if self.time >= self.sentence.Duration then return self:End() end

	lip_sync.Sample(self.sentence, self.time, self.mouth)
end

function META:OnRemove()
	self:End()
end

return META:Register()
