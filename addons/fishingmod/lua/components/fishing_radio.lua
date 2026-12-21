local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local fishing = import("lua/fishing.lua")
local effects = import("lua/fishing/effects.lua")
-- a radio playing one of its songs. Hit, it breaks: "wind_down" slows the song to a stop, "fizzle" fizzles and goes
-- quiet. A wrench brought close fixes it and is used up
local META = objects.CreateTemplate("fishing_radio")
META.Network = {
	Song = {"string", 0.5, "reliable"},
	Pitch = {"number", 0.1, "reliable"},
	Silent = {"boolean", 0.1, "reliable"},
}
META:StartStorable()
META:GetSet(
	"Songs",
	{"ambient/music/country_rock_am_radio_loop.wav"},
	{type = "table", shape = {list = {type = "string"}}}
)
META:GetSet("Breaks", "wind_down")
META:GetSet("Loudness", 100)
META:GetSet("RepairRadius", fishing.Units(20))
-- pitch lost per second while winding down: the original lost a percent a tick
META:GetSet("WindDownRate", 0.66)
META:EndStorable()
META:GetSet("Song", "")
META:GetSet("Pitch", 1)
META:IsSet("Silent", false)
local FIZZLES = {
	"ambient/dinosaur_fizzle.wav",
	"ambient/dinosaur_fizzle2.wav",
	"ambient/dinosaur_fizzle3.wav",
}

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.broken = false
	self:AddGlobalEvent("Update")

	if network.HasAuthority() then
		self:SetSong(self.Songs[math.random(#self.Songs)])
		self:SetPitch(math.random(100, 110) / 100)
	end
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:IsBroken()
	return self.broken
end

function META:Break()
	if self.broken then return end

	self.broken = true

	if self.Breaks == "fizzle" then
		sounds.Emit(self.Owner, FIZZLES[math.random(#FIZZLES)], 70, 1)
		self:SetSilent(true)
	else
		self:SetPitch(1)
	end
end

function META:Repair()
	self.broken = false
	self:SetSilent(false)
	self:SetPitch(self.Breaks == "fizzle" and 1 or 1.01)
end

function META:OnTakeDamage()
	if network.HasAuthority() then self:Break() end
end

function META:OnUsed()
	if not self.broken then self:SetPitch(math.random(100, 110) / 100) end

	return true
end

function META:FindWrench()
	local position = self:GetItem():GetPosition()

	for _, body in ipairs(physics.QueryBodiesInRadius(position, self.RepairRadius * self:GetItem().Size)) do
		local entity = body.Owner
		local model = entity.model

		if
			entity ~= self.Owner and
			model and
			model:GetModelPath():lower():find("wrench", 1, true)
		then
			return entity
		end
	end
end

function META:OnUpdate(dt)
	if network.HasAuthority() and self.broken then
		if self.Breaks == "wind_down" then
			self:SetPitch(math.max(self.Pitch - self.WindDownRate * dt, 0))
		end

		local wrench = self:FindWrench()

		if wrench then
			local position = self:GetItem():GetPosition() + Vec3(0, fishing.Units(5), 0)
			effects.Sparks(position, Vec3(0, 1, 0))
			sounds.EmitAt(position, "ambient/energy/spark1.wav", 80, 1)
			wrench:Remove()
			self:Repair()
		end
	end

	if AUDIO and CLIENT then self:UpdateSound() end
end

-- a fizzled radio that is fixed starts its song over
function META:UpdateSound()
	local restart = self.was_silent and not self.Silent
	self.was_silent = self.Silent

	if self.loop and (self.loop_song ~= self.Song or restart) then
		self.loop:Stop()
		self.loop = nil
	end

	if not self.loop and self.Song ~= "" then
		self.loop = sounds.CreateSource(self.Song)
		self.loop_song = self.Song

		if self.loop then
			self.loop:SetLooping(true)
			self.loop:Play()
		end
	end

	if not self.loop then return end

	local quiet = self.Silent or self.Pitch < 0.05
	self.loop:SetGain(quiet and 0 or sounds.SPLToVolume(self.Loudness))
	self.loop:SetPitch(math.max(self.Pitch, 0.05))
	self.loop:SetPosition(self.Owner.transform:GetWorldPosition():Copy())
end

function META:OnRemove()
	if self.loop then self.loop:Stop() end
end

return META:Register()
