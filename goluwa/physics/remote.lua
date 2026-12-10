local ffi = require("ffi")
local buffer = require("string.buffer")
local LuaState = import("goluwa/bindings/luajit.lua")
local wire = import("goluwa/physics/wire.lua")
local body_rows = import("goluwa/physics/body_rows.lua")
local remote = {}
local queue = buffer.new()
local reply = buffer.new()
local channel = ffi.new(wire.Channel)
local dispatch
remote.bodies = {}
remote.dirty_bodies = {}
local owner_ids = setmetatable({}, {__mode = "k"})
local owners = setmetatable({}, {__mode = "v"})
local next_owner_id = 0
local next_handle = 0
local free_handles = {}
local released_handles = {}
local chunks = {}
local BOOT = [[
	local config = require("string.buffer").decode(...)
	require("goluwa.global_environment")
	return import("goluwa/physics/worker.lua").Start(config)
]]

function wire.ResolveBody(handle)
	return remote.bodies[handle]
end

function remote.Start(config)
	remote.state = LuaState.New()
	dispatch = ffi.cast(wire.DispatchCallback, remote.state:Run(BOOT, buffer.encode(wire.Pack(config))))
end

function remote.IsRunning()
	return dispatch ~= nil
end

function remote.Send(op, ...)
	queue:encode(op)

	for i = 1, select("#", ...) do
		queue:encode((select(i, ...)))
	end
end

function remote.Flush()
	if #queue == 0 then return nil end

	local pointer, length = queue:ref()
	channel.input = pointer
	channel.input_length = length
	dispatch(channel)
	queue:reset()

	if channel.failed ~= 0 then
		error("physics state: " .. ffi.string(channel.output, channel.output_length), 2)
	end

	reply:set(channel.output, channel.output_length)
	return reply
end

-- transforms changed since the last request reach the physics state before the step or query that follows them
function remote.Request(op, ...)
	local dirty = remote.dirty_bodies

	for i = 1, #dirty do
		local body = dirty[i]
		dirty[i] = nil
		body:SendPose()
	end

	remote.Send(op, ...)
	return remote.Flush()
end

function remote.Query(op, ...)
	return remote.Request(op, ...):decode()
end

-- the body rows live in chunks this state allocates and keeps alive; the physics state is told where each chunk is
function remote.NewHandle(body)
	local handle = table.remove(free_handles)

	if not handle then
		next_handle = next_handle + 1
		handle = next_handle
	end

	remote.bodies[handle] = body
	return handle
end

function remote.GetRow(handle)
	local chunk_index = math.floor((handle - 1) / body_rows.CHUNK_SIZE)
	local chunk = chunks[chunk_index]

	if not chunk then
		chunk = body_rows.RowArray(body_rows.CHUNK_SIZE)
		chunks[chunk_index] = chunk
		remote.Send("arena_chunk", chunk_index, tonumber(ffi.cast("uintptr_t", chunk)))
	end

	return chunk[(handle - 1) % body_rows.CHUNK_SIZE]
end

-- a removed body is let go of in the physics state by the next step, its row is reused after that
function remote.FreeHandle(handle)
	remote.bodies[handle] = nil
	released_handles[#released_handles + 1] = handle
end

function remote.RecycleHandles()
	for i = #released_handles, 1, -1 do
		free_handles[#free_handles + 1] = released_handles[i]
		released_handles[i] = nil
	end
end

function remote.GetOwnerId(entity)
	if entity == nil then return nil end

	local id = owner_ids[entity]

	if not id then
		next_owner_id = next_owner_id + 1
		id = next_owner_id
		owner_ids[entity] = id
		owners[id] = entity
	end

	return id
end

function remote.FindOwnerId(entity)
	return entity and owner_ids[entity] or nil
end

function remote.GetOwner(id)
	return id and owners[id] or nil
end

return remote
