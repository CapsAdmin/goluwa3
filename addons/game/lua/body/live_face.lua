local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local thread_lane = import("goluwa/thread_lane.lua")
local threads = import("goluwa/bindings/threads.lua")
local POSITION = vertex_layout.Get("position").group_float_offset
local NORMAL = vertex_layout.Get("normal").group_float_offset
local WORDS = vertex_layout.CoreStride / 4
-- shows another face or body on a model that is there, while the sliders are moved: the model is skinned from vertices of its own instead of those
-- that all with the same build share. Where they are is worked out on a thread (live_face_job.lua), so it is some frames
-- behind. The expressions, the lashes and so on are still those of the face it was made with, so it is made again after that. The one that is
-- made then can take its place (Follow), and this goes on from the first one, which is all its thread knows
local live_face = {}
local META = {}
META.__index = META
-- the gpu can still read what was written the last frames
local BUFFERS = 3
local lane = thread_lane.New[[
	return import("lua/body/live_face_job.lua").Run(...)
]]

function live_face.IsAvailable()
	return thread_lane.IsAvailable()
end

-- of a model of the library of bodies with a head of its own, and the build it was made with. same is a string that is the same for
-- all that differ from it only in the sliders, data is the outfit (dressing.Resolve). on_moved(size, offset, worn) is how the hair goes along: how
-- much larger it is along its axes, and by how much it is moved after that, and what cloth hangs from and lies on (SetWorn of the component
-- cloth). A head without a body has no data and no on_moved
function live_face.New(generator, config, build, same, data, on_moved)
	local self = setmetatable(
		{
			generator = generator,
			config = config or {},
			build = build,
			same = same,
			data = data,
			on_moved = on_moved,
			at = 0,
		},
		META
	)
	self:Start()
	return self
end

-- goes on from the model that is there now
function META:Start()
	local version = import("lua/body/body.lua").GetVersion(self.generator)
	self.input = {
		key = table.serialize_sorted{self.generator, version, self.config, self.build},
		generator = self.generator,
		config = self.config,
		version = version,
		build = self.build,
		same = self.generator .. version .. self.same,
		data = self.data,
	}
	self.buffers = {}
	self.skinned = nil
	-- how the hair of the model that is there differs from that of the one this started from
	self.hair_size, self.hair_offset = {1, 1, 1}, {0, 0, 0}
end

-- the model that is there is another one now, which only has other sliders
function META:Follow(generator, config, build)
	self.generator, self.config, self.build = generator, config or {}, build
	self:Unbind()
	-- its hair is fitted to it, so that has to be known before the hair is moved again
	self.is_measuring = true
	self:Run()
end

-- its meshes are on another rig
function META:Unbind()
	self:Restore()
	self.rig, self.skinned = nil, nil
end

-- works out what goes along with what, so that the first Set is as quick as the others
function META:Prepare()
	self.wanted, self.input.is_first = self.input.build, true
	self:Run()
end

-- the face of another build, on the model that rig is of
function META:Set(rig, build)
	self.rig, self.wanted = rig, build
	self:Run()
end

function META:Run()
	if self.job or not (self.wanted or self.is_measuring) then return end

	local is_measuring = self.is_measuring
	self.is_measuring = nil

	if is_measuring then
		self.input.to = self.build
	else
		self.input.to = self.wanted
		self.wanted = nil
	end

	self.input.shown = self.build
	self.job_measures = is_measuring
	self.job = lane:Run(self.input, function(result, err, blob)
		local is_kept = false
		self.job = nil
		self.input.is_first = nil

		if err then
			logf("[live face] %s\n", err)
			return
		end

		if result.is_old then
			-- once, as another thread has the sources as they are now
			if self.has_new_thread then return end

			self.has_new_thread = true
			lane:Reset()

			if is_measuring then
				self.is_measuring = true
			else
				self.wanted = self.wanted or self.input.to
			end
		elseif is_measuring then
			self.hair_size, self.hair_offset = result.hair_size, result.hair_offset
		elseif self.rig and not self.rig.removed then
			is_kept = self:Show(result, blob)
		end

		self:Run()
		return is_kept
	end)
end

-- finds the meshes of what the thread moved on the rig, which are more once the body is another. False when they are not the same, as with
-- other brows
function META:Bind(result)
	local meshes = import("lua/body/body.lua").GetLoaded(self.generator, self.config)

	if not meshes then return true end

	local found = self.skinned or {}

	for _, part in ipairs(result.parts) do
		if not found[part.index] then
			local mesh = meshes[part.index] and meshes[part.index].mesh

			if not mesh or mesh.mesh.vertex_buffer:GetVertexCount() ~= part.count then
				return false
			end

			for _, skinned in ipairs(self.rig.skinned) do
				if
					skinned.bind_vertex_buffer == mesh.mesh.vertex_buffer and
					skinned.count == part.count
				then
					found[part.index] = {skinned = skinned, address = skinned.bind_address}
				elseif skinned.skin.ClippedFrom and skinned.skin.ClippedFrom.Polygon == mesh then
					found[part.index] = {
						skinned = skinned,
						address = skinned.bind_address,
						cut = skinned.skin.ClippedFrom,
						vertices = ffi.new("uint8_t[?]", skinned.count * vertex_layout.CoreStride),
					}
				end
			end
		end
	end

	self.skinned = found
	return true
end

local Source = {}
Source.__index = Source

function Source:GetVertexPosition(i)
	local at = (i - 1) * WORDS + POSITION
	return self.floats[at], self.floats[at + 1], self.floats[at + 2]
end

-- the vertices of a mesh that was cut (Polygon3D:ClipToPlanes), out of where those are now that it was cut from. The cut stays where it is on
-- the skin, so it is only where the planes are once the model is made again
local function move_cut(entry, moved)
	local out, cut = entry.vertices, entry.cut
	ffi.copy(
		out,
		entry.skinned.bind_vertex_buffer.data,
		entry.skinned.count * vertex_layout.CoreStride
	)
	local floats, words = ffi.cast("float *", out), ffi.cast("uint32_t *", out)
	local from, from_words = ffi.cast("const float *", moved), ffi.cast("const uint32_t *", moved)

	for i = 0, entry.skinned.count - 1 do
		local x, y, z = 0, 0, 0

		for k = i * 4, i * 4 + 3 do
			local share, at = cut.Shares[k], cut.Indices[k] * WORDS + POSITION
			x, y, z = x + from[at] * share, y + from[at + 1] * share, z + from[at + 2] * share
		end

		local at = i * WORDS
		floats[at + POSITION], floats[at + POSITION + 1], floats[at + POSITION + 2] = x, y, z
		words[at + NORMAL] = from_words[cut.Indices[i * 4] * WORDS + NORMAL]
	end
end

-- returns true if it keeps the blob
function META:Show(result, blob)
	local rig = self.rig

	if not self:Bind(result) then
		self:Restore()
		self.wanted = self.wanted or self.input.to
		self:Start()
		return
	end

	local size = blob.len

	for _, entry in pairs(self.skinned or {}) do
		if entry.cut then
			size = size + entry.skinned.count * vertex_layout.CoreStride
		end
	end

	self.at = self.at % BUFFERS + 1
	local buffer = self.buffers[self.at]

	if not buffer or buffer.size < size then
		buffer = render.CreateBuffer{
			byte_size = size,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "live face",
		}
		self.buffers[self.at] = buffer
	end

	ffi.copy(buffer:Map(), blob.ptr, blob.len)
	local address, after = buffer:GetDeviceAddress(), blob.len
	-- clothes are not in there when the body is that of the model
	self:Restore()

	for _, part in ipairs(result.parts) do
		local entry = self.skinned and self.skinned[part.index]

		if entry and entry.cut then
			local bytes = entry.skinned.count * vertex_layout.CoreStride
			move_cut(entry, blob.ptr + part.offset)
			ffi.copy(ffi.cast("uint8_t *", buffer:Map()) + after, entry.vertices, bytes)
			entry.skinned.bind_address = address + after
			entry.skinned.source = setmetatable({floats = ffi.cast("const float *", entry.vertices)}, Source)
			after = after + bytes
		elseif entry then
			entry.skinned.bind_address = address + part.offset
			entry.skinned.source = setmetatable({floats = ffi.cast("const float *", blob.ptr + part.offset)}, Source)
		end
	end

	self.blob, self.shown = blob, self.input.to
	rig:Invalidate()

	if not self.on_moved then return true end

	local size, offset = {}, {}

	for axis = 1, 3 do
		size[axis] = result.hair_size[axis] / self.hair_size[axis]
		offset[axis] = result.hair_offset[axis] - size[axis] * self.hair_offset[axis]
	end

	self.on_moved(size, offset, result.worn)
	return true
end

-- the build that is seen
function META:GetShown()
	return self.shown or self.build
end

-- the ways of the vertices of a mesh that was cut, out of those of the four that each of them is made of
local function mix_ways(ways, vertices, cut)
	local out = {}

	for i, vertex in ipairs(vertices) do
		local x, y, z = 0, 0, 0

		for k = 0, 3 do
			local way, share = ways[i * 4 - 3 + k], cut.Shares[vertex * 4 + k]
			x, y, z = x + way[1] * share, y + way[2] * share, z + way[3] * share
		end

		out[i] = {x, y, z}
	end

	return out
end

-- how each slider of the shape of the face moves some vertices of a mesh of the model on a build, for face_drag.lua: calls done with a list, see
-- live_face_job.lua, or with nil if it cannot be known. mesh is that of the model, not of a rig, or one that was cut from it
function META:Probe(mesh, vertices, build, done)
	local index
	local cut = mesh.Skin.ClippedFrom

	if cut then
		local whole = {}

		for i, vertex in ipairs(vertices) do
			for k = 0, 3 do
				whole[i * 4 - 3 + k] = cut.Indices[vertex * 4 + k]
			end
		end

		return self:Probe(
			cut.Polygon,
			whole,
			build,
			function(sliders)
				for _, slider in ipairs(sliders or {}) do
					for _, name in ipairs{"up", "down"} do
						local tried = slider[name]

						if tried then tried.ways = mix_ways(tried.ways, vertices, cut) end
					end
				end

				done(sliders)
			end
		)
	end

	for i, part in ipairs(import("lua/body/body.lua").GetLoaded(self.generator, self.config) or {}) do
		if part.mesh == mesh then index = i end
	end

	if not index then return done() end

	local input = table.shallow_copy(self.input)
	input.to, input.shown, input.probe = build, self.build, {index = index, vertices = vertices}
	return lane:Run(input, function(result, err)
		if err then logf("[live face] %s\n", err) end

		done(result and result.sliders)
	end)
end

-- done of the job that Probe returned is not called any more
function META:CancelProbe(job)
	lane:Cancel(job)
end

-- the meshes are as they are in the model
function META:Restore()
	for _, entry in pairs(self.skinned or {}) do
		entry.skinned.bind_address = entry.address
		entry.skinned.source = nil
	end

	if self.blob then threads.release_blob(self.blob) end

	self.blob, self.shown = nil, nil
end

-- back to how the model was made
function META:Clear()
	self.wanted = nil

	-- the other kind is still needed
	if self.job and not self.job_measures then
		lane:Cancel(self.job)
		self.job = nil
	end

	if not self.skinned then return end

	self:Restore()
	self.rig:Invalidate()

	if self.on_moved then self.on_moved({1, 1, 1}, {0, 0, 0}) end
end

-- the model is another one now
function META:Remove()
	self.wanted = nil

	if self.job then lane:Cancel(self.job) end

	self.job = nil
	self:Restore()
end

return live_face
