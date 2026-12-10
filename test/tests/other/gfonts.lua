local T = import("test/environment.lua")
local fonts = import("goluwa/render2d/fonts.lua")
local fs = import("goluwa/filesystem/fs.lua")
local callback = import("goluwa/callback.lua")

T.Test("gfonts download Orbitron", function()
	local promise = fonts.DownloadGoogleFont{name = "Orbitron", weight = "Regular"}
	local path, changed = promise:Get()
	T(type(path))["=="]("string")
	T(path:find(".ttf", 1, true))["~="](nil)
end)

T.Test("gfonts download Monoton", function()
	local promise = fonts.DownloadGoogleFont{name = "Monoton", weight = "Regular"}
	local path, changed = promise:Get()
	T(type(path))["=="]("string")
	T(path:find(".ttf", 1, true))["~="](nil)
end)

T.Test("gfonts download invalid font", function()
	local promise = fonts.DownloadGoogleFont{name = "ThisFontDoesNotExistProbably12345", weight = "Regular"}
	local ok, err = pcall(function()
		promise:Get()
	end)
	T(ok)["=="](false)
	T(err:find("Failed to fetch CSS", 1, true))["~="](nil)
end)

T.Test("gfonts hotswap", function()
	local fallback_ttf = fonts.GetDefaultSystemFontPath()
	local downloaded_ttf = "storage/cache/test_gfonts_hotswap.ttf"
	assert(fs.create_directory_recursive("storage/cache"))
	assert(fs.write_file(downloaded_ttf, assert(fs.read_file(fallback_ttf))))
	local download = callback.Create()
	local requested
	local real_download = fonts.DownloadGoogleFont
	fonts.DownloadGoogleFont = function(options)
		requested = options
		return download
	end
	local ok, font = pcall(fonts.New, {Name = "Orbitron", Weight = "Regular", Size = 20})
	fonts.DownloadGoogleFont = real_download
	assert(ok, font)
	T(requested.name)["=="]("Orbitron")
	T(requested.weight)["=="]("Regular")
	T(font:GetFontPath())["=="](fallback_ttf)
	download:Resolve(downloaded_ttf, true)
	T(font:GetFontPath())["=="](downloaded_ttf)
	T(font:GetGlyphAdvance("A"))[">"](0)
end)
