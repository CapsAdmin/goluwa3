-- the files of pac3 outfits: reading an outfit file, finding the saved copy of what an outfit has as a web
-- address, and finding Source files that moved since an outfit was made
local vfs = import("goluwa/vfs.lua")
local pac_files = {}

do
	local env = {
		Vector = function(x, y, z)
			return {x = x or 0, y = y or 0, z = z or 0}
		end,
		Angle = function(p, y, r)
			return {p = p or 0, y = y or 0, r = r or 0}
		end,
		Color = function(r, g, b, a)
			return {r = r or 255, g = g or 255, b = b or 255, a = a or 255}
		end,
	}

	-- pac3 outfits are lua files with Vector and Angle calls in the values: either one returning the part tree, or
	-- the fields of the tree as pac3 itself saves them ([1] = {...}, ...)
	function pac_files.Load(path)
		local str = assert(vfs.Read(path), "cannot read " .. path):gsub("\r\n?", "\n")

		if not str:find("^%s*return") then str = "return {" .. str .. "\n}" end

		local func = assert(loadstring(str, "@" .. path))
		setfenv(func, env)
		return func()
	end
end

-- a function from a web address to the file it was saved as under directory: the longest tail of the address's
-- path that is a file there, or the only file of that name, whatever the case. Nothing when there is none or
-- the name alone is not enough to tell. directory is a folder on disk ("/home/...") or a mounted one ("pac3/assets/")
function pac_files.CreateResolver(directory)
	local by_path, by_name = {}, {}
	local where = directory:starts_with("/") and "os:" or ""

	local function walk(dir)
		for _, name in ipairs(vfs.Find(where .. directory .. dir) or {}) do
			local path = dir .. name

			if vfs.IsDirectory(where .. directory .. path) then
				walk(path .. "/")
			else
				by_path[path:lower()] = directory .. path
				by_name[name:lower()] = by_name[name:lower()] or {}
				list.insert(by_name[name:lower()], directory .. path)
			end
		end
	end

	walk("")
	return function(url)
		local path = url:match("^%a+://[^/]+/([^?#]*)")

		if not path then return nil end

		path = path:gsub("%%(%x%x)", function(hex)
			return string.char(tonumber(hex, 16))
		end):lower()
		local tail = path

		-- a tail of two or more folders deep is a place in the saved folder, the name alone must be the only one
		while tail:find("/", 1, true) do
			if by_path[tail] then return by_path[tail] end

			tail = tail:match("^[^/]*/(.*)$")
		end

		local named = by_name[tail]

		if not named then return nil end

		if #named == 1 then return named[1] end

		-- copies of one name: the one nearest the top of the folder, when only one is
		local best, depth, tied

		for _, found in ipairs(named) do
			local _, slashes = found:gsub("/", "")

			if not depth or slashes < depth then
				best, depth, tied = found, slashes, false
			elseif slashes == depth then
				tied = true
			end
		end

		return not tied and best or nil
	end
end

do
	local moved
	-- files old outfits name that are gone, and what stands in for them
	local REPLACED = {
		["models/player/miku.mdl"] = "models/vocaloid/hatsune_miku_v3/hatsune_miku_v3_npc.mdl",
	}

	-- TF2 moved many of its item models and materials from (materials/)models/player/items/<class>/ into
	-- (materials/)models/workshop/player/items/<class>/<item>/, sometimes under another class. Old outfits name
	-- the old place: this gives the new one for a path that is not a file, or the path itself
	function pac_files.FindMovedPath(path)
		if vfs.IsFile(path) then return path end

		if REPLACED[path] then return REPLACED[path] end

		local kind, name = path:match("^(.-models/)player/items/.-([^/]+)$")

		if not kind then return path end

		if not moved then
			moved = {}

			for _, root in ipairs{"models/", "materials/models/"} do
				local items = root .. "workshop/player/items/"

				for _, class in ipairs(vfs.Find(items) or {}) do
					for _, item in ipairs(vfs.Find(items .. class .. "/") or {}) do
						for _, file in ipairs(vfs.Find(items .. class .. "/" .. item .. "/") or {}) do
							local key = root .. file:lower()
							moved[key] = moved[key] or items .. class .. "/" .. item .. "/" .. file
						end
					end
				end
			end
		end

		if moved[kind .. name] then return moved[kind .. name] end

		-- an item that was one model became one for each class: dappertopper.mdl is dappertopper_soldier.mdl
		local class = path:match("player/items/([^/]+)/")
		local base, extension = name:match("^(.*)(%.[^.]+)$")
		return class and base and moved[kind .. base .. "_" .. class .. extension] or path
	end
end

return pac_files
