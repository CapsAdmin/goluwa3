local fs = import("goluwa/filesystem/fs.lua")
local android = import("goluwa/bindings/android.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local SDFFont = import("goluwa/render2d/fonts/sdf.lua")
local RasterFont = import("goluwa/render2d/fonts/raster.lua")
local BitmapFont = import("goluwa/render2d/fonts/bitmap.lua")
local glyphs = import("goluwa/render2d/glyphs.lua")
local fonts = {}
local current_font = nil
local default_font = nil

function fonts.New(props)
	props = props or {}
	props.Size = props.Size or 16
	local mode = props.Mode or "msdf"

	if props.Name then
		local font_path = fonts.GetDefaultSystemFontPath()
		local font

		if mode == "raster" then
			font = RasterFont.New(font_path)
		else
			font = SDFFont.New(font_path, mode == "msdf")
		end

		font:SetSize(props.Size)

		if props.Aliased then font:SetAliased(true) end

		fonts.DownloadGoogleFont{name = props.Name, weight = props.Weight}:Then(function(path)
			font:SetFontPath(path)
		end):Catch(function(err)
			wlog("Failed to load Google Font " .. props.Name .. ": " .. err)
		end)

		return font
	end

	props.Path = props.Path or fonts.GetDefaultSystemFontPath()

	if props.Path and glyphs.IsBitmapFontPath(props.Path) then
		return BitmapFont.New(props.Path)
	end

	if props.Path then
		local ext = tostring(props.Path):match("%.([^%.]+)$")

		if ext == "ttf" or ext == "otf" then
			local font

			if mode == "raster" then
				font = RasterFont.New(props.Path)
			else
				font = SDFFont.New(props.Path, mode == "msdf")
			end

			font:SetSize(props.Size)

			if props.Aliased then font:SetAliased(true) end

			return font
		end
	end

	return fonts.GetDefaultFont()
end

function fonts.GetDefaultFont()
	if not default_font then
		default_font = fonts.New{Path = fonts.GetDefaultSystemFontPath(), Size = 14}
	end

	return default_font
end

function fonts.SetFont(font)
	current_font = font or fonts.GetDefaultFont()
end

function fonts.GetFont()
	return current_font or fonts.GetDefaultFont()
end

function fonts.FindFontPath(name)
	for _, path in ipairs(fonts.GetSystemFonts()) do
		if path:lower():find(name:lower()) then return path end
	end
end

function fonts.GetSystemFonts()
	local paths = {}

	if jit.os == "Windows" then
		table.insert(paths, os.getenv("WINDIR") .. "/Fonts")
		local local_app_data = os.getenv("LOCALAPPDATA")

		if local_app_data then
			table.insert(paths, local_app_data .. "/Microsoft/Windows/Fonts")
		end
	elseif android.active then
		table.insert(paths, "/system/fonts")
	elseif jit.os == "OSX" then
		table.insert(paths, "/System/Library/Fonts")
		table.insert(paths, "/Library/Fonts")
		table.insert(paths, os.getenv("HOME") .. "/Library/Fonts")
	elseif jit.os == "Linux" then
		table.insert(paths, "/usr/share/fonts")
		table.insert(paths, "/usr/local/share/fonts")
		table.insert(paths, os.getenv("HOME") .. "/.fonts")
		table.insert(paths, os.getenv("HOME") .. "/.local/share/fonts")
		table.insert(paths, "/run/current-system/sw/share/X11/fonts")
		table.insert(paths, "/run/current-system/sw/share/fonts")
		table.insert(paths, os.getenv("HOME") .. "/.nix-profile/share/fonts")
	end

	local found_fonts = {}
	local scanned = {}

	local function scan(dir)
		if not fs.is_directory(dir) then return end

		if scanned[dir] then return end

		scanned[dir] = true
		local files = fs.get_files(dir)

		if not files then return end

		for _, file in ipairs(files) do
			if file ~= "." and file ~= ".." then
				local full_path = dir .. "/" .. file

				if fs.is_directory(full_path) then
					scan(full_path)
				else
					local ext = file:match("%.([^%.]+)$")

					if ext then
						ext = ext:lower()

						if ext == "ttf" or ext == "otf" then
							table.insert(found_fonts, full_path)
						end
					end
				end
			end
		end
	end

	for _, path in ipairs(paths) do
		scan(path)
	end

	return found_fonts
end

local function find_default_system_font()
	local function path_exists(path)
		if not path or path == "" then return false end

		if fs.exists(path) then return true end

		local file = io.open(path, "rb")

		if file then
			file:close()
			return true
		end

		return false
	end

	local function normalize_fontconfig_path(path)
		if not path then return path end

		return path:gsub("%b[]", "")
	end

	if jit.os == "Windows" then
		return os.getenv("WINDIR") .. "/Fonts/arial.ttf"
	elseif android.active then
		return "/system/fonts/Roboto-Regular.ttf"
	elseif jit.os == "OSX" then
		return "/Library/Fonts/Arial Unicode.ttf"
	elseif jit.os == "Linux" then
		local handle = io.popen("fc-match -f '%{file}'")

		if handle then
			local path = handle:read("*a")
			handle:close()

			if path then path = path:match("^%s*(.-)%s*$") end

			if not path_exists(path) then path = normalize_fontconfig_path(path) end

			if path_exists(path) then return path end
		end

		local home = os.getenv("HOME")
		local font_name = nil

		if not font_name then
			local path = home .. "/.config/gtk-3.0/settings.ini"

			if not fs.exists(path) then path = home .. "/.config/gtk-4.0/settings.ini" end

			if fs.exists(path) then
				local content = fs.read_file(path)
				font_name = content:match("gtk%-font%-name=([^%s\n]+)")
			end
		end

		if not font_name then
			local path = home .. "/.gtkrc-2.0"

			if fs.exists(path) then
				local content = fs.read_file(path)
				font_name = content:match("gtk%-font%-name=\"([^\"]+)\"")
			end
		end

		if not font_name then
			local path = home .. "/.config/kdeglobals"

			if fs.exists(path) then
				local content = fs.read_file(path)
				local font_line = content:match("font=([^,\n]+)")

				if font_line then font_name = font_line end
			end
		end

		if font_name then
			font_name = font_name:gsub("%s+%d+$", "")
			local clean_name = font_name:lower():gsub("[%s%-_]", "")
			local list = fonts.GetSystemFonts()

			for _, path in ipairs(list) do
				local file_name = path:match("([^/]+)$"):lower():gsub("[%s%-_]", "")

				if
					file_name:find(clean_name) and
					(
						file_name:find("regular") or
						not file_name:find("bold")
					)
				then
					return path
				end
			end
		end

		local candidates = {
			"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
			"/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
			"/usr/share/fonts/truetype/ubuntu/Ubuntu-R.ttf",
			"/usr/share/fonts/noto/NotoSans-Regular.ttf",
			"/usr/share/fonts/TTF/DejaVuSans.ttf",
		}

		for _, path in ipairs(candidates) do
			if path_exists(path) then return path end
		end

		local list = fonts.GetSystemFonts()

		for _, path in ipairs(list) do
			if path:lower():find("arial") or path:lower():find("sans") then
				return path
			end
		end
	end
end

local default_system_font

-- asking fontconfig starts a program, which takes longer than a frame
function fonts.GetDefaultSystemFontPath()
	default_system_font = default_system_font or find_default_system_font()
	return default_system_font
end

do
	local http = import("goluwa/sockets/http.lua")
	local resource = import("goluwa/resource.lua")
	local callback = import("goluwa/callback.lua")
	local weight_map = {
		thin = 100,
		extralight = 200,
		light = 300,
		regular = 400,
		medium = 500,
		semibold = 600,
		bold = 700,
		extrabold = 800,
		black = 900,
	}
	-- the file each font resolved to, so later runs skip the Google Fonts CSS request; a font that changes upstream is not noticed
	local INDEX = "storage/cache/google_fonts.txt"
	local known

	local function load_index()
		if known then return known end

		known = {}
		local text = fs.read_file(INDEX)

		for line in (text or ""):gmatch("[^\n]+") do
			local key, path = line:match("^(.-)\t(.+)$")

			if key then known[key] = path end
		end

		return known
	end

	local function remember(key, path)
		load_index()[key] = path
		local lines = {}

		for k, v in pairs(known) do
			lines[#lines + 1] = k .. "\t" .. v
		end

		table.sort(lines)
		assert(fs.create_directory_recursive("storage/cache"))
		assert(fs.write_file(INDEX, table.concat(lines, "\n") .. "\n"))
	end

	local _Download = callback.WrapKeyedTask(function(self, key, options)
		local cached = load_index()[key]

		if cached and fs.is_file(cached) then
			self.callbacks.resolve(cached, false)
			return
		end

		local name = options.name
		local weight = options.weight or "regular"

		if type(weight) == "string" then
			weight = tonumber(weight) or weight_map[weight:lower()] or 400
		end

		local resolve = self.callbacks.resolve
		local reject = self.callbacks.reject
		local url = (
				"https://fonts.googleapis.com/css?family=%s:%d"
			):format(name:gsub(" ", "+"), weight) .. (
				options.subset and
				"&subset=" .. options.subset or
				""
			)
		local headers = {
			["User-Agent"] = "Mozilla/5.0 (Linux; U; Android 2.2; en-us; Nexus One Build/FRF91) AppleWebKit/533.1 (KHTML, like Gecko) Version/4.0 Mobile Safari/533.1",
		}
		http.Request{
			url = url,
			method = "GET",
			header = headers,
			callback = function(res)
				if res.code ~= 200 then
					reject(("Failed to fetch CSS from Google Fonts (Status: %d)"):format(res.code))
					return
				end

				local body = res.body
				local ttf_url = body:match("src:%s*url%(%s*['\"]?(https?://[^'\")]+%.ttf[^'\")]*)['\"]?%s*%)")

				if not ttf_url then
					for src in body:gmatch("src:%s*url%(%s*['\"]?(https?://[^'\")]+)['\"]?%s*%)") do
						if src:find("%.ttf") or body:find(src, 1, true) then
							ttf_url = src

							break
						end
					end
				end

				if not ttf_url then
					reject("Could not find TTF URL in Google Fonts CSS response")
					return
				end

				resource.Download(ttf_url):Then(function(full_path, changed)
					remember(key, full_path)
					resolve(full_path, changed)
				end):Catch(function(err)
					reject(("Failed to download font file: %s"):format(err or "unknown error"))
				end)
			end,
			error_callback = function(err)
				reject(("Network error while fetching CSS: %s"):format(err or "unknown error"))
			end,
		}
	end)

	function fonts.DownloadGoogleFont(options)
		local key = options.name .. ":" .. (
				options.weight or
				"regular"
			) .. ":" .. (
				options.subset or
				""
			)
		return _Download(key, options)
	end
end

return fonts
