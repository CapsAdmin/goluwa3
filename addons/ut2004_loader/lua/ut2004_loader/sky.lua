local model = import("lua/ut2004_loader/model.lua")
local ut_texture = import("lua/ut2004_loader/texture.lua")
local sky = {}
sky.MARGIN = 2
-- above a PlayerStart, which is the middle of the standing pawn
sky.EYE_HEIGHT = 38
sky.DEFAULT_SCALE = 16
sky.SHELL_EPSILON = 1
sky.ATMOSPHERE_PATTERNS = {
	"cloud",
	"starfield",
	"stars",
	"nebula",
	"fog",
	"haze",
	"mist",
	"corona",
	"flare",
}

local function new_bounds()
	return {
		min = {math.huge, math.huge, math.huge},
		max = {-math.huge, -math.huge, -math.huge},
	}
end

local function add(bounds, x, y, z)
	local min, max = bounds.min, bounds.max
	min[1], min[2], min[3] = math.min(min[1], x), math.min(min[2], y), math.min(min[3], z)
	max[1], max[2], max[3] = math.max(max[1], x), math.max(max[2], y), math.max(max[3], z)
end

local function is_empty(bounds)
	return bounds.min[1] > bounds.max[1]
end

local function terrain_bounds(t)
	local min_z, max_z = math.huge, -math.huge

	for i = 0, t.width * t.height - 1 do
		local z = t.location.z + (t.heights[i] - 32768) * t.scale.z / 256
		min_z, max_z = math.min(min_z, z), math.max(max_z, z)
	end

	local half_x, half_y = t.width / 2 * math.abs(t.scale.x), t.height / 2 * math.abs(t.scale.y)
	return {t.location.x - half_x, t.location.y - half_y, min_z},
	{t.location.x + half_x, t.location.y + half_y, max_z}
end

function sky.GetZone(props)
	return props.Region and props.Region.ZoneNumber or 0
end

local Placement = {}
Placement.__index = Placement

local function add_node(bounds, bsp, node)
	for k = 0, node.vertex_count - 1 do
		local p = bsp.verts[node.vert_pool + k] * 3
		add(bounds, bsp.points[p], bsp.points[p + 1], bsp.points[p + 2])
	end
end

-- a mesh in the void whose mesh or skins are named after the sky is part of the sky seen through the void
local function is_sky_named(pkg, props)
	if not props.StaticMesh then return false end

	if sky.IsSkyNamed(pkg:GetObjectPath(props.StaticMesh)) then return true end

	for _, skin in ipairs(props.Skins and pkg:ReadObjectArray(props.Skins) or {}) do
		if skin ~= 0 and sky.IsSkyNamed(pkg:GetObjectPath(skin)) then return true end
	end

	return false
end

local function node_positions(bsp, node)
	local positions = {}

	for k = 0, node.vertex_count - 1 do
		local p = bsp.verts[node.vert_pool + k] * 3
		positions[k * 3 + 1], positions[k * 3 + 2], positions[k * 3 + 3] = bsp.points[p], bsp.points[p + 1], bsp.points[p + 2]
	end

	return positions
end

-- the placement of every sky zone by zone number: p' = (p - origin) * scale + center (see agent-notes/ut2004.md), and the
-- sky zone of every actor in one. Sky named meshes in the void (zone 0) belong to the nearest sky zone, as UE2 sees
-- the void through a sky zone that is not sealed. Sky BSP nodes get node.sky_zone and node.sky_atmosphere.
-- terrains are {export, data} from terrain.Read; classify.material(ref) says a BSP material is atmosphere,
-- classify.actor(export, props) says an actor draws scenery, classify.bounds(export, props) is a mesh actor's world
-- bounds (min, max)
function sky.Find(pkg, actors, bsp, terrains, classify)
	local placements = {}
	local actor_zones = {}

	for _, export in ipairs(actors) do
		if export.class_name:find("SkyZoneInfo", 1, true) then
			local props = pkg:ReadExport(export)
			local zone = sky.GetZone(props)

			if zone ~= 0 and not placements[zone] then
				local location = props.Location or {x = 0, y = 0, z = 0}
				placements[zone] = setmetatable(
					{
						zone = zone,
						origin = {location.x, location.y, location.z},
						scenery_bounds = new_bounds(),
						shell_bounds = new_bounds(),
					},
					Placement
				)
			end
		end
	end

	if not next(placements) then return placements, actor_zones end

	local function nearest(x, y, z)
		local best, best_distance

		for _, placement in pairs(placements) do
			local o = placement.origin
			local distance = (x - o[1]) ^ 2 + (y - o[2]) ^ 2 + (z - o[3]) ^ 2

			if not best or distance < best_distance then
				best, best_distance = placement, distance
			end
		end

		return best
	end

	local zones = {}
	-- where an actor's geometry is: a mesh's pivot can be far from it, the location of anything else
	local extents = {}

	for _, export in ipairs(actors) do
		local props = pkg:ReadExport(export)
		local min, max

		if props.StaticMesh then min, max = classify.bounds(export, props) end

		if not min and props.Location then
			local l = props.Location
			min, max = {l.x, l.y, l.z}, {l.x, l.y, l.z}
		end

		if min then extents[export] = {min = min, max = max} end
	end

	for _, export in ipairs(actors) do
		local props = pkg:ReadExport(export)
		local zone = sky.GetZone(props)
		local extent = extents[export]

		if zone == 0 and bsp and extent then
			zone = model.GetPointZone(
				bsp,
				(extent.min[1] + extent.max[1]) / 2,
				(extent.min[2] + extent.max[2]) / 2,
				(extent.min[3] + extent.max[3]) / 2
			)
		end

		zones[export] = zone
	end

	local play = new_bounds()

	if bsp then
		for i = 0, bsp.node_count - 1 do
			local node = bsp.nodes[i]

			if node.vertex_count >= 3 then
				local placement = placements[node.zone_front] or placements[node.zone_back]

				if placement then
					node.sky_zone = placement.zone
					add_node(placement.shell_bounds, bsp, node)
				elseif node.zone_front ~= 0 or node.zone_back ~= 0 then
					add_node(play, bsp, node)
				end
			end
		end

		for i = 0, bsp.node_count - 1 do
			local node = bsp.nodes[i]

			if node.sky_zone then
				local placement = placements[node.sky_zone]
				node.sky_atmosphere = placement:IsOnShell(node_positions(bsp, node), node.vertex_count) or
					classify.material(bsp.surfs[node.surf].material)

				if not node.sky_atmosphere then
					add_node(placement.scenery_bounds, bsp, node)
				end
			end
		end
	end

	for _, entry in ipairs(terrains) do
		local placement = placements[zones[entry.export]]
		local min, max = terrain_bounds(entry.data)
		add(placement and placement.scenery_bounds or play, min[1], min[2], min[3])
		add(placement and placement.scenery_bounds or play, max[1], max[2], max[3])

		if placement then actor_zones[entry.export] = placement.zone end
	end

	local eye_height, starts = 0, 0

	for _, export in ipairs(actors) do
		local props = pkg:ReadExport(export)
		local zone = zones[export]

		if extents[export] and zone ~= 0 and not placements[zone] and props.StaticMesh then
			add(play, unpack(extents[export].min))
			add(play, unpack(extents[export].max))
		end

		if export.class_name == "PlayerStart" and props.Location then
			eye_height, starts = eye_height + props.Location.z + sky.EYE_HEIGHT, starts + 1
		end
	end

	if is_empty(play) then return {}, {} end

	for _, export in ipairs(actors) do
		local props = pkg:ReadExport(export)
		local extent = extents[export]
		local placement = placements[zones[export]]

		if not placement and zones[export] == 0 and extent and is_sky_named(pkg, props) then
			placement = nearest(
				(extent.min[1] + extent.max[1]) / 2,
				(extent.min[2] + extent.max[2]) / 2,
				(extent.min[3] + extent.max[3]) / 2
			)
		end

		if placement and extent then
			actor_zones[export] = placement.zone

			if props.StaticMesh and classify.actor(export, props) then
				add(placement.scenery_bounds, unpack(extent.min))
				add(placement.scenery_bounds, unpack(extent.max))
			end
		end
	end

	-- UE2 draws the sky from the sky camera wherever the viewer is, so its horizon is at the viewer's eyes
	local center = {
		(
			play.min[1] + play.max[1]
		) / 2,
		(
			play.min[2] + play.max[2]
		) / 2,
		starts > 0 and
		eye_height / starts or
		(
			play.min[3] + play.max[3]
		) / 2,
	}

	-- far enough that the scenery around the sky camera stands around the playable area
	for _, placement in pairs(placements) do
		local bounds = placement.scenery_bounds
		local origin = placement.origin
		local scale = 0

		if not is_empty(bounds) then
			for c = 1, 2 do
				local above, below = bounds.max[c] - origin[c], origin[c] - bounds.min[c]

				if above > 0 then scale = math.max(scale, (play.max[c] - center[c]) / above) end

				if below > 0 then scale = math.max(scale, (center[c] - play.min[c]) / below) end
			end
		end

		placement.scale = scale > 0 and math.max(1, scale * sky.MARGIN) or sky.DEFAULT_SCALE
		placement.center = center
	end

	return placements, actor_zones
end

local function matches(name, patterns)
	name = name:lower()

	for _, pattern in ipairs(patterns) do
		if name:find(pattern, 1, true) then return true end
	end

	return false
end

function sky.IsSkyNamed(name)
	return name:lower():find("sky", 1, true) ~= nil or
		matches(name, sky.ATMOSPHERE_PATTERNS)
end

-- the atmosphere of a sky zone (sky colour, clouds, stars, haze) is hidden and kept for backdrop.lua, everything else in
-- it is scenery that is placed (mountains, buildings, tree lines): cut out shapes stay scenery even when named after the
-- sky, soft alpha layers, glows (additive) and opaque sky paintings are atmosphere. The zone's outer walls are atmosphere too (model.lua).
function sky.IsAtmosphere(desc)
	if matches(desc.name, sky.ATMOSPHERE_PATTERNS) or desc.blending == "additive" then
		return true
	end

	if not desc.texture then return false end

	if ut_texture.GetStats(desc.texture.pkg, desc.texture.export).has_alpha then
		return not ut_texture.IsCutout(desc.texture.pkg, desc.texture.export)
	end

	return desc.name:lower():find("sky", 1, true) ~= nil
end

-- a polygon (flat x, y, z list) that lies on a face of the sky zone's own walls
function Placement:IsOnShell(positions, count)
	local bounds = self.shell_bounds

	if is_empty(bounds) then return false end

	for c = 1, 3 do
		for _, plane in ipairs{bounds.min[c], bounds.max[c]} do
			local on = true

			for i = 0, count - 1 do
				if math.abs(positions[i * 3 + c] - plane) > sky.SHELL_EPSILON then
					on = false

					break
				end
			end

			if on then return true end
		end
	end

	return false
end

function Placement:Transform(x, y, z)
	local o, c, s = self.origin, self.center, self.scale
	return (x - o[1]) * s + c[1], (y - o[2]) * s + c[2], (z - o[3]) * s + c[3]
end

-- an actor matrix from units.ActorTransform moved with the sky
function Placement:TransformMatrix(m)
	local s = self.scale
	local x, y, z = self:Transform(m[4][1], m[4][2], m[4][3])
	return {
		{m[1][1] * s, m[1][2] * s, m[1][3] * s},
		{m[2][1] * s, m[2][2] * s, m[2][3] * s},
		{m[3][1] * s, m[3][2] * s, m[3][3] * s},
		{x, y, z},
	}
end

return sky
