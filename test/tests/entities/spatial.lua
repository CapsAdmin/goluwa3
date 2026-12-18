local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local objects = import("goluwa/objects/objects.lua")
local spatial = import("goluwa/entities/spatial.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Marker = objects.CreateTemplate("spatial_test_marker")
Marker.SpatialIndexed = true
Entity.RegisterComponent("spatial_test_marker", Marker:Register())

local function found(x, z, radius)
	local items, count = spatial.Gather("spatial_test_marker", x, z, radius)
	local out = {}

	for i = 1, count, 4 do
		out[items[i].Owner] = Vec3(items[i + 1], items[i + 2], items[i + 3])
	end

	return out
end

local function marker(position, parent)
	local entity = Entity.New{Parent = parent, ComponentSet = {"transform", "spatial_test_marker"}}
	entity.transform:SetPosition(position)
	return entity
end

T.Test("spatial finds an entity where it is, at any height, and again where it moved to", function()
	local entity = marker(Vec3(1000, 50, 1000))
	T(found(1003, 1000, 4)[entity])["=="](Vec3(1000, 50, 1000))
	T(found(1005, 1000, 4)[entity])["=="](nil)
	entity.transform:SetPosition(Vec3(1100, 0, 1000))
	T(found(1000, 1000, 4)[entity])["=="](nil)
	T(found(1100, 1000, 1)[entity])["=="](Vec3(1100, 0, 1000))
	entity:Remove()
end)

T.Test("spatial follows an entity whose parent moves, or that is given a new parent", function()
	local parent = Entity.New{ComponentSet = {"transform"}}
	parent.transform:SetPosition(Vec3(2000, 0, 2000))
	local child = marker(Vec3(1, 0, 0), parent)
	T(found(2001, 2000, 0.5)[child])["=="](Vec3(2001, 0, 2000))
	parent.transform:SetPosition(Vec3(2050, 0, 2000))
	parent.transform:SetPosition(Vec3(2060, 0, 2000))
	T(found(2061, 2000, 0.5)[child])["=="](Vec3(2061, 0, 2000))
	local other = Entity.New{ComponentSet = {"transform"}}
	other.transform:SetPosition(Vec3(2200, 0, 2000))
	child:SetParent(other)
	T(found(2201, 2000, 0.5)[child])["=="](Vec3(2201, 0, 2000))
	parent:Remove()
	other:Remove()
end)

T.Test("spatial forgets an entity that is removed or loses the component", function()
	local kept = marker(Vec3(3000, 0, 3000))
	local removed = marker(Vec3(3001, 0, 3000))
	local stripped = marker(Vec3(3002, 0, 3000))
	removed:Remove()
	stripped:RemoveComponent("spatial_test_marker")
	stripped.transform:SetPosition(Vec3(3003, 0, 3000))
	local near = found(3000, 3000, 10)
	T(near[kept] ~= nil)["=="](true)
	T(near[removed])["=="](nil)
	T(near[stripped])["=="](nil)
	-- a question about more cells than are filled walks the filled ones
	T(found(0, 0, math.huge)[kept] ~= nil)["=="](true)
	kept:Remove()
	stripped:Remove()
end)
