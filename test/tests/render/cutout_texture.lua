local ffi = require("ffi")
local T = import("test/environment.lua")
local dds = import("goluwa/codecs/dds.lua")
local cutout_texture = import("goluwa/render/cutout_texture.lua")
local cutout_pixels = import("goluwa/render/cutout_pixels.lua")

T.Test("cutout_texture reads the alpha of every mip of a bc3 dds", function()
	-- a0 255, a1 0, texels 0 to 7 use index 0 and texels 8 to 15 index 1
	local block = string.char(255, 0, 0, 0, 0, 0x49, 0x92, 0x24) .. string.rep("\0", 8)
	local levels = cutout_texture.DDSAlphaLevels(dds.Encode("BC3_UNORM", 4, 4, {block, block, block}))
	T(#levels)["=="](3)
	T(levels[1].width)["=="](4)
	T(levels[3].width)["=="](1)
	T(levels[1].alpha[0])["=="](255)
	T(levels[1].alpha[7])["=="](255)
	T(levels[1].alpha[8])["=="](0)
	T(levels[1].alpha[15])["=="](0)
	-- a 2x2 mip covers the first two rows of its block, which are all index 0
	T(levels[2].alpha[3])["=="](255)
end)

T.Test("cutout_texture reads punch through alpha from a bc1 dds", function()
	-- color0 <= color1 selects the mode where index 3 is transparent, the first row uses it
	local block = string.char(0, 0, 255, 255, 0xff, 0, 0, 0)
	local levels = cutout_texture.DDSAlphaLevels(dds.Encode("BC1_UNORM", 4, 4, {block}))
	T(levels[1].alpha[0])["=="](0)
	T(levels[1].alpha[3])["=="](0)
	T(levels[1].alpha[4])["=="](255)
end)

T.Test("cutout_texture does not read the alpha of other formats", function()
	T(cutout_texture.DDSAlphaLevels(dds.Encode("BC7_UNORM", 4, 4, {string.rep("\0", 16)})))["=="](nil)
end)

T.Test("cutout_pixels outlines each atlas tile with a small convex polygon around every covered texel", function()
	local width, height, tile_width = 128, 64, 64
	local pixels = ffi.new("uint8_t[?]", width * height * 4)
	local covered = {}

	for y = 0, height - 1 do
		for x = 0, width - 1 do
			local tile_x = x % tile_width
			local on = x < tile_width and
				(
					(
						tile_x - 32
					) ^ 2 + (
						y - 20
					) ^ 2 < 100 or
					(
						tile_x - 40
					) ^ 2 + (
						y - 30
					) ^ 2 < 36
				)
				or
				x >= tile_width and
				y > 5 and
				y < 60 and
				math.abs(tile_x - 32) < 3

			if on then
				pixels[(y * width + x) * 4 + 3] = 255
				covered[#covered + 1] = {x, y}
			end
		end
	end

	local tiles = cutout_pixels.Outline(pixels, width, height, tile_width, 8, 2)
	T(#tiles)["=="](2)

	for _, poly in ipairs(tiles) do
		T(#poly >= 3 and #poly <= 12)["=="](true)
		local area = 0

		for i = 1, #poly do
			local a, b, c = poly[i], poly[i % #poly + 1], poly[(i + 1) % #poly + 1]
			T(a[1] >= 0 and a[1] <= 1 and a[2] >= 0 and a[2] <= 1)["=="](true)
			T((b[1] - a[1]) * (c[2] - b[2]) - (b[2] - a[2]) * (c[1] - b[1]) >= -1e-9)["=="](true)
			area = area + a[1] * b[2] - b[1] * a[2]
		end

		T(area / 2 < 0.5)["=="](true)
	end

	for _, p in ipairs(covered) do
		local tile = math.floor(p[1] / tile_width)
		local poly = tiles[tile + 1]
		local s, t = (p[1] + 0.5 - tile * tile_width) / tile_width, (p[2] + 0.5) / height

		for i = 1, #poly do
			local a, b = poly[i], poly[i % #poly + 1]
			T((b[1] - a[1]) * (t - a[2]) - (b[2] - a[2]) * (s - a[1]) >= 0)["=="](true)
		end
	end
end)
