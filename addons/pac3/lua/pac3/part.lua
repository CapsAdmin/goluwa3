-- what the scripts of pac3 parts share (scripts/): finding the other nodes of the outfit and its wearer, and the
-- runner of a node's proxies
local system = import("goluwa/system.lua")
local pac_part = {}
-- the frame rate outfits were tuned at, for an update that is not told how long the frame was
pac_part.FrameRate = 66

-- the entity of another node of the outfit's prefab
function pac_part.FindNode(entity, id)
	local instance = entity.prefab_owner or entity.prefab
	return instance and instance:GetNode(id)
end

-- the entity of a part's model: its node, or for one that needs a node of its own, that
function pac_part.FindModel(entity)
	return pac_part.FindNode(entity, tostring(entity.prefab_node) .. "_model") or entity
end

-- the wearer is what the outfit's prefab is on
function pac_part.FindWearer(entity)
	if entity.pac_wearer and entity.pac_wearer:IsValid() then
		return entity.pac_wearer
	end

	local instance = entity.prefab_owner or entity.prefab
	local holder = instance and instance.Owner or entity
	-- the outfit may be an entity of its own on the character
	local node = holder

	while node:IsValid() do
		if node.character_pose then
			holder = node

			break
		end

		node = node:GetParent()
	end

	entity.pac_wearer = holder
	return holder
end

-- the runner of the proxies of a node (proxy.lua), one for all of its scripts. It is told once a frame how
-- long the frame was
function pac_part.GetRunner(entity, dt)
	local runner = entity.pac_runner

	if not runner then
		runner = import("lua/pac3/proxy.lua").New(entity, pac_part.FindWearer(entity))
		entity.pac_runner = runner
	end

	local frame = system.GetFrameNumber()

	if runner.tracked_frame ~= frame then
		runner.tracked_frame = frame
		runner:Track(dt or 1 / pac_part.FrameRate)
	end

	return runner
end

-- what a script's proxies say this frame: script.Proxies, compiled the first time
function pac_part.RunProxies(script, dt)
	local runner = pac_part.GetRunner(script.Owner, dt)
	script.compiled = script.compiled or runner:Compile(script.Proxies or {})
	return runner:Run(script.compiled)
end

-- declares the Proxies of a script that runs proxies of these kinds.
-- {Kind = what is set, Expression, Axis, Additive, ZeroEyePitch, Base = {a, b, c} or {a}}: a pac3 proxy
-- expression (one without is written out as one: its function of its input, between its Min and Max) gives up
-- to three numbers (pitch, yaw, roll or x, y, z, in Source's terms), nil leaves one as it is
-- a short line for lists that show what a script does: the first few of its items, and how many more
function pac_part.Brief(items, describe)
	local out = {}

	for i = 1, math.min(#items, 3) do
		out[i] = describe(items[i])
	end

	if #items > 3 then out[4] = (#items - 3) .. " more" end

	return table.concat(out, ", ")
end

local function describe_proxy(proxy)
	return tostring(proxy.Kind) .. (
			proxy.Axis and
			proxy.Axis ~= "" and
			(
				"." .. proxy.Axis
			)
			or
			""
		) .. " = " .. tostring(proxy.Expression)
end

function pac_part.DeclareProxies(META, kinds)
	META.Icon = META.Icon or "wave"
	META.Describe = META.Describe or
		function(self)
			return pac_part.Brief(self.Proxies or {}, describe_proxy)
		end
	META:GetSet(
		"Proxies",
		nil,
		{
			type = "table",
			shape = {
				list = {
					fields = {
						{key = "Kind", type = "enum", enums = kinds, default = kinds[1]},
						{key = "Expression", type = "string"},
						{key = "Axis", type = "string", optional = true},
						{key = "Additive", type = "boolean", optional = true},
						{key = "ZeroEyePitch", type = "boolean", optional = true},
						{key = "Base", type = "vec3"},
					},
				},
				label = function(proxy)
					return tostring(proxy.Kind) .. " = " .. tostring(proxy.Expression)
				end,
			},
		}
	)
end

return pac_part
