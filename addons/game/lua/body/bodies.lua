local iso = import("goluwa/render3d/model/iso_surface.lua")
local trace_break = import("goluwa/jit/tracebreak.lua")
local steps = import("lua/body/garment_steps.lua")
local files = import("lua/body/garment_files.lua")
local abs, union = math.abs, iso.SmoothUnion
-- the shape of a body as a distance field out of data (lua/body/bodies/<name>.lua). Each part has a list of steps, the
-- same kinds as those of clothes, and joins has how softly it goes over into the others. Where its joints are is in
-- shape.lua, as they are those of the skeleton
local bodies = {}
bodies.Parts = {"trunk", "neck", "arm", "hand", "leg", "foot", "head"}
local JOINS = {neck = 0.035, head = 0.022, arm = 0.05, hand = 0.016, leg = 0.03, foot = 0.02}
bodies.Joins = JOINS
local PARTS = {joins = {}}

for _, part in ipairs(bodies.Parts) do
	PARTS[part] = {}
end

-- how many are remembered, as one is asked for again with every edit of what it wears
local REMEMBERED = 8
local made, order = {}, {}
-- further than any blend
local FAR = 1e9

local function compile_part(list)
	local names, lines, functions = {"trace_break"}, {}, {trace_break}

	for _, step in ipairs(list) do
		if not step.off then
			local kind = steps.Kinds[step.kind] or error("unknown step " .. tostring(step.kind), 0)

			if kind.stage ~= "shape" then
				error(step.kind .. " is not for a body", 0)
			end

			local i = #functions
			functions[i + 1] = kind.build(steps.Resolve(step.kind, step, kind.defaults), {})
			names[i + 1] = "f" .. i
			lines[i] = "d = f" .. i .. "(d, x, y, z, z)"

			-- the hull of the trunk is enough to know that it is far away
			if i == 1 and step.kind == "profile" then
				lines[i] = lines[i] .. " if d > 0.25 then return d - 0.06 end"
			end
		end
	end

	return loadstring(
		(
			"local %s = ... return function(x, y, z) trace_break() local d = %s %s return d end"
		):format(table.concat(names, ", "), lines[1] and "1e9" or "1", table.concat(lines, "\n"))
	)(unpack(functions))
end

local function compile(data)
	local parts = steps.Resolve("body", data, PARTS)
	local joins = steps.Resolve("joins", parts.joins, JOINS)
	local trunk, neck, arm = compile_part(parts.trunk), compile_part(parts.neck), compile_part(parts.arm)
	local hand, leg, foot = compile_part(parts.hand), compile_part(parts.leg), compile_part(parts.foot)
	local head = compile_part(parts.head)
	local to_neck, to_head, to_arm = joins.neck, joins.head, joins.arm
	local to_hand, to_leg, to_foot = joins.hand, joins.leg, joins.foot
	local self = {Trunk = trunk, Neck = neck, Arm = arm, Leg = leg}
	local by_name = {
		trunk = trunk,
		neck = neck,
		arm = arm,
		hand = hand,
		leg = leg,
		foot = foot,
		head = head,
	}

	-- parts further away than any blend reaches are left out
	function self.Distance(x, y, z)
		z = abs(z)
		local d = 1

		if y > 0.76 and y < 1.72 and z < 0.4 then d = trunk(x, y, z) end

		if y > 1.4 then
			d = union(d, neck(x, y, z), to_neck)

			if y > 1.54 then d = union(d, head(x, y, z), to_head) end
		end

		if z > 0.05 and y > 0.8 then
			if z < 0.68 and y > 0.98 then d = union(d, arm(x, y, z), to_arm) end

			if z > 0.45 and y < 1.2 then d = union(d, hand(x, y, z), to_hand) end
		end

		if y < 1.15 then
			d = union(d, leg(x, y, z), to_leg)

			if y < 0.25 then d = union(d, foot(x, y, z), to_foot) end
		end

		return d
	end

	-- the trunk without its muscles, to tell what belongs to the arms
	self.TorsoDistance = trunk

	for _, step in ipairs(parts.trunk) do
		if step.kind == "profile" and not step.off then
			local kind = steps.Kinds.profile
			local hull = kind.build(steps.Resolve("profile", {stations = step.stations}, kind.defaults), {})

			function self.TorsoDistance(x, y, z)
				return hull(FAR, x, y, z)
			end

			break
		end
	end

	-- the part that a place is on
	function self.Where(x, y, z)
		local nearest, name = math.huge

		for _, part in ipairs(bodies.Parts) do
			local d = by_name[part](x, y, abs(z))

			if d < nearest then nearest, name = d, part end
		end

		return name
	end

	return self
end

-- the functions of a body out of its data: Trunk, Neck, Arm and Leg(x, y, side), Distance(x, y, z) of all of it,
-- TorsoDistance, Where(x, y, z), and Key, which is the same for the same data
function bodies.Compile(data)
	local key = table.serialize_sorted(data)

	if not made[key] then
		made[key] = compile(data)
		made[key].Key = key
		order[#order + 1] = key

		if #order > REMEMBERED then made[table.remove(order, 1)] = nil end
	end

	return made[key]
end

function bodies.Read(name)
	return files.Bodies:Read(name or files.DefaultBody)
end

return bodies
