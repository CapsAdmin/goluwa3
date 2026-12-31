-- how the sliders of a face (flex controllers) become the amounts of its shapes (descriptors): a port of RunFlexRules of
-- Source. A rule is {flex = descriptor from 0, ops = {operation, argument, ...}} for a small stack machine. A model with those can be
-- written to a file (model/file.lua)
local flex_contact = import("goluwa/render3d/animation/flex_contact.lua")
local flex_rules = {}
-- what the words of a rule that is written as text mean
local OPERATIONS = {
	["+"] = 4,
	["-"] = 5,
	["*"] = 6,
	["/"] = 7,
	neg = 8,
	max = 13,
	min = 14,
}
local SIDES = {{"right_", "R", "Right"}, {"left_", "L", "Left"}}

-- calls add(name of what it is for, the rest of the rule) for each line "name = words" of a text. One with @, $ or & is there for both
-- sides, as right_, R and Right and as left_, L and Left
function flex_rules.EachRule(text, add)
	for line in text:gmatch("[^\n]+") do
		for _, side in ipairs(line:find("[@$&]") and SIDES or {SIDES[1]}) do
			add(
				line:gsub("@", side[1]):gsub("%$", side[2]):gsub("&", side[3]):match("^(%S+) = (.+)$")
			)
		end
	end
end

local Rules = {}
Rules.__index = Rules

-- rules to add to, which are what a skeleton has as Flex
function flex_rules.New()
	return setmetatable(
		{
			ControllerNames = {},
			ControllerMin = {},
			ControllerMax = {},
			DescNames = {},
			DescCount = 0,
			rules = {},
			Compute = flex_rules.Run,
			-- the index from 0 by name
			descs = {},
			controllers = {},
		},
		Rules
	)
end

function Rules:AddController(name, min, max)
	assert(not self.controllers[name], name)
	self.controllers[name] = #self.ControllerNames
	table.insert(self.ControllerNames, name)
	table.insert(self.ControllerMin, min or 0)
	table.insert(self.ControllerMax, max or 1)
	return self.controllers[name]
end

function Rules:AddDesc(name)
	assert(not self.descs[name], name)
	self.descs[name] = self.DescCount
	self.DescCount = self.DescCount + 1
	self.DescNames[self.DescCount] = name
	return self.descs[name]
end

-- text is worked out from left to right, on a stack: %name is a descriptor from before, another name a controller, which is added when it
-- is not there yet
function Rules:AddRule(name, text)
	local ops = {}

	for word in text:gmatch("%S+") do
		local code, value = OPERATIONS[word], 0

		if tonumber(word) then
			code, value = 1, tonumber(word)
		elseif word:sub(1, 1) == "%" then
			code, value = 3, assert(self.descs[word:sub(2)], word)
		elseif not code then
			code, value = 2, self.controllers[word] or self:AddController(word)
		end

		table.insert(ops, code)
		table.insert(ops, value)
	end

	local index = self:AddDesc(name)
	table.insert(self.rules, {flex = index, ops = ops})
	return index
end

local function remap_clamped(value, from_min, from_max, to_min, to_max)
	if from_min == from_max then return value >= from_max and to_max or to_min end

	return to_min + (
			to_max - to_min
		) * math.clamp((value - from_min) / (from_max - from_min), 0, 1)
end

local stack = {}

-- src has the controllers and gets read, dest gets the descriptors. inputs, if any, has those that no rule makes, by descriptor
function flex_rules.Run(flex, src, dest, inputs)
	local min, max = flex.ControllerMin, flex.ControllerMax

	for i = 0, flex.DescCount - 1 do
		dest[i] = 0
	end

	if inputs then for i, value in pairs(inputs) do
		dest[i] = value
	end end

	for _, rule in ipairs(flex.rules) do
		local k = 0
		local ops = rule.ops

		for j = 1, #ops, 2 do
			local op, arg = ops[j], ops[j + 1]

			if op == 1 then
				k = k + 1
				stack[k] = arg
			elseif op == 2 then
				k = k + 1
				stack[k] = src[arg]
			elseif op == 3 then
				k = k + 1
				stack[k] = dest[arg]
			elseif op == 4 then
				stack[k - 1] = stack[k - 1] + stack[k]
				k = k - 1
			elseif op == 5 then
				stack[k - 1] = stack[k - 1] - stack[k]
				k = k - 1
			elseif op == 6 then
				stack[k - 1] = stack[k - 1] * stack[k]
				k = k - 1
			elseif op == 7 then
				stack[k - 1] = stack[k] > 0.0001 and stack[k - 1] / stack[k] or 0
				k = k - 1
			elseif op == 8 then
				stack[k] = -stack[k]
			elseif op == 13 then
				stack[k - 1] = math.max(stack[k - 1], stack[k])
				k = k - 1
			elseif op == 14 then
				stack[k - 1] = math.min(stack[k - 1], stack[k])
				k = k - 1
			elseif op == 15 then
				k = k + 1
				stack[k] = remap_clamped(src[arg], -1, 0, 1, 0)
			elseif op == 16 then
				k = k + 1
				stack[k] = remap_clamped(src[arg], 0, 1, 0, 1)
			elseif op == 17 then
				local value = src[stack[k]]
				local a, b, c, d = stack[k - 4], stack[k - 3], stack[k - 2], stack[k - 1]

				if value <= a or value >= d then
					value = 0
				elseif value < b then
					value = remap_clamped(value, a, b, 0, 1)
				elseif value > c then
					value = remap_clamped(value, c, d, 1, 0)
				else
					value = 1
				end

				stack[k - 4] = value * src[arg]
				k = k - 4
			elseif op == 18 then
				local first = k - arg + 1

				for i = first + 1, k do
					stack[first] = stack[first] * stack[i]
				end

				k = first
			elseif op == 19 then
				local first = k - arg + 1
				local dominance = stack[first]

				for i = first + 1, k do
					dominance = dominance * stack[i]
				end

				stack[first - 1] = stack[first - 1] * (1 - dominance)
				k = k - arg
			elseif op == 20 or op == 21 then
				local close_v = remap_clamped(src[arg], min[arg + 1], max[arg + 1], 0, 1)
				local close_lid_controller = stack[k]
				local close = remap_clamped(
					src[close_lid_controller],
					min[close_lid_controller + 1],
					max[close_lid_controller + 1],
					0,
					1
				)
				local up_down_controller = stack[k - 2]
				local up_down = 0

				if up_down_controller >= 0 then
					up_down = remap_clamped(
						src[up_down_controller],
						min[up_down_controller + 1],
						max[up_down_controller + 1],
						-1,
						1
					)
				end

				if op == 20 then
					stack[k - 2] = up_down > 0 and (1 - up_down) * (1 - close_v) * close or (1 - close_v) * close
				else
					stack[k - 2] = up_down < 0 and (1 + up_down) * close_v * close or close_v * close
				end

				k = k - 2
			end
		end

		dest[rule.flex] = stack[1]
	end

	-- keeps the skin off the teeth, for a face that knows where those are
	if flex.contact then flex_contact.Solve(flex.contact, dest) end
end

return flex_rules
