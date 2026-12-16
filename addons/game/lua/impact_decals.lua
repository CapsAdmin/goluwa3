local vfs = import("goluwa/vfs.lua")
local Material = import("goluwa/render3d/material/material.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local impact_decals = {}
local SETS = {
	concrete = {"concrete/shot", 5},
	metal = {"metal/shot", 5},
	wood = {"wood/shot", 5},
	glass = {"glass/shot", 5},
	flesh = {"flesh/blood", 5},
	blood = {"blood", 6},
}
local SURFACES = {
	{"glass", "glass"},
	{"flesh", "flesh"},
	{"metal", "metal"},
	{"chain", "metal"},
	{"ladder", "metal"},
	{"wood", "wood"},
}
-- metres across when the game has no decal of its own, or its texture has not loaded yet
local DEFAULT_SIZE = 0.16
local UNIT = 0.0254
local materials = {}
local fallback

function impact_decals.GetKind(surface)
	for _, info in ipairs(SURFACES) do
		if surface:find(info[1], 1, true) then return info[2] end
	end

	return "concrete"
end

-- every material of a kind is loaded together, so a later hit does not wait for its texture
local function load_set(kind)
	local set = materials[kind]

	if set then return set end

	set = {}
	local info = SETS[kind]

	for i = 1, info[2] do
		local path = "materials/decals/" .. info[1] .. i .. ".vmt"

		if vfs.IsFile(path) then
			local slots, material = Material.GetOverrideFromPath(path)
			set[#set + 1] = slots and slots[0] or material
		end
	end

	-- not kept while empty, the game holding them may be mounted later
	if set[1] then materials[kind] = set end

	return set
end

-- a material and its size in metres for a hit on a kind of surface
function impact_decals.Get(kind)
	local set = load_set(kind)

	if set[1] then
		local material = set[math.random(#set)]
		local texture = material:GetAlbedoTexture()

		if material.vmt and texture and texture:IsReady() then
			return material, texture:GetWidth() * (material.vmt.decalscale or 0.1) * UNIT
		end

		return material, DEFAULT_SIZE
	end

	if not fallback then
		fallback = Material.New()
		fallback:SetAlbedoTexture(vfx.GetTexture("bullet_hole"))
		fallback:SetRoughnessMultiplier(1)
		fallback:SetMetallicMultiplier(0)
	end

	return fallback, DEFAULT_SIZE * 0.6
end

return impact_decals
