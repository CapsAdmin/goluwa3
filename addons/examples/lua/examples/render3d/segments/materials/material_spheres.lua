local Vec3 = import("goluwa/structs/vec3.lua")
local assets = import("goluwa/assets.lua")
local example_materials = import("lua/autorun/render_3d/example_materials.lua")
local COLUMNS = 7
local SPACING = 2.5
return {
	title = "Example materials",
	lines = {"every material in materials/examples on a sphere"},
	size = Vec3(COLUMNS * SPACING, 2, math.ceil(#example_materials / COLUMNS) * SPACING),
	build = function(seg)
		local rows = math.ceil(#example_materials / COLUMNS)

		for i, entry in ipairs(example_materials) do
			local column, row = (i - 1) % COLUMNS, math.floor((i - 1) / COLUMNS)
			seg:Sphere(
				entry.path:match("([^/]+)%.lua$"),
				Vec3((column - (COLUMNS - 1) / 2) * SPACING, 1, (row - (rows - 1) / 2) * SPACING),
				0.9,
				assets.Load(entry.path)
			)
		end
	end,
}
