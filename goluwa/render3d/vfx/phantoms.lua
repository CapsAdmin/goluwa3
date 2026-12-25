local Vec3 = import("goluwa/structs/vec3.lua")
local event = import("goluwa/event.lua")
local render3d = import("goluwa/render3d/render3d.lua")
-- see-through bodies that glow by themselves instead of being lit, drawn by phantoms_pass.lua. Only the nearest surface
-- of each shows, and those further away are seen through the nearer ones. The visuals of one are not drawn anywhere
-- else, so they stay invisible
local phantoms = {}
phantoms.Brightness = 1
-- how much brighter and more solid the edge is than what faces the camera
phantoms.Rim = 3
phantoms.RimPower = 2
local list = {}
local drawn = {}
local NO_OFFSET = Vec3()

-- Smear is a Vec3 in the world the body is smeared along, fading out towards the end of it, as if it had been in motion.
-- Position is where it stands, needed for that
-- Offset is a Vec3 away from where the visuals are, for showing the same ones at several places
-- {Visuals = {...}, Offset = nil, Position = Vec3(), Smear = nil, Color = Color(r, g, b, alpha), Brightness = 1, Rim = 3, RimPower = 2, ExposureCompensation = 0}
function phantoms.Add(phantom)
	for _, other in ipairs(list) do
		if other == phantom then return end
	end

	list[#list + 1] = phantom
end

function phantoms.Remove(phantom)
	for i, other in ipairs(list) do
		if other == phantom then
			table.remove(list, i)
			return
		end
	end
end

function phantoms.GetAll()
	return list
end

function phantoms.IsActive()
	return list[1] ~= nil
end

local function get_distance(phantom, camera)
	local nearest = math.huge
	local offset = phantom.Offset or NO_OFFSET

	for _, visual in ipairs(phantom.Visuals) do
		if visual:IsValid() then
			local matrix = visual:GetWorldMatrix()
			local x, y, z = matrix.m30 + offset.x - camera.x,
			matrix.m31 + offset.y - camera.y,
			matrix.m32 + offset.z - camera.z
			nearest = math.min(nearest, x * x + y * y + z * z)
		end
	end

	return nearest
end

local function is_further(a, b)
	return a.Distance > b.Distance
end

-- far to near
function phantoms.GetDrawn()
	local camera = render3d.GetCamera():GetPosition()
	table.clear(drawn)

	for i, phantom in ipairs(list) do
		phantom.Distance = get_distance(phantom, camera)
		drawn[i] = phantom
	end

	table.sort(drawn, is_further)
	return drawn
end

event.AddListener("PreDraw3DTranslucent", "phantoms", function()
	local camera = render3d.GetCamera():GetPosition()

	for _, phantom in ipairs(list) do
		local distance = math.sqrt(get_distance(phantom, camera))

		if distance < math.huge then
			render3d.ExtendTranslucentDepthRange(distance, distance)
		end
	end
end)

return phantoms
