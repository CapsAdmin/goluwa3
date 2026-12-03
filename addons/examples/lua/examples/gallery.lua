local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shape_meshes = import("goluwa/render3d/model/shapes.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local ShadowMap = import("goluwa/render3d/shadows/map.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local players = import("goluwa/network/players.lua")
local saved_views = import("lua/saved_views.lua")
local gallery = {active = {}}
local LABEL_DISTANCE = 30
local static_body = {MotionType = "static", Friction = 0.8, Restitution = 0}
gallery.static_body = static_body

function gallery.Material(color, roughness, metallic)
	return Material.FromConfig{Color = color, Roughness = roughness, Metallic = metallic or 0}
end

function gallery.Emissive(color, strength)
	return Material.FromConfig{
		Color = color,
		Roughness = 0.8,
		Metallic = 0,
		AlbedoAlphaIsEmissive = true,
		EmissiveMultiplier = Color(1, 1, 1, strength),
	}
end

gallery.materials = {
	white = gallery.Material(Color(0.8, 0.8, 0.8, 1), 0.9),
	grey = gallery.Material(Color(0.4, 0.4, 0.4, 1), 0.9),
	red = gallery.Material(Color(0.75, 0.08, 0.05, 1), 0.9),
	green = gallery.Material(Color(0.08, 0.6, 0.1, 1), 0.9),
	blue = gallery.Material(Color(0.1, 0.25, 0.8, 1), 0.7),
	yellow = gallery.Material(Color(0.9, 0.75, 0.15, 1), 0.7),
	magenta = gallery.Material(Color(0.7, 0.1, 0.6, 1), 0.9),
	orange = gallery.Material(Color(0.9, 0.4, 0.05, 1), 0.9),
	cyan = gallery.Material(Color(0.05, 0.6, 0.65, 1), 0.9),
	chrome = gallery.Material(Color(0.95, 0.95, 0.95, 1), 0.02, 1),
}
gallery.colors = {
	warm = Color(1, 0.85, 0.65, 1),
	neutral = Color(1, 0.95, 0.9, 1),
	cool = Color(0.75, 0.85, 1, 1),
}
local Segment = {}
Segment.__index = Segment

function Segment:Name(suffix)
	return self.name .. "_" .. suffix
end

function Segment:Entity(suffix, position)
	local ent = Entity.New{Name = self:Name(suffix), Parent = self.root}
	ent:AddComponent("transform")

	if position then ent.transform:SetPosition(position) end

	return ent
end

function Segment:Box(suffix, position, size, material, rotation)
	return shapes.Box{
		Name = self:Name(suffix),
		Parent = self.root,
		Position = position,
		Rotation = rotation,
		Size = size,
		Material = material,
		RigidBody = static_body,
	}
end

function Segment:Sphere(suffix, position, radius, material)
	return shapes.Sphere{
		Name = self:Name(suffix),
		Parent = self.root,
		Position = position,
		Radius = radius,
		Material = material,
		RigidBody = static_body,
	}
end

function Segment:Plane(suffix, position, normal, size_x, size_y, material, subdivisions)
	return shapes.Polygon{
		Name = self:Name(suffix),
		Parent = self.root,
		Material = material,
		RigidBody = static_body,
		Polygon = function(poly)
			if subdivisions then
				shape_meshes.BuildPlane(poly, position, normal, size_x, size_y, 1, subdivisions, subdivisions)
			else
				shape_meshes.BuildPlane(poly, position, normal, size_x, size_y)
			end
		end,
	}
end

function Segment:Shape(kind, config)
	config.Name = self:Name(config.Name)
	config.Parent = self.root
	return shapes[kind](config)
end

function Segment:Room(w, h, d, material)
	local t, door_w, door_h = 0.4, 1.6, 2.4
	local side = (w - door_w) / 2
	self:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), material)
	self:Box("roof", Vec3(0, h, 0), Vec3(w, t, d), material)
	self:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), material)
	self:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), material)
	self:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), material)
	self:Box("front_left", Vec3(-w / 2 + side / 2, h / 2, d / 2), Vec3(side, h, t), material)
	self:Box("front_right", Vec3(w / 2 - side / 2, h / 2, d / 2), Vec3(side, h, t), material)
	self:Box(
		"front_top",
		Vec3(0, (h + door_h) / 2, d / 2),
		Vec3(door_w, h - door_h, t),
		material
	)
end

function Segment:Light(kind, suffix, position, rotation, color, lumen, range)
	local ent = self:Entity(suffix, position)

	if rotation then ent.transform:SetRotation(rotation) end

	local light = ent:AddComponent(kind)
	light:SetColor(color)
	light:SetLumen(lumen)
	light:SetRange(range)
	light:SetOcclusionMap(false)
	ShadowMap.New{
		mode = "point",
		light = ent,
		size = Vec2() + 512,
		near_plane = 0.05,
		far_plane = range,
	}
	return light
end

function Segment:PointLight(suffix, position, color, lumen, range)
	return self:Light("light_point", suffix, position, nil, color, lumen, range)
end

function Segment:SpotLight(suffix, position, pitch, yaw, color, lumen, range, inner, outer)
	local light = self:Light("light_spot", suffix, position, QuatDeg3(pitch, yaw, 0), color, lumen, range)
	light:SetInnerCone(inner)
	light:SetOuterCone(outer)
	return light
end

function Segment:Station(suffix, position, lines)
	list.insert(
		self.gallery.stations,
		{
			name = self.name .. "/" .. suffix,
			segment = self,
			position = self.origin + position,
			title = self.title,
			lines = lines,
		}
	)
end

function Segment:IsCurrent()
	local anchor = saved_views.FindAnchor(render3d.GetCamera():GetPosition())
	return anchor ~= nil and anchor.name == self.name
end

function Segment:DrawHUD(suffix, callback)
	local id = self:Name(suffix)

	event.AddListener("DrawHUD", id, function()
		if self:IsCurrent() then callback() end
	end)

	list.insert(self.gallery.root.gallery_listeners, {"DrawHUD", id})
end

function Segment:Update(suffix, callback)
	local id = self:Name(suffix)
	event.AddListener("Update", id, callback)
	list.insert(self.gallery.root.gallery_listeners, {"Update", id})
end

local function remove_listeners(root)
	for _, listener in ipairs(root.gallery_listeners or {}) do
		event.RemoveListener(listener[1], listener[2])
	end

	root.gallery_listeners = {}
end

local function parse_filter()
	local str = os.getenv("GALLERY_SEGMENT")

	if not str or str == "" then return end

	local filter = {}

	for name in str:gmatch("[^,%s]+") do
		filter[name] = true
	end

	return filter
end

function gallery.Build(config)
	local name = config.name
	local root = Entity.World:Ensure{Key = "gallery_" .. name, Name = "gallery_" .. name}
	remove_listeners(root)
	root:RemoveChildren()
	local self = {
		name = name,
		root = root,
		segments = {},
		stations = {},
	}
	gallery.active[name] = self
	local filter = parse_filter()
	local gap = config.gap or 24
	local row_z = 0
	local min_x, max_x, min_z = 0, 0, 0

	for _, row in ipairs(config.rows) do
		local cursor = 0
		local row_depth = 0

		for _, segment_name in ipairs(row) do
			if not filter or filter[segment_name] then
				local def = import(config.directory .. segment_name .. ".lua")
				local size = def.size
				local center = def.center or Vec3(0, 0, 0)
				local origin = Vec3(cursor + size.x / 2 - center.x, 0, row_z - size.z / 2 - center.z)
				local segment_root = Entity.New{Name = segment_name, Parent = root}
				segment_root:AddComponent("transform"):SetPosition(origin)
				local segment = setmetatable(
					{
						name = segment_name,
						title = def.title,
						lines = def.lines or {},
						size = size,
						center = center,
						origin = origin,
						root = segment_root,
						gallery = self,
					},
					Segment
				)
				list.insert(self.segments, segment)
				segment:Station("entrance", center + Vec3(0, 0, size.z / 2 + 2), segment.lines)
				def.build(segment)
				cursor = cursor + size.x + gap
				row_depth = math.max(row_depth, size.z)
				max_x = math.max(max_x, cursor - gap)
			end
		end

		if row_depth > 0 then
			min_z = row_z - row_depth
			row_z = min_z - gap
		end
	end

	if config.ground then
		local margin = gap
		shapes.Box{
			Name = name .. "_ground",
			Parent = root,
			Position = Vec3((min_x + max_x) / 2, -1, min_z / 2),
			Size = Vec3(max_x - min_x + margin * 2, 2, -min_z + margin * 2),
			Material = config.ground,
			RigidBody = static_body,
		}
	end

	local anchors = {}

	for i, segment in ipairs(self.segments) do
		local center = segment.origin + segment.center
		local half = segment.size / 2 + Vec3(gap / 2, 0, gap / 2)
		anchors[i] = {
			name = segment.name,
			origin = segment.origin,
			min = center - half,
			max = center + half,
		}
	end

	saved_views.SetAnchors(anchors)

	do
		local first = self.stations[1]

		if first then
			local cam = render3d.GetCamera()
			cam:SetPosition(first.position + Vec3(0, 3, 6))
			cam:SetAngles(Deg3(-8, 0, 0))
			local rig = Entity.World:GetKeyed("player_camera_rig")

			if rig and rig:IsValid() then
				rig.character_movement:SetEyePosition(cam:GetPosition())
				rig.player_input:SyncFromCamera(cam)
			end
		end
	end

	event.AddListener("Update", "gallery_labels", function()
		if render2d.IsHudHidden() then return end

		local position = render3d.GetCamera():GetPosition()

		for _, active in pairs(gallery.active) do
			for _, entry in ipairs(active.stations) do
				if (entry.position - position):GetLength() < LABEL_DISTANCE then
					local lines = {entry.title}

					for _, line in ipairs(entry.lines) do
						lines[#lines + 1] = line
					end

					debug_draw.DrawText{
						id = "gallery_" .. entry.name,
						position = entry.position + Vec3(0, 2.2, 0),
						lines = lines,
						time = 0.2,
						padding = 6,
						line_gap = 2,
						background_alpha = 0.66,
						title_color = Color(0.7, 0.9, 1, 1),
						text_color = Color(0.9, 0.9, 0.94, 1),
					}
				end
			end
		end
	end)

	event.AddListener("DrawHUD", "gallery_overlay", function()
		local anchor = saved_views.FindAnchor(render3d.GetCamera():GetPosition())

		if not anchor then return end

		debug_draw.DrawTextBlock(
			{
				anchor.name,
				"gallery.Goto(\"segment\") or gallery.Goto(\"segment/station\")",
			},
			render2d.GetSize() - 420,
			16,
			{
				padding = 8,
				line_gap = 3,
				background_alpha = 0.7,
				title_color = Color(0.7, 0.9, 1, 1),
				text_color = Color(0.9, 0.9, 0.94, 1),
			}
		)
	end)

	_G.gallery = gallery
	return self
end

function gallery.Find(name)
	if not name:find("/", nil, true) then name = name .. "/entrance" end

	for _, active in pairs(gallery.active) do
		for _, entry in ipairs(active.stations) do
			if entry.name == name then return entry end
		end
	end

	error("unknown gallery station " .. name, 2)
end

function gallery.GetSegment(name)
	return gallery.Find(name).segment
end

function gallery.Goto(name)
	local entry = gallery.Find(name)
	players.GetLocal().character_movement:TeleportTo(entry.position)
	return entry
end

return gallery
