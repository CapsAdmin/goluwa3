local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Texture = import("goluwa/render/texture.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local snow_press = {}
-- where lying snow has been pressed down, as the height of the pressed snow in the world over a square around the
-- camera; the square wraps around in its texture as it follows the camera, so what is pressed stays where it was
-- until it leaves the square
snow_press.SIZE = 2048
snow_press.HALF_SIZE = 12
-- the square moves in steps of this many texels, clearing what it leaves behind
snow_press.SNAP_TEXELS = 64
-- pressed snow packs down to this share of its depth, never through to what it lies on
snow_press.PACKED = 0.2
-- a print's walls rise this many metres per metre outward from its edge
snow_press.WALL_STEEPNESS = 6
-- heights are stored as the bits of a positive float, ordered like unsigned integers, so presses can take the lowest
-- with an atomic min
snow_press.HEIGHT_OFFSET = 16384
snow_press.NONE = 0xFFFFFFFF
local MAX_STAMPS = 64
local stamps = {}
local state = {
	origin_x = 0,
	origin_z = 0,
	texel = 0,
	pending_clear = "all",
	refill = 0,
	dirty = nil,
}
snow_press.state = state

-- presses snow down to bottom (world height) under an ellipse centred on x, z, half_length along yaw (radians, from
-- +x toward +z) and half_width across it
function snow_press.Stamp(x, bottom, z, half_length, half_width, yaw)
	if not state.texture then return end

	local reach = math.max(half_length, half_width) * 1.5

	if
		x + reach < state.origin_x * state.texel or
		z + reach < state.origin_z * state.texel or
		x - reach > (
			state.origin_x + snow_press.SIZE
		) * state.texel or
		z - reach > (
			state.origin_z + snow_press.SIZE
		) * state.texel
	then
		return
	end

	stamps[#stamps + 1] = {x, bottom, z, half_length, half_width, yaw or 0}
end

function snow_press.GetTexture()
	return state.texture
end

-- the world box the presses since the last call touched ({min_x, min_y, min_z, max_x, max_y, max_z}), or "all" when
-- everything may have changed, or nil
function snow_press.ConsumeDirty()
	local dirty = state.dirty
	state.dirty = nil
	return dirty
end

local function grow_dirty(min_x, min_y, min_z, max_x, max_y, max_z)
	local d = state.dirty

	if d == "all" then return end

	if not d then
		state.dirty = {min_x, min_y, min_z, max_x, max_y, max_z}
		return
	end

	d[1], d[2], d[3] = math.min(d[1], min_x), math.min(d[2], min_y), math.min(d[3], min_z)
	d[4], d[5], d[6] = math.max(d[4], max_x), math.max(d[5], max_y), math.max(d[6], max_z)
end

local function write_window(block)
	block.origin[0], block.origin[1] = state.origin_x, state.origin_z
	block.previous_origin[0], block.previous_origin[1] = state.previous_origin_x or state.origin_x, state.previous_origin_z or state.origin_z
	block.size = snow_press.SIZE
	block.texel = state.texel
end

-- glsl reading the press map (an r32ui image named image_name, a block named block_name with snow_press.BLOCK):
-- the pressed height over a world point, bilinear between texels and never above top (what is there unpressed)
function snow_press.GetGLSL(image_name, block_name)
	return [[
		float snow_pressed_cell(int2 cell, float top) {
			int2 local_cell = cell - ]] .. block_name .. [[.press_origin;

			if (any((local_cell < int2(0))) || any((local_cell >= int2(]] .. block_name .. [[.press_size)))) return top;

			uint v = ]] .. image_name .. [[[cell & (]] .. block_name .. [[.press_size - 1)].r;
			return v == 0xFFFFFFFFu ? top : min(asfloat(v) - ]] .. string.format("%.1f", snow_press.HEIGHT_OFFSET) .. [[, top);
		}

		float snow_pressed_height(float3 p, float top) {
			float2 f = p.xz / ]] .. block_name .. [[.press_texel - 0.5;
			int2 c = int2(floor(f));
			float2 w = f - float2(c);
			return lerp(
				lerp(snow_pressed_cell(c, top), snow_pressed_cell(c + int2(1, 0), top), w.x),
				lerp(snow_pressed_cell(c + int2(0, 1), top), snow_pressed_cell(c + int2(1, 1), top), w.x),
				w.y
			);
		}
	]]
end

snow_press.BLOCK = {
	{"press_origin", "ivec2"},
	{"press_size", "int"},
	{"press_texel", "float"},
	{"press_packed", "float"},
}

function snow_press.WriteBlock(block)
	block.press_origin[0], block.press_origin[1] = state.origin_x, state.origin_z
	block.press_size = snow_press.SIZE
	block.press_texel = state.texel
	block.press_packed = snow_press.PACKED
end

local shared = {}
-- clears what the square left behind when it moved (or everything), and lifts pressed snow by the snow fallen since
local window_pipeline = pipeline_registry.Register{
	Name = "snow_press_window",
	Group = "weather",
	Create = function()
		return EasyPipelineCompute.New{
			Name = "snow_press_window",
			DescriptorSetCount = 1,
			StorageImages = {{Name = "press_map", Format = "r32ui", Type = "uimage2D"}},
			UniformBuffers = {
				{
					Name = "window",
					Block = {
						{"origin", "ivec2"},
						{"previous_origin", "ivec2"},
						{"size", "int"},
						{"texel", "float"},
						{"clear_all", "int"},
						{"refill", "float"},
					},
					Write = function(self, block)
						write_window(block)
						block.clear_all = state.window_clear_all and 1 or 0
						block.refill = state.window_refill
						return block
					end,
				},
			},
			Shader = [[
			// the cell of the square at origin that wraps onto texel t
			int2 cell_of(int2 t, int2 origin) {
				return origin + ((t - origin) & (window.size - 1));
			}

			void main() {
				int2 t = int2(thread_id.xy);

				if (t.x >= window.size || t.y >= window.size) return;

				if (window.clear_all != 0 || any(cell_of(t, window.origin) != cell_of(t, window.previous_origin))) {
					press_map[t] = 0xFFFFFFFFu;
					return;
				}

				if (window.refill > 0.0) {
					uint v = press_map[t];

					if (v != 0xFFFFFFFFu) press_map[t] = asuint(asfloat(v) + window.refill);
				}
			}
		]],
		}
	end,
}

local function get_window_pipeline()
	if shared.window then return shared.window end

	shared.window = window_pipeline:Create()
	return shared.window
end

local stamp_block = {}
local stamp_pipeline = pipeline_registry.Register{
	Name = "snow_press_stamp",
	Group = "weather",
	Create = function()
		return EasyPipelineCompute.New{
			Name = "snow_press_stamp",
			DescriptorSetCount = 1,
			StorageImages = {{Name = "press_map", Format = "r32ui", Type = "uimage2D"}},
			UniformBuffers = {
				{
					Name = "stamp",
					Block = {
						{"origin", "ivec2"},
						{"previous_origin", "ivec2"},
						{"size", "int"},
						{"texel", "float"},
						{"reach", "int"},
						{"count", "int"},
						{"place", "vec4", MAX_STAMPS},
						{"shape", "vec4", MAX_STAMPS},
					},
					Write = function(self, block)
						write_window(block)
						block.reach = stamp_block.reach
						block.count = stamp_block.count

						for i = 0, stamp_block.count - 1 do
							local s = stamp_block.list[stamp_block.first + i]
							block.place[i][0], block.place[i][1], block.place[i][2], block.place[i][3] = s[1], s[2], s[3], s[6]
							block.shape[i][0], block.shape[i][1] = s[4], s[5]
						end

						return block
					end,
				},
			},
			Shader = [[
			void main() {
				int index = int(thread_id.z);

				if (index >= stamp.count) return;

				float4 place = stamp.place[index];
				float2 shape = stamp.shape[index].xy;
				int2 center = int2(floor(place.xz / stamp.texel));
				int2 cell = center + int2(thread_id.xy) - stamp.reach;
				int2 local_cell = cell - stamp.origin;

				if (any((local_cell < int2(0))) || any((local_cell >= int2(stamp.size)))) return;

				float2 d = (float2(cell) + 0.5) * stamp.texel - place.xz;
				float2 along = float2(cos(place.w), sin(place.w));
				float2 e = float2(dot(d, along), dot(d, float2(-along.y, along.x))) / shape;
				float r = length(e);
				// outside the ellipse the print's wall rises steeply by how far out it is
				float outside = max(r - 1.0, 0.0) * min(shape.x, shape.y);
				float height = place.y + outside * ]] .. string.format("%.4f", snow_press.WALL_STEEPNESS) .. [[;

				if (outside > 0.5) return;

				image_atomic_min(press_map, cell & (stamp.size - 1), asuint(height + ]] .. string.format("%.1f", snow_press.HEIGHT_OFFSET) .. [[));
			}
		]],
		}
	end,
}

local function get_stamp_pipeline()
	if shared.stamp then return shared.stamp end

	shared.stamp = stamp_pipeline:Create()
	return shared.stamp
end

local function ensure_texture()
	if state.texture then return end

	state.texture = Texture.New{
		width = snow_press.SIZE,
		height = snow_press.SIZE,
		format = "r32_uint",
		mip_map_levels = 1,
		image = {usage = {"storage"}},
	}
end

local body_stamps = setmetatable({}, {__mode = "k"})
local SWEEP_MAX = 2
local MAX_SWEEP_STEPS = 16

-- follows the camera and gathers what presses this frame: bodies moving through the square (props, wheels, animals);
-- characters press with their footsteps instead (snow_press.Stamp from their foot plants). refill is how many metres
-- of snow fell since the last call
function snow_press.Update(refill)
	ensure_texture()
	local scale = render3d.GetSnappedViewScale()
	local texel = snow_press.HALF_SIZE * 2 * scale / snow_press.SIZE

	if texel ~= state.texel then
		state.texel = texel
		state.pending_clear = "all"
	end

	local cam = render3d.GetCamera():GetPosition()
	local step = snow_press.SNAP_TEXELS
	local origin_x = math.floor(cam.x / texel / step + 0.5) * step - snow_press.SIZE / 2
	local origin_z = math.floor(cam.z / texel / step + 0.5) * step - snow_press.SIZE / 2

	if origin_x ~= state.origin_x or origin_z ~= state.origin_z then
		state.previous_origin_x, state.previous_origin_z = state.origin_x, state.origin_z
		state.origin_x, state.origin_z = origin_x, origin_z
		state.pending_clear = state.pending_clear or "moved"
	end

	state.refill = state.refill + refill
	local bodies = RigidBody.GetActiveBodies()

	for i = 1, #bodies do
		local body = bodies[i]
		local owner = body:GetOwner()

		if body.MotionType ~= "static" and not (owner and owner.character_movement) then
			local box = body:GetBroadphaseAABB()
			local x, z = (box.min_x + box.max_x) * 0.5, (box.min_z + box.max_z) * 0.5
			local y = box.min_y
			local half_x, half_z = (box.max_x - box.min_x) * 0.5, (box.max_z - box.min_z) * 0.5
			local last = body_stamps[body]

			if not last then
				body_stamps[body] = {x, y, z}
				snow_press.Stamp(x, y, z, half_x, half_z, 0)
			elseif
				math.abs(last[1] - x) + math.abs(last[2] - y) + math.abs(last[3] - z) > 0.01 * scale
			then
				-- between frames the body swept the snow; a jump (a respawn) is not a sweep
				local dx, dy, dz = x - last[1], y - last[2], z - last[3]
				local distance = math.sqrt(dx * dx + dz * dz)
				local steps = distance < SWEEP_MAX * scale and
					math.min(math.ceil(distance / (math.min(half_x, half_z) * 0.5 + 0.001)), MAX_SWEEP_STEPS) or
					1

				for k = steps, 1, -1 do
					local f = 1 - (k - 1) / steps
					snow_press.Stamp(last[1] + dx * f, last[2] + dy * f, last[3] + dz * f, half_x, half_z, 0)
				end

				last[1], last[2], last[3] = x, y, z
			end
		end
	end
end

-- records this frame's clearing, refill and presses into cmd
function snow_press.Flush(cmd)
	if not state.texture then return end

	local refill = state.refill >= 0.002 * render3d.GetSnappedViewScale() and state.refill or 0

	if state.pending_clear or refill > 0 then
		state.window_clear_all = state.pending_clear == "all"
		state.window_refill = refill
		local window = get_window_pipeline()
		window:BindStorageImage(cmd, 1, "press_map", state.texture)
		window:UploadConstants()
		local groups = math.ceil(snow_press.SIZE / 8)
		window.pipeline:Dispatch(cmd, groups, groups, 1, 1, window.dynamic_offsets)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
		state.pending_clear = nil
		state.previous_origin_x, state.previous_origin_z = nil, nil
		state.refill = state.refill - refill
		state.dirty = "all"
	end

	if not stamps[1] then return end

	local pipeline = get_stamp_pipeline()
	pipeline:BindStorageImage(cmd, 1, "press_map", state.texture)

	for first = 1, #stamps, MAX_STAMPS do
		local count = math.min(MAX_STAMPS, #stamps - first + 1)
		local reach = 0

		for i = first, first + count - 1 do
			local s = stamps[i]
			local r = math.max(s[4], s[5])
			reach = math.max(reach, math.ceil(r * 1.6 / state.texel) + 1)
			grow_dirty(s[1] - r * 1.6, s[2], s[3] - r * 1.6, s[1] + r * 1.6, s[2], s[3] + r * 1.6)
		end

		stamp_block.list = stamps
		stamp_block.first = first
		stamp_block.count = count
		stamp_block.reach = reach
		pipeline:UploadConstants()
		local groups = math.ceil((reach * 2 + 1) / 8)
		pipeline.pipeline:Dispatch(cmd, groups, groups, count, 1, pipeline.dynamic_offsets)
	end

	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	list.clear(stamps)
end

return snow_press
