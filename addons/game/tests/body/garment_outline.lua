local T = import("test/environment.lua")
local garment_construction = import("lua/body/garment_construction.lua")
local garments = import("lua/body/garments.lua")

-- of the clothes of a suit, on nobody: component stands in for a dressed_body
local function open()
	local component = {
		look = {
			body = "male",
			worn = {
				under = "turtleneck",
				shoes = "leather_shoes",
				legs = "tweed_trousers",
				jacket = "tweed_jacket",
			},
		},
	}

	function component:WearGarment(slot, garment)
		self.look.worn[slot] = garment
	end

	local construction = garment_construction.New(component)

	-- there is no editor with an undo
	function construction:Record(_, _, call)
		call()
	end

	return construction, component
end

local function get_plan(construction)
	local config = construction.outline.config
	return garments.Plan{body = config.body, layers = config.layers}
end

-- calls f with every row of an outline
local function visit(nodes, f)
	for _, node in ipairs(nodes) do
		f(node)
		visit(node.Children or {}, f)
	end
end

T.Test("everything in the outline of clothes can be edited", function()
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

	local construction = open()
	local outline = construction.outline

	local function get_keys()
		local keys = {}

		for i, piece in ipairs(get_plan(construction)) do
			keys[i] = piece.key
		end

		return table.concat(keys, "\n")
	end

	-- defaults may be written out now, which is the same shape
	local function get_shape()
		local out = {}

		for i, piece in ipairs(get_plan(construction)) do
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
			for _, piece in ipairs(get_plan(construction)) do
				if piece.where then piece.where(0.05, 1.2, 0.05) end
			end

			table.remove(node.List)
		end
	end

	T(get_keys() == start)["=="](true)
end)

T.Test("the arrows of a garment go where its numbers move it", function()
	local construction = open()
	local outline = construction.outline
	local count = 0

	local function check(node)
		outline:GetSettings(node)

		for i, handle in ipairs(outline:GetGuides(node, -1).handles) do
			local number = outline:GetNumber(handle.key)

			if not number then
				error(handle.key .. " of " .. node.Text .. " is no number")
			end

			local moved = outline:SetNumber(handle.key, number.Value + 0.1) - number.Value
			construction.version = construction.version + 1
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

T.Test("what is changed in the construction of a garment is worn, and what others change comes back into it", function()
	local construction, component = open()
	local worn = component.look.worn
	local jacket = construction.worn.jacket.data
	local arm = jacket.pieces[1].arm
	local step, count = arm[#arm], #arm
	jacket.tile = 0.2
	construction:Commit("tile")
	T(worn.jacket.base)["=="]("tweed_jacket")
	T(worn.jacket.data.tile)["=="](0.2)
	T(worn.legs)["=="]("tweed_trousers")
	T(construction:IsChanged("jacket"))["=="](true)
	-- what makes no sense is not worn
	jacket.nonsense = 1
	construction:Commit("nonsense")
	T(construction.problem ~= nil)["=="](true)
	T(worn.jacket.data.nonsense)["=="](nil)
	jacket.nonsense = nil
	construction:Commit("back")
	T(construction.problem)["=="](nil)
	-- without a step before the last one, as after an undo. The others are the same tables
	local other = table.copy(worn.jacket)
	table.remove(other.data.pieces[1].arm, 1)
	worn.jacket = other
	T(construction:Refresh())["=="](true)
	T(construction:Refresh())["=="](false)
	T(#arm)["=="](count - 1)
	T(arm[#arm] == step)["=="](true)
	construction:Revert("jacket")
	T(worn.jacket)["=="]("tweed_jacket")
	T(#arm)["=="](count)
end)
