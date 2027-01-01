local Memory = import("goluwa/render/vulkan/internal/memory.lua")
-- memory for textures, which come and go while the game runs and by the thousand while a map loads. the driver takes about a millisecond to
-- allocate or free, so they share blocks that stay around, except for blocks that are empty while another one is too
local image_pool = {}
-- room for three 4096x4096 textures of a byte per pixel with their mips, at 64 MiB only two fit
local BLOCK_SIZE = 68 * 2 ^ 20
local MAX_IMAGE_SIZE = BLOCK_SIZE / 2

local function take(block, index, offset, size)
	local range = block.free[index]
	local before = offset - range.offset
	local after = range.size - before - size

	if before > 0 and after > 0 then
		range.size = before
		table.insert(block.free, index + 1, {offset = offset + size, size = after})
	elseif before > 0 then
		range.size = before
	elseif after > 0 then
		range.offset = offset + size
		range.size = after
	else
		table.remove(block.free, index)
	end

	block.used = block.used + size
	return {block = block, offset = offset, size = size}
end

local function get_pool(device, type_index)
	local pools = device.image_pools

	if not pools then
		pools = {}
		device.image_pools = pools
	end

	local pool = pools[type_index]

	if not pool or (pool[1] and not pool[1].memory:IsValid()) then
		pool = {}
		pools[type_index] = pool
	end

	return pool
end

-- returns nil for an image that is better off with memory of its own
function image_pool.Allocate(device, type_index, size, alignment)
	size = tonumber(size)
	alignment = tonumber(alignment)

	if size > MAX_IMAGE_SIZE then return nil end

	local pool = get_pool(device, type_index)
	local best_block, best_index, best_offset
	local best_size = math.huge

	-- the smallest gap it fits in leaves the big ones for big images
	for _, block in ipairs(pool) do
		if BLOCK_SIZE - block.used >= size then
			for i, range in ipairs(block.free) do
				if range.size >= size and range.size < best_size then
					local offset = math.ceil(range.offset / alignment) * alignment

					if offset + size <= range.offset + range.size then
						best_block, best_index, best_offset, best_size = block, i, offset, range.size
					end
				end
			end
		end
	end

	if best_block then return take(best_block, best_index, best_offset, size) end

	local block = {
		pool = pool,
		memory = Memory.New(
			device,
			{
				size = BLOCK_SIZE,
				type_index = type_index,
				label = "pooled images",
			}
		),
		free = {{offset = 0, size = BLOCK_SIZE}},
		used = 0,
	}
	block.memory:SetDebugName("pooled images memory")
	pool[#pool + 1] = block
	return take(block, 1, 0, size)
end

local function release_spare_block(pool)
	local spare

	for i, block in ipairs(pool) do
		if block.used == 0 then
			if spare then
				table.remove(pool, i)
				block.memory:RemoveUnused()
				return
			end

			spare = block
		end
	end
end

-- only once the gpu is done with the image
function image_pool.Free(allocation)
	local block, offset, size = allocation.block, allocation.offset, allocation.size
	local free = block.free
	local index = 1

	while free[index] and free[index].offset < offset do
		index = index + 1
	end

	local before, after = free[index - 1], free[index]

	if before and before.offset + before.size == offset then
		before.size = before.size + size

		if after and offset + size == after.offset then
			before.size = before.size + after.size
			table.remove(free, index)
		end
	elseif after and offset + size == after.offset then
		after.offset = offset
		after.size = after.size + size
	else
		table.insert(free, index, {offset = offset, size = size})
	end

	block.used = block.used - size

	if block.used == 0 then release_spare_block(block.pool) end
end

return image_pool
