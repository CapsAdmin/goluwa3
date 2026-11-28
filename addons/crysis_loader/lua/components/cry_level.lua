local objects = import("goluwa/objects/objects.lua")
local game = import("lua/crysis_loader/game.lua")
local level = import("lua/crysis_loader/level.lua")
local timer = import("goluwa/timer.lua")
local HeightPhysics = import("goluwa/terrain/height_physics.lua")
local water_field = import("goluwa/render3d/water/water_field.lua")
local planet = import("goluwa/planet.lua")
local META = objects.CreateTemplate("cry_level")
META:StartStorable()
META:GetSet("Path", "", {callback = "Load"})
META:EndStorable()

function META:Clear()
	if
		self.water_field_source and
		water_field.GetHeightSource() == self.water_field_source
	then
		water_field.SetHeightSource(nil)
	end

	self.water_field_source = nil

	if self.spawned_terrain then
		self.spawned_terrain = false
		self.Owner:RemoveComponent("terrain")
	end

	if self.renderer then
		self.renderer:Stop()
		self.renderer = nil
	end
end

function META:Load()
	self:Clear()

	if self.Path == "" then return end

	self.load_id = (self.load_id or 0) + 1
	local load_id = self.load_id
	local level_dir, err = game.ResolveLevelDirectory(self.Path)

	if not level_dir then
		wlog("cry_level: %s", tostring(err))
		return
	end

	game.EnsureLevelMounts(level_dir)

	timer.Delay(0, function()
		if self:IsValid() and self.load_id == load_id then self:Build(level_dir) end
	end)
end

function META:Build(level_dir)
	local data = level.Load(level_dir)

	if RENDER_3D and data.terrain and data.terrain.height_data then
		local terrain = data.terrain
		self.water_field_source = function(x, z)
			return level.SampleTerrainHeight(terrain, x, z) - planet.GetDrop(x, z)
		end
		water_field.SetHeightSource(self.water_field_source)
	end

	if RENDER_3D then
		local existing = self.Owner.terrain

		if existing and (existing.Path ~= "" or existing.Heights ~= "") then return end

		local terrain = import("lua/crysis_loader/terrain.lua")
		self.spawned_terrain = terrain.SpawnTerrain(data, self.Owner) ~= nil
		terrain.ApplyVegetationMaterialState(data)
		return
	end

	local terrain = data.terrain

	if not terrain or not terrain.height_data then return end

	self.renderer = HeightPhysics.New{
		Name = "cry_terrain",
		Height = function(x, z)
			return level.SampleTerrainHeight(terrain, x, z)
		end,
		Physics = {chunk_size = 64, samples = 65, radius = 2},
	}:Start()
	self.renderer.Root.spawned_from_cry_level = true
	self.Owner:AddChild(self.renderer.Root)
end

function META:OnRemove()
	self:Clear()
end

return META:Register()
