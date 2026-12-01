local Vec3 = import("goluwa/structs/vec3.lua")
local props = import("lua/props/props.lua")
local gallery = import("lua/examples/gallery.lua")
local common = {}

function common.Place(seg, name, config, position, yaw)
	local path = props.RegisterModel("models/props/signs/" .. seg.name .. "_" .. name .. ".lua", "sign", config)
	local ent = seg:Entity(name, position)
	ent.transform:SetRotation(QuatDeg3(0, yaw or 0, 0))
	ent:AddComponent("visual"):SetModelPath(path)
	return ent
end

function common.MarbleVeins(seed, width, height, color)
	local rng = props.Random.New(seed)
	local layers = {}
	local hw, hh = width / 2, height / 2

	for vein = 1, 9 do
		local x, y = rng:Range(-hw, hw), rng:Range(-hh, hh)
		local angle = rng:Range(-0.9, -0.3) + (rng:Next() < 0.5 and math.pi or 0)
		local points = {x, y}

		for _ = 1, rng:Int(25, 70) do
			angle = angle + rng:Range(-0.35, 0.35)
			x, y = x + math.cos(angle) * 0.04, y + math.sin(angle) * 0.04

			if math.abs(x) > hw or math.abs(y) > hh then break end

			points[#points + 1], points[#points + 2] = x, y
		end

		if #points >= 6 then
			layers[#layers + 1] = {
				shape = "line",
				points = points,
				width = rng:Range(0.002, 0.007),
				color = color,
				opacity = rng:Range(0.25, 0.6),
			}
		end
	end

	return layers
end

function common.Facade(seg, material)
	local plaster = props.GetMaterial(material, 0.6)
	local grey = gallery.materials.grey
	seg:Box("pier_left", Vec3(-2.6, 1.4, -2.1), Vec3(0.8, 2.8, 0.4), plaster)
	seg:Box("pier_right", Vec3(2.6, 1.4, -2.1), Vec3(0.8, 2.8, 0.4), plaster)
	seg:Box("upper", Vec3(0, 4.7, -2.1), Vec3(6, 3.8, 0.4), plaster)
	seg:Box("inside", Vec3(0, 1.4, -3.6), Vec3(4.4, 2.8, 0.2), grey)
	seg:Box("floor_inside", Vec3(0, 0.05, -2.8), Vec3(4.4, 0.1, 1.6), grey)
end

function common.Wall(seg, width, height, position)
	return seg:Box(
		"wall",
		position + Vec3(0, height / 2, -0.1),
		Vec3(width, height, 0.2),
		props.GetMaterial("plaster_cream", 0.5)
	)
end

return common
