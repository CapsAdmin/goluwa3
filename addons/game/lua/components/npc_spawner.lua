local objects = import("goluwa/objects/objects.lua")
local system = import("goluwa/system.lua")
local render3d = RENDER_3D and import("goluwa/render3d/render3d.lua")
local npcs = import("lua/npcs.lua")
local META = objects.CreateTemplate("npc_spawner")
META:StartStorable()
META:GetSet(
	"Kind",
	"chicken",
	{
		callback = "Respawn",
		get_enums = function()
			return npcs.GetNames()
		end,
	}
)
META:GetSet("Count", 10, {callback = "Respawn"})
META:GetSet("Radius", 10)
META:GetSet("Settings", {}, {callback = "Respawn"})
META:EndStorable()
local SPAWN_RETRY = 1
local SPAWN_PER_FRAME = 8
local DESPAWN_MARGIN = 1.2

function META:Initialize()
	self.spawned = self.spawned or {}
	self.spawned_count = 0
	self.next_spawn = 0
	self.dirty = true

	if RENDER_3D then self:AddGlobalEvent("Update") end
end

function META:Respawn()
	self.dirty = true
end

function META:GetDefinition()
	return setmetatable(table.copy(self.Settings), {__index = npcs.Definitions[self.Kind]})
end

function META:GetSpawned()
	local spawned = self.spawned
	local i = 1

	while spawned[i] do
		local entity = spawned[i]

		if not entity:IsValid() or entity.health:IsDead() then
			table.remove(spawned, i)
		else
			i = i + 1
		end
	end

	return spawned
end

function META:Despawn()
	for _, entity in ipairs(self:GetSpawned()) do
		entity:Remove()
	end

	self.spawned = {}
	self.spawned_count = 0
end

function META:OnRemove()
	self:Despawn()
end

-- streamed terrain has no collision right after a load, so npcs that found no place are retried
function META:SpawnMissing(origin)
	local spawned = self:GetSpawned()

	for _ = 1, math.min(SPAWN_PER_FRAME, self.Count - self.spawned_count) do
		local position = npcs.FindKinematicSpot(self.Kind, origin, self.Radius, self.Settings)

		if not position then
			self.next_spawn = system.GetElapsedTime() + SPAWN_RETRY
			return
		end

		spawned[#spawned + 1] = npcs.Spawn(
			self.Kind,
			position,
			math.randomf(-math.pi, math.pi),
			{Settings = self.Settings, Home = origin, HomeRadius = self.Radius}
		)
		self.spawned_count = self.spawned_count + 1
	end
end

function META:OnUpdate()
	local origin = self.Owner.transform:GetPosition()

	if self.dirty then
		self.dirty = false
		self:Despawn()
		self.next_spawn = 0
	end

	local visible = self:GetDefinition().VisibilityDistance + self.Radius
	local distance = render3d and render3d.GetCamera():GetPosition():Distance(origin) or 0

	if distance > visible * DESPAWN_MARGIN then
		if self.spawned_count > 0 then self:Despawn() end

		return
	end

	if
		distance < visible and
		self.spawned_count < self.Count and
		system.GetElapsedTime() >= self.next_spawn
	then
		self:SpawnMissing(origin)
	end
end

return META:Register()
