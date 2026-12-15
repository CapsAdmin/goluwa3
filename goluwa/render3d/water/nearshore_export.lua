-- What the simulation is turned into for drawing: a surface texture (height above sea level, slope, depth), a foam
-- texture (foam cover, wetness of the sand, turbulence) and a drift texture (where the water came from), written by one
-- compute pass each time the patch has been stepped
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local nearshore = import("goluwa/render3d/water/nearshore.lua")
local export = {}
-- as fine as the foam pieces are counted
local FOAM_SIZE = nearshore.SPLAT_SIZE
local size, sim, pipeline

local function make(width, format)
	return Texture.New{
		width = width,
		height = width,
		format = format,
		image = {usage = {"storage", "sampled", "transfer_src", "transfer_dst"}},
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
end

-- the textures, once there are some: export.surface, export.foam, export.drift
function export.Prepare(cells)
	size = cells

	if not export.surface or export.surface:GetWidth() ~= cells then
		export.surface = make(cells, "r32g32b32a32_sfloat")
		export.drift = make(cells, "r16g16b16a16_sfloat")
		export.foam = make(FOAM_SIZE, "r8g8b8a8_unorm")
	end

	pipeline = pipeline or
		EasyPipelineCompute.New{
			Name = "nearshore_export",
			LocalSize = {x = 8, y = 8, z = 1},
			StorageImages = {
				{Name = "out_surface", Format = "rgba32f"},
				{Name = "out_foam", Format = "rgba8"},
				{Name = "out_drift", Format = "rgba16f"},
			},
			Block = {
				{"state", "uint64_t"},
				{"bed", "uint64_t"},
				{"extra", "uint64_t"},
				{"splat", "uint64_t"},
				{"drift", "uint64_t"},
				{"size", "int"},
				{"cell", "float"},
				{"sea_level", "float"},
				Write = function(self, block)
					block.state = sim:GetStateBuffer():GetDeviceAddress()
					block.bed = sim:GetBedBuffer():GetDeviceAddress()
					block.extra = sim:GetFoamBuffer():GetDeviceAddress()
					block.splat = sim:GetSplatBuffer():GetDeviceAddress()
					block.drift = sim:GetDriftBuffer():GetDeviceAddress()
					block.size = sim.size
					block.cell = sim.cell
					block.sea_level = sim.sea_level
				end,
			},
			Shader = [[
				#define FOAM_SIZE ]] .. FOAM_SIZE .. [[

				]] .. nearshore.DRY_GLSL .. [[


				struct Cells_t { float4 c[]; }; typealias Cells = Ptr<Cells_t>;
				struct Floats_t { float f[]; }; typealias Floats = Ptr<Floats_t>;
				struct Uints_t { uint d[]; }; typealias Uints = Ptr<Uints_t>;

				int cell_index(int2 p) {
					p = clamp(p, int2(0), int2(compute.size - 1));
					return p.y * compute.size + p.x;
				}

				// the water level where there is water, else the neighbour's own
				float level_at(int2 p, float fallback) {
					int i = cell_index(p);
					float h = Cells(compute.state).c[i].x;
					return h > 0.005 ? Floats(compute.bed).f[i] + h : fallback;
				}

				float4 spline(float t) {
					float u = 1.0 - t;
					return float4(u * u * u, 3.0 * t * t * t - 6.0 * t * t + 4.0, 3.0 * u * u * u - 6.0 * u * u + 4.0, t * t * t) / 6.0;
				}

				void main() {
					int2 pixel = int2(thread_id.xy);

					if (all((pixel < int2(compute.size)))) {
						int i = cell_index(pixel);
						float h = Cells(compute.state).c[i].x;
						float bed = Floats(compute.bed).f[i];
						bool wet = h > 0.005;
						float level = nearshore_level(bed, h, compute.sea_level);
						float here = bed + h;

						// a dry cell next to wet ones carries the water's level on over itself, as a plane under the ground: where
						// the ground rises through it is the edge of the water, which then lies where it does and not at a cell
						// centre, the edge a drop to under the ground would make
						if (!wet) {
							float reaching = -1e9;

							for (int y = -1; y <= 1; y++) {
								for (int x = -1; x <= 1; x++) {
									int j = cell_index(pixel + int2(x, y));
									float hj = Cells(compute.state).c[j].x;

									if (hj > 0.005) reaching = max(reaching, Floats(compute.bed).f[j] + hj);
								}
							}

							if (reaching > -1e8) level = max(level, reaching);
						}
						float2 slope = wet ? float2(
							level_at(pixel + int2(1, 0), here) - level_at(pixel - int2(1, 0), here),
							level_at(pixel + int2(0, 1), here) - level_at(pixel - int2(0, 1), here)
						) / (2.0 * compute.cell) : float2(0.0);
						out_surface[pixel] = float4(level - compute.sea_level, clamp(slope, float2(-1.0), float2(1.0)), h);
						out_drift[pixel] = Cells(compute.drift).c[i];
					}

					if (pixel.x >= FOAM_SIZE || pixel.y >= FOAM_SIZE) return;

					float2 uv = (float2(pixel) + 0.5) / float(FOAM_SIZE);
					float pieces = float(Uints(compute.splat).d[pixel.y * FOAM_SIZE + pixel.x]) / 256.0;

					// wetness rounded over the cells
					float2 g = uv * float(compute.size) - 0.5;
					int2 base = int2(floor(g));
					float4 wx = spline(g.x - floor(g.x));
					float4 wy = spline(g.y - floor(g.y));
					float soaked = 0.0;

					for (int y = 0; y < 4; y++) {
						for (int x = 0; x < 4; x++) {
							soaked += wx[x] * wy[y] * Cells(compute.extra).c[cell_index(base + int2(x - 1, y - 1))].y;
						}
					}

					float churned = Cells(compute.extra).c[cell_index(int2(uv * float(compute.size)))].x;
					// the faintest trace of water, which outlasts the wetness by minutes
					out_foam[pixel] = float4(1.0 - exp(-pieces * 0.34), soaked, churned, smoothstep(0.002, 0.02, soaked));
				}
			]],
		}
end

-- write the textures from the simulation's state
function export.Run(cmd, current)
	sim = current
	local slot = render.GetCurrentFrame() or 1
	pipeline:BindStorageImage(cmd, slot, "out_surface", export.surface)
	pipeline:BindStorageImage(cmd, slot, "out_foam", export.foam)
	pipeline:BindStorageImage(cmd, slot, "out_drift", export.drift)
	local groups = math.ceil(math.max(size, FOAM_SIZE) / 8)
	pipeline:Dispatch(cmd, groups, groups, 1, slot)

	for _, texture in ipairs{export.surface, export.foam, export.drift} do
		render.TransitionResourceFrom(
			texture,
			"shader_read_only_optimal",
			{
				cmd = cmd,
				srcStage = "compute",
				dstStage = "all_commands",
				srcAccess = "shader_write",
				dstAccess = "shader_read",
			}
		)
	end
end

return export
