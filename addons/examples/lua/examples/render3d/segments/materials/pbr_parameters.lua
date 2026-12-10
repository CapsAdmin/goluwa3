local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Entity = import("goluwa/entities/entity.lua")
local media = import("goluwa/render3d/media/media.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local assets = import("goluwa/assets.lua")
local gallery = import("lua/examples/gallery.lua")
return {
	title = "PBR parameters",
	lines = {
		"rows of spheres sweeping one material parameter at a time",
		"swatches, roughness, metallic, surface features, refraction, transmission, subsurface, media, ice, water, fog and aliasing",
	},
	size = Vec3(30, 4, 175),
	center = Vec3(0, 0, 72.5),
	build = function(seg)
		local root = seg.root
		local STATIC = {MotionType = "static"}
		local COLUMNS = 9
		local SPACING = 1.2
		local RADIUS = 0.45
		local shared = [[
			#define TEXELS 1024.0

			float hash12(float2 p) {
				float3 p3 = frac(float3(p.xyx) * 0.1031);
				p3 += dot(p3, p3.yzx + 33.33);
				return frac((p3.x + p3.y) * p3.z);
			}

			float2 hash22(float2 p) {
				float3 p3 = frac(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
				p3 += dot(p3, p3.yzx + 33.33);
				return frac((p3.xx + p3.yz) * p3.zy);
			}

			float noise(float2 p, float2 period) {
				float2 i = floor(p);
				float2 f = frac(p);
				float2 u = f * f * (3.0 - 2.0 * f);
				return lerp(
					lerp(hash12(floored_mod(i, period)), hash12(floored_mod(i + float2(1.0, 0.0), period)), u.x),
					lerp(hash12(floored_mod(i + float2(0.0, 1.0), period)), hash12(floored_mod(i + float2(1.0, 1.0), period)), u.x),
					u.y
				);
			}

			float fbm(float2 uv, float period, int octaves) {
				float sum = 0.0;
				float amplitude = 0.5;

				for (int i = 0; i < octaves; i++) {
					sum += noise(uv * period, float2(period)) * amplitude;
					period *= 2.0;
					amplitude *= 0.5;
				}

				return sum / (1.0 - amplitude * 2.0);
			}

			float4 height_to_normal(float h, float hu, float hv, float strength) {
				return float4(normalize(float3((h - hu) * strength, (h - hv) * strength, 1.0)) * 0.5 + 0.5, 1.0);
			}

			float dents_height(float2 uv) {
				float2 p = uv * 14.0;
				float2 i = floor(p);
				float2 f = frac(p);
				float d = 1e9;

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						float2 o = float2(x, y);
						float2 r = o + hash22(floored_mod(i + o, 14.0)) * 0.8 + 0.1 - f;
						d = min(d, dot(r, r));
					}
				}

				return d;
			}

			float brushed_height(float2 uv) {
				return noise(float2(uv.x * 6.0, uv.y * 900.0), float2(6.0, 900.0)) * 0.7 + noise(float2(uv.x * 48.0, uv.y * 300.0), float2(48.0, 300.0)) * 0.3;
			}

			float scratches_height(float2 uv) {
				float groove = 0.0;

				for (int i = 0; i < 90; i++) {
					float2 r = hash22(float2(i, 3.7));
					float2 s = hash22(float2(i, 11.3));
					float angle = s.x < 0.7 ? 0.2 + s.x * 0.5 : s.x * 9.0;
					float2 dir = float2(cos(angle), sin(angle));
					float2 d = frac(uv - r + 0.5) - 0.5;
					float t = clamp(dot(d, dir), 0.0, lerp(0.03, 0.4, s.y * s.y));
					float width = lerp(0.0005, 0.0015, hash12(float2(i, 5.1)));
					groove = max(groove, smoothstep(width, 0.0, length(d - dir * t)) * lerp(0.3, 1.0, hash12(float2(i, 9.9))));
				}

				return 1.0 - groove;
			}

			float paint_wear(float2 uv) {
				float n = fbm(uv, 5.0, 7);
				return smoothstep(0.6, 0.61, n) + smoothstep(0.635, 0.645, n);
			}

			float fine_bumps_height(float2 uv) {
				float2 cell = frac(uv * 48.0) - 0.5;
				return sqrt(max(1.0 - dot(cell, cell) / 0.2, 0.0));
			}

			float corrugated_height(float2 uv) {
				return 0.5 + 0.5 * sin(uv.y * 6.2831853 * 160.0);
			}

			float leaf_mask(float2 uv) {
				float2 p = (float2(uv.x, 1.0 - uv.y) - 0.5) * 2.0;
				float half_width = 0.85 * pow(max(1.0 - p.y * p.y, 0.0), 0.8) * (1.0 - 0.25 * p.y);
				return step(abs(p.x), half_width) * step(p.y, 0.92) + step(abs(p.x), 0.02) * step(0.9, p.y);
			}

			float leaf_veins(float2 uv) {
				float2 p = (float2(uv.x, 1.0 - uv.y) - 0.5) * 2.0;
				float midrib = smoothstep(0.025, 0.01, abs(p.x));
				float side = smoothstep(0.08, 0.02, abs(frac(p.y * 5.0 - abs(p.x) * 3.0) - 0.5)) * smoothstep(0.02, 0.1, abs(p.x));
				return max(midrib, side * 0.6);
			}
		]]

		local function normal_map(height_function, strength)
			return (
				[[
				float2 e = float2(1.0 / TEXELS, 0.0);
				float h = %s(uv);
				return height_to_normal(h, %s(uv + e.xy), %s(uv + e.yx), %s);
			]]
			):format(height_function, height_function, height_function, strength)
		end

		local function material(config)
			config.Shared = shared
			return Material.FromConfig(config)
		end

		local grid = material{
			Color = [[
				float2 line = step(0.95, frac(uv * 12.0));
				return float4(float3(lerp(0.6, 0.05, max(line.x, line.y))), 1.0);
			]],
			Roughness = 0.6,
			Metallic = 0,
		}

		local function group(name, parent)
			local entity = Entity.New{Name = name, Parent = parent or root}
			entity:AddComponent("transform")
			return entity
		end

		local function sphere(parent, name, x, z, mat)
			shapes.Sphere{
				Name = name,
				Parent = parent,
				Position = Vec3(x, RADIUS, z),
				Radius = RADIUS,
				Material = mat,
				RigidBody = STATIC,
			}
		end

		local function sweep(parent, name, z, build, place)
			local row = group(name, parent)

			for i = 0, COLUMNS - 1 do
				(place or sphere)(
					row,
					name .. "_" .. i,
					(i - (COLUMNS - 1) / 2) * SPACING,
					z,
					build(i / (COLUMNS - 1))
				)
			end
		end

		local function sphere_on_grid(parent, name, x, z, mat)
			shapes.Box{
				Name = name .. "_grid",
				Parent = parent,
				Position = Vec3(x, 0.01, z),
				Size = Vec3(1.1, 0.02, 1.1),
				Material = grid,
				RigidBody = STATIC,
			}
			shapes.Sphere{
				Name = name,
				Parent = parent,
				Position = Vec3(x, 0.02 + RADIUS, z),
				Radius = RADIUS,
				Material = mat,
				RigidBody = STATIC,
			}
		end

		local GEM_RADIUS = 0.42
		local GEM_TABLE, GEM_CROWN, GEM_GIRDLE, GEM_PAVILION = 0.53, 0.32, 0.03, 0.83

		local function build_diamond(poly, radius)
			local function point(angle, r, y)
				return Vec3(math.cos(angle) * r * radius, y * radius, math.sin(angle) * r * radius)
			end

			local girdle_top, girdle_bottom, table_corner = {}, {}, {}

			for j = 0, 15 do
				girdle_top[j] = point(math.rad(j * 22.5), 1, 0)
				girdle_bottom[j] = point(math.rad(j * 22.5), 1, -GEM_GIRDLE)
			end

			for k = 0, 7 do
				table_corner[k] = point(math.rad(22.5 + k * 45), GEM_TABLE, GEM_CROWN)
			end

			local culet = point(0, 0, -GEM_GIRDLE - GEM_PAVILION)
			local inside = Vec3(0, -0.1 * radius, 0)

			local function facet(a, b, c)
				local n = (b - a):GetCross(c - a)

				if n:GetDot((a + b + c) / 3 - inside) < 0 then
					b, c = c, b
					n = -n
				end

				n = n:GetNormalized()

				for _, v in ipairs{a, c, b} do
					poly:AddVertex{
						pos = v,
						uv = Vec2(v.x / radius * 0.5 + 0.5, v.z / radius * 0.5 + 0.5),
						normal = n,
					}
				end
			end

			for k = 1, 6 do
				facet(table_corner[0], table_corner[k], table_corner[k + 1])
			end

			for k = 0, 7 do
				local next_corner = table_corner[(k + 1) % 8]
				facet(table_corner[k], next_corner, girdle_top[(2 * k + 2) % 16])
				facet(table_corner[k], girdle_top[(2 * k) % 16], girdle_top[2 * k + 1])
				facet(table_corner[k], girdle_top[2 * k + 1], girdle_top[(2 * k + 2) % 16])
			end

			for j = 0, 15 do
				local n = (j + 1) % 16
				facet(girdle_top[j], girdle_top[n], girdle_bottom[n])
				facet(girdle_top[j], girdle_bottom[n], girdle_bottom[j])
				facet(girdle_bottom[j], girdle_bottom[n], culet)
			end

			return poly
		end

		local function gem_on_grid(parent, name, x, z, mat)
			shapes.Box{
				Name = name .. "_grid",
				Parent = parent,
				Position = Vec3(x, 0.01, z),
				Size = Vec3(1.1, 0.02, 1.1),
				Material = grid,
				RigidBody = STATIC,
			}
			shapes.Polygon{
				Name = name,
				Parent = parent,
				Position = Vec3(x, 0.02 + (GEM_GIRDLE + GEM_PAVILION) * GEM_RADIUS, z),
				Polygon = function(poly)
					return build_diamond(poly, GEM_RADIUS)
				end,
				Material = mat,
				RigidBody = STATIC,
			}
		end

		local function pane(parent, name, x, z, mat)
			shapes.Box{
				Name = name .. "_grid",
				Parent = parent,
				Position = Vec3(x, 0.5, z - 0.5),
				Size = Vec3(1.0, 1.0, 0.02),
				Material = grid,
				RigidBody = STATIC,
			}
			shapes.Box{
				Name = name,
				Parent = parent,
				Position = Vec3(x, 0.5, z),
				Rotation = QuatDeg3(0, 20, 0),
				Size = Vec3(0.9, 0.9, 0.02),
				Material = mat,
				RigidBody = STATIC,
			}
		end

		local function sheet(parent, name, x, z, mat, yaw)
			shapes.Polygon{
				Name = name,
				Parent = parent,
				Position = Vec3(x, 0.6, z),
				Rotation = QuatDeg3(0, yaw, 0),
				Polygon = function(poly)
					local corners = {
						Vec3(-0.45, -0.45, 0),
						Vec3(0.45, -0.45, 0),
						Vec3(0.45, 0.45, 0),
						Vec3(-0.45, 0.45, 0),
					}
					local uvs = {Vec2(0, 0), Vec2(1, 0), Vec2(1, 1), Vec2(0, 1)}

					for _, triangle in ipairs{{1, 3, 2}, {1, 4, 3}} do
						for _, k in ipairs(triangle) do
							poly:AddVertex{pos = corners[k], uv = uvs[k], normal = Vec3(0, 0, 1)}
						end
					end
				end,
				Material = mat,
				RigidBody = STATIC,
			}
		end

		local function tile(parent, name, x, z, tile_mat, sphere_mat)
			local entity = group(name, parent)
			shapes.Box{
				Name = "tile",
				Parent = entity,
				Position = Vec3(x, 0.01, z),
				Size = Vec3(2.4, 0.02, 2.4),
				Material = tile_mat,
				RigidBody = STATIC,
			}
			shapes.Sphere{
				Name = "sphere",
				Parent = entity,
				Position = Vec3(x, 0.02 + RADIUS, z),
				Rotation = QuatDeg3(0, 180, 0),
				Radius = RADIUS,
				Material = sphere_mat or tile_mat,
				RigidBody = STATIC,
			}
		end

		local swatches = group("swatches")

		local function swatch(name, x, mat)
			local entity = group(name, swatches)
			shapes.Box{
				Name = "panel",
				Parent = entity,
				Position = Vec3(x, 1.2, -10.5),
				Size = Vec3(2.4, 2.4, 0.1),
				Material = mat,
				RigidBody = STATIC,
			}
			tile(entity, "tile_sphere", x, -8.6, mat)
		end

		shapes.Box{
			Name = "floor",
			Parent = root,
			Position = Vec3(0, -0.5, 72.5),
			Size = Vec3(30, 1, 175),
			Material = material{Color = Color(0.5, 0.5, 0.5, 1), Roughness = 0.8, Metallic = 0},
			RigidBody = STATIC,
		}
		local sweeps = group("sweeps")

		sweep(
			sweeps,
			"roughness_dielectric",
			0,
			function(t)
				return material{Color = Color(0.6, 0.08, 0.06, 1), Roughness = t, Metallic = 0}
			end
		)

		sweep(
			sweeps,
			"roughness_metal",
			-1.2,
			function(t)
				return material{Color = Color(1, 0.78, 0.34, 1), Roughness = t, Metallic = 1}
			end
		)

		sweep(
			sweeps,
			"metallic",
			-2.4,
			function(t)
				return material{Color = Color(0.95, 0.64, 0.54, 1), Roughness = 0.25, Metallic = t}
			end
		)

		sweep(
			sweeps,
			"specular_multiplier",
			-3.6,
			function(t)
				return material{
					Color = Color(0, 0, 0, 1),
					Roughness = 0.15,
					Metallic = 0,
					SpecularMultiplier = math.lerp(t, 0.5, 2),
				}
			end
		)

		sweep(
			sweeps,
			"albedo",
			-4.8,
			function(t)
				return material{Color = Color(t, t, t, 1), Roughness = 0.6, Metallic = 0}
			end
		)

		sweep(
			sweeps,
			"refraction_ior",
			-6,
			function(t)
				return material{
					Color = Color(1, 1, 1, 1),
					Roughness = 0.02,
					Metallic = 0,
					Refraction = 1,
					IndexOfRefraction = math.lerp(t, 1, 2),
				}
			end,
			sphere_on_grid
		)

		local features = group("surface_features")
		local FEATURES_Z = 5.6

		sweep(
			features,
			"clearcoat",
			FEATURES_Z,
			function(t)
				return material{
					Color = Color(0.6, 0.08, 0.06, 1),
					Roughness = 0.5,
					Metallic = 0,
					Clearcoat = t,
					ClearcoatRoughness = 0.05,
				}
			end
		)

		sweep(
			features,
			"clearcoat_roughness",
			FEATURES_Z + 1.2,
			function(t)
				return material{
					Color = Color(0.6, 0.08, 0.06, 1),
					Roughness = 0.5,
					Metallic = 0,
					Clearcoat = 1,
					ClearcoatRoughness = math.lerp(t, 0.02, 0.6),
				}
			end
		)

		sweep(
			features,
			"secondary_specular",
			FEATURES_Z + 2.4,
			function(t)
				return material{
					Color = Color(0.1, 0.25, 0.6, 1),
					Roughness = 0.7,
					Metallic = 0,
					SecondarySpecular = t,
					SecondarySpecularRoughness = 0.08,
				}
			end
		)

		sweep(
			features,
			"secondary_specular_roughness",
			FEATURES_Z + 3.6,
			function(t)
				return material{
					Color = Color(0.1, 0.25, 0.6, 1),
					Roughness = 0.9,
					Metallic = 0,
					SecondarySpecular = 1,
					SecondarySpecularRoughness = math.lerp(t, 0.05, 0.6),
				}
			end
		)

		sweep(
			features,
			"sheen",
			FEATURES_Z + 4.8,
			function(t)
				return material{
					Color = Color(0.25, 0.04, 0.3, 1),
					Roughness = 0.9,
					Metallic = 0,
					Sheen = t,
					SheenRoughness = 0.4,
				}
			end
		)

		sweep(
			features,
			"specular_tint",
			FEATURES_Z + 6,
			function(t)
				return material{
					Color = Color(0.7, 0.12, 0.08, 1),
					Roughness = 0.25,
					Metallic = 0,
					SpecularTint = t,
				}
			end
		)

		local refraction = group("refraction")
		local REFRACTION_Z = 13.4
		local PANE_SPACING = 1.6

		sweep(
			refraction,
			"refraction_roughness",
			REFRACTION_Z,
			function(t)
				return material{
					Color = Color(1, 1, 1, 1),
					Roughness = t,
					Metallic = 0,
					Refraction = 1,
					IndexOfRefraction = 1.5,
				}
			end,
			sphere_on_grid
		)

		sweep(
			refraction,
			"refraction_ior_panes",
			REFRACTION_Z + PANE_SPACING,
			function(t)
				return material{
					Color = Color(1, 1, 1, 1),
					Roughness = 0.02,
					Metallic = 0,
					Refraction = 1,
					IndexOfRefraction = math.lerp(t, 1, 2),
					RefractionThickness = 0.02,
				}
			end,
			pane
		)

		sweep(
			refraction,
			"refraction_roughness_panes",
			REFRACTION_Z + PANE_SPACING * 2,
			function(t)
				return material{
					Color = Color(1, 1, 1, 1),
					Roughness = t,
					Metallic = 0,
					Refraction = 1,
					IndexOfRefraction = 1.5,
					RefractionThickness = 0.02,
				}
			end,
			pane
		)

		sweep(
			refraction,
			"diamond_dispersion",
			REFRACTION_Z + PANE_SPACING * 3,
			function(t)
				return material{
					Color = Color(1, 1, 1, 1),
					Roughness = 0.002,
					Metallic = 0,
					Refraction = 1,
					IndexOfRefraction = 2.42,
					AbbeNumber = t == 0 and 0 or math.lerp(t, 55, 10),
				}
			end,
			gem_on_grid
		)

		local transmission = group("transmission")
		local TRANSMISSION_Z = REFRACTION_Z + PANE_SPACING * 5
		local RING_RADIUS = 1.6
		local RING_SHEETS = 9
		local RING_STEP = math.rad(40)

		local function ring(name, x, build)
			local entity = group(name, transmission)
			local lamp = Entity.New{Name = name .. "_light", Parent = entity}
			lamp:AddComponent("transform"):SetPosition(Vec3(x, 0.6, TRANSMISSION_Z))
			lamp:AddComponent("light_point"):SetLumen(8000)

			for i = 0, RING_SHEETS - 1 do
				local angle = i * RING_STEP
				sheet(
					entity,
					name .. "_" .. i,
					x + math.sin(angle) * RING_RADIUS,
					TRANSMISSION_Z + math.cos(angle) * RING_RADIUS,
					build(i / (RING_SHEETS - 1)),
					math.deg(angle) + 180
				)
			end
		end

		ring("transmission_amount", -5, function(t)
			return material{
				Color = Color(0.45, 0.6, 0.2, 1),
				Roughness = 1,
				Metallic = 0,
				DoubleSided = true,
				DiffuseTransmission = t,
				TransmissionScattering = 0,
			}
		end)

		ring("transmission_scattering", 0, function(t)
			return material{
				Color = Color(0.45, 0.6, 0.2, 1),
				Roughness = 1,
				Metallic = 0,
				DoubleSided = true,
				DiffuseTransmission = 0.6,
				TransmissionScattering = t,
			}
		end)

		ring("transmission_medium", 10, function(t)
			local leaf = material{
				Color = Color(0.45, 0.6, 0.2, 1),
				Roughness = 1,
				Metallic = 0,
				DoubleSided = true,
			}
			leaf:SetTransmissionMedium("leaf", math.lerp(t, 0.00008, 0.0006))
			return leaf
		end)

		ring("transmission_color", 5, function(t)
			return material{
				Color = Color(0.7, 0.7, 0.7, 1),
				Roughness = 1,
				Metallic = 0,
				DoubleSided = true,
				DiffuseTransmission = 0.6,
				TransmissionScattering = 0.4,
				TransmissionColor = Color(1, math.lerp(t, 1, 0.15), math.lerp(t, 1, 0.1), 1),
			}
		end)

		local subsurface = group("subsurface")
		local SUBSURFACE_Z = TRANSMISSION_Z + 4.8
		local SKIN_RADIUS = 0.12

		local function skin_sphere(parent, name, x, z, mat)
			shapes.Sphere{
				Name = name,
				Parent = parent,
				Position = Vec3(x, SKIN_RADIUS, z),
				Radius = SKIN_RADIUS,
				Material = mat,
				RigidBody = STATIC,
			}
		end

		local bar = material{Color = Color(0.05, 0.05, 0.05, 1), Roughness = 0.8, Metallic = 0}

		local function skin_slab(parent, name, x, z, mat)
			shapes.Box{
				Name = name,
				Parent = parent,
				Position = Vec3(x, 0.02, z),
				Size = Vec3(1, 0.04, 1),
				Material = mat,
				RigidBody = STATIC,
			}
			shapes.Box{
				Name = name .. "_bar",
				Parent = parent,
				Position = Vec3(x + 0.3, 0.3, z),
				Size = Vec3(0.06, 0.6, 1),
				Material = bar,
				RigidBody = STATIC,
			}
		end

		sweep(
			subsurface,
			"subsurface",
			SUBSURFACE_Z,
			function(t)
				return material{
					Color = Color(0.8, 0.45, 0.35, 1),
					Roughness = 0.55,
					Metallic = 0,
					SpecularMultiplier = 0.5,
					Subsurface = t,
				}
			end,
			skin_slab
		)

		sweep(
			subsurface,
			"subsurface_skin_tone",
			SUBSURFACE_Z + 1.2,
			function(t)
				return material{
					Color = [[
						float3 bands[4] = float3[4](float3(0.8, 0.45, 0.35), float3(0.33, 0.18, 0.12), float3(0.15, 0.3, 0.45), float3(0.85, 0.8, 0.6));
						return float4(bands[int(frac(uv.x * 2.0) * 4.0)], 1.0);
					]],
					Roughness = 0.55,
					Metallic = 0,
					SpecularMultiplier = 0.5,
					Subsurface = 1,
					SubsurfaceSkinTone = t,
				}
			end,
			skin_sphere
		)

		local TRANSLUCENT_RADIUS = 0.25

		local function translucent_sphere(parent, name, x, z, mat)
			shapes.Sphere{
				Name = name,
				Parent = parent,
				Position = Vec3(x, TRANSLUCENT_RADIUS, z),
				Radius = TRANSLUCENT_RADIUS,
				Material = mat,
				RigidBody = STATIC,
			}
		end

		sweep(
			subsurface,
			"subsurface_radius_wax",
			SUBSURFACE_Z + 2.4,
			function(t)
				return material{
					Color = Color(0.9, 0.78, 0.5, 1),
					Roughness = 0.4,
					Metallic = 0,
					Subsurface = 1,
					SubsurfaceColor = Color(1, 0.7, 0.35, 1),
					SubsurfaceRadius = math.lerp(t, 1, 16),
				}
			end,
			translucent_sphere
		)

		sweep(
			subsurface,
			"subsurface_radius_marble",
			SUBSURFACE_Z + 3.6,
			function(t)
				return material{
					Color = Color(0.9, 0.9, 0.88, 1),
					Roughness = 0.2,
					Metallic = 0,
					Subsurface = 1,
					SubsurfaceColor = Color(1, 0.9, 0.85, 1),
					SubsurfaceRadius = math.lerp(t, 1, 16),
				}
			end,
			translucent_sphere
		)

		local subsurface_media = group("subsurface_medium", subsurface)

		for i, entry in ipairs{
			{"skin", 0.5},
			{"skin", 1},
			{"skin", 2},
			{"marble", 0.5},
			{"marble", 1},
			{"marble", 2},
		} do
			local subsurface_material = material{
				Color = entry[1] == "skin" and Color(0.85, 0.65, 0.55, 1) or Color(0.9, 0.9, 0.88, 1),
				Roughness = 0.4,
				Metallic = 0,
				SpecularMultiplier = 0.5,
			}
			subsurface_material:SetSubsurfaceMedium(entry[1], entry[2])
			translucent_sphere(
				subsurface_media,
				"subsurface_medium_" .. i,
				(i - 3.5) * 1.2,
				SUBSURFACE_Z + 4.8,
				subsurface_material
			)
		end

		local medium = group("medium")
		local MEDIUM_Z = SUBSURFACE_Z + 5.8

		local function medium_block(parent, name, x, z, mat)
			shapes.Box{
				Name = name,
				Parent = parent,
				Position = Vec3(x, 0.55, z),
				Size = Vec3(1, 1.1, 2),
				Material = mat,
				RigidBody = STATIC,
			}
		end

		sweep(
			medium,
			"medium_density",
			MEDIUM_Z,
			function(t)
				return material{
					Color = Color(1, 1, 1, 1),
					Roughness = 0.05,
					Metallic = 0,
					SpecularMultiplier = 0.45,
					Medium = "ice",
					MediumDensity = math.lerp(t, 0.2, 3.2),
				}
			end,
			medium_block
		)

		sweep(
			medium,
			"medium_porosity",
			MEDIUM_Z + 2.6,
			function(t)
				return material{
					Color = Color(1, 1, 1, 1),
					Roughness = 0.05,
					Metallic = 0,
					SpecularMultiplier = 0.45,
					Medium = "ice",
					MediumDensity = 3.2,
					MediumPorosity = t,
				}
			end,
			medium_block
		)

		sweep(
			medium,
			"medium_refraction",
			MEDIUM_Z + 5.2,
			function(t)
				return material{
					Color = Color(1, 1, 1, 1),
					Roughness = 0.02,
					Metallic = 0,
					Refraction = 1,
					IndexOfRefraction = 1.31,
					Medium = "ice",
					MediumDensity = math.lerp(t, 0.2, 3.2),
				}
			end,
			sphere_on_grid
		)

		local SCATTERING_SCALES = {0, 1, 4, 16}
		local scattering_row = group("medium_scattering", medium)

		for i, scale in ipairs(SCATTERING_SCALES) do
			local preset = table.shallow_copy(media.presets.ice)
			preset.Scattering = media.presets.ice.Scattering * scale
			media.presets["ice_scattering_" .. i] = preset
			medium_block(
				scattering_row,
				"medium_scattering_" .. (i - 1),
				(i - (#SCATTERING_SCALES + 1) / 2) * SPACING,
				MEDIUM_Z + 7.8,
				material{
					Color = Color(1, 1, 1, 1),
					Roughness = 0.05,
					Metallic = 0,
					SpecularMultiplier = 0.45,
					Medium = "ice_scattering_" .. i,
					MediumDensity = 1.4,
				}
			)
		end

		local ice_boxes = group("ice_boxes")
		local BOX_Z = 120
		local BOX_SIZE = 3
		local BOX_WALL = 0.2
		local ice_wall = material{
			Color = Color(1, 1, 1, 1),
			Roughness = 0.05,
			Metallic = 0,
			SpecularMultiplier = 0.45,
			Medium = "ice",
			MediumDensity = 3.2,
			MediumThickness = BOX_WALL,
		}

		local function add_cube_faces(poly, half, inward)
			local axes = {Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)}

			for axis = 1, 3 do
				local u = axes[axis % 3 + 1]
				local v = axes[(axis + 1) % 3 + 1]

				for _, sign in ipairs{-1, 1} do
					local outward = axes[axis] * sign
					local normal = inward and -outward or outward
					local center = outward * half
					local corners = {
						center - u * half - v * half,
						center + u * half - v * half,
						center + u * half + v * half,
						center - u * half + v * half,
					}
					local uvs = {Vec2(0, 0), Vec2(1, 0), Vec2(1, 1), Vec2(0, 1)}

					for _, triangle in ipairs{{1, 2, 3}, {1, 3, 4}} do
						local a, b, c = triangle[1], triangle[2], triangle[3]

						if (corners[b] - corners[a]):GetCross(corners[c] - corners[a]):GetDot(normal) < 0 then
							b, c = c, b
						end

						for _, k in ipairs{a, c, b} do
							poly:AddVertex{pos = corners[k], uv = uvs[k], normal = normal}
						end
					end
				end
			end
		end

		local function add_sphere_faces(poly, radius, inward)
			local longitudes, latitudes = 48, 24

			local function point(i, j)
				local theta = j / latitudes * math.pi
				local phi = i / longitudes * math.pi * 2
				local direction = Vec3(
					math.sin(theta) * math.cos(phi),
					math.cos(theta),
					math.sin(theta) * math.sin(phi)
				)
				return {
					pos = direction * radius,
					direction = direction,
					uv = Vec2(i / longitudes, j / latitudes),
				}
			end

			for j = 0, latitudes - 1 do
				for i = 0, longitudes - 1 do
					local quad = {point(i, j), point(i + 1, j), point(i + 1, j + 1), point(i, j + 1)}

					for _, triangle in ipairs{{1, 2, 3}, {1, 3, 4}} do
						local a, b, c = triangle[1], triangle[2], triangle[3]
						local face = (quad[b].pos - quad[a].pos):GetCross(quad[c].pos - quad[a].pos)

						if face:GetLengthSquared() > 1e-12 then
							local outward = quad[a].direction + quad[b].direction + quad[c].direction

							if face:GetDot(inward and -outward or outward) < 0 then b, c = c, b end

							for _, k in ipairs{a, c, b} do
								poly:AddVertex{
									pos = quad[k].pos,
									uv = quad[k].uv,
									normal = inward and -quad[k].direction or quad[k].direction,
								}
							end
						end
					end
				end
			end
		end

		local function ice_sphere(name, x)
			local sphere = group(name, ice_boxes)
			shapes.Polygon{
				Name = "shell",
				Parent = sphere,
				Position = Vec3(x, BOX_SIZE / 2, BOX_Z),
				Polygon = function(poly)
					add_sphere_faces(poly, BOX_SIZE / 2, false)
					add_sphere_faces(poly, BOX_SIZE / 2 - BOX_WALL, true)
				end,
				Material = ice_wall,
				RigidBody = false,
			}
			return sphere
		end

		local function ice_box(name, x)
			local box = group(name, ice_boxes)
			shapes.Polygon{
				Name = "shell",
				Parent = box,
				Position = Vec3(x, BOX_SIZE / 2, BOX_Z),
				Polygon = function(poly)
					add_cube_faces(poly, BOX_SIZE / 2, false)
					add_cube_faces(poly, BOX_SIZE / 2 - BOX_WALL, true)
				end,
				Material = ice_wall,
				RigidBody = false,
			}
			return box
		end

		local function box_light(parent, name, position, color)
			local lamp = Entity.New{Name = name, Parent = parent}
			lamp:AddComponent("transform"):SetPosition(position)
			local light = lamp:AddComponent("light_point")
			light:SetColor(color)
			light:SetLumen(20000)
			light:SetSourceRadius(0.1)
		end

		local lit_box = ice_box("ice_box_lit_inside", -3)
		box_light(lit_box, "red_light", Vec3(-3.45, 1.1, BOX_Z), Color(1, 0.1, 0.05, 1))
		box_light(lit_box, "green_light", Vec3(-2.55, 1.1, BOX_Z), Color(0.1, 1, 0.1, 1))
		ice_box("ice_box_lit_outside", 3)
		local lit_sphere = ice_sphere("ice_sphere_lit_inside", -9)
		box_light(lit_sphere, "red_light", Vec3(-9.45, 1.1, BOX_Z), Color(1, 0.1, 0.05, 1))
		box_light(lit_sphere, "green_light", Vec3(-8.55, 1.1, BOX_Z), Color(0.1, 1, 0.1, 1))
		ice_sphere("ice_sphere_lit_outside", 9)
		local water_media = group("water_media")
		local TANK_Z = 132
		local TANK_SIZE = 3.2
		local TANK_DEPTH = 1.2
		local tank_wall = material{Color = Color(0.6, 0.6, 0.62, 1), Roughness = 0.8, Metallic = 0}
		local tank_object = material{Color = Color(0.85, 0.85, 0.85, 1), Roughness = 0.5, Metallic = 0}

		local function water_tank(name, x, medium_name)
			local tank = group(name, water_media)
			local height = TANK_DEPTH + 0.3

			for _, wall in ipairs{
				{Vec3(0, height / 2, TANK_SIZE / 2 + 0.05), Vec3(TANK_SIZE + 0.2, height, 0.1)},
				{Vec3(0, height / 2, -TANK_SIZE / 2 - 0.05), Vec3(TANK_SIZE + 0.2, height, 0.1)},
				{Vec3(TANK_SIZE / 2 + 0.05, height / 2, 0), Vec3(0.1, height, TANK_SIZE)},
				{Vec3(-TANK_SIZE / 2 - 0.05, height / 2, 0), Vec3(0.1, height, TANK_SIZE)},
			} do
				shapes.Box{
					Name = "wall",
					Parent = tank,
					Position = wall[1] + Vec3(x, 0, TANK_Z),
					Size = wall[2],
					Material = tank_wall,
					RigidBody = STATIC,
				}
			end

			Entity.New{
				Name = "water",
				Parent = tank,
				transform = {Position = Vec3(x, TANK_DEPTH, TANK_Z)},
				water_volume = {
					Size = Vec3(TANK_SIZE, TANK_DEPTH, TANK_SIZE),
					Medium = medium_name,
					WaveHeight = 0.02,
					WaveLength = 0.6,
					Foam = 0,
				},
			}

			for i, depth in ipairs{0.15, 0.55} do
				shapes.Sphere{
					Name = "submerged_" .. i,
					Parent = tank,
					Position = Vec3(x + (i - 1.5) * 1.1, depth, TANK_Z),
					Radius = 0.3,
					Material = tank_object,
					RigidBody = STATIC,
				}
			end

			local lamp = Entity.New{Name = "lamp", Parent = tank}
			lamp:AddComponent("transform"):SetPosition(Vec3(x, 0.4, TANK_Z + 1.1))
			lamp:AddComponent("light_point"):SetLumen(3000)
		end

		for i, medium_name in ipairs{"lake", "pool", "swamp", "glacial"} do
			water_tank("water_tank_" .. medium_name, (i - 2.5) * 4.5, medium_name)
		end

		local fog_media = group("fog_volumes")
		local FOG_Z = 142

		for i, medium_name in ipairs{"fog", "steam", "smoke", "dust"} do
			local x = (i - 2.5) * 4.5
			local volume = group("fog_volume_" .. medium_name, fog_media)
			Entity.New{
				Name = "fog",
				Parent = volume,
				transform = {Position = Vec3(x, 1.6, FOG_Z)},
				fluid_volume = {
					Simulation = "procedural",
					Fill = 1,
					Resolution = 32,
					Floor = false,
					Obstacles = false,
					Size = Vec3(3.4, 3.2, 3.4),
					Medium = medium_name,
					Density = 0.35,
					EdgeSoftness = 0.6,
				},
			}
			shapes.Sphere{
				Name = "inside",
				Parent = volume,
				Position = Vec3(x, 0.5, FOG_Z),
				Radius = 0.5,
				Material = tank_object,
				RigidBody = STATIC,
			}
			local lamp = Entity.New{Name = "lamp", Parent = volume}
			lamp:AddComponent("transform"):SetPosition(Vec3(x + 1.1, 1.4, FOG_Z))
			lamp:AddComponent("light_point"):SetLumen(5000)
		end

		swatch(
			"roughness_gradient",
			-8.75,
			material{
				Color = Color(0.95, 0.95, 0.95, 1),
				Roughness = "return float4(uv.x);",
				Metallic = 1,
			}
		)
		swatch(
			"metallic_gradient",
			-6.25,
			material{
				Color = Color(1, 0.78, 0.34, 1),
				Roughness = 0.3,
				Metallic = "return float4(uv.x);",
			}
		)
		swatch(
			"roughness_metallic_grid",
			-3.75,
			material{
				Color = Color(0.9, 0.9, 0.9, 1),
				Roughness = "return float4(uv.y);",
				Metallic = "return float4(uv.x);",
			}
		)
		swatch(
			"worn_paint",
			-1.25,
			material{
				Color = [[
					float wear = paint_wear(uv);
					float3 paint = float3(0.05, 0.12, 0.3) * lerp(0.85, 1.1, fbm(uv, 40.0, 3));
					return float4(lerp(lerp(paint, float3(0.3, 0.07, 0.04), min(wear, 1.0)), float3(0.56, 0.57, 0.58), max(wear - 1.0, 0.0)), 1.0);
				]],
				Metallic = "return float4(max(paint_wear(uv) - 1.0, 0.0));",
				Roughness = [[
					float wear = paint_wear(uv);
					return float4(lerp(lerp(0.35, 0.5, fbm(uv, 24.0, 4)), lerp(0.6, 0.3, wear - 1.0), step(0.5, wear)));
				]],
				Normal = normal_map("-paint_wear", "3.0"),
			}
		)
		swatch(
			"hammered_metal",
			1.25,
			material{
				Color = Color(0.56, 0.57, 0.58, 1),
				Roughness = "return float4(lerp(0.2, 0.35, fbm(uv, 16.0, 4)));",
				Metallic = 1,
				Normal = normal_map("dents_height", "lerp(1.0, 40.0, uv.x)"),
			}
		)
		swatch(
			"brushed_metal",
			3.75,
			material{
				Color = Color(0.91, 0.92, 0.92, 1),
				Metallic = 1,
				Roughness = "return float4(lerp(0.2, 0.35, brushed_height(uv)));",
				Normal = normal_map("brushed_height", "2.0"),
			}
		)
		swatch(
			"scratched_copper",
			6.25,
			material{
				Color = "return float4(float3(0.95, 0.64, 0.54) * lerp(0.75, 1.0, fbm(uv, 6.0, 5)), 1.0);",
				Metallic = 1,
				Roughness = "return float4(lerp(lerp(0.15, 0.4, fbm(uv, 8.0, 6)), 0.5, 1.0 - scratches_height(uv)));",
				Normal = normal_map("scratches_height", "20.0"),
			}
		)
		swatch(
			"specular_mask",
			8.75,
			material{
				Color = Color(0.02, 0.02, 0.02, 1),
				Roughness = "return float4(uv.x);",
				RoughnessMultiplier = 0.2,
				Metallic = 0,
				SpecularFromRoughnessMask = true,
				RoughnessMaskOnlyScalesSpecular = true,
				InvertRoughnessTexture = true,
				SpecularMultiplier = 2,
			}
		)
		local FRONT = 3.2
		local front = group("front_tiles")
		tile(front, "sand", -5, FRONT, assets.Load("materials/examples/sand.lua"))
		tile(front, "snow", -2.5, FRONT, assets.Load("materials/examples/snow.lua"))
		tile(
			front,
			"glass",
			0,
			FRONT,
			grid,
			material{
				Color = Color(0.3, 0.65, 0.35, 1),
				Roughness = 0.02,
				Metallic = 0,
				Refraction = 1,
				IndexOfRefraction = 1.52,
			}
		)
		tile(
			front,
			"diamond",
			2.5,
			FRONT,
			grid,
			material{
				Color = Color(1, 1, 1, 1),
				Roughness = 0.002,
				Metallic = 0,
				Refraction = 1,
				IndexOfRefraction = 2.42,
				AbbeNumber = 55,
			}
		)
		shapes.Box{
			Name = "leaf",
			Parent = front,
			Position = Vec3(5, 0.8, FRONT),
			Size = Vec3(0.9, 1.5, 0.002),
			Material = material{
				Color = [[
					float3 leaf = lerp(float3(0.05, 0.14, 0.02), float3(0.16, 0.25, 0.06), leaf_veins(uv)) * lerp(0.85, 1.1, fbm(uv, 8.0, 4));
					return float4(leaf, leaf_mask(uv));
				]],
				AlphaTest = true,
				Roughness = 0.45,
				Metallic = 0,
				DiffuseTransmission = 0.5,
				Transmission = "return float4(1.0 - leaf_veins(uv) * 0.6);",
				TransmissionColor = Color(0.55, 1, 0.1, 1),
				TransmissionScattering = 0.6,
			},
			RigidBody = STATIC,
		}
		local aliasing = group("aliasing")
		local ALIAS_X = 9.5
		local bearings = group("bearings", aliasing)
		local bearing = material{Color = Color(0.95, 0.95, 0.95, 1), Roughness = 0.05, Metallic = 1}

		for x = 0, 29 do
			for z = 0, 29 do
				shapes.Sphere{
					Name = "bearing_" .. x .. "_" .. z,
					Parent = bearings,
					Position = Vec3(ALIAS_X - 2.2 + x * 0.04, 0.01, 2.2 - z * 0.04),
					Radius = 0.01,
					Material = bearing,
					RigidBody = false,
					CastShadows = false,
				}
			end
		end

		local pipes = group("pipes", aliasing)
		local pipe = material{Color = Color(0.56, 0.57, 0.58, 1), Roughness = 0.1, Metallic = 1}

		for i = 0, 59 do
			shapes.Capsule{
				Name = "pipe_" .. i,
				Parent = pipes,
				Position = Vec3(ALIAS_X + 1.2, 0.005, 2.2 - i * 0.02),
				Rotation = QuatDeg3(0, 0, 90),
				Radius = 0.005,
				Height = 1.6,
				Material = pipe,
				RigidBody = STATIC,
				CastShadows = false,
			}
		end

		shapes.Box{
			Name = "corrugated_sheet",
			Parent = aliasing,
			Position = Vec3(ALIAS_X + 1.5, 0.01, -3),
			Size = Vec3(3.2, 0.02, 3.2),
			Material = material{
				Color = Color(0.9, 0.9, 0.9, 1),
				Roughness = 0.1,
				Metallic = 1,
				Normal = normal_map("corrugated_height", "4.0"),
			},
			RigidBody = STATIC,
		}
		local bumpy = material{
			Color = Color(0.04, 0.04, 0.04, 1),
			Roughness = 0.1,
			Metallic = 0,
			Normal = normal_map("fine_bumps_height", "20.0"),
		}
		local bumpy_spheres = group("bumpy_spheres", aliasing)

		for i, z in ipairs{0, -6, -12} do
			shapes.Sphere{
				Name = "bumpy_sphere_" .. i,
				Parent = bumpy_spheres,
				Position = Vec3(ALIAS_X + 4, 0.3, z),
				Radius = 0.3,
				Material = bumpy,
				RigidBody = STATIC,
			}
		end

		for _, station in ipairs{
			{"swatches", -9, "texture swatches: panels and spheres"},
			{"sweeps", 0, "roughness, metallic, specular and clearcoat sweeps"},
			{
				"features",
				FEATURES_Z,
				"normal maps, height, anisotropy and other surface features",
			},
			{"refraction", REFRACTION_Z, "glass panes, gems and refraction sweeps"},
			{
				"transmission",
				TRANSMISSION_Z,
				"rings of thin sheets with diffuse transmission",
			},
			{"subsurface", SUBSURFACE_Z, "skin, wax and other subsurface sweeps"},
			{"medium", MEDIUM_Z, "participating media inside closed shapes"},
			{"ice", BOX_Z, "ice boxes"},
			{"water", TANK_Z, "water tanks of different media"},
			{"fog", FOG_Z, "fog volumes"},
			{
				"aliasing",
				2,
				"tiny bearings, thin pipes, corrugated metal and fine bumps (to the right)",
			},
		} do
			seg:Station(station[1], Vec3(-13, 0, station[2]), {station[3]})
		end
	end,
}
