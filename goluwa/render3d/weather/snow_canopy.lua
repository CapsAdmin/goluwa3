local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local event = import("goluwa/event.lua")
local Texture = import("goluwa/render/texture.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local snow_surface = import("goluwa/render3d/weather/snow_surface.lua")
local snow_canopy = {}
-- snow lying in cushions on the top of what sways (a tree's crown, a pine's sprays): the near snow map leaves
-- vegetation out, a map of its square that keeps it (the canopy map) sees it, and where the canopy map's surface is a
-- ledge above the snow map's, that is the top of a canopy. its speckle of leaves is blurred into cushions over about
-- the snow's depth, broken apart by noise in the world and thinning toward their edges, and drawn as caps
snow_canopy.MAX_THICKNESS = 0.25
-- how far the cushions spread from what they lie on, times the snow's depth
snow_canopy.SPREAD = 1
snow_canopy.MAX_SPREAD_TEXELS = 24
-- the noise that breaks the cover apart into cushions, its cells in meters
snow_canopy.CLUMP_SIZE = 0.25
-- how sharply the cushions' top follows the highest leaves under them, per meter: higher leans to a plain maximum
snow_canopy.SOFTNESS = 8
-- the steepest the blurred top of a canopy carries cushions on
snow_canopy.MAX_SLOPE = math.rad(72)
local state = {surfaces = {}}
local params = {inverse = ffi.new("float[16]")}

for level = 0, snow_surface.LEVELS - 1 do
	state.surfaces[level + 1] = snow_surface.New("canopy_" .. level, level, 0.125 * 2 ^ level, 512, true)
end

local function get_detect_pipeline()
	if state.detect then return state.detect end

	state.detect = EasyPipelineCompute.New{
		Name = "snow_canopy_detect",
		DescriptorSetCount = 2,
		StorageImages = {{Name = "cover_map", Format = "rg32f", Access = "writeonly"}},
		SampledImages = {{Name = "canopy"}, {Name = "solid"}},
		UniformBuffers = {
			{
				Name = "detect",
				Block = {{"size", "int"}, {"jump", "float"}},
				Write = function(self, block)
					block.size = params.size
					block.jump = params.jump_depth
					return block
				end,
			},
		},
		Shader = [[
			void main() {
				ivec2 p = ivec2(gl_GlobalInvocationID.xy);

				if (p.x >= detect.size || p.y >= detect.size) return;

				float canopy_depth = texelFetch(canopy, p, 0).r;
				bool above = canopy_depth < 0.9999 && canopy_depth < texelFetch(solid, p, 0).r - detect.jump;
				imageStore(cover_map, p, vec4(canopy_depth, above ? 1.0 : 0.0, 0.0, 0.0));
			}
		]],
	}
	return state.detect
end

local get_blur_pipeline

do
	local pipelines = {}

	function get_blur_pipeline(axis)
		if pipelines[axis] then return pipelines[axis] end

		pipelines[axis] = EasyPipelineCompute.New{
			Name = "snow_canopy_blur_" .. axis,
			DescriptorSetCount = 2,
			StorageImages = {
				{Name = "source_map", Format = "rg32f", Access = "readonly"},
				{Name = "target_map", Format = "rg32f", Access = "writeonly"},
			},
			UniformBuffers = {
				{
					Name = "blur",
					Block = {
						{"inverse", "mat4"},
						{"size", "int"},
						{"radius", "int"},
						{"thickness", "float"},
						{"clump_size", "float"},
						{"texel", "float"},
						{"depth_per_meter", "float"},
						{"hold_slope", "float"},
					},
					Write = function(self, block)
						ffi.copy(block.inverse, params.inverse, 64)
						block.size = params.size
						block.radius = params.radius
						block.thickness = params.thickness_depth
						block.clump_size = snow_canopy.CLUMP_SIZE
						block.texel = params.texel
						block.depth_per_meter = params.depth_per_meter
						block.hold_slope = params.hold_slope
						return block
					end,
				},
			},
			Shader = [[
				float canopy_hash(vec2 p) {
					return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
				}

				float canopy_noise(vec2 p) {
					vec2 i = floor(p);
					vec2 f = fract(p);
					f = f * f * (3.0 - 2.0 * f);
					return mix(mix(canopy_hash(i), canopy_hash(i + vec2(1.0, 0.0)), f.x), mix(canopy_hash(i + vec2(0.0, 1.0)), canopy_hash(i + vec2(1.0)), f.x), f.y);
				}

				void main() {
					ivec2 p = ivec2(gl_GlobalInvocationID.xy);

					if (p.x >= blur.size || p.y >= blur.size) return;

					bool first = ]] .. (
					axis == 0 and
					"true" or
					"false"
				) .. [[;
					ivec2 step_dir = first ? ivec2(1, 0) : ivec2(0, 1);
					float sigma = float(blur.radius) * 0.5 + 0.5;
					float highest = 1.0;
					float cover_sum = 0.0;
					float weight_sum = 0.0;
					ivec2 last = ivec2(blur.size - 1);

					for (int i = -blur.radius; i <= blur.radius; i++) {
						vec2 n = imageLoad(source_map, clamp(p + step_dir * i, ivec2(0), last)).rg;

						if (n.g > 0.0) highest = min(highest, n.r);
					}

					// a cushion lies on the highest leaves under it, so its top is a smooth maximum of the canopy around
					// (Gaussian weighted, so the two passes make a round kernel), not the average of a speckle of leaves
					// at every height
					float softest = 0.0;

					for (int i = -blur.radius; i <= blur.radius; i++) {
						vec2 n = imageLoad(source_map, clamp(p + step_dir * i, ivec2(0), last)).rg;
						float w = exp(-float(i * i) / (2.0 * sigma * sigma));

						if (n.g > 0.0) softest += w * n.g * exp((highest - n.r) / blur.depth_per_meter * ]] .. string.format("%.2f", snow_canopy.SOFTNESS) .. [[);

						cover_sum += n.g * w;
						weight_sum += w;
					}

					float cover = cover_sum / weight_sum;
					float depth = cover_sum > 0.0 ? highest - log(softest / cover_sum) / ]] .. string.format("%.2f", snow_canopy.SOFTNESS) .. [[ * blur.depth_per_meter : 1.0;

					if (first) {
						imageStore(target_map, p, vec4(depth, cover, 0.0, 0.0));
						return;
					}

					// the cover broken apart by noise in the world into cushions, each thinning toward its edge
					vec4 world = blur.inverse * vec4((vec2(p) + 0.5) / float(blur.size) * 2.0 - 1.0, depth, 1.0);
					vec2 cell = world.xz / world.w / blur.clump_size;
					float clump = cover + (canopy_noise(cell) * 0.65 + canopy_noise(cell * 2.7) * 0.35 - 0.5) * 0.8;
					// only on the top of a canopy: down its rounded sides the cushions would hang in sheets
					float dx = imageLoad(source_map, clamp(p + ivec2(4, 0), ivec2(0), last)).r - imageLoad(source_map, clamp(p - ivec2(4, 0), ivec2(0), last)).r;
					float dy = imageLoad(source_map, clamp(p + ivec2(0, 4), ivec2(0), last)).r - imageLoad(source_map, clamp(p - ivec2(0, 4), ivec2(0), last)).r;
					float slope = length(vec2(dx, dy)) / blur.depth_per_meter / (8.0 * blur.texel);
					float shape = smoothstep(0.4, 0.9, clump) * (1.0 - smoothstep(blur.hold_slope * 0.6, blur.hold_slope, slope));
					imageStore(target_map, p, vec4(shape > 0.0 ? depth - blur.thickness * shape : 2.0, depth, 0.0, 0.0));
				}
			]],
		}
		return pipelines[axis]
	end
end

local function create_texture(size, sampled)
	return Texture.New{
		width = size,
		height = size,
		format = "r32g32_sfloat",
		mip_map_levels = 1,
		image = {usage = sampled and {"sampled", "storage"} or {"storage"}},
		sampler = sampled and
			{
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			} or
			nil,
	}
end

local function build(cmd)
	local canopy_map, solid_map = state.canopy_map, state.solid_map
	local canopy = canopy_map:GetDepthTexture(1)
	local size = canopy:GetWidth()

	if state.size ~= size then
		state.raw = create_texture(size)
		state.blurred = create_texture(size)
		state.texture = create_texture(size, true)
		state.size = size
	end

	local m = canopy_map:GetLightSpaceMatrix(1)
	local inverse = m:GetInverse(Matrix44())
	local texel = canopy_map:GetCascadeTexelWorldSize(1)
	local depth = surface_weather.snow_depth
	local depth_per_meter = math.sqrt(m.m02 ^ 2 + m.m12 ^ 2 + m.m22 ^ 2)
	params.size = size
	params.jump_depth = math.max(0.1, depth * 0.8) * depth_per_meter
	params.radius = math.max(
		math.min(math.ceil(depth * snow_canopy.SPREAD / texel), snow_canopy.MAX_SPREAD_TEXELS),
		1
	)
	params.thickness_depth = math.min(depth, snow_canopy.MAX_THICKNESS) * depth_per_meter
	params.texel = texel
	params.depth_per_meter = depth_per_meter
	-- the canopy's rounded top is blurred over its tiers, so a pine reads as a steep cone though each tier is level;
	-- only the near vertical sides of a crown are left bare
	params.hold_slope = math.tan(snow_canopy.MAX_SLOPE)
	inverse:CopyToFloatPointer(params.inverse)
	local slot = ((render.GetCurrentFrame() or 1) - 1) % 2 + 1
	local groups = math.ceil(size / 8)
	local detect = get_detect_pipeline()
	detect:BindStorageImage(cmd, slot, "cover_map", state.raw)
	detect:BindSampledImage(cmd, slot, "canopy", canopy)
	detect:BindSampledImage(cmd, slot, "solid", solid_map:GetDepthTexture(1))
	detect:UploadConstants()
	detect.pipeline:Dispatch(cmd, groups, groups, 1, slot, detect.dynamic_offsets)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}

	for axis = 0, 1 do
		local pipeline = get_blur_pipeline(axis)
		pipeline:BindStorageImage(cmd, slot, "source_map", axis == 0 and state.raw or state.blurred)
		pipeline:BindStorageImage(cmd, slot, "target_map", axis == 0 and state.blurred or state.texture)
		pipeline:UploadConstants()
		pipeline.pipeline:Dispatch(cmd, groups, groups, 1, slot, pipeline.dynamic_offsets)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	end

	render.TransitionResourceToShaderRead(state.texture, {cmd = cmd})
	local cover = {
		depth_per_meter = depth_per_meter,
		depth = depth,
		texel = texel,
		step_jump = math.max(0.1, depth * 0.8),
		step_slope = math.tan(surface_weather.GetSnowHoldSlope()),
	}

	for _, surface in ipairs(state.surfaces) do
		surface:Build(cmd, state.texture, m, size, cover)
	end
end

-- solid_map is the near snow map, canopy_map the same square with vegetation in it; nil hides the snow
function snow_canopy.Update(solid_map, canopy_map)
	if
		not solid_map or
		surface_weather.snow_depth < 0.01 or
		not canopy_map.enabled or
		not solid_map.enabled
	then
		state.key = nil

		for _, surface in ipairs(state.surfaces) do
			surface:Hide()
		end

		return
	end

	local canopy_rendered = canopy_map.cascade[1].last_rendered_frame
	local solid_rendered = solid_map.cascade[1].last_rendered_frame

	-- either map waiting to be drawn again keeps the snow it has meanwhile
	if not canopy_rendered or not solid_rendered then return end

	local key = canopy_rendered .. " " .. solid_rendered .. " " .. surface_weather.snow_depth
	state.solid_map, state.canopy_map = solid_map, canopy_map

	if key ~= state.key then
		state.key = key
		state.pending = true
	end
end

event.AddListener("PreRenderPass", "snow_canopy", function()
	if not state.pending then return end

	state.pending = false
	build(render.GetCommandBuffer())
end)

return snow_canopy
