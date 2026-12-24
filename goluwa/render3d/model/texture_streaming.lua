local event = import("goluwa/event.lua")
local pvars = import("goluwa/cli/pvars.lua")
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local render3d, Visual
local texture_streaming = {}
pvars.StartGroup("Engine", "Textures", {prefix = "texture_"})
local budget_mib = pvars.Setup2{
	key = "r_texture_stream_budget",
	default = 1536,
	min = 64,
	integer = true,
	help = "MiB of streamed textures kept resident, the ones nothing needs up close are cut back past this",
}
pvars.EndGroup()
local PASS_FRAMES = 12
local MAX_LOADING = 8
local MAX_STARTS = 4
local MAX_UPLOADS = 3
local MAX_SHRINKS = 4
local UPLOAD_BYTES = 24 * 1024 * 1024
local MIN_DISTANCE = 0.25
local tan, sqrt, floor, log, max, min = math.tan, math.sqrt, math.floor, math.log, math.max, math.min
local material_textures = setmetatable({}, {__mode = "k"})
local polygon_density = setmetatable({}, {__mode = "k"})
local scan_index = 0
local scan_pass = 0
-- which textures should change is decided once per pass and worked through until the next one
local up, down, active = {}, {}, {}
local up_index, down_index = 1, 1
local down_sorted = false
local total = 0

-- the ones that went unneeded the longest first, those just left behind are likely to be needed again.
local function by_unneeded(a, b)
	a, b = a.stream, b.stream

	if a.needed_pass ~= b.needed_pass then return a.needed_pass < b.needed_pass end

	return a.saving > b.saving
end

local function by_need(a, b)
	return a.stream.need > b.stream.need
end

local function get_textures(material)
	local list = material_textures[material]

	if not list then
		list = {}

		for _, info in ipairs(material:GetTextures()) do
			list[#list + 1] = info.texture
		end

		material_textures[material] = list
	end

	return list
end

-- uv units per meter, from a sample of the triangles
local function get_uv_density(polygon, entry)
	local density = polygon_density[polygon]

	if density then return density end

	local packed = polygon.packed

	if not packed or packed.index_count < 3 then
		local box = entry.source_aabb
		local extent = max(box.max_x - box.min_x, box.max_y - box.min_y, box.max_z - box.min_z, 0.01)
		return 1 / extent
	end

	local vertices, indices = packed.vertices, packed.indices
	local step = max(1, floor(packed.index_count / 3 / 200))
	local world_area, uv_area = 0, 0

	for t = 0, packed.index_count / 3 - 1, step do
		local a, b, c = vertices[indices[t * 3]], vertices[indices[t * 3 + 1]], vertices[indices[t * 3 + 2]]
		local ax, ay, az = a.position[0], a.position[1], a.position[2]
		local e1x, e1y, e1z = b.position[0] - ax, b.position[1] - ay, b.position[2] - az
		local e2x, e2y, e2z = c.position[0] - ax, c.position[1] - ay, c.position[2] - az
		local cx, cy, cz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
		world_area = world_area + sqrt(cx * cx + cy * cy + cz * cz) * 0.5
		uv_area = uv_area + math.abs(
				(
						b.uv[0] - a.uv[0]
					) * (
						c.uv[1] - a.uv[1]
					) - (
						c.uv[0] - a.uv[0]
					) * (
						b.uv[1] - a.uv[1]
					)
			) * 0.5
	end

	density = world_area > 0 and uv_area > 0 and sqrt(uv_area / world_area) or 1
	polygon_density[polygon] = density
	return density
end

-- render entries are rebuilt into a new table whenever a material, override or tint changes, so the table is the cache key
local function get_streams(component)
	local entries = component:GetRenderEntries()
	local cache = component.texture_streams

	if cache and cache.entries == entries then return cache end

	cache = {entries = entries, textures = {}, factors = {}}
	local textures, factors = cache.textures, cache.factors

	for _, entry in ipairs(entries) do
		local material = component:GetResolvedMaterial(entry)
		local list = get_textures(material)

		if list[1] then
			local uv_scale = 1
			local transform = material:GetBaseTextureTransformU()

			if transform then uv_scale = max(math.abs(transform.x), 1e-3) end

			local factor = 1 / (get_uv_density(entry.polygon3d, entry) * uv_scale)

			for t = 1, #list do
				textures[#textures + 1] = list[t]
				factors[#factors + 1] = factor
			end
		end
	end

	component.texture_streams = cache
	return cache
end

local function scan(components, first, last, camera_x, camera_y, camera_z, pixels_per_meter_at_one)
	for i = first, last do
		local component = components[i]
		-- only a visual that rests has it, and loses it when it moves or its bounds change
		local box = component.scene_box
		local streams = component.texture_streams

		if not box or not streams or streams.entries ~= component.RenderEntries then
			streams = get_streams(component)
			box = streams.textures[1] and component:GetWorldAABB()
		end

		local textures = streams.textures

		if textures[1] then
			if box and box.min_x <= box.max_x then
				local dx = max(box.min_x - camera_x, 0, camera_x - box.max_x)
				local dy = max(box.min_y - camera_y, 0, camera_y - box.max_y)
				local dz = max(box.min_z - camera_z, 0, camera_z - box.max_z)
				local pixels_per_meter = pixels_per_meter_at_one / max(sqrt(dx * dx + dy * dy + dz * dz), MIN_DISTANCE)
				local factors = streams.factors

				for t = 1, #textures do
					local stream = textures[t].stream

					if stream then
						local need = pixels_per_meter * factors[t]

						if need > stream.need_next then stream.need_next = need end
					end
				end
			end
		end
	end
end

local function is_busy(stream)
	return stream.loading or stream.uploading or stream.pending ~= nil
end

local function clear(list)
	for i = 1, #list do
		list[i] = nil
	end
end

local function finish_pass(streamed)
	scan_index = 0
	scan_pass = scan_pass + 1
	clear(up)
	clear(down)
	clear(active)
	up_index, down_index = 1, 1
	down_sorted = false
	total = 0

	for texture in pairs(streamed) do
		local stream = texture.stream
		stream.need = stream.need_next
		stream.need_next = 0
		local ratio = stream.full_size / max(min(stream.need, stream.full_size), 1)
		stream.wanted = min(stream.base_drop, stream.min_drop + floor(log(ratio) / log(2) + 1e-6))

		if stream.wanted <= stream.drop then stream.needed_pass = scan_pass end

		if is_busy(stream) then
			total = total + stream.bytes_from[stream.target + 1]
			active[#active + 1] = texture
		else
			total = total + stream.bytes

			if stream.wanted < stream.drop then
				up[#up + 1] = texture
			elseif stream.wanted > stream.drop then
				down[#down + 1] = texture
			end
		end
	end

	table.sort(up, by_need)
end

-- uploads what was decoded since, returns how many are still on their way
local function update_active()
	local uploads, upload_bytes = 0, 0
	local loading = 0

	for i = #active, 1, -1 do
		local texture = active[i]
		local stream = texture.stream

		if not texture:IsValid() or not is_busy(stream) then
			table.remove(active, i)
		else
			if stream.pending and uploads < MAX_UPLOADS and upload_bytes < UPLOAD_BYTES then
				upload_bytes = upload_bytes + stream.bytes_from[stream.target + 1]
				texture:UploadStreamLevel(stream.pending, stream.target)
				uploads = uploads + 1
			end

			if not stream.pending and not stream.shrinking then loading = loading + 1 end
		end
	end

	return loading
end

-- returns how many bytes the next one is short of, or how far over the budget it is
local function sharpen(budget, loading)
	local starts = 0

	while up[up_index] and starts < MAX_STARTS and loading + starts < MAX_LOADING do
		local texture = up[up_index]

		if texture:IsValid() then
			local stream = texture.stream
			local extra = stream.bytes_from[stream.wanted + 1] - stream.bytes

			if total + extra > budget then return total + extra - budget end

			texture:RequestStreamLevel(stream.wanted)
			active[#active + 1] = texture
			total = total + extra
			starts = starts + 1
		end

		up_index = up_index + 1
	end

	return total - budget
end

local function shrink(to_free)
	if not down_sorted then
		for i = 1, #down do
			local stream = down[i].stream
			stream.saving = stream.bytes - stream.bytes_from[stream.wanted + 1]
		end

		table.sort(down, by_unneeded)
		down_sorted = true
	end

	local shrinks = 0

	while down[down_index] and shrinks < MAX_SHRINKS and to_free > 0 do
		local texture = down[down_index]

		if texture:IsValid() then
			local stream = texture.stream
			texture:ShrinkStreamLevel(stream.wanted)
			active[#active + 1] = texture
			total = total - stream.saving
			to_free = to_free - stream.saving
			shrinks = shrinks + 1
		end

		down_index = down_index + 1
	end
end

function texture_streaming.Update()
	Texture.PollStreamUploads()
	local streamed = Texture.GetStreamed()

	if not next(streamed) then return end

	render3d = render3d or import("goluwa/render3d/render3d.lua")
	Visual = Visual or import("goluwa/entities/components/visual.lua")
	local camera = render3d.GetCamera()

	if not camera then return end

	local position = camera:GetPosition()
	local components = Visual.Instances
	local count = #components
	local first = scan_index + 1
	local last = min(scan_index + math.ceil(count / PASS_FRAMES), count)
	local height = render.GetRenderImageSize().y
	scan(
		components,
		first,
		last,
		position.x,
		position.y,
		position.z,
		height / (2 * tan(camera:GetFOV() / 2))
	)
	scan_index = last

	if scan_index >= count then finish_pass(streamed) end

	local to_free = sharpen(budget_mib:Get() * 1024 * 1024, update_active())

	if to_free > 0 and down[down_index] then shrink(to_free) end
end

event.AddListener("Update", "texture_streaming", texture_streaming.Update)
return texture_streaming
