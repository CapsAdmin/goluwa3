-- What the simulation is turned into for drawing: a surface texture (height above sea level, slope, depth), a foam
-- texture (foam cover, wetness of the sand, turbulence) and a drift texture (where the water came from), written each
-- time the patch has been stepped. The surface goes through bore_face.lua, which gives the broken waves their faces
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local nearshore = import("goluwa/render3d/water/nearshore.lua")
local bore_face = import("goluwa/render3d/water/bore_face.lua")
local export = {}
-- as fine as the foam pieces are counted
local FOAM_SIZE = nearshore.SPLAT_SIZE
local sim, target, pipeline
local create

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

-- patches drawn in the same frame each bind their own textures to the pipelines they share, so each has descriptor sets
-- of its own: a few of them at most
local slots = 0

local function next_slot()
	slots = slots % 4 + 1
	return slots
end

-- what one patch is written into: surface, foam and drift textures, the water before its faces are drawn (base, see
-- bore_face.Run) and the faces themselves
function export.New(cells, metres)
	create()
	return {
		slot = next_slot(),
		size = cells,
		faces = bore_face.New(cells, metres or 0.25),
		base = render.CreateBuffer{
			byte_size = cells * cells * 16,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"device_local"},
			label = "nearshore surface before faces",
		},
		surface = make(cells, "r32g32b32a32_sfloat"),
		drift = make(cells, "r16g16b16a16_sfloat"),
		foam = make(FOAM_SIZE, "r8g8b8a8_unorm"),
	}
end

local shared

-- one patch for whoever has only one: its textures are then export.surface, export.foam, export.drift
function export.Prepare(cells, metres)
	if shared and shared.size == cells and shared.faces.cell == (metres or 0.25) then
		return
	end

	shared = export.New(cells, metres)
	export.surface, export.drift, export.foam, export.base = shared.surface, shared.drift, shared.foam, shared.base
	export.faces = shared.faces
end

function create()
	pipeline = pipeline or
		EasyPipelineCompute.New{
			Name = "nearshore_export",
			LocalSize = {x = 8, y = 8, z = 1},
			StorageImages = {
				{Name = "out_foam", Format = "rgba8"},
				{Name = "out_drift", Format = "rgba16f"},
			},
			Block = {
				{"state", "uint64_t"},
				{"bed", "uint64_t"},
				{"extra", "uint64_t"},
				{"splat", "uint64_t"},
				{"drift", "uint64_t"},
				{"base", "uint64_t"},
				{"size", "int"},
				{"cell", "float"},
				{"sea_level", "float"},
				Write = function(self, block)
					block.state = sim:GetStateBuffer():GetDeviceAddress()
					block.bed = sim:GetBedBuffer():GetDeviceAddress()
					block.extra = sim:GetFoamBuffer():GetDeviceAddress()
					block.splat = sim:GetSplatBuffer():GetDeviceAddress()
					block.drift = sim:GetDriftBuffer():GetDeviceAddress()
					block.base = target.base:GetDeviceAddress()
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
						Cells(compute.base).c[i] = float4(level - compute.sea_level, h, here - compute.sea_level, 0.0);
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

-- write the textures from the simulation's state, into what New gave for it or the shared ones. listing has the patch's
-- rollers listed for whoever throws water off them, see bore_face.Run
function export.Run(cmd, current, into, listing)
	sim, target = current, into or shared
	local slot = (
			render.GetCurrentFrame() or
			1
		) + (
			target.slot - 1
		) * math.max(render.GetSwapchainImageCount() or 1, 1)
	pipeline:BindStorageImage(cmd, slot, "out_foam", target.foam)
	pipeline:BindStorageImage(cmd, slot, "out_drift", target.drift)
	local groups = math.ceil(math.max(target.size, FOAM_SIZE) / 8)
	pipeline:Dispatch(cmd, groups, groups, 1, slot)

	for _, texture in ipairs{target.foam, target.drift} do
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

	if listing and listing.ear then listing.foam = target.foam end

	bore_face.Run(cmd, sim, target.base, target.surface, target.faces, listing)
	-- the simulation sheds its foam from the faces
	sim.roller = target.faces.cells
end

return export
