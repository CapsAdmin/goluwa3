local event = import("goluwa/event.lua")
local objects = import("goluwa/objects/objects.lua")
local remote = import("goluwa/physics/remote.lua")
local wire = import("goluwa/physics/wire.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local constraints = {}
local proxies = {}
local tracked = {}
local next_handle = 0
local Distance = import("goluwa/physics/constraints/distance.lua")
local Hinge = import("goluwa/physics/constraints/hinge.lua")
local CLASSES = {
	Weld = import("goluwa/physics/constraints/weld.lua"),
	BallSocket = import("goluwa/physics/constraints/ball_socket.lua"),
	Ragdoll = import("goluwa/physics/constraints/ragdoll.lua"),
	Hinge = Hinge,
	Motor = Hinge,
	Slider = import("goluwa/physics/constraints/slider.lua"),
	KeepUpright = import("goluwa/physics/constraints/keep_upright.lua"),
	NoCollide = import("goluwa/physics/constraints/no_collide.lua"),
	Pulley = import("goluwa/physics/constraints/pulley.lua"),
	Wheel = import("goluwa/physics/constraints/wheel.lua"),
	Rod = Distance,
	Rope = Distance,
	Spring = Distance,
	Hydraulic = Distance,
	Winch = Distance,
	Muscle = Distance,
}

function wire.ResolveConstraint(handle)
	return proxies[handle]
end

local Proxy = {}
local forwarders = {}

local function unpack_results(results)
	results = wire.Unpack(results)
	return unpack(results, 1, results.n)
end

local function get_forwarder(key)
	local forwarder = forwarders[key]

	if not forwarder then
		forwarder = function(self, ...)
			return unpack_results(
				remote.Query(
					"constraint_call",
					rawget(self, "ConstraintHandle"),
					key,
					wire.Pack{n = select("#", ...), ...}
				)
			)
		end
		forwarders[key] = forwarder
	end

	return forwarder
end

local function untrack(proxy)
	for i = 1, #tracked do
		if tracked[i] == proxy then
			table.remove(tracked, i)

			break
		end
	end

	proxies[rawget(proxy, "ConstraintHandle")] = nil
	rawset(proxy, "Removed", true)
	local body_0, body_1 = rawget(proxy, "Body0"), rawget(proxy, "Body1")

	if rawget(proxy, "IgnoringCollision") then
		RigidBody.RestoreCollisionWith(body_0, body_1)
	end
end

local LOCAL = {}

function LOCAL:IsValid()
	return not rawget(self, "Removed")
end

function LOCAL:Remove()
	if rawget(self, "Removed") then return end

	remote.Send("constraint_remove", rawget(self, "ConstraintHandle"))
	untrack(self)
end

-- snake_case keys are fields the game keeps on the constraint for itself, PascalCase ones belong to the physics constraint
function Proxy:__index(key)
	local method = LOCAL[key]

	if method then return method end

	if key:find("^%l") then return nil end

	if type(objects.GetRegistered(rawget(self, "Class").Type)[key]) == "function" then
		return get_forwarder(key)
	end

	return wire.Unpack(remote.Query("constraint_get", rawget(self, "ConstraintHandle"), key))
end

function Proxy:__newindex(key, value)
	if key:find("^%l") then
		rawset(self, key, value)
		return
	end

	remote.Send("constraint_set", rawget(self, "ConstraintHandle"), key, wire.Pack(value))
end

function Proxy:__tostring()
	return string.format(
		"constraint_proxy[%s][%d]",
		rawget(self, "Kind"),
		rawget(self, "ConstraintHandle")
	)
end

local function create(kind, ...)
	next_handle = next_handle + 1
	local body_0, body_1 = ...

	if not (body_1 and body_1.Type == "rigid_body") then body_1 = nil end

	local proxy = setmetatable(
		{
			ConstraintHandle = next_handle,
			Kind = kind,
			Class = CLASSES[kind],
			Body0 = body_0,
			Body1 = body_1,
		},
		Proxy
	)
	proxies[next_handle] = proxy
	tracked[#tracked + 1] = proxy
	remote.Send("constraint_create", next_handle, kind, wire.Pack{n = select("#", ...), ...})

	if body_0 and body_1 and not proxy.CollideConnected then
		RigidBody.IgnoreCollisionWith(body_0, body_1)
		rawset(proxy, "IgnoringCollision", true)
	end

	return proxy
end

for kind in pairs(CLASSES) do
	constraints[kind] = function(...)
		return create(kind, ...)
	end
end

function constraints.GetConstraints()
	return tracked
end

function constraints.RemoveAllConstraints()
	remote.Send("constraint_remove_all")

	for i = #tracked, 1, -1 do
		untrack(tracked[i])
	end
end

-- the physics state drops a removed body's constraints and says so a step later, when the body may be NULL already
function constraints.OnBodyRemoved(body)
	for i = #tracked, 1, -1 do
		local proxy = tracked[i]

		if rawget(proxy, "Body0") == body or rawget(proxy, "Body1") == body then
			untrack(proxy)
		end
	end
end

function constraints.OnRemoved(handle)
	local proxy = proxies[handle]

	if proxy then untrack(proxy) end
end

function constraints.OnBroken(handle)
	local proxy = proxies[handle]

	if not proxy then return end

	event.Call("PhysicsConstraintBroken", proxy)
	untrack(proxy)
end

return constraints
