local vmt_material = import("lua/source_loader/vmt_material.lua")
local steam = import("goluwa/steam/steam.lua")
local vfs = import("goluwa/vfs.lua")
local tasks = import("goluwa/tasks.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local packed_mesh = import("goluwa/render3d/model/packed_mesh.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local units = import("goluwa/static_world/units.lua")
local convex_hull = import("goluwa/physics/convex_hull.lua")
local render = import("goluwa/render/render.lua")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local mdl_codec = import("lua/codecs/mdl.lua")
local blob = import("goluwa/codecs/internal/blob.lua")
local R = vfs.GetAbsolutePath
local ffi = require("ffi")
local bit = require("bit")
local fs = import("goluwa/filesystem/fs.lua")
local Skeleton = import("goluwa/render3d/animation/skeleton.lua")
local lod = import("goluwa/render3d/model/lod.lua")
local half_to_float = mdl_codec.HalfToFloat

local function find_file(path, ...)
	local extensions = {...}
	local ok, err
	local attempts = {}

	for _, ext in ipairs(extensions) do
		table.insert(attempts, path .. ext)
		ok, err = vfs.Open(path .. ext)

		if ok then return ok end
	end

	for _, ext in ipairs(extensions) do
		local found = vfs.FindMixedCasePath(path .. ext)

		if found then
			ok, err = vfs.Open(found)

			if ok then return ok end
		end
	end

	local dir = path:match("(.+/)")
	local base_name = path:match(".+/(.+)$")

	if dir and base_name then
		local abs_dir = R(dir)

		if abs_dir then
			local files = fs.get_files(abs_dir)

			if files then
				for _, file_name in ipairs(files) do
					for _, ext in ipairs(extensions) do
						local target = base_name .. ext

						if file_name:lower() == target:lower() then
							local full_path = abs_dir .. "/" .. file_name
							table.insert(attempts, full_path)
							ok, err = vfs.Open("os:" .. full_path)

							if ok then return ok end
						end
					end
				end
			end
		end
	end

	error("cannot find mixed case file, attempted: " .. table.concat(attempts, "\n"))
end

local function read_file(path, ...)
	local file = find_file(path, ...)
	local data = file:ReadBytes(file:GetSize())
	file:Close()
	return data
end

local function remap_clamped(value, from_min, from_max, to_min, to_max)
	if from_min == from_max then return value >= from_max and to_max or to_min end

	return to_min + (
			to_max - to_min
		) * math.clamp((value - from_min) / (from_max - from_min), 0, 1)
end

local run_flex_rules

do
	local stack = {}

	function run_flex_rules(flex, src, dest)
		local min, max = flex.ControllerMin, flex.ControllerMax

		for i = 0, flex.DescCount - 1 do
			dest[i] = 0
		end

		for _, rule in ipairs(flex.rules) do
			local k = 0
			local ops = rule.ops

			for j = 1, #ops, 2 do
				local op, arg = ops[j], ops[j + 1]

				if op == 1 then
					k = k + 1
					stack[k] = arg
				elseif op == 2 then
					k = k + 1
					stack[k] = src[arg]
				elseif op == 3 then
					k = k + 1
					stack[k] = dest[arg]
				elseif op == 4 then
					stack[k - 1] = stack[k - 1] + stack[k]
					k = k - 1
				elseif op == 5 then
					stack[k - 1] = stack[k - 1] - stack[k]
					k = k - 1
				elseif op == 6 then
					stack[k - 1] = stack[k - 1] * stack[k]
					k = k - 1
				elseif op == 7 then
					stack[k - 1] = stack[k] > 0.0001 and stack[k - 1] / stack[k] or 0
					k = k - 1
				elseif op == 8 then
					stack[k] = -stack[k]
				elseif op == 13 then
					stack[k - 1] = math.max(stack[k - 1], stack[k])
					k = k - 1
				elseif op == 14 then
					stack[k - 1] = math.min(stack[k - 1], stack[k])
					k = k - 1
				elseif op == 15 then
					k = k + 1
					stack[k] = remap_clamped(src[arg], -1, 0, 1, 0)
				elseif op == 16 then
					k = k + 1
					stack[k] = remap_clamped(src[arg], 0, 1, 0, 1)
				elseif op == 17 then
					local value = src[stack[k]]
					local a, b, c, d = stack[k - 4], stack[k - 3], stack[k - 2], stack[k - 1]

					if value <= a or value >= d then
						value = 0
					elseif value < b then
						value = remap_clamped(value, a, b, 0, 1)
					elseif value > c then
						value = remap_clamped(value, c, d, 1, 0)
					else
						value = 1
					end

					stack[k - 4] = value * src[arg]
					k = k - 4
				elseif op == 18 then
					local first = k - arg + 1

					for i = first + 1, k do
						stack[first] = stack[first] * stack[i]
					end

					k = first
				elseif op == 19 then
					local first = k - arg + 1
					local dominance = stack[first]

					for i = first + 1, k do
						dominance = dominance * stack[i]
					end

					stack[first - 1] = stack[first - 1] * (1 - dominance)
					k = k - arg
				elseif op == 20 or op == 21 then
					local close_v = remap_clamped(src[arg], min[arg + 1], max[arg + 1], 0, 1)
					local close_lid_controller = stack[k]
					local close = remap_clamped(
						src[close_lid_controller],
						min[close_lid_controller + 1],
						max[close_lid_controller + 1],
						0,
						1
					)
					local up_down_controller = stack[k - 2]
					local up_down = 0

					if up_down_controller >= 0 then
						up_down = remap_clamped(
							src[up_down_controller],
							min[up_down_controller + 1],
							max[up_down_controller + 1],
							-1,
							1
						)
					end

					if op == 20 then
						stack[k - 2] = up_down > 0 and (1 - up_down) * (1 - close_v) * close or (1 - close_v) * close
					else
						stack[k - 2] = up_down < 0 and (1 + up_down) * close_v * close or close_v * close
					end

					k = k - 2
				end
			end

			dest[rule.flex] = stack[1]
		end
	end
end

local load_skeleton
local get_root_offset
local get_single_bone
local rebase_to_default_pose
local get_solid_frames
local add_animations
local open_source_by_path
local add_donor_animations

do
	local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift
	local U8 = ffi.typeof("const uint8_t*")
	local I16 = ffi.typeof("const int16_t*")
	local U16 = ffi.typeof("const uint16_t*")
	local I32 = ffi.typeof("const int32_t*")
	local U32 = ffi.typeof("const uint32_t*")
	local F32 = ffi.typeof("const float*")
	local SCALE = import("goluwa/static_world/units.lua").meters
	local BONE_SIZE = 216
	local ATTACHMENT_SIZE = 92
	local ANIMDESC_SIZE = 100
	local SEQDESC_SIZE = 212
	local AUTOLAYER_SIZE = 24
	local POSEPARAM_SIZE = 20
	local ANIM_RAWPOS = 0x01
	local ANIM_RAWROT = 0x02
	local ANIM_ANIMPOS = 0x04
	local ANIM_ANIMROT = 0x08
	local ANIM_DELTA = 0x10
	local ANIM_RAWROT2 = 0x20
	local SEQ_LOOPING = 0x0001
	local SEQ_DELTA = 0x0004
	local SEQ_POST = 0x0010
	local LAYER_SPLINE = 0x0040
	local LAYER_XFADE = 0x0080
	local LAYER_NOBLEND = 0x0200
	local LAYER_POSE = 0x4000
	local ANIMDESC_DELTA = 0x0004
	local ANIMDESC_ALLZEROS = 0x0020
	local ANIMDESC_FRAMEANIM = 0x0040
	local R = {{0, -1, 0}, {0, 0, 1}, {-1, 0, 0}}

	local function euler_to_quat(x, y, z)
		local sr, cr = math.sin(x * 0.5), math.cos(x * 0.5)
		local sp, cp = math.sin(y * 0.5), math.cos(y * 0.5)
		local sy, cy = math.sin(z * 0.5), math.cos(z * 0.5)
		return sr * cp * cy - cr * sp * sy,
		cr * sp * cy + sr * cp * sy,
		cr * cp * sy - sr * sp * cy,
		cr * cp * cy + sr * sp * sy
	end

	local function quat_to_matrix(x, y, z, w)
		return {
			{
				1 - 2 * (
					y * y + z * z
				),
				2 * (
					x * y - w * z
				),
				2 * (
					x * z + w * y
				),
			},
			{
				2 * (
					x * y + w * z
				),
				1 - 2 * (
					x * x + z * z
				),
				2 * (
					y * z - w * x
				),
			},
			{
				2 * (
					x * z - w * y
				),
				2 * (
					y * z + w * x
				),
				1 - 2 * (
					x * x + y * y
				),
			},
		}
	end

	local function conjugate(m)
		local out = {{}, {}, {}}

		for i = 1, 3 do
			for j = 1, 3 do
				local sum = 0

				for k = 1, 3 do
					for l = 1, 3 do
						sum = sum + R[i][k] * m[k][l] * R[j][l]
					end
				end

				out[i][j] = sum
			end
		end

		return out
	end

	local sources = {}

	local function open_source(path)
		local key = path:lower()

		if sources[key] then return sources[key] end

		local buffer = find_file(path, ".mdl")
		local hdr = buffer:ReadStructure(mdl_codec.header_structure)
		buffer:SetPosition(0)
		local bytes = buffer:ReadBytes(buffer:GetSize())
		local data = ffi.new("uint8_t[?]", #bytes)
		ffi.copy(data, bytes, #bytes)
		local source = {path = path, header = hdr, data = data, blocks = {}}
		local bone_count = hdr.bone_count
		source.bone_names = {}
		source.bone_parents = {}
		source.bones = ffi.new("float[?]", math.max(bone_count, 1) * 16)

		for i = 0, bone_count - 1 do
			local bone = data + hdr.bone_offset + i * BONE_SIZE
			source.bone_names[i + 1] = ffi.string(bone + ffi.cast(I32, bone)[0])
			source.bone_parents[i + 1] = ffi.cast(I32, bone + 4)[0]
			local f = ffi.cast(F32, bone)
			local o = i * 16

			for k = 0, 2 do
				source.bones[o + k] = f[8 + k]
				source.bones[o + 3 + k] = f[15 + k]
				source.bones[o + 6 + k] = f[18 + k]
				source.bones[o + 9 + k] = f[21 + k]
			end

			for k = 0, 3 do
				source.bones[o + 12 + k] = f[11 + k]
			end
		end

		source.pose_parameter_names = {}

		for i = 0, hdr.localposeparam_count - 1 do
			local desc = data + hdr.localposeparam_offset + i * POSEPARAM_SIZE
			source.pose_parameter_names[i] = ffi.string(desc + ffi.cast(I32, desc)[0])
		end

		source.includes = {}

		for i = 0, hdr.includemodel_count - 1 do
			local group = data + hdr.includemodel_offset + i * 8
			local name = ffi.string(group + ffi.cast(I32, group + 4)[0])
			source.includes[#source.includes + 1] = (name:gsub("\\", "/"):gsub("%.mdl$", ""))
		end

		sources[key] = source
		return source
	end

	local function get_block_data(source, block)
		local cached = source.blocks[block]

		if cached then return cached end

		if not source.ani then
			local name = ffi.string(source.data + source.header.animblocks_name_offset):gsub("\\", "/"):gsub("%.ani$", "")
			local buffer = find_file(name, ".ani")
			buffer:SetPosition(0)
			local bytes = buffer:ReadBytes(buffer:GetSize())
			source.ani = ffi.new("uint8_t[?]", #bytes)
			ffi.copy(source.ani, bytes, #bytes)
		end

		local datastart = ffi.cast(I32, source.data + source.header.animblocks_offset + block * 8)[0]
		cached = source.ani + datastart
		source.blocks[block] = cached
		return cached
	end

	local function extract_value(base, v, frame)
		local k = frame
		local valid, total = base[v], base[v + 1]

		while total <= k do
			k = k - total
			v = v + (valid + 1) * 2
			valid, total = base[v], base[v + 1]

			if total == 0 then return 0 end
		end

		if valid > k then return ffi.cast(I16, base + v + (k + 1) * 2)[0] end

		return ffi.cast(I16, base + v + valid * 2)[0]
	end

	local function get_anim_chain(source, desc, frame)
		local numframes = ffi.cast(I32, desc + 16)[0]
		local block = ffi.cast(I32, desc + 52)[0]
		local index = ffi.cast(I32, desc + 56)[0]
		local section_frames = ffi.cast(I32, desc + 84)[0]

		if section_frames ~= 0 then
			local section

			if numframes > section_frames and frame == numframes - 1 then
				frame = 0
				section = math.floor(numframes / section_frames) + 1
			else
				section = math.floor(frame / section_frames)
				frame = frame - section * section_frames
			end

			local record = desc + ffi.cast(I32, desc + 80)[0] + section * 8
			block = ffi.cast(I32, record)[0]
			index = ffi.cast(I32, record + 4)[0]
		end

		if block == 0 then return desc + index, frame end

		return get_block_data(source, block) + index, frame
	end

	local function decode_frame(source, desc, frame, bone_map, out)
		local chain
		chain, frame = get_anim_chain(source, desc, frame)
		local bones = source.bones
		local p = 0

		while chain[p] ~= 255 do
			local bone = chain[p]
			local flags = chain[p + 1]
			local target = bone_map[bone]

			if target >= 0 then
				local b = bone * 16
				local qx, qy, qz, qw
				local delta = band(flags, ANIM_DELTA) ~= 0

				if band(flags, ANIM_RAWROT) ~= 0 then
					local q = ffi.cast(U16, chain + p + 4)
					qx = (q[0] - 32768) / 32768
					qy = (q[1] - 32768) / 32768
					qz = (band(q[2], 0x7fff) - 16384) / 16384
					qw = math.sqrt(math.max(0, 1 - qx * qx - qy * qy - qz * qz))

					if q[2] >= 0x8000 then qw = -qw end
				elseif band(flags, ANIM_RAWROT2) ~= 0 then
					local q = ffi.cast(U32, chain + p + 4)
					local lo, hi = q[0], q[1]
					qx = (band(lo, 0x1fffff) - 1048576) / 1048576.5
					qy = (
							band(bor(rshift(lo, 21), lshift(band(hi, 0x3ff), 11)), 0x1fffff) - 1048576
						) / 1048576.5
					qz = (band(rshift(hi, 10), 0x1fffff) - 1048576) / 1048576.5
					qw = math.sqrt(math.max(0, 1 - qx * qx - qy * qy - qz * qz))

					if rshift(hi, 31) ~= 0 then qw = -qw end
				elseif band(flags, ANIM_ANIMROT) ~= 0 then
					local offsets = ffi.cast(I16, chain + p + 4)
					local o0, o1, o2 = offsets[0], offsets[1], offsets[2]
					local a0, a1, a2 = 0, 0, 0

					if not delta then a0, a1, a2 = bones[b + 3], bones[b + 4], bones[b + 5] end

					if o0 ~= 0 then
						a0 = a0 + extract_value(chain, p + 4 + o0, frame) * bones[b + 9]
					end

					if o1 ~= 0 then
						a1 = a1 + extract_value(chain, p + 4 + o1, frame) * bones[b + 10]
					end

					if o2 ~= 0 then
						a2 = a2 + extract_value(chain, p + 4 + o2, frame) * bones[b + 11]
					end

					qx, qy, qz, qw = euler_to_quat(a0, a1, a2)
				elseif delta then
					qx, qy, qz, qw = 0, 0, 0, 1
				else
					qx, qy, qz, qw = bones[b + 12], bones[b + 13], bones[b + 14], bones[b + 15]
				end

				local px, py, pz

				if band(flags, ANIM_RAWPOS) ~= 0 then
					local offset = 4

					if band(flags, ANIM_RAWROT) ~= 0 then
						offset = offset + 6
					elseif band(flags, ANIM_RAWROT2) ~= 0 then
						offset = offset + 8
					end

					local v = ffi.cast(U16, chain + p + offset)
					px, py, pz = half_to_float(v[0]), half_to_float(v[1]), half_to_float(v[2])
				elseif band(flags, ANIM_ANIMPOS) ~= 0 then
					local offset = 4

					if band(flags, ANIM_ANIMROT) ~= 0 then offset = offset + 6 end

					local offsets = ffi.cast(I16, chain + p + offset)
					local o0, o1, o2 = offsets[0], offsets[1], offsets[2]
					px, py, pz = 0, 0, 0

					if not delta then px, py, pz = bones[b], bones[b + 1], bones[b + 2] end

					if o0 ~= 0 then
						px = px + extract_value(chain, p + offset + o0, frame) * bones[b + 6]
					end

					if o1 ~= 0 then
						py = py + extract_value(chain, p + offset + o1, frame) * bones[b + 7]
					end

					if o2 ~= 0 then
						pz = pz + extract_value(chain, p + offset + o2, frame) * bones[b + 8]
					end
				elseif delta then
					px, py, pz = 0, 0, 0
				else
					px, py, pz = bones[b], bones[b + 1], bones[b + 2]
				end

				local o = target * 7
				out[o] = -py * SCALE
				out[o + 1] = pz * SCALE
				out[o + 2] = -px * SCALE
				out[o + 3] = -qy
				out[o + 4] = qz
				out[o + 5] = -qx
				out[o + 6] = qw
			end

			local next_offset = ffi.cast(I16, chain + p + 2)[0]

			if next_offset == 0 then break end

			p = p + next_offset
		end
	end

	local scratch_cache = setmetatable({}, {__mode = "k"})

	local function sample_anim(clip, source, desc, bone_map, cycle, out)
		local skeleton = clip.skeleton
		local numframes = ffi.cast(I32, desc + 16)[0]
		local flags = ffi.cast(I32, desc + 12)[0]

		if band(flags, ANIMDESC_ALLZEROS) ~= 0 then return end

		local frame = numframes > 1 and cycle * (numframes - 1) or 0
		local f0 = math.floor(frame)
		local t = frame - f0
		decode_frame(source, desc, f0, bone_map, out)

		if t > 0.001 and f0 + 1 < numframes then
			local scratch = scratch_cache[skeleton]

			if not scratch then
				scratch = skeleton:CreatePose()
				scratch_cache[skeleton] = scratch
			end

			ffi.copy(scratch, out, skeleton.BoneCount * 28)
			decode_frame(source, desc, f0 + 1, bone_map, scratch)
			skeleton:BlendPoses(out, scratch, t, out)
		end
	end

	local blend_scratch = setmetatable({}, {__mode = "k"})

	local function axis_position(clip, axis, params)
		local size = clip.group_size[axis]
		local name = clip.param_names[axis]

		if size < 2 or not name then return 0, 0 end

		local first, last = clip.param_start[axis], clip.param_end[axis]
		local s = last ~= first and ((params[name] or 0) - first) / (last - first) or 0
		local x = math.clamp(s, 0, 1) * (size - 1)
		local i = math.min(math.floor(x), size - 2)
		return i, x - i
	end

	local function sample_sequence(clip, cycle, params, out)
		local skeleton = clip.skeleton
		local bind = skeleton.BindLocal
		ffi.copy(out, bind, skeleton.BoneCount * 28)
		local source = clip.source
		local ix, fx = axis_position(clip, 1, params)
		local iy, fy = axis_position(clip, 2, params)
		local gx = clip.group_size[1]
		local accumulated = 0
		local scratch = blend_scratch[skeleton]

		if not scratch then
			scratch = skeleton:CreatePose()
			blend_scratch[skeleton] = scratch
		end

		for dy = 0, fy > 0 and 1 or 0 do
			for dx = 0, fx > 0 and 1 or 0 do
				local weight = (dx == 1 and fx or 1 - fx) * (dy == 1 and fy or 1 - fy)

				if weight > 0 then
					local desc = clip.anims[(ix + dx) + (iy + dy) * gx + 1]

					if accumulated == 0 then
						sample_anim(clip, source, desc, clip.bone_map, cycle, out)
					else
						ffi.copy(scratch, bind, skeleton.BoneCount * 28)
						sample_anim(clip, source, desc, clip.bone_map, cycle, scratch)
						skeleton:BlendPoses(out, scratch, weight / (accumulated + weight), out)
					end

					accumulated = accumulated + weight
				end
			end
		end
	end

	-- what the first animation of a delta sequence adds to each bone
	local function sample_delta(clip, cycle, _, out)
		for i = 0, clip.skeleton.BoneCount - 1 do
			local o = i * 7
			out[o], out[o + 1], out[o + 2] = 0, 0, 0
			out[o + 3], out[o + 4], out[o + 5], out[o + 6] = 0, 0, 0, 1
		end

		sample_anim(clip, clip.source, clip.anims[1], clip.bone_map, cycle, out)
	end

	-- a sequence that is added to another. Of one that blends between several, such as an aim layer, nothing is kept
	local function add_delta_clip(skeleton, source, seq, name, bone_map)
		local seq_i32 = ffi.cast(I32, seq)
		local shdr = source.header

		if seq_i32[14] ~= 1 or skeleton.DeltaClips[name] then return end

		local desc = source.data + shdr.localanim_offset + ffi.cast(I16, seq + seq_i32[15])[0] * ANIMDESC_SIZE
		local desc_i32 = ffi.cast(I32, desc)

		if
			band(desc_i32[3], ANIMDESC_FRAMEANIM) ~= 0 or
			desc_i32[13] ~= 0 and
			shdr.animblocks_count == 0
		then
			return
		end

		local weights = ffi.new("float[?]", skeleton.BoneCount)
		local source_weights = ffi.cast(F32, seq + seq_i32[39])

		for i = 0, shdr.bone_count - 1 do
			if bone_map[i] >= 0 then weights[bone_map[i]] = source_weights[i] end
		end

		local frames, fps = desc_i32[4], ffi.cast(F32, desc + 8)[0]
		skeleton:AddDeltaClip{
			Name = name,
			Duration = frames > 1 and fps > 0 and (frames - 1) / fps or 0,
			Sample = sample_delta,
			Weights = weights,
			-- the bones turn in their own space, or else in their parent's
			Post = band(seq_i32[3], SEQ_POST) ~= 0,
			skeleton = skeleton,
			source = source,
			bone_map = bone_map,
			anims = {desc},
		}
	end

	-- how much of each bone a sequence has, nil when it has all of them
	local function get_bone_weights(skeleton, source, seq, bone_map)
		local source_weights = ffi.cast(F32, seq + ffi.cast(I32, seq)[39])
		local weights

		for i = 0, source.header.bone_count - 1 do
			if source_weights[i] < 1 then
				weights = ffi.new("float[?]", skeleton.BoneCount)

				break
			end
		end

		if weights then
			for i = 0, source.header.bone_count - 1 do
				if bone_map[i] >= 0 then weights[bone_map[i]] = source_weights[i] end
			end
		end

		return weights
	end

	-- a sequence without an animation that plays others of its file: the gestures of the actors in Half-Life 2 are made
	-- of a pose of the arms, one of the spine and what moves on top of them. False when it is not one
	local function add_layered_clip(skeleton, source, seq, name)
		local seq_i32 = ffi.cast(I32, seq)
		local shdr = source.header
		local count = seq_i32[37]

		if count == 0 or seq_i32[14] ~= 1 then return false end

		local desc = source.data + shdr.localanim_offset + ffi.cast(I16, seq + seq_i32[15])[0] * ANIMDESC_SIZE
		local desc_i32 = ffi.cast(I32, desc)

		if band(desc_i32[3], ANIMDESC_ALLZEROS) == 0 then return false end

		local layers = {}

		for i = 0, count - 1 do
			local layer = seq + seq_i32[38] + i * AUTOLAYER_SIZE
			local flags = ffi.cast(I32, layer)[1]
			local index = ffi.cast(I16, layer)[0]

			-- one that follows a pose parameter instead of the time
			if band(flags, LAYER_POSE) ~= 0 or index < 0 or index >= shdr.localseq_count then
				return false
			end

			local layer_seq = source.data + shdr.localseq_offset + index * SEQDESC_SIZE
			local times = ffi.cast(F32, layer + 8)
			layers[i + 1] = {
				Name = ffi.string(layer_seq + ffi.cast(I32, layer_seq)[1]),
				Start = times[0],
				Peak = times[1],
				Tail = times[2],
				End = times[3],
				Smooth = band(flags, LAYER_SPLINE) ~= 0,
				CrossFade = band(flags, LAYER_XFADE) ~= 0,
				IgnoreWeight = band(flags, LAYER_NOBLEND) ~= 0,
			}
		end

		if not skeleton.LayeredClips[name] then
			local frames, fps = desc_i32[4], ffi.cast(F32, desc + 8)[0]
			skeleton:AddLayeredClip{
				Name = name,
				Duration = frames > 1 and fps > 0 and (frames - 1) / fps or 0,
				Layers = layers,
			}
		end

		return true
	end

	local function get_ground_speed(clip, params)
		local ix, fx = axis_position(clip, 1, params)
		local iy, fy = axis_position(clip, 2, params)
		local gx = clip.group_size[1]
		local x, y, duration = 0, 0, 0

		for dy = 0, fy > 0 and 1 or 0 do
			for dx = 0, fx > 0 and 1 or 0 do
				local weight = (dx == 1 and fx or 1 - fx) * (dy == 1 and fy or 1 - fy)

				if weight > 0 then
					local index = (ix + dx) + (iy + dy) * gx + 1
					x = x + clip.movement_x[index] * weight
					y = y + clip.movement_y[index] * weight
					duration = duration + clip.anim_durations[index] * weight
				end
			end
		end

		if duration <= 0 then return 0 end

		return math.sqrt(x * x + y * y) / duration
	end

	local function get_anim_movement(desc)
		local count = ffi.cast(I32, desc + 20)[0]

		if count == 0 then return 0, 0 end

		local movement = ffi.cast(F32, desc + ffi.cast(I32, desc + 24)[0] + (count - 1) * 44)
		return movement[8] * SCALE, movement[9] * SCALE
	end

	open_source_by_path = open_source
	add_animations = function(skeleton, root, filter)
		local bone_index_by_name = {}

		for i, name in ipairs(skeleton.BoneNames) do
			bone_index_by_name[name:lower()] = i - 1
		end

		local visited = {}

		local function add_clips(source)
			if visited[source] then return end

			visited[source] = true
			local shdr = source.header
			local bone_map = ffi.new("int32_t[?]", math.max(shdr.bone_count, 1))

			for i = 0, shdr.bone_count - 1 do
				bone_map[i] = bone_index_by_name[source.bone_names[i + 1]:lower()] or -1
			end

			for i = 0, shdr.localseq_count - 1 do
				local seq = source.data + shdr.localseq_offset + i * SEQDESC_SIZE
				local seq_i32 = ffi.cast(I32, seq)
				local name = ffi.string(seq + seq_i32[1])
				local flags = seq_i32[3]
				local blend_count = seq_i32[14]

				if band(flags, SEQ_DELTA) ~= 0 and (not filter or filter(name)) then
					add_delta_clip(skeleton, source, seq, name, bone_map)
				end

				if
					band(flags, SEQ_DELTA) == 0 and
					blend_count > 0 and
					not (
						(
							not filter or
							filter(name)
						) and
						add_layered_clip(skeleton, source, seq, name)
					)
					and
					not skeleton.ClipsByName[name] and
					(
						not filter or
						filter(name)
					)
				then
					local anims = {}
					local usable = true
					local indices = ffi.cast(I16, seq + seq_i32[15])

					for b = 0, blend_count - 1 do
						local index = indices[b]
						local desc = source.data + shdr.localanim_offset + index * ANIMDESC_SIZE
						local desc_flags = ffi.cast(I32, desc + 12)[0]

						if
							band(desc_flags, ANIMDESC_DELTA) ~= 0 or
							band(desc_flags, ANIMDESC_FRAMEANIM) ~= 0 or
							(
								ffi.cast(I32, desc + 52)[0] ~= 0 and
								shdr.animblocks_count == 0
							)
						then
							usable = false

							break
						end

						anims[b + 1] = desc
					end

					if usable then
						local movement_x, movement_y, anim_durations = {}, {}, {}

						for b, desc in ipairs(anims) do
							movement_x[b], movement_y[b] = get_anim_movement(desc)
							local anim_frames = ffi.cast(I32, desc + 16)[0]
							local anim_fps = ffi.cast(F32, desc + 8)[0]
							anim_durations[b] = anim_frames > 1 and anim_fps > 0 and (anim_frames - 1) / anim_fps or 0
						end

						local first = anims[1]
						local frames = ffi.cast(I32, first + 16)[0]
						local fps = ffi.cast(F32, first + 8)[0]
						local group_size = {math.max(seq_i32[17], 1), math.max(seq_i32[18], 1)}
						local param_names = {}
						local param_start = {}
						local param_end = {}

						for axis = 1, 2 do
							local param = seq_i32[18 + axis]
							param_names[axis] = param >= 0 and source.pose_parameter_names[param] or nil
							param_start[axis] = ffi.cast(F32, seq + 84)[axis - 1]
							param_end[axis] = ffi.cast(F32, seq + 92)[axis - 1]

							if param_names[axis] and not skeleton.PoseParameterRanges[param_names[axis]] then
								skeleton.PoseParameterNames[#skeleton.PoseParameterNames + 1] = param_names[axis]
								skeleton.PoseParameterRanges[param_names[axis]] = {param_start[axis], param_end[axis]}
							end
						end

						skeleton:AddClip{
							Name = name,
							Duration = frames > 1 and fps > 0 and (frames - 1) / fps or 0,
							Loop = band(flags, SEQ_LOOPING) ~= 0,
							Weights = get_bone_weights(skeleton, source, seq, bone_map),
							Sample = sample_sequence,
							GetGroundSpeed = get_ground_speed,
							movement_x = movement_x,
							movement_y = movement_y,
							anim_durations = anim_durations,
							skeleton = skeleton,
							source = source,
							bone_map = bone_map,
							anims = anims,
							group_size = group_size,
							param_names = param_names,
							param_start = param_start,
							param_end = param_end,
						}
					end
				end
			end

			for _, include in ipairs(source.includes) do
				local ok, included = pcall(open_source, include)

				if ok then
					add_clips(included)
				else
					llog("%s includes %s, its animations are skipped: %s", source.path, include, included)
				end
			end
		end

		add_clips(root)
	end
	add_donor_animations = function(skeleton, path, filter, check_bones)
		local donor = open_source_by_path(path)

		if check_bones then
			local index_by_name = {}

			for i, name in ipairs(donor.bone_names) do
				index_by_name[name:lower()] = i - 1
			end

			for i, name in ipairs(skeleton.BoneNames) do
				local donor_index = index_by_name[name:lower()]

				if check_bones[name:lower()] and donor_index then
					local o = donor_index * 16
					local b = skeleton.BindLocal
					local k = (i - 1) * 7
					local dx, dy, dz = -donor.bones[o + 1] * SCALE, donor.bones[o + 2] * SCALE, -donor.bones[o] * SCALE
					local dot = b[k + 3] * -donor.bones[o + 13] + b[k + 4] * donor.bones[o + 14] + b[k + 5] * -donor.bones[o + 12] + b[k + 6] * donor.bones[o + 15]

					if
						math.abs(b[k] - dx) > 0.01 or
						math.abs(b[k + 1] - dy) > 0.01 or
						math.abs(b[k + 2] - dz) > 0.01 or
						math.abs(dot) < 0.9999
					then
						return false
					end
				end
			end
		end

		add_animations(skeleton, donor, filter)
		return true
	end
	load_skeleton = function(path, eyes)
		local main = open_source(path)
		local hdr = main.header

		if hdr.bone_count < 2 then return end

		local count = hdr.bone_count
		local total = count + #eyes
		local bind_local = ffi.new("float[?]", total * 7)
		local inverse_bind = ffi.new("float[?]", total * 12)
		local parents = {}
		local bone_names = table.copy(main.bone_names)

		for i = 0, count - 1 do
			local o = i * 16
			bind_local[i * 7] = -main.bones[o + 1] * SCALE
			bind_local[i * 7 + 1] = main.bones[o + 2] * SCALE
			bind_local[i * 7 + 2] = -main.bones[o] * SCALE
			bind_local[i * 7 + 3] = -main.bones[o + 13]
			bind_local[i * 7 + 4] = main.bones[o + 14]
			bind_local[i * 7 + 5] = -main.bones[o + 12]
			bind_local[i * 7 + 6] = main.bones[o + 15]
			parents[i + 1] = main.bone_parents[i + 1]
			local m = ffi.cast(F32, main.data + hdr.bone_offset + i * BONE_SIZE + 96)
			local rotation = conjugate{{m[0], m[1], m[2]}, {m[4], m[5], m[6]}, {m[8], m[9], m[10]}}
			local t = {m[3], m[7], m[11]}

			for row = 1, 3 do
				for column = 1, 3 do
					inverse_bind[i * 12 + (row - 1) * 4 + column - 1] = rotation[row][column]
				end

				inverse_bind[i * 12 + (row - 1) * 4 + 3] = SCALE * (R[row][1] * t[1] + R[row][2] * t[2] + R[row][3] * t[3])
			end
		end

		for k, eye in ipairs(eyes) do
			local i = count + k - 1
			local parent = inverse_bind + eye.bone * 12
			local ox, oy, oz = eye.origin[1], eye.origin[2], eye.origin[3]
			local m00, m01, m02, m10, m11, m12, m20, m21, m22 = parent[0],
			parent[1],
			parent[2],
			parent[4],
			parent[5],
			parent[6],
			parent[8],
			parent[9],
			parent[10]
			local trace = m00 + m11 + m22
			local qx, qy, qz, qw

			if trace > 0 then
				local k2 = math.sqrt(trace + 1) * 2
				qw, qx, qy, qz = k2 / 4, (m21 - m12) / k2, (m02 - m20) / k2, (m10 - m01) / k2
			elseif m00 > m11 and m00 > m22 then
				local k2 = math.sqrt(1 + m00 - m11 - m22) * 2
				qw, qx, qy, qz = (m21 - m12) / k2, k2 / 4, (m01 + m10) / k2, (m02 + m20) / k2
			elseif m11 > m22 then
				local k2 = math.sqrt(1 + m11 - m00 - m22) * 2
				qw, qx, qy, qz = (m02 - m20) / k2, (m01 + m10) / k2, k2 / 4, (m12 + m21) / k2
			else
				local k2 = math.sqrt(1 + m22 - m00 - m11) * 2
				qw, qx, qy, qz = (m10 - m01) / k2, (m02 + m20) / k2, (m12 + m21) / k2, k2 / 4
			end

			bind_local[i * 7] = m00 * ox + m01 * oy + m02 * oz + parent[3]
			bind_local[i * 7 + 1] = m10 * ox + m11 * oy + m12 * oz + parent[7]
			bind_local[i * 7 + 2] = m20 * ox + m21 * oy + m22 * oz + parent[11]
			bind_local[i * 7 + 3], bind_local[i * 7 + 4], bind_local[i * 7 + 5], bind_local[i * 7 + 6] = qx, qy, qz, qw
			inverse_bind[i * 12], inverse_bind[i * 12 + 5], inverse_bind[i * 12 + 10] = 1, 1, 1
			inverse_bind[i * 12 + 3], inverse_bind[i * 12 + 7], inverse_bind[i * 12 + 11] = -ox, -oy, -oz
			parents[i + 1] = eye.bone
			bone_names[i + 1] = "eye_" .. k
		end

		local skeleton = Skeleton.New{
			BoneNames = bone_names,
			Parents = parents,
			BindLocal = bind_local,
			InverseBind = inverse_bind,
		}
		-- attachments are points on bones (a hand's grip, a muzzle): a bone and a matrix in that bone's space
		skeleton.Attachments = {}

		for i = 0, hdr.attachment_count - 1 do
			local attachment = main.data + hdr.attachment_offset + i * ATTACHMENT_SIZE
			local fields = ffi.cast(I32, attachment)
			local m = ffi.cast(F32, attachment + 12)
			local rotation = conjugate{{m[0], m[1], m[2]}, {m[4], m[5], m[6]}, {m[8], m[9], m[10]}}
			local matrix = Matrix44():Identity()
			matrix.m00, matrix.m01, matrix.m02 = rotation[1][1], rotation[2][1], rotation[3][1]
			matrix.m10, matrix.m11, matrix.m12 = rotation[1][2], rotation[2][2], rotation[3][2]
			matrix.m20, matrix.m21, matrix.m22 = rotation[1][3], rotation[2][3], rotation[3][3]
			matrix.m30, matrix.m31, matrix.m32 = -m[7] * SCALE, m[11] * SCALE, -m[3] * SCALE
			skeleton.Attachments[ffi.string(attachment + fields[0]):lower()] = {bone = bone_names[fields[2] + 1], matrix = matrix}
		end

		if #eyes > 0 then skeleton.Eyes = {} end

		for k, eye in ipairs(eyes) do
			skeleton.Eyes[k] = {
				name = "eye_" .. k,
				radius = eye.radius * mdl_codec.EYE_RADIUS_SCALE,
				up = eye.up,
				forward = eye.forward,
				upper_descs = eye.upper_descs,
				lower_descs = eye.lower_descs,
				upper_targets = eye.upper_targets,
				lower_targets = eye.lower_targets,
				upper_lid_desc = eye.upper_lid_desc,
				lower_lid_desc = eye.lower_lid_desc,
			}
		end

		add_animations(skeleton, main)
		return skeleton
	end
	-- a bone names the solid it moves; a solid no bone names goes with the bone of its own name, as Source pairs them
	get_solid_frames = function(path, skeleton, solids)
		local main = open_source(path)
		local hdr = main.header
		local bind = skeleton.BindLocal
		local rotations, positions, bone_of_solid = {}, {}, {}

		for i = 0, hdr.bone_count - 1 do
			local rotation = Quat(bind[i * 7 + 3], bind[i * 7 + 4], bind[i * 7 + 5], bind[i * 7 + 6])
			local position = Vec3(bind[i * 7], bind[i * 7 + 1], bind[i * 7 + 2])
			local parent = skeleton.parents[i]

			if parent >= 0 then
				position = positions[parent] + rotations[parent]:VecMul(position)
				rotation = rotations[parent] * rotation
			end

			rotations[i], positions[i] = rotation, position
			local solid_index = ffi.cast(I32, main.data + hdr.bone_offset + i * BONE_SIZE + 172)[0] + 1

			if not bone_of_solid[solid_index] then bone_of_solid[solid_index] = i end
		end

		for solid_index, solid in ipairs(solids) do
			if not bone_of_solid[solid_index] then
				for i, name in ipairs(skeleton.BoneNames) do
					if name:lower() == solid.name:lower() then bone_of_solid[solid_index] = i - 1 end
				end
			end
		end

		local root = bone_of_solid[1]
		local inverse_root = rotations[root]:GetConjugated()
		local frames = {}

		for solid_index, bone in pairs(bone_of_solid) do
			local rotation = inverse_root * rotations[bone]
			frames[solid_index] = {
				rotation = rotation,
				position = inverse_root:VecMul(positions[bone] - positions[root]),
				is_identity = math.abs(rotation.w) > 0.999999,
				bone = bone,
				bone_rotation = rotations[bone],
				bone_position = positions[bone],
			}
		end

		return frames
	end
	-- Source draws a model nothing animates in the first frame of sequence 0. When that pose is the bind pose moved as a
	-- whole, within a degree and a centimetre (weapons whose idle turns the root bone), the mesh is moved to it and the roots' bind
	-- pose rebased on it, so the model looks the same unanimated and skinning still lands where the clips put the bones.
	-- Ragdolls are left alone: an animator or physics always poses them, and their bind pose is the reference that
	-- retargeting and donor animations compare against
	rebase_to_default_pose = function(path, skeleton)
		local main = open_source(path)
		local hdr = main.header

		if hdr.localseq_count == 0 then return end

		local seq = main.data + hdr.localseq_offset
		local clip = skeleton.ClipsByName[ffi.string(seq + ffi.cast(I32, seq)[1])]

		if not clip then return end

		local count = skeleton.BoneCount
		local parents = skeleton.parents

		local function to_model(data)
			local rotations, positions = {}, {}

			for i = 0, count - 1 do
				local o = i * 7
				local rotation = Quat(data[o + 3], data[o + 4], data[o + 5], data[o + 6])
				local position = Vec3(data[o], data[o + 1], data[o + 2])
				local parent = parents[i]

				if parent >= 0 then
					position = positions[parent] + rotations[parent]:VecMul(position)
					rotation = rotations[parent] * rotation
				end

				rotations[i], positions[i] = rotation, position
			end

			return rotations, positions
		end

		local bind_rotations, bind_positions = to_model(skeleton.BindLocal)
		local pose_rotations, pose_positions = to_model(skeleton:NewPose():Sample(clip, 0, {}).data)
		local rotation = pose_rotations[0] * bind_rotations[0]:GetConjugated()
		local position = pose_positions[0] - rotation:VecMul(bind_positions[0])

		if math.abs(rotation.w) > 0.99999 and position:GetLength() < 1e-6 then return end

		for i = 1, count - 1 do
			local moved = rotation * bind_rotations[i]

			if
				math.abs(moved:Dot(pose_rotations[i])) < 0.9999 or
				(
					rotation:VecMul(bind_positions[i]) + position - pose_positions[i]
				):GetLength() > 0.01
			then
				return
			end
		end

		local bind = skeleton.BindLocal
		local inverse_bind = skeleton.InverseBind

		for i = 0, count - 1 do
			if parents[i] < 0 then
				local o = i * 7
				local local_position = rotation:VecMul(Vec3(bind[o], bind[o + 1], bind[o + 2])) + position
				local local_rotation = rotation * Quat(bind[o + 3], bind[o + 4], bind[o + 5], bind[o + 6])
				bind[o], bind[o + 1], bind[o + 2] = local_position.x, local_position.y, local_position.z
				bind[o + 3], bind[o + 4], bind[o + 5], bind[o + 6] = local_rotation.x, local_rotation.y, local_rotation.z, local_rotation.w
			end

			-- model to bone space, now from the moved mesh: each row r of R becomes (rotation * r), t becomes t - R' * position
			local m = i * 12

			for row = 0, 2 do
				local r = m + row * 4
				local moved = rotation:VecMul(Vec3(inverse_bind[r], inverse_bind[r + 1], inverse_bind[r + 2]))
				inverse_bind[r], inverse_bind[r + 1], inverse_bind[r + 2] = moved.x, moved.y, moved.z
				inverse_bind[r + 3] = inverse_bind[r + 3] - moved:GetDot(position)
			end
		end

		return rotation, position
	end
	get_root_offset = function(path)
		local main = open_source(path)
		local hdr = main.header

		if hdr.bone_count ~= 1 or hdr.localseq_count == 0 then return end

		local seq = ffi.cast(I32, main.data + hdr.localseq_offset)
		local desc = main.data + hdr.localanim_offset + ffi.cast(I16, ffi.cast(U8, seq) + seq[15])[0] * ANIMDESC_SIZE
		local desc_flags = ffi.cast(I32, desc + 12)[0]

		if
			band(desc_flags, ANIMDESC_ALLZEROS + ANIMDESC_DELTA + ANIMDESC_FRAMEANIM) ~= 0 or
			ffi.cast(I32, desc + 52)[0] ~= 0
		then
			return
		end

		local o = ffi.cast(F32, main.bones)
		local bind_position = Vec3(-o[1] * SCALE, o[2] * SCALE, -o[0] * SCALE)
		local bind_rotation = Quat(-o[13], o[14], -o[12], o[15])
		local pose = ffi.new(
			"float[7]",
			bind_position.x,
			bind_position.y,
			bind_position.z,
			bind_rotation.x,
			bind_rotation.y,
			bind_rotation.z,
			bind_rotation.w
		)
		decode_frame(main, desc, 0, ffi.new("int32_t[1]"), pose)
		local rotation = Quat(pose[3], pose[4], pose[5], pose[6]) * bind_rotation:GetConjugated()
		local position = Vec3(pose[0], pose[1], pose[2]) - rotation:VecMul(bind_position)

		if math.abs(rotation.w) > 0.99999 and position:GetLength() < 1e-6 then
			return
		end

		return rotation, position
	end
	get_single_bone = function(path)
		local main = open_source(path)

		if main.header.bone_count ~= 1 then return end

		local o = ffi.cast(F32, main.bones)
		local position = Vec3(-o[1] * SCALE, o[2] * SCALE, -o[0] * SCALE)
		local rotation = Quat(-o[13], o[14], -o[12], o[15])
		local moved_rotation, moved_position = get_root_offset(path)
		local name = main.bone_names[1]

		if moved_rotation then
			return moved_rotation * rotation,
			moved_rotation:VecMul(position) + moved_position,
			name
		end

		return rotation, position, name
	end
end

local copy_array
local job_source = [=[
	local input = ...
	local ffi = require("ffi")
	local mdl = import("lua/codecs/mdl.lua")
	local vvd = import("lua/codecs/vvd.lua")
	local vtx = import("lua/codecs/vtx.lua")
	local phy = import("lua/codecs/phy.lua")
	local blob = import("goluwa/codecs/internal/blob.lua")
	local source = import("goluwa/static_world/units.lua")
	local convex_hull = import("goluwa/physics/convex_hull.lua")
	local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
	local Vec3 = import("goluwa/structs/vec3.lua")
	local builder = blob.New()
	local mdl_meta, mdl_blob = assert(mdl.Decode(input.mdl))
	local result = {mdl = mdl_meta}

	if mdl_blob then result.mdl_offset = builder:Add(mdl_blob) end

	if input.phy then
		local decoded = assert(phy.Decode(input.phy))
		local solids = decoded.solids
		local children = {}
		local mass = 0
		local surface_property
		local solid_infos = {}
		local damping = 0
		local rotation_damping = 0

		for solid_index, solid in ipairs(solids) do
			local weight = solid.mass or 1
			solid_infos[solid_index] = {
				weight = weight,
				mass_center = {solid.mass_center[1], solid.mass_center[2], solid.mass_center[3]},
				name = solid.name,
				damping = solid.damping or 0,
				rotation_damping = solid.rotation_damping or 0,
			}
			damping = damping + (solid.damping or 0) * weight
			rotation_damping = rotation_damping + (solid.rotation_damping or 0) * weight
			mass = mass + weight
			surface_property = surface_property or solid.surface_property
		end

		damping = damping / mass
		rotation_damping = rotation_damping / mass

		for solid_index, solid in ipairs(solids) do
			for _, flat in ipairs(solid.ledges) do
				local points = {}
				local min = Vec3(math.huge, math.huge, math.huge)
				local max = Vec3(-math.huge, -math.huge, -math.huge)

				for i = 1, #flat, 3 do
					local point = Vec3(flat[i], flat[i + 1], flat[i + 2])
					points[#points + 1] = point
					min.x, min.y, min.z = math.min(min.x, point.x), math.min(min.y, point.y), math.min(min.z, point.z)
					max.x, max.y, max.z = math.max(max.x, point.x), math.max(max.y, point.y), math.max(max.z, point.z)
				end

				local center = (min + max) * 0.5

				for i, point in ipairs(points) do
					points[i] = point - center
				end

				local hull = convex_hull.Normalize(points)

				if hull then
					children[#children + 1] = {
						hull = convex_hull.ToPlain(hull),
						position = {center.x, center.y, center.z},
						solid = solid_index,
					}
				end
			end
		end

		if children[1] then
			local inertia

			if #solids == 1 then
				local ri = solids[1].rotation_inertia
				local k = mass * source.phy_to_meters * source.phy_to_meters
				inertia = {ri[3] * k, ri[2] * k, ri[1] * k}
			end

			result.physics = {
				children = children,
				solids = solid_infos,
				constraints = decoded.constraints,
				self_collision = decoded.self_collision,
				mass = solids[1].mass and mass or mdl_meta.mass,
				surface_property = surface_property,
				damping = damping,
				rotation_damping = rotation_damping,
				inertia = inertia,
			}
		end
	end

	if input.meshes and mdl_meta.bodypart_count > 0 then
		assert(input.vvd, input.vvd_error)
		assert(input.vtx, input.vtx_error)
		local vvd_meta, vertices = assert(vvd.Decode(input.vvd))
		local vtx_meta, vtx_blob = assert(vtx.Decode(input.vtx, mdl_meta.version >= 49 and 33 or 25))
		local vertex_count = vvd_meta.count
		local vertex_lods = vvd_meta.vertex_lods
		local skinned = mdl_meta.bone_count >= 2
		result.meshes = {}
		result.skins = {}
		local lod_vertex_sets = {}

		local function get_vertex_set(lod_index)
			local set = lod_vertex_sets[lod_index]

			if set then return set end

			local rank = ffi.new("uint32_t[?]", vertex_count + 1)
			local source = ffi.new("uint32_t[?]", math.max(vertex_count, 1))
			local count = 0

			for i = 0, vertex_count - 1 do
				rank[i] = count

				if vertex_lods[i] >= lod_index then
					source[count] = i
					count = count + 1
				end
			end

			rank[vertex_count] = count
			set = {rank = rank, source = source, count = count, same_as_full = count == vertex_count}
			lod_vertex_sets[lod_index] = set
			return set
		end

		local eye_material = import("goluwa/render3d/material/eye.lua")
		local EYE_MAX_INDICES = 1500
		local EYE_IRIS_RADIUS = 1.015
		local EYE_SCLERA_RADIUS = 1
		local EYE_SCLERA_ANGLE = math.rad(100)
		-- how much of the width of an iris texture its iris takes
		local EYE_IRIS_TEXTURE_SHARE = 0.82

		-- with an iris_size it is the eyeball the eye shader (material/eye.lua) draws all of: bulged where the cornea is and
		-- with the side axis of the eye as its tangent
		local function build_eye_sphere(eye, rings, segments, max_angle, radius_scale, uv_scale, iris_size)
			local ox, oy, oz = eye.origin[1], eye.origin[2], eye.origin[3]
			local fx, fy, fz = eye.forward[1], eye.forward[2], eye.forward[3]
			local ux, uy, uz = eye.up[1], eye.up[2], eye.up[3]
			local rx, ry, rz = uy * fz - uz * fy, uz * fx - ux * fz, ux * fy - uy * fx
			local count = (rings + 1) * (segments + 1)
			local packed = vertex_math.VertexType(count)
			local radius = eye.radius * mdl.EYE_RADIUS_SCALE * radius_scale

			for i = 0, rings do
				local theta = max_angle * (iris_size and (i / rings) ^ 1.3 or i / rings)
				local st, ct = math.sin(theta), math.cos(theta)
				local radius, normal_s, normal_c = radius, st, ct

				if iris_size then
					local lift, angle = eye_material.GetCornea(theta, iris_size)
					radius = radius * (1 + lift)
					normal_s, normal_c = math.sin(angle), math.cos(angle)
				end

				for j = 0, segments do
					local phi = math.pi * 2 * j / segments
					local cp, sp = math.cos(phi) * st, math.sin(phi) * st
					local nx = ct * fx + cp * rx + sp * ux
					local ny = ct * fy + cp * ry + sp * uy
					local nz = ct * fz + cp * rz + sp * uz
					local v = packed[i * (segments + 1) + j]
					v.position[0], v.position[1], v.position[2] = ox + nx * radius, oy + ny * radius, oz + nz * radius
					v.uv[0], v.uv[1] = 0.5 + cp * uv_scale, 0.5 - sp * uv_scale

					if iris_size then
						local c, s = math.cos(phi) * normal_s, math.sin(phi) * normal_s
						nx = normal_c * fx + c * rx + s * ux
						ny = normal_c * fy + c * ry + s * uy
						nz = normal_c * fz + c * rz + s * uz
					end

					v.normal[0], v.normal[1], v.normal[2] = nx, ny, nz
				end
			end

			local index_count = rings * segments * 6
			local indices = ffi.new("uint16_t[?]", index_count)
			local n = 0

			for i = 0, rings - 1 do
				for j = 0, segments - 1 do
					local a = i * (segments + 1) + j
					local b = a + segments + 1
					indices[n], indices[n + 1], indices[n + 2] = a, a + 1, b
					indices[n + 3], indices[n + 4], indices[n + 5] = a + 1, b + 1, b
					n = n + 6
				end
			end

			vertex_math.BuildTangents(packed, count, indices, index_count)

			if iris_size then
				for i = 0, count - 1 do
					local tangent = packed[i].tangent
					tangent[0], tangent[1], tangent[2], tangent[3] = rx, ry, rz, 1
				end
			end

			return packed, count, indices, index_count
		end

		for body_part_i, body_part in ipairs(vtx_meta.body_parts) do
			for model_i, model in ipairs(body_part.models) do
				local model_info = mdl_meta.bodypart_models[body_part_i][model_i]

				for lod_i, lod in ipairs(model.lods) do
					if lod.meshes[1] and (lod_i == 1 or lod.switch_point >= 0) then
						local lod_index = lod_i - 1
						local set = get_vertex_set(lod_index)
						local set_count = set.count
						local index_size = set_count > 65535 and 4 or 2
						local index_ctype = index_size == 4 and "uint32_t" or "uint16_t"
						local skin_key

						if skinned then
							skin_key = body_part_i .. ":" .. model_i .. ":" .. (set.same_as_full and 0 or lod_index)

							if not result.skins[skin_key] then
								local bone_indices = ffi.new("uint8_t[?]", set_count * 4)
								local bone_weights = ffi.new("float[?]", set_count * 4)

								for i = 0, set_count - 1 do
									local v = vertices[set.source[i]]

									if v.bone_count == 0 then bone_weights[i * 4] = 1 end

									for k = 0, math.min(v.bone_count, 3) - 1 do
										bone_indices[i * 4 + k] = v.bone_ids[k]
										bone_weights[i * 4 + k] = v.bone_weights[k]
									end
								end

								result.skins[skin_key] = {
									bone_indices = builder:Add(bone_indices),
									bone_weights = builder:Add(bone_weights),
									vertex_count = set_count,
									flexes = set.same_as_full,
								}
							end
						end

						local base_packed = vertex_math.VertexType(set_count)

						for i = 0, set_count - 1 do
							local v, p = vertices[set.source[i]], base_packed[i]

							for k = 0, 2 do
								p.position[k] = v.pos[k]
								p.normal[k] = v.normal[k]
							end

							p.uv[0], p.uv[1] = v.uv[0], v.uv[1]
						end

						local packed_size = ffi.sizeof(base_packed[0]) * set_count

						for mesh_i, mesh_data in ipairs(lod.meshes) do
							local mesh_info = model_info.meshes[mesh_i]
							local index_count = mesh_data.count
							local eye

							if index_count > 0 and index_count <= EYE_MAX_INDICES and model_info.eyeballs[1] then
								local first = set.rank[model_info.vertex_start + mesh_info.vertex_offset]
								local ids = ffi.cast("const uint16_t *", vtx_blob + mesh_data.offset)
								local lo_x, lo_y, lo_z = math.huge, math.huge, math.huge
								local hi_x, hi_y, hi_z = -math.huge, -math.huge, -math.huge
								local sum_nx, sum_ny, sum_nz = 0, 0, 0

								for i = 0, index_count - 1 do
									local vertex = base_packed[ids[i] + first]
									local position, normal = vertex.position, vertex.normal
									sum_nx, sum_ny, sum_nz = sum_nx + normal[0], sum_ny + normal[1], sum_nz + normal[2]
									lo_x, hi_x = math.min(lo_x, position[0]), math.max(hi_x, position[0])
									lo_y, hi_y = math.min(lo_y, position[1]), math.max(hi_y, position[1])
									lo_z, hi_z = math.min(lo_z, position[2]), math.max(hi_z, position[2])
								end

								local extent = math.max(hi_x - lo_x, hi_y - lo_y, hi_z - lo_z)
								local cx, cy, cz = (lo_x + hi_x) / 2, (lo_y + hi_y) / 2, (lo_z + hi_z) / 2

								for _, candidate in ipairs(model_info.eyeballs) do
									local o = candidate.origin
									local dx, dy, dz = cx - o[1], cy - o[2], cz - o[3]

									if
										extent < candidate.radius * 6 and
										math.sqrt(dx * dx + dy * dy + dz * dz) < candidate.radius * 2.5
									then
										eye = candidate
									end
								end

								if eye and not eye.oriented then
									local f = eye.forward
									eye.oriented = true

									if f[1] * sum_nx + f[2] * sum_ny + f[3] * sum_nz < 0 then
										f[1], f[2], f[3] = -f[1], -f[2], -f[3]
									end
								end
							end

							if eye and (index_count > 0 or lod_i == 1) then
								local rings, segments = 24, 32

								if lod_i > 2 then rings, segments = 6, 12 end

								local iris_angle = math.asin(math.min(0.845 / eye.iris_scale, 0.9))

								local iris_size = EYE_IRIS_TEXTURE_SHARE * math.sin(iris_angle)

								for _, iris in ipairs{false, true} do
									local packed, count, indices, indices_count = build_eye_sphere(
										eye,
										iris and rings / 2 or rings,
										segments,
										iris and iris_angle or EYE_SCLERA_ANGLE,
										iris and EYE_IRIS_RADIUS or EYE_SCLERA_RADIUS,
										iris and 0.5 / math.sin(iris_angle) or 0.5,
										not iris and iris_size or nil
									)
									local eye_skin_key

									if skinned then
										eye_skin_key = "eye:" .. body_part_i .. ":" .. model_i .. ":" .. lod_index .. ":" .. tostring(iris) .. ":" .. eye.virtual_bone
										local bone_indices = ffi.new("uint8_t[?]", count * 4)
										local bone_weights = ffi.new("float[?]", count * 4)

										for i = 0, count - 1 do
											bone_indices[i * 4] = eye.virtual_bone
											bone_weights[i * 4] = 1
										end

										result.skins[eye_skin_key] = {
											bone_indices = builder:Add(bone_indices),
											bone_weights = builder:Add(bone_weights),
											vertex_count = count,
											flexes = false,
										}
									end

									result.meshes[#result.meshes + 1] = {
										body_part = body_part_i,
										model = model_i,
										lod = lod_index,
										switch_point = lod.switch_point,
										skin = eye_skin_key,
										material = mesh_info.material,
										eye_iris = iris,
										eye_iris_size = iris_size,
										vertex_count = count,
										index_size = 2,
										index_count = indices_count,
										vertex_offset = builder:Add(packed),
										index_offset = builder:Add(indices, indices_count * 2),
									}
								end
							elseif index_count > 0 or lod_i == 1 then
								local vertex_offset = set.rank[model_info.vertex_start + mesh_info.vertex_offset]
								local ids = ffi.cast("const uint16_t *", vtx_blob + mesh_data.offset)
								local indices = ffi.new(index_ctype .. "[?]", math.max(index_count, 1))

								for i = 0, index_count - 1 do
									indices[i] = ids[i] + vertex_offset
								end

								local packed = vertex_math.VertexType(set_count)
								ffi.copy(packed, base_packed, packed_size)
								vertex_math.BuildTangents(packed, set_count, indices, index_count)
								result.meshes[#result.meshes + 1] = {
									body_part = body_part_i,
									model = model_i,
									lod = lod_index,
									switch_point = lod.switch_point,
									skin = skin_key,
									material = mesh_info.material,
									vertex_count = set_count,
									index_size = index_size,
									index_count = index_count,
									vertex_offset = builder:Add(packed),
									index_offset = builder:Add(indices, index_count * index_size),
								}
							end
						end
					end
				end
			end
		end
	end

	return result, builder:Finish()
]=]

do
	local array_types = {
		uint8_t = ffi.typeof("uint8_t[?]"),
		uint16_t = ffi.typeof("uint16_t[?]"),
		uint32_t = ffi.typeof("uint32_t[?]"),
		float = ffi.typeof("float[?]"),
	}
	local element_sizes = {uint8_t = 1, uint16_t = 2, uint32_t = 4, float = 4}

	function copy_array(blob_table, ctype, offset, count)
		local array = array_types[ctype](math.max(count, 1))

		if count > 0 then
			ffi.copy(array, blob_table.ptr + offset, count * element_sizes[ctype])
		end

		return array
	end
end

local mdl_decoder = {job = job_source}
mdl_decoder.AddAnimations = add_donor_animations

function mdl_decoder.LoadSkeleton(path)
	return load_skeleton(path, {})
end

-- the skeleton with its bones where the model is drawn when nothing animates it: the bind pose, moved to the
-- first frame of the first sequence where the model is (see rebase_to_default_pose). Not for a ragdoll
function mdl_decoder.LoadDrawnSkeleton(path)
	local skeleton = load_skeleton(path, {})

	if skeleton then rebase_to_default_pose(path, skeleton) end

	return skeleton
end

-- the rotation and position, in the model as it is drawn, of the bone of a model that has only one, and the
-- bone's name; nothing for a model with more (LoadSkeleton has those). Such a model is not skinned, but its bone
-- still has its own axes
function mdl_decoder.GetSingleBone(path)
	return get_single_bone((path:gsub("%.mdl$", "")))
end

function mdl_decoder.Gather(path, full_path)
	local companion_path = path

	if full_path:ends_with(".mdl") then
		full_path = full_path:sub(1, -#".mdl" - 1)
	end

	if companion_path:ends_with(".mdl") then
		companion_path = companion_path:sub(1, -#".mdl" - 1)
	end

	local input = {meshes = render.IsInitialized(), mdl = read_file(full_path, ".mdl")}
	local size = #input.mdl
	local ok, phy_data = pcall(read_file, companion_path, ".phy")

	if ok and #phy_data > 0 then
		input.phy = phy_data
		size = size + #phy_data
	end

	if input.meshes then
		ok, input.vvd = pcall(read_file, companion_path, ".vvd")

		if ok then
			size = size + #input.vvd
		else
			input.vvd, input.vvd_error = nil, input.vvd
		end

		ok, input.vtx = pcall(read_file, companion_path, ".dx90.vtx", ".dx80.vtx", ".sw.vtx")

		if ok then
			size = size + #input.vtx
		else
			input.vtx, input.vtx_error = nil, input.vtx
		end
	end

	return input, size
end

local function load_material(mdl, index, eye_variant, surface_property)
	local material_path = mdl.materials[index]

	if not material_path then return nil end

	if material_path:find("/", nil, true) or material_path:find("\\", nil, true) then
		material_path = vfs.FindMixedCasePath("materials/" .. material_path .. ".vmt") or material_path
	else
		for _, dir in ipairs(mdl.texturedir) do
			local new_path = vfs.FindMixedCasePath(dir.path .. material_path .. ".vmt")

			if new_path then
				material_path = new_path

				break
			end
		end
	end

	local material = vmt_material.FromVMT(material_path, nil, eye_variant)
	vmt_material.SetModelSurfaceProperty(material, surface_property)
	return material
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
	bounds_callback,
	skins_callback
)
	local models = {}

	if full_path:ends_with(".mdl") then
		full_path = full_path:sub(1, -#".mdl" - 1)
	end

	local mdl = meta.mdl

	for _, model_flexes in ipairs(mdl.bodypart_models) do
		for _, model in ipairs(model_flexes) do
			for _, flex in ipairs(model.flexes) do
				flex.Indices = copy_array(blob_table, "uint32_t", meta.mdl_offset + flex.indices_offset, flex.Count)
				flex.Deltas = copy_array(blob_table, "float", meta.mdl_offset + flex.deltas_offset, flex.Count * 6)
				flex.Sides = copy_array(blob_table, "uint8_t", meta.mdl_offset + flex.sides_offset, flex.Count)
			end
		end
	end

	if not meta.physics then
		local min, max = mdl.hull_min, mdl.hull_max

		if min[1] == max[1] and min[2] == max[2] and min[3] == max[3] then
			min, max = mdl.view_bbmin, mdl.view_bbmax
		end

		local a = units.PositionToEngine(Vec3(min[1], min[2], min[3]))
		local b = units.PositionToEngine(Vec3(max[1], max[2], max[3]))
		bounds_callback(
			Vec3(math.min(a.x, b.x), math.min(a.y, b.y), math.min(a.z, b.z)),
			Vec3(math.max(a.x, b.x), math.max(a.y, b.y), math.max(a.z, b.z))
		)
	end

	local eyes = {}

	for _, body_part in ipairs(mdl.bodypart_models) do
		for _, model in ipairs(body_part) do
			for _, eye in ipairs(model.eyeballs) do
				eyes[#eyes + 1] = eye
			end
		end
	end

	local skeleton = load_skeleton(full_path, eyes)
	local root_rotation, root_position

	if meta.physics then
		local physics = meta.physics
		local solid_frames = skeleton and get_solid_frames(full_path, skeleton, physics.solids)
		local center_of_mass = Vec3(0, 0, 0)
		local total_weight = 0

		for solid_index, solid in ipairs(physics.solids) do
			local mass_center = Vec3(solid.mass_center[1], solid.mass_center[2], solid.mass_center[3])
			local frame = solid_frames and solid_frames[solid_index]

			if frame then
				mass_center = frame.rotation:VecMul(mass_center) + frame.position
			end

			center_of_mass = center_of_mass + mass_center * solid.weight
			total_weight = total_weight + solid.weight
		end

		center_of_mass = center_of_mass / total_weight
		local children = {}

		for i, child in ipairs(physics.children) do
			local hull = convex_hull.FromPlain(child.hull)
			local center = Vec3(child.position[1], child.position[2], child.position[3])
			local frame = solid_frames and solid_frames[child.solid]

			if frame and not frame.is_identity then
				local vertices = {}

				for j, vertex in ipairs(hull.vertices) do
					vertices[j] = frame.rotation:VecMul(vertex)
				end

				hull = convex_hull.Normalize(vertices)
			end

			if frame then center = frame.rotation:VecMul(center) + frame.position end

			children[i] = {ConvexHull = hull, Position = center - center_of_mass}
		end

		local ragdoll

		if solid_frames and physics.constraints[1] then
			ragdoll = {
				solids = {},
				constraints = physics.constraints,
				self_collision = physics.self_collision,
			}

			for solid_index, solid in ipairs(physics.solids) do
				ragdoll.solids[solid_index] = {
					name = solid.name,
					bone = skeleton.BoneNames[solid_frames[solid_index].bone + 1],
					weight = solid.weight,
					damping = solid.damping,
					rotation_damping = solid.rotation_damping,
					mass_center = Vec3(solid.mass_center[1], solid.mass_center[2], solid.mass_center[3]),
					bone_position = solid_frames[solid_index].bone_position,
					bone_rotation = solid_frames[solid_index].bone_rotation,
					children = {},
				}
			end

			for _, child in ipairs(physics.children) do
				local list = ragdoll.solids[child.solid].children
				list[#list + 1] = {
					ConvexHull = convex_hull.FromPlain(child.hull),
					Position = Vec3(child.position[1], child.position[2], child.position[3]),
				}
			end
		end

		physics_callback{
			children = children,
			ragdoll = ragdoll,
			mass = physics.mass,
			surface_property = physics.surface_property,
			center_of_mass = center_of_mass,
			damping = physics.damping,
			rotation_damping = physics.rotation_damping,
			inertia = physics.inertia and
				Vec3(physics.inertia[1], physics.inertia[2], physics.inertia[3]) or
				nil,
		}
	end

	if skeleton and not (meta.physics and meta.physics.constraints[1]) then
		root_rotation, root_position = rebase_to_default_pose(full_path, skeleton)

		if root_rotation then
			for _, model_flexes in ipairs(mdl.bodypart_models) do
				for _, model in ipairs(model_flexes) do
					for _, flex in ipairs(model.flexes) do
						local deltas = flex.Deltas

						for o = 0, flex.Count * 6 - 1, 3 do
							local moved = root_rotation:VecMul(Vec3(deltas[o], deltas[o + 1], deltas[o + 2]))
							deltas[o], deltas[o + 1], deltas[o + 2] = moved.x, moved.y, moved.z
						end
					end
				end
			end
		end
	elseif not skeleton then
		root_rotation, root_position = get_root_offset(full_path)
	end

	if skeleton then
		if mdl.flex then mdl.flex.Compute = run_flex_rules end

		skeleton.Flex = mdl.flex
		skeleton_callback(skeleton)
	end

	if not meta.meshes then return models end

	local surface_property = meta.physics and meta.physics.surface_property
	local material_skins = {}
	local eye_slots = {}

	for skin = 2, #mdl.skin_families do
		local family = mdl.skin_families[skin]
		material_skins[skin - 1] = setmetatable(
			{},
			{
				__index = function(slots, slot)
					local index = family[slot]

					if not index or index == mdl.skin_families[1][slot] then return nil end

					slots[slot] = load_material(mdl, index, eye_slots[slot], surface_property)
					return slots[slot]
				end,
			}
		)
	end

	skins_callback(material_skins)
	local skins = {}

	for _, mesh_info in ipairs(meta.meshes) do
		local skin

		if skeleton then
			skin = skins[mesh_info.skin]

			if not skin then
				local skin_info = meta.skins[mesh_info.skin]
				local count = skin_info.vertex_count
				skin = {
					BoneIndices = copy_array(blob_table, "uint8_t", skin_info.bone_indices, count * 4),
					BoneWeights = copy_array(blob_table, "float", skin_info.bone_weights, count * 4),
					Flexes = skin_info.flexes and
						mdl.bodypart_models[mesh_info.body_part][mesh_info.model].flexes or
						{},
				}
				skins[mesh_info.skin] = skin
			end
		end

		if root_rotation then
			vertex_math.Transform(
				ffi.cast(vertex_math.VertexPointer, blob_table.ptr + mesh_info.vertex_offset),
				mesh_info.vertex_count,
				root_rotation,
				root_position
			)
		end

		tasks.Wait()
		local mesh = packed_mesh.ToPolygon(mesh_info, blob_table)
		mesh:SetName(full_path)
		mesh:SetLODLevel(mesh_info.lod)
		mesh:SetLODDistance(mesh_info.switch_point * lod.SOURCE_SWITCH_TO_RADII)
		local slot = mesh_info.material + 1
		local eye_variant

		if mesh_info.eye_iris then
			-- only drawn where the eye shader can not draw the eyeball, so it keeps out of the skins
			eye_variant = "iris"
		else
			mesh:SetMaterialSlot(slot)

			if mesh_info.eye_iris_size then
				eye_variant = string.format("eyeball:%.3f", mesh_info.eye_iris_size)
				eye_slots[slot] = eye_variant
			end
		end

		local material = load_material(mdl, mdl.skin_families[1][slot], eye_variant, surface_property)
		mesh.Skin = skin
		mesh_callback(mesh, material)
		list.insert(models, mesh)
	end

	return models
end

model_loader.AddThreadedDecoder("mdl", mdl_decoder)
return mdl_decoder
