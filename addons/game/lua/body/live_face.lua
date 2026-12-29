local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local thread_lane = import("goluwa/thread_lane.lua")
-- shows another face on a model that is there, while the sliders are moved: the model is skinned from vertices of its own instead of those
-- that all with the same build share. Where they are is worked out on a thread (live_face_job.lua), so it is some frames
-- behind. The expressions, the lashes and so on are still those of the face it was made with, so it is made again after that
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
	local body = import("lua/body/body.lua")
	local version = body.GetVersion(generator)
	return setmetatable(
		{
			generator = generator,
			config = config or {},
			on_moved = on_moved,
			input = {
				key = table.serialize_sorted{generator, version, config or {}, build},
				generator = generator,
				config = config or {},
				version = version,
				build = build,
				same = generator .. version .. same,
			},
			buffers = {},
			at = 0,
		},
		META
	)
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
	if self.job or not self.wanted then return end

	self.input.to = self.wanted
	self.wanted = nil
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
			self.wanted = self.wanted or self.input.to
		elseif self.rig and not self.rig.removed then
			self:Show(result, blob)
		end

		self:Run()
	end)
end

function META:Show(result, blob)
	local rig = self.rig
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

	if not self.skinned then
		self.skinned = {}
		local meshes = import("lua/body/body.lua").Build(self.generator, self.config)

		for _, part in ipairs(result.parts) do
			local source = meshes[part.index].mesh.mesh.vertex_buffer

			for _, skinned in ipairs(rig.skinned) do
				if skinned.bind_vertex_buffer == source and skinned.count == part.count then
					self.skinned[#self.skinned + 1] = {skinned = skinned, offset = part.offset, address = skinned.bind_address}
				end
			end
		end
	end

	for _, entry in ipairs(self.skinned) do
		entry.skinned.bind_address = address + entry.offset
	end

	rig:Invalidate()
	self.on_moved(result.hair_size, result.hair_offset)
end

-- back to the face the model was made with
function META:Clear()
	self.wanted = nil

	if self.job then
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
