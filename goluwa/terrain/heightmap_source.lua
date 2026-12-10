local Texture = import("goluwa/render/texture.lua")
local ShaderSource = import("goluwa/terrain/shader_source.lua")
local planet = import("goluwa/planet.lua")
local HeightmapSource = {}
local CLAMPED = {
	min_filter = "linear",
	mag_filter = "linear",
	wrap_s = "clamp_to_edge",
	wrap_t = "clamp_to_edge",
}
local NEAREST = {
	min_filter = "nearest",
	mag_filter = "nearest",
	wrap_s = "clamp_to_edge",
	wrap_t = "clamp_to_edge",
}

-- A terrain from maps. data:
-- size: the side of the square map in meters
-- origin: {x, z}, the world position the map is measured from
-- uv: {a, b, c, d}, the map coordinates of a world position x, z are, with p = (x, z) - origin,
--   u = (a * p.x + b * p.z) / size and v = (c * p.x + d * p.z) / size, the map is where both are in 0..1
-- outside: the height outside the map: "zero", "clamp" (the height of the nearest edge sample) or a number
--   (a constant height). The colors and layers outside always take the edge of the map.
-- max_height: the height of a full sample
-- min_height: the height of a zero sample (optional, 0)
-- height: {width, height, samples = uint16 array of width * height} (a height map)
-- color: a Texture, the color map, covering the map
-- indices: {width, height, samples = uint8 array}, the layer id at every height sample, 0 is none (optional)
-- triplanar_sharpness: how sharply steep faces switch between the projections of their dominant axis (optional, see TerrainSource)
-- layer_blend: "passes" draws the layers like CryEngine's terrain passes, each over the ones with a lower id with the square root of its weight as alpha (optional, a plain weighted blend)
-- layers: {[id] = {albedo, normal, height, height_scale, scale, detail, additive_detail, specular,
--   scatter, roughness, medium}}, the detail layers by id. albedo_side_x, normal_side_x, scale_side_x and detail_side_x
--   (and _side_z) are what faces facing x (and z) use instead (optional, the top's) (medium: the density of the terrain medium (`media.TERRAIN_MEDIUM`) the layer is made of, 0 is none, see features/medium.lua)
-- Returns a terrain source, source.Data is the data.
function HeightmapSource.New(data)
	local size = math.max(data.size, 1)
	local min_height = data.min_height or 0
	local height = data.height
	local indices = data.indices
	local has_layers = indices ~= nil
	local layers = data.layers or {}
	-- with no more than four layers, layer id n is always slot n, so per slot settings (scatter
	-- prototype layers) mean the same layer in every chunk; otherwise the most used layers of a chunk come first
	local fixed_slots = true

	for id in pairs(layers) do
		if id < 1 or id > 4 then fixed_slots = false end
	end

	local uv = data.uv
	local outside = data.outside
	local outside_glsl

	if outside == "zero" then
		outside_glsl = "if (any((uv < float2(0.0))) || any((uv > float2(1.0)))) return 0.0;"
	elseif outside == "clamp" then
		outside_glsl = "uv = clamp(uv, float2(0.0), float2(1.0));"
	else
		assert(type(outside) == "number", "outside is zero, clamp or a height")
		outside_glsl = string.format(
			"if (any((uv < float2(0.0))) || any((uv > float2(1.0)))) return %.6f;",
			outside
		)
	end

	local height_texture = Texture.New{
		width = height.width,
		height = height.height,
		format = "r16_unorm",
		buffer = height.samples,
		mip_map_levels = 1,
		sampler = CLAMPED,
	}
	local index_texture = has_layers and
		Texture.New{
			width = indices.width,
			height = indices.height,
			format = "r8_unorm",
			buffer = indices.samples,
			mip_map_levels = 1,
			sampler = NEAREST,
		} or
		nil
	local source = ShaderSource.New{
		Textures = {height_texture, data.color, index_texture},
		HeightGLSL = string.format(
			[[

			float2 map_uv(float2 world) {
				float2 p = world - float2(%.9f, %.9f);
				return float2(%.9f * p.x + %.9f * p.y, %.9f * p.x + %.9f * p.y) / %.6f;
			}

			float2 map_uv_clamped(float2 world) {
				return clamp(map_uv(world), float2(0.0), float2(1.0));
			}

			float terrain_height(float2 world) {
				float2 uv = map_uv(world);
				%s

				return %.6f + sample_texture(TEXTURE(terrain_bake.texture0), uv + float2(%.9f, %.9f)).r * %.6f;
			}
		]],
			data.origin[1],
			data.origin[2],
			uv[1],
			uv[2],
			uv[3],
			uv[4],
			size,
			outside_glsl,
			min_height,
			0.5 / height.width,
			0.5 / height.height,
			data.max_height - min_height
		),
		SplatGLSL = has_layers and
			[[

			int map_slot(int id) {
				if (id == terrain_bake.layer1) return 1;
				if (id == terrain_bake.layer2) return 2;
				if (id == terrain_bake.layer3) return 3;
				if (id == terrain_bake.layer4) return 4;
				if (id == terrain_bake.layer5) return 5;
				if (id == terrain_bake.layer6) return 6;
				if (id == terrain_bake.layer7) return 7;
				return 0;
			}

			int slot_layer(int slot) {
				switch (slot) {
					case 0: return terrain_bake.layer0;
					case 1: return terrain_bake.layer1;
					case 2: return terrain_bake.layer2;
					case 3: return terrain_bake.layer3;
					case 4: return terrain_bake.layer4;
					case 5: return terrain_bake.layer5;
					case 6: return terrain_bake.layer6;
					case 7: return terrain_bake.layer7;
				}

				return -1;
			}

			float4 map_slot_weights(float2 world, int first_slot) {
				int2 size = texture_size(TEXTURE(terrain_bake.texture2), 0);
				float2 p = map_uv_clamped(world) * float2(size);
				int2 base = int2(floor(p));
				float2 f = p - float2(base);
				float weights[8] = float[8](0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);

				for (int i = 0; i < 4; i++) {
					int2 offset = int2(i & 1, i >> 1);
					int2 cell = clamp(base + offset, int2(0), size - 1);
					int id = int(fetch_texel(TEXTURE(terrain_bake.texture2), cell, 0).r * 255.0 + 0.5);
					weights[map_slot(id)] += (offset.x == 1 ? f.x : 1.0 - f.x) * (offset.y == 1 ? f.y : 1.0 - f.y);
				}
]] .. (
				data.layer_blend == "passes" and
				[[

				float alphas[8];

				for (int slot = 0; slot < 8; slot++) {
					alphas[slot] = sqrt(weights[slot]);
				}

				float total = 0.0;

				for (int slot = 0; slot < 8; slot++) {
					float covered = 1.0;

					for (int other = 0; other < 8; other++) {
						if (slot_layer(other) > slot_layer(slot)) covered *= 1.0 - alphas[other];
					}

					weights[slot] = alphas[slot] * covered;
					total += weights[slot];
				}

				for (int slot = 0; slot < 8; slot++) {
					weights[slot] /= max(total, 0.0001);
				}
]] or
				""
			) .. [[

				return float4(weights[first_slot], weights[first_slot + 1], weights[first_slot + 2], weights[first_slot + 3]);
			}

			float4 terrain_splat(float2 world, float h, float3 n) {
				return map_slot_weights(world, 0);
			}
		]] or
			nil,
		Splat2GLSL = has_layers and
			[[

			float4 terrain_splat2(float2 world, float h, float3 n) {
				return map_slot_weights(world, 4);
			}
		]] or
			nil,
		ColorGLSL = [[
			float3 terrain_color(float2 world, float h, float3 n) {
				return sample_texture(TEXTURE(terrain_bake.texture1), map_uv_clamped(world)).rgb;
			}
		]],
		ColorFormat = "r8g8b8a8_srgb",
		SelectChunkLayers = has_layers and
			function(request)
				local samples = indices.samples
				local u1, v1 = HeightmapSource.ToMap(data, request.min_x, request.min_z)
				local u2, v2 = HeightmapSource.ToMap(data, request.min_x + request.size, request.min_z + request.size)
				local first_column = math.clamp(math.floor(math.min(u1, u2) * indices.width), 0, indices.width - 1)
				local last_column = math.clamp(math.ceil(math.max(u1, u2) * indices.width), 0, indices.width - 1)
				local first_row = math.clamp(math.floor(math.min(v1, v2) * indices.height), 0, indices.height - 1)
				local last_row = math.clamp(math.ceil(math.max(v1, v2) * indices.height), 0, indices.height - 1)
				local stride = math.max(math.floor(math.max(last_row - first_row, last_column - first_column) / 64), 1)
				local counts = {}
				local ids = {}

				for row = first_row, last_row, stride do
					for column = first_column, last_column, stride do
						local id = samples[row * indices.width + column]

						if id ~= 0 and layers[id] then
							if not counts[id] then ids[#ids + 1] = id end

							counts[id] = (counts[id] or 0) + 1
						end
					end
				end

				table.sort(ids, function(a, b)
					return counts[a] > counts[b]
				end)

				local chunk_layers = {}

				if fixed_slots then
					local slot_ids = {}

					for _, id in ipairs(ids) do
						chunk_layers[id] = layers[id]
						slot_ids[id] = id
					end

					return chunk_layers, slot_ids
				end

				for i = 9, #ids do
					ids[i] = nil
				end

				for i, id in ipairs(ids) do
					chunk_layers[i] = layers[id]
				end

				return chunk_layers, ids
			end or
			nil,
		MinHeight = min_height,
		MaxHeight = data.max_height,
		TriplanarSharpness = data.triplanar_sharpness,
		Layers = {},
	}
	source.Data = data
	source.HeightTexture = height_texture
	source.IndexTexture = index_texture
	return source
end

-- the map coordinates of a world position, the map is where both are in 0..1
function HeightmapSource.ToMap(data, x, z)
	local size = math.max(data.size, 1)
	local uv = data.uv
	local px, pz = x - data.origin[1], z - data.origin[2]
	return (uv[1] * px + uv[2] * pz) / size, (uv[3] * px + uv[4] * pz) / size
end

function HeightmapSource.UploadMaps(source)
	local data = source.Data
	source.HeightTexture:Upload(data.height.samples)

	if source.IndexTexture then source.IndexTexture:Upload(data.indices.samples) end
end

-- the world y of the surface at a world position (the map's height bilinear in the samples, minus the planet's curvature)
function HeightmapSource.SampleHeight(data, x, z)
	return HeightmapSource.SampleLocalHeight(data, x, z) - planet.GetDrop(x, z)
end

-- the height in meters above the datum at a world position, bilinear in the samples
function HeightmapSource.SampleLocalHeight(data, x, z)
	local u, v = HeightmapSource.ToMap(data, x, z)

	if u < 0 or u > 1 or v < 0 or v > 1 then
		local outside = data.outside

		if outside == "zero" then return 0 end

		if type(outside) == "number" then return outside end

		u, v = math.clamp(u, 0, 1), math.clamp(v, 0, 1)
	end

	local width, height = data.height.width, data.height.height
	local samples = data.height.samples
	local sample_x = math.min(u * width, width - 1)
	local sample_y = math.min(v * height, height - 1)
	local x0, y0 = math.floor(sample_x), math.floor(sample_y)
	local x1, y1 = math.min(x0 + 1, width - 1), math.min(y0 + 1, height - 1)
	local tx, ty = sample_x - x0, sample_y - y0
	local raw = math.lerp(
		ty,
		math.lerp(tx, samples[y0 * width + x0], samples[y0 * width + x1]),
		math.lerp(tx, samples[y1 * width + x0], samples[y1 * width + x1])
	)
	local min_height = data.min_height or 0
	return min_height + raw / 65535 * (data.max_height - min_height)
end

-- the surface type of the layer under a world position, nil without layers
function HeightmapSource.SampleSurface(data, x, z)
	local indices = data.indices

	if not indices then return nil end

	local u, v = HeightmapSource.ToMap(data, x, z)
	local row = math.clamp(math.floor(v * indices.height + 0.5), 0, indices.height - 1)
	local column = math.clamp(math.floor(u * indices.width + 0.5), 0, indices.width - 1)
	local layer = data.layers and data.layers[indices.samples[row * indices.width + column]]
	return layer and layer.surface
end

return HeightmapSource
