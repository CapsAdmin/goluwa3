local T = import("test/environment.lua")
local ffi = require("ffi")
local crypto = import("goluwa/crypto.lua")

T.Test3D("an outfit edited in parts ends up like one built from nothing", function()
	local generator = import("lua/body/body.lua").generators.t_shirt

	local function open(config)
		local preview = generator.preview()
		preview.Pause = 0

		for key, value in pairs(config or {}) do
			preview.Config[key] = value
		end

		preview.Config.detail = 0.3
		return preview
	end

	local function finish(preview)
		preview:Update()

		repeat
			preview:Step(1)		
		until preview:IsDone()

		local out = {}

		for i, part in ipairs(preview:GetParts()) do
			local packed = part.mesh.packed
			out[i] = part.id .. " " .. crypto.CRC32(ffi.string(packed.vertices, ffi.sizeof(packed.vertices[0]) * packed.vertex_count))
		end

		return table.concat(out, "\n")
	end

	local preview = open()
	local before = finish(preview)
	local shell = preview.Config.layers[1].pieces[1]
	local step

	for _, other in ipairs(shell.trunk) do
		if other.kind == "over" then step = other end
	end

	step.gap = step.gap + 0.004
	local after = finish(preview)
	T(after ~= before)["=="](true)
	T(after == finish(open(preview.Config)))["=="](true)
	-- data that makes no sense changes nothing
	step.gapp = 1
	T((pcall(preview.Update, preview)))["=="](false)
	step.gapp = nil
	step.gap = step.gap - 0.004
	T(finish(preview) == before)["=="](true)
end)

-- calls f with every row of an outline
local function visit(nodes, f)
	for _, node in ipairs(nodes) do
		f(node)
		visit(node.Children or {}, f)
	end
end

T.Test("everything in the outline of an outfit can be edited", function()
	local generators = import("lua/body/body.lua").generators
	local fields = import("lua/body/garment_fields.lua")
	local steps = import("lua/body/garment_steps.lua")

	-- every number of a step has a name
	for kind, info in pairs(steps.Kinds) do
		local named = {}

		for _, field in ipairs(fields.Steps[kind].fields) do
			named[field.key] = true
		end

		for key in pairs(info.defaults) do
			if not named[key] then error(kind .. "." .. key .. " has no field") end
		end
	end

	local preview = generators.tweed_suit.preview()
	local outline = preview.Outline

	local function get_keys()
		preview:Update()
		local keys = {}

		for i, piece in ipairs(preview.plan) do
			keys[i] = piece.key
		end

		return table.concat(keys, "\n")
	end

	-- defaults may be written out now, which is the same shape
	local function get_shape()
		preview:Update()
		local out = {}

		for i, piece in ipairs(preview.plan) do
			local at = {}

			for y = 0.02, 1.6, 0.07 do
				at[#at + 1] = piece.where and piece.where(0.05, y, 0.12) or ""
			end

			out[i] = piece.id .. table.concat(at, ",")
		end

		return table.concat(out, "\n")
	end

	local before = get_shape()
	local count = 0

	-- setting what is shown changes nothing
	local function set_again(items)
		for _, item in ipairs(items) do
			if item.OnChange and item.Value ~= nil then
				item.OnChange(item, item.Value)
				count = count + 1
			end

			set_again(item.Children or item.Items or item.Cells or {})
		end
	end

	visit(outline:GetItems(), function(node)
		set_again(select(3, outline:GetSettings(node)))
	end)

	T(count > 300)["=="](true)
	T(get_shape())["=="](before)
	-- every step that can be added makes sense as it is, and what is added can be removed again
	local lists = {}

	visit(outline:GetItems(), function(node)
		if node.IsList and not lists[node.ListKey] then
			lists[node.ListKey] = node
		end
	end)

	local start = get_keys()

	for _, node in pairs(lists) do
		for i = 1, #node.Add() do
			local count = #node.List
			node.Add()[i].OnClick()
			T(#node.List)["=="](count + 1)
			preview:Update()

			for _, piece in ipairs(preview.plan) do
				if piece.where then piece.where(0.05, 1.2, 0.05) end
			end

			table.remove(node.List)
		end
	end

	T(get_keys() == start)["=="](true)
end)

T.Test("the arrows of a garment go where its numbers move it", function()
	local preview = import("lua/body/body.lua").generators.tweed_suit.preview()
	local outline = preview.Outline
	local count = 0

	local function check(node)
		outline:GetSettings(node)

		for i, handle in ipairs(outline:GetGuides(node, -1).handles) do
			local number = outline:GetNumber(handle.key)

			if not number then
				error(handle.key .. " of " .. node.Text .. " is no number")
			end

			local moved = outline:SetNumber(handle.key, number.Value + 0.1) - number.Value
			preview:Update()
			local after = outline:GetGuides(node, -1).handles[i]
			local along = 0

			for n = 1, 3 do
				along = along + (after.at[n] - handle.at[n]) * handle.axis[n]
			end

			-- what is on cloth or leans goes a bit further or less far
			local wanted = moved / (handle.rate * number.PerMeter)

			if moved < 0.05 or math.abs(along - wanted) > wanted * 0.4 then
				error(("%s of %s: %f instead of %f"):format(handle.key, node.Text, along, wanted))
			end

			outline:SetNumber(handle.key, number.Value)
			count = count + 1
		end
	end

	local lists = {}
	preview:Update()

	visit(outline:GetItems(), function(node)
		if node.Data then check(node) end

		if node.IsList and not lists[node.ListKey] then lists[node.ListKey] = node end
	end)

	-- and those that the suit does not have
	for _, list in pairs(lists) do
		for i in ipairs(list.Add()) do
			list.Add()[i].OnClick()
			local step = list.List[#list.List]

			visit(outline:GetItems(), function(node)
				if node.Data == step then check(node) end
			end)

			table.remove(list.List)
		end
	end

	T(count > 250)["=="](true)
end)

T.Test("changes to an outfit can be undone and saved", function()
	local fs = import("goluwa/filesystem/fs.lua")
	local vfs = import("goluwa/vfs.lua")
	local files = import("lua/body/garment_files.lua")
	local garment_document = import("lua/body/garment_document.lua")
	-- in copies of the files
	local directory = os.tmpname() .. "_garments/"
	local before = {files.Garments.Directory, files.Outfits.Directory, files.Bodies.Directory}

	for i, registry in ipairs{files.Garments, files.Outfits, files.Bodies} do
		local target = directory .. i .. "/"
		assert(fs.create_directory_recursive(target))

		for _, name in ipairs(files.GetNames(registry)) do
			fs.write_file(target .. name .. ".lua", vfs.Read(registry:GetPath(name)))
		end
	end

	files.Garments.Directory, files.Outfits.Directory = directory .. "1/", directory .. "2/"
	files.Bodies.Directory = directory .. "3/"

	local function run()
		local told

		local function open(name)
			return garment_document.New(name, function(names)
				told = table.concat(names, ",")
			end)
		end

		local document = open("tweed_suit")
		local layers = document.Config.layers
		local jacket = layers[4]
		local arm = jacket.pieces[1].arm
		local folds = arm[#arm - 1]
		local amount = folds.amount
		local focus

		function document.OnRestore(key)
			focus = key
		end

		T(document:IsDirty())["=="](false)
		-- a slow drag is one step
		folds.amount = 0.01
		document:Commit("folds", "amount", true, "folds")
		document.History:Seal()
		folds.amount = 0.02
		document:Commit("folds", "amount", true, "folds")
		document:Release()
		table.remove(arm, #arm - 1)
		document:Commit("remove folds", nil, false, "folds", "arm")
		T(document:Commit("nothing"))["=="](false)
		T(#document.History:GetEntries())["=="](2)
		-- what comes back is the same table
		document:Step()
		T(arm[#arm - 1] == folds)["=="](true)
		T(focus)["=="]("folds")
		T(folds.amount)["=="](0.02)
		document:Step()
		T(folds.amount)["=="](amount)
		T(document:IsDirty())["=="](false)
		document:Step(true)
		T(#document:GetChanged())["=="](1)
		-- another outfit takes it over
		local other = open("tweed_t_shirt")
		local other_shirt = other.Config.layers[1]
		other_shirt.tile = 0.2
		other:Commit("tile")
		T((document:Save()))["=="](true)
		T(told)["=="]("tweed_suit,tweed_t_shirt")
		T(document:IsDirty())["=="](false)
		T(document.origin[folds].amount)["=="](0.02)
		T(open("tweed_suit").Config.layers[4].pieces[1].arm[#arm - 1].amount)["=="](0.02)
		other:Refresh()
		local other_arm = other.Config.layers[4].pieces[1].arm
		T(other_arm[#other_arm - 1].amount)["=="](0.02)
		T(#other:GetChanged())["=="](1)
		-- a file that something else wrote is not written over the first time
		files.Write(files.Garments, "t_shirt", table.copy(jacket))
		T((other:Save()))["=="](false)
		T((other:Save()))["=="](true)
		T(files.Garments:Read("t_shirt").tile)["=="](0.2)
		-- under another name the first one stays as it was
		jacket.tile = 0.3
		document:Commit("tile")
		T(document:SaveAs("My suit"))["=="]("my_suit")
		T(jacket.tile)["=="](0.11)
		T(document:IsDirty())["=="](false)
		T(files.Garments:Read("tweed_jacket").tile)["=="](0.11)
		T(table.concat(files.Outfits:Read("my_suit").layers, ","))["=="]("turtleneck,leather_shoes,tweed_trousers,tweed_jacket_my_suit")
		T(open("my_suit").Config.layers[4].tile)["=="](0.3)
		document:Step()
		T(jacket.tile)["=="](0.3)
		-- a second one of the same garment has its own file
		layers[5] = document:Load("tweed_jacket")
		T(document.names[layers[5]])["=="]("tweed_jacket_2")
		-- the body is shared, and one that was changed gets its own file under another name
		document:Save()
		document.Config.body.joins.neck = 0.04
		document:Commit("neck")
		T(document:GetChanged()[1].name)["=="]("male")
		T(document:SaveAs("thick"))["=="]("thick")
		T(files.Outfits:Read("thick").body)["=="]("male_thick")
		T(files.Bodies:Read("male_thick").joins.neck)["=="](0.04)
		T(files.Bodies:Read("male").joins.neck)["=="](0.035)
		T(document.Config.body.joins.neck)["=="](0.035)
		document:Step()
		T((document:Save()))["=="](true)
		T(files.Bodies:Read("male").joins.neck)["=="](0.04)
		T(told:find("t_shirt", nil, true) ~= nil)["=="](true)
		other:Refresh()
		T(other.Config.body.joins.neck)["=="](0.04)
		-- what makes no sense is not written
		jacket.nonsense = 1
		T((document:Save()))["=="](false)
		T(files.Garments:Read("tweed_jacket").nonsense)["=="](nil)
	end

	local ok, err = xpcall(run, debug.traceback)
	files.Garments.Directory, files.Outfits.Directory, files.Bodies.Directory = unpack(before)
	fs.remove_directory_recursive(directory)

	if not ok then error(err, 0) end
end)

T.Test("the skeleton of a body can be posed by its joints", function()
	local pose = import("lua/body/pose.lua").New()

	local function find(name)
		for i, bone in ipairs(pose:GetBones()) do
			if bone[1] == name then return i, bone[3], bone[4], bone[5] end
		end
	end

	-- returns how far from where it was dragged to it ends up
	local function drag(name, dx, dy, dz)
		local x, y, z = pose:Grab((find(name)))
		pose:Move(x + dx, y + dy, z + dz)
		pose:Release()
		local _, ax, ay, az = find(name)
		return math.sqrt((ax - x - dx) ^ 2 + (ay - y - dy) ^ 2 + (az - z - dz) ^ 2)
	end

	local _, foot_x, foot_y = find("R_Foot")
	local _, knee_x = find("R_Calf")
	-- the feet stay on the ground when the hips go down, and the knees go forward
	T(drag("Pelvis", 0, -0.2, 0))["<"](1e-6)
	local _, x, y = find("R_Foot")
	T(math.abs(x - foot_x) + math.abs(y - foot_y))["<"](1e-5)
	local _, bent_x = find("R_Calf")
	T(bent_x - knee_x)[">"](0.1)
	T(drag("R_Hand", 0.2, 0.3, 0))["<"](1e-5)
	-- out of reach it gets as close as it can
	T(drag("L_Hand", 0, 0, -2))["<"](2)
	pose:Reset()
	local _, x, y = find("R_Foot")
	T(math.abs(x - foot_x) + math.abs(y - foot_y))["<"](1e-6)
	T(pose:IsPosed())["=="](false)
end)
