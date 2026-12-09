local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local Texture = import("goluwa/render/texture.lua")
local event = import("goluwa/event.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local snow_surface = import("goluwa/render3d/weather/snow_surface.lua")
local snow_press = import("goluwa/render3d/weather/snow_press.lua")
local snow_cover = {}
snow_cover.MIN_DEPTH = 0.01
snow_cover.EDGE_JUMP = 0.1
-- how cohesive the snow is follows its wetness (surface_weather.GetSnowWetness), from dry powder to sticky snow near
-- melting. it rises from an edge to its full depth over the depth divided by the rise (how steep it stands where it
-- has no support beside it), with a rounded profile, so a narrow top holds a ridge about the rise times as tall as it
-- is wide. on slopes it thins out toward the hold slope (surface_weather.GetSnowHoldSlope) instead of ending in an
-- edge, and the snow look on the surface itself carries on from there
snow_cover.DRY_EDGE_RISE = 1
snow_cover.WET_EDGE_RISE = 4
snow_cover.MAX_LIP_TEXELS = 24
snow_cover.MAX_SLOPE_TEXELS = 16
-- the snow's top is blurred over about this many times its depth, so relief smaller than the snow is buried under a
-- soft swell instead of showing through it
snow_cover.SMOOTH = 1
snow_cover.MAX_SMOOTH_TEXELS = 32
local SLOTS = 8
-- a step between two texels of the map that snow does not bridge: steeper in the world than snow holds on and taller
-- than the jump. the map looks along the fall, which wind tilts, so a depth difference alone would read ordinary ground
-- sloping away from the wind as a ledge
-- snow buries a step much lower than itself: only one taller than this share of its depth (or EDGE_JUMP) is a ledge
snow_cover.BURY = 0.8
-- deep snow buries the ground under anything narrow (a branch, a rail, a bench) as flakes drift in from its sides:
-- where the surface falls to a floor on both sides within this many times the depth, the ground layer runs on under
-- it at the floor's height, and the snow on top of the narrow thing is a layer of caps of its own
snow_cover.BRIDGE = 1
snow_cover.MAX_BRIDGE_TEXELS = 32
-- the share of the snow that reaches the ground under a canopy (a tree's crown) the rest is caught up in
snow_cover.CANOPY = 0.5
local STEP_BLOCK = {
	{"step_x", "vec3"},
	{"step_y", "vec3"},
	{"step_z", "vec3"},
	{"step_jump", "float"},
	{"step_slope", "float"},
}
local params = {
	inverse_floats = ffi.new("float[16]"),
	canopy_matrix = ffi.new("float[16]"),
	canopy_inverse = ffi.new("float[16]"),
	canopy_size = 0,
}

local function write_step_block(block)
	for i = 0, 2 do
		block.step_x[i] = params.step_x[i + 1]
		block.step_y[i] = params.step_y[i + 1]
		block.step_z[i] = params.step_z[i + 1]
	end

	block.step_jump = params.step_jump
	block.step_slope = params.step_slope
end

local function get_step_glsl(block_name)
	return (
		[[
		bool snow_step(vec2 texels, float depth_difference) {
			vec3 d = $B.step_x * texels.x + $B.step_y * texels.y + $B.step_z * depth_difference;
			return abs(d.y) > $B.step_jump && abs(d.y) > $B.step_slope * length(d.xz);
		}
	]]
	):gsub("%$B", block_name)
end

local shared = {}

-- how upward the surface under each texel faces in the world, -1 where the map saw nothing. its slope is measured over
-- about the burying step and never across a ledge, so relief the snow buries does not count as steep and the top beside
-- a ledge is not either
local function get_hold_pipeline()
	if shared.hold then return shared.hold end

	shared.hold = EasyPipelineCompute.New{
		Name = "snow_cover_hold",
		DescriptorSetCount = SLOTS,
		StorageImages = {{Name = "hold_map", Format = "r32f", Access = "writeonly"}},
		SampledImages = {{Name = "shelter"}},
		UniformBuffers = {
			{
				Name = "hold_params",
				Block = {
					{"size", "int"},
					{"slope_texels", "int"},
					unpack(STEP_BLOCK),
				},
				Write = function(self, block)
					block.size = params.size
					block.slope_texels = params.slope_texels
					write_step_block(block)
					return block
				end,
			},
		},
		Shader = get_step_glsl("hold_params") .. [[
			float shelter_depth(ivec2 p) {
				p = clamp(p, ivec2(0), ivec2(hold_params.size - 1));
				return texelFetch(shelter, p, 0).r;
			}

			// how far the depth changes toward dir out to the last texel before a ledge (x), and over how many texels (y);
			// right at a ledge none (y 0), x 1e9 where it falls away and -1e9 where a wall rises
			vec2 side_reach(ivec2 p, float d, ivec2 dir) {
				vec2 reach = vec2(0.0);

				for (int j = 1; j <= hold_params.slope_texels; j++) {
					float difference = shelter_depth(p + dir * j) - d;

					if (snow_step(vec2(dir * j), difference)) {
						if (j == 1) return vec2(difference > 0.0 ? 1e9 : -1e9, 0.0);

						break;
					}

					reach = vec2(difference, float(j));
				}

				return reach;
			}

			// the gentlest slope along dir of either side's reach and both across: across, relief the snow buries (a bump,
			// whose top is flat) reads as level; one side alone, ground beside something steep (a pole, which the map sees
			// rising a texel at a time rather than as a ledge) does. between two ledges it is a narrow top where both fall
			// away and a narrow gap where both rise (flat), and steep where one rises and the other falls (a surface the
			// map sees edge on)
			float axis_slope(ivec2 p, float d, ivec2 dir) {
				vec2 a = side_reach(p, d, dir);
				vec2 b = side_reach(p, d, -dir);

				if (a.y == 0.0 && b.y == 0.0) return (a.x < 0.0) != (b.x < 0.0) ? 1e4 : 0.0;

				float slope = 1e9;

				if (a.y > 0.0) slope = a.x / a.y;

				if (b.y > 0.0 && abs(b.x / b.y) < abs(slope)) slope = -b.x / b.y;

				if (a.y > 0.0 && b.y > 0.0 && abs((a.x - b.x) / (a.y + b.y)) < abs(slope)) slope = (a.x - b.x) / (a.y + b.y);

				return slope;
			}

			void main() {
				ivec2 p = ivec2(gl_GlobalInvocationID.xy);

				if (p.x >= hold_params.size || p.y >= hold_params.size) return;

				float d = shelter_depth(p);

				if (d >= 0.9999) {
					imageStore(hold_map, p, vec4(-1.0));
					return;
				}

				float sx = axis_slope(p, d, ivec2(1, 0));
				float sy = axis_slope(p, d, ivec2(0, 1));
				// the map looks along the fall, which wind tilts far for slow snow; what holds snow is the slope against
				// gravity, so the surface's normal is rebuilt in the world from its slope across the map
				vec3 normal = cross(hold_params.step_x + hold_params.step_z * sx, hold_params.step_y + hold_params.step_z * sy);
				imageStore(hold_map, p, vec4(abs(normalize(normal).y)));
			}
		]],
	}
	return shared.hold
end

local function get_pipeline()
	if shared.pipeline then return shared.pipeline end

	shared.pipeline = EasyPipelineCompute.New{
		Name = "snow_cover",
		DescriptorSetCount = SLOTS,
		StorageImages = {
			{Name = "snow_map", Format = "rgba32f", Access = "writeonly"},
			{Name = "caps_map", Format = "rgba32f", Access = "writeonly"},
			{Name = "hold_map", Format = "r32f", Access = "readonly"},
		},
		SampledImages = {{Name = "shelter"}, {Name = "canopy"}},
		UniformBuffers = {
			{
				Name = "snow_params",
				Block = {
					{"size", "int"},
					{"lip_texels", "int"},
					{"bridge_texels", "int"},
					{"depth_per_meter", "float"},
					{"texel", "float"},
					{"depth", "float"},
					{"lip", "float"},
					{"hold_up", "float"},
					{"full_up", "float"},
					{"inverse", "mat4"},
					{"canopy_matrix", "mat4"},
					{"canopy_inverse", "mat4"},
					{"canopy_size", "int"},
					unpack(STEP_BLOCK),
				},
				Write = function(self, block)
					block.size = params.size
					block.lip_texels = params.lip_texels
					block.bridge_texels = params.bridge_texels
					block.depth_per_meter = params.depth_per_meter
					block.texel = params.texel
					block.depth = params.depth
					block.lip = params.lip
					block.hold_up = math.cos(params.hold_slope)
					block.full_up = math.cos(params.hold_slope - surface_weather.SNOW_HOLD_FADE)
					ffi.copy(block.inverse, params.inverse_floats, 64)
					ffi.copy(block.canopy_matrix, params.canopy_matrix, 64)
					ffi.copy(block.canopy_inverse, params.canopy_inverse, 64)
					block.canopy_size = params.canopy_size
					write_step_block(block)
					return block
				end,
			},
		},
		Shader = get_step_glsl("snow_params") .. [[
			float shelter_depth(ivec2 p) {
				p = clamp(p, ivec2(0), ivec2(snow_params.size - 1));
				return texelFetch(shelter, p, 0).r;
			}

			// how much of the snow reaches the surface seen at texel p (its depth): under what the snow map leaves out
			// but the rain's shelter map sees above it (a tree's crown) part of it. not for floors bridged under narrow
			// things, which the snow map sees and the snow buries. the cover is the share of the shelter
			// map's texels around that have something above, so the snow thins out softly under the edge of a crown,
			// less a thin rim, or the top of a wall would thin the snow at its foot
			float snow_canopy(ivec2 p, float depth) {
				if (snow_params.canopy_size == 0) return 1.0;

				vec4 w = snow_params.inverse * vec4((vec2(p) + 0.5) / float(snow_params.size) * 2.0 - 1.0, depth, 1.0);
				vec3 world = w.xyz / w.w;
				vec4 c = snow_params.canopy_matrix * vec4(world, 1.0);
				ivec2 texel = ivec2((c.xy / c.w * 0.5 + 0.5) * float(snow_params.canopy_size));
				float covered = 0.0;

				for (int y = -2; y <= 2; y++) {
					for (int x = -2; x <= 2; x++) {
						ivec2 q = clamp(texel + ivec2(x, y), ivec2(0), ivec2(snow_params.canopy_size - 1));
						vec2 clip = (vec2(q) + 0.5) / float(snow_params.canopy_size) * 2.0 - 1.0;
						vec4 above = snow_params.canopy_inverse * vec4(clip, texelFetch(canopy, q, 0).r, 1.0);
						covered += above.y / above.w - world.y > snow_params.step_jump ? 1.0 : 0.0;
					}
				}

				return mix(1.0, ]] .. string.format("%.4f", snow_cover.CANOPY) .. [[, clamp((covered / 25.0 - 0.2) / 0.8, 0.0, 1.0));
			}

			void main() {
				ivec2 p = ivec2(gl_GlobalInvocationID.xy);

				if (p.x >= snow_params.size || p.y >= snow_params.size) return;

				float d = shelter_depth(p);

				if (d >= 0.9999) {
					imageStore(snow_map, p, vec4(2.0, d, 0.0, 0.0));
					imageStore(caps_map, p, vec4(2.0, d, 0.0, 0.0));
					return;
				}

				float dpm = snow_params.depth_per_meter;
				float up = imageLoad(hold_map, p).r;
				float nearest = float(snow_params.lip_texels + 1);

				for (int i = 0; i < 16; i++) {
					float a = float(i) * 0.3926991;
					vec2 dir = vec2(cos(a), sin(a));

					for (int r = 1; r <= snow_params.lip_texels; r++) {
						if (float(r) >= nearest) break;

						ivec2 q = p + ivec2(round(dir * float(r)));

						if (any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q, ivec2(snow_params.size)))) break;

						// only where the surface falls away: snow piles against a wall rather than thinning toward it
						float drop = shelter_depth(q) - d;

						if (drop > 0.0 && snow_step(vec2(q - p), drop)) {
							nearest = float(r);
							break;
						}
					}
				}

				// no edge within the search is no edge at all, though the rounding reaches further than the search
				float t = nearest > float(snow_params.lip_texels) ? 1.0 : clamp((nearest - 0.5) * snow_params.texel / snow_params.lip, 0.0, 1.0);
				float taper = 1.0 - (1.0 - t) * (1.0 - t);
				// the full depth goes to the blur, and the rounding at edges and thinning on steep slopes after it, or the
				// blur would spread full snow into them and leave a wall where they end
				float thickness = up >= snow_params.hold_up ? snow_params.depth * snow_canopy(p, d) : 0.0;
				taper *= smoothstep(snow_params.hold_up, snow_params.full_up, up);
				// under something narrow: the floor it stands over on both sides along one axis, at this point between them
				float floor_depth = 2.0;
				const ivec2 AXES[4] = ivec2[4](ivec2(1, 0), ivec2(0, 1), ivec2(1, 1), ivec2(1, -1));

				for (int a = 0; a < 4; a++) {
					float found[2] = float[2](2.0, 2.0);
					float reach[2] = float[2](0.0, 0.0);

					for (int side = 0; side < 2; side++) {
						ivec2 dir = AXES[a] * (side == 0 ? 1 : -1);

						for (int r = 1; r <= snow_params.bridge_texels; r++) {
							ivec2 q = p + dir * r;

							if (any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q, ivec2(snow_params.size)))) break;

							float below = shelter_depth(q);

							// the deepest floor within reach: the first one may be another narrow thing under this one
							if (below - d > 0.0 && snow_step(vec2(q - p), below - d) && (found[side] > 1.5 || below > found[side])) {
								found[side] = below;
								reach[side] = float(r) * length(vec2(AXES[a]));
							}
						}
					}

					if (found[0] < 1.5 && found[1] < 1.5) {
						// floors that far apart (the ground on one side, a lower leaf on the other) are not one slope to run
						// along, so the snow sits on the lower; of all the axes, the lowest floor
						float floor_here = snow_step(vec2(0.0), found[1] - found[0]) ? max(found[0], found[1]) : mix(found[0], found[1], reach[0] / (reach[0] + reach[1]));

						if (floor_depth > 1.5 || floor_here > floor_depth) floor_depth = floor_here;
					}
				}

				if (floor_depth < 1.5) {
					imageStore(snow_map, p, vec4(floor_depth - snow_params.depth * dpm, floor_depth, 1.0, 0.0));
					imageStore(caps_map, p, vec4(d - thickness * dpm, d, taper, 0.0));
					return;
				}

				imageStore(snow_map, p, vec4(d - thickness * dpm, d, taper, 0.0));
				imageStore(caps_map, p, vec4(2.0, d, 0.0, 0.0));
			}
		]],
	}
	return shared.pipeline
end

local get_smooth_pipeline

do
	local pipelines = {}

	function get_smooth_pipeline(axis)
		if pipelines[axis] then return pipelines[axis] end

		pipelines[axis] = EasyPipelineCompute.New{
			Name = "snow_cover_smooth_" .. axis,
			DescriptorSetCount = SLOTS,
			StorageImages = {
				{Name = "source_map", Format = "rgba32f", Access = "readonly"},
				{
					Name = "target_map",
					Format = axis == 0 and "rgba32f" or "rg32f",
					Access = "writeonly",
				},
				{Name = "hold_map", Format = "r32f", Access = "readonly"},
			},
			UniformBuffers = {
				{
					Name = "smooth_params",
					Block = {
						{"size", "int"},
						{"radius", "int"},
						{"axis", "int"},
						{"hold_up", "float"},
						unpack(STEP_BLOCK),
					},
					Write = function(self, block)
						block.size = params.size
						block.radius = params.smooth_radius
						block.axis = axis
						block.hold_up = math.cos(params.hold_slope)
						write_step_block(block)
						return block
					end,
				},
			},
			Shader = get_step_glsl("smooth_params") .. [[
				void main() {
					ivec2 p = ivec2(gl_GlobalInvocationID.xy);

					if (p.x >= smooth_params.size || p.y >= smooth_params.size) return;

					vec4 center = imageLoad(source_map, p);

					// where snow does not hold it stays bare, and lends nothing to its neighbours
					if (center.r > 1.5 || imageLoad(hold_map, p).r < smooth_params.hold_up) {
						imageStore(target_map, p, center);
						return;
					}

					bool first = smooth_params.axis == 0;
					ivec2 step_dir = first ? ivec2(1, 0) : ivec2(0, 1);
					int radius = smooth_params.radius;
					float sigma = float(radius) * 0.5 + 0.5;
					float sum = 0.0;
					float weight_sum = 0.0;

					for (int i = -radius; i <= radius; i++) {
						ivec2 q = clamp(p + step_dir * i, ivec2(0), ivec2(smooth_params.size - 1));
						vec2 n = imageLoad(source_map, q).rg;

						if (n.r > 1.5 || imageLoad(hold_map, q).r < smooth_params.hold_up || snow_step(vec2(step_dir * i), n.g - center.g)) continue;

						float w = exp(-float(i * i) / (2.0 * sigma * sigma));
						sum += n.r * w;
						weight_sum += w;
					}

					// the top is blurred, not the thickness, so the snow is thinner over a bump and deeper around it; it
					// never sinks below the surface, where what stands taller than the snow shows through. then it is
					// rounded down toward edges (the taper in b)
					float top = sum / weight_sum;

					if (first) {
						imageStore(target_map, p, vec4(top, center.g, center.b, 0.0));
					} else {
						imageStore(target_map, p, vec4(center.g - (center.g - min(top, center.g)) * center.b, center.g, 0.0, 0.0));
					}
				}
			]],
		}
		return pipelines[axis]
	end
end

-- a snow map and its mesh over one shelter map, with the caps on narrow things as a second map and mesh; coarse ones
-- give way to the fine one where it covers. each uses four of the pipelines' descriptor slots, so two can be built in
-- one frame
local SnowCover = {}
SnowCover.__index = SnowCover
local instances = {}

-- surfaces: {level, half_size, cells} for each mesh drawn over the map, finest first
function snow_cover.New(name, coarse, surfaces)
	local self = setmetatable(
		{
			name = name,
			coarse = coarse,
			state = {},
			slot_base = #instances * 4,
			surfaces = {},
			caps = {},
			matrix = ffi.new("float[16]"),
			built = false,
			blend = {matrix = ffi.new("float[16]"), inverse = ffi.new("float[16]")},
		},
		SnowCover
	)
	assert(self.slot_base + 4 <= SLOTS, "too many snow covers for the descriptor slots")

	for i, config in ipairs(surfaces) do
		self.surfaces[i] = snow_surface.New(name .. "_" .. config.level, config.level, config.half_size, config.cells)
		self.caps[i] = snow_surface.New(
			name .. "_caps_" .. config.level,
			config.level,
			config.half_size,
			config.cells,
			true
		)
	end

	instances[#instances + 1] = self
	return self
end

function SnowCover:Build(map, cmd)
	local state = self.state
	local shelter = map:GetDepthTexture(1)
	local size = shelter:GetWidth()

	if not state.layers or state.layers[1].texture:GetWidth() ~= size then
		state.layers = {}
		state.hold = Texture.New{
			width = size,
			height = size,
			format = "r32_sfloat",
			mip_map_levels = 1,
			image = {usage = {"storage"}},
		}

		for i = 1, 2 do
			state.layers[i] = {
				raw = Texture.New{
					width = size,
					height = size,
					format = "r32g32b32a32_sfloat",
					mip_map_levels = 1,
					image = {usage = {"storage"}},
				},
				blurred = Texture.New{
					width = size,
					height = size,
					format = "r32g32b32a32_sfloat",
					mip_map_levels = 1,
					image = {usage = {"storage"}},
				},
				texture = Texture.New{
					width = size,
					height = size,
					format = "r32g32_sfloat",
					mip_map_levels = 1,
					image = {usage = {"sampled", "storage"}},
					sampler = {
						min_filter = "linear",
						mag_filter = "linear",
						wrap_s = "clamp_to_edge",
						wrap_t = "clamp_to_edge",
					},
				},
			}
		end
	end

	local m = map:GetLightSpaceMatrix(1)
	local texel = map:GetCascadeTexelWorldSize(1)
	local depth = surface_weather.snow_depth
	params.size = size
	params.depth_per_meter = math.sqrt(m.m02 * m.m02 + m.m12 * m.m12 + m.m22 * m.m22)
	-- the world steps for a texel across the map and for a unit of its depth; the map may be sheared (oblique), so
	-- these come from its inverse rather than its normalized axes
	local inverse = m:GetInverse(Matrix44())
	local per_texel = 2 / size
	params.step_x = {inverse.m00 * per_texel, inverse.m01 * per_texel, inverse.m02 * per_texel}
	params.step_y = {inverse.m10 * per_texel, inverse.m11 * per_texel, inverse.m12 * per_texel}
	params.step_z = {inverse.m20, inverse.m21, inverse.m22}
	params.texel = texel
	params.depth = depth
	local wetness = surface_weather.GetSnowWetness()
	-- the map sees one surface after another along the fall, so a wall or a jump past an edge looks only as steep as
	-- the fall itself; past most of that slope a surface holds nothing and a step is a ledge, whatever snow holds on
	local fall_slope = math.abs(inverse.m21) / math.max(math.sqrt(inverse.m20 ^ 2 + inverse.m22 ^ 2), 1e-6)
	params.hold_slope = math.min(surface_weather.GetSnowHoldSlope(), math.atan(fall_slope * 0.9))
	params.step_slope = math.tan(params.hold_slope)
	params.step_jump = math.max(snow_cover.EDGE_JUMP, depth * snow_cover.BURY)
	params.lip = math.max(
		depth / math.lerp(wetness, snow_cover.DRY_EDGE_RISE, snow_cover.WET_EDGE_RISE),
		texel
	)
	params.lip_texels = math.min(math.ceil(params.lip / texel), snow_cover.MAX_LIP_TEXELS)
	params.smooth_radius = math.max(
		math.min(math.ceil(depth * snow_cover.SMOOTH / texel), snow_cover.MAX_SMOOTH_TEXELS),
		1
	)
	params.bridge_texels = math.min(math.ceil(depth * snow_cover.BRIDGE / texel), snow_cover.MAX_BRIDGE_TEXELS)
	params.slope_texels = math.max(math.min(math.ceil(params.step_jump / texel), snow_cover.MAX_SLOPE_TEXELS), 1)
	local slot = ((render.GetCurrentFrame() or 1) - 1) % 2 * 2 + 1 + self.slot_base
	local groups = math.ceil(size / 8)
	local floor, caps = state.layers[1], state.layers[2]
	local hold = get_hold_pipeline()
	hold:BindStorageImage(cmd, slot, "hold_map", state.hold)
	hold:BindSampledImage(cmd, slot, "shelter", shelter)
	hold:UploadConstants()
	hold.pipeline:Dispatch(cmd, groups, groups, 1, slot, hold.dynamic_offsets)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	local pipeline = get_pipeline()
	pipeline:BindStorageImage(cmd, slot, "snow_map", floor.raw)
	pipeline:BindStorageImage(cmd, slot, "caps_map", caps.raw)
	pipeline:BindStorageImage(cmd, slot, "hold_map", state.hold)
	pipeline:BindSampledImage(cmd, slot, "shelter", shelter)
	local canopy = surface_weather.shelter_map
	local canopy_shown = canopy ~= map and canopy:IsEnabled() and canopy:IsCascadeSampleable(1)
	pipeline:BindSampledImage(cmd, slot, "canopy", canopy_shown and canopy:GetDepthTexture(1) or shelter)
	inverse:CopyToFloatPointer(params.inverse_floats)

	if canopy_shown then
		local canopy_matrix = canopy:GetLightSpaceMatrix(1)
		canopy_matrix:CopyToFloatPointer(params.canopy_matrix)
		canopy_matrix:GetInverse(Matrix44()):CopyToFloatPointer(params.canopy_inverse)
		params.canopy_size = canopy:GetDepthTexture(1):GetWidth()
	else
		params.canopy_size = 0
	end

	pipeline:UploadConstants()
	pipeline.pipeline:Dispatch(cmd, groups, groups, 1, slot, pipeline.dynamic_offsets)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	local horizontal = get_smooth_pipeline(0)
	local vertical = get_smooth_pipeline(1)

	for i, layer in ipairs(state.layers) do
		horizontal:BindStorageImage(cmd, slot + i - 1, "source_map", layer.raw)
		horizontal:BindStorageImage(cmd, slot + i - 1, "target_map", layer.blurred)
		horizontal:BindStorageImage(cmd, slot + i - 1, "hold_map", state.hold)
		horizontal:UploadConstants()
		horizontal.pipeline:Dispatch(cmd, groups, groups, 1, slot + i - 1, horizontal.dynamic_offsets)
	end

	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}

	for i, layer in ipairs(state.layers) do
		vertical:BindStorageImage(cmd, slot + i - 1, "source_map", layer.blurred)
		vertical:BindStorageImage(cmd, slot + i - 1, "target_map", layer.texture)
		vertical:BindStorageImage(cmd, slot + i - 1, "hold_map", state.hold)
		vertical:UploadConstants()
		vertical.pipeline:Dispatch(cmd, groups, groups, 1, slot + i - 1, vertical.dynamic_offsets)
	end

	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	render.TransitionResourceToShaderRead(floor.texture, {cmd = cmd})
	render.TransitionResourceToShaderRead(caps.texture, {cmd = cmd})
	local coarse = not self.coarse and snow_cover.coarse.built and snow_cover.coarse.blend or nil

	for i, surface in ipairs(self.surfaces) do
		surface:Build(cmd, floor.texture, m, size, params, coarse)
		self.caps[i]:Build(cmd, caps.texture, m, size, params)
	end

	m:CopyToFloatPointer(self.matrix)
	self.built = true

	-- what the fine cover turns into toward its edge; it is built again to meet the new coarse snow
	if self.coarse then
		self.blend.texture = floor.texture
		ffi.copy(self.blend.matrix, self.matrix, 64)
		m:GetInverse(Matrix44()):CopyToFloatPointer(self.blend.inverse)

		if snow_cover.near.state.map then
			snow_cover.near.state.pending = snow_cover.near.state.map
		end
	end

	if not self.coarse then surface_weather.snow_near_matrix = self.matrix end
end

function SnowCover:Update(map)
	local state = self.state
	local rendered = map.cascade[1].last_rendered_frame

	-- a map waiting to be drawn again (invalidated, or the scene changed) keeps the snow it has meanwhile; hiding it
	-- for those frames would blink it out and leave what is under it in the antialiasing's history
	if
		surface_weather.snow_depth >= snow_cover.MIN_DEPTH and
		map.enabled and
		not rendered
	then
		return
	end

	if surface_weather.snow_depth < snow_cover.MIN_DEPTH or not map.enabled then
		state.key = nil
		self.built = false

		for i, surface in ipairs(self.surfaces) do
			surface:Hide()
			self.caps[i]:Hide()
		end

		if not self.coarse then surface_weather.snow_near_matrix = nil end

		return
	end

	local key = rendered .. " " .. surface_weather.snow_depth .. " " .. surface_weather.GetSnowWetness()
	state.map = map

	if key ~= state.key then
		state.key = key
		state.pending = map
	end
end

-- the light space matrix the cover's mesh was last built with (16 floats), or nil while it shows nothing
function SnowCover:GetMatrix()
	return self.built and self.matrix or nil
end

-- what was pressed into the snow this frame (snow_press) is put into the fine cover's mesh, not the caps (nothing
-- walks on a rail) nor the coarse cover, which the fine one covers where it presses
event.AddListener("PreRenderPass", "snow_cover", function()
	local cmd = render.GetCommandBuffer()
	snow_press.Flush(cmd)

	for _, cover in ipairs(instances) do
		local map = cover.state.pending

		if map then
			cover.state.pending = nil
			cover:Build(map, cmd)
		end
	end

	local pressed = snow_press.ConsumeDirty()

	if pressed and snow_cover.near.built then
		if pressed ~= "all" then
			local margin = surface_weather.snow_depth * 2
			pressed[2], pressed[5] = pressed[2] - margin, pressed[5] + margin
		end

		for _, surface in ipairs(snow_cover.near.surfaces) do
			surface:Refresh(cmd, pressed)
		end
	end
end)

snow_cover.coarse = snow_cover.New("coarse", true, {{level = snow_surface.LEVELS, half_size = 0.5, cells = 512}})
snow_cover.near = snow_cover.New(
	"near",
	false,
	{
		{level = 0, half_size = 0.125, cells = 512},
		{level = 1, half_size = 0.25, cells = 512},
		{level = 2, half_size = 0.5, cells = 512},
	}
)
return snow_cover
