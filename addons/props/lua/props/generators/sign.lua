local math2d = import("goluwa/render2d/math2d.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local signs = import("lua/props/signs.lua")

local function slab_contours(contours, frame)
	local uv = {}

	for i, contour in ipairs(contours) do
		local c = {}

		for j = 1, #contour, 2 do
			c[j] = (contour[j] - frame.x) / frame.w
			c[j + 1] = (frame.y - contour[j + 1]) / frame.h
		end

		uv[i] = c
	end

	local out = {}

	for _, shell in ipairs(math2d.GroupContoursEvenOdd(uv)) do
		local rings = {}

		for r, flat in ipairs{shell.points, unpack(shell.holes)} do
			local ring = {}

			for j = 1, #flat, 2 do
				ring[#ring + 1] = {flat[j], flat[j + 1]}
			end

			rings[r] = ring
		end

		out[#out + 1] = rings
	end

	return out
end

local function always()
	return true
end

props.AddGenerator(
	"sign",
	{
		category = "signs",
		defaults = {
			age = 0,
			shape = "rect",
			size = {0.6, 0.2},
			radius = 0,
			thickness = 0.003,
			color = {1, 1, 1},
			roughness = 0.45,
			metallic = 0,
			material = {},
			glow = 0,
			border = false,
			bevel = 0.0015,
			density = 1024,
			fade = 0,
			layers = {},
			back_material = "aluminium_white",
			post = 0,
			post_radius = 0.03,
			post_material = "metal_steel",
			post_stripes = false,
		},
		build = function(config)
			local w, h = config.size[1], config.size[2]
			local plated = config.shape ~= "none"
			local center_y = config.post > 0 and config.post or 0
			local base_z = config.post > 0 and config.post_radius + 0.01 or 0
			local front_z = plated and base_z + config.thickness or base_z
			local shapes, outlines, frame = signs.FaceLayout(config)
			local face = MeshBuilder.New()
			local back = MeshBuilder.New()
			local sides = {}
			local relief = 0
			local collision = Collision.New()

			local function map_at(z)
				return function(u, v, w_)
					return frame.x + u * frame.w, center_y + frame.y - v * frame.h, z + w_
				end
			end

			if plated then
				for _, rings in ipairs(slab_contours({signs.PlateContour(config, 0)}, frame)) do
					face:Slab(rings, config.thickness, map_at(base_z), 1, {joined = always, start_cap = false})
					back:Slab(rings, config.thickness, map_at(base_z), 1, {end_cap = false})
				end

				collision:Box(0, center_y, base_z + config.thickness / 2, w, h, config.thickness)
			end

			for i, layer in ipairs(config.layers) do
				if layer.mode == "extrude" then
					local side_color = layer.side or layer.color
					local side_roughness = layer.side_roughness or signs.LayerRoughness(config, layer)
					local side_metallic = layer.side_metallic or layer.metallic or 0
					local key = table.serialize_sorted{side_color, side_roughness, side_metallic}
					sides[key] = sides[key] or
						{
							mesh = MeshBuilder.New(),
							material = props.MakeMaterial("sign_flat", {side_color, side_roughness, side_metallic}),
						}
					local solid = layer.outline and signs.GrownContours(shapes[i], layer.outline.width) or shapes[i]

					for _, rings in ipairs(slab_contours(solid, frame)) do
						face:Slab(rings, layer.depth, map_at(front_z), 1, {joined = always, start_cap = false})
						sides[key].mesh:Slab(rings, layer.depth, map_at(front_z), 1, {start_cap = false, end_cap = false})
					end

					relief = math.max(relief, layer.depth)
				end
			end

			if not plated and relief > 0 then
				collision:Box(
					frame.x + frame.w / 2,
					center_y + frame.y - frame.h / 2,
					front_z + relief / 2,
					frame.w,
					frame.h,
					relief
				)
			end

			local parts = {}

			if not face:IsEmpty() then
				parts[#parts + 1] = {
					mesh = face:Build{name = "props_sign", static = true},
					material = props.MakeMaterial("sign_face", signs.FaceData(config, shapes, outlines, frame)),
				}
			end

			if not back:IsEmpty() then
				parts[#parts + 1] = {
					mesh = back:Build{name = "props_sign_back", static = true},
					material = props.GetMaterial(config.back_material, config.age),
				}
			end

			for _, side in pairs(sides) do
				parts[#parts + 1] = {
					mesh = side.mesh:Build{name = "props_sign_sides", static = true},
					material = side.material,
				}
			end

			if config.post > 0 then
				local post = MeshBuilder.New()
				local top = center_y + h / 2 + 0.05
				local r = config.post_radius
				local stripes = config.post_stripes
				local band = stripes and stripes[2] or top
				local second = stripes and MeshBuilder.New()
				local k = 0

				for y = 0, top - 1e-3, band do
					local builder = (stripes and k % 2 == 1) and second or post
					builder:Tube(
						{{0, y, 0, r, 0, 0, 1}, {0, math.min(y + band, top), 0, r, 0, 0, 1}},
						{sides = 14, u_repeat = 1, v_length = 0.5, cap = y + band >= top}
					)
					k = k + 1
				end

				if second then
					parts[#parts + 1] = {
						mesh = second:Build{name = "props_sign_post_stripes", static = true},
						material = props.GetMaterial(stripes[1], config.age),
					}
				end

				for _, y in ipairs{center_y - h / 3, center_y + h / 3} do
					post:Box(0, y, base_z / 2, r * 1.2, 0.03, base_z, 0.002, 0.5)
				end

				parts[#parts + 1] = {
					mesh = post:Build{name = "props_sign_post", static = true},
					material = props.GetMaterial(config.post_material, config.age),
				}
				collision:Tube({0, 0, 0}, {0, top, 0}, r)
			end

			parts.physics = collision:Build{MotionType = "static", Friction = 0.6, SurfaceType = "metal"}
			return parts
		end,
	}
)
