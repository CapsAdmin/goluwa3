local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local sky_columns = {}
-- where rain and snow reach, traced by the snow volume's cascades whenever the weather wants it (with or without lying
-- snow): for each column of each cascade (leaning with the fall) the heights of the first SURFACES solid surfaces the
-- fall lands on (a roof, the ground under it), the share of the fall that reaches each and the heights of the first
-- CROSSINGS pieces of vegetation the fall crosses above the first, each of which catches a share. Wetness, the snow
-- look, ground dust and the particles that fall or land read it, so they agree with the snow volume's mesh
sky_columns.MAX_CASCADES = 4
-- how far around a column's surface (in its cells) a point counts as on it
sky_columns.SURFACE_CELLS = 1.5
-- the snow volume's mesh carries its cascade in its second uv, so the gbuffer hands a finer cascade's square over to
-- it, as it was built (never where a finer one is about to be, or a cascade that moved first leaves a gap for a frame):
-- over a band of BLEND of the finer one's cells, starting HANDOVER of them inside its edge (where its blur runs out),
-- each draws a dithered share, so where they differ in height there is no line
sky_columns.HANDOVER = 4
sky_columns.BLEND = 12
sky_columns.SURFACES = 2
sky_columns.CROSSINGS = 8
sky_columns.COLUMN_TYPE = ffi.typeof(
	"struct { float surface[$]; float exposure[$]; float crossing[$]; }",
	sky_columns.SURFACES,
	sky_columns.SURFACES,
	sky_columns.CROSSINGS
)
local header_type = ffi.typeof(
	[[
	struct {
		uint64_t columns[$];
		int32_t origin[$][4];
		float fall[$][4];
		float cell[$];
		int32_t ready[$];
		float pass;
		int32_t count;
		int32_t size;
	}
]],
	sky_columns.MAX_CASCADES,
	sky_columns.MAX_CASCADES,
	sky_columns.MAX_CASCADES,
	sky_columns.MAX_CASCADES,
	sky_columns.MAX_CASCADES
)
-- what is set goes into the header of the frame being recorded only (Publish): one a frame in flight, or frames
-- recorded earlier and not yet drawn would read cascades as built since, with the meshes as they were
local state = {active = false, master = header_type(), slots = {}, address = 0ULL}

local function get_header()
	return state.master
end

function sky_columns.Publish()
	local slot = (
			(
				render.GetCurrentFrame() or
				1
			) - 1
		) % math.max(render.GetSwapchainImageCount() or 1, 1) + 1
	local entry = state.slots[slot]

	if not entry then
		local buffer = render.CreateBuffer{
			byte_size = ffi.sizeof(header_type),
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "sky_columns_header",
		}
		entry = {
			buffer = buffer,
			data = ffi.cast(ffi.typeof("$*", header_type), buffer:Map()),
			address = ffi.cast("uint64_t", buffer:GetDeviceAddress()),
		}
		state.slots[slot] = entry
	end

	ffi.copy(entry.data, state.master, ffi.sizeof(header_type))
	state.address = entry.address
end

-- pass is the share of the snow a piece of vegetation lets through
function sky_columns.SetLayout(count, size, pass)
	local header = get_header()
	header.count = count
	header.size = size
	header.pass = pass
end

-- a cascade as it was built: its columns, origin (in cells), cell size and the fall it leaned with (the lean of its
-- columns per unit of height over base)
function sky_columns.SetCascade(index, columns_address, origin, cell, lean_x, lean_z, base)
	local header = get_header()
	local i = index - 1
	header.columns[i] = columns_address
	header.origin[i][0], header.origin[i][1], header.origin[i][2] = origin[1], origin[2], origin[3]
	header.fall[i][0], header.fall[i][1], header.fall[i][2] = lean_x, lean_z, base
	header.cell[i] = cell
	header.ready[i] = 1
end

function sky_columns.SetActive(active)
	state.active = active
end

-- whether anything needs the columns (falling rain or snow, wet or snowy surfaces, ground dust), set by the weather
function sky_columns.SetWanted(wanted)
	state.wanted = wanted
end

function sky_columns.IsWanted()
	return state.wanted == true
end

-- the address of this frame's header, or 0 while no snow volume is built
function sky_columns.GetAddress()
	if not state.active then return 0ULL end

	return state.address
end

function sky_columns.GetAddressHalves()
	local address = sky_columns.GetAddress()
	return tonumber(ffi.cast("int32_t", address)),
	tonumber(ffi.cast("int32_t", address / 4294967296ULL))
end

function sky_columns.GetGLSL()
	local m = sky_columns.MAX_CASCADES
	-- guarded: the vertex stage's deformation (snow_ridges) and surface weather can land in one shader
	return [[
		#ifndef SKY_COLUMNS_GLSL
		#define SKY_COLUMNS_GLSL
		struct SkyColumnsHeader_t {
			uint64_t columns[]] .. m .. [[];
			int4 origin[]] .. m .. [[];
			float4 fall[]] .. m .. [[];
			float cell[]] .. m .. [[];
			int ready[]] .. m .. [[];
			float pass;
			int count;
			int size;
		}; typealias SkyColumnsHeader = Ptr<SkyColumnsHeader_t>;
		#define SNOW_CROSSINGS ]] .. sky_columns.CROSSINGS .. [[

		#define SNOW_SURFACES ]] .. sky_columns.SURFACES .. [[

		struct SnowColumn { float surface[SNOW_SURFACES]; float exposure[SNOW_SURFACES]; float crossing[SNOW_CROSSINGS]; };
		struct SkyColumnList_t { SnowColumn c[]; }; typealias SkyColumnList = Ptr<SkyColumnList_t>;

		// the share of the falling snow that reaches a point on a surface facing normal (0 to 1), from the finest
		// cascade of the snow volume that holds it: on one of its column's surfaces what the volume traced to it,
		// elsewhere under the first nothing, above the first (in a crown) a share less for each piece of vegetation
		// the fall crossed above it; filtered over the four columns around it. False where no cascade holds the point
		bool sky_columns_exposure(uint64_t address, float3 world_pos, float3 normal, out float exposure) {
			exposure = 0.0;

			if (address == 0ul) return false;

			SkyColumnsHeader h = SkyColumnsHeader(address);

			for (int c = 0; c < h.count; c++) {
				if (h.ready[c] == 0) continue;

				float cell = h.cell[c];
				float3 p = world_pos + normal * cell;
				float4 fall = h.fall[c];
				float2 local = (p.xz - fall.xy * (p.y - fall.z)) / cell - float2(h.origin[c].xz) - 0.5;

				if (any((local < float2(2.0))) || any((local >= float2(float(h.size) - 3.0)))) continue;

				int2 corner = int2(floor(local));
				float2 f = local - float2(corner);
				SkyColumnList list = SkyColumnList(h.columns[c]);
				float tolerance = cell * ]] .. string.format("%.3f", sky_columns.SURFACE_CELLS) .. [[;

				for (int k = 0; k < 4; k++) {
					int2 tap = corner + int2(k & 1, k >> 1);
					SnowColumn column = list.c[tap.y * h.size + tap.x];
					float over = p.y - column.surface[0];
					float value = 0.0;

					if (column.surface[0] < -1e8) {
						value = 1.0;
					} else if (over > tolerance) {
						int above = 0;

						for (int i = 0; i < SNOW_CROSSINGS; i++) above += column.crossing[i] > p.y ? 1 : 0;

						value = pow(h.pass, float(above));
					} else {
						for (int i = 0; i < SNOW_SURFACES; i++) {
							if (abs(p.y - column.surface[i]) < tolerance) value = column.exposure[i];
						}
					}

					exposure += value * ((k & 1) != 0 ? f.x : 1.0 - f.x) * ((k >> 1) != 0 ? f.y : 1.0 - f.y);
				}

				return true;
			}

			return false;
		}

		// the topmost solid surface on the line of fall through p (where the fall meets it), from the nearest column of
		// the finest cascade holding p, unfiltered (a filtered height at a roof edge would hang between the roof and the
		// ground), with its normal from the columns beside it where they lie on the same surface; false where no cascade
		// holds p or nothing solid is below its column
		bool sky_columns_surface(uint64_t address, float3 p, out float3 surface, out float3 normal) {
			surface = p;
			normal = float3(0.0, 1.0, 0.0);

			if (address == 0ul) return false;

			SkyColumnsHeader h = SkyColumnsHeader(address);

			for (int c = 0; c < h.count; c++) {
				if (h.ready[c] == 0) continue;

				float cell = h.cell[c];
				float4 fall = h.fall[c];
				int2 column = int2(floor((p.xz - fall.xy * (p.y - fall.z)) / cell)) - h.origin[c].xz;

				if (any((column < int2(1))) || any((column >= int2(h.size - 2)))) continue;

				SkyColumnList list = SkyColumnList(h.columns[c]);
				float here = list.c[column.y * h.size + column.x].surface[0];

				if (here < -1e8) return false;

				float rise_x = list.c[column.y * h.size + column.x + 1].surface[0] - here;
				float rise_z = list.c[(column.y + 1) * h.size + column.x].surface[0] - here;
				float3 sky = normalize(float3(fall.x, 1.0, fall.y));
				surface = p - sky * ((p.y - here) / sky.y);
				normal = normalize(float3(abs(rise_x) < cell * 2.0 ? -rise_x : 0.0, cell, abs(rise_z) < cell * 2.0 ? -rise_z : 0.0));
				return true;
			}

			return false;
		}

		// how far inside cascade c's square p is, from 0 at HANDOVER of its cells inside its edge to 1 BLEND cells on
		float sky_columns_inside(SkyColumnsHeader h, int c, float3 p) {
			float4 fall = h.fall[c];
			float3 local = float3(p.x - fall.x * (p.y - fall.z), p.y, p.z - fall.y * (p.y - fall.z)) / h.cell[c] - float3(h.origin[c].xyz);
			float3 edge = min(local, float3(float(h.size)) - local);
			return clamp((min(edge.x, min(edge.y, edge.z)) - ]] .. sky_columns.HANDOVER .. [[.0) / ]] .. sky_columns.BLEND .. [[.0, 0.0, 1.0);
		}

		// the share of cascade level's snow mesh drawn at p, as how much it keeps toward the edge of its own square
		// (handing over to the next coarser one, x) and how much finer cascades leave it (y): it is drawn where a dither
		// value is below x and at or above 1 - y, so a cascade and the next finer one draw opposite pixels of the band
		float2 sky_columns_share(uint64_t address, float3 p, int level) {
			if (address == 0ul) return float2(1.0);

			SkyColumnsHeader h = SkyColumnsHeader(address);
			float2 share = float2(1.0);

			if (level + 1 < h.count && h.ready[level + 1] != 0) share.x = sky_columns_inside(h, level, p);

			for (int c = 0; c < level; c++) {
				if (h.ready[c] != 0) share.y *= 1.0 - sky_columns_inside(h, c, p);
			}

			return share;
		}
		#endif
	]]
end

return sky_columns
