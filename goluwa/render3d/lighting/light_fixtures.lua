local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local Light = import("goluwa/entities/components/light.lua")
local Visual = import("goluwa/entities/components/visual.lua")
local materials = import("goluwa/render3d/scene/materials.lua")
local ies = import("goluwa/render3d/lighting/ies.lua")
local physics = import("goluwa/physics.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local light_fixtures = {}
light_fixtures.WELD_DISTANCE = 0.01
light_fixtures.MERGE_GAP = 0.3
light_fixtures.FIXTURE_DISTANCE = 1.5
light_fixtures.ASSOCIATE_SHARE = 0.15
light_fixtures.BODY_SIZE = 4
light_fixtures.BODY_SLACK = 2
light_fixtures.CALIBRATION_RAYS = 64
light_fixtures.PROFILE_STEP = 5
light_fixtures.HOUSING_SAMPLES = 8
light_fixtures.SURFACE_OFFSET = 0.02
light_fixtures.state = nil

local function luminance(r, g, b)
	return 0.2126 * r + 0.7152 * g + 0.0722 * b
end

local function aabb_distance(aabb, p)
	local dx = math.max(aabb.min.x - p.x, 0, p.x - aabb.max.x)
	local dy = math.max(aabb.min.y - p.y, 0, p.y - aabb.max.y)
	local dz = math.max(aabb.min.z - p.z, 0, p.z - aabb.max.z)
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- connected pieces of emissive surface in world space: {material, triangles = {a, b, c, normal, area, centroid}, area,
-- center, normal (unit area weighted), flatness (|sum of area normals| / area), axis (longest direction across the
-- normal), length, width, aabb, luminance, color}
function light_fixtures.FindEmitters()
	local patches = {}

	for _, visual in ipairs(Visual.Instances) do
		for _, entry in ipairs(visual.RenderEntries or {}) do
			local material = visual:GetResolvedMaterial(entry)
			local r, g, b = materials.GetEmissive(material)
			local packed = entry.polygon3d and entry.polygon3d.packed

			if r + g + b > 0 and packed and visual.Visible ~= false then
				local matrix = entry.transform:GetWorldMatrix()
				local vertices, indices = packed.vertices, packed.indices
				local count = indices and packed.index_count or packed.vertex_count
				local roots, keys = {}, {}

				local function find(i)
					while roots[i] ~= i do
						roots[i] = roots[roots[i]]
						i = roots[i]
					end

					return i
				end

				local triangles = {}

				for t = 0, count / 3 - 1 do
					local corners = {}
					local nx, ny, nz = 0, 0, 0

					for k = 0, 2 do
						local index = indices and indices[t * 3 + k] or t * 3 + k
						local v = vertices[index]
						local x, y, z = matrix:TransformVectorUnpacked(v.position[0], v.position[1], v.position[2])
						local ex, ey, ez = matrix:TransformVectorUnpacked(v.position[0] + v.normal[0], v.position[1] + v.normal[1], v.position[2] + v.normal[2])
						nx, ny, nz = nx + ex - x, ny + ey - y, nz + ez - z
						corners[k + 1] = Vec3(x, y, z)
					end

					local a, b2, c = corners[1], corners[2], corners[3]
					local normal = (b2 - a):GetCross(c - a)
					local area = normal:GetLength() * 0.5

					if area > 0 then
						normal = normal / (area * 2)

						if normal.x * nx + normal.y * ny + normal.z * nz < 0 then normal = -normal end

						local triangle = {a, b2, c, normal = normal, area = area, centroid = (a + b2 + c) / 3}
						triangles[#triangles + 1] = triangle
						local id = #triangles
						roots[id] = id

						for _, corner in ipairs(corners) do
							local key = string.format(
								"%d:%d:%d",
								math.floor(corner.x / light_fixtures.WELD_DISTANCE + 0.5),
								math.floor(corner.y / light_fixtures.WELD_DISTANCE + 0.5),
								math.floor(corner.z / light_fixtures.WELD_DISTANCE + 0.5)
							)

							if keys[key] then
								roots[find(id)] = find(keys[key])
							else
								keys[key] = id
							end
						end
					end
				end

				local groups = {}

				for id, triangle in ipairs(triangles) do
					local root = find(id)
					groups[root] = groups[root] or
						{
							material = material,
							materials = {[material] = true},
							bodies = {visual:GetWorldAABB()},
							triangles = {},
							color = {r, g, b},
						}
					table.insert(groups[root].triangles, triangle)
				end

				for _, group in pairs(groups) do
					patches[#patches + 1] = group
				end
			end
		end
	end

	local function bounds(patch)
		local min, max = Vec3(math.huge, math.huge, math.huge), Vec3(-math.huge, -math.huge, -math.huge)

		for _, triangle in ipairs(patch.triangles) do
			for k = 1, 3 do
				local p = triangle[k]
				min.x, min.y, min.z = math.min(min.x, p.x), math.min(min.y, p.y), math.min(min.z, p.z)
				max.x, max.y, max.z = math.max(max.x, p.x), math.max(max.y, p.y), math.max(max.z, p.z)
			end
		end

		patch.aabb = {min = min, max = max}
	end

	for _, patch in ipairs(patches) do
		bounds(patch)
	end

	-- pieces of one lamp that do not share vertices (separate quads of a strip, a bulb in a frame)
	local merged = true

	while merged do
		merged = false

		for i = #patches, 1, -1 do
			for j = i - 1, 1, -1 do
				local a, b = patches[i], patches[j]

				if
					a.material:GetName() == b.material:GetName() and
					a.aabb.min.x <= b.aabb.max.x + light_fixtures.MERGE_GAP and
					b.aabb.min.x <= a.aabb.max.x + light_fixtures.MERGE_GAP and
					a.aabb.min.y <= b.aabb.max.y + light_fixtures.MERGE_GAP and
					b.aabb.min.y <= a.aabb.max.y + light_fixtures.MERGE_GAP and
					a.aabb.min.z <= b.aabb.max.z + light_fixtures.MERGE_GAP and
					b.aabb.min.z <= a.aabb.max.z + light_fixtures.MERGE_GAP
				then
					for _, triangle in ipairs(a.triangles) do
						table.insert(b.triangles, triangle)
					end

					for material in pairs(a.materials) do
						b.materials[material] = true
					end

					for _, body in ipairs(a.bodies) do
						table.insert(b.bodies, body)
					end

					bounds(b)
					table.remove(patches, i)
					merged = true

					break
				end
			end
		end
	end

	for _, patch in ipairs(patches) do
		local area, center, normal_sum = 0, Vec3(0, 0, 0), Vec3(0, 0, 0)

		for _, triangle in ipairs(patch.triangles) do
			area = area + triangle.area
			center = center + triangle.centroid * triangle.area
			normal_sum = normal_sum + triangle.normal * triangle.area
		end

		center = center / area
		local flatness = normal_sum:GetLength() / area
		local normal = flatness > 1e-3 and normal_sum:GetNormalized() or Vec3(0, -1, 0)
		-- the longest direction across the normal, by power iteration on the area weighted covariance
		local axis = math.abs(normal.y) < 0.9 and Vec3(0, 1, 0) or Vec3(1, 0, 0)

		for _ = 1, 16 do
			local next_axis = Vec3(0, 0, 0)

			for _, triangle in ipairs(patch.triangles) do
				for k = 1, 3 do
					local d = triangle[k] - center
					d = d - normal * d:GetDot(normal)
					next_axis = next_axis + d * (d:GetDot(axis) * triangle.area)
				end
			end

			if next_axis:GetLength() < 1e-9 then break end

			axis = next_axis:GetNormalized()
		end

		axis = (axis - normal * axis:GetDot(normal)):GetNormalized()
		local side = axis:GetCross(normal)
		local min_a, max_a, min_s, max_s, front = math.huge, -math.huge, math.huge, -math.huge, -math.huge

		for _, triangle in ipairs(patch.triangles) do
			for k = 1, 3 do
				local d = triangle[k] - center
				min_a, max_a = math.min(min_a, d:GetDot(axis)), math.max(max_a, d:GetDot(axis))
				min_s, max_s = math.min(min_s, d:GetDot(side)), math.max(max_s, d:GetDot(side))
				front = math.max(front, d:GetDot(normal))
			end
		end

		patch.area = area
		patch.center = center
		-- where its light leaves it: past the front of the surface along its normal (the opening of a lamp shade)
		patch.front = center + normal * (front + light_fixtures.SURFACE_OFFSET)
		patch.normal = normal
		patch.flatness = flatness
		patch.axis = axis
		patch.length = max_a - min_a
		patch.width = max_s - min_s
		patch.luminance = luminance(patch.color[1], patch.color[2], patch.color[3])
	end

	return patches
end

local function is_visible(from, to, slack)
	local delta = to - from
	local distance = delta:GetLength()

	if distance < 1e-4 then return true end

	local hit = physics.RayCast(from, delta / distance, distance)
	return not hit or hit.distance >= distance - slack
end

-- nothing but the lamp's own body is between a point and the middle of a lamp: the mesh it is part of when that is
-- lamp sized, else what is within half its size of it
local function reaches_lamp(position, patch)
	local delta = patch.center - position
	local distance = delta:GetLength()
	local hit = distance > 1e-4 and physics.RayCast(position, delta / distance, distance)

	if not hit then return true end

	local size = math.max(patch.length, patch.width)

	for _, body in ipairs(patch.bodies) do
		if
			math.max(body.max_x - body.min_x, body.max_y - body.min_y, body.max_z - body.min_z) <= size * light_fixtures.BODY_SIZE + light_fixtures.BODY_SLACK and
			hit.position.x >= body.min_x - 0.05 and
			hit.position.x <= body.max_x + 0.05 and
			hit.position.y >= body.min_y - 0.05 and
			hit.position.y <= body.max_y + 0.05 and
			hit.position.z >= body.min_z - 0.05 and
			hit.position.z <= body.max_z + 0.05
		then
			return true
		end
	end

	return aabb_distance(patch.aabb, hit.position) <= size * 0.5 + 0.05
end

local function largest_triangles(patch)
	if not patch.largest then
		local sorted = table.copy(patch.triangles)

		table.sort(sorted, function(a, b)
			return a.area > b.area
		end)

		patch.largest = {}

		for i = 1, math.min(#sorted, light_fixtures.HOUSING_SAMPLES) do
			patch.largest[i] = sorted[i]
		end
	end

	return patch.largest
end

-- a point sees a patch when it sees the front of one of its largest triangles
local function sees_patch(position, patch)
	for _, triangle in ipairs(largest_triangles(patch)) do
		local point = triangle.centroid + triangle.normal * light_fixtures.SURFACE_OFFSET

		if
			(
				position - point
			):GetDot(triangle.normal) > 0 and
			is_visible(position, point, 0.05)
		then
			return true
		end
	end

	return false
end

-- intensity toward dir relative to the other directions of the same patch, from the projected area of its triangles
-- that is not blocked by the geometry around it
local function patch_intensity(patch, dir, housing)
	local sum = 0

	for i, triangle in ipairs(patch.triangles) do
		local facing = triangle.normal:GetDot(dir)

		if facing > 0 then sum = sum + triangle.area * facing end
	end

	if sum <= 0 or not housing then return sum end

	local blocked, tested = 0, 0
	local reach = math.max(patch.length, patch.width, 0.25) * 2

	for _, triangle in ipairs(housing) do
		if triangle.normal:GetDot(dir) > 0 then
			tested = tested + 1
			local origin = triangle.centroid + triangle.normal * light_fixtures.SURFACE_OFFSET

			if physics.RayCast(origin, dir, reach) then blocked = blocked + 1 end
		end
	end

	return tested > 0 and sum * (1 - blocked / tested) or sum
end

-- an ies profile of the patch as seen from far away, in the frame of a light whose forward is the patch normal and
-- whose up is its axis
function light_fixtures.BuildProfile(patch, name, housing_rays)
	local step = light_fixtures.PROFILE_STEP
	local housing

	if housing_rays then housing = largest_triangles(patch) end

	local forward, up = patch.normal, patch.axis
	local right = up:GetCross(forward)
	local vertical, horizontal, candela = {}, {}, {}

	for gamma = 0, 180, step do
		vertical[#vertical + 1] = gamma
	end

	for c = 0, 360, step * 2 do
		horizontal[#horizontal + 1] = c
	end

	local peak = 0

	for h, c in ipairs(horizontal) do
		local row = {}
		local cr, sr = math.cos(math.rad(c)), math.sin(math.rad(c))

		for v, gamma in ipairs(vertical) do
			local cg, sg = math.cos(math.rad(gamma)), math.sin(math.rad(gamma))
			local dir = forward * cg + (up * cr + right * sr) * sg
			row[v] = patch_intensity(patch, dir, housing)
			peak = math.max(peak, row[v])
		end

		candela[h] = row
	end

	if peak <= 0 then return nil end

	return ies.Define(
		name,
		{
			vertical = vertical,
			horizontal = horizontal,
			candela = candela,
			units = 2,
			width = 0,
			length = 0,
		}
	)
end

-- every visible point light with light as fixture (a lamp near it: within FIXTURE_DISTANCE or ASSOCIATE_SHARE of its
-- range, in sight whichever way the lamp faces; UE2 placed a lamp's light beside it, above it or in front of it), fill
-- (lamps it can see in its range face it) or other; targets are the lamps its light comes from (every lamp about as
-- near as the nearest, the heads of one lamp post)
function light_fixtures.Classify(patches)
	local out = {}

	for _, light in ipairs(Light.GetInstances()) do
		if light.Type == "light_point" and light.Lumen > 0 then
			local position = light.Owner.transform:GetWorldPosition()
			local range = light:GetEffectiveRange()
			local reach = math.max(light_fixtures.FIXTURE_DISTANCE, range * light_fixtures.ASSOCIATE_SHARE)
			local near, nearest_distance = {}, math.huge
			local seen = {}

			for _, patch in ipairs(patches) do
				local distance = aabb_distance(patch.aabb, position)

				if distance < range and sees_patch(position, patch) then
					seen[#seen + 1] = patch
				end

				if distance < reach and reaches_lamp(position, patch) then
					near[#near + 1] = {patch, distance}
					nearest_distance = math.min(nearest_distance, distance)
				end
			end

			local kind, targets = "other", {}

			if near[1] then
				kind = "fixture"

				for _, candidate in ipairs(near) do
					if candidate[2] <= nearest_distance * 1.5 + 0.5 then
						targets[#targets + 1] = candidate[1]
					end
				end
			elseif seen[1] then
				kind, targets = "fill", seen
			end

			out[#out + 1] = {
				light = light,
				position = position,
				range = range,
				kind = kind,
				nearest_distance = nearest_distance,
				targets = targets,
				seen = seen,
			}
		end
	end

	return out
end

local function fibonacci_direction(i, n)
	local y = 1 - (i + 0.5) / n * 2
	local r = math.sqrt(1 - y * y)
	local phi = i * 2.399963229728653
	return Vec3(math.cos(phi) * r, y, math.sin(phi) * r)
end

-- where the engine fades out a light that only has lumens set (no Range): its intensity's CUTOFF_CONTRAST, which
-- comes before the illuminance cut for the flux of any lamp
local function auto_range(source_radius)
	return math.min(
		math.sqrt((source_radius ^ 2 + 1) / Light.CUTOFF_CONTRAST - source_radius ^ 2),
		Light.MAX_EFFECTIVE_RANGE
	)
end

local function window(distance, range)
	local ratio = distance / range
	local w = math.clamp(1 - ratio ^ 4, 0, 1)
	return w * w
end

-- the illuminance an existing light gives a surface d away at this cosine, through its own falloff (Source lights
-- have constant and linear terms, so their lumens alone say little)
local function old_illuminance(entry, d, cosine)
	local light = entry.light
	return light.Lumen / light:GetEmissionSolidAngle() * window(d, entry.range) / math.max(
			light.SourceRadius ^ 2 + light.ConstantFalloff + d * (
					light.LinearFalloff + d * light.QuadraticFalloff
				),
			0.0025
		) * cosine
end

-- the flux of a plain inverse square light at an existing light's place that lights the surfaces around it the same,
-- what lights with other falloffs are compared by
local function equivalent_flux(entry)
	if not entry.equivalent then
		local on, nn = 0, 0

		for i = 0, light_fixtures.CALIBRATION_RAYS - 1 do
			local dir = fibonacci_direction(i, light_fixtures.CALIBRATION_RAYS)
			local hit = physics.RayCast(entry.position, dir, entry.range)

			if hit then
				local cosine = math.abs(hit.normal:GetDot(dir))
				local unit = cosine / (4 * math.pi) / (hit.distance ^ 2 + entry.light.SourceRadius ^ 2)
				on = on + old_illuminance(entry, hit.distance, cosine) * unit
				nn = nn + unit * unit
			end
		end

		entry.equivalent = nn > 0 and on / nn or entry.light.Lumen
	end

	return entry.equivalent
end

-- the flux for lights at the emitters (sharing it by shares) that gives the surfaces the old lights of a group reached
-- the light they gave them together, in the least squares sense (lights on two sides of a lamp post each light their
-- side, fitted apart each would claim the whole lamp): surfaces only the old light reaches (the wall a lamp is set in)
-- do not inflate it
local function calibrate(group, lights, shares)
	local old_new, new_new, old_total, old_reached = 0, 0, 0, 0

	for _, source in ipairs(group) do
		for i = 0, light_fixtures.CALIBRATION_RAYS - 1 do
			local dir = fibonacci_direction(i, light_fixtures.CALIBRATION_RAYS)
			local hit = physics.RayCast(source.position, dir, source.range)

			if hit then
				local p, n = hit.position, hit.normal

				if n:GetDot(dir) > 0 then n = -n end

				local old = 0

				for _, entry in ipairs(group) do
					local to = p - entry.position
					local d = to:GetLength()

					if
						d > 1e-3 and
						d < entry.range and
						(
							entry == source or
							is_visible(entry.position, p + n * light_fixtures.SURFACE_OFFSET, 0.05)
						)
					then
						old = old + old_illuminance(entry, d, math.max(0, -n:GetDot(to / d)))
					end
				end

				local new_sum = 0

				for k, new in ipairs(lights) do
					for _, position in ipairs(new.positions) do
						local to = p - position
						local d = to:GetLength()

						if d > 1e-3 and d < new.reach then
							local ndir = to / d
							local cosine = math.max(0, -n:GetDot(ndir))

							if
								cosine > 0 and
								is_visible(p + n * light_fixtures.SURFACE_OFFSET, position, new.slack)
							then
								local gamma = math.deg(math.acos(math.clamp(ndir:GetDot(new.forward), -1, 1)))
								local c = math.deg(math.atan2(ndir:GetDot(new.right), ndir:GetDot(new.up)))
								local shape = new.profile and new.profile:Sample(gamma, c) or 1
								new_sum = new_sum + shares[k] / #new.positions * shape / new.solid_angle * window(d, new.reach) / (
										d * d + new.source_radius ^ 2
									) * cosine
							end
						end
					end
				end

				old_new = old_new + old * new_sum
				new_new = new_new + new_sum * new_sum
				old_total = old_total + old

				if new_sum > 0 then old_reached = old_reached + old end
			end
		end
	end

	if new_new <= 0 or old_total <= 0 then return nil end

	return old_new / new_new, old_reached / old_total
end

-- a light position that geometry around it (a pole a lamp sits on, the lamp's housing) hides from most of the
-- directions it emits into
local function is_enclosed(target, position)
	local blocked, tested = 0, 0

	for i = 0, light_fixtures.ENCLOSED_RAYS - 1 do
		local dir = fibonacci_direction(i, light_fixtures.ENCLOSED_RAYS)
		local gamma = math.deg(math.acos(math.clamp(dir:GetDot(target.forward), -1, 1)))
		local c = math.deg(math.atan2(dir:GetDot(target.right), dir:GetDot(target.up)))

		if not target.profile or target.profile:Sample(gamma, c) > 0.2 then
			tested = tested + 1

			if physics.RayCast(position, dir, light_fixtures.ENCLOSED_DISTANCE) then
				blocked = blocked + 1
			end
		end
	end

	return tested > 0 and blocked > tested * 0.5
end

-- the points on a lamp's front, one per sector around its middle: a ring of light (a lamp shade around a pole) lit
-- from where it glows
local function ring_positions(patch)
	local side = patch.axis:GetCross(patch.normal)
	local sectors = {}

	for _, triangle in ipairs(patch.triangles) do
		local d = triangle.centroid - patch.center
		local angle = math.atan2(d:GetDot(side), d:GetDot(patch.axis))
		local k = math.floor((angle + math.pi) / (2 * math.pi) * light_fixtures.RING_SECTORS) % light_fixtures.RING_SECTORS + 1
		sectors[k] = sectors[k] or {sum = Vec3(0, 0, 0), area = 0}
		sectors[k].sum = sectors[k].sum + triangle.centroid * triangle.area
		sectors[k].area = sectors[k].area + triangle.area
	end

	local out = {}

	for _, sector in pairs(sectors) do
		local c = sector.sum / sector.area
		out[#out + 1] = c + patch.normal * (patch.front - c):GetDot(patch.normal)
	end

	return out
end

local function is_not_sky(owner)
	return not owner.rigid_body:GetSky()
end

-- the share of the directions above a point that reach the sky (nothing, or collision that is the sky's)
local function sky_share(position)
	local open, count = 0, 0

	for i = 0, light_fixtures.SKY_RAYS - 1 do
		local dir = fibonacci_direction(i, light_fixtures.SKY_RAYS)

		if dir.y > 0 then
			count = count + 1

			if not physics.RayCast(position, dir, light_fixtures.SKY_DISTANCE, nil, is_not_sky) then
				open = open + 1
			end
		end
	end

	return count > 0 and open / count or 0
end

-- moves the light of every fixture and fill light onto the emitters it comes from, as lights on the emitters with
-- their shape, fitted to the light the old one gave the surfaces around it; a light that would need more than
-- MAX_BOOST times what its emitters can give at their luminance is ambient fill and stays. Materials whose emitters
-- have lights stop emitting into the scene (the lights do it).
light_fixtures.MAX_BOOST = 8
light_fixtures.MAX_GAIN = 4
light_fixtures.SKY_RAYS = 64
light_fixtures.SKY_DISTANCE = 500
light_fixtures.MIN_SKY_SHARE = 0.5
light_fixtures.ENCLOSED_RAYS = 32
light_fixtures.ENCLOSED_DISTANCE = 0.5
light_fixtures.RING_SECTORS = 4

function light_fixtures.Apply(options)
	options = options or {}
	light_fixtures.Revert()
	local patches = light_fixtures.FindEmitters()
	local entries = light_fixtures.Classify(patches)
	local state = {created = {}, hidden = {}, emits = {}, report = {}}
	light_fixtures.state = state
	local folder = Entity.New{Name = "light_fixtures"}
	folder:AddComponent("transform")
	state.folder = folder
	local per_patch = {}
	-- patches of one shape (the same lamp mesh) share the profile measured at the first
	local profiles = {}

	local function patch_light(patch)
		if per_patch[patch] then return per_patch[patch] end

		local name = string.format(
			"light_fixtures:%s:%d:%.2f:%.2f:%.2f:%.2f",
			patch.material:GetName(),
			#patch.triangles,
			patch.area,
			patch.length,
			patch.width,
			patch.flatness
		)

		if options.shape ~= false and profiles[name] == nil then
			profiles[name] = light_fixtures.BuildProfile(patch, name, options.housing ~= false) or false
		end

		local profile = profiles[name] or nil
		local forward, up = patch.normal, patch.axis
		local source_radius = options.shape ~= false and
			math.sqrt(math.min(patch.area, patch.length * patch.width) / math.pi) or
			0.05
		per_patch[patch] = {
			patch = patch,
			positions = {patch.front},
			forward = forward,
			up = up,
			right = up:GetCross(forward),
			profile = profile,
			profile_name = profile and name or "",
			solid_angle = profile and profile.integral or 4 * math.pi,
			source_radius = source_radius,
			-- the fixture's own body does not shadow its light, the profile has it
			slack = math.max(patch.length, patch.width) * 0.5 + 0.05,
			-- a lambertian surface of this area and luminance
			physical_flux = math.pi * patch.luminance * render3d.EMISSIVE_REFERENCE_LUMINANCE * patch.area,
			reach = auto_range(source_radius),
			flux = 0,
			color = {0, 0, 0},
		}
		local target = per_patch[patch]

		if is_enclosed(target, patch.front) then
			local ring = {}

			for _, position in ipairs(ring_positions(patch)) do
				if not is_enclosed(target, position) then ring[#ring + 1] = position end
			end

			if ring[1] then target.positions = ring else target.enclosed = true end
		end

		return target
	end

	-- the flux that gives the surfaces around entry's light its light from lights on these emitters, added to them
	-- unless an emitter would end up giving more than MAX_BOOST times what it can at its luminance
	local function merge(group, emitters)
		local shares, total, lumen = {}, 0, 0

		for i in ipairs(emitters) do
			shares[i] = 0
		end

		for _, entry in ipairs(group) do
			local weights, sum = {}, 0

			for i, patch in ipairs(emitters) do
				local to = entry.position - patch.center
				local d2 = math.max(to:GetLengthSquared(), 0.01)
				local facing = patch.flatness < 0.5 and
					0.5 or
					math.max(0.05, to:GetNormalized():GetDot(patch.normal))
				weights[i] = patch.luminance * patch.area * facing / d2
				sum = sum + weights[i]
			end

			for i in ipairs(emitters) do
				shares[i] = shares[i] + equivalent_flux(entry) * weights[i] / sum
			end

			lumen = lumen + equivalent_flux(entry)
		end

		local targets, physical, existing = {}, 0, 0
		local fallback, fallback_lumen, only_fill = nil, 0, true

		for _, entry in ipairs(group) do
			if entry.kind ~= "fill" then only_fill = false end

			if
				entry.kind == "fixture" and
				entry.nearest_distance < light_fixtures.FIXTURE_DISTANCE and
				equivalent_flux(entry) > fallback_lumen
			then
				fallback, fallback_lumen = entry.position, equivalent_flux(entry)
			end
		end

		for i, patch in ipairs(emitters) do
			total = total + shares[i]
			targets[i] = patch_light(patch)

			-- a lamp boxed in all around takes the place its brightest own light was authored at
			if targets[i].enclosed and fallback then
				targets[i].positions = {fallback}
				targets[i].enclosed = false
			end

			physical = physical + targets[i].physical_flux
			existing = existing + targets[i].flux
		end

		for i in ipairs(emitters) do
			shares[i] = shares[i] / total
		end

		-- a stray's light is an accent no lamp position reproduces; its flux goes to the lamps as it is
		local flux, coverage

		if group[1].kind == "stray" then
			flux, coverage = lumen, 1
		else
			flux, coverage = calibrate(group, targets, shares)
		end

		-- a lamp that needs many times the light's flux to give what it gave reaches little of it (a light behind the
		-- wall a lamp is on) and is not its source
		local merged = flux ~= nil and
			flux <= lumen * light_fixtures.MAX_GAIN and
			(
				not only_fill or
				existing + flux <= physical * light_fixtures.MAX_BOOST
			)
		local names = {}

		for _, entry in ipairs(group) do
			names[#names + 1] = entry.light.Owner:GetName()
		end

		if merged then
			for i, target in ipairs(targets) do
				local share = flux * shares[i]
				target.flux = target.flux + share

				for _, entry in ipairs(group) do
					local color, weight = entry.light.Color, share * equivalent_flux(entry) / lumen
					target.color[1] = target.color[1] + color.r * weight
					target.color[2] = target.color[2] + color.g * weight
					target.color[3] = target.color[3] + color.b * weight
				end
			end

			for _, entry in ipairs(group) do
				entry.light:SetVisible(false)
				state.hidden[#state.hidden + 1] = entry.light
			end
		end

		state.report[#state.report + 1] = string.format(
			"%s %s %.0f lm -> %d emitters, %s lm, reach %.2f (they give %.0f lm)%s",
			group[1].kind,
			table.concat(names, "+"),
			lumen,
			#targets,
			flux and string.format("%.0f", flux) or "-",
			coverage or 0,
			physical,
			merged and "" or ", kept"
		)
		return merged
	end

	-- lights that go to the same lamps are fitted together
	local groups, group_of = {}, {}

	for _, entry in ipairs(entries) do
		if entry.kind ~= "other" then
			local ids = {}

			for i, patch in ipairs(entry.targets) do
				ids[i] = tostring(patch)
			end

			table.sort(ids)
			local key = table.concat(ids, ",")

			if not group_of[key] then
				group_of[key] = {}
				groups[#groups + 1] = group_of[key]
			end

			table.insert(group_of[key], entry)
		end
	end

	for _, group in ipairs(groups) do
		if not merge(group, group[1].targets) then
			for _, entry in ipairs(group) do
				-- a lamp's own light that its lamp cannot give stays as it is
				entry.rejected = entry.kind ~= "fill"
				entry.kind = entry.kind == "fill" and "ambient" or "other"

				-- fill that no lamp can give stands in for sky and bounce light, which the engine lights itself
				if entry.kind == "ambient" and options.drop_ambient then
					entry.light:SetVisible(false)
					state.hidden[#state.hidden + 1] = entry.light
				end
			end
		end
	end

	-- lights that come from nowhere (mood, fill without a source) go into the lamp lights that reach them and that
	-- they can see
	if options.strays ~= false then
		for _, entry in ipairs(entries) do
			if entry.kind == "other" and not entry.rejected then
				local lit = {}

				for patch, target in pairs(per_patch) do
					if
						target.flux > 0 and
						(
							patch.center - entry.position
						):GetLength() < target.reach and
						sees_patch(entry.position, patch)
					then
						lit[#lit + 1] = patch
					end
				end

				if lit[1] then
					entry.kind = "stray"

					if not merge({entry}, lit) then entry.kind = "other" end
				end
			end
		end
	end

	-- a light from nowhere out under the open sky (in front of windows, over a yard) stands in for sky light
	for _, entry in ipairs(entries) do
		if
			entry.kind == "other" and
			not entry.rejected and
			sky_share(entry.position) >= light_fixtures.MIN_SKY_SHARE
		then
			entry.kind = "ambient"

			if options.drop_ambient then
				entry.light:SetVisible(false)
				state.hidden[#state.hidden + 1] = entry.light
			end
		end
	end

	local counts = {fixture = 0, fill = 0, ambient = 0, stray = 0, other = 0}

	for _, entry in ipairs(entries) do
		counts[entry.kind] = counts[entry.kind] + 1
	end

	for _, target in pairs(per_patch) do
		if target.flux > 0 then
			local count = #target.positions

			for _, position in ipairs(target.positions) do
				local entity = Entity.New{Name = "fixture_light", Parent = folder}
				local transform = entity:AddComponent("transform")
				transform:SetPosition(position)
				transform:SetRotation(Quat():SetLookDirection(target.forward, target.up))
				entity:AddComponent(
					"light_point",
					{
						Color = Color(
							target.color[1] / target.flux,
							target.color[2] / target.flux,
							target.color[3] / target.flux,
							1
						),
						Lumen = target.flux / count,
						SourceRadius = target.source_radius / math.sqrt(count),
						Profile = target.profile_name,
					}
				)
				state.created[#state.created + 1] = entity
			end
		end
	end

	-- a lamp's own body never blocks the light put on it; a material (by name, one lamp can be several instances)
	-- stops emitting into the scene when most of its emitting area got lights
	local lit_area, total_area, lit_materials = {}, {}, {}

	for _, patch in ipairs(patches) do
		local name = patch.material:GetName()
		total_area[name] = (total_area[name] or 0) + patch.area
		local target = per_patch[patch]

		if target and target.flux > 0 then
			lit_area[name] = (lit_area[name] or 0) + patch.area

			for material in pairs(patch.materials) do
				lit_materials[material] = true
			end
		end
	end

	for material in pairs(lit_materials) do
		local name = material:GetName()
		state.emits[#state.emits + 1] = {material, material:GetEmitsLight(), material:GetIgnoredByLightOcclusion()}
		material:SetIgnoredByLightOcclusion(true)

		if lit_area[name] >= total_area[name] * 0.5 then
			material:SetEmitsLight(false)
		end
	end

	table.insert(
		state.report,
		1,
		string.format(
			"%d emitters, %d lights: %d on emitters, %d fill, %d ambient fill (%s), %d strays, %d other; %d lights made",
			#patches,
			#entries,
			counts.fixture,
			counts.fill,
			counts.ambient,
			options.drop_ambient and "dropped" or "kept",
			counts.stray,
			counts.other,
			#state.created
		)
	)
	state.patches = patches
	state.entries = entries
	return state
end

function light_fixtures.Revert()
	local state = light_fixtures.state

	if not state then return end

	for _, entity in ipairs(state.created) do
		entity:Remove()
	end

	state.folder:Remove()

	for _, light in ipairs(state.hidden) do
		light:SetVisible(true)
	end

	for _, saved in ipairs(state.emits) do
		saved[1]:SetEmitsLight(saved[2])
		saved[1]:SetIgnoredByLightOcclusion(saved[3])
	end

	light_fixtures.state = nil
end

return light_fixtures
