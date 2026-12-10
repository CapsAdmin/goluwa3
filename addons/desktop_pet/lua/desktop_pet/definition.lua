local ffi = require("ffi")
local xml = import("goluwa/codecs/xml.lua")
local base64 = import("goluwa/codecs/base64.lua")
local png = import("goluwa/codecs/png.lua")
local codec = import("goluwa/codec.lua")
local json = import("goluwa/codecs/json.lua")
local resource = import("goluwa/resource.lua")
local vfs = import("goluwa/filesystem/vfs.lua")
local Texture = import("goluwa/render/texture.lua")
local definition = {}
definition.BASE_URL = "https://adrianotiger.github.io/desktopPet/Pets/"

local function find_child(node, tag)
	for i = 1, node.children.n do
		local child = node.children[i]

		if child.tag == tag then return child end
	end
end

local function children_of(node, tag)
	local out = {}

	if not node then return out end

	for i = 1, node.children.n do
		local child = node.children[i]

		if child.tag == tag then out[#out + 1] = child end
	end

	return out
end

local function text_of(node, tag, default)
	local child = tag and find_child(node, tag) or node

	if not child then return default end

	local parts = {}

	for i = 1, child.children.n do
		parts[#parts + 1] = child.children[i].text
	end

	if not parts[1] then return default end

	return table.concat(parts)
end

local function number_of(node, tag, default)
	return tonumber(text_of(node, tag)) or default
end

do
	local env = {}
	local allowed = {
		screenW = true,
		screenH = true,
		areaW = true,
		areaH = true,
		imageW = true,
		imageH = true,
		imageX = true,
		imageY = true,
		random = true,
		randS = true,
		scale = true,
		convert_int32 = true,
	}

	function env.convert_int32(v)
		local f = math.floor(v)
		local frac = v - f

		if frac > 0.5 or (frac == 0.5 and f % 2 == 1) then return f + 1 end

		return f
	end

	local function compile(source, label)
		local code = source:gsub("Convert%(", "convert_int32("):gsub(",%s*System%.Int32%s*%)", ")")
		local rest = code:gsub("[%a_][%w_]*", function(name)
			if not allowed[name] then
				error(
					label .. ": unknown identifier '" .. name .. "' in expression '" .. source .. "'",
					0
				)
			end

			return ""
		end)

		if not rest:find("^[%d%.%s%+%-%*/%%%(%)]*$") then
			error(label .. ": unsupported expression '" .. source .. "'", 0)
		end

		return assert(load("return " .. code, "=" .. label, "t", env))
	end

	local function flipped_source(source)
		if source:find("-imageW", 1, true) then
			return (source:gsub("%-imageW", "-(-imageW)"))
		end

		return (source:gsub("imageW", "(-imageW)"))
	end

	function definition.NewExpression(source, label)
		source = source or "0"
		return {
			source = source,
			fn = compile(source, label),
			flipped_fn = compile(flipped_source(source), label),
			dynamic = source:find("random", 1, true) ~= nil or
				source:find("randS", 1, true) ~= nil or
				source:find("imageX", 1, true) ~= nil or
				source:find("imageY", 1, true) ~= nil,
		}
	end

	function definition.Evaluate(expr, def, screen_w, screen_h, scale, parent_x, parent_y, parent_flipped)
		env.screenW = screen_w
		env.screenH = screen_h
		env.areaW = screen_w
		env.areaH = screen_h
		env.imageW = def.sprite_w * scale
		env.imageH = def.sprite_h * scale
		env.imageX = parent_x or -1
		env.imageY = parent_y or -1
		env.random = math.random(0, 99)
		env.randS = def.rand_s
		env.scale = scale
		local v = (parent_flipped and expr.flipped_fn or expr.fn)()

		if v ~= v then return 0 end

		return v >= 0 and math.floor(v) or math.ceil(v)
	end
end

local ONLY = {
	taskbar = "taskbar",
	window = "window",
	windowSide = "windowSide",
	horizontal = "horizontal",
	["horizontal+"] = "horizontal+",
	vertical = "vertical",
	["vertical+"] = "vertical+",
	petSide = "petSide",
}
local DIRECTION = {infront = "infront", behind = "behind"}

local function read_next_list(node)
	local list = {}

	for _, next_node in ipairs(children_of(node, "next")) do
		list[#list + 1] = {
			id = tonumber(text_of(next_node)),
			probability = tonumber(next_node.attrs.probability) or 0,
			only = ONLY[next_node.attrs.only] or "none",
			trigger = tonumber(next_node.attrs.trigger) or -1,
			direction = DIRECTION[next_node.attrs.direction] or "any",
		}
	end

	return list
end

local function read_movement(node, label)
	return {
		x = definition.NewExpression(text_of(node, "x"), label .. ".x"),
		y = definition.NewExpression(text_of(node, "y"), label .. ".y"),
		interval = definition.NewExpression(text_of(node, "interval"), label .. ".interval"),
		offset_y = number_of(node, "offsety", 0),
		opacity = number_of(node, "opacity", 1),
	}
end

local COLOR_KEYS = {
	Magenta = {255, 0, 255},
	Cyan = {0, 255, 255},
	Green = {0, 128, 0},
}

do
	local bytes_ptr_t = ffi.typeof("uint8_t *")

	local function create_texture(png_base64, transparency)
		local decoded = assert(codec.DecodeWithModule("definition.png", base64.Decode(png_base64), png))
		local key = COLOR_KEYS[transparency]

		if key and decoded.depth == 8 then
			local pixels = ffi.cast(bytes_ptr_t, decoded.data)
			local r, g, b = key[1], key[2], key[3]

			for i = 0, decoded.width * decoded.height * 4 - 1, 4 do
				if pixels[i] == r and pixels[i + 1] == g and pixels[i + 2] == b then
					pixels[i + 3] = 0
				end
			end
		end

		return Texture.New{
			decoded = decoded,
			sampler = {
				min_filter = "nearest",
				mag_filter = "nearest",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			},
		},
		decoded.width,
		decoded.height
	end

	function definition.Parse(str)
		local root = assert(find_child(xml.Decode(str), "animations"), "not a desktopPet animations.xml")
		local header = find_child(root, "header")
		local image = find_child(root, "image")
		local def = {
			title = text_of(header, "title", "pet"),
			petname = text_of(header, "petname", "pet"),
			tiles_x = number_of(image, "tilesx", 1),
			tiles_y = number_of(image, "tilesy", 1),
			skins = number_of(image, "skins", 0),
			rand_s = math.random(10, 89),
			spawns = {},
			animations = {},
			children = {},
			drag_id = 1,
			fall_id = 1,
			kill_id = -1,
			sync_id = 1,
			toss_id = -1,
			fall_soft_id = 1,
			fall_hard_id = 1,
		}
		local width, height
		def.texture, width, height = create_texture(text_of(image, "png"), text_of(image, "transparency", "Magenta"))
		def.sprite_w = math.floor(width / def.tiles_x)
		def.sprite_h = math.floor(height / def.tiles_y)
		def.tile_count = def.tiles_x * def.tiles_y

		for _, node in ipairs(children_of(find_child(root, "spawns"), "spawn")) do
			local label = "spawn " .. node.attrs.id
			def.spawns[#def.spawns + 1] = {
				probability = tonumber(node.attrs.probability) or 0,
				x = definition.NewExpression(text_of(node, "x"), label .. ".x"),
				y = definition.NewExpression(text_of(node, "y"), label .. ".y"),
				next = number_of(node, "next", 1),
			}
		end

		local named = {
			fall = "fall_id",
			drag = "drag_id",
			kill = "kill_id",
			sync = "sync_id",
			toss = "toss_id",
			["fall soft"] = "fall_soft_id",
			["fall hard"] = "fall_hard_id",
		}

		for _, node in ipairs(children_of(find_child(root, "animations"), "animation")) do
			local id = tonumber(node.attrs.id)
			local label = "animation " .. id
			local sequence = find_child(node, "sequence")
			local frames = {}

			for _, frame in ipairs(children_of(sequence, "frame")) do
				frames[#frames + 1] = tonumber(text_of(frame))
			end

			local border = find_child(node, "border")
			local gravity = find_child(node, "gravity")
			local interact = find_child(node, "interact")
			local anim = {
				id = id,
				name = text_of(node, "name", ""),
				start = read_movement(find_child(node, "start"), label .. ".start"),
				["end"] = read_movement(find_child(node, "end"), label .. ".end"),
				frames = frames,
				repeat_from = tonumber(sequence.attrs.repeatfrom) or 0,
				repeat_count = definition.NewExpression(sequence.attrs["repeat"], label .. ".repeat"),
				action = text_of(sequence, "action", "none"),
				next = read_next_list(sequence),
				border = border and read_next_list(border),
				gravity = gravity and read_next_list(gravity),
				interact = interact and read_next_list(interact) or {},
			}
			def.animations[id] = anim

			if named[anim.name] then def[named[anim.name]] = id end
		end

		for _, node in ipairs(children_of(find_child(root, "childs"), "child")) do
			local id = tonumber(node.attrs.animationid)
			local label = "child " .. id
			def.children[id] = def.children[id] or {}
			list.insert(
				def.children[id],
				{
					x = definition.NewExpression(text_of(node, "x"), label .. ".x"),
					y = definition.NewExpression(text_of(node, "y"), label .. ".y"),
					next = number_of(node, "next", 1),
				}
			)
		end

		return def
	end
end

function definition.GetRandomSpawn(def)
	local total = 0

	for _, spawn in ipairs(def.spawns) do
		total = total + spawn.probability
	end

	local value = math.random(0, math.max(total - 1, 0))
	local sum = 0

	for _, spawn in ipairs(def.spawns) do
		sum = sum + spawn.probability

		if sum >= value then return spawn end
	end

	return def.spawns[1]
end

do
	local function matches(entry_only, where, horizontal_plus, vertical_plus)
		return entry_only == "none" or
			where == "none" or
			(
				horizontal_plus and
				entry_only == "horizontal+"
			)
			or
			(
				vertical_plus and
				entry_only == "vertical+"
			)
			or
			entry_only == where
	end

	function definition.PickNext(list, where)
		if not list or #list == 0 then return -1 end

		local horizontal_plus = where == "horizontal" or where == "window" or where == "taskbar"
		local vertical_plus = where == "vertical" or where == "windowSide" or where == "petSide"
		local total = 0

		for _, entry in ipairs(list) do
			if matches(entry.only, where, horizontal_plus, vertical_plus) then
				total = total + entry.probability
			end
		end

		local value = math.random(1, math.max(total, 1))
		local sum = 0

		for _, entry in ipairs(list) do
			if matches(entry.only, where, horizontal_plus, vertical_plus) then
				sum = sum + entry.probability

				if sum >= value then return entry.id end
			end
		end

		return -1
	end
end

do
	local loaded = {}
	local waiting = {}

	function definition.ResolveSource(source)
		if source:find("/", 1, true) then return source end

		return definition.BASE_URL .. source .. "/animations.xml"
	end

	local folders

	function definition.LoadRandom(on_loaded)
		if folders then
			definition.Load(folders[math.random(#folders)], on_loaded)
			return
		end

		resource.Download(definition.BASE_URL .. "pets.json"):Then(function(path)
			folders = {}

			for _, info in ipairs(json.decode(assert(vfs.Read(path))).pets) do
				folders[#folders + 1] = info.folder
			end

			definition.Load(folders[math.random(#folders)], on_loaded)
		end):Catch(function(err)
			logn("desktop_pet: failed to load the pet list: ", err)
		end)
	end

	function definition.Load(source, on_loaded)
		if source == "random" then
			definition.LoadRandom(on_loaded)
			return
		end

		source = definition.ResolveSource(source)

		if loaded[source] then
			on_loaded(loaded[source])
			return
		end

		if waiting[source] then
			list.insert(waiting[source], on_loaded)
			return
		end

		waiting[source] = {on_loaded}

		resource.Download(source):Then(function(path)
			local def = definition.Parse(assert(vfs.Read(path)))
			loaded[source] = def
			local callbacks = waiting[source]
			waiting[source] = nil

			for _, callback in ipairs(callbacks) do
				callback(def)
			end
		end):Catch(function(err)
			waiting[source] = nil
			logn("desktop_pet: failed to load ", source, ": ", err)
		end)
	end
end

return definition
