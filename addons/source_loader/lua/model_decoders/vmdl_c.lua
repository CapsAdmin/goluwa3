local ffi = require("ffi")
local bit = require("bit")
local vfs = import("goluwa/vfs.lua")
local tasks = import("goluwa/tasks.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local packed_mesh = import("goluwa/render3d/model/packed_mesh.lua")
local Skeleton = import("goluwa/render3d/animation/skeleton.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local resource = import("lua/source_loader/source2/resource.lua")
local animation = import("lua/source_loader/source2/animation.lua")
local vphys = import("lua/source_loader/source2/vphys.lua")
local mesh_pack = import("lua/source_loader/source2/mesh_pack.lua")
local file_source = import("goluwa/filesystem/file_source.lua")
local s2_material = import("lua/source_loader/source2/material.lua")
local morph = import("lua/source_loader/source2/morph.lua")
local flex_rules = import("goluwa/render3d/animation/flex_rules.lua")
local render = import("goluwa/render/render.lua")
local f32_ptr_t = ffi.typeof("const float *")
local DECAL_LIFT = 0.03
local job = [=[
	local input = ...
	local file_source = import("goluwa/filesystem/file_source.lua")
	input.model = input.model and file_source.Read(input.model)

	for i, source in ipairs(input.meshes) do
		input.meshes[i] = file_source.Read(source)
	end

	return import("lua/source_loader/source2/mesh_pack.lua").PackModel(input)
]=]
local MAX_CACHED_FRAMES = 64
local pose_stride = Skeleton.PoseSize

local function get_decoder(state)
	if not state.decoder then
		local res = resource.Parse(state.model)
		state.decoder = animation.NewDecoder(
			res,
			animation.ReadBones(resource.ReadKV3(res), state.cloth_parents),
			state.kept,
			state.flex_names
		)
	end

	return state.decoder
end

local function read_frame(state, animation_index, frame)
	local key = animation_index * 1000000 + frame
	local pose = state.cache[key]

	if pose then return pose end

	local decoder = get_decoder(state)

	if state.cached == MAX_CACHED_FRAMES then
		state.cache = {}
		state.cached = 0
	end

	pose = ffi.new("float[?]", #state.kept * pose_stride)
	decoder:ReadFrame(animation_index, frame, pose)
	state.cache[key] = pose
	state.cached = state.cached + 1
	return pose
end

-- the frame that a clip is at and how far it is from there to the next one
local function get_frame(source, cycle)
	local frames = source.frame_count
	local x = math.clamp(cycle, 0, 1) * (source.loop and frames or frames - 1)
	local frame = math.floor(x)

	if not source.loop and frame >= frames - 1 then
		frame = math.max(frames - 2, 0)
	end

	return frame, x - frame
end

-- how far the sliders of the face are, by name, in values. Those at 0 are left out
local function sample_flexes(clip, cycle, values)
	local state, source = clip.state, clip.source
	local decoder = get_decoder(state)
	local names, frames = state.flex_names, source.frame_count
	local frame, share = get_frame(source, cycle)
	state.flexes = state.flexes or {ffi.new("float[?]", #names), ffi.new("float[?]", #names)}
	local a, b = state.flexes[1], state.flexes[2]
	decoder:ReadFlexes(source.animation, frame % frames, a)
	decoder:ReadFlexes(source.animation, (frame + 1) % frames, b)
	table.clear(values)

	for i, name in ipairs(names) do
		local value = a[i - 1] + (b[i - 1] - a[i - 1]) * share

		if value ~= 0 then values[name] = value end
	end
end

local function sample_clip(clip, cycle, pose_parameters, out)
	local state, source = clip.state, clip.source
	local frames = source.frame_count
	local frame, share = get_frame(source, cycle)
	local a = read_frame(state, source.animation, frame % frames)

	if frames == 1 then
		ffi.copy(out, a, clip.skeleton.BoneCount * pose_stride * 4)
		return
	end

	clip.skeleton:BlendPoses(a, read_frame(state, source.animation, (frame + 1) % frames), share, out)
end

local function copy_array(blob_table, offset, ctype, size)
	local array = ffi.new(ctype .. "[?]", size)
	ffi.copy(array, blob_table.ptr + offset, size * ffi.sizeof(ctype))
	return array
end

-- the bones of the eyes and how far away from the middle of the eyeball its surface is, in meters. All characters have about the same
local EYE_BONES, EYE_RADIUS = {{"eye_r", "right_"}, {"eye_l", "left_"}}, 0.0115
-- how much of the sliders that move the lids along there is for a radian of the eyes, from the eyes_lookat_matrix clips
local GAZE_SIDE, GAZE_UP, GAZE_DOWN = 1, 1.6, 1.2

-- what a skeleton has as Eyes. Their bones look out of the head a bit to the side at rest, each its own way, and unturn takes that back.
-- The model looks along -z and so do its eyes when nothing turns them. Gordon lies in his bind pose, his eyes are left as they are
local function get_eyes(skeleton)
	if not skeleton:GetBoneIndex(EYE_BONES[1][1]) then return end

	local controllers = {}

	for i, name in ipairs(skeleton.Flex and skeleton.Flex.ControllerNames or {}) do
		controllers[name] = i - 1
	end

	local eyes = {}

	for i, info in ipairs(EYE_BONES) do
		local m = skeleton.InverseBind + skeleton:GetBoneIndex(info[1]) * Skeleton.MatrixSize

		if m[10] < 0.5 then return end

		local w = math.sqrt(1 + m[0] + m[5] + m[10]) / 2
		local side = info[2]
		eyes[i] = {
			name = info[1],
			radius = EYE_RADIUS,
			forward = {0, 0, -1},
			up = {0, 1, 0},
			upper_lid_desc = -1,
			lower_lid_desc = -1,
			is_closed = true,
			unturn = {(m[9] - m[6]) / (4 * w), (m[2] - m[8]) / (4 * w), (m[4] - m[1]) / (4 * w), w},
			sliders = controllers[side .. "eyeDownAndUp"] and
				{
					pitch = controllers[side .. "eyeDownAndUp"],
					yaw = controllers[side .. "eyeRightAndLeft"],
					lid = controllers[side .. "eyeClosedAndLidRaiser"],
					side = GAZE_SIDE,
					up = GAZE_UP,
					down = GAZE_DOWN,
				},
		}
	end

	return eyes
end

local function build_skeleton(input, info, blob_table)
	local count = #info.names
	local bind = ffi.new("float[?]", count * 7)
	local inverse_bind = ffi.new("float[?]", count * 12)
	ffi.copy(bind, blob_table.ptr + info.bind_offset, count * 28)
	ffi.copy(inverse_bind, blob_table.ptr + info.inverse_bind_offset, count * 48)
	local skeleton = Skeleton.New{
		BoneNames = info.names,
		Parents = info.parents,
		BindLocal = bind,
		InverseBind = inverse_bind,
	}
	local state = {
		model = input.model,
		kept = info.kept,
		cloth_parents = info.cloth_parents,
		flex_names = info.flex and info.flex.ControllerNames,
		cache = {},
		cached = 0,
	}

	if info.cloth then
		local cloth = info.cloth
		local offsets = cloth.offsets
		skeleton.Cloth = {
			count = cloth.count,
			rod_count = cloth.rod_count,
			node_bone = copy_array(blob_table, offsets.node_bone, "int32_t", cloth.count),
			inv_mass = copy_array(blob_table, offsets.inv_mass, "float", cloth.count),
			attraction = copy_array(blob_table, offsets.attraction, "float", cloth.count),
			gravity = copy_array(blob_table, offsets.gravity, "float", cloth.count),
			target_start = copy_array(blob_table, offsets.target_start, "int32_t", cloth.count + 1),
			target_bone = copy_array(blob_table, offsets.target_bone, "int32_t", cloth.target_count),
			target_offset = copy_array(blob_table, offsets.target_offset, "float", cloth.target_count * 3),
			target_alpha = copy_array(blob_table, offsets.target_alpha, "float", cloth.target_count),
			rod_nodes = copy_array(blob_table, offsets.rod_nodes, "int32_t", cloth.rod_count * 2),
			rod_limits = copy_array(blob_table, offsets.rod_limits, "float", cloth.rod_count * 2),
			bend_count = cloth.bend_count,
			bend_nodes = copy_array(blob_table, offsets.bend_nodes, "int32_t", math.max(cloth.bend_count * 2, 1)),
			bend_rest = copy_array(blob_table, offsets.bend_rest, "float", math.max(cloth.bend_count, 1)),
			capsule_count = cloth.capsule_count,
			capsule_bone = copy_array(blob_table, offsets.capsule_bone, "int32_t", math.max(cloth.capsule_count, 1)),
			capsule_points = copy_array(blob_table, offsets.capsule_points, "float", math.max(cloth.capsule_count * 6, 1)),
			capsule_radius = copy_array(blob_table, offsets.capsule_radius, "float", math.max(cloth.capsule_count * 2, 1)),
		}
	end

	if info.flex then
		skeleton.Flex = info.flex
		skeleton.Flex.Compute = flex_rules.Run
	end

	skeleton.Eyes = get_eyes(skeleton)

	for _, source in ipairs(info.clips) do
		skeleton:AddClip{
			Name = source.name,
			Duration = (source.loop and source.frame_count or source.frame_count - 1) / source.fps,
			Loop = source.loop,
			Sample = sample_clip,
			SampleFlexes = info.flex and sample_flexes,
			skeleton = skeleton,
			source = source,
			state = state,
		}
	end

	return skeleton
end

local function finish(
	path,
	input,
	meta,
	blob_table,
	mesh_callback,
	physics_callback,
	skeleton_callback,
	bounds_callback
)
	if
		meta.physics_block ~= nil or
		(
			input.physics_sources and
			input.physics_sources[1]
		)
	then
		physics_callback(
			setmetatable(
				{},
				{
					__index = function(physics, key)
						setmetatable(physics, nil)
						local unpacked = vphys.Unpack(meta.physics or mesh_pack.PackPhysics(input, meta.physics_block))
						physics.children, physics.body = unpacked.children, unpacked.body
						return physics[key]
					end,
				}
			)
		)
	end

	if meta.skeleton then
		skeleton_callback(build_skeleton(input, meta.skeleton, blob_table))
	end

	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge

	for _, entry in ipairs(meta.entries) do
		s2_material.Prefetch(entry.material)
		local b = entry.bounds
		min_x, min_y, min_z = math.min(min_x, b[1]), math.min(min_y, b[2]), math.min(min_z, b[3])
		max_x, max_y, max_z = math.max(max_x, b[4]), math.max(max_y, b[5]), math.max(max_z, b[6])
	end

	if #meta.entries > 0 then
		bounds_callback(Vec3(min_x, min_y, min_z), Vec3(max_x, max_y, max_z))
	end

	-- headless and server processes only need the physics and bounds, the meshes and materials are gpu resources
	if not render.CanCreateResources() then return end

	for _, entry in ipairs(meta.entries) do
		local vertices, indices = packed_mesh.Unpack(entry, blob_table)
		local edited = false

		if entry.blend_offset and s2_material.GetInfo(entry.material).blend then
			edited = true
			local blend = ffi.cast(f32_ptr_t, blob_table.ptr + entry.blend_offset)

			for i = 0, entry.vertex_count - 1 do
				vertices[i].texture_blend = blend[i]
			end
		end

		local bounds = entry.bounds

		if s2_material.GetInfo(entry.material).decal then
			edited = true

			for i = 0, entry.vertex_count - 1 do
				local v = vertices[i]
				v.position[0] = v.position[0] + v.normal[0] * DECAL_LIFT
				v.position[1] = v.position[1] + v.normal[1] * DECAL_LIFT
				v.position[2] = v.position[2] + v.normal[2] * DECAL_LIFT
			end

			bounds = {
				bounds[1] - DECAL_LIFT,
				bounds[2] - DECAL_LIFT,
				bounds[3] - DECAL_LIFT,
				bounds[4] + DECAL_LIFT,
				bounds[5] + DECAL_LIFT,
				bounds[6] + DECAL_LIFT,
			}
		end

		local polygon = Polygon3D.New()
		polygon:UploadVertexArray(
			vertices,
			entry.vertex_count,
			indices,
			entry.index_count,
			true,
			nil,
			AABB(unpack(bounds)),
			nil,
			not edited and packed_mesh.UnpackSplit(entry, blob_table) or nil
		)
		polygon:SetName(path)

		if entry.bone_ids_offset then
			local bone_ids = ffi.new("uint16_t[?]", entry.vertex_count * 4)
			local bone_weights = ffi.new("float[?]", entry.vertex_count * 4)
			ffi.copy(bone_ids, blob_table.ptr + entry.bone_ids_offset, entry.vertex_count * 8)
			ffi.copy(bone_weights, blob_table.ptr + entry.bone_weights_offset, entry.vertex_count * 16)
			local flexes = {}

			for i, flex in ipairs(entry.flexes or {}) do
				flexes[i] = morph.NewFlex(
					flex.desc,
					flex.count,
					copy_array(blob_table, flex.indices_offset, "uint32_t", flex.count),
					copy_array(blob_table, flex.deltas_offset, "float", flex.count * 6),
					flex.wrinkles_offset and
						copy_array(blob_table, flex.wrinkles_offset, "float", flex.count)
				)
			end

			polygon.Skin = {BoneIndices = bone_ids, BoneWeights = bone_weights, Flexes = flexes}
		end

		local material = s2_material.FromVMAT(entry.material)

		if entry.tint then material = material:GetTinted(entry.tint) end

		if entry.foliage then polygon:SetBendHeight(bounds[5]) end

		mesh_callback(polygon, material)
		tasks.Wait()
	end
end

local mdl_decoder = {job = job, job_reads_files = true}

function mdl_decoder.Gather(path, full_path, collision)
	local source = file_source.Get(full_path)
	local res = resource.Parse(file_source.Read(source))
	local ok, data = pcall(resource.ReadKV3, res)
	local external = 0
	local masks = {}

	if ok then
		external = #data.m_refMeshes
		local lods = data.m_refLODGroupMasks or {}
		local groups = data.m_refMeshGroupMasks or {}
		local default = data.m_nDefaultMeshGroupMask or -1
		local count = math.max(#lods, #groups)
		local any = false

		-- a mesh is drawn when it is in the most detailed lod and in a mesh group that is on by default
		for i = 1, count do
			local lod_ok = bit.band(lods[i] or 1, 1) ~= 0
			local group_ok = bit.band(groups[i] or -1, default) ~= 0
			masks[i] = lod_ok and group_ok and 1 or 0
			any = any or masks[i] == 1
		end

		if not any then masks = data.m_refLODGroupMasks or {} end
	else
		data = {m_refMeshes = {}}
	end

	local input = {
		path = path,
		model = source,
		masks = masks,
		external = external,
		collision = collision,
		physics_sources = {},
		meshes = {},
		morph_atlases = {},
	}
	local size = #res.data

	for i, ref in ipairs(data.m_refPhysicsData or {}) do
		input.physics_sources[i] = file_source.Get(ref .. "_c")
	end

	for _, embedded in ipairs(res.blocks.CTRL and resource.ReadKV3(res, "CTRL").embedded_meshes or {}) do
		-- the names of some end in a path without a texture, for a mesh that has shapes but none that move anything
		local atlas = embedded.morph_texture and vfs.Read(embedded.morph_texture .. "_c")

		if atlas and bit.band(masks[external + embedded.mesh_index + 1] or 1, 1) ~= 0 then
			input.morph_atlases[embedded.mesh_index] = atlas
			size = size + #atlas
		end
	end

	for i, mesh in ipairs(data.m_refMeshes) do
		if bit.band(masks[i] or 1, 1) ~= 0 then
			local mesh_source = file_source.Get(mesh .. "_c")
			input.meshes[#input.meshes + 1] = mesh_source
			size = size + mesh_source.size
		end
	end

	return input, size, {model = res.data, physics_sources = input.physics_sources}
end

function mdl_decoder.Finish(
	path,
	full_path,
	input,
	meta,
	blob_table,
	mesh_callback,
	physics_callback,
	skeleton_callback,
	bounds_callback
)
	finish(
		path,
		input,
		meta,
		blob_table,
		mesh_callback,
		physics_callback,
		skeleton_callback,
		bounds_callback
	)
end

local mesh_decoder = {job = job, job_reads_files = true}

function mesh_decoder.Gather(path, full_path)
	local source = file_source.Get(full_path)
	return {path = path, meshes = {source}}, source.size
end

mesh_decoder.Finish = mdl_decoder.Finish
model_loader.AddThreadedDecoder("vmdl_c", mdl_decoder)
model_loader.AddThreadedDecoder("vmesh_c", mesh_decoder)
