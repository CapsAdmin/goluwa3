local Vec3 = import("goluwa/structs/vec3.lua")
local props = import("lua/props/props.lua")
local house_dressing = {}
local RAILING_SEGMENT = 1.1
local DOORS = {
	"door_bars_inox",
	"door_bars_painted",
	"door_shutter",
	"door_shutter_half",
	"door_scissor",
	"door_glass",
}

-- builds a tube house and places the props its anchors ask for; `place(category, preset, lx, y, lz, yaw, config)` puts one
-- prop in the house's local frame (y above the sidewalk, nil to stand it on the ground) and returns its entity; returns the house's anchors
function house_dressing.Dress(config, place, rng)
	local attach = props.Build("tube_house", config).anchors
	local layout = attach.layout

	for _, spot in ipairs(attach.entrance) do
		if spot[5] == "gap" then
			place(
				"street",
				"ramp_house",
				spot[1],
				nil,
				spot[6],
				0,
				{width = spot[2], depth = spot[3], height = spot[4]}
			)
		elseif rng:Next() < 0.65 then
			local kind = rng:Choose{"plank", "grate"}
			place(
				"street",
				"step_ramp_" .. kind,
				spot[1],
				nil,
				spot[6],
				rng:Range(-4, 4),
				{kind = kind, width = spot[2], run = spot[3], rise = spot[4]}
			)
		end
	end

	place(
		"building",
		rng:Choose(DOORS),
		0,
		layout.plinth,
		0.05,
		0,
		{width = layout.inner, height = layout.opening - layout.plinth}
	)

	for _, run in ipairs(attach.railings) do
		local dx, dz = run[3] - run[1], run[4] - run[2]
		local length = math.sqrt(dx * dx + dz * dz)
		local count = math.max(1, math.floor(length / RAILING_SEGMENT + 0.5))
		local yaw = math.deg(math.atan2(-dz, dx))

		for i = 0, count - 1 do
			local t = (i + 0.5) / count
			place(
				"building",
				"railing_segment",
				run[1] + dx * t,
				run[5],
				run[2] + dz * t,
				yaw,
				{kind = run[6], material = run[7], length = RAILING_SEGMENT}
			).transform:SetScale(Vec3(length / count / RAILING_SEGMENT, 1, 1))
		end
	end

	for _, louver in ipairs(attach.louvers) do
		place(
			"building",
			"louver_panel",
			louver.x,
			louver.y,
			louver.z,
			0,
			{
				count = louver.count,
				spacing = louver.spacing,
				slat = louver.slat,
				depth = louver.depth,
				material = louver.material,
			}
		).transform:SetScale(Vec3(louver.width, 1, 1))
	end

	for _, sheet in ipairs(attach.sheets) do
		place(
			"building",
			"corrugated_sheet",
			sheet.x,
			sheet.y,
			sheet.z,
			0,
			{
				width = sheet.width,
				length = sheet.length,
				rise = sheet.rise,
				material = sheet.material,
			}
		)
	end

	for _, ledge in ipairs(attach.ledges) do
		if rng:Next() < 0.55 then
			for i = 1, rng:Next() < 0.3 and 2 or 1 do
				place(
					"building",
					rng:Choose{"ac_unit", "ac_unit", "ac_unit_old"},
					ledge[1] - (i - 1) * (ledge[1] > 0 and 0.85 or -0.85),
					ledge[2],
					ledge[3],
					0
				)
			end
		end
	end

	if rng:Next() < 0.7 and attach.roof.z1 > attach.roof.z0 then
		place(
			"building",
			rng:Choose{"water_tank", "water_tank", "water_tank_upright"},
			rng:Range(-0.4, 0.4),
			attach.roof.y,
			rng:Range(attach.roof.z0, attach.roof.z1),
			90
		)
	end

	if rng:Next() < 0.4 then
		place("building", "drain_pipe", 0, 0, 0, 0, {points = rng:Choose(attach.pipes)})
	end

	return attach
end

return house_dressing
