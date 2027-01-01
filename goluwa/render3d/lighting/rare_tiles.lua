local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
-- The tiles of the screen that hold pixels a pass leaves to a pass of their own, which is then dispatched for these tiles
-- only: to begin a large shader and return at once is not free, 4 ms for 1600x900 pixels on an M2
local rare_tiles = {}
-- of the workgroups, which are 8x8
local TILE_GROUPS = 2
local TILE_SIZE = 8 * TILE_GROUPS
-- the arguments of the dispatch, as many groups wide as there are tiles and as high as a tile has groups
local HEADER_BYTES = 16
local MAX_TILES = 65535
local header = ffi.new("uint32_t[4]", {0, TILE_GROUPS * TILE_GROUPS, 1, 0})
local buffer = nil

local function get_tile_count(width, height)
	return math.ceil(width / TILE_SIZE) * math.ceil(height / TILE_SIZE)
end

-- before the pass that marks tiles
function rare_tiles.Clear(cmd, width, height)
	local byte_size = HEADER_BYTES + get_tile_count(width, height) * 2 * 4

	if not buffer or buffer:GetSize() < byte_size then
		if buffer then buffer:Remove() end

		buffer = render.CreateBuffer{
			byte_size = byte_size,
			buffer_usage = {"storage_buffer", "transfer_dst", "indirect_buffer"},
			memory_property = {"device_local"},
			label = "rare_tiles",
		}
	end

	cmd:PipelineBarrier{
		srcStage = {"compute", "draw_indirect"},
		dstStage = "transfer",
		bufferBarriers = {
			{
				buffer = buffer,
				srcAccessMask = {"shader_read", "shader_write", "indirect_command_read"},
				dstAccessMask = "transfer_write",
			},
		},
	}
	cmd:UpdateBuffer(buffer, 0, HEADER_BYTES, header)
	cmd:FillBuffer(buffer, HEADER_BYTES, buffer:GetSize() - HEADER_BYTES, 0)
	cmd:PipelineBarrier{
		srcStage = "transfer",
		dstStage = "compute",
		bufferBarriers = {
			{
				buffer = buffer,
				srcAccessMask = "transfer_write",
				dstAccessMask = {"shader_read", "shader_write"},
			},
		},
	}
end

function rare_tiles.Bind(self, desc, binding)
	self:UpdateDescriptorSet("storage_buffer", desc, binding, 0, buffer, buffer:GetSize())
end

-- between the passes
function rare_tiles.Finish(cmd)
	cmd:PipelineBarrier{
		srcStage = "compute",
		dstStage = {"compute", "draw_indirect"},
		bufferBarriers = {
			{
				buffer = buffer,
				srcAccessMask = "shader_write",
				dstAccessMask = {"shader_read", "indirect_command_read"},
			},
		},
	}
end

function rare_tiles.Dispatch(self, cmd, desc)
	self:UploadConstants()
	self.pipeline:DispatchIndirect(cmd, buffer, 0, desc, self.dynamic_offsets)
end

function rare_tiles.GetGLSL(binding)
	local source = [[
		[vk::binding($BINDING, 0)] RWStructuredBuffer<uint, Std430DataLayout> rare_tiles;

		// a tile is added to the list by the first of its pixels that gets to its mark
		void mark_rare_tile(int2 pos, int2 size) {
			int2 tiles = (size + $SIZE - 1) / $SIZE;
			int2 tile = pos / $SIZE;
			int mark = $HEADER + tiles.x * tiles.y + tile.y * tiles.x + tile.x;

			if (rare_tiles[mark] != 0u) return;

			uint marked;
			InterlockedExchange(rare_tiles[mark], 1u, marked);

			if (marked != 0u) return;

			uint index;
			InterlockedAdd(rare_tiles[0], 1u, index);

			if (index < uint($MAX)) {
				rare_tiles[$HEADER + int(index)] = uint(tile.x) | (uint(tile.y) << 16);
			} else {
				InterlockedMin(rare_tiles[0], uint($MAX));
			}
		}

		int2 get_rare_tile_pos(int2 thread) {
			uint tile = rare_tiles[$HEADER + thread.x / 8];
			int group = thread.y / 8;
			return int2(tile & 65535u, tile >> 16) * $SIZE + int2(group % $GROUPS, group / $GROUPS) * 8 + thread % 8;
		}
	]]
	return (
		source:gsub(
			"%$(%u+)",
			{
				BINDING = binding,
				SIZE = TILE_SIZE,
				GROUPS = TILE_GROUPS,
				HEADER = HEADER_BYTES / 4,
				MAX = MAX_TILES,
			}
		)
	)
end

return rare_tiles
