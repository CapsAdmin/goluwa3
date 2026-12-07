local T = import("test/environment.lua")
local fs = import("goluwa/filesystem/fs.lua")
local units = import("lua/unreal_loader/units.lua")
local project = import("lua/unreal_loader/project.lua")
local static_mesh = import("lua/unreal_loader/static_mesh.lua")
local unreal_material = import("lua/unreal_loader/material.lua")

T.Test("unreal x forward, y right, z up maps to engine -z forward, x right, y up in meters", function()
	local m = units.MakeTransform({100, 200, 300}, {units.RotatorAxes(0, 90, 0)}, {1, 1, 1})
	local t = units.ToEngineTransform(m)
	T(t.position.x)["~"](2)
	T(t.position.z)["~"](-1)
	local forward = t.rotation:GetForward()
	-- yaw 90 turns unreal +x onto unreal +y, which is engine +x
	T(forward.x)["~"](1)
	T(t.scale.x)["~"](1)
end)

T.Test("unreal mirrored components keep a proper rotation and a negative scale", function()
	local m = units.MakeTransform({0, 0, 0}, {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}, {1, -1, 1})
	local t = units.ToEngineTransform(m)
	T(t.scale.x)["~"](-1)
	T(t.scale.y)["~"](1)
end)

local function find_map(name)
	for _, map in ipairs(project.GetMaps()) do
		if map.name == name then return map end
	end
end

for _, case in ipairs{
	{
		map = "SunTemple",
		mesh = "/Game/Assets/Meshes/SM_Arch",
		material = "/Game/Assets/Materials/M_Arch_Inst",
	},
	{
		map = "Demo",
		mesh = "/Game/Unhyeongung/Meshes/SM_Unhyun_Daemoonchae_Door_A001",
		material = "/Game/Unhyeongung/Materials/M_Unhyun_Daemoonchae_Door_A",
	},
} do
	T.Test("unreal " .. case.map .. " mesh and material sources decode", function()
		local map = find_map(case.map)

		if not map then return end

		local proj = project.Get(map.root)
		local pkg = assert(proj:LoadPackage(case.mesh))
		local raw = assert(static_mesh.ReadRaw(pkg, pkg:FindMainExport()))
		T(raw.face_count)[">"](0)
		local submeshes = static_mesh.BuildSubmeshes(raw)
		T(#submeshes)[">="](1)
		local material_pkg = assert(proj:LoadPackage(case.material))
		local desc = assert(unreal_material.Describe(proj, material_pkg, material_pkg:FindMainExport()))
		T(desc.outputs.albedo ~= nil)["=="](true)
		T(desc.outputs.normal ~= nil)["=="](true)
	end)
end
