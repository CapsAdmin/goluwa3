local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local SphereShape = import("goluwa/physics/shapes/sphere.lua")
local CapsuleShape = import("goluwa/physics/shapes/capsule.lua")
local ConvexShape = import("goluwa/physics/shapes/convex.lua")
local MeshShape = import("goluwa/physics/shapes/mesh.lua")
local box_shape = BoxShape.New
local sphere_shape = SphereShape.New
local capsule_shape = CapsuleShape.New
local convex_shape = ConvexShape.New
local shapes = {}

local function get(config, name)
	if not config then return nil end

	local value = config[name]

	if value == nil then value = config[name:lower()] end

	return value
end

local function copy_table(tbl)
	local out = {}

	if not tbl then return out end

	for k, v in pairs(tbl) do
		out[k] = v
	end

	return out
end

local function is_material(value)
	return type(value) == "table" and value.Type == "render3d_material"
end

local function create_entity(config)
	local ent = Entity.New{Name = get(config, "Name") or "shape", Parent = get(config, "Parent")}
	local physics_no_collision = get(config, "PhysicsNoCollision")

	if physics_no_collision ~= nil then
		ent.PhysicsNoCollision = physics_no_collision
	end

	ent:AddComponent("transform")
	local position = get(config, "Position")
	local rotation = get(config, "Rotation")
	local scale = get(config, "Scale")

	if position then ent.transform:SetPosition(position) end

	if rotation then ent.transform:SetRotation(rotation) end

	if scale then ent.transform:SetScale(scale) end

	return ent
end

local function add_model(ent, polygon, material)
	if not polygon then return nil end

	if
		getmetatable(material) == nil and
		type(material) == "table" and
		not is_material(material)
	then
		material = Material.FromConfig(material)
	else
		material = Material.FromConfig(material)
	end

	if RENDER_3D then
		ent:AddComponent("visual")
		polygon:Upload()
		local primitive_entity = Entity.New{Name = (ent.Name or "shape") .. "_primitive", Parent = ent}
		primitive_entity:AddComponent("transform")
		local visual_primitive = primitive_entity:AddComponent("visual_primitive")
		visual_primitive:SetPolygon3D(polygon)
		visual_primitive:SetMaterial(material)
		ent.visual:BuildAABB()
	end

	return material
end

local function create_shape(config, prefab_name, inputs)
	local material = get(config, "Material")

	if not is_material(material) then
		inputs.Material = material
		material = nil
	end

	local ent = create_entity(config)
	ent:AddComponent("prefab", {Inputs = inputs, Path = prefab_name})

	if material then ent.model:SetMaterial(material) end

	return ent, ent.model.material
end

local function resolve_body_shape(config, default_shape, ...)
	local override = get(config, "CollisionShape")

	if override == nil then override = get(config, "Shape") end

	if override == nil then return default_shape(...) end

	if override == false then return nil end

	if type(override) == "function" then return override(...) end

	if override == "convex" then return convex_shape() end

	if override == "mesh" then return default_shape(...) end

	return override
end

local function add_rigid_body(ent, config, shape)
	if get(config, "Collision") == false then return nil end

	local rigid_body_config = get(config, "RigidBody")

	if rigid_body_config == false then return nil end

	local rigid_body = copy_table(rigid_body_config)

	if shape ~= nil and rigid_body.Shape == nil then rigid_body.Shape = shape end

	if next(rigid_body) == nil then return nil end

	return ent:AddComponent("rigid_body", rigid_body)
end

local function add_network(ent, config)
	local network = get(config, "Network")

	if network then
		ent:AddComponent("network", type(network) == "table" and network or nil)
	end
end

function shapes.Box(config)
	config = config or {}
	local size = get(config, "Size") or Vec3(1, 1, 1)
	local ent, material = create_shape(config, "box", {Size = size})
	local body = add_rigid_body(ent, config, resolve_body_shape(config, box_shape, size))
	add_network(ent, config)
	return ent, body, material
end

function shapes.Sphere(config)
	config = config or {}
	local radius = get(config, "Radius") or 0.5
	local ent, material = create_shape(config, "sphere", {Radius = radius})
	local body = add_rigid_body(ent, config, resolve_body_shape(config, sphere_shape, radius))
	add_network(ent, config)
	return ent, body, material
end

function shapes.Cone(config)
	config = config or {}
	local radius = get(config, "Radius") or 0.5
	local height = get(config, "Height") or 1
	local ent, material = create_shape(config, "cone", {Radius = radius, Height = height})
	add_network(ent, config)
	return ent, nil, material
end

function shapes.Capsule(config)
	config = config or {}
	local radius = get(config, "Radius") or 0.5
	local height = get(config, "Height") or radius * 2
	local ent, material = create_shape(
		config,
		"capsule",
		{
			Radius = radius,
			Height = math.max(height, radius * 2),
		}
	)
	local body = add_rigid_body(ent, config, resolve_body_shape(config, capsule_shape, radius, height))
	add_network(ent, config)
	return ent, body, material
end

function shapes.Polygon(config)
	config = config or {}
	local ent = create_entity(config)
	local polygon = get(config, "Polygon")

	if type(polygon) == "function" then
		local poly = Polygon3D.New()
		polygon = polygon(poly, config) or poly
	elseif polygon == nil then
		local builder = get(config, "BuildPolygon") or get(config, "CreatePolygon")
		local poly = Polygon3D.New()
		polygon = builder and (builder(poly, config) or poly) or poly
	end

	if get(config, "BuildBoundingBox") ~= false and polygon.BuildBoundingBox then
		polygon:BuildBoundingBox()
	end

	local material = add_model(ent, polygon, get(config, "Material"))
	local collision_shape = get(config, "CollisionShape")

	if collision_shape == nil or collision_shape == "mesh" then
		collision_shape = MeshShape.New(polygon)
	elseif collision_shape == "convex" then
		collision_shape = convex_shape()
	elseif type(collision_shape) == "function" then
		collision_shape = collision_shape(polygon, config)
	end

	local body = add_rigid_body(ent, config, collision_shape)
	return ent, body, material, polygon
end

return shapes
