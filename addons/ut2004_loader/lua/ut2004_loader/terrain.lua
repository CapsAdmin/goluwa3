local ffi = require("ffi")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local Texture = import("goluwa/render/texture.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Color = import("goluwa/structs/color.lua")
local families = import("goluwa/render3d/material/families.lua")
local surface_programs = import("goluwa/render3d/material/surface_programs.lua")
local crypto = import("goluwa/crypto.lua")
local bc = import("goluwa/codecs/bc.lua")
local game = import("lua/ut2004_loader/game.lua")
local units = import("lua/ut2004_loader/units.lua")
local ut_texture = import("lua/ut2004_loader/texture.lua")
local ut_material = import("lua/ut2004_loader/material.lua")
local terrain = {}
terrain.CHUNK_QUADS = 64
terrain.ROUGHNESS = 0.9
local uint8_array_t = ffi.typeof("uint8_t[?]")
local uint16_ptr = ffi.typeof("const uint16_t *")
local uint32_array_t = ffi.typeof("uint32_t[?]")
local F = ut_texture.FORMATS
local WEIGHT_SAMPLER = {
	min_filter = "linear",
	mag_filter = "linear",
	mipmap_mode = "linear",
	wrap_s = "clamp_to_edge",
	wrap_t = "clamp_to_edge",
}

local function read_bits(pkg, value)
	if not value or not value.raw_offset then return nil end

	local r = pkg.reader
	r:Seek(value.raw_offset)
	local words = {}

	for i = 0, r:Compact() - 1 do
		words[i] = r:U32()
	end

	return words
end

local function get_bit(words, index)
	local word = words[bit.rshift(index, 5)]
	return word ~= nil and bit.band(word, bit.lshift(1, bit.band(index, 31))) ~= 0
end

-- the weight of a layer as one byte per texel, from the alpha of its alpha map (or the value of a grey one)
local function read_weights(pkg, export)
	local props = pkg:ReadExport(export)
	local decoded = ut_texture.Decode(pkg, export)
	local w, h = decoded.width, decoded.height
	local rgba = decoded.is_compressed and
		bc.Decode(decoded.vulkan_format:match("^(bc%d)"), decoded.data, w, h) or
		decoded.data
	local channel = (props.Format == F.L8 or props.Format == F.G16) and 0 or 3
	local out = uint8_array_t(w * h)

	for i = 0, w * h - 1 do
		out[i] = rgba[i * 4 + channel]
	end

	return out, w, h
end

function terrain.Read(pkg, export)
	local props = pkg:ReadExport(export)
	local height_pkg, height_export = game.ResolveObject(pkg, props.TerrainMap)
	local mip = ut_texture.ReadMips(height_pkg, height_export)[1]
	assert(height_pkg:ReadExport(height_export).Format == F.G16, export.object_name .. ": the terrain map is not G16")
	local self = {
		name = export.object_name,
		width = mip.width,
		height = mip.height,
		heights = ffi.cast(uint16_ptr, height_pkg.reader.ptr + mip.offset),
		height_pkg = height_pkg,
		scale = props.TerrainScale or {x = 64, y = 64, z = 64},
		location = props.Location or {x = 0, y = 0, z = 0},
		visibility = read_bits(pkg, props.QuadVisibilityBitmap),
		edge_turns = read_bits(pkg, props.EdgeTurnBitmap),
		layers = {},
	}

	for i = 0, 31 do
		local layer = props.Layers and props.Layers[i]

		if type(layer) == "table" and layer.Texture and layer.Texture ~= 0 then
			local material_pkg, material_export = game.ResolveObject(pkg, layer.Texture)

			if material_export then
				local entry = {
					index = i,
					desc = ut_material.Describe(material_pkg, material_export),
					uscale = layer.UScale or 1,
					vscale = layer.VScale or 1,
					upan = layer.UPan or 0,
					vpan = layer.VPan or 0,
					rotation = layer.TextureRotation or 0,
					axis = layer.TextureMapAxis or 0,
				}
				local alpha_pkg, alpha_export = game.ResolveObject(pkg, layer.AlphaMap or 0)

				if alpha_export then
					entry.weights, entry.weights_width, entry.weights_height = read_weights(alpha_pkg, alpha_export)
				end

				if entry.desc.texture then self.layers[#self.layers + 1] = entry end
			end
		end
	end

	return self
end

function terrain.GetHeight(self, x, y)
	x = math.clamp(x, 0, self.width - 1)
	y = math.clamp(y, 0, self.height - 1)
	return self.location.z + (self.heights[y * self.width + x] - 32768) * self.scale.z / 256
end

local function layer_weight(layer, u, v)
	if not layer.weights then return 1 end

	local x = math.clamp(math.floor(u * layer.weights_width), 0, layer.weights_width - 1)
	local y = math.clamp(math.floor(v * layer.weights_height), 0, layer.weights_height - 1)
	return layer.weights[y * layer.weights_width + x] / 255
end

-- every layer but the first packed four to a texture at one resolution, the first is the base every other is drawn over
local function build_weight_textures(self)
	local size_w, size_h = 1, 1

	for _, layer in ipairs(self.layers) do
		if layer.weights then
			size_w = math.max(size_w, layer.weights_width)
			size_h = math.max(size_h, layer.weights_height)
		end
	end

	local textures = {}

	for first = 2, #self.layers, 4 do
		local data = uint8_array_t(size_w * size_h * 4)

		for channel = 0, 3 do
			local layer = self.layers[first + channel]

			if layer then
				layer.weight_texture = #textures + 1
				layer.weight_channel = channel

				for y = 0, size_h - 1 do
					for x = 0, size_w - 1 do
						data[(y * size_w + x) * 4 + channel] = layer_weight(layer, (x + 0.5) / size_w, (y + 0.5) / size_h) * 255
					end
				end
			end
		end

		textures[#textures + 1] = Texture.New{
			width = size_w,
			height = size_h,
			format = "r8g8b8a8_unorm",
			buffer = data,
			mip_map_levels = "auto",
			sampler = WEIGHT_SAMPLER,
		}
	end

	self.weight_textures = textures
	self.weight_size = {size_w, size_h}
end

-- a layer repeats every UScale quads, as its saved TerrainMatrix shows
local function tile_size(self, layer)
	return layer.uscale * math.abs(self.scale.x),
	layer.vscale * math.abs(self.scale.y)
end

-- uv0 is the world position over the tile size of the chunk's base layer (so the fallback albedo is that layer),
-- uv1 the weight map and uv2.x the world height in the units of uv0
local function build_program(chunk_layers, slots)
	local out = {
		"void SP_MAIN(float2 uv, inout SurfaceProgramResult r) {\n",
		"\tfloat2 weight_uv = sp_uv(uv, 1);\n",
		"\tfloat height = sp_uv(uv, 2).x;\n",
		"\tfloat3 color = float3(0.0);\n",
		"\tfloat roughness = 0.0;\n",
	}

	for k, layer in ipairs(chunk_layers) do
		local a, b = (k - 1) * 2, (k - 1) * 2 + 1
		local projected = layer.axis == 1 and
			"float2(uv.x, height)" or
			layer.axis == 2 and
			"float2(uv.y, height)" or
			"uv"
		out[#out + 1] = string.format(
			"\t{\n\t\tfloat4 m = sp_param(%d);\n\t\tfloat4 pan = sp_param(%d);\n\t\tfloat2 p = %s;\n\t\tfloat3 c = sample_texture(TEXTURE(sp_texture(%d)), float2(dot(m.xy, p), dot(m.zw, p)) + pan.xy).rgb * pan.z;\n",
			a,
			b,
			projected,
			slots.albedo[layer]
		)

		if k == 1 then
			out[#out + 1] = "\t\tcolor = c;\n\t\troughness = pan.w;\n\t}\n"
		else
			out[#out + 1] = string.format(
				"\t\tfloat w = sample_texture(TEXTURE(sp_texture(%d)), weight_uv)[%d];\n\t\tcolor = lerp(color, c, w);\n\t\troughness = lerp(roughness, pan.w, w);\n\t}\n",
				slots.weights[layer.weight_texture],
				layer.weight_channel
			)
		end
	end

	out[#out + 1] = "\tr.albedo = color;\n\tr.roughness = roughness;\n\tr.metallic = 0.0;\n}\n"
	return table.concat(out)
end

-- the layers a chunk draws: its base layer and the ones with weight in it, as many as the texture slots hold
local function choose_layers(self, x0, y0, x1, y1)
	local sums = {}

	for i, layer in ipairs(self.layers) do
		local sum = 0

		for y = y0, y1, math.max(1, math.floor((y1 - y0) / 8)) do
			for x = x0, x1, math.max(1, math.floor((x1 - x0) / 8)) do
				sum = sum + layer_weight(layer, x / self.width, y / self.height)
			end
		end

		sums[i] = sum
	end

	local order = {}

	for i = 2, #self.layers do
		if sums[i] > 0 then order[#order + 1] = i end
	end

	table.sort(order, function(a, b)
		return sums[a] > sums[b]
	end)

	local chosen = {[1] = true}
	local albedo = {[self.layers[1].desc.texture.export] = true}
	local weights = {}
	local used = 1

	for _, i in ipairs(order) do
		local layer = self.layers[i]
		local cost = (
				albedo[layer.desc.texture.export] and
				0 or
				1
			) + (
				weights[layer.weight_texture] and
				0 or
				1
			)

		if used + cost <= surface_programs.TEXTURE_SLOTS then
			chosen[i] = true
			albedo[layer.desc.texture.export] = true
			weights[layer.weight_texture] = true
			used = used + cost
		end
	end

	local list = {}
	local base, best = self.layers[1], -1

	for i = 1, #self.layers do
		if chosen[i] then
			list[#list + 1] = self.layers[i]

			if sums[i] > best then base, best = self.layers[i], sums[i] end
		end
	end

	return list, base
end

local function layer_look(layer)
	local stats = ut_texture.GetStats(layer.desc.texture.pkg, layer.desc.texture.export)
	local pbr = families.PBR[layer.desc.family]
	return families.GetAlbedoGain(
		layer.desc.family,
		stats.luminance,
		math.max(stats.color[1], stats.color[2], stats.color[3])
	),
	pbr and pbr[2] == 0 and pbr[1] or terrain.ROUGHNESS
end

local function build_material(self, chunk_layers, base)
	local slots = {albedo = {}, weights = {}}
	local textures = {}
	local by_export = {}

	for _, layer in ipairs(chunk_layers) do
		local export = layer.desc.texture.export

		if not by_export[export] then
			textures[#textures + 1] = ut_texture.Load(layer.desc.texture.pkg, export, true)
			by_export[export] = #textures - 1
		end

		slots.albedo[layer] = by_export[export]
	end

	for k, layer in ipairs(chunk_layers) do
		if k > 1 and slots.weights[layer.weight_texture] == nil then
			textures[#textures + 1] = self.weight_textures[layer.weight_texture]
			slots.weights[layer.weight_texture] = #textures - 1
		end
	end

	local base_u, base_v = tile_size(self, base)
	local base_gain, base_roughness = layer_look(base)
	local params = {}

	for k, layer in ipairs(chunk_layers) do
		local u, v = tile_size(self, layer)
		local angle = math.rad(layer.rotation)
		local c, s = math.cos(angle), math.sin(angle)
		local su, sv = base_u / u, base_v / v
		params[(k - 1) * 2 + 1] = {c * su, -s * su, s * sv, c * sv}
		local gain, roughness = layer_look(layer)
		params[(k - 1) * 2 + 2] = {
			layer.upan / layer.desc.usize,
			layer.vpan / layer.desc.vsize,
			gain / base_gain,
			roughness,
		}
	end

	local source = build_program(chunk_layers, slots)
	local material = Material.New{Name = self.name}
	material:SetAlbedoTexture(ut_texture.Load(base.desc.texture.pkg, base.desc.texture.export, true))
	material:SetRoughnessMultiplier(base_roughness)
	material:SetMetallicMultiplier(0)
	material:SetColorMultiplier(Color(base_gain, base_gain, base_gain, 1))
	material:SetSurfaceProgram(surface_programs.Register(crypto.CRC32(source), source, "ut2004 terrain"))
	local buffer, low, high = surface_programs.CreateParams(params)
	material.surface_program_params = buffer
	material:SetSurfaceProgramParamsLow(low)
	material:SetSurfaceProgramParamsHigh(high)

	for i, texture in ipairs(textures) do
		material["SetSurfaceProgramTexture" .. (i - 1)](material, texture)
	end

	return material
end

-- the terrain in chunks of CHUNK_QUADS quads, each {vertices, indices, material, min, max} in engine space
function terrain.BuildChunks(self, sky_placement)
	if not self.layers[1] then return {} end

	build_weight_textures(self)
	local w, h = self.width, self.height
	local sx, sy, sz = self.scale.x, self.scale.y, self.scale.z
	local lx, ly = self.location.x, self.location.y
	local scale = units.SCALE
	local chunks = {}
	local quads = terrain.CHUNK_QUADS

	for y0 = 0, h - 2, quads do
		for x0 = 0, w - 2, quads do
			local x1, y1 = math.min(x0 + quads, w - 1), math.min(y0 + quads, h - 1)
			local chunk_layers, base = choose_layers(self, x0, y0, x1, y1)
			local base_u, base_v = tile_size(self, base)
			local cw = x1 - x0 + 1
			local vertex_count = cw * (y1 - y0 + 1)
			local vertices = vertex_math.VertexType(vertex_count)
			local min_x, min_y, min_z = math.huge, math.huge, math.huge
			local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge
			local weight_offset_u, weight_offset_v = 0.5 / self.weight_size[1], 0.5 / self.weight_size[2]

			for y = y0, y1 do
				for x = x0, x1 do
					local vertex = vertices[(y - y0) * cw + (x - x0)]
					local wx, wy = lx + (x - w / 2) * sx, ly + (y - h / 2) * sy
					local wz = terrain.GetHeight(self, x, y)
					local px, py, pz = wx, wy, wz

					if sky_placement then px, py, pz = sky_placement:Transform(px, py, pz) end

					local ex, ey, ez = py * scale, pz * scale, -px * scale
					vertex.position[0], vertex.position[1], vertex.position[2] = ex, ey, ez
					local dx = (terrain.GetHeight(self, x + 1, y) - terrain.GetHeight(self, x - 1, y)) / (2 * sx)
					local dy = (terrain.GetHeight(self, x, y + 1) - terrain.GetHeight(self, x, y - 1)) / (2 * sy)
					local length = math.sqrt(dx * dx + dy * dy + 1)
					vertex.normal[0], vertex.normal[1], vertex.normal[2] = -dy / length, 1 / length, dx / length
					vertex.uv[0], vertex.uv[1] = wx / base_u, wy / base_v
					vertex.uv12[0], vertex.uv12[1] = x / w + weight_offset_u, y / h + weight_offset_v
					vertex.uv12[2] = wz / base_u
					vertex.vertex_color[0], vertex.vertex_color[1], vertex.vertex_color[2], vertex.vertex_color[3] = 1, 1, 1, 1
					min_x, min_y, min_z = math.min(min_x, ex), math.min(min_y, ey), math.min(min_z, ez)
					max_x, max_y, max_z = math.max(max_x, ex), math.max(max_y, ey), math.max(max_z, ez)
				end
			end

			local indices = uint32_array_t((x1 - x0) * (y1 - y0) * 6)
			local index_count = 0

			for y = y0, y1 - 1 do
				for x = x0, x1 - 1 do
					local quad = y * w + x

					if not self.visibility or get_bit(self.visibility, quad) then
						local v00 = (y - y0) * cw + (x - x0)
						local v10, v01, v11 = v00 + 1, v00 + cw, v00 + cw + 1
						local a, b, c, d, e, f

						if self.edge_turns and get_bit(self.edge_turns, quad) then
							a, b, c, d, e, f = v00, v10, v01, v10, v11, v01
						else
							a, b, c, d, e, f = v00, v10, v11, v00, v11, v01
						end

						indices[index_count], indices[index_count + 1], indices[index_count + 2] = a, b, c
						indices[index_count + 3], indices[index_count + 4], indices[index_count + 5] = d, e, f
						index_count = index_count + 6
					end
				end
			end

			if index_count > 0 then
				vertex_math.BuildTangents(vertices, vertex_count, indices, index_count)
				chunks[#chunks + 1] = {
					vertices = vertices,
					vertex_count = vertex_count,
					indices = indices,
					index_count = index_count,
					material = build_material(self, chunk_layers, base),
					min = {min_x, min_y, min_z},
					max = {max_x, max_y, max_z},
				}
			end
		end
	end

	return chunks
end

return terrain
