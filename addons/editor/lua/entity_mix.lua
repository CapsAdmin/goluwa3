local event = import("goluwa/event.lua")
local objects = import("goluwa/objects/objects.lua")
local Entity = import("goluwa/entities/entity.lua")
local Visibility = import("goluwa/entities/components/visibility.lua")
-- what is muted and soloed in the tree of an editor, by guid, so that something that is made again by an undo still is. Only seen here: it is
-- never saved, sent or in the history, off while the editor plays and gone when it closes.
-- Muting hides an entity with all that is under it. Solo hides what else there is next to it and above it, in the prefab it is of, or in the
-- world without one
local entity_mix = {}
local META = {}
META.__index = META
-- without these nothing in the world is seen
local STAYS = {"light_sun", "light_directional", "atmosphere_controller"}
local MUTED, NOT_SOLOED = "muted", "something else is soloed"

function entity_mix.New()
	local self = setmetatable({Mute = {}, Solo = {}, hidden = {}, is_dirty = false, is_paused = false}, META)
	self.remove_listener = Entity.World:AddLocalListener("OnEntityHierarchyChanged", function(_, entity)
		if not entity.visual_primitive then self.is_dirty = true end
	end)

	-- once a frame, as many can come and go in one
	event.AddListener("Update", self, function()
		if self.is_dirty then self:Update() end
	end)

	return self
end

-- what an entity is soloed in
local function get_scope(entity)
	return entity.prefab_owner and entity.prefab_owner.Owner or Entity.World
end

local function stays(entity)
	for _, name in ipairs(STAYS) do
		if entity:HasComponent(name) then return true end
	end

	return false
end

function META:Update()
	self.is_dirty = false
	local wanted, soloed, scopes, above = {}, {}, {}, {}

	if not self.is_paused then
		for guid in pairs(self.Solo) do
			local entity = objects.GetObjectByGUID(guid)

			if entity:IsValid() then
				soloed[entity] = true
				local scope = get_scope(entity)
				scopes[scope] = true
				local parent = entity:GetParent()

				while parent:IsValid() do
					above[parent] = true

					if parent == scope then break end

					parent = parent:GetParent()
				end
			end
		end

		local function visit(entity)
			if soloed[entity] then return end

			if entity ~= Entity.World then
				wanted[entity] = {reason = NOT_SOLOED, is_alone = true}
			end

			for _, child in ipairs(entity:GetChildren()) do
				if above[child] or soloed[child] then
					visit(child)
				elseif not child.visual_primitive and not (entity == Entity.World and stays(child)) then
					wanted[child] = {reason = NOT_SOLOED}
				end
			end
		end

		for scope in pairs(scopes) do
			visit(scope)
		end

		for guid in pairs(self.Mute) do
			local entity = objects.GetObjectByGUID(guid)

			if entity:IsValid() then wanted[entity] = {reason = MUTED} end
		end
	end

	for entity, info in pairs(self.hidden) do
		if not wanted[entity] and entity:IsValid() then
			Visibility.SetHiddenBy(entity, self)
		end
	end

	for entity, info in pairs(wanted) do
		local old = self.hidden[entity]

		if not old or old.reason ~= info.reason or old.is_alone ~= info.is_alone then
			Visibility.SetHiddenBy(entity, self, info.reason, info.is_alone)
		end
	end

	self.hidden = wanted
end

-- kind is Mute or Solo. All of the entities get what the first one, which was clicked, gets
function META:Toggle(kind, entities)
	local on = not self:Is(kind, entities[1])

	for _, entity in ipairs(entities) do
		self[kind][entity:GetGUID()] = on or nil
	end

	self:Update()
end

function META:Is(kind, entity)
	return self[kind][entity:GetGUID()] == true
end

function META:IsAny()
	return next(self.Mute) ~= nil or next(self.Solo) ~= nil
end

function META:Clear()
	self.Mute, self.Solo = {}, {}
	self:Update()
end

function META:SetPaused(paused)
	if self.is_paused == paused then return end

	self.is_paused = paused
	self:Update()
end

function META:Remove()
	self:Clear()
	self.remove_listener()
	event.RemoveListener("Update", self)
end

return entity_mix
