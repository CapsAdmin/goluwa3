local T = import("test/environment.lua")
local ffi = require("ffi")
local Mesh = import("goluwa/render/mesh.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")

-- a deduped mesh that was garbage can be handed out again by the content cache while its finalizer is queued (see
-- Mesh.__gc), everything it draws with has to still be there
T.Test("a deduped mesh taken back from the cache while it is collected keeps its uploaded index buffer", function()
	local attributes = vertex_layout.GetAttributes(0, "core")
	local vertices = ffi.new("float[?]", 64)

	for i = 0, 63 do
		vertices[i] = i * 0.37
	end

	local function create()
		return Mesh.NewDeduped(attributes, vertices, nil, nil, nil, "mesh reclaim test", "uniform")
	end

	local mesh = create()
	mesh:UploadIndices({1, 2, 3}, "uint16_t")
	local id = tostring(mesh)
	local reclaimed
	-- finalizers run newest first, so this one runs before the mesh's and asks the cache for it again
	local sentinel = newproxy(true)
	getmetatable(sentinel).__gc = function()
		reclaimed = create()
	end
	mesh, sentinel = nil, nil
	collectgarbage()
	collectgarbage()
	T(tostring(reclaimed))["=="](id)
	T(reclaimed:IsValid())["=="](true)
	T(reclaimed.index_buffer:IsValid())["=="](true)
end)
