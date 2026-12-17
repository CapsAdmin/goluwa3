local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local sounds = import("lua/sounds.lua")
-- one of four personality cores, Portal content: each its own skin and animation on the "core" node, and all but the
-- first talk, one line after another, where they are heard
local META = objects.CreateTemplate("fishing_personality_core")
META.Network = {Core = {"number", 0.5, "reliable"}}
META:GetSet("Core", 0, {callback = "OnCoreChanged"})
local LINES = {}

local function add_lines(core, name, first, last)
	LINES[core] = {}

	for i = first, last do
		LINES[core][#LINES[core] + 1] = string.format("vo/aperture_ai/escape_02_sphere_%s-%02d.wav", name, i)
	end
end

add_lines(1, "curiosity", 1, 17)
add_lines(2, "anger", 0, 21)
add_lines(3, "cakemix", 1, 41)

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.next_line = 0
	self:AddGlobalEvent("Update")

	if network.HasAuthority() then self:SetCore(math.random(0, 3)) end
end

function META:OnEntityConstructed()
	self:OnCoreChanged()
end

function META:OnCoreChanged()
	-- the core is picked in Initialize, before the prefab has made the node
	local node = self.Owner.prefab and self.Owner.prefab:GetNode("core")

	if not node then return end

	if node.visual then node.visual:SetSkin(self.Core) end

	node.animator:SetSequence(self.Core == 0 and "idle" or string.format("Look_%02d", self.Core + 1))
end

function META:OnUpdate()
	if not (AUDIO and CLIENT) or self.Core == 0 then return end

	local now = system.GetElapsedTime()

	if now < self.next_line then return end

	local lines = LINES[self.Core]
	self.voice = sounds.CreateSource(lines[math.random(#lines)])
	self.next_line = now + 3

	if not self.voice then return end

	self.voice:SetGain(sounds.SPLToVolume(80))
	self.voice:SetPosition(self.Owner.transform:GetWorldPosition():Copy())
	self.voice:Play()
	self.next_line = now + self.voice:GetDuration() + 0.1
end

function META:OnRemove()
	if self.voice then self.voice:Stop() end
end

return META:Register()
