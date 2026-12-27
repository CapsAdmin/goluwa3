local ffi = require("ffi")
local render3d = import("goluwa/render3d/render3d.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local vegetation_pushers = import("goluwa/render3d/scatter/vegetation_pushers.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local glsl_meta = import("goluwa/render/glsl_metadata.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
local snow_ridges = import("goluwa/render3d/weather/snow_ridges.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local deformation = {}
-- what sways droops under lying snow while the air is still (wind shakes it off): each point drops by the square of
-- how far it is from the plant's middle over its crown's radius, times SNOW_SAG at full load, so a crown hangs at its
-- edge and opens up while its branches, twigs and leaf cards stay joined. Full load is SNOW_SAG_DEPTH of snow, and it
-- fades out between the two wind speeds
deformation.SNOW_SAG = 0.3
deformation.SNOW_SAG_DEPTH = 0.5
deformation.SNOW_SAG_CALM = 2
deformation.SNOW_SAG_WINDY = 8
local snow_sag = {value = 0, version = 0}

local function update_snow_sag()
	local value = deformation.SNOW_SAG * math.min(surface_weather.snow_depth / deformation.SNOW_SAG_DEPTH, 1) * (
			1 - math.smoothstep(deformation.SNOW_SAG_CALM, deformation.SNOW_SAG_WINDY, atmosphere.GetWind():GetLength())
		)
	value = math.floor(value * 256 + 0.5) / 256

	if value ~= snow_sag.value then
		snow_sag.value = value
		snow_sag.version = snow_sag.version + 1
	end
end

local function get_material()
	return render3d.GetMaterial()
end

local function get_previous_positions(polygon)
	local mesh = polygon and polygon.mesh
	return mesh and mesh ~= NULL and mesh.vertex_buffer.previous_positions
end

pvars.StartGroup("Rendering", "Wind", {store = false})
local still_version = 0
local still_pixels = pvars.Setup2{
	key = "r_wind_still_pixels",
	default = 2,
	min = 0,
	help = "a plant whose movement in the wind spans fewer pixels than this stands still in the pose it has at time 0 (its lean, without the sway and the flutter), over a band of twice that. far plants only shimmer. 0 moves every plant at every distance",
	callback = function()
		still_version = still_version + 1
	end,
}
pvars.EndGroup()

do
	local FIELDS = {
		{"Time", "float", "float Time;"},
		{"PrevTime", "float", "float PrevTime;"},
		{"DetailTime", "float", "float DetailTime;"},
		{"PrevDetailTime", "float", "float PrevDetailTime;"},
		{"MainBending", "float", "float MainBending;"},
		{"BendHeight", "float", "float BendHeight;"},
		{"BendSpeed", "float", "float BendSpeed;"},
		{"BendDirection", "vec3", "float BendDirection[3];"},
		{"Wind", "vec3", "float Wind[3];"},
		{"GustResponse", "float", "float GustResponse;"},
		{"DetailBending", "int", "int DetailBending;"},
		{"DetailFrequency", "float", "float DetailFrequency;"},
		{"DetailLeafAmplitude", "float", "float DetailLeafAmplitude;"},
		{"DetailBranchAmplitude", "float", "float DetailBranchAmplitude;"},
		{"DetailPhase", "float", "float DetailPhase;"},
		{"Motion", "float", "float Motion;"},
		{"PushBending", "float", "float PushBending;"},
		{"PushRadius", "float", "float PushRadius;"},
		{"PushersLow", "int", "int PushersLow;"},
		{"PushersHigh", "int", "int PushersHigh;"},
		{"HasRoot", "float", "float HasRoot;"},
		{"RootFlex", "float", "float RootFlex;"},
		{"RootPivot", "vec3", "float RootPivot[3];"},
		{"RootMid", "vec3", "float RootMid[3];"},
		{"RootTip", "vec3", "float RootTip[3];"},
		{"PreviousPositionsLow", "int", "int PreviousPositionsLow;"},
		{"PreviousPositionsHigh", "int", "int PreviousPositionsHigh;"},
		{"ExtrasLow", "int", "int ExtrasLow;"},
		{"ExtrasHigh", "int", "int ExtrasHigh;"},
		{"SnowLow", "int", "int SnowLow;"},
		{"SnowHigh", "int", "int SnowHigh;"},
		{"SnowSag", "float", "float SnowSag;"},
		{"WrinkleBend", "float", "float WrinkleBend;"},
	}
	local DETAIL_BENDING_MODES = {none = 0, leaves = 1, grass = 2, threads = 3}
	local MAIN_MOTION = 0.015 * 12 * 0.45
	local DETAIL_MOTION = 2
	local BEND_RESPONSE = 0.25
	local MAX_DETAIL_BENDING = 6
	local DETAIL_SPEED = 0.3
	local BEND_PER_HEIGHT = 0.25
	local MAX_BENDING = 7
	-- the wind where the lean of a plant of Bending 1 (a tree) is half way to its most; a material's Bending is how
	-- flexible it is: it divides this speed and multiplies how far the plant can lean, so grass and herbs (about 3)
	-- lean well over in a breeze that hardly moves a tree
	local BENDING_SPEED = 22
	local LEAN_EXPONENT = 1.6
	-- a plant feels the wind at about two thirds of its height; one without a height (leaf cards) at this height
	local PLANT_WIND_SHARE = 2 / 3
	local UNSIZED_PLANT_HEIGHT = 1

	function deformation.GetBlockDecl()
		local fields = {}

		for i, field in ipairs(FIELDS) do
			fields[i] = field[3]
		end

		return ([[
			struct {
				%s
			}
		]]):format(table.concat(fields, "\n\t\t\t\t"))
	end

	function deformation.BuildUniformDeclaration(binding_index)
		local fields = {}

		for i, field in ipairs(FIELDS) do
			fields[i] = "\t\t\t\t" .. glsl_meta.slang_type(field[2]) .. " " .. field[1] .. ";"
		end

		return (
			[[
				struct VertexAnimation_t {
			%s
				};
[vk::binding(%d, 0)] ConstantBuffer<VertexAnimation_t> vertex_animation;
		]]
		):format(binding_index, table.concat(fields, "\n"))
	end

	function deformation.GetBlock()
		local block = {}

		for i, field in ipairs(FIELDS) do
			block[i] = {field[1], field[2]}
		end

		return block
	end

	-- how far, in meters, the wind moves the farthest vertex of a filled record
	function deformation.GetMotion(block)
		local motion = block.MainBending * MAIN_MOTION

		if block.DetailBending ~= 0 and block.BendSpeed > 0 then
			local strength = block.BendSpeed * block.DetailFrequency

			if block.DetailBending == 2 then
				strength = strength * (block.BendHeight > 0 and block.BendHeight or 1)
			end

			local amplitude = strength < 0.5 and strength * 2 or math.sqrt(strength * 2)
			motion = motion + DETAIL_MOTION * amplitude * math.max(block.DetailLeafAmplitude, block.DetailBranchAmplitude)

			if block.DetailBending == 3 then
				motion = motion + amplitude * block.DetailBranchAmplitude * block.BendHeight
			end
		end

		return motion
	end

	function deformation.Fill(block, material, polygon)
		material = material or get_material()
		polygon = polygon or render3d.GetCurrentPolygon3D()
		local height = polygon and polygon:GetBendHeight() or 0
		-- the 10 m wind slowed to where the plant feels it
		local wind = atmosphere.GetWind()
		local factor = wind_field.GetHeightFactor(height > 0 and height * PLANT_WIND_SHARE or UNSIZED_PLANT_HEIGHT)
		local mean_x, mean_y, mean_z = wind.x * factor, wind.y * factor, wind.z * factor
		local wind_x = mean_x * BEND_RESPONSE
		local wind_z = mean_z * BEND_RESPONSE
		local wind_length = math.sqrt(wind_x * wind_x + wind_z * wind_z)
		local detail_speed = DETAIL_SPEED * wind_length * MAX_DETAIL_BENDING / (
				MAX_DETAIL_BENDING + wind_length
			)
		local flex = material:GetBending()
		local lean = (
				math.sqrt(mean_x * mean_x + mean_y * mean_y + mean_z * mean_z) * flex / BENDING_SPEED
			) ^ LEAN_EXPONENT
		local bending = MAX_BENDING * lean / (1 + lean)
		block.Time = atmosphere.GetWindTime()
		block.PrevTime = atmosphere.GetPreviousWindTime()
		block.DetailTime = atmosphere.GetWindDetailTime()
		block.PrevDetailTime = atmosphere.GetPreviousWindDetailTime()
		block.MainBending = height > 0 and bending * flex * height * BEND_PER_HEIGHT or 0
		block.BendHeight = height
		block.BendSpeed = detail_speed
		block.BendDirection[0] = wind_length > 0 and wind_x / wind_length or 1
		block.BendDirection[1] = 0
		block.BendDirection[2] = wind_length > 0 and wind_z / wind_length or 0
		block.Wind[0], block.Wind[1], block.Wind[2] = mean_x, mean_y, mean_z
		-- how much the bending changes with the gusts' share of the mean speed: the same law as the lean, d ln bending / d ln speed
		block.GustResponse = LEAN_EXPONENT / (1 + lean)
		block.DetailBending = DETAIL_BENDING_MODES[material:GetDetailBending()]
		block.DetailFrequency = material:GetBendDetailFrequency()
		block.DetailLeafAmplitude = material:GetBendDetailLeafAmplitude()
		block.DetailBranchAmplitude = material:GetBendDetailBranchAmplitude()
		block.DetailPhase = material:GetBendDetailPhase()
		local motion = deformation.GetMotion(block)
		local pixels = still_pixels:Get()
		block.Motion = pixels > 0 and motion / pixels or 1e9
		block.PushBending = height > 0 and material:GetBending() or 0
		local aabb = polygon and polygon:GetAABB()
		block.PushRadius = aabb and
			aabb.max_x >= aabb.min_x and
			math.max(-aabb.min_x, aabb.max_x, -aabb.min_z, aabb.max_z, 0) or
			0
		block.PushersLow, block.PushersHigh = vegetation_pushers.GetAddress()
		local root = polygon and polygon:GetRootChain()
		block.HasRoot = root and 1 or 0
		block.RootFlex = root and root.flex or 0

		for i = 0, 2 do
			block.RootPivot[i] = root and root.pivot[i + 1] or 0
			block.RootMid[i] = root and root.mid[i + 1] or 0
			block.RootTip[i] = root and root.tip[i + 1] or 0
		end

		local mesh = polygon and polygon.mesh
		local valid = mesh and mesh ~= NULL and mesh:IsValid()
		local previous = valid and mesh.vertex_buffer.previous_positions
		local address = previous and previous:GetDeviceAddress() or 0ULL
		block.PreviousPositionsLow = ffi.cast("int32_t", bit.band(address, 0xFFFFFFFFULL))
		block.PreviousPositionsHigh = ffi.cast("int32_t", bit.rshift(address, 32))
		address = valid and material:HasVertexAnimation() and mesh:GetExtrasBufferAddress() or 0ULL
		block.ExtrasLow = ffi.cast("int32_t", bit.band(address, 0xFFFFFFFFULL))
		block.ExtrasHigh = ffi.cast("int32_t", bit.rshift(address, 32))
		-- snow ridges on what sways and is solid (bark), not on leaf cards, which would float off their twigs
		local sways = material:GetBending() > 0 or material:GetDetailBending() ~= "none"

		if sways and not material:GetAlphaTest() then
			block.SnowLow, block.SnowHigh = snow_ridges.GetAddress()
		else
			block.SnowLow, block.SnowHigh = 0, 0
		end

		block.SnowSag = sways and snow_sag.value or 0
		block.WrinkleBend = material:GetWrinkleBend()
		return block
	end
end

function deformation.GetStillPixels()
	return still_pixels:Get()
end

function deformation.GetVersion()
	update_snow_sag()
	return atmosphere.GetWindVersion() + still_version + snow_ridges.GetVersion() + snow_sag.version
end

do
	local frame, position, pixel_scale = -1, nil, 0

	function deformation.GetView()
		local now = system.GetFrameNumber()

		if now ~= frame then
			local camera = render3d.GetCamera()
			position = camera:GetPosition()
			pixel_scale = math.abs(camera:BuildProjectionMatrix().m11) * render3d.GetRenderSize().y * 0.5
			frame = now
		end

		return position, pixel_scale
	end
end

function deformation.WriteBlock(self, block)
	return deformation.Fill(block)
end

function deformation.GetUploadKey()
	local material = get_material()

	if not material then return render3d.GetDefaultMaterial() end

	if
		material:HasVertexAnimation() or
		get_previous_positions(render3d.GetCurrentPolygon3D())
	then
		return nil
	end

	return render3d.GetMaterialUploadKey()
end

function deformation.BuildGlsl(world_matrix_expr, camera_position_expr, pixel_scale_expr)
	local still = camera_position_expr and
		(
			[[
				float4x4 world = ]] .. world_matrix_expr .. [[;
				float meters = vertex_animation.Motion * length(world[1].xyz);
				float pixels = meters * ]] .. pixel_scale_expr .. [[ / max(distance(world[3].xyz, ]] .. camera_position_expr .. [[), 0.5);
				return 1.0 - smoothstep(1.0, 2.0, pixels);
		]]
		)
		or
		"return 0.0;"
	return wind_field.GetGLSL() .. [[

			struct VegetationChain {
				float4 pivot;
				float3 mid;
				float3 tip;
			};

			struct VegetationPushers_t { float4 p[]; }; typealias VegetationPushers = Ptr<VegetationPushers_t>;
			struct PreviousPositions_t { float p[]; }; typealias PreviousPositions = Ptr<PreviousPositions_t>;

			// pressed is how much the cloth is pressed together there by the pose, below 0 where it is stretched, in the
			// four directions of a vertex color (material/wrinkles.lua)
			float3 get_previous_local_position(float3 position, uint index, out float4 pressed) {
				uint2 address = uint2(uint(vertex_animation.PreviousPositionsLow), uint(vertex_animation.PreviousPositionsHigh));
				pressed = float4(0.0);

				if (all(address == uint2(0u))) return position;

				PreviousPositions previous = PreviousPositions(packUint2x32(address));
				uint at = index * 4u;
				pressed = unpackSnorm4x8ToFloat(asuint(previous.p[at + 3u])) * 0.5 * vertex_animation.WrinkleBend;
				return float3(previous.p[at], previous.p[at + 1u], previous.p[at + 2u]);
			}

			VegetationPushers get_vegetation_pushers() {
				return VegetationPushers(packUint2x32(uint2(uint(vertex_animation.PushersLow), uint(vertex_animation.PushersHigh))));
			}

			float4 vegetation_push(float3 point, float4 shape, float3 half_size, bool over_root, float3 shared_direction, float reach) {
				float3 q = point - shape.xyz;
				float3 core = max(half_size - float3(shape.w), float3(0.0));
				float3 d = abs(q) - core;
				float3 outside = max(d, float3(0.0));
				float outside_length = length(outside);
				float surface;
				float3 normal;

				if (outside_length > 0.0001) {
					surface = outside_length - shape.w;
					normal = float3(q.x >= 0.0 ? 1.0 : -1.0, q.y >= 0.0 ? 1.0 : -1.0, q.z >= 0.0 ? 1.0 : -1.0) * outside / outside_length;
				} else if (over_root) {
					surface = -(q.y + half_size.y);
					normal = float3(0.0, -1.0, 0.0);
				} else {
					surface = max(d.x, max(d.y, d.z)) - shape.w;

					if (d.x > d.y && d.x > d.z) normal = float3(q.x >= 0.0 ? 1.0 : -1.0, 0.0, 0.0);
					else if (d.y > d.z) normal = float3(0.0, q.y >= 0.0 ? 1.0 : -1.0, 0.0);
					else normal = float3(0.0, 0.0, q.z >= 0.0 ? 1.0 : -1.0);
				}

				float penetration = reach - surface;

				if (penetration <= 0.0) return float4(0.0);

				if (!over_root) normal = normalize(lerp(normal, shared_direction, smoothstep(0.0, -0.4, surface)) + float3(0.0001));

				float t = clamp(penetration / reach, 0.0, 1.0);
				return float4(normal, penetration * t * t * (3.0 - 2.0 * t));
			}

			float3 vegetation_rotate(float3 point, float3 pivot, float3 rotation) {
				float angle = min(length(rotation), 1.0);

				if (angle < 0.0001) return point;

				float3 axis = normalize(rotation);
				float3 arm = point - pivot;
				return pivot + arm * cos(angle) + cross(axis, arm) * sin(angle) + axis * (dot(axis, arm) * (1.0 - cos(angle)));
			}

			float vegetation_polyline_distance(float3 point, float3 a, float3 b, float3 c) {
				float3 ab = b - a;
				float3 bc = c - b;
				float3 on_ab = a + ab * clamp(dot(point - a, ab) / max(dot(ab, ab), 0.000001), 0.0, 1.0);
				float3 on_bc = b + bc * clamp(dot(point - b, bc) / max(dot(bc, bc), 0.000001), 0.0, 1.0);
				return min(distance(point, on_ab), distance(point, on_bc));
			}

			float3 vegetation_polyline_turn(VegetationPushers pushers, int pusher_count, float3 origin, float plant_bound, float plant_height, float3 pivot, float3 mid, float3 tip) {
				float3 chain = tip - pivot;
				float3 chain_direction = dot(chain, chain) > 0.0001 ? normalize(chain) : float3(0.0, 1.0, 0.0);
				float3 turn = float3(0.0);
				float3 chain_center = (pivot + tip) * 0.5;
				float chain_radius = max(distance(chain_center, pivot), distance(chain_center, mid));

				for (int i = 0; i < pusher_count; i++) {
					int base = 1 + i * ]] .. vegetation_pushers.STRIDE .. [[;
					float rounding = pushers.p[base].w;
					float3 half_size = pushers.p[base + 1].xyz;
					float reach = (0.4 + 0.5 * min(max(half_size.x, half_size.z), 1.5)) * pushers.p[0].z;
					float contact_reach = length(max(half_size - float3(rounding), float3(0.0))) + rounding + reach + chain_radius;

					if (distance(chain_center, pushers.p[base].xyz) > contact_reach + pushers.p[base + 1].w) continue;

					for (int j = 0; j < ]] .. vegetation_pushers.POSES .. [[; j++) {
						float4 pose = pushers.p[base + 2 + j];
						float4 shape = float4(pose.xyz, rounding);

						if (pose.w == 0.0 || distance(chain_center, shape.xyz) > contact_reach || distance(origin, shape.xyz) > plant_bound + reach + length(half_size)) continue;

						// a dynamic plant's own collision body would otherwise push it: skip a body of about the plant's height that holds the plant's root
						float3 root_offset = origin - shape.xyz;
						if (abs(root_offset.x) < half_size.x && abs(root_offset.z) < half_size.z && root_offset.y > -half_size.y - 0.3 && root_offset.y < half_size.y && half_size.y * 2.0 > plant_height * 0.3 && half_size.y * 2.0 < plant_height * 1.2) continue;
				
						float2 away = origin.xz - shape.xz;
						float away_length = length(away);
						float3 shared_direction = away_length > 0.001 ? float3(away.x, 0.0, away.y) / away_length : float3(1.0, 0.0, 0.0);
						float3 shared_sideways = shared_direction - chain_direction * dot(shared_direction, chain_direction);
				
						if (dot(shared_sideways, shared_sideways) < 0.09) {
							shared_direction = abs(chain_direction.y) < 0.9 ? normalize(cross(chain_direction, float3(0.0, 1.0, 0.0))) : float3(1.0, 0.0, 0.0);
						}
				
						bool over_root = origin.y < shape.y - half_size.y - 0.05;
						float3 best = float3(0.0);
				
						for (int k = 0; k < 4; k++) {
							float3 sample_point = k == 0 ? lerp(pivot, mid, 0.5) : (k == 1 ? mid : (k == 2 ? lerp(mid, tip, 0.5) : tip));
							float3 sample_arm = sample_point - pivot;
							float4 contact = vegetation_push(sample_point, shape, half_size, over_root, shared_direction, reach);
							float3 candidate = cross(sample_arm, contact.xyz * contact.w) / max(dot(sample_arm, sample_arm), 0.0625);
				
							if (dot(candidate, candidate) > dot(best, best)) best = candidate;
						}
				
						turn += best * pose.w * pushers.p[0].y;
					}
				}

				return turn;
			}

			bool has_vertex_animation() {
				#ifdef VERTEX_ANIMATION_STATIC
				return false;
				#else
				return vertex_animation.MainBending > 0.0 ||
					(vertex_animation.DetailBending != 0 && vertex_animation.BendSpeed > 0.0) ||
					(vertex_animation.PushBending > 0.0 && get_vegetation_pushers().p[0].x > 0.0);
				#endif
			}

			float4 vegetation_smooth_triangle_wave(float4 x) {
				float4 t = abs(frac(x + 0.5) * 2.0 - 1.0);
				return t * t * (3.0 - 2.0 * t);
			}

			float3 get_vertex_animation_offset_at_time(float3 world_pos, float3 world_normal, float4 vertex_color, VegetationChain vertex_chain, float anim_time, float detail_time) {
				if (!has_vertex_animation()) return float3(0.0);

				float4x4 world = ]] .. world_matrix_expr .. [[;
				float3x3 world_matrix3 = float3x3(world);
				float3x3 inv_world_matrix3 = matrix_inverse(world_matrix3);
				float3 origin = world[3].xyz;
				float3 start_pos = mul((world_pos - origin), inv_world_matrix3);
				float3 pos = start_pos;
				float speed = vertex_animation.BendSpeed;
				float instance_phase = frac(sin(dot(origin, float3(12.9898, 78.233, 37.719))) * 43758.5453);
				float2 bend_dir = normalize((mul(vertex_animation.BendDirection, inv_world_matrix3)).xz);
				if (vertex_animation.PushBending > 0.0) {
					VegetationPushers pushers = get_vegetation_pushers();
					int pusher_count = int(pushers.p[0].x);
					float plant_bound = (vertex_animation.PushRadius + vertex_animation.BendHeight) * length(world_matrix3[0]);
					float plant_height = vertex_animation.BendHeight * length(world_matrix3[0]);
					float4 push_color = clamp(vertex_color, 0.0, 1.0);
					float height_fraction = clamp(pos.y / max(vertex_animation.BendHeight, 0.01), 0.0, 1.0);
					float flex = vertex_animation.DetailBending == 0 ? 0.1 : clamp(0.2 + 0.8 * (1.0 - push_color.b) + 0.25 * push_color.r, 0.0, 1.0);
					if (vertex_animation.DetailBending == 2) flex = max(flex, height_fraction * height_fraction);
					bool has_chain = vertex_chain.pivot.w > 0.5;
					float horizontal_radius = length(world_pos.xz - origin.xz);
					float3 pivot = has_chain ? origin + mul(vertex_chain.pivot.xyz, world_matrix3) : float3(origin.x, lerp(origin.y, world_pos.y, smoothstep(0.1, 0.6, horizontal_radius)), origin.z);
					float3 chain_mid = has_chain ? origin + mul(vertex_chain.mid, world_matrix3) : lerp(pivot, world_pos, 0.5);
					float3 chain_tip = has_chain ? origin + mul(vertex_chain.tip, world_matrix3) : world_pos;
					float3 target = world_pos;

					if (has_chain && vertex_animation.HasRoot > 0.5) {
						float3 root_pivot = origin + mul(vertex_animation.RootPivot, world_matrix3);
						float3 root_mid = origin + mul(vertex_animation.RootMid, world_matrix3);
						float3 root_tip = origin + mul(vertex_animation.RootTip, world_matrix3);
						float root_length = distance(root_pivot, root_tip);
						float attached = distance(pivot, root_pivot) > 0.05 ? 1.0 - smoothstep(0.1 * root_length, 0.25 * root_length, vegetation_polyline_distance(pivot, root_pivot, root_mid, root_tip)) : 0.0;

						if (attached > 0.0) {
							float3 root_rotation = vegetation_polyline_turn(pushers, pusher_count, origin, plant_bound, plant_height, root_pivot, root_mid, root_tip) * (vertex_animation.RootFlex * vertex_animation.PushBending * attached);
							target = vegetation_rotate(target, root_pivot, root_rotation);
							pivot = vegetation_rotate(pivot, root_pivot, root_rotation);
							chain_mid = vegetation_rotate(chain_mid, root_pivot, root_rotation);
							chain_tip = vegetation_rotate(chain_tip, root_pivot, root_rotation);
						}
					}

					float3 rotation = vegetation_polyline_turn(pushers, pusher_count, origin, plant_bound, plant_height, pivot, chain_mid, chain_tip) * (flex * vertex_animation.PushBending);
					pos += mul((vegetation_rotate(target, pivot, rotation) - world_pos), inv_world_matrix3);
				}

				if (vertex_animation.DetailBending != 0) {
					float4 color = clamp(vertex_color, 0.0, 1.0);
					bool threads = vertex_animation.DetailBending == 3;
					float edge_atten = threads ? 0.0 : color.r;
					float branch_atten = threads ? color.r : 1.0 - color.b;
					float detail_speed = speed;
					if (vertex_animation.DetailBending == 2) detail_speed *= pos.y;

					float branch_phase = color.g + instance_phase * 7.0;
					float vertex_phase = dot(pos, float3(vertex_animation.DetailPhase + branch_phase));
					float2 waves_in = detail_time + float2(vertex_phase, branch_phase);
					float4 waves = vegetation_smooth_triangle_wave(waves_in.xxyy * float4(1.975, 0.793, 0.375, 0.193)) - 0.5;
					float strength = detail_speed * vertex_animation.DetailFrequency;
					float amplitude = strength < 0.5 ? strength * 2.0 : sqrt(strength * 2.0);
					float2 waves_sum = (waves.xz + waves.yw) * amplitude;
					float3 object_normal = normalize(mul(world_normal, transpose(world_matrix3)));
					float2 facing = object_normal.xz;
					pos.xz += facing * (waves_sum.x + dot(facing, bend_dir) * (amplitude + waves_sum.y) * 0.5) * edge_atten * vertex_animation.DetailLeafAmplitude;
					pos.y += waves_sum.y * branch_atten * vertex_animation.DetailBranchAmplitude;
					pos.xz += bend_dir * ((amplitude + waves_sum.y) * 0.5 * branch_atten * vertex_animation.DetailBranchAmplitude);

					if (threads && vertex_chain.pivot.w > 0.5) {
						float thread_length = max(vertex_chain.pivot.y - vertex_chain.tip.y, 0.2);
						float along_thread = clamp((vertex_chain.pivot.y - start_pos.y) / thread_length, 0.0, 1.0);
						float thread_phase = frac(sin(dot(vertex_chain.pivot.xyz, float3(12.9898, 78.233, 37.719))) * 43758.5453) * 6.2832 + instance_phase * 6.2832;
						float swing = detail_time * 3.1416 / sqrt(thread_length) + thread_phase - along_thread * 1.8;
						float angle = amplitude * vertex_animation.DetailBranchAmplitude;
						float swing_along = angle * (0.6 + 0.5 * sin(swing) + 0.2 * sin(swing * 2.3 + 1.1));
						float swing_across = angle * 0.35 * sin(swing * 0.77 + 2.0);
						float reach = thread_length * (1.0 - color.b);
						pos.xz += (bend_dir * swing_along + float2(-bend_dir.y, bend_dir.x) * swing_across) * reach;
						pos.y += 0.5 * (swing_along * swing_along + swing_across * swing_across) * reach;
					}
				}

				if (vertex_animation.MainBending > 0.0) {
					float2 bend = bend_dir * vertex_animation.MainBending;

					float3 mean = vertex_animation.Wind;
					float2 local_wind = wind_at_coarse(origin, mean, anim_time).xz / max(length(mean.xz), 1e-3);
					float2 world_dir = vertex_animation.BendDirection.xz;
					float gust = (dot(local_wind, world_dir) - 1.0) / ]] .. wind_field.GUST .. [[;
					float turn = dot(local_wind, float2(-world_dir.y, world_dir.x)) / ]] .. wind_field.GUST .. [[;
					float sway_time = anim_time * 6.2832 * 1.2 / sqrt(max(vertex_animation.BendHeight, 0.5)) + instance_phase * 6.2832;
					float strength = 0.6 + 0.4 * gust;
					// gust is the local speed's change over the mean in units of GUST, turn the sideways share likewise; the plant
					// bends by the lean's law with the speed and turns with the wind
					float along = vertex_animation.GustResponse * ]] .. wind_field.GUST .. [[ * gust + 0.15 * strength * sin(sway_time);
					float across = 0.12 * strength * sin(sway_time * 1.13 + 1.3);
					across += ]] .. wind_field.GUST .. [[ * turn;
					bend += (bend_dir * along + float2(-bend_dir.y, bend_dir.x) * across) * vertex_animation.MainBending;
					bend *= 0.015;

					float bend_factor = pos.y / vertex_animation.BendHeight + 1.0;
					bend_factor *= bend_factor;
					bend_factor = bend_factor * bend_factor - bend_factor;
					float len = length(pos);

					if (len > 0.0) {
						float3 bent = pos;
						bent.xz += bend * bend_factor;
						pos = normalize(bent) * len;
					}
				}

				return mul((pos - start_pos), world_matrix3);
			}

			float get_vertex_animation_still() {
				]] .. still .. [[
			}

			float3 get_vertex_animation_offset_still(float3 world_pos, float3 world_normal, float4 vertex_color, VegetationChain vertex_chain, float anim_time, float detail_time) {
				if (!has_vertex_animation()) return float3(0.0);

				float still = get_vertex_animation_still();

				if (still <= 0.0) return get_vertex_animation_offset_at_time(world_pos, world_normal, vertex_color, vertex_chain, anim_time, detail_time);

				float3 at_rest = get_vertex_animation_offset_at_time(world_pos, world_normal, vertex_color, vertex_chain, 0.0, 0.0);

				if (still >= 1.0) return at_rest;

				return lerp(get_vertex_animation_offset_at_time(world_pos, world_normal, vertex_color, vertex_chain, anim_time, detail_time), at_rest, still);
			}

			float3 get_vertex_animation_offset(float3 world_pos, float3 world_normal, float4 vertex_color, VegetationChain vertex_chain) {
				#ifdef VERTEX_ANIMATION_OFFSET
				return VERTEX_ANIMATION_OFFSET;
				#else
				float3 offset = get_vertex_animation_offset_still(world_pos, world_normal, vertex_color, vertex_chain, vertex_animation.Time, vertex_animation.DetailTime);
				#ifdef VERTEX_ANIMATION_RECORD
				VERTEX_ANIMATION_RECORD = offset;
				#endif
				return offset;
				#endif
			}

			float3 get_previous_vertex_animation_offset(float3 world_pos, float3 world_normal, float4 vertex_color, VegetationChain vertex_chain) {
				#ifdef VERTEX_ANIMATION_PREVIOUS_OFFSET
				return VERTEX_ANIMATION_PREVIOUS_OFFSET;
				#else
				float3 offset = get_vertex_animation_offset_still(world_pos, world_normal, vertex_color, vertex_chain, vertex_animation.PrevTime, vertex_animation.PrevDetailTime);
				#ifdef VERTEX_ANIMATION_PREVIOUS_RECORD
				VERTEX_ANIMATION_PREVIOUS_RECORD = offset;
				#endif
				return offset;
				#endif
			}

			struct DeformVertexData_t { float v[]; }; typealias DeformVertexData = Ptr<DeformVertexData_t>;
			]] .. snow_ridges.GetGLSL() .. [[

			]] .. vertex_layout.BuildGlslAccessors("deform_vertex", "DeformVertexData") .. [[

			struct Deformation {
				float3 position;
				float3 previous_position;
				float3 offset;
				// how snowy the vertex is (snow_ridge_offset), for its normal to face up with the snow on it
				float snow;
				// how much more the cloth is pressed together than it is at rest
				float4 pressed;
			};

			Deformation deform(float3 local_position, float3 local_normal, uint vertex_index, float4x4 previous_world, bool with_previous) {
				float4x4 world = ]] .. world_matrix_expr .. [[;
				Deformation deformed;
				deformed.position = (mul(float4(local_position, 1.0), world)).xyz;
				deformed.previous_position = deformed.position;
				deformed.pressed = float4(0.0);

				if (with_previous) deformed.previous_position = mul(float4(get_previous_local_position(local_position, vertex_index, deformed.pressed), 1.0), previous_world).xyz;

				float3 world_normal = float3(0.0, 1.0, 0.0);
				float4 color = float4(0.0);
				VegetationChain chain = VegetationChain(float4(0.0), float3(0.0), float3(0.0));
				uint2 extras_address = uint2(uint(vertex_animation.ExtrasLow), uint(vertex_animation.ExtrasHigh));

				uint2 snow_address = uint2(uint(vertex_animation.SnowLow), uint(vertex_animation.SnowHigh));

				if ((has_vertex_animation() || any(snow_address != uint2(0u))) && any(extras_address != uint2(0u))) {
					DeformVertexData extras = DeformVertexData(packUint2x32(extras_address));
					world_normal = normalize(mul(local_normal, transpose(matrix_inverse(float3x3(world)))));
					color = deform_vertex_color(extras, vertex_index);
					chain = VegetationChain(deform_vertex_pivot(extras, vertex_index), deform_vertex_chain_mid(extras, vertex_index), deform_vertex_chain_tip(extras, vertex_index));
				}

				deformed.offset = get_vertex_animation_offset(deformed.position, world_normal, color, chain);
				float3 sag = float3(0.0);

				if (vertex_animation.SnowSag > 0.0) {
					float2 out_from_middle = deformed.position.xz - world[3].xz;
					float crown = max(vertex_animation.PushRadius * length(world[0].xyz), 0.5);
					sag.y = -vertex_animation.SnowSag * dot(out_from_middle, out_from_middle) / crown;
				}

				deformed.offset += sag;
				// the branch's width from the vertex's distance to its bending chain, the branch's own axis
				float4 snow = all(snow_address == uint2(0u)) || chain.pivot.w <= 0.5 ? float4(0.0) : snow_ridge_offset(snow_address, deformed.position + deformed.offset, world_normal, vegetation_polyline_distance(local_position, chain.pivot.xyz, chain.mid, chain.tip) * length(world[1].xyz));
				deformed.offset += snow.xyz;
				deformed.snow = snow.w;
				deformed.position += deformed.offset;

				if (with_previous) {
					deformed.previous_position += get_previous_vertex_animation_offset(deformed.previous_position, world_normal, color, chain) + sag + snow.xyz;
				}

				return deformed;
			}
	]]
end

return deformation
