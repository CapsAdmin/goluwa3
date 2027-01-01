local ffi = require("ffi")
local file_source = import("goluwa/filesystem/file_source.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local MeshShape = import("goluwa/physics/shapes/mesh.lua")
local SphereShape = import("goluwa/physics/shapes/sphere.lua")
local convex_hull = import("goluwa/physics/convex_hull.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local resource = import("lua/source_loader/source2/resource.lua")
local surface_properties = import("lua/source_loader/source2/surface_properties.lua")
local units = import("goluwa/static_world/units.lua")
local vphys = {}
local SCALE = units.meters
local CHUNK_SIZE = 6
local f32_ptr_t = ffi.typeof("const float *")
local i32_ptr_t = ffi.typeof("const int32_t *")
local f64_ptr_t = ffi.typeof("const double *")
local f64_array_t = ffi.typeof("double[?]")
local DIRECTIONS = {}

for x = -1, 1 do
	for y = -1, 1 do
		for z = -1, 1 do
			if x ~= 0 or y ~= 0 or z ~= 0 then
				DIRECTIONS[#DIRECTIONS + 1] = Vec3(x, y, z):GetNormalized()
			end
		end
	end
end

local function to_engine(x, y, z, pose)
	if pose then
		x, y, z = pose[1] * x + pose[2] * y + pose[3] * z + pose[4],
		pose[5] * x + pose[6] * y + pose[7] * z + pose[8],
		pose[9] * x + pose[10] * y + pose[11] * z + pose[12]
	end

	return Vec3(-y * SCALE, z * SCALE, -x * SCALE)
end

local function get_part_pose(data, part_index)
	local poses = data.m_bindPose
	local pose = poses and poses[#poses == #data.m_parts and part_index or 1]

	if not pose or #pose < 12 then return nil end

	if
		pose[1] == 1 and
		pose[2] == 0 and
		pose[3] == 0 and
		pose[4] == 0 and
		pose[5] == 0 and
		pose[6] == 1 and
		pose[7] == 0 and
		pose[8] == 0 and
		pose[9] == 0 and
		pose[10] == 0 and
		pose[11] == 1 and
		pose[12] == 0
	then
		return nil
	end

	return pose
end

local function add_mesh(children, mesh, pose)
	if type(mesh.m_Triangles) ~= "string" then return end

	local vertices = ffi.cast(f32_ptr_t, mesh.m_Vertices)
	local triangles = ffi.cast(i32_ptr_t, mesh.m_Triangles)
	local chunks = {}

	for t = 0, #mesh.m_Triangles / 12 - 1 do
		local a, b, c = triangles[t * 3], triangles[t * 3 + 1], triangles[t * 3 + 2]
		local center = to_engine(
			(vertices[a * 3] + vertices[b * 3] + vertices[c * 3]) / 3,
			(vertices[a * 3 + 1] + vertices[b * 3 + 1] + vertices[c * 3 + 1]) / 3,
			(vertices[a * 3 + 2] + vertices[b * 3 + 2] + vertices[c * 3 + 2]) / 3,
			pose
		)
		local ex, ey, ez = center.x, center.y, center.z
		local key = math.floor(ex / CHUNK_SIZE) .. ":" .. math.floor(ey / CHUNK_SIZE) .. ":" .. math.floor(ez / CHUNK_SIZE)
		local chunk = chunks[key]

		if not chunk then
			chunk = {vertices = {}, indices = {}, remap = {}}
			chunks[key] = chunk
		end

		for corner = 0, 2 do
			local source_index = triangles[t * 3 + corner]
			local index = chunk.remap[source_index]
			local out = chunk.vertices

			if not index then
				index = #out / 3
				chunk.remap[source_index] = index
				local point = to_engine(
					vertices[source_index * 3],
					vertices[source_index * 3 + 1],
					vertices[source_index * 3 + 2],
					pose
				)
				out[#out + 1] = point.x
				out[#out + 1] = point.y
				out[#out + 1] = point.z
			end

			chunk.indices[#chunk.indices + 1] = index
		end
	end

	for _, chunk in pairs(chunks) do
		children[#children + 1] = {
			vertices = ffi.string(f64_array_t(#chunk.vertices, chunk.vertices), #chunk.vertices * 8),
			indices = chunk.indices,
		}
	end
end

local function add_surface(packed, hashes, index, weight)
	packed.surfaces[#packed.surfaces + 1] = {hashes[index + 1], weight}
end

-- Any thread can pack physics data to plain data. Of its hulls it only has the points until they are built
function vphys.NewPacked()
	return {children = {}, surfaces = {}, mass = 0, linear_damping = 0, angular_damping = 0}
end

function vphys.Pack(packed, data)
	local children = packed.children
	local hashes = data.m_surfacePropertyHashes

	for part_index, part in ipairs(data.m_parts) do
		local shape = part.m_rnShape
		local pose = get_part_pose(data, part_index)
		packed.mass = packed.mass + part.m_flMass
		packed.linear_damping = packed.linear_damping + part.m_flLinearDamping * part.m_flMass
		packed.angular_damping = packed.angular_damping + part.m_flAngularDamping * part.m_flMass

		for _, mesh in ipairs(shape.m_meshes) do
			add_mesh(children, mesh.m_Mesh, pose)
			local materials = mesh.m_Mesh.m_Materials

			if materials[1] then
				local counts = {}

				for i = 1, #materials do
					counts[materials[i]] = (counts[materials[i]] or 0) + 1
				end

				for index, count in pairs(counts) do
					add_surface(packed, hashes, index, count)
				end
			else
				add_surface(packed, hashes, mesh.m_nSurfacePropertyIndex, #mesh.m_Mesh.m_Triangles / 12)
			end
		end

		for _, hull in ipairs(shape.m_hulls) do
			add_surface(packed, hashes, hull.m_nSurfacePropertyIndex, 1)
			local points = {}

			for _, v in ipairs(hull.m_Hull.m_Vertices) do
				local point = to_engine(v[1], v[2], v[3], pose)
				points[#points + 1] = point.x
				points[#points + 1] = point.y
				points[#points + 1] = point.z
			end

			children[#children + 1] = {points = points}
		end

		for _, sphere in ipairs(shape.m_spheres) do
			add_surface(packed, hashes, sphere.m_nSurfacePropertyIndex, 1)
			local c = sphere.m_Sphere.m_vCenter
			local center = to_engine(c[1], c[2], c[3], pose)
			children[#children + 1] = {
				radius = sphere.m_Sphere.m_flRadius * SCALE,
				center = {center.x, center.y, center.z},
			}
		end

		for _, capsule in ipairs(shape.m_capsules) do
			add_surface(packed, hashes, capsule.m_nSurfacePropertyIndex, 1)
			local a, b = capsule.m_Capsule.m_vCenter[1], capsule.m_Capsule.m_vCenter[2]
			local from, to = to_engine(a[1], a[2], a[3], pose), to_engine(b[1], b[2], b[3], pose)
			children[#children + 1] = {
				radius = capsule.m_Capsule.m_flRadius * SCALE,
				from = {from.x, from.y, from.z},
				to = {to.x, to.y, to.z},
			}
		end
	end

	return packed
end

local function get_unbuilt_hulls(packed)
	local hulls = {}

	for _, child in ipairs(packed.children) do
		if child.points then hulls[#hulls + 1] = child end
	end

	return hulls
end

-- hull and center stay nil for points that are flat
function vphys.BuildHulls(hulls)
	for _, child in ipairs(hulls) do
		local vertices = {}
		local points = child.points

		for i = 1, #points, 3 do
			vertices[#vertices + 1] = {pos = {x = points[i], y = points[i + 1], z = points[i + 2]}}
		end

		child.points = nil
		local built = convex_hull.FromPolygon3D({Vertices = vertices})

		if built then
			child.hull = convex_hull.Serialize(built.ConvexHull)
			child.center = {built.Position.x, built.Position.y, built.Position.z}
		end
	end

	return hulls
end

function vphys.PackBuilt(list)
	local packed = vphys.NewPacked()

	for _, data in ipairs(list) do
		vphys.Pack(packed, data)
	end

	vphys.BuildHulls(get_unbuilt_hulls(packed))
	return packed
end

-- the engine has one material per body, so the surfaces of all shapes are averaged by triangle (a hull counts as one)
local function get_body_properties(packed)
	local weight, friction, elasticity, density = 0, 0, 0, 0

	for _, entry in ipairs(packed.surfaces) do
		local surface = surface_properties.GetByHash(entry[1])
		weight = weight + entry[2]
		friction = friction + surface.friction * entry[2]
		elasticity = elasticity + surface.elasticity * entry[2]
		density = density + surface.density * entry[2]
	end

	if weight == 0 then return nil end

	local properties = {
		Friction = friction / weight,
		Restitution = elasticity / weight,
		FrictionCombineMode = "multiply",
		RestitutionCombineMode = "multiply",
	}

	if packed.mass == 0 then
		properties.Density = density / weight
	else
		properties.Mass = packed.mass
		properties.AutomaticMass = false
		properties.LinearDamping = packed.linear_damping / packed.mass
		properties.AirLinearDamping = properties.LinearDamping
		properties.AngularDamping = packed.angular_damping / packed.mass
		properties.AirAngularDamping = properties.AngularDamping
	end

	return properties
end

local capsule_hulls = {}

local function get_capsule(half, radius)
	local key = string.format("%.4f:%.4f:%.4f:%.4f", half.x, half.y, half.z, radius)
	local cached = capsule_hulls[key]

	if not cached then
		local vertices = {}

		for _, end_point in ipairs{half, half * -1} do
			for _, direction in ipairs(DIRECTIONS) do
				vertices[#vertices + 1] = {pos = end_point + direction * radius}
			end
		end

		cached = convex_hull.FromPolygon3D({Vertices = vertices})
		capsule_hulls[key] = cached
	end

	return cached
end

-- what a model has as physics
function vphys.Unpack(packed)
	local children = {}

	for _, child in ipairs(packed.children) do
		if child.vertices then
			local numbers = ffi.cast(f64_ptr_t, child.vertices)
			local vertices = {}

			for i = 1, #child.vertices / 24 do
				vertices[i] = Vec3(numbers[i * 3 - 3], numbers[i * 3 - 2], numbers[i * 3 - 1])
			end

			children[#children + 1] = {Shape = MeshShape.New{Vertices = vertices, indices = child.indices}}
		elseif child.hull then
			children[#children + 1] = {
				ConvexHull = convex_hull.Deserialize(child.hull),
				Position = Vec3(unpack(child.center)),
			}
		elseif child.from then
			local from, to = Vec3(unpack(child.from)), Vec3(unpack(child.to))
			local capsule = get_capsule((to - from) * 0.5, child.radius)

			if capsule.ConvexHull then
				children[#children + 1] = {
					ConvexHull = capsule.ConvexHull,
					Position = capsule.Position + (from + to) * 0.5,
				}
			end
		elseif child.radius then
			children[#children + 1] = {Shape = SphereShape.New(child.radius), Position = Vec3(unpack(child.center))}
		end
	end

	return {children = children, body = get_body_properties(packed)}
end

do
	local HULL_JOB = [=[return import("lua/source_loader/source2/vphys.lua").BuildHulls(...)]=]
	local decoder = {
		job_reads_files = true,
		job = [=[
			local vphys = import("lua/source_loader/source2/vphys.lua")
			local resource = import("lua/source_loader/source2/resource.lua")
			local str = import("goluwa/filesystem/file_source.lua").Read(...)
			return vphys.Pack(vphys.NewPacked(), resource.ReadKV3(resource.Parse(str)))
		]=],
	}
	vphys.Decoder = decoder

	function decoder.Gather(path, full_path)
		local source = file_source.Get(full_path)
		return source, source.size
	end

	-- the world has too many hulls for one worker
	function decoder.Continue(source, packed)
		local hulls = get_unbuilt_hulls(packed)
		local batch_size = math.ceil(#hulls / (math.max(1, thread_pool.GetMaxThreads()) * 2))
		packed.batches = {}

		for first = 1, #hulls, batch_size do
			local batch, bytes = {}, 0

			for i = first, math.min(first + batch_size - 1, #hulls) do
				batch[#batch + 1] = hulls[i]
				bytes = bytes + #hulls[i].points * 8
			end

			packed.batches[#packed.batches + 1] = {hulls = batch, job = thread_pool.Run(HULL_JOB, batch, bytes, true)}
		end
	end

	function decoder.Finish(path, full_path, source, packed, blob_table, mesh_callback, physics_callback)
		for _, batch in ipairs(packed.batches) do
			for i, built in ipairs((batch.job:Await())) do
				local child = batch.hulls[i]
				child.points, child.hull, child.center = nil, built.hull, built.center
			end
		end

		physics_callback(vphys.Unpack(packed))
	end
end

return vphys
