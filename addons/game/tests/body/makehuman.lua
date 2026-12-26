local T = import("test/environment.lua")

T.Test3D("the makehuman body stands on the ground on our bones, whatever its build", function()
	local body = import("lua/body/body.lua")
	local makehuman = import("lua/body/makehuman.lua")
	local shape = import("lua/body/shape.lua")
	local vfs = import("goluwa/vfs.lua")
	local prepared = false

	body.PrepareAssets("makehuman", function()
		prepared = true
	end)

	T.WaitUntilReal(function()
		return prepared
	end, 60, "downloading the makehuman body")

	local source = makehuman.Read(assert(vfs.Read(makehuman.Path)))

	for _, build in ipairs{{0.65, 0.5}, {0, 0}, {1, 1}} do
		local made = makehuman.GetShape(source, {muscle = build[1], weight = build[2]})
		local layout = makehuman.GetLayout(
			source,
			made,
			{
				is_suit = function(x, y)
					return 1.4 - y
				end,
			}
		)
		local meshes = makehuman.Build(layout, made)
		local low, high, elbow = math.huge, -math.huge, math.huge
		local J = shape.Joints.elbow

		for _, mesh in pairs(meshes) do
			for i = 0, mesh.packed.vertex_count - 1 do
				local p = mesh.packed.vertices[i].position
				local x, y, z = p[0] / shape.Scale, p[1] / shape.Scale, p[2] / shape.Scale
				low, high = math.min(low, y), math.max(high, y)
				elbow = math.min(elbow, math.sqrt((x - J[1]) ^ 2 + (y - J[2]) ^ 2 + (z - J[3]) ^ 2))
				local total = 0

				for slot = 0, 3 do
					total = total + mesh.Skin.BoneWeights[i * 4 + slot]
				end

				if math.abs(total - 1) > 1e-4 then error("the weights add up to " .. total) end
			end
		end

		T(math.abs(low))["<"](0.02)
		T(math.abs(high - 1.83))["<"](0.04)
		T(elbow > 0.012 and elbow < 0.05)["=="](true)
	end
end)

T.Test3D("an outfit has the same triangles on any makehuman body and is as wide as it", function()
	local makehuman = import("lua/body/makehuman.lua")
	local dressing = import("lua/body/dressing.lua")
	local files = import("lua/body/garment_files.lua")
	local triangles, widths = {}, {}

	for i, weight in ipairs{0, 1} do
		local parts = dressing.Build(
			{muscle = 0.5, weight = weight},
			dressing.Resolve(files.Outfits:Read("t_shirt")),
			{finest = true}
		)
		triangles[i], widths[i] = 0, 0

		for _, part in ipairs(parts) do
			triangles[i] = triangles[i] + part.mesh.packed.index_count / 3

			if part.material == "cotton_white" then
				for vertex = 0, part.mesh.packed.vertex_count - 1 do
					local p = part.mesh.packed.vertices[vertex].position

					-- around the belly
					if p[1] > 0.82 and p[1] < 0.86 then widths[i] = math.max(widths[i], p[2]) end
				end
			end
		end
	end

	T(triangles[1])["=="](triangles[2])
	T(widths[1])[">"](0.08)
	T(widths[2])[">"](widths[1] + 0.01)
end)
