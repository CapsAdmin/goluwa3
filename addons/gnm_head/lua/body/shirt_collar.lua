local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local sweep_cloth = import("lua/body/sweep_cloth.lua")
local min, max, floor = math.min, math.max, math.floor
local smoothstep, gradient, along, settle = sweep_cloth.Smoothstep, sweep_cloth.Gradient, sweep_cloth.Along, sweep_cloth.Settle
-- how far over what it lies on the underside is
local OVER = 0.001
-- how much fuller it is between the fold and the edge
local FULL = 0.004
-- the collar of a shirt: what is folded down over the band around the neck, which is part of the shirt (step collar). field is what
-- it lies on, fold and edge are lines of {x, y, z} from the nape to the points in front. lift is how far it stands off in
-- front, where there can be a tie under it
return function(options)
	local mesh = MeshBuilder.New()
	local field, thickness, lift = options.field, options.thickness, options.lift
	local columns = max(floor(9 * options.detail + 0.5), 4)
	local count = max(floor(44 * options.detail + 0.5), 10)
	local rows, inner = {out = {}, tile = options.tile, flip = true}, {}

	for i = 1, count do
		local t = (i - 1) / (count - 1)
		local fx, fy, fz = along(options.fold, t)
		local ex, ey, ez = along(options.edge, t)
		local front = smoothstep(0.35, 0.8, t)
		fx, fy, fz = settle(field, fx, fy, fz, OVER + thickness / 2)
		ex, ey, ez = settle(field, ex, ey, ez, OVER + thickness / 2 + lift * front)
		rows[i], rows.out[i] = {}, {}

		for j = 1, columns do
			local w = (j - 1) / (columns - 1)
			local x, y, z = fx + (ex - fx) * w, fy + (ey - fy) * w, fz + (ez - fz) * w
			local gx, gy, gz = gradient(field, x, y, z)
			local full = FULL * 4 * w * (1 - w)
			x, y, z = x + gx * full, y + gy * full, z + gz * full
			x, y, z = settle(field, x, y, z, OVER + thickness / 2 + lift * front * smoothstep(0, 0.5, w), true)

			-- the other half is a mirror image
			if i == 1 then z = 0 end

			rows[i][j], rows.out[i][j] = {x, y, z}, {gx, gy + 0.5, gz}
		end

		-- over the fold and down on the inside of the band
		local p = rows[i][1]
		local gx, _, gz = gradient(field, p[1], p[2] - 0.004, p[3])

		if i == 1 then gz = 0 end

		inner[i] = {
			{p[1] - gx * 0.0062, p[2] - 0.01, p[3] - gz * 0.0062},
			{p[1] - gx * 0.0055, p[2] - 0.002, p[3] - gz * 0.0055},
			{p[1] - gx * 0.003, p[2] + 0.0014, p[3] - gz * 0.003},
		}
	end

	sweep_cloth.Sweep(mesh, rows, inner, true, thickness)
	return mesh
end
