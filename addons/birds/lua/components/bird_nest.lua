local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local render = RENDER_3D and import("goluwa/render/render.lua")
local META = objects.CreateTemplate("bird_nest")
-- found by where it is through goluwa/entities/spatial.lua
META.SpatialIndexed = true
META.Network = {
	Progress = {"number", 0.2, "reliable"},
	Eggs = {"number", 0.2, "reliable"},
	Mother = {"entity", 0.5, "reliable"},
}
META:StartStorable()
META:GetSet("Progress", 0)
META:GetSet("Eggs", 0)
META:EndStorable()
META:GetSet("Mother", NULL)
local sin, cos, pi, floor, sqrt = math.sin, math.cos, math.pi, math.floor, math.sqrt
-- where eggs lie in the cup, and how each is turned
local EGG_SPOTS = {{0.032, 0.018, 0.4}, {-0.036, 0.012, 2.3}, {0.002, -0.036, 4.2}}

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.eggs = {}
	self:AddGlobalEvent("Update")
end

-- the bird sits here, on the cup
function META:GetPosition()
	return self.Owner.transform:GetPosition()
end

local meshes, materials

local function smooth(e0, e1, x)
	local t = math.clamp((x - e0) / (e1 - e0), 0, 1)
	return t * t * (3 - 2 * t)
end

local function hash(x, y, seed)
	return (sin(x * 127.1 + y * 311.7 + seed * 74.7) * 43758.5453) % 1
end

-- a surface turned about the y axis from a profile of {radius, height} points, its v running along the profile
local function lathe(MeshBuilder, profile, sides)
	local builder = MeshBuilder.New()

	for i, point in ipairs(profile) do
		for j = 0, sides do
			local angle = j / sides * 2 * pi
			builder:Vertex(
				cos(angle) * point[1],
				point[2],
				sin(angle) * point[1],
				0,
				1,
				0,
				j / sides,
				(i - 1) / (#profile - 1)
			)
		end
	end

	for i = 0, #profile - 2 do
		for j = 0, sides - 1 do
			local p = i * (sides + 1) + j
			local q = p + sides + 1
			builder:Triangle(p, q, p + 1)
			builder:Triangle(p + 1, q, q + 1)
		end
	end

	builder:BuildNormals(0, 0)
	builder:WeldNormals(0)
	return builder:Build{static = true}
end

local function paint(size, painter)
	local Texture = import("goluwa/render/texture.lua")
	local buffer = ffi.new("uint8_t[?]", size * size * 4)

	for y = 0, size - 1 do
		for x = 0, size - 1 do
			local r, g, b = painter((x + 0.5) / size, (y + 0.5) / size)
			local index = (y * size + x) * 4
			buffer[index] = math.clamp(r, 0, 1) * 255
			buffer[index + 1] = math.clamp(g, 0, 1) * 255
			buffer[index + 2] = math.clamp(b, 0, 1) * 255
			buffer[index + 3] = 255
		end
	end

	return Texture.New{
		width = size,
		height = size,
		format = "r8g8b8a8_unorm",
		srgb = true,
		buffer = buffer,
		mip_map_levels = "auto",
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = "repeat",
			wrap_t = "clamp_to_edge",
		},
	}
end

local function get_assets()
	if meshes then return meshes, materials end

	local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
	local Material = import("goluwa/render3d/material/material.lua")
	-- the outside wall, over the rim and down into the cup: grass and twigs heaped in a ring
	meshes = {
		nest = lathe(
			MeshBuilder,
			{
				{0.25, 0},
				{0.26, 0.03},
				{0.24, 0.06},
				{0.2, 0.08},
				{0.15, 0.072},
				{0.11, 0.045},
				{0.06, 0.028},
				{0, 0.024},
			},
			28
		),
	}
	local egg = {}

	for i = 0, 10 do
		local t = i / 10 * pi
		local y = -cos(t)
		-- blunt at one end, pointed at the other
		egg[#egg + 1] = {sin(t) * 0.025 * (1 - 0.18 * math.max(y, 0)), y * 0.034}
	end

	meshes.egg = lathe(MeshBuilder, egg, 14)
	materials = {
		nest = Material.New{
			AlbedoTexture = paint(128, function(u, v)
				local strand = hash(floor(u * 90 + v * 14), floor(v * 6), 1)
				local fleck = hash(floor(u * 160), floor(v * 50), 2)
				local r, g, b = 0.52, 0.45, 0.32
				local t = strand * 0.5 + fleck * 0.25
				r, g, b = r * (0.55 + t), g * (0.55 + t), b * (0.5 + t)
				local cup = smooth(0.6, 0.95, v) * 0.35
				return r * (1 - cup), g * (1 - cup), b * (1 - cup)
			end),
			Roughness = 0.95,
			Metallic = 0,
		},
		egg = Material.New{
			AlbedoTexture = paint(64, function(u, v)
				local r, g, b = 0.5, 0.47, 0.33
				local cu, cv = floor(u * 9), floor(v * 7)
				local cell = hash(cu, cv, 3)
				local dx, dy = u * 9 - cu - 0.5, v * 7 - cv - 0.5
				local blot = smooth(0.38, 0.12, sqrt(dx * dx + dy * dy)) * (cell > 0.4 and 1 or 0)
				-- the blotches crowd toward the blunt end
				blot = blot * (0.4 + 0.6 * v)
				return r - 0.36 * blot, g - 0.34 * blot, b - 0.24 * blot
			end),
			Roughness = 0.6,
			Metallic = 0,
		},
	}
	return meshes, materials
end

local function create_part(parent, name, mesh, material)
	local part = Entity.New{Name = name, Parent = parent, Transient = true}
	part:AddComponent("transform")
	local visual = part:AddComponent("visual")
	visual:SetCullDistance(120)
	local primitive = Entity.New{Name = name .. "_mesh", Parent = part, Transient = true}
	primitive:AddComponent("transform")
	local visual_primitive = primitive:AddComponent("visual_primitive")
	visual_primitive:SetPolygon3D(mesh)
	visual_primitive:SetMaterial(material)
	visual:BuildAABB()
	return part
end

function META:UpdateVisual()
	local meshes, materials = get_assets()

	if not self.cup then
		self.cup = create_part(self.Owner, "nest", meshes.nest, materials.nest)
	end

	local grown = 0.35 + 0.65 * math.min(self.Progress, 1)
	self.cup.transform:SetScale(Vec3(grown, grown * (0.5 + 0.5 * math.min(self.Progress, 1)), grown))
	local eggs = self.eggs

	while #eggs < self.Eggs and #eggs < #EGG_SPOTS do
		local spot = EGG_SPOTS[#eggs + 1]
		local egg = create_part(self.Owner, "egg", meshes.egg, materials.egg)
		egg.transform:SetPosition(Vec3(spot[1], 0.042, spot[2]))
		-- lying on its side, pointed end in
		egg.transform:SetRotation(QuatFromAxis(spot[3], Vec3(0, 1, 0)) * QuatFromAxis(pi / 2, Vec3(0, 0, 1)))
		eggs[#eggs + 1] = egg
	end

	while #eggs > self.Eggs do
		eggs[#eggs]:Remove()
		eggs[#eggs] = nil
	end

	self.shown_progress, self.shown_eggs = self.Progress, self.Eggs
end

function META:OnUpdate(dt)
	if network.HasAuthority() and not self.Mother:IsValid() then
		self.Owner:Remove()
		return
	end

	if not RENDER_3D or not render.IsInitialized() then return end

	if self.shown_progress ~= self.Progress or self.shown_eggs ~= self.Eggs then
		self:UpdateVisual()
	end
end

return META:Register()
