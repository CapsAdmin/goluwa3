local T = import("test/environment.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Terrain = import("goluwa/terrain/terrain.lua")
local TerrainSource = import("goluwa/terrain/source.lua")
local HeightmapShape = import("goluwa/physics/shapes/heightmap.lua")
local gpu_culling = import("goluwa/render3d/gbuffer/gpu_culling.lua")
local FORWARD = Vec3(0, 0, 1)
local HALF_ANGLE = math.pi

local function create_source()
	local source = TerrainSource.New{MinHeight = 0, MaxHeight = 10}

	function source:RequestChunk(request, callback)
		local samples = request.samples
		callback{
			request = request,
			heights = HeightmapShape.SamplesFromFunction(samples, samples, function()
				return 1
			end),
		}
	end

	return source
end

local function fake_entity()
	local valid = true
	return {
		IsValid = function()
			return valid
		end,
		Remove = function()
			valid = false
		end,
	}
end

local function create_terrain()
	local terrain = Terrain.New{
		Name = "terrain_streaming_test",
		Source = create_source(),
		Levels = 2,
		GridSize = 4,
		BaseChunkSize = 16,
		Samples = 5,
		BuildsPerFrame = 1,
	}
	terrain.Root = fake_entity()
	terrain.CreateTile = function(self, want, chunk)
		return {entity = fake_entity(), material = {
			GetScatterSet = function() end,
		}}
	end
	terrain.CreateBVHEntity = function() end
	return terrain
end

local function build_everything(terrain)
	for _ = 1, 200 do
		if #terrain.BuildQueue == 0 then break end

		terrain:ProcessBuildQueue()
	end

	terrain:RetireTiles()
end

local function count_tiles(terrain)
	local ready, retiring = 0, 0

	for _, tile in pairs(terrain.Tiles) do
		if tile.entity then ready = ready + 1 end

		if tile.retiring then retiring = retiring + 1 end
	end

	return ready, retiring
end

local function is_covered(terrain, x, z)
	for _, tile in pairs(terrain.Tiles) do
		if tile.entity and not tile.hidden then
			local size = terrain:GetLevelChunkSize(tile.level)
			local min_x = tile.chunk_x * size
			local min_z = tile.chunk_z * size

			if x >= min_x and x < min_x + size and z >= min_z and z < min_z + size then
				return true
			end
		end
	end

	return false
end

local function assert_area_covered(terrain, min_x, min_z, max_x, max_z)
	for z = min_z + 4, max_z - 4, 8 do
		for x = min_x + 4, max_x - 4, 8 do
			T(is_covered(terrain, x, z))["=="](true)
		end
	end
end

T.Test("Terrain keeps stale tiles until their replacements are built", function()
	local was_drawn = gpu_culling.drawn_cull_frame
	gpu_culling.drawn_cull_frame = math.huge
	local terrain = create_terrain()
	terrain:UpdateTiles(Vec3(0, 0, 0), FORWARD, HALF_ANGLE)
	build_everything(terrain)
	local ready, retiring = count_tiles(terrain)
	T(ready)["=="](28)
	T(retiring)["=="](0)
	terrain:UpdateTiles(Vec3(40, 0, 0), FORWARD, HALF_ANGLE)
	ready, retiring = count_tiles(terrain)
	T(retiring > 0)["=="](true)
	T(ready > 0)["=="](true)
	local steps = 0
	local saw_hidden = false

	while #terrain.BuildQueue > 0 do
		assert_area_covered(terrain, 0, -32, 64, 32)
		terrain:ProcessBuildQueue()
		terrain:RetireTiles()
		steps = steps + 1
		T(steps < 100)["=="](true)

		for _, tile in pairs(terrain.Tiles) do
			if tile.hidden then saw_hidden = true end

			if tile.entity and not tile.hidden and not tile.retiring then
				for _, other in pairs(terrain.Tiles) do
					if other.retiring and other.entity and not other.replaced_frame then
						local size = terrain:GetLevelChunkSize(tile.level)
						local other_size = terrain:GetLevelChunkSize(other.level)
						local overlap = tile.chunk_x * size < (
								other.chunk_x + 1
							) * other_size and
							other.chunk_x * other_size < (
								tile.chunk_x + 1
							) * size and
							tile.chunk_z * size < (
								other.chunk_z + 1
							) * other_size and
							other.chunk_z * other_size < (
								tile.chunk_z + 1
							) * size
						T(overlap)["=="](false)
					end
				end
			end
		end
	end

	T(saw_hidden)["=="](true)
	terrain:RetireTiles()
	terrain:RetireTiles()
	ready, retiring = count_tiles(terrain)
	T(ready)["=="](28)
	T(retiring)["=="](0)

	for _, tile in pairs(terrain.Tiles) do
		T(tile.hidden)["~="](true)
	end

	assert_area_covered(terrain, 0, -32, 128, 64)
	T(next(terrain.BuildQueue))["=="](nil)
	gpu_culling.drawn_cull_frame = was_drawn
end)

T.Test("Terrain drops stale tiles that were never built", function()
	local terrain = create_terrain()
	terrain:UpdateTiles(Vec3(0, 0, 0), FORWARD, HALF_ANGLE)
	terrain:UpdateTiles(Vec3(4000, 0, 0), FORWARD, HALF_ANGLE)
	local ready, retiring = count_tiles(terrain)
	T(ready)["=="](0)
	T(retiring)["=="](0)
	build_everything(terrain)
	ready, retiring = count_tiles(terrain)
	T(ready)["=="](28)
	T(retiring)["=="](0)
end)

T.Test("Terrain keeps a replaced tile until its replacements are drawn", function()
	local terrain = create_terrain()
	local frame = 100
	terrain.GetFrame = function()
		return frame
	end
	terrain:UpdateTiles(Vec3(0, 0, 0), FORWARD, HALF_ANGLE)
	build_everything(terrain)
	local was_drawn = gpu_culling.drawn_cull_frame
	gpu_culling.drawn_cull_frame = 0
	terrain:UpdateTiles(Vec3(40, 0, 0), FORWARD, HALF_ANGLE)

	while #terrain.BuildQueue > 0 do
		terrain:ProcessBuildQueue()
		terrain:RetireTiles()
	end

	frame = frame + 1
	terrain:RetireTiles()
	local _, retiring = count_tiles(terrain)
	T(retiring > 0)["=="](true)
	local swapping = 0

	for _, tile in pairs(terrain.Tiles) do
		T(tile.hidden)["~="](true)

		if tile.retiring and tile.replaced_frame then swapping = swapping + 1 end
	end

	T(swapping)["=="](retiring)
	assert_area_covered(terrain, 0, -32, 64, 32)
	frame = frame + 10
	terrain:RetireTiles()
	local _, still = count_tiles(terrain)
	T(still)["=="](retiring)
	gpu_culling.drawn_cull_frame = frame
	terrain:RetireTiles()
	_, retiring = count_tiles(terrain)
	gpu_culling.drawn_cull_frame = was_drawn
	T(retiring)["=="](0)
	assert_area_covered(terrain, 0, -32, 64, 32)
end)

T.Test("Terrain rebuilds the tiles over an invalidated box in place", function()
	local terrain = create_terrain()
	terrain:UpdateTiles(Vec3(0, 0, 0), FORWARD, HALF_ANGLE)
	build_everything(terrain)
	local before = {}

	for key, tile in pairs(terrain.Tiles) do
		before[key] = {entity = tile.entity, chunk_key = tile.chunk_key}
	end

	terrain:Invalidate(0, 0, 4, 4)
	local queued = #terrain.BuildQueue
	T(queued > 0)["=="](true)

	for key, tile in pairs(terrain.Tiles) do
		T(tile.entity == before[key].entity)["=="](true)
	end

	build_everything(terrain)
	local rebuilt = 0

	for key, tile in pairs(terrain.Tiles) do
		local overlaps = tile.min_x < 4 and 0 < tile.max_x and tile.min_z < 4 and 0 < tile.max_z
		T(tile.entity ~= before[key].entity)["=="](overlaps)
		T(tile.rebuild_key == nil)["=="](true)

		if overlaps then
			rebuilt = rebuilt + 1
			T(before[key].entity:IsValid())["=="](false)
			T(terrain.Chunks[before[key].chunk_key] == nil)["=="](true)
		end
	end

	T(rebuilt)["=="](queued)
end)
