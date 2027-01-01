local finalizer_proxy = import("goluwa/table/finalizer_proxy.lua")
local rawget = rawget
local setmetatable = setmetatable

local function setmetatable_with_gc(tbl, meta)
	if meta and rawget(meta, "__gc") and not rawget(tbl, "__gc_proxy") then
		finalizer_proxy.Add(tbl)
	end

	return setmetatable(tbl, meta)
end

return setmetatable_with_gc
