local T = import("test/environment.lua")
local ffi = require("ffi")
local event = import("goluwa/event.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local Rect = import("goluwa/structs/rect.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Entity = import("goluwa/entities/entity.lua")
local fs = import("goluwa/filesystem/fs.lua")

T.Test3D("Polygon3D", function(draw)
	T.Test3D("Graphics Polygon3D creation", function()
		local poly = Polygon3D.New()
		T(poly)["~="](nil)
		T(poly.Vertices)["~="](nil)
		T(#poly.Vertices)["=="](0)
	end)

	T.Test3D("Graphics Polygon3D AddVertex", function()
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(0, 0, 0), uv = Vec2(0, 0)}
		poly:AddVertex{pos = Vec3(1, 0, 0), uv = Vec2(1, 0)}
		poly:AddVertex{pos = Vec3(0, 1, 0), uv = Vec2(0, 1)}
		T(#poly.Vertices)["=="](3)
	end)

	T.Test3D("Graphics Polygon3D simple triangle", function()
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(-1, -1, 0), uv = Vec2(0, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(1, -1, 0), uv = Vec2(1, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(0, 1, 0), uv = Vec2(0.5, 1), normal = Vec3(0, 0, 1)}
		poly:Upload()
		T(poly.mesh)["~="](nil)
		T(poly.mesh.vertex_buffer)["~="](nil)
	end)

	T.Test3D("Graphics Polygon3D CreateCube", function()
		local poly = Polygon3D.New()
		shapes.BuildCube(poly, 1.0, 1.0)
		T(#poly.Vertices)["=="](36)
	end)

	T.Test3D("Graphics Polygon3D CreateCube with different size", function()
		local poly = Polygon3D.New()
		shapes.BuildCube(poly, 2.0, 1.0)
		T(#poly.Vertices)["=="](36)
		T(math.abs(poly.Vertices[1].pos.x))["~"](2.0)
	end)

	T.Test3D("Graphics Polygon3D Upload with indices", function()
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(0, 0, 0)}
		poly:AddVertex{pos = Vec3(1, 0, 0)}
		poly:AddVertex{pos = Vec3(0, 1, 0)}
		poly:Upload({0, 1, 2})
		T(poly.indices)["~="](nil)
		T(#poly.indices)["=="](3)
	end)

	T.Test3D("Graphics Polygon3D BuildNormals", function()
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(0, 0, 0), uv = Vec2(0, 0)}
		poly:AddVertex{pos = Vec3(1, 0, 0), uv = Vec2(1, 0)}
		poly:AddVertex{pos = Vec3(0, 1, 0), uv = Vec2(0, 1)}
		poly:BuildNormals()

		for i = 1, 3 do
			local n = poly.Vertices[i].normal
			T(n)["~="](nil)
			T(n.x)["~"](0)
			T(n.y)["~"](0)
			T(n.z)["~"](1)
		end
	end)

	T.Test3D("Graphics Polygon3D BuildTangents", function()
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(0, 0, 0), uv = Vec2(0, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(1, 0, 0), uv = Vec2(1, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(0, 1, 0), uv = Vec2(0, 1), normal = Vec3(0, 0, 1)}
		poly:BuildTangents()

		for i = 1, 3 do
			local t = poly.Vertices[i].tangent
			T(t)["~="](nil)
			T(t.x)["~"](1)
			T(t.y)["~"](0)
			T(t.z)["~"](0)
		end
	end)

	T.Test3D("Graphics Polygon3D BuildNormals and Tangents YZ plane", function()
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(0, 0, 0), uv = Vec2(0, 0)}
		poly:AddVertex{pos = Vec3(0, 1, 0), uv = Vec2(1, 0)}
		poly:AddVertex{pos = Vec3(0, 0, 1), uv = Vec2(0, 1)}
		poly:BuildNormals()
		poly:BuildTangents()

		for i = 1, 3 do
			local n = poly.Vertices[i].normal
			T(n)["~="](nil)
			T(n.x)["~"](1)
			T(n.y)["~"](0)
			T(n.z)["~"](0)
			local t = poly.Vertices[i].tangent
			T(t)["~="](nil)
			T(t.x)["~"](0)
			T(t.y)["~"](1)
			T(t.z)["~"](0)
		end
	end)

	T.Test3D("Graphics Polygon3D BuildTangents zero UV area", function()
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(0, 0, 0), uv = Vec2(0, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(1, 0, 0), uv = Vec2(0, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(0, 1, 0), uv = Vec2(0, 0), normal = Vec3(0, 0, 1)}
		poly:BuildTangents()

		for i = 1, 3 do
			local tangent = poly.Vertices[i].tangent
			T(tangent)["~="](nil)
			T(tangent.x * tangent.x + tangent.y * tangent.y + tangent.z * tangent.z)["~"](1)
			T(tangent.z)["~"](0)
		end
	end)

	T.Test3D("Graphics Polygon3D LoadHeightmap", function()
		local poly = Polygon3D.New()
		local mock_tex = {
			GetSize = function()
				return Vec2(2, 2)
			end,
			GetRawPixelColor = function(self, x, y)
				if math.floor(x) == 0 and math.floor(y) == 0 then
					return 255, 255, 255, 255
				end

				return 0, 0, 0, 255
			end,
		}
		local size = Vec2(10, 10)
		local res = Vec2(2, 2)
		local height = 10
		shapes.BuildHeightmap(poly, mock_tex, size, res, Vec2(1, 1), height)
		T(#poly.Vertices)["=="](48)
		local found_height = false

		for _, v in ipairs(poly.Vertices) do
			if math.abs(v.pos.y - 5) < 0.001 then found_height = true end
		end

		T(found_height)["=="](true)
	end)

	T.Test3D("Graphics Polygon3D LoadHeightmap with pow", function()
		local poly = Polygon3D.New()
		local mock_tex = {
			GetSize = function()
				return Vec2(2, 2)
			end,
			GetRawPixelColor = function(self, x, y)
				return 128, 128, 128, 255
			end,
		}
		local size = Vec2(10, 10)
		local res = Vec2(1, 1)
		local height = 10
		local pow = 2
		shapes.BuildHeightmap(poly, mock_tex, size, res, Vec2(1, 1), height, pow)
		local found_expected_y = false
		local expected_val = (((128 + 128 + 128 + 255) / 4) / 255) ^ pow * height - (height / 2)

		for _, v in ipairs(poly.Vertices) do
			if math.abs(v.pos.y - expected_val) < 0.01 then found_expected_y = true end
		end

		T(found_expected_y)["=="](true)
	end)

	T.Test3D("Graphics Polygon3D Upload creates mesh", function()
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(0, 0, 0), uv = Vec2(0, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(1, 0, 0), uv = Vec2(1, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(0, 1, 0), uv = Vec2(0, 1), normal = Vec3(0, 0, 1)}
		poly:Upload()
		T(poly.mesh)["~="](nil)
		T(poly.mesh.vertex_buffer)["~="](nil)
	end)

	T.Test3D("Graphics Polygon3D Upload with no vertices", function()
		local poly = Polygon3D.New()
		poly:Upload()
		T(poly.mesh:IsValid())["=="](false)
	end)

	local function setup_view()
		local cam = render3d.GetCamera()
		cam:SetPosition(Vec3(0, 0, -10))
		cam:SetFOV(math.rad(45))
		return Entity.New{
			Name = "sun",
			transform = {
				Rotation = Quat(0, 0, 0, -1):Normalize(),
			},
			light_sun = {
				Color = Color(1, 1, 1),
				Intensity = 1,
			},
		}
	end

	T.Test3D("Graphics Polygon3D render simple triangle", function(draw)
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(-0.5, -0.5, 0), uv = Vec2(0, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(0.5, -0.5, 0), uv = Vec2(1, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(0, 0.5, 0), uv = Vec2(0.5, 1), normal = Vec3(0, 0, 1)}
		poly:BuildNormals()
		poly:Upload()
		local sun = setup_view()
		local draw_listener = event.AddListener("Draw3DGeometry", "test_draw", function()
			local mat = Material.New():SetColorMultiplier(Color(1.0, 0.0, 0.0, 1.0))
			render3d.SetMaterial(mat)
			render3d.UploadGBufferConstants()
			poly:Draw()
		end)
		draw()
		event.RemoveListener("Draw3DGeometry", "test_draw")
		T(true)["=="](true)
		sun:Remove()
	end)

	T.Test3D("Graphics Polygon3D render cube", function(draw)
		local poly = Polygon3D.New()
		shapes.BuildCube(poly, 0.5, 1.0)
		poly:BuildNormals()
		poly:Upload()
		local sun = setup_view()
		render3d.GetCamera():SetPosition(Vec3(2, 2 + 1, 2))
		render3d.GetCamera():SetRotation(Quat():SetAngles(Deg3(-45, 45, 0)))
		local draw_listener = event.AddListener("Draw3DGeometry", "test_draw", function()
			local mat = Material.New():SetColorMultiplier(Color(0.0, 1.0, 0.0, 1.0))
			render3d.SetMaterial(mat)
			render3d.UploadGBufferConstants()
			poly:Draw()
		end)
		draw()
		event.RemoveListener("Draw3DGeometry", "test_draw")
		sun:Remove()
	end)

	T.Test3D("Graphics Polygon3D render with world matrix", function(draw)
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(-0.3, -0.3, 0), uv = Vec2(0, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(0.3, -0.3, 0), uv = Vec2(1, 0), normal = Vec3(0, 0, 1)}
		poly:AddVertex{pos = Vec3(0, 0.3, 0), uv = Vec2(0.5, 1), normal = Vec3(0, 0, 1)}
		poly:BuildNormals()
		poly:Upload()
		local sun = setup_view()
		render3d.GetCamera():SetPosition(Vec3(2, 2 + 1, 2))
		render3d.GetCamera():SetRotation(Quat():SetAngles(Deg3(-45, 45, 0)))
		local draw_listener = event.AddListener("Draw3DGeometry", "test_draw", function()
			local world = Matrix44()
			world:SetTranslation(1, 0, 0)
			render3d.SetWorldMatrix(world)
			local mat = Material.New():SetColorMultiplier(Color(0.0, 0.0, 1.0, 1.0))
			render3d.SetMaterial(mat)
			render3d.UploadGBufferConstants()
			poly:Draw()
			render3d.SetWorldMatrix(Matrix44())
		end)
		draw()
		event.RemoveListener("Draw3DGeometry", "test_draw")
		sun:Remove()
	end)

	T.Test3D("Graphics Polygon3D render multiple objects", function(draw)
		local poly1 = Polygon3D.New()
		poly1:AddVertex{pos = Vec3(-0.8, -0.5, 0), uv = Vec2(0, 0), normal = Vec3(0, 0, 1)}
		poly1:AddVertex{pos = Vec3(-0.4, -0.5, 0), uv = Vec2(1, 0), normal = Vec3(0, 0, 1)}
		poly1:AddVertex{pos = Vec3(-0.6, -0.1, 0), uv = Vec2(0.5, 1), normal = Vec3(0, 0, 1)}
		poly1:BuildNormals()
		poly1:Upload()
		local poly2 = Polygon3D.New()
		poly2:AddVertex{pos = Vec3(0.4, 0.1, 0), uv = Vec2(0, 0), normal = Vec3(0, 0, 1)}
		poly2:AddVertex{pos = Vec3(0.8, 0.1, 0), uv = Vec2(1, 0), normal = Vec3(0, 0, 1)}
		poly2:AddVertex{pos = Vec3(0.6, 0.5, 0), uv = Vec2(0.5, 1), normal = Vec3(0, 0, 1)}
		poly2:BuildNormals()
		poly2:Upload()
		local sun = setup_view()
		render3d.GetCamera():SetPosition(Vec3(2, 2 + 1, 2))
		render3d.GetCamera():SetRotation(Quat():SetAngles(Deg3(-45, 45, 0)))
		local draw_listener = event.AddListener("Draw3DGeometry", "test_draw", function()
			local mat1 = Material.New():SetColorMultiplier(Color(1.0, 0.0, 0.0, 1.0))
			render3d.SetMaterial(mat1)
			render3d.UploadGBufferConstants()
			poly1:Draw()
			local mat2 = Material.New():SetColorMultiplier(Color(0.0, 0.0, 1.0, 1.0))
			render3d.SetMaterial(mat2)
			render3d.UploadGBufferConstants()
			poly2:Draw()
		end)
		draw()
		event.RemoveListener("Draw3DGeometry", "test_draw")
		sun:Remove()
	end)

	T.Test3D("Graphics Polygon3D Clear", function()
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(0, 0, 0)}
		poly:AddVertex{pos = Vec3(1, 0, 0)}
		poly:AddVertex{pos = Vec3(0, 1, 0)}
		T(#poly.Vertices)["=="](3)
		poly:Clear()
		T(#poly.Vertices)["=="](0)
		T(poly.i)["=="](1)
	end)

	T.Test3D("Graphics Polygon3D BuildBoundingBox", function()
		local poly = Polygon3D.New()
		poly:AddVertex{pos = Vec3(-1, -1, -1)}
		poly:AddVertex{pos = Vec3(1, 1, 1)}
		poly:AddVertex{pos = Vec3(0, 0, 0)}
		poly:BuildBoundingBox()
		T(poly.AABB)["~="](nil)
	end)

	T.Test3D("Graphics Polygon3D ClipToWorldAABB removes or keeps the triangles in a box", function()
		local AABB = import("goluwa/structs/aabb.lua")
		local identity = Matrix44():Identity()
		local box = AABB(-1, -1, -1, 1, 1, 1)

		local function build()
			local vertices = Polygon3D.VertexType(6)
			local indices = ffi.new("uint16_t[6]", 0, 1, 2, 3, 4, 5)

			for triangle, offset in ipairs{0, 10} do
				local first = (triangle - 1) * 3

				for corner, point in ipairs{{0, 0}, {0.5, 0}, {0, 0.5}} do
					local position = vertices[first + corner - 1].position
					position[0], position[1], position[2] = offset + point[1], 0, point[2]
				end
			end

			local poly = Polygon3D.New()
			poly:UploadVertexArray(vertices, 6, indices, 6, true)
			return poly
		end

		local outside = build():ClipToWorldAABB(identity, box, false)
		T(outside:GetVertexCount())["=="](3)
		T(outside:GetVertexPosition(1))["=="](10)
		local inside = build():ClipToWorldAABB(identity, box, true)
		T(inside:GetVertexCount())["=="](3)
		T(inside:GetVertexPosition(1))["=="](0)
		T(build():ClipToWorldAABB(identity, AABB(50, 50, 50, 60, 60, 60), true))["=="](nil)
	end)
end)
