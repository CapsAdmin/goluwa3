local vfs = import("goluwa/vfs.lua")
local fs = import("goluwa/filesystem/fs.lua")
local file_path = import("goluwa/filesystem/path.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
-- Wavefront obj: positions, texture coordinates and normals, faces of any size as a fan, one mesh per usemtl.
-- Coordinates are taken as they are. Of the mtl only the diffuse colour and map are read
local obj = {}

local function read(path)
	return vfs.Read(path) or fs.read_file(path)
end

-- name = {Color, Texture} of every material in a mtl file's text
function obj.ParseMaterials(str)
	local materials = {}
	local current

	for line in str:gmatch("[^\r\n]+") do
		local key, rest = line:match("^%s*(%S+)%s+(.-)%s*$")

		if key == "newmtl" then
			current = {}
			materials[rest] = current
		elseif current and key == "Kd" then
			local r, g, b = rest:match("^(%S+)%s+(%S+)%s+(%S+)")
			current.Color = {tonumber(r) or 1, tonumber(g) or 1, tonumber(b) or 1}
		elseif current and key == "map_Kd" then
			-- options come before the file name, which is the last word
			current.Texture = rest:match("([^%s]+)$")
		end
	end

	return materials
end

-- the meshes of an obj file's text, as {Material = name or false, Vertices = {{pos, uv, normal}, ...}} with three
-- vertices per triangle, and the mtl files it names. HasNormals is false for a mesh that needs them built
function obj.Parse(str)
	local positions, uvs, normals = {}, {}, {}
	local meshes, libraries = {}, {}
	local by_material = {}
	local mesh

	local function use(name)
		mesh = by_material[name]

		if not mesh then
			mesh = {Material = name, Vertices = {}, HasNormals = true}
			by_material[name] = mesh
			meshes[#meshes + 1] = mesh
		end
	end

	local function index(value, count)
		value = tonumber(value)

		if not value then return nil end

		return value < 0 and count + value + 1 or value
	end

	local function copy(vertex)
		return {
			pos = vertex.pos:Copy(),
			uv = vertex.uv:Copy(),
			normal = vertex.normal and vertex.normal:Copy() or nil,
		}
	end

	local function vertex(word)
		local p, t, n = word:match("^(-?%d+)/?(-?%d*)/?(-?%d*)")
		local pos = positions[index(p, #positions)]

		if not pos then return nil end

		local uv = uvs[index(t, #uvs)]
		local normal = normals[index(n, #normals)]

		if not normal then mesh.HasNormals = false end

		return {
			pos = pos:Copy(),
			uv = uv and uv:Copy() or Vec2(0, 0),
			normal = normal and normal:Copy() or nil,
		}
	end

	for line in str:gmatch("[^\r\n]+") do
		local key, rest = line:match("^%s*(%S+)%s+(.-)%s*$")

		if key == "v" then
			local x, y, z = rest:match("^(%S+)%s+(%S+)%s+(%S+)")
			positions[#positions + 1] = Vec3(tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0)
		elseif key == "vt" then
			local u, v = rest:match("^(%S+)%s*(%S*)")
			uvs[#uvs + 1] = Vec2(tonumber(u) or 0, 1 - (tonumber(v) or 0))
		elseif key == "vn" then
			local x, y, z = rest:match("^(%S+)%s+(%S+)%s+(%S+)")
			local normal = Vec3(tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0)
			normals[#normals + 1] = normal:GetLength() > 0 and normal:GetNormalized() or Vec3(0, 1, 0)
		elseif key == "f" then
			if not mesh then use(false) end

			local first, previous

			for word in rest:gmatch("%S+") do
				local current = vertex(word)

				if current then
					if first and previous then
						local vertices = mesh.Vertices
						-- an obj face is counter clockwise seen from its front, ours are the other way around
						vertices[#vertices + 1] = copy(first)
						vertices[#vertices + 1] = copy(current)
						vertices[#vertices + 1] = copy(previous)
					end

					first = first or current
					previous = current
				end
			end
		elseif key == "usemtl" then
			use(rest)
		elseif key == "mtllib" then
			libraries[#libraries + 1] = rest
		end
	end

	return meshes, libraries
end

model_loader.AddModelDecoder("obj", function(path, full_path, mesh_callback)
	local meshes, libraries = obj.Parse(assert(read(full_path), "cannot read " .. full_path))
	local directory = file_path.GetFolderFromPath(full_path) or ""
	local definitions = {}

	for _, library in ipairs(libraries) do
		local str = read(directory .. library:gsub("^%./", ""))

		if str then
			for name, definition in pairs(obj.ParseMaterials(str)) do
				definitions[name] = definition
			end
		end
	end

	for _, mesh in ipairs(meshes) do
		if mesh.Vertices[1] then
			local poly = Polygon3D.New()
			poly:SetName(path)

			for _, vertex in ipairs(mesh.Vertices) do
				poly:AddVertex(vertex)
			end

			if not mesh.HasNormals then
				poly:BuildNormals()
				poly:SmoothNormals()
			end

			poly:Upload()
			local definition = mesh.Material and definitions[mesh.Material] or {}
			local color = definition.Color or {1, 1, 1}
			local material = Material.New{
				Name = mesh.Material or path,
				ColorMultiplier = Color(color[1], color[2], color[3], 1),
				MetallicMultiplier = 0,
				RoughnessMultiplier = 0.6,
			}
			local texture = definition.Texture and directory .. definition.Texture:gsub("^%./", "")

			if texture and vfs.IsFile(texture) then
				material:SetAlbedoTexture(Material.SRGBTexture(texture))
			end

			mesh_callback(poly, material)
		end
	end
end)

return obj
