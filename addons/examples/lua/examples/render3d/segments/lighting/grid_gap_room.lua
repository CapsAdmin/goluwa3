local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
local W, H, D, T = 8, 4, 14, 0.3

local function box(poly, p, e)
	shapes.BuildPlane(poly, p + Vec3(e.x, 0, 0), Vec3(1, 0, 0), e.z, e.y)
	shapes.BuildPlane(poly, p - Vec3(e.x, 0, 0), Vec3(-1, 0, 0), e.z, e.y)
	shapes.BuildPlane(poly, p + Vec3(0, e.y, 0), Vec3(0, 1, 0), e.x, e.z)
	shapes.BuildPlane(poly, p - Vec3(0, e.y, 0), Vec3(0, -1, 0), e.x, e.z)
	shapes.BuildPlane(poly, p + Vec3(0, 0, e.z), Vec3(0, 0, 1), e.x, e.y)
	shapes.BuildPlane(poly, p - Vec3(0, 0, e.z), Vec3(0, 0, -1), e.x, e.y)
end

-- a free standing metal grating near the -z end: 1.5 cm bars on a 16 cm pitch, one mesh per column so the roughness runs from 0 at the left to 1 at the right
local function build_grid(seg)
	local width, height, pitch, bar = 4, 3, 0.16, 0.015
	local z = -D / 2 + 1.2
	local columns = math.floor(width / pitch + 0.5)

	for column = 0, columns do
		local x = -width / 2 + column * pitch
		seg:Shape(
			"Polygon",
			{
				Name = "grid_" .. column,
				Material = gallery.Material(Color(0.85, 0.85, 0.88, 1), column / columns, 1),
				RigidBody = gallery.static_body,
				Polygon = function(poly)
					box(poly, Vec3(x, 0.1 + height / 2, z), Vec3(bar / 2, height / 2, bar / 2))

					if column == columns then return end

					for y = 0.1, 0.1 + height + 1e-6, pitch do
						box(poly, Vec3(x + pitch / 2, y, z), Vec3(pitch / 2, bar / 2, bar / 2))
					end
				end,
			}
		)
	end
end

local function build_shell(seg)
	seg:Box("floor", Vec3(0, 0.05, 0), Vec3(W, 0.1, D), m.white)
	seg:Box("roof", Vec3(0, H, 0), Vec3(W, T, D), m.white)
	seg:Box("back", Vec3(0, H / 2, -D / 2), Vec3(W, H, T), m.white)
	seg:Box("front", Vec3(0, H / 2, D / 2), Vec3(W, H, T), m.white)
	seg:Box("left", Vec3(-W / 2, H / 2, 0), Vec3(T, H, D), m.white)
	seg:Box("right", Vec3(W / 2, H / 2, 0), Vec3(T, H, D), m.white)
end

return {
	title = "Grid gap room",
	lines = {
		"an emissive panel at +z, a dense metal grating at -z",
		"a wall between them leaves 40 cm gaps at the sides that the light leaks through",
	},
	size = Vec3(W, H, D),
	build_grid = build_grid,
	build_shell = build_shell,
	build = function(seg)
		build_shell(seg)
		seg:Box(
			"emitter",
			Vec3(0, 0.1 + 1.6, D / 2 - T / 2 - 0.03),
			Vec3(1.2, 0.6, 0.05),
			gallery.Emissive(Color(1, 0.95, 0.85, 1), 6)
		)
		local gap = 0.4
		seg:Box("divider", Vec3(0, H / 2, 0), Vec3(W - T - 2 * gap, H, T), m.white)
		build_grid(seg)
		seg:Station(
			"view",
			Vec3(0, 1.6, -0.8),
			{"the grating lit only through the gaps beside the wall"}
		)
	end,
}
