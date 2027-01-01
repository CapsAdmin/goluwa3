-- a table has no finalizer in lua 5.1, so one that wants it holds on to a userdata that does. The table is the environment of its
-- userdata: one metatable serves them all, where a metatable for each would be another object for the collector to go through
local rawget = rawget
local rawset = rawset
local getmetatable = getmetatable
local newproxy = newproxy
local debug = debug
local DEBUG = _G.DEBUG
local finalizer_proxy = {}
local DISABLED = {}
local prototype = newproxy(true)
debug.setfenv(prototype, DISABLED)
getmetatable(prototype).__gc = function(proxy)
	local tbl = debug.getfenv(proxy)

	if tbl == DISABLED then return end

	rawset(tbl, "__gc_proxy", nil)
	local meta = getmetatable(tbl)
	local __gc = meta and rawget(meta, "__gc")

	if not __gc then return end

	local ok, err = pcall(__gc, tbl)

	if ok then return end

	local trace = rawget(tbl, "__gc_trace")

	if trace then
		print(err)
		print(trace)
	else
		print("Error in __gc metamethod: " .. err)
	end
end

function finalizer_proxy.Add(tbl)
	local proxy = newproxy(prototype)
	debug.setfenv(proxy, tbl)
	rawset(tbl, "__gc_proxy", proxy)

	if DEBUG then rawset(tbl, "__gc_trace", debug.traceback()) end
end

function finalizer_proxy.Disable(tbl)
	debug.setfenv(rawget(tbl, "__gc_proxy"), DISABLED)
end

return finalizer_proxy
