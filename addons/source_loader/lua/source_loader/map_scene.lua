local startup = import("goluwa/startup.lua")
local vfs = import("goluwa/vfs.lua")
local tasks = import("goluwa/tasks.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local threads = import("goluwa/bindings/threads.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local scene = import("goluwa/entities/scene.lua")
local lights = import("lua/source_loader/lights.lua")
local surface_properties = import("lua/source_loader/surface_properties.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Vec4 = import("goluwa/structs/vec4.lua")
local units = import("goluwa/static_world/units.lua")
local static_geometry = import("goluwa/static_world/static_geometry.lua")
local world_pack = import("goluwa/static_world/world_pack.lua")
local decal_geometry = import("goluwa/static_world/decal_geometry.lua")
local bit = require("bit")
local map_scene = {}

function map_scene.GetFogVisibility(fog_end)
	return fog_end * units.meters * 10
end

local FOG_TINT_STRENGTH = 1
local LIGHT_INFO_KEYS = {
	"_light",
	"_lightHDR",
	"_lightscaleHDR",
	"_fifty_percent_distance",
	"_zero_percent_distance",
	"_constant_attn",
	"_linear_attn",
	"_quadratic_attn",
}
local PROP_MOTION_DYNAMIC = {
	prop_physics = true,
	prop_physics_multiplayer = true,
	prop_physics_override = true,
}
local PROP_MOTION_STATIC = {
	prop_dynamic = true,
	prop_dynamic_override = true,
	prop_static = true,
	static_entity = true,
}
local SOLID_VPHYSICS = 6
local SPAWNFLAG_MOTION_DISABLED = 8
local axis_x = Vec3(1, 0, 0)
local axis_y = Vec3(0, 1, 0)
local BLACKLISTED_MODEL_PREFIXES = {
	"models/lostcoast/effects/vollight_stainedglass.mdl",
	"models/effects/vol_light",
	"models/props/de_port/clouds",
	"models/props/de_port/clouds2",
}

local function is_blacklisted_decal(texname)
	texname = texname:lower()
	return (
			texname:starts_with("esther/") or
			texname:starts_with("models/esther/")
		) and
		texname:find("caustics", nil, true) ~= nil
end

local function is_blacklisted(path)
	path = path:lower()

	if path:starts_with("models/esther/") then
		if path:find("caustics", nil, true) then return true end

		if path:find("lightshaft", nil, true) then return true end
	end

	for _, prefix in ipairs(BLACKLISTED_MODEL_PREFIXES) do
		if path:starts_with(prefix) then return true end
	end

	return false
end

local function get_prop_motion_type(info)
	if info.model_size_mult then return nil end

	if PROP_MOTION_DYNAMIC[info.classname] then
		if bit.band(info.spawnflags or 0, SPAWNFLAG_MOTION_DISABLED) ~= 0 then
			return "static"
		end

		return "dynamic"
	end

	if
		PROP_MOTION_STATIC[info.classname] and
		(
			info.solid or
			SOLID_VPHYSICS
		) == SOLID_VPHYSICS
	then
		return "static"
	end

	return nil
end

local function get_transform(info, is_light)
	local rotation = Quat(0, 0, 0, 1)
	local angles = info.angles

	if is_light then
		rotation:SetAngles(
			Deg3(
				info.pitch or angles and angles.x or 0,
				angles and angles.y or 0,
				angles and angles.z or 0
			)
		)
	elseif angles then
		rotation = QuatFromAxis(math.rad(angles.y), axis_y) * QuatFromAxis(math.rad(-angles.x), axis_x) * QuatFromAxis(math.rad(-angles.z), Vec3(0, 0, 1))
	end

	return units.PositionToEngine(info.origin), rotation
end

local sun_priority = {light_environment = 3, env_sun = 2, env_skypaint = 1}

local function get_sun_direction(info)
	local x, y, z

	if info.classname == "env_skypaint" then
		local color = info.suncolor

		if color.r + color.g + color.b == 0 then return end

		x, y, z = info.sunnormal:match("(%S+)%s+(%S+)%s+(%S+)")
		x, y, z = tonumber(x), tonumber(y), tonumber(z)
	else
		-- the angles are the direction the light travels (shadow_control casts shadows the same way), its pitch is negative
		-- going down, so the sun is the opposite way horizontally
		local angles = info.angles
		local pitch = math.rad(info.pitch or angles and angles.x or 0)
		local yaw = math.rad(angles and angles.y or 0)
		x, y, z = -math.cos(pitch) * math.cos(yaw),
		-math.cos(pitch) * math.sin(yaw),
		-math.sin(pitch)
	end

	return Vec3(-y, z, -x):GetNormalized()
end

local function load_models(paths)
	local results = {}
	local pending = 0

	for path in pairs(paths) do
		pending = pending + 1

		model_loader.LoadModel(
			path,
			function(model)
				results[path] = model
				pending = pending - 1
			end,
			nil,
			function()
				results[path] = false
				pending = pending - 1
			end
		)
	end

	while pending > 0 do
		if tasks.IsEnabled() then
			tasks.Wait()
		else
			thread_pool.Update()
			threads.sleep(1)
		end
	end

	return results
end

local function clip_bounds(info)
	local box = info.sky_clip

	if not box then return nil end

	return {box.min_x, box.min_y, box.min_z, box.max_x, box.max_y, box.max_z}
end

function map_scene.Translate(data, map_name, map_path, offset)
	assert(
		tasks.GetActiveTask() or not tasks.IsEnabled(),
		"map_scene.Translate must run inside a task"
	)
	local records = {}
	local root_guid = "bsp:" .. map_name

	local function add(record)
		records[#records + 1] = record
		return record
	end

	startup.Begin("translate world geometry")
	local atmosphere = {OceanLevel = data.ocean_level - 2, Climate = {}}
	add{
		guid = root_guid,
		properties = {Name = map_name},
		components = {
			transform = {Position = offset and units.PositionToEngine(offset) or nil},
			static_world = {Pak = map_path},
		},
	}

	if not offset then
		add{guid = "atmosphere", components = {atmosphere_controller = atmosphere}}
	end

	local containers = {}
	local sub_groups = {}

	local function get_container(id)
		if not id then return root_guid end

		local guid = containers[id]

		if not guid then
			guid = root_guid .. "/visibility_group_" .. id
			containers[id] = guid
			add{
				guid = guid,
				parent = root_guid,
				properties = {Name = "visibility_group_" .. id},
				components = {
					transform = {},
					visibility_group = {Boxes = data.visibility.group_boxes[id]},
				},
			}
		end

		return guid
	end

	local function get_sub_group(container_guid, name)
		local guid = container_guid .. "/" .. name

		if not sub_groups[guid] then
			sub_groups[guid] = true
			add{
				guid = guid,
				parent = container_guid,
				properties = {Name = name},
				components = {transform = {}},
			}
		end

		return guid
	end

	for id = 1, data.visibility.group_count do
		get_container(id)
	end

	do
		local brushes, displacements, meshes = static_geometry.ExpandWorld(data.world)

		for index, record in ipairs(brushes) do
			static_geometry.UpdateBrushBounds(record)
			add{
				guid = root_guid .. ":brush:" .. index,
				parent = get_sub_group(get_container(record.group), "brushes"),
				properties = {Name = "brush " .. index},
				components = {
					transform = {Position = units.PositionToEngine((record.mins + record.maxs) / 2)},
					brush = {
						Sides = world_pack.PackSides(record.sides),
						Collide = record.collide or false,
					},
				},
			}

			if index % 200 == 0 then tasks.Wait() end
		end

		for index, record in ipairs(meshes) do
			add{
				guid = root_guid .. ":mesh:" .. index,
				parent = get_sub_group(get_container(record.group), "meshes"),
				properties = {Name = "mesh " .. index},
				components = {
					transform = {Position = units.PositionToEngine((record.mins + record.maxs) / 2)},
					static_mesh = {
						Vertices = world_pack.PackFloats(data.world.Meshes[index].Vertices),
						Material = "materials/" .. record.texname .. ".vmt",
						Collide = record.collide,
					},
				},
			}

			if index % 20 == 0 then tasks.Wait() end
		end

		for index, record in ipairs(displacements) do
			local corners = {}

			for i, corner in ipairs(record.corners) do
				corners[i * 3 - 2], corners[i * 3 - 1], corners[i * 3] = corner.x, corner.y, corner.z
			end

			add{
				guid = root_guid .. ":displacement:" .. index,
				parent = get_sub_group(get_container(record.group), "displacements"),
				properties = {Name = "displacement " .. index},
				components = {
					transform = {Position = units.PositionToEngine((record.mins + record.maxs) / 2)},
					displacement = {
						Corners = world_pack.PackFloats(corners),
						Positions = world_pack.PackFloats(data.world.Displacements[index].Positions),
						Alphas = world_pack.PackFloats(record.alphas),
						Material = "materials/" .. record.texname .. ".vmt",
						Vecs = record.vecs,
					},
				},
			}

			if index % 50 == 0 then tasks.Wait() end
		end
	end

	startup.End("translate world geometry")
	startup.Begin("translate classify entities")
	local weather = import("goluwa/render3d/weather/weather.lua")
	local best_sun_priority = 0
	local entries = {}
	local physics_models = {}
	local handled = {}

	for index, info in pairs(data.entities) do
		if info.dropped then goto continue end

		if info.skyname then
			handled[info.classname] = (handled[info.classname] or 0) + 1
		elseif
			info.origin and
			(
				info.classname:find("^info_player_") or
				info.classname == "gmod_player_start"
			)
		then
			handled[info.classname] = (handled[info.classname] or 0) + 1
			entries[#entries + 1] = {kind = "spawn", info = info, index = index}
		elseif
			info.classname == "env_sun" or
			info.classname == "env_skypaint" or
			info.classname:find("light_environment")
		then
			handled[info.classname] = (handled[info.classname] or 0) + 1
			local priority = sun_priority[info.classname] or sun_priority.light_environment

			if priority > best_sun_priority then
				local direction = get_sun_direction(info)

				if direction then
					best_sun_priority = priority
					atmosphere.SunRotation = weather.GetSunRotationFromDirection(direction)
				end
			end
		elseif info.classname:lower():find("light") and (info._lightHDR or info._light) then
			handled[info.classname] = (handled[info.classname] or 0) + 1
			entries[#entries + 1] = {kind = "light", info = info, index = index}
		elseif info.classname == "func_reflective_glass" then
			handled[info.classname] = (handled[info.classname] or 0) + 1
			entries[#entries + 1] = {kind = "mirror", info = info, index = index}
		elseif info.classname == "env_fog_controller" then
			if
				bit.band(tonumber(info.spawnflags) or 0, 1) ~= 0 and
				tonumber(info.fogenable) == 1
			then
				local color = info.fogcolor
				atmosphere.Climate.ground_fog_visibility = map_scene.GetFogVisibility(info.fogend)
				atmosphere.FogColor = Vec3(color.r ^ 2.2, color.g ^ 2.2, color.b ^ 2.2) / math.max(color.r, color.g, color.b, 1e-4) ^ 2.2 * FOG_TINT_STRENGTH
			end
		end

		if
			info.origin and
			info.angles and
			info.model and
			info.model:sub(1, 1) ~= "*" and
			not info.dropped and
			not info.classname:lower():find("npc")
			and
			info.classname ~= "env_sprite"
		then
			local model_path = vfs.FindMixedCasePath(info.model)

			if model_path and not is_blacklisted(model_path) then
				handled[info.classname] = (handled[info.classname] or 0) + 1
				local motion_type = get_prop_motion_type(info)

				if motion_type then physics_models[model_path] = true end

				entries[#entries + 1] = {
					kind = "prop",
					info = info,
					index = index,
					model_path = model_path,
					motion_type = motion_type,
				}
			else
				wlog(
					"cannot spawn entity of class " .. tostring(info.classname) .. " because model file " .. tostring(info.model) .. " does not exist"
				)
			end
		end

		::continue::
	end

	startup.End("translate classify entities")
	startup.Begin("load physics models")
	local models = load_models(physics_models)
	startup.End("load physics models")
	startup.Begin("translate entities")

	for entry_index, entry in ipairs(entries) do
		local info = entry.info
		local guid = root_guid .. ":ent:" .. entry.index

		if entry.kind == "light" then
			local container = get_sub_group(get_container(info.visibility_group), "lights")
			local position, rotation = get_transform(info, true)
			local is_spot = info.classname == "light_spot"
			local light = {Color = lights.Convert(info).color}

			if is_spot then
				local inner_cone = math.clamp((tonumber(info._inner_cone) or 0) > 0 and info._inner_cone or 10, 0, 180)
				local outer_cone = math.clamp((tonumber(info._cone) or 0) > 0 and info._cone or inner_cone, inner_cone, 180)
				local exponent = tonumber(info._exponent) or 0

				if exponent > 1 then
					local mid = math.deg(math.acos(exponent / (exponent + 1)))
					inner_cone = math.min(inner_cone, mid * 0.5)
					outer_cone = math.max(math.min(outer_cone, mid * 1.5), inner_cone)
				end

				light.InnerCone = inner_cone
				light.OuterCone = outer_cone
			end

			local light_info = {}

			for _, key in ipairs(LIGHT_INFO_KEYS) do
				light_info[key] = info[key] or nil
			end

			add{
				guid = guid,
				parent = container,
				properties = {Name = info.classname},
				components = {
					transform = {Position = position, Rotation = rotation},
					[is_spot and "light_spot" or "light_point"] = light,
					source_light = {Info = light_info},
				},
			}
		elseif entry.kind == "mirror" then
			local position, rotation = get_transform(info)
			add{
				guid = guid,
				parent = get_sub_group(get_container(info.visibility_group), info.classname),
				properties = {Name = "mirror"},
				components = {
					transform = {
						Position = position + rotation:VecMul(units.PositionToEngine(info.brush_center)),
						Rotation = rotation,
					},
					prefab = {
						Path = "box",
						Inputs = {
							Size = Vec3(info.brush_size.y, info.brush_size.z, info.brush_size.x) * units.meters,
							Material = {Color = Color(1, 1, 1, 1), MetallicMultiplier = 1, RoughnessMultiplier = 0},
						},
					},
				},
			}
		elseif entry.kind == "spawn" then
			local group = info.classname:gsub("^info_player_", ""):gsub("^gmod_player_", "")

			if info.teamnum then group = group .. "_" .. info.teamnum end

			add{
				guid = guid,
				parent = get_sub_group(get_container(info.visibility_group), "spawns"),
				properties = {Name = info.classname},
				components = {
					transform = {
						Position = units.PositionToEngine(info.origin),
						Rotation = QuatFromAxis(math.rad(info.angles and info.angles.y or 0), axis_y),
					},
					spawn_point = {Group = group},
				},
			}
		else
			local container = get_sub_group(get_container(info.visibility_group), info.classname)
			local model = entry.motion_type and models[entry.model_path]
			local physics = model and model.physics
			local position, rotation = get_transform(info)

			if entry.motion_type and physics then
				local center_of_mass = physics.center_of_mass
				local surface = surface_properties.Get(physics.surface_property or "default")
				local mass = physics.mass

				if entry.motion_type == "dynamic" and (info.massscale or 0) > 0 then
					mass = mass * info.massscale
				end

				add{
					guid = guid,
					parent = container,
					properties = {Name = "prop"},
					components = {
						transform = {Position = position + rotation:VecMul(center_of_mass), Rotation = rotation},
						network = SERVER and {} or nil,
						rigid_body = {
							ShapeModelPath = entry.model_path,
							RequireShapeModel = true,
							MotionType = entry.motion_type,
							Mass = mass,
							Inertia = physics.inertia,
							AutomaticMass = false,
							Friction = surface.friction,
							Restitution = surface.elasticity,
							FrictionCombineMode = "multiply",
							RestitutionCombineMode = "multiply",
							LinearDamping = physics.damping,
							AirLinearDamping = physics.damping,
							AngularDamping = physics.rotation_damping,
							AirAngularDamping = physics.rotation_damping,
						},
					},
				}
				add{
					guid = guid .. ":visual",
					parent = guid,
					properties = {Name = "prop_visual"},
					components = {
						transform = {Position = center_of_mass * -1},
						visual = {ModelPath = entry.model_path, Skin = info.skin, ClipBounds = clip_bounds(info)},
						animator = model.skeleton and {Playing = false} or nil,
					},
				}
			elseif entry.motion_type then
				add{
					guid = guid,
					parent = container,
					properties = {Name = "prop"},
					components = {
						transform = {Position = position, Rotation = rotation},
						network = SERVER and {} or nil,
						visual = {ModelPath = entry.model_path, Skin = info.skin},
					},
				}
			else
				add{
					guid = guid,
					parent = container,
					properties = {Name = "prop"},
					components = {
						transform = {
							Position = position,
							Rotation = rotation,
							Size = info.model_size_mult,
						},
						visual = {ModelPath = entry.model_path, Skin = info.skin, ClipBounds = clip_bounds(info)},
					},
				}
			end
		end

		if entry_index % 50 == 0 then tasks.Wait() end
	end

	startup.End("translate entities")
	startup.Begin("translate decals and water")

	for index, decal in ipairs(data.decals) do
		if is_blacklisted_decal(decal.Texname) then goto continue end

		local frame

		if decal.Mode == "overlay" then
			frame = Vec4(decal.UVPoints[1], decal.UVPoints[2], decal.UVPoints[7], decal.UVPoints[5])
		else
			frame = Vec4(-decal.Size[1] / 2, -decal.Size[2] / 2, decal.Size[1] / 2, decal.Size[2] / 2)
		end

		add{
			guid = root_guid .. ":decal:" .. index,
			parent = get_sub_group(get_container(decal.Group > 0 and decal.Group or nil), "decals"),
			properties = {Name = decal.Texname},
			components = {
				transform = {
					Position = units.PositionToEngine(decal.Origin),
					Rotation = decal_geometry.AxesToRotation(decal_geometry.GetInitialAxes(decal, data.world)),
				},
				decal = {
					Material = "materials/" .. decal.Texname .. ".vmt",
					Frame = frame,
					URange = decal.URange and Vec2(decal.URange[1], decal.URange[2]) or Vec2(0, 1),
					VRange = decal.VRange and Vec2(decal.VRange[1], decal.VRange[2]) or Vec2(0, 1),
				},
			},
		}

		::continue::
	end

	for index, info in ipairs(data.water_volumes or {}) do
		local container = get_sub_group(get_container(info.visibility_group), "water")
		add{
			guid = root_guid .. ":water:" .. index,
			parent = container,
			properties = {Name = info.texname},
			components = {
				transform = {Position = info.position},
				water_volume = {
					Size = info.size,
					Open = true,
					Medium = info.medium,
					WaveHeight = info.slime and 0 or 0.04,
					WaveLength = 1.2,
					Roughness = info.slime and 0.06 or 0.02,
					Foam = info.slime and 0.1 or 0.25,
				},
			},
		}
	end

	startup.End("translate decals and water")
	handled.water = data.water_volumes and #data.water_volumes or nil
	logn("translated ", #records, " bsp records")

	for classname, count in pairs(handled) do
		logn("  ", classname, ": ", count)
	end

	return {version = scene.Version, entities = records}
end

return map_scene
