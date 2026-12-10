local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local Buffer = import("goluwa/render/vulkan/internal/buffer.lua")
local Fence = import("goluwa/render/vulkan/internal/fence.lua")
local TerrainSource = import("goluwa/terrain/source.lua")
local planet = import("goluwa/planet.lua")
local tiles = import("goluwa/terrain/tiles.lua")
local ShaderSource = setmetatable({}, {__index = TerrainSource})
ShaderSource.__index = ShaderSource
local FloatArray = ffi.typeof("float[?]")
local BakeConstants = ffi.typeof([[
	struct {
		float origin_x;
		float origin_z;
		float step_x;
		float step_z;
		float sample_step;
		float tile_step;
		int texture0;
		int texture1;
		int texture2;
		int texture3;
		int texture4;
		int texture5;
		int texture6;
		int layer0;
		int layer1;
		int layer2;
		int layer3;
		int layer4;
		int layer5;
		int layer6;
		int layer7;
		int field_texture;
		float field_origin_x;
		float field_origin_z;
		float field_step;
		int field_size;
	}
]])
local BAKE_DECLARATIONS = [[
struct TerrainBakeConstants {
	float origin_x;
	float origin_z;
	float step_x;
	float step_z;
	float sample_step;
	float tile_step;
	int texture0;
	int texture1;
	int texture2;
	int texture3;
	int texture4;
	int texture5;
	int texture6;
	int layer0;
	int layer1;
	int layer2;
	int layer3;
	int layer4;
	int layer5;
	int layer6;
	int layer7;
	int field_texture;
	float field_origin_x;
	float field_origin_z;
	float field_step;
	int field_size;
};
[vk::push_constant] ConstantBuffer<TerrainBakeConstants> terrain_bake;
]]
local BAKE_STEP_HELPER = [[
float terrain_bake_step() {
	return terrain_bake.sample_step;
}

float terrain_tile_step() {
	return terrain_bake.tile_step;
}
]]
local BAKE_HELPERS = [[
float2 terrain_bake_world_pos() {
	float2 pixel = SHADE_PIXEL - float2(0.5);
	return float2(terrain_bake.origin_x, terrain_bake.origin_z) + pixel * float2(terrain_bake.step_x, terrain_bake.step_z);
}

float terrain_bake_field(float2 p) {
	float2 t = (p - float2(terrain_bake.field_origin_x, terrain_bake.field_origin_z)) / terrain_bake.field_step;
	int2 i0 = int2(floor(t));
	float2 f = t - float2(i0);
	int last = terrain_bake.field_size - 1;
	int2 i1 = clamp(i0 + 1, int2(0), int2(last));
	i0 = clamp(i0, int2(0), int2(last));
	float h00 = fetch_texel(TEXTURE(terrain_bake.field_texture), int2(i0.x, i0.y), 0).r;
	float h10 = fetch_texel(TEXTURE(terrain_bake.field_texture), int2(i1.x, i0.y), 0).r;
	float h01 = fetch_texel(TEXTURE(terrain_bake.field_texture), int2(i0.x, i1.y), 0).r;
	float h11 = fetch_texel(TEXTURE(terrain_bake.field_texture), int2(i1.x, i1.y), 0).r;
	return lerp(lerp(h00, h10, f.x), lerp(h01, h11, f.x), f.y);
}

float3 terrain_bake_normal(float2 p) {
	float s = terrain_bake.sample_step;
	float h_left = terrain_bake_field(p - float2(s, 0.0));
	float h_right = terrain_bake_field(p + float2(s, 0.0));
	float h_down = terrain_bake_field(p - float2(0.0, s));
	float h_up = terrain_bake_field(p + float2(0.0, s));
	return normalize(float3(h_left - h_right, 2.0 * s, h_down - h_up));
}
]]
local HEIGHT_BAKE = [[
	float2 p = terrain_bake_world_pos();
	float h = terrain_height(p) - planet_drop(p);
	return float4(h, h, h, 1.0);
]]
local NORMAL_BAKE = [[
	float3 n = terrain_bake_normal(terrain_bake_world_pos());
	return float4(n.x * 0.5 + 0.5, n.z * 0.5 + 0.5, n.y * 0.5 + 0.5, 1.0);
]]
local SPLAT_BAKE = [[
	float2 p = terrain_bake_world_pos();
	float h = terrain_bake_field(p) + planet_drop(p);
	float3 n = terrain_bake_normal(p);
	return terrain_splat(p, h, n);
]]
local SPLAT2_BAKE = [[
	float2 p = terrain_bake_world_pos();
	float h = terrain_bake_field(p) + planet_drop(p);
	float3 n = terrain_bake_normal(p);
	return terrain_splat2(p, h, n);
]]
local COLOR_BAKE = [[
	float2 p = terrain_bake_world_pos();
	float h = terrain_bake_field(p) + planet_drop(p);
	float3 n = terrain_bake_normal(p);
	return float4(terrain_color(p, h, n), 1.0);
]]

local function make_bake_texture(self, size, format, cmd, nearest)
	local key = size .. ":" .. format .. (nearest and ":nearest" or "")
	local pooled = self.texture_pool[key]

	if pooled and pooled[1] then return table.remove(pooled) end

	local texture = Texture.New{
		width = size,
		height = size,
		format = format,
		mip_map_levels = 1,
		cmd = cmd,
		image = {
			usage = {"storage", "sampled", "transfer_dst", "transfer_src", "color_attachment"},
		},
		sampler = {
			min_filter = nearest and "nearest" or "linear",
			mag_filter = nearest and "nearest" or "linear",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
	texture.pool_key = key
	return texture
end

function ShaderSource.New(config)
	local self = setmetatable(TerrainSource.New(config), ShaderSource)
	self.Textures = config.Textures or {}
	self.HasSplat = config.SplatGLSL ~= nil
	self.HasSplat2 = config.Splat2GLSL ~= nil
	self.HasColor = config.ColorGLSL ~= nil
	self.ColorFormat = config.ColorFormat or "r8g8b8a8_unorm"
	self.SelectChunkLayers = config.SelectChunkLayers
	self.ShaderHeader = table.concat(
		{
			planet.GLSL,
			BAKE_STEP_HELPER,
			config.Header or
			"",
			config.HeightGLSL,
			config.SplatGLSL or
			"",
			config.Splat2GLSL or
			"",
			config.ColorGLSL or
			"",
			BAKE_HELPERS,
		},
		"\n"
	)
	self.batch = nil
	self.texture_pool = {}
	self.in_flight = {}
	self.free_fences = {}
	return self
end

function ShaderSource:GetShaderHeader()
	return self.ShaderHeader
end

do
	local bake = {
		tile_step = 1,
		field_origin_x = 0,
		field_origin_z = 0,
		field_step = 1,
		field_size = 0,
	}
	local shade_textures = {}

	local function get_bake_constants(pipeline)
		local textures = bake.textures
		local layer_ids = bake.layer_ids
		local field = bake.field
		return BakeConstants(
			bake.origin_x,
			bake.origin_z,
			bake.step,
			bake.step,
			bake.step,
			bake.tile_step,
			textures[1] and pipeline:GetTextureIndex(textures[1]) or -1,
			textures[2] and pipeline:GetTextureIndex(textures[2]) or -1,
			textures[3] and pipeline:GetTextureIndex(textures[3]) or -1,
			textures[4] and pipeline:GetTextureIndex(textures[4]) or -1,
			textures[5] and pipeline:GetTextureIndex(textures[5]) or -1,
			textures[6] and pipeline:GetTextureIndex(textures[6]) or -1,
			textures[7] and pipeline:GetTextureIndex(textures[7]) or -1,
			layer_ids[1] or -1,
			layer_ids[2] or -1,
			layer_ids[3] or -1,
			layer_ids[4] or -1,
			layer_ids[5] or -1,
			layer_ids[6] or -1,
			layer_ids[7] or -1,
			layer_ids[8] or -1,
			field and pipeline:GetTextureIndex(field) or -1,
			bake.field_origin_x,
			bake.field_origin_z,
			bake.field_step,
			bake.field_size
		)
	end

	local NO_LAYER_IDS = {}
	local push_constants = {size = ffi.sizeof(BakeConstants), get_data = get_bake_constants}

	local function record_bake(
		self,
		batch,
		size,
		format,
		glsl,
		origin_x,
		origin_z,
		step,
		layer_ids,
		field,
		nearest
	)
		local texture = make_bake_texture(self, size, format, batch.cmd, nearest)
		local source_textures = bake.source_textures
		local textures = source_textures
		bake.textures = source_textures
		bake.origin_x = origin_x
		bake.origin_z = origin_z
		bake.step = step
		bake.layer_ids = layer_ids or NO_LAYER_IDS
		bake.field = field

		if field then
			textures = shade_textures
			table.clear(textures)
			textures[1] = field

			for i = 1, #source_textures do
				textures[i + 1] = source_textures[i]
			end

			bake.field_size = field.image:GetWidth()
		end

		texture:Shade(
			glsl,
			{
				cmd = batch.cmd,
				header = self.ShaderHeader,
				custom_declarations = BAKE_DECLARATIONS,
				textures = textures,
				push_constants = push_constants,
			}
		)
		return texture
	end

	local function get_batch(self)
		local batch = self.batch

		if not batch then
			local cmd = render.GetCommandPool():AllocateCommandBuffer()
			cmd:Begin()
			batch = {
				cmd = cmd,
				chunks = {},
				callbacks = {},
				height_textures = {},
				fields = {},
				upload_staging = {},
			}
			self.batch = batch
		end

		return batch
	end

	-- the command buffer the next bakes are recorded into, for work that has to come before them (creating the
	-- textures a request uploads, Texture.New{cmd = ...}) without waiting on the gpu
	function ShaderSource:GetBatchCommandBuffer()
		return get_batch(self).cmd
	end

	function ShaderSource:RequestChunk(request, callback)
		local batch = get_batch(self)
		local chunk = {request = request}
		local min_x, min_z, size = request.min_x, request.min_z, request.size
		bake.tile_step = size / ((request.samples or 2) - 1)
		bake.source_textures = request.textures or self.Textures

		-- request.uploads ({texture, data}) are copied in the batch before its bakes read them
		if request.uploads then
			for _, upload in ipairs(request.uploads) do
				batch.upload_staging[#batch.upload_staging + 1] = upload[1]:RecordUpload(batch.cmd, upload[2])
			end
		end

		if request.samples then
			local step = size / (request.samples - 1)
			batch.height_textures[#batch.chunks + 1] = record_bake(
				self,
				batch,
				request.samples + 2,
				"r32_sfloat",
				HEIGHT_BAKE,
				min_x - step,
				min_z - step,
				step
			)
		end

		local layer_ids

		if self.SelectChunkLayers then
			chunk.layers, layer_ids = self.SelectChunkLayers(request)
		end

		-- request.gpu_mesh ({skirt_depth, shell (whether the tile may get one)}): the tile's vertices are written on the
		-- gpu from the baked heights into chunk.vertex_buffer, with chunk.gpu_shell the shell they were made for
		if request.gpu_mesh and request.samples then
			chunk.gpu_shell = request.gpu_mesh.shell and
				tiles.GetShell(chunk.layers or self:GetLayers(), request) or
				0
			chunk.vertex_buffer = tiles.NewGpuVertexBuffer(request.samples, chunk.gpu_shell > 0)
		end

		local wants_splat = request.splat_size and self.HasSplat
		local wants_splat2 = request.splat_size and self.HasSplat2 and layer_ids and layer_ids[5]
		local wants_color = request.color_size and self.HasColor
		local field

		if request.detail_size or wants_splat or wants_color then
			local cells = math.max(
				request.detail_size or 0,
				wants_splat and request.splat_size or 0,
				wants_color and request.color_size or 0
			)
			local step = size / cells
			bake.field_origin_x = min_x - step * 0.5
			bake.field_origin_z = min_z - step * 0.5
			bake.field_step = step
			field = record_bake(
				self,
				batch,
				cells + 2,
				"r32_sfloat",
				HEIGHT_BAKE,
				min_x - step * 0.5,
				min_z - step * 0.5,
				step,
				nil,
				nil,
				true
			)
			batch.fields[#batch.fields + 1] = field
		end

		if request.detail_size then
			local step = size / request.detail_size
			chunk.normal_texture = record_bake(
				self,
				batch,
				request.detail_size,
				"r8g8b8a8_unorm",
				NORMAL_BAKE,
				min_x + step * 0.5,
				min_z + step * 0.5,
				step,
				nil,
				field
			)
		end

		if wants_splat then
			local step = size / request.splat_size
			chunk.splat_texture = record_bake(
				self,
				batch,
				request.splat_size,
				"r8g8b8a8_unorm",
				SPLAT_BAKE,
				min_x + step * 0.5,
				min_z + step * 0.5,
				step,
				layer_ids,
				field
			)
		end

		if wants_splat2 then
			local step = size / request.splat_size
			chunk.splat2_texture = record_bake(
				self,
				batch,
				request.splat_size,
				"r8g8b8a8_unorm",
				SPLAT2_BAKE,
				min_x + step * 0.5,
				min_z + step * 0.5,
				step,
				layer_ids,
				field
			)
		end

		if wants_color then
			local step = size / request.color_size
			chunk.color_texture = record_bake(
				self,
				batch,
				request.color_size,
				self.ColorFormat,
				COLOR_BAKE,
				min_x + step * 0.5,
				min_z + step * 0.5,
				step,
				layer_ids,
				field
			)
		end

		batch.chunks[#batch.chunks + 1] = chunk
		batch.callbacks[#batch.callbacks + 1] = callback
	end
end

local MAX_POOLED = 128
local CHUNK_TEXTURES = {"normal_texture", "splat_texture", "splat2_texture", "color_texture"}

function ShaderSource:RecycleTexture(texture)
	local pooled = self.texture_pool[texture.pool_key]

	if not pooled then
		pooled = {}
		self.texture_pool[texture.pool_key] = pooled
	end

	if #pooled >= MAX_POOLED then
		texture:Remove()
	else
		pooled[#pooled + 1] = texture
	end
end

function ShaderSource:ReleaseChunk(chunk)
	if chunk.vertex_buffer then
		chunk.vertex_buffer.buffer:Remove()
		chunk.vertex_buffer:Remove()
		chunk.vertex_buffer = nil
	end

	if chunk.height_texture then
		chunk.height_texture:Remove()
		chunk.height_texture = nil
	end

	for i = 1, #CHUNK_TEXTURES do
		local name = CHUNK_TEXTURES[i]

		if chunk[name] then
			self:RecycleTexture(chunk[name])
			chunk[name] = nil
		end
	end

	chunk.heights = nil
	chunk.border_heights = nil
end

function ShaderSource:GetPendingCount()
	local chunks = self.batch and #self.batch.chunks or 0

	for _, batch in ipairs(self.in_flight) do
		chunks = chunks + #batch.chunks
	end

	return #self.in_flight, chunks
end

function ShaderSource:Submit()
	local batch = self.batch

	if not batch then return end

	self.batch = nil
	local cmd = batch.cmd
	local offsets = {}
	local bytes = 0

	for i, chunk in ipairs(batch.chunks) do
		if batch.height_textures[i] then
			offsets[i] = bytes
			bytes = bytes + (chunk.request.samples + 2) * (chunk.request.samples + 2) * 4
		end
	end

	if bytes > 0 then
		batch.staging = Buffer.New{
			device = render.GetDevice(),
			size = bytes,
			usage = {"transfer_dst", "storage_buffer", "shader_device_address"},
			-- read back on the cpu: uncached memory makes every read a slow uncached access
			properties = {"host_visible", "host_coherent", "host_cached"},
		}

		for i, texture in pairs(batch.height_textures) do
			local samples = batch.chunks[i].request.samples + 2
			render.TransitionResourceTo(
				texture,
				"transfer_src_optimal",
				{
					cmd = cmd,
					srcStage = "all_commands",
					dstStage = "transfer",
				}
			)
			cmd:CopyImageToBuffer{
				image = texture:GetImage(),
				image_layout = "transfer_src_optimal",
				buffer = batch.staging,
				buffer_offset = offsets[i],
				width = samples,
				height = samples,
			}
		end

		local meshes = false

		for i, chunk in ipairs(batch.chunks) do
			if chunk.vertex_buffer and offsets[i] then
				if not meshes then
					meshes = true
					cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
				end

				local request = chunk.request
				tiles.RecordGpuMesh(
					cmd,
					batch.staging:GetDeviceAddress() + offsets[i],
					chunk.vertex_buffer,
					request.samples,
					request.size / (request.samples - 1),
					request.gpu_mesh.skirt_depth,
					chunk.gpu_shell > 0
				)
			end
		end

		-- tiles only use their vertices once the cpu saw this batch's fence, so the writes only have to be made available
		if meshes then
			cmd:PipelineBarrier{srcStage = "compute", dstStage = "bottom_of_pipe", memoryBarrier = true}
		end
	end

	batch.offsets = offsets
	cmd:End()
	batch.fence = table.remove(self.free_fences) or Fence.New(render.GetDevice())
	render.Submit(cmd, batch.fence)
	self.in_flight[#self.in_flight + 1] = batch
end

function ShaderSource:CompleteBatch(batch)
	render.GetQueue():RetireFence(batch.fence)
	self.free_fences[#self.free_fences + 1] = batch.fence
	local mapped = batch.staging and ffi.cast("float*", batch.staging:Map())

	for _, field in ipairs(batch.fields) do
		self:RecycleTexture(field)
	end

	for _, staging in ipairs(batch.upload_staging) do
		staging:Remove()
	end

	for i, chunk in ipairs(batch.chunks) do
		local texture = batch.height_textures[i]

		if texture then
			local samples = chunk.request.samples
			local border = samples + 2
			local count = samples * samples
			local border_heights = FloatArray(border * border)
			local heights = FloatArray(count)
			ffi.copy(border_heights, mapped + batch.offsets[i] / 4, border * border * 4)

			for row = 0, samples - 1 do
				ffi.copy(heights + row * samples, border_heights + (row + 1) * border + 1, samples * 4)
			end

			self:RecycleTexture(texture)
			local min_height = math.huge
			local max_height = -math.huge

			for j = 0, count - 1 do
				local h = heights[j]

				if h < min_height then min_height = h end

				if h > max_height then max_height = h end
			end

			chunk.heights = heights
			chunk.border_heights = border_heights
			chunk.min_height = min_height
			chunk.max_height = max_height
		end
	end

	if batch.staging then
		batch.staging:Unmap()
		batch.staging:Remove()
	end

	batch.cmd:Remove()

	for i, chunk in ipairs(batch.chunks) do
		batch.callbacks[i](chunk)
	end
end

function ShaderSource:Update()
	local in_flight = self.in_flight

	while in_flight[1] and in_flight[1].fence:IsSignaled() do
		self:CompleteBatch(table.remove(in_flight, 1))
	end
end

function ShaderSource:Finish()
	self:Submit()
	local in_flight = self.in_flight

	while in_flight[1] do
		local batch = table.remove(in_flight, 1)
		batch.fence:Wait()
		self:CompleteBatch(batch)
	end

	for _, pooled in pairs(self.texture_pool) do
		for i = #pooled, 1, -1 do
			pooled[i]:Remove()
			pooled[i] = nil
		end
	end
end

return ShaderSource
