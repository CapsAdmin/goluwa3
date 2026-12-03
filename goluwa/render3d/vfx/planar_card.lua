local startup = import("goluwa/startup.lua")
local planar_card = {}
import.loaded["goluwa/render3d/vfx/planar_card.lua"] = planar_card
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local ffi = require("ffi")
local Entity = import("goluwa/entities/entity.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local cutout_texture = import("goluwa/render/cutout_texture.lua")
local Texture = import("goluwa/render/texture.lua")
local codec = import("goluwa/codec.lua")
local lod = import("goluwa/render3d/model/lod.lua")
local Quat = import("goluwa/structs/quat.lua")
local Rect = import("goluwa/structs/rect.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
planar_card.TEXEL = 0.004
planar_card.MAX_SIZE = 1024
planar_card.PADDING = 1.01
planar_card.TEXELS_PER_PIXEL = 2
planar_card.DILATE_PASSES = 8
planar_card.BAKE_TIMEOUT_FRAMES = 600
planar_card.BAKE_BUDGET = 0.1
planar_card.ALPHA_CUTOFF = 0.5
planar_card.baked_listeners = planar_card.baked_listeners or {}
local cache = {}
local pending = {}
local uint8_ptr_t = ffi.typeof("uint8_t *")
local AXES = {Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)}
local SAMPLER = {
	min_filter = "linear",
	mag_filter = "linear",
	mipmap_mode = "linear",
	wrap_s = "clamp_to_edge",
	wrap_t = "clamp_to_edge",
}

local function configure_camera(self)
	local view = self.view
	self.camera:SetViewport(Rect(0, 0, self:GetWidth(), self:GetHeight()))
	self.camera:SetOrthoMode(true)
	self.camera:SetOrthoHalfHeight(view.half_height)
	self.camera:SetNearZ(0.01)
	self.camera:SetFarZ(view.depth * 3)
	self.camera:SetPosition(view.center - view.forward * view.depth)
	self.camera:SetRotation(view.rotation)
	return self.camera
end

local function view_rotation(forward)
	local rotation = Quat()
	rotation:Identity()
	rotation:RotateYaw(math.atan2(-forward.x, -forward.z))
	rotation:RotatePitch(math.asin(math.clamp(forward.y, -1, 1)))
	return rotation
end

local function are_textures_ready(visual)
	for _, entry in ipairs(visual:GetRenderEntries()) do
		local texture = visual:GetResolvedMaterial(entry):GetAlbedoTexture()

		if texture and not texture:IsReady() then return false end
	end

	return true
end

function planar_card.Bake(visual, callback)
	local aabb = visual:BuildAABB()
	local min = Vec3(aabb.min_x, aabb.min_y, aabb.min_z)
	local max = Vec3(aabb.max_x, aabb.max_y, aabb.max_z)
	local size = max - min
	local center = (min + max) * 0.5
	local thin = size.x <= size.y and size.x <= size.z and 1 or (size.y <= size.z and 2 or 3)
	local axis = AXES[thin]
	local rotation = view_rotation(-axis)
	local right, up = rotation:GetRight(), rotation:GetUp()
	local half_width = math.abs(size:GetDot(right)) * 0.5 * planar_card.PADDING
	local half_height = math.abs(size:GetDot(up)) * 0.5 * planar_card.PADDING
	local texel = math.max(
		planar_card.TEXEL,
		half_width * 2 / planar_card.MAX_SIZE,
		half_height * 2 / planar_card.MAX_SIZE
	)
	local width = math.max(math.ceil(half_width * 2 / texel), 4)
	local height = math.max(math.ceil(half_height * 2 / texel), 4)
	local depth = size:GetLength() + 1
	local atlas_width = width * 2
	local albedo = ffi.new("uint8_t[?]", atlas_width * height * 4)
	local normals = ffi.new("uint8_t[?]", atlas_width * height * 4)
	local preview = import("goluwa/render3d/tools/forward_preview.lua").New{
		Width = width,
		Height = height,
		AmbientStrength = 1,
		LightStrength = 0,
		ConfigureCamera = configure_camera,
	}
	local faces = {}

	for side, forward in ipairs{-axis, axis} do
		local face_rotation = view_rotation(forward)
		local face = {
			forward = forward,
			normal = -forward,
			right = face_rotation:GetRight(),
			up = face_rotation:GetUp(),
		}
		faces[side] = face
		preview.view = {
			center = center,
			forward = forward,
			rotation = face_rotation,
			half_height = half_height,
			depth = depth,
		}
		face.bitangent = face.normal:GetCross(face.right)

		for pass = 1, 2 do
			preview:SetOutputNormals(pass == 2)
			local pixels = ffi.cast(uint8_ptr_t, preview:RenderTarget(visual):Download().pixels)
			local target = pass == 1 and albedo or normals

			for y = 0, height - 1 do
				ffi.copy(
					target + (y * atlas_width + (side - 1) * width) * 4,
					pixels + y * width * 4,
					width * 4
				)
			end
		end
	end

	preview:Remove()

	for side, face in ipairs(faces) do
		local t, b, n = face.right, face.bitangent, face.normal

		for y = 0, height - 1 do
			for x = 0, width - 1 do
				local o = (y * atlas_width + (side - 1) * width + x) * 4
				local wx, wy, wz = normals[o] / 127.5 - 1, normals[o + 1] / 127.5 - 1, normals[o + 2] / 127.5 - 1
				local tx = wx * t.x + wy * t.y + wz * t.z
				local ty = wx * b.x + wy * b.y + wz * b.z
				local tz = wx * n.x + wy * n.y + wz * n.z

				if tz < 0 then tx, ty = -tx, -ty end

				normals[o] = math.floor(math.clamp(tx * 0.5 + 0.5, 0, 1) * 255 + 0.5)
				normals[o + 1] = math.floor(math.clamp(ty * 0.5 + 0.5, 0, 1) * 255 + 0.5)
				normals[o + 2] = 255
				normals[o + 3] = albedo[o + 3]
			end
		end
	end

	local polygon = Polygon3D.New()
	local indices = {}

	for side, face in ipairs(faces) do
		local first = #polygon.Vertices

		for _, corner in ipairs{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}} do
			polygon:AddVertex{
				pos = center + face.right * (
						corner[1] * half_width
					) + face.up * (
						corner[2] * half_height
					),
				normal = face.normal,
				tangent = {x = face.right.x, y = face.right.y, z = face.right.z, w = 1},
				uv = Vec2((side - 1) * 0.5 + (corner[1] * 0.5 + 0.5) * 0.5, 0.5 - corner[2] * 0.5),
			}
		end

		for _, k in ipairs{1, 3, 2, 1, 4, 3} do
			indices[#indices + 1] = first + k
		end
	end

	polygon:Upload(indices)
	local last_level = 0

	for _, entry in ipairs(visual:GetLODRenderEntries()) do
		last_level = math.max(last_level, entry.polygon3d.LODLevel)
	end

	local switch = texel * planar_card.TEXELS_PER_PIXEL * import("goluwa/render3d/model/cluster_lod/cluster_lod.lua").REFERENCE_PIXELS_PER_RADIAN
	polygon:SetLODLevel(last_level + 1)
	polygon:SetLODDistance(switch / (size:GetLength() * 0.5))
	local files = {}
	local remaining = 2

	local function done()
		remaining = remaining - 1

		if remaining == 0 then
			callback(
				polygon,
				planar_card.CreateMaterial(
					planar_card.CreateTexture(files.albedo, true),
					planar_card.CreateTexture(files.normal, false)
				),
				files
			)
		end
	end

	cutout_texture.CompressAsync(
		albedo,
		atlas_width,
		height,
		{
			tile_width = width,
			dilate_passes = planar_card.DILATE_PASSES,
			cutoff = planar_card.ALPHA_CUTOFF,
		},
		function(dds)
			files.albedo = dds
			done()
		end
	)

	cutout_texture.CompressAsync(
		normals,
		atlas_width,
		height,
		{
			tile_width = width,
			dilate_passes = planar_card.DILATE_PASSES,
			format = "bc5",
			kind = "normal",
		},
		function(dds)
			files.normal = dds
			done()
		end
	)
end

function planar_card.CreateTexture(dds, srgb)
	return Texture.New{
		decoded = assert(codec.DecodeData("planar_card.dds", dds)),
		srgb = srgb,
		sampler = SAMPLER,
	}
end

function planar_card.LoadTexture(path, srgb)
	return Texture.New{path = path, srgb = srgb, sampler = SAMPLER}
end

function planar_card.CreateMaterial(albedo, normal)
	return Material.New{
		AlphaTest = true,
		AlphaCutoff = planar_card.ALPHA_CUTOFF,
		MetallicMultiplier = 0,
		RoughnessMultiplier = 0.9,
		AlbedoTexture = albedo,
		NormalTexture = normal,
	}
end

function planar_card.OnBaked(listener)
	planar_card.baked_listeners[#planar_card.baked_listeners + 1] = listener
end

local function update()
	local deadline = system.GetTime() + planar_card.BAKE_BUDGET

	for path, request in pairs(pending) do
		local visual = request.entity.visual
		request.frames = request.frames + 1

		if
			not visual.Loading and
			visual:GetRenderEntries()[1] and
			(
				are_textures_ready(visual) or
				request.frames > planar_card.BAKE_TIMEOUT_FRAMES
			)
		then
			pending[path] = nil
			local started = startup.Start()
			local ok, err = xpcall(
				planar_card.Bake,
				debug.traceback,
				visual,
				function(polygon, material, files)
					request.polygon, request.material = polygon, material
					local callbacks = request.callbacks
					request.callbacks = nil

					for _, listener in ipairs(planar_card.baked_listeners) do
						listener(request.model_path, request.config, polygon, material, files)
					end

					for _, callback in ipairs(callbacks) do
						callback(polygon, material)
					end
				end
			)
			startup.Add("planar card bake", started)
			request.entity:Remove()

			if not ok then
				request.callbacks = nil
				logf("planar card bake failed for %q: %s\n", path, err)
			end

			if system.GetTime() > deadline then break end
		end
	end

	if not next(pending) then event.RemoveListener("Update", "planar_card_bake") end
end

function planar_card.Request(model_path, config, callback)
	local key = config and model_path .. "|" .. table.serialize_sorted(config) or model_path
	local request = cache[key]

	if request then
		if request.callbacks then
			list.insert(request.callbacks, callback)
		elseif request.polygon then
			callback(request.polygon, request.material)
		end

		return
	end

	local entity = Entity.New{Name = "planar_card_bake"}
	entity:AddComponent("transform")
	entity:AddComponent("visual")
	entity.visual.NoBillboard = true
	entity.visual.NoPlanarCard = true
	entity.visual:SetVisible(false)
	entity.visual:SetCastShadows(false)
	entity.visual:SetModelConfig(config)
	entity.visual:SetModelPath(model_path)
	request = {callbacks = {callback}, entity = entity, frames = 0, model_path = model_path, config = config}
	cache[key] = request
	pending[key] = request
	event.AddListener("Update", "planar_card_bake", update)
end

return planar_card
