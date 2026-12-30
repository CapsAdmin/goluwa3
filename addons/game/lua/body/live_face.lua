local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local thread_lane = import("goluwa/thread_lane.lua")
-- shows another face on a model that is there, while the sliders are moved: the model is skinned from vertices of its own instead of those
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
-- all that differ from it only in the face. on_moved(size, offset) is how the hair goes along: how much larger it is along its
-- axes, and by how much it is moved after that
function live_face.New(generator, config, build, same, on_moved)
	local self = setmetatable(
		{
			generator = generator,
			config = config or {},
			build = build,
			same = same,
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
	}
	self.buffers = {}
	self.skinned = nil
	-- how the hair of the model that is there differs from that of the one this started from
	self.hair_size, self.hair_offset = {1, 1, 1}, {0, 0, 0}
end

-- the model that is there is another one now, which is only different in the face
function META:Follow(generator, config, build)
	self.generator, self.config, self.build = generator, config or {}, build
	self:Unbind()
	-- its hair is fitted to it, so that has to be known before the hair is moved again
	self.is_measuring = true
	self:Run()
end

-- its meshes are on another rig
function META:Unbind()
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

	self.job_measures = is_measuring
	self.job = lane:Run(self.input, function(result, err, blob)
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
			self:Show(result, blob)
		end

		self:Run()
	end)
end

-- finds the meshes of what the thread moved on the rig. False when they are not the same, as with other brows
function META:Bind(result)
	local meshes = import("lua/body/body.lua").GetLoaded(self.generator, self.config)
	local found = {}

	if not meshes then return true end

	for _, part in ipairs(result.parts) do
		local mesh = meshes[part.index] and meshes[part.index].mesh

		if not mesh or mesh.mesh.vertex_buffer:GetVertexCount() ~= part.count then
			return false
		end

		for _, skinned in ipairs(self.rig.skinned) do
			if
				skinned.bind_vertex_buffer == mesh.mesh.vertex_buffer and
				skinned.count == part.count
			then
				found[#found + 1] = {skinned = skinned, offset = part.offset, address = skinned.bind_address}
			end
		end
	end

	self.skinned = found
	return true
end

function META:Show(result, blob)
	local rig = self.rig

	if not self.skinned and not self:Bind(result) then
		self.wanted = self.wanted or self.input.to
		self:Start()
		return
	end

	self.at = self.at % BUFFERS + 1
	local buffer = self.buffers[self.at]

	if not buffer then
		buffer = render.CreateBuffer{
			byte_size = blob.len,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "live face",
		}
		self.buffers[self.at] = buffer
	end

	ffi.copy(buffer:Map(), blob.ptr, blob.len)
	local address = buffer:GetDeviceAddress()

	for _, entry in ipairs(self.skinned or {}) do
		entry.skinned.bind_address = address + entry.offset
	end

	rig:Invalidate()
	local size, offset = {}, {}

	for axis = 1, 3 do
		size[axis] = result.hair_size[axis] / self.hair_size[axis]
		offset[axis] = result.hair_offset[axis] - size[axis] * self.hair_offset[axis]
	end

	self.on_moved(size, offset)
end

-- back to the face the model was made with
function META:Clear()
	self.wanted = nil

	-- the other kind is still needed
	if self.job and not self.job_measures then
		lane:Cancel(self.job)
		self.job = nil
	end

	if not self.skinned then return end

	for _, entry in ipairs(self.skinned) do
		entry.skinned.bind_address = entry.address
	end

	self.rig:Invalidate()
	self.on_moved({1, 1, 1}, {0, 0, 0})
end

-- the model is another one now
function META:Remove()
	self.wanted = nil

	if self.job then lane:Cancel(self.job) end

	self.job = nil
end

return live_face
