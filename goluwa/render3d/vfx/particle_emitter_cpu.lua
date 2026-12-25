local ffi = require("ffi")
local bit = require("bit")
local event = import("goluwa/event.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Material = import("goluwa/render3d/material/material.lua")
local gbuffer_instancing = import("goluwa/render3d/gbuffer/instancing.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local particle_emitter = import("goluwa/render3d/vfx/particle_emitter.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Color = import("goluwa/structs/color.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local cpu = {}
cpu.MAX_PARTICLES = particle_emitter.CPU_MAX_PARTICLES
cpu.RAY_BUDGET = 256
local THICKNESS_SCALE = 0.3
local WEAR_STEPS = 12
-- a leaf tumbles until it has lost its speed (a second), and stops rocking when it lands
local GLIDE_SETTLE = 2.2
local GLIDE_REST = 7
local GLIDE_DIP = 0.3
local Particle = ffi.typeof([[struct {
	float x, y, z;
	float vx, vy, vz;
	float px, py, pz;
	float age, life, angle;
	float kx, ky, kz, phase;
	float rs, rd, rg, rsp;
	float loose, swing;
	uint32_t stuck;
}]])
local ParticleArray = ffi.typeof("$[?]", Particle)
local Curve = ffi.typeof("float[$]", particle_emitter.CURVE_SAMPLES)
local polygons = {}
local rays_left = 0

local function build_shard(poly, sides, top, bottom, radius)
	local ring = {}

	for i = 0, sides - 1 do
		local angle = i / sides * math.pi * 2
		ring[i] = Vec3(math.cos(angle) * radius, 0, math.sin(angle) * radius)
	end

	local function face(a, b, c, uv_a, uv_b, uv_c)
		local normal = (b - a):GetCross(c - a):GetNormalized()
		local center = (a + b + c) / 3

		if normal:GetDot(center) > 0 then
			b, c = c, b
			uv_b, uv_c = uv_c, uv_b
			normal = normal * -1
		end

		local edge = (b - a):GetNormalized()
		local tangent = {x = edge.x, y = edge.y, z = edge.z, w = 1}
		poly:AddVertex{pos = a, uv = uv_a, normal = normal, tangent = tangent}
		poly:AddVertex{pos = b, uv = uv_b, normal = normal, tangent = tangent}
		poly:AddVertex{pos = c, uv = uv_c, normal = normal, tangent = tangent}
	end

	local tip_top = Vec3(0, top, 0)
	local tip_bottom = Vec3(0, -bottom, 0)

	for i = 0, sides - 1 do
		local a, b = ring[i], ring[(i + 1) % sides]
		local u0, u1 = i / sides, (i + 1) / sides
		face(tip_top, a, b, Vec2(u0, 1), Vec2(u0, 0.5), Vec2(u1, 0.5))
		face(tip_bottom, b, a, Vec2(u1, 0), Vec2(u1, 0.5), Vec2(u0, 0.5))
	end
end

local function build_feather(poly, segments, half_width, fold, curl)
	local tangent = {x = 1, y = 0, z = 0, w = 1}

	local function point(side, v)
		local y = v - 0.5
		return Vec3(side * half_width, y, curl * y * y + (side == 0 and fold or 0))
	end

	local function triangle(a, uv_a, b, uv_b, c, uv_c)
		local cross = (b - a):GetCross(c - a)
		local normal = cross:GetNormalized()

		if normal.z < 0 then normal = normal * -1 end

		if cross:GetDot(normal) > 0 then
			b, c = c, b
			uv_b, uv_c = uv_c, uv_b
		end

		poly:AddVertex{pos = a, uv = uv_a, normal = normal, tangent = tangent}
		poly:AddVertex{pos = b, uv = uv_b, normal = normal, tangent = tangent}
		poly:AddVertex{pos = c, uv = uv_c, normal = normal, tangent = tangent}
	end

	for i = 0, segments - 1 do
		local v0, v1 = i / segments, (i + 1) / segments
		local a, b = point(0, v0), point(0, v1)

		for _, side in ipairs{-1, 1} do
			local u = side < 0 and 0 or 1
			local c, d = point(side, v0), point(side, v1)
			triangle(a, Vec2(0.5, v0), c, Vec2(u, v0), d, Vec2(u, v1))
			triangle(a, Vec2(0.5, v0), d, Vec2(u, v1), b, Vec2(0.5, v1))
		end
	end
end

local function get_polygon(kind)
	local polygon = polygons[kind]

	if polygon then return polygon end

	polygon = Polygon3D.New()

	if kind == "quad" then
		shapes.BuildPlane(polygon, Vec3(0, 0, 0), Vec3(0, 0, 1), 0.5, 0.5)
	elseif kind == "cube" then
		shapes.BuildCube(polygon, 1)
	elseif kind == "feather" then
		build_feather(polygon, 6, 0.17, 0.03, 0.25)
	elseif kind == "leaf" then
		build_feather(polygon, 4, 0.3, 0.07, 0.35)
	elseif kind == "shard" then
		build_shard(polygon, 6, 0.65, 0.35, 0.16)
	else
		shapes.BuildSphere(polygon, 0.5, 12, 8)
	end

	polygon:BuildBoundingBox()
	polygon:Upload()
	polygons[kind] = polygon
	return polygon
end

local function random(state)
	local x = state.rng
	x = bit.bxor(x, bit.lshift(x, 13))
	x = bit.bxor(x, bit.rshift(x, 17))
	x = bit.bxor(x, bit.lshift(x, 5))
	state.rng = x
	return (x + 2147483648) / 4294967296
end

local function get_runtime(emitter)
	local state = emitter.particle_state
	local runtime = state.cpu

	if not runtime then
		runtime = {
			particles = ParticleArray(cpu.MAX_PARTICLES),
			count = 0,
			matrices = {},
			prev_matrices = {},
			sizes = {},
			size_low = Curve(),
			size_high = Curve(),
		}
		state.cpu = runtime
		state.rng = bit.bor(emitter.Seed * 2654435761 % 4294967296, 1)
	end

	return runtime
end

local default_material

local function get_material(emitter)
	if emitter.Material then return emitter.Material end

	default_material = default_material or
		Material.New{Color = Color(1, 1, 1, 1), Roughness = 0.8, Metallic = 0, DoubleSided = true}
	return default_material
end

local function spawn(emitter, state, runtime)
	if runtime.count >= math.min(emitter.MaxParticles, cpu.MAX_PARTICLES) then
		return
	end

	local p = runtime.particles[runtime.count]
	runtime.count = runtime.count + 1
	local axis = state.axis
	local ax, ay, az = axis.x, axis.y, axis.z
	local tx, ty, tz

	if math.abs(ay) < 0.99 then
		tx, ty, tz = -az, 0, ax
	else
		tx, ty, tz = 0, az, -ay
	end

	local length = math.sqrt(tx * tx + ty * ty + tz * tz)
	tx, ty, tz = tx / length, ty / length, tz / length
	local bx, by, bz = ay * tz - az * ty, az * tx - ax * tz, ax * ty - ay * tx
	local size = emitter.ShapeSize
	local radius = size.x * 0.5
	local ox, oy, oz = 0, 0, 0
	local radial_x, radial_y, radial_z
	local shape = emitter.Shape

	if shape == "sphere" then
		local z = random(state) * 2 - 1
		local phi = random(state) * 6.2831853
		local ring = math.sqrt(1 - z * z)
		radial_x, radial_y, radial_z = ring * math.cos(phi), ring * math.sin(phi), z
		local distance = radius * random(state) ^ (1 / 3)
		ox, oy, oz = radial_x * distance, radial_y * distance, radial_z * distance
	elseif shape == "cone" or shape == "disc" then
		local angle = random(state) * 6.2831853
		local distance = radius * math.sqrt(random(state))
		local c, s = math.cos(angle) * distance, math.sin(angle) * distance
		ox, oy, oz = tx * c + bx * s, ty * c + by * s, tz * c + bz * s
	elseif shape == "box" then
		local u, v, w = (random(state) - 0.5) * size.x,
		(random(state) - 0.5) * size.y,
		(random(state) - 0.5) * size.z
		ox, oy, oz = tx * u + ax * v + bx * w, ty * u + ay * v + by * w, tz * u + az * v + bz * w
	end

	local cos_theta = 1 + (math.cos(math.rad(emitter.Spread)) - 1) * random(state)
	local phi = random(state) * 6.2831853
	local sin_theta = math.sqrt(1 - cos_theta * cos_theta)
	local c, s = math.cos(phi) * sin_theta, math.sin(phi) * sin_theta
	local dx, dy, dz = ax * cos_theta + tx * c + bx * s,
	ay * cos_theta + ty * c + by * s,
	az * cos_theta + tz * c + bz * s

	if radial_x then dx, dy, dz = radial_x, radial_y, radial_z end

	local speed_min, speed_max = particle_emitter.GetRange(emitter.Speed)
	local speed = speed_min + (speed_max - speed_min) * random(state)
	local inherit = emitter.InheritVelocity
	local velocity = state.velocity
	p.x, p.y, p.z = state.position.x + ox, state.position.y + oy, state.position.z + oz
	p.px, p.py, p.pz = p.x, p.y, p.z
	p.vx, p.vy, p.vz = dx * speed + velocity.x * inherit,
	dy * speed + velocity.y * inherit,
	dz * speed + velocity.z * inherit
	p.age = 0
	local life_min, life_max = particle_emitter.GetRange(emitter.Lifetime)
	p.life = life_min + (life_max - life_min) * random(state)
	p.rs, p.rd, p.rg, p.rsp = random(state), random(state), random(state), random(state)
	p.angle = random(state) * 6.2831853
	local kz = random(state) * 2 - 1
	local kphi = random(state) * 6.2831853
	local kring = math.sqrt(1 - kz * kz)
	p.kx, p.ky, p.kz = kring * math.cos(kphi), kring * math.sin(kphi), kz
	p.phase = random(state) * 6.2831853
	p.loose, p.swing = 1, 0
	p.stuck = 0
end

local function get_swing(emitter, p)
	return p.age * emitter.SwayRate * 6.2831853 * (0.8 + 0.4 * p.rs) + p.phase
end

local ray_origin = Vec3()
local ray_direction = Vec3()

local swept = AABB(0, 0, 0, 0, 0, 0)
local near = {}

local function collide(emitter, runtime, size_low, size_high)
	local particles = runtime.particles
	local on_hit = emitter.OnHit
	local largest = 0

	for i = 0, particle_emitter.CURVE_SAMPLES - 1 do
		largest = math.max(largest, size_low[i], size_high[i])
	end

	swept.min_x, swept.min_y, swept.min_z = swept.min_x - largest, swept.min_y - largest, swept.min_z - largest
	swept.max_x, swept.max_y, swept.max_z = swept.max_x + largest, swept.max_y + largest, swept.max_z + largest
	raycast.GatherUnskinned(swept, near)

	if not near[1] then return end

	for i = 0, runtime.count - 1 do
		local p = particles[i]

		if p.stuck == 0 and rays_left > 0 then
			local dx, dy, dz = p.x - p.px, p.y - p.py, p.z - p.pz
			local distance = math.sqrt(dx * dx + dy * dy + dz * dz)

			if distance > 1e-5 then
				rays_left = rays_left - 1
				local t = p.age / p.life
				local radius = particle_emitter.SampleBaked(size_low, size_high, t, p.rs) * (
						emitter.Glide > 0 and
						0.05 or
						0.5
					)
				ray_origin.x, ray_origin.y, ray_origin.z = p.px, p.py, p.pz
				ray_direction.x, ray_direction.y, ray_direction.z = dx, dy, dz
				-- not characters: what rests on one would hang in the air once they move, and a ray poses their whole mesh
				local hit = raycast.CastClosestUnskinnedFrom(near, ray_origin, ray_direction, distance + radius)
				-- OnImpact takes the particle away by returning true, and lets it fly on by returning false
				local taken

				if hit and emitter.OnImpact then
					taken = emitter.OnImpact(hit.position, hit.normal, hit)
				end

				if taken then
					p.age = p.life
				elseif hit and taken ~= false then
					if on_hit == "kill" then
						p.age = p.life
					else
						local normal = hit.normal
						local position = hit.position
						local along = p.vx * normal.x + p.vy * normal.y + p.vz * normal.z

						if along > 0 then
							normal = normal * -1
							along = -along
						end

						p.x, p.y, p.z = position.x + normal.x * radius,
						position.y + normal.y * radius,
						position.z + normal.z * radius

						if on_hit == "stick" then
							p.stuck = 1
							p.vx, p.vy, p.vz = 0, 0, 0
						else
							local keep = 1 - emitter.Friction
							local bounce = -along * (1 + emitter.Restitution)
							p.vx, p.vy, p.vz = (p.vx + normal.x * bounce) * keep,
							(p.vy + normal.y * bounce) * keep,
							(p.vz + normal.z * bounce) * keep
						end
					end
				end
			end
		end
	end
end

local function step(emitter, runtime, dt)
	local particles = runtime.particles
	local gravity_min, gravity_max = particle_emitter.GetRange(emitter.GravityScale)
	local drag_min, drag_max = particle_emitter.GetRange(emitter.Drag)
	local spin_min, spin_max = particle_emitter.GetRange(emitter.Spin)
	local size_low, size_high = runtime.size_low, runtime.size_high
	particle_emitter.BakeScalar(emitter.Size, size_low, size_high)
	local fixed_drag = drag_min == drag_max and math.exp(-drag_min * dt)
	local collides = emitter.Collision == "rays"
	local curl = math.rad(emitter.Curl)
	local flying = false
	local i = 0
	swept.min_x, swept.min_y, swept.min_z = math.huge, math.huge, math.huge
	swept.max_x, swept.max_y, swept.max_z = -math.huge, -math.huge, -math.huge

	while i < runtime.count do
		local p = particles[i]
		p.age = p.age + dt

		if p.age >= p.life then
			runtime.count = runtime.count - 1
			particles[i] = particles[runtime.count]
		else
			p.px, p.py, p.pz = p.x, p.y, p.z

			if emitter.FreezeAfter > 0 and p.age >= emitter.FreezeAfter and p.stuck == 0 then
				p.stuck = 1
				p.vx, p.vy, p.vz = 0, 0, 0
			end

			if emitter.Glide > 0 then
				local target = p.stuck == 0 and 1 or 0
				p.loose = p.loose * math.exp(-(p.stuck == 0 and GLIDE_SETTLE or GLIDE_REST) * dt)
				p.swing = target + (
						p.swing - target
					) * math.exp(-(p.stuck == 0 and GLIDE_SETTLE or GLIDE_REST) * dt)
			end

			if p.stuck == 0 then
				p.vy = p.vy - 9.81 * (gravity_min + (gravity_max - gravity_min) * p.rg) * dt
				local drag = fixed_drag or math.exp(-(drag_min + (drag_max - drag_min) * p.rd) * dt)
				p.vx, p.vy, p.vz = p.vx * drag, p.vy * drag, p.vz * drag

				if curl ~= 0 then
					local turn = curl * (0.5 + p.rs) * dt
					local c, s = math.cos(turn), math.sin(turn)
					p.vx, p.vz = p.vx * c + p.vz * s, p.vz * c - p.vx * s
				end

				p.x, p.y, p.z = p.x + p.vx * dt, p.y + p.vy * dt, p.z + p.vz * dt
				p.angle = p.angle + math.rad(spin_min + (spin_max - spin_min) * p.rsp) * dt

				if emitter.Glide > 0 then
					-- a pendulum that hangs from above: lowest and fastest in the middle
					local swing = get_swing(emitter, p)
					local rate = emitter.SwayRate * 6.2831853 * (0.8 + 0.4 * p.rs)
					local reach = emitter.Glide * (0.6 + 0.8 * p.rd) * p.swing
					local along = reach * rate * math.cos(swing) * dt
					p.x = p.x + math.sin(p.angle) * along
					p.z = p.z + math.cos(p.angle) * along
					p.y = p.y + reach * GLIDE_DIP * rate * math.sin(swing * 2) * dt
				end

				if emitter.SwayAmount > 0 then
					local t = p.age * emitter.SwayRate * 6.2831853 * (0.7 + 0.3 * (p.kx + 1))
					local amount = emitter.SwayAmount * dt
					local ph = p.phase
					p.x = p.x + (
							math.sin(t + ph) + 0.6 * math.sin(t * 2.3 + ph * 1.7) + 0.4 * math.sin(t * 0.43 + ph * 3.1)
						) * amount
					p.z = p.z + (
							math.sin(t * 0.8 + ph * 2.1) + 0.6 * math.sin(t * 1.9 + ph * 0.6) + 0.4 * math.sin(t * 0.37 + ph * 1.3)
						) * amount
					p.y = p.y + (
							math.sin(t * 1.4 + ph * 0.8) + 0.5 * math.sin(t * 3.1 + ph)
						) * amount * 0.35
				end

				if collides then
					flying = true
					swept.min_x, swept.max_x = math.min(swept.min_x, p.px, p.x), math.max(swept.max_x, p.px, p.x)
					swept.min_y, swept.max_y = math.min(swept.min_y, p.py, p.y), math.max(swept.max_y, p.py, p.y)
					swept.min_z, swept.max_z = math.min(swept.min_z, p.pz, p.z), math.max(swept.max_z, p.pz, p.z)
				end
			end

			i = i + 1
		end
	end

	if flying and rays_left > 0 then
		collide(emitter, runtime, size_low, size_high)
	end
end

event.AddListener("Update", "particle_emitter_cpu", function(dt)
	dt = math.clamp(dt, 0, 0.1)
	rays_left = cpu.RAY_BUDGET

	for _, emitter in ipairs(particle_emitter.instances) do
		if emitter.particle_backend == "cpu" and particle_emitter.IsShown(emitter) then
			local state = particle_emitter.Sample(emitter, dt)
			local runtime = get_runtime(emitter)

			for _ = 1, particle_emitter.Step(emitter, dt) do
				spawn(emitter, state, runtime)
			end

			step(emitter, runtime, dt)
		end
	end
end)

do
	local function write_matrix(m, x, y, z, size, ax, ay, az, bx, by, bz, cx, cy, cz)
		m.m00, m.m01, m.m02 = ax * size, ay * size, az * size
		m.m10, m.m11, m.m12 = bx * size, by * size, bz * size
		m.m20, m.m21, m.m22 = cx * size, cy * size, cz * size
		m.m30, m.m31, m.m32 = x, y, z
	end

	local function write_tumble(m, x, y, z, size, angle, kx, ky, kz)
		local c, s = math.cos(angle), math.sin(angle)
		local k = 1 - c
		write_matrix(
			m,
			x,
			y,
			z,
			size,
			c + kx * kx * k,
			kz * s + kx * ky * k,
			-ky * s + kx * kz * k,
			-kz * s + ky * kx * k,
			c + ky * ky * k,
			kx * s + ky * kz * k,
			ky * s + kz * kx * k,
			-kx * s + kz * ky * k,
			c + kz * kz * k
		)
	end

	-- theta tilts it along its length, bank around it
	local function write_gliding(m, x, y, z, size, yaw, theta, bank)
		local c, s = math.cos(yaw), math.sin(yaw)
		local ct, st = math.cos(theta), math.sin(theta)
		local cb, sb = math.cos(bank), math.sin(bank)
		local nx, ny, nz = ct * s, -st, ct * c
		write_matrix(
			m,
			x,
			y,
			z,
			size,
			c * cb - nx * sb,
			-ny * sb,
			-s * cb - nz * sb,
			st * s,
			ct,
			st * c,
			nx * cb + c * sb,
			ny * cb,
			nz * cb - s * sb
		)
	end

	local function write_rocking(m, x, y, z, size, yaw, theta)
		local c, s = math.cos(yaw), math.sin(yaw)
		local ct, st = math.cos(theta), math.sin(theta)
		write_matrix(m, x, y, z, size, c, 0, -s, st * s, ct, st * c, ct * s, -st, ct * c)
	end

	-- the same material with a higher cutoff the more of it is gone
	local worn = setmetatable({}, {__mode = "k"})

	local function get_worn(material, wear)
		local step = math.floor(wear * WEAR_STEPS)

		if step == 0 then return material end

		local variants = worn[material]

		if not variants then
			variants = {}
			worn[material] = variants
		end

		if not variants[step] then
			local variant = material:Copy()
			variant:SetAlphaCutoff(math.lerp(step / WEAR_STEPS, material:GetAlphaCutoff(), 1))
			variants[step] = variant
		end

		return variants[step]
	end

	local function draws_translucent(material)
		return material:IsTransparent() and render3d.pipelines.translucent_surface ~= nil
	end

	event.AddListener("Draw3DGeometry", "particle_emitter_cpu", function()
		local view = render3d.GetCamera():BuildViewMatrix()
		local rx, ry, rz = view.m00, view.m10, view.m20
		local ux, uy, uz = view.m01, view.m11, view.m21
		local bx, by, bz = view.m02, view.m12, view.m22

		for _, emitter in ipairs(particle_emitter.instances) do
			local runtime = emitter.particle_state.cpu

			if
				emitter.particle_backend == "cpu" and
				runtime and
				particle_emitter.IsShown(emitter)
			then
				local polygon = get_polygon(emitter.Mesh)
				local material = get_material(emitter)
				local translucent = draws_translucent(material)
				local particles = runtime.particles
				local matrices = runtime.matrices
				local prev_matrices = runtime.prev_matrices
				local sizes = runtime.sizes
				local quad = emitter.Mesh == "quad"
				local rock = math.rad(emitter.RockAngle)
				local glides = emitter.Glide > 0
				local wear_from = 1 - emitter.WearAway
				local size_low, size_high = runtime.size_low, runtime.size_high
				runtime.translucent = translucent

				for i = 0, runtime.count - 1 do
					local p = particles[i]
					local matrix = matrices[i + 1]

					if not matrix then
						matrix = Matrix44()
						matrices[i + 1] = matrix
						prev_matrices[i + 1] = Matrix44()
					end

					local t = p.age / p.life
					local size = particle_emitter.SampleBaked(size_low, size_high, t, p.rs)
					local prev_matrix = prev_matrices[i + 1]
					sizes[i + 1] = size

					if quad then
						write_matrix(matrix, p.x, p.y, p.z, size, rx, ry, rz, ux, uy, uz, bx, by, bz)
						write_matrix(prev_matrix, p.px, p.py, p.pz, size, rx, ry, rz, ux, uy, uz, bx, by, bz)
					elseif glides then
						local swing = get_swing(emitter, p)
						local theta = -math.pi / 2 - rock * math.sin(swing) * p.swing + (p.rg * 2 - 1) * 2.5 * p.loose
						local bank = rock * (
								0.8 * math.sin(swing * 0.63 + p.phase * 2.3) + (
									p.rsp * 2 - 1
								) * 0.9
							) * p.swing + p.phase * p.loose
						write_gliding(matrix, p.x, p.y, p.z, size, p.angle, theta, bank)
						write_gliding(prev_matrix, p.px, p.py, p.pz, size, p.angle, theta, bank)
					elseif rock > 0 then
						local t = p.age * emitter.SwayRate * 6.2831853 * (0.7 + 0.3 * (p.kx + 1))
						local theta = -0.9 + rock * (
								0.7 * math.sin(t * 1.3 + p.phase) + 0.4 * math.sin(t * 2.9 + p.phase * 2.3) + 0.25 * math.sin(t * 0.51 + p.phase * 0.7)
							)
						write_rocking(matrix, p.x, p.y, p.z, size, p.angle, theta)
						write_rocking(prev_matrix, p.px, p.py, p.pz, size, p.angle, theta)
					else
						write_tumble(matrix, p.x, p.y, p.z, size, p.angle, p.kx, p.ky, p.kz)
						write_tumble(prev_matrix, p.px, p.py, p.pz, size, p.angle, p.kx, p.ky, p.kz)
					end

					if not translucent then
						gbuffer_instancing.Queue(
							polygon,
							t > wear_from and
								get_worn(material, (t - wear_from) / (1 - wear_from)) or
								material,
							matrix,
							prev_matrix
						)
					end
				end
			end
		end
	end)

	event.AddListener("PreDraw3DTranslucent", "particle_emitter_cpu", function()
		local camera = render3d.GetCamera():GetPosition()

		for _, emitter in ipairs(particle_emitter.instances) do
			local runtime = emitter.particle_state.cpu

			if
				emitter.particle_backend == "cpu" and
				runtime and
				runtime.translucent and
				runtime.count > 0 and
				particle_emitter.IsShown(emitter)
			then
				local particles = runtime.particles
				local near, far = math.huge, 0

				for i = 0, runtime.count - 1 do
					local p = particles[i]
					local distance = math.sqrt((p.x - camera.x) ^ 2 + (p.y - camera.y) ^ 2 + (p.z - camera.z) ^ 2)
					near = math.min(near, distance)
					far = math.max(far, distance)
				end

				local radius = 0

				for i = 0, particle_emitter.CURVE_SAMPLES - 1 do
					radius = math.max(radius, runtime.size_low[i], runtime.size_high[i])
				end

				render3d.ExtendTranslucentDepthRange(near - radius, far + radius)

				if get_material(emitter):GetRefraction() > 0 then
					render3d.RequestRefractionSource()
				end
			end
		end
	end)

	event.AddListener("Draw3DTranslucent", "particle_emitter_cpu", function()
		for _, emitter in ipairs(particle_emitter.instances) do
			local runtime = emitter.particle_state.cpu

			if
				emitter.particle_backend == "cpu" and
				runtime and
				runtime.translucent and
				particle_emitter.IsShown(emitter)
			then
				local polygon = get_polygon(emitter.Mesh)
				local material = get_material(emitter)
				local fixed_thickness = material:GetRefractionThickness()
				local matrices = runtime.matrices
				local prev_matrices = runtime.prev_matrices
				local sizes = runtime.sizes
				render3d.SetCurrentPolygon3D(polygon)
				render3d.SetMaterial(material)

				for i = 1, runtime.count do
					render3d.SetWorldMatrix(matrices[i], prev_matrices[i])
					render3d.UploadTranslucentConstants(fixed_thickness >= 0 and fixed_thickness or sizes[i] * THICKNESS_SCALE)
					polygon:Draw()
				end
			end
		end
	end)
end

function cpu.GetParticleCount(emitter)
	local runtime = emitter.particle_state.cpu
	return runtime and runtime.count or 0
end

return cpu
