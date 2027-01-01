-- hairs (strands.lua) drawn one by one by compute shaders instead of as cards. Each frame their points are put on the screen and lit
-- (strand_points), the tiles of 8x8 pixels that hairs fall on are listed (strand_tiles), and how much of each pixel a hair covers is worked out
-- exactly (strand_draw), so one that is thinner than a pixel is only fainter. A pixel keeps the nearest LAYERS of them and how much all of them
-- cover, and only the listed tiles are blended over the scene. This is before the temporal anti-aliasing and has its jitter, like the
-- translucent pass whose light it uses
local ffi = require("ffi")
local vk = import("goluwa/bindings/vk.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local strands = import("goluwa/render3d/strands/strands.lua")
local strand_passes = {}
local MAX_OBJECTS = 1024
local LAYERS = 4
local TILE = 8
local LOCAL_SIZE = 64
local MAX_GROUPS = 65535
local RING = 4
local POINT_BYTES = 32
local HEADER_BYTES = 64
-- a hair is left out where this many meters are less than a pixel wide, down to this share of them, which are wider for it
local FULL_WIDTH = 0.28e-3
local LEAST, LEAST_FREE = 0.12, 0.04
-- how far hair goes past the cards it is drawn instead of, in meters
local MARGIN = 0.03
-- hair on skin fades out between these shares, it is only seen from close by
local SKIN_LEAST, SKIN_ALL = 0.18, 0.4
local BufferCopy = ffi.typeof("$[1]", vk.VkBufferCopy)
local Object = ffi.typeof([[struct {
	float world[16];
	float previous[16];
	uint64_t points;
	uint64_t vertices;
	uint64_t previous_positions;
	uint32_t count;
	uint32_t first;
	uint64_t bound;
	uint64_t frames;
	uint64_t previous_frames;
	float thickness;
	float wetness;
	float color[3];
	float roughness;
	float color_tip[3];
	float specular;
	float strand;
	float scatter;
	float transmission;
	float kind;
}]])
local ObjectPtr = ffi.typeof("$ *", Object)
local Group = ffi.typeof("struct { uint32_t object; uint32_t first; }")
local GroupPtr = ffi.typeof("$ *", Group)
-- kept when the file is loaded again
strands.state = strands.state or {tile_capacity = 4096, retired = {}}
local state = strands.state

local function create_buffer(size, usage, host, label)
	local buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"}

	if usage then buffer_usage[#buffer_usage + 1] = usage end

	return render.CreateBuffer{
		byte_size = size,
		buffer_usage = buffer_usage,
		memory_property = host and {"host_visible", "host_coherent"} or {"device_local"},
		label = label,
	}
end

local function retire(buffer)
	if buffer then
		state.retired[#state.retired + 1] = {buffer = buffer, frame = render.frame_serial}
	end
end

local function round_up(count)
	return 2 ^ math.ceil(math.log(math.max(count, 1)) / math.log(2))
end

-- the share of the hairs with points of their own that the nearest of them needs, nil if none of them is on the screen
local function get_share(row, world, camera, view, projection, height)
	local box = row.polygon3d:GetAABB()
	local center = box:GetCenter()
	local x, y, z = world:TransformVectorUnpacked(center:Unpack())
	local scale = math.sqrt(world.m10 ^ 2 + world.m11 ^ 2 + world.m12 ^ 2)
	local radius = ((box:GetMax() - box:GetMin()):GetLength() * 0.5 + MARGIN) * scale
	x, y, z = view:TransformVectorUnpacked(x, y, z)

	if z > radius then return end

	local px, py = math.abs(projection.m00), math.abs(projection.m11)

	if
		math.abs(x) * px > -z + radius * math.sqrt(px * px + 1)
		or
		math.abs(y) * py > -z + radius * math.sqrt(py * py + 1)
	then
		return
	end

	local near = math.max(-z - radius, 0.01 * camera:GetScale())
	local to_pixels = py * 0.5 * height / near
	return math.min(math.max(FULL_WIDTH * scale * to_pixels, LEAST_FREE), 1)
end

-- the hairs of this frame and room for them
local function prepare(cmd)
	for i = #state.retired, 1, -1 do
		if render.frame_serial - state.retired[i].frame > 8 then
			state.retired[i].buffer:Remove()
			table.remove(state.retired, i)
		end
	end

	local serial = system.GetFrameNumber()
	state.objects = state.objects or
		create_buffer(ffi.sizeof(Object) * MAX_OBJECTS * RING, nil, true, "strand objects")
	state.object_data = state.object_data or ffi.cast(ObjectPtr, state.objects:Map())
	local ring = serial % RING
	local object_base = ring * MAX_OBJECTS
	local objects, points, groups = 0, 0, 0
	local drawn = {}
	local camera = render3d.GetCamera()
	local view, projection = camera:BuildViewMatrix(), camera:BuildProjectionMatrix()
	local height = render3d.GetRenderSize().y
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "transfer", memoryBarrier = true}

	for _, row in pairs(strands.rows) do
		local source = row.source
		local vertex_buffer = row.polygon3d.mesh and row.polygon3d.mesh.vertex_buffer
		local share = 1

		if source.IsFree then
			share = get_share(row, row.entry.transform:GetWorldMatrix(), camera, view, projection, height)

			if source.OnSkin and share and share <= SKIN_LEAST then share = nil end
		end

		if objects < MAX_OBJECTS and vertex_buffer and share and source:GetCount() > 1 then
			local object = state.object_data[object_base + objects]
			local buffer, upload = source:GetBuffer()

			if upload then
				cmd:CopyBuffer(upload, buffer, BufferCopy{{0, 0, upload.size}}, 1)
				retire(upload)
			end

			-- the one that is worn has a simulation of its own (components/cloth.lua)
			local motion = source.Guides and row.polygon3d.StrandMotion
			local frames, previous_frames

			if motion then frames, previous_frames = motion:GetFrames() end

			if frames then
				local bound, bound_upload = source:GetBoundBuffer()

				if bound_upload then
					cmd:CopyBuffer(bound_upload, bound, BufferCopy{{0, 0, bound_upload.size}}, 1)
					retire(bound_upload)
				end

				object.bound, object.frames, object.previous_frames = bound:GetDeviceAddress(), frames, previous_frames
			else
				object.bound = 0
			end

			local wetness = source.HasClumps and row.entry.primitive.StrandWetness or 0

			if wetness > 0 then
				local clumps, clump_upload = source:GetClumpBuffer()

				if clump_upload then
					cmd:CopyBuffer(clump_upload, clumps, BufferCopy{{0, 0, clump_upload.size}}, 1)
					retire(clump_upload)
				end

				object.bound = clumps:GetDeviceAddress()
			end

			object.wetness = wetness
			-- the shader fades the last tenth of them
			local count = source:GetCountOf(share * 1.1)
			row.entry.transform:GetWorldMatrix():CopyToFloatPointer(object.world)
			ffi.copy(object.previous, row.frame == serial - 1 and row.last or object.world, 64)
			ffi.copy(row.last, object.world, 64)
			row.frame = serial
			local material = row.material
			local color, tip = source.Color, source.ColorTip
			local red, green, blue

			if row.fuzz then
				red, green, blue = unpack(row.fuzz.Color)
			else
				local tint = material:GetColorMultiplier()
				red, green, blue = tint.r, tint.g, tint.b
			end

			object.points = buffer:GetDeviceAddress()
			object.vertices = vertex_buffer:GetBuffer():GetDeviceAddress()
			object.previous_positions = vertex_buffer.previous_positions and
				vertex_buffer.previous_positions:GetDeviceAddress() or
				0
			object.count, object.first = count, points
			object.thickness = row.fuzz and row.fuzz.Thickness or 1
			object.color[0], object.color[1], object.color[2] = color[1] * red, color[2] * green, color[3] * blue
			object.color_tip[0], object.color_tip[1], object.color_tip[2] = tip[1] * red, tip[2] * green, tip[3] * blue

			if source.OnSkin then
				object.roughness, object.specular = source.Roughness, source.Specular
				object.strand, object.scatter, object.transmission = source.Strand, source.Scatter, source.Transmission
				object.kind = 2
			else
				object.roughness = source.Roughness * material:GetRoughnessMultiplier()
				object.specular = material:GetSpecularMultiplier()
				object.thickness = material:GetStrandThickness()
				object.strand = material:GetStrand()
				object.scatter = material:GetStrandScatter()
				object.transmission = material:GetDiffuseTransmission()
				object.kind = source.IsFree and 1 or 0
			end

			objects = objects + 1
			drawn[objects] = count
			points = points + count
			groups = groups + math.ceil(count / LOCAL_SIZE)
		end
	end

	state.group_count = math.min(groups, MAX_GROUPS)
	state.frame = serial

	if not state.groups or state.group_capacity < groups then
		retire(state.groups)
		state.group_capacity = round_up(math.max(groups, 256))
		state.groups = create_buffer(ffi.sizeof(Group) * state.group_capacity * RING, nil, true, "strand groups")
		state.group_data = ffi.cast(GroupPtr, state.groups:Map())
	end

	local group_base = ring * state.group_capacity
	local at = group_base

	for i = 1, objects do
		for first = 0, drawn[i] - 1, LOCAL_SIZE do
			state.group_data[at].object, state.group_data[at].first = i - 1, first
			at = at + 1
		end
	end

	state.objects_address = state.objects:GetDeviceAddress() + object_base * ffi.sizeof(Object)
	state.groups_address = state.groups:GetDeviceAddress() + group_base * ffi.sizeof(Group)

	if not state.points or state.point_capacity < points then
		retire(state.points)
		state.point_capacity = round_up(math.max(points, 4096))
		state.points = create_buffer(POINT_BYTES * state.point_capacity, nil, false, "strand screen points")
	end

	local size = render3d.GetRenderSize()
	local tiles_x, tiles_y = math.ceil(size.x / TILE), math.ceil(size.y / TILE)

	if state.tiles_x ~= tiles_x or state.tiles_y ~= tiles_y then
		retire(state.tiles)
		state.tiles = create_buffer(tiles_x * tiles_y * 4, nil, false, "strand tiles")
		state.tiles_x, state.tiles_y = tiles_x, tiles_y
	end

	-- as many tiles as the frames before asked for
	local peak = state.list_pointer and state.list_pointer[8] or 0

	if not state.list or peak > state.tile_capacity then
		state.tile_capacity = math.max(state.tile_capacity, round_up(peak * 1.25))
		retire(state.list)
		retire(state.blocks)
		local pixels = state.tile_capacity * TILE * TILE
		state.list = create_buffer(
			HEADER_BYTES + state.tile_capacity * 4,
			"indirect_buffer",
			true,
			"strand tile list"
		)
		state.list_pointer = ffi.cast("uint32_t *", state.list:Map())
		state.list_pointer[8] = 0
		state.covers_offset = pixels * LAYERS * 8
		state.blocks = create_buffer(state.covers_offset + pixels * 4, nil, false, "strand pixels")
	end

	cmd:FillBuffer(state.tiles, 0, tiles_x * tiles_y * 4, 0)
	-- the arguments of a draw, those of a dispatch and the counter
	cmd:FillBuffer(state.list, 0, 32, 0)
	cmd:FillBuffer(state.list, 0, 4, 6)
	cmd:FillBuffer(state.list, 20, 8, 1)
	cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
end

local BLOCK = {
	{"objects", "uint64_t"},
	{"groups", "uint64_t"},
	{"screen_points", "uint64_t"},
	{"tiles", "uint64_t"},
	{"list", "uint64_t"},
	{"layers", "uint64_t"},
	{"covers", "uint64_t"},
	{"size", "vec2"},
	{"tiles_x", "int"},
	{"capacity", "int"},
	{"depth_tex", "int"},
}

local function get_block()
	return {
		Name = "strand_data",
		Block = BLOCK,
		Write = function(self, block)
			block.objects = state.objects_address
			block.groups = state.groups_address
			block.screen_points = state.points:GetDeviceAddress()
			block.tiles = state.tiles:GetDeviceAddress()
			block.list = state.list:GetDeviceAddress()
			block.layers = state.blocks:GetDeviceAddress()
			block.covers = state.blocks:GetDeviceAddress() + state.covers_offset
			local size = render3d.GetRenderSize()
			block.size[0], block.size[1] = size.x, size.y
			block.tiles_x = state.tiles_x
			block.capacity = state.tile_capacity
			block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
			return block
		end,
	}
end

local COMMON_GLSL = [[
	static const int STRAND_LAYERS = ]] .. LAYERS .. [[;
	static const int STRAND_TILE = ]] .. TILE .. [[;
	static const uint STRAND_NO_BLOCK = 0x80000000u;
	static const uint64_t STRAND_EMPTY = 0xFFFFFFFFFFFFFFFFull;
	// of what has been covered so far, as -log(1 - cover)
	static const float STRAND_COVER_STEPS = 65536.0;

	// on the screen, in pixels. The radius is below 0 at the end of a hair, and 0 all along one that is not drawn
	struct StrandPoint {
		float2 pixel;
		float depth;
		float radius;
		uint2 color;
		uint motion;
		uint last;
	};

	struct StrandGroup { uint object; uint first; };
	struct StrandPoints_t { StrandPoint p[]; }; typealias StrandPoints = Ptr<StrandPoints_t>;
	struct StrandGroups_t { StrandGroup g[]; }; typealias StrandGroups = Ptr<StrandGroups_t>;
	struct StrandWords_t { uint w[]; }; typealias StrandWords = Ptr<StrandWords_t>;
	struct StrandLayers_t { uint64_t l[]; }; typealias StrandLayers = Ptr<StrandLayers_t>;

	struct StrandObject {
		float4 world[4];
		float4 previous[4];
		uint2 points;
		uint2 vertices;
		uint2 previous_positions;
		uint count;
		uint first;
		// what the points go along with, 0 for hair without guides, and how that has moved and turned. For wet hair on cards what it sticks to
		uint2 bound;
		uint2 frames;
		uint2 previous_frames;
		float thickness;
		float wetness;
		float4 color;
		float4 color_tip;
		float4 look;
	};
	struct StrandObjects_t { StrandObject o[]; }; typealias StrandObjects = Ptr<StrandObjects_t>;
]]
local POINTS_GLSL = [[
	// the kinds of points (object.look.w)
	static const int STRAND_ON_CARD = 0;
	static const int STRAND_FREE = 1;
	static const int STRAND_ON_SKIN = 2;

	// as they are for a point on a card. A free one has its position in vertex, across and along, `at` where the stride is, and its normal and how open it is in `at`
	struct StrandSource {
		uint vertex;
		uint packed;
		float across;
		float along;
		float radius;
		float at;
	};
	struct StrandSources_t { StrandSource s[]; }; typealias StrandSources = Ptr<StrandSources_t>;
	struct StrandVertices_t { float v[]; }; typealias StrandVertices = Ptr<StrandVertices_t>;

]] .. vertex_layout.BuildGlslAccessors("strand_vertex", "StrandVertices") .. [[

	float3 strand_transform(float4 m[4], float3 p, float w) {
		return m[0].xyz * p.x + m[1].xyz * p.y + m[2].xyz * p.z + m[3].xyz * w;
	}

	static const float STRAND_SKIN_FACING = 0.2;
	static const float STRAND_SKIN_REACH = ]] .. strands.SKIN_REACH .. [[;

	float4 strand_weights(StrandSource s, int kind) {
		if (kind == STRAND_ON_SKIN) {
			float2 to = unpackUnorm2x16ToFloat(asuint(s.along));
			return float4(1.0 - to.x - to.y, to, 0.0);
		}

		return float4((1.0 - s.across) * (1.0 - s.along), s.across * (1.0 - s.along), (1.0 - s.across) * s.along, s.across * s.along);
	}

	uint4 strand_corners(StrandSource s, int kind) {
		if (kind == STRAND_ON_SKIN) {
			uint others = asuint(s.across);
			return uint4(s.vertex, others & 0xFFFFu, others >> 16u, others >> 16u);
		}

		uint next = s.vertex + (s.packed & 0xFFu);
		return uint4(s.vertex, s.vertex + 1u, next, next + 1u);
	}

	// where a point is that is held by these
	float3 strand_place(StrandSource s, int kind, float4 w, float3 p0, float3 p1, float3 p2, float3 p3) {
		float3 p = p0 * w.x + p1 * w.y + p2 * w.z + p3 * w.w;

		if (kind == STRAND_ON_SKIN) {
			float3 off = unpackSnorm4x8ToFloat(asuint(s.at)).xyz * STRAND_SKIN_REACH;
			float3 x = normalize(p1 - p0 + 1e-20);
			float3 z = normalize(cross(p1 - p0, p2 - p0) + 1e-20);
			p += x * off.x + cross(z, x) * off.y + z * off.z;
		}

		return p;
	}

	float3 strand_position(StrandVertices vertices, StrandSource s, int kind) {
		if (kind == STRAND_FREE) return float3(asfloat(s.vertex), s.across, s.along);

		uint4 c = strand_corners(s, kind);
		return strand_place(s, kind, strand_weights(s, kind), strand_vertex_position(vertices, c.x), strand_vertex_position(vertices, c.y), strand_vertex_position(vertices, c.z), strand_vertex_position(vertices, c.w));
	}

	// how far wet hairs go to the one they stick to at their tips, and how much longer than straight that is
	static const float STRAND_CLUMP = 0.88;
	static const float STRAND_CLUMP_BEND = 0.75;

	float3 strand_card_middle(StrandVertices vertices, uint i) {
		return (strand_vertex_position(vertices, i) + strand_vertex_position(vertices, i + 1u)) * 0.5;
	}

	// where a point on a card is. Wet ones lean together to the tips, and stay as long as they are
	float3 strand_wet_position(StrandVertices vertices, StrandSource s, StrandObject object, uint i, int kind) {
		float3 p = strand_position(vertices, s, kind);

		if (kind != STRAND_ON_CARD || object.wetness <= 0.0) return p;

		StrandWords clumps = StrandWords(packUint2x32(object.bound));
		uint own = clumps.w[i * 2u] & 0xFFFFFFu;
		uint last_row = (clumps.w[i * 2u] >> 24u) * (s.packed & 0xFFu);
		uint leader = clumps.w[i * 2u + 1u];

		if (last_row == 0u || leader == own) return p;

		float3 root = strand_card_middle(vertices, leader);
		float size = distance(strand_card_middle(vertices, own), strand_card_middle(vertices, own + last_row));
		float leader_size = distance(root, strand_card_middle(vertices, leader + last_row));
		StrandSource there = s;
		there.vertex = leader + (s.vertex - own);
		there.across = 0.5;
		float3 to = root + (strand_position(vertices, there, kind) - root) * min(size / max(leader_size, 1e-7), 1.0);
		// short ones do not reach the others
		float apart = distance(root, strand_card_middle(vertices, own));
		float held = saturate(size / max(apart, 1e-7) * 0.7 - 0.25);
		return lerp(p, to, object.wetness * STRAND_CLUMP * held * pow(s.at, STRAND_CLUMP_BEND));
	}

	struct StrandFrames_t { float4 v[]; }; typealias StrandFrames = Ptr<StrandFrames_t>;
	// how much further one hair goes than the next, and at most in meters
	static const float STRAND_LOOSE = 0.3;
	static const float STRAND_LOOSE_MOST = 0.006;

	float3 strand_rotate(float4 q, float3 v) {
		return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + v * q.w);
	}

	// where the guide takes a point that is at p when it is at rest
	float3 strand_guided(StrandFrames frames, uint at, float3 p, float loose) {
		if (at == 0xFFFFFFFFu) return p;

		uint i = (at & 0xFFFFu) * 2u;
		float3 a = strand_rotate(frames.v[i], p) + frames.v[i + 1u].xyz;
		float3 b = strand_rotate(frames.v[i + 2u], p) + frames.v[i + 3u].xyz;
		float3 moved = lerp(a, b, float(at >> 16u) / 65535.0) - p;
		float far = length(moved);
		return p + moved * (1.0 + loose * min(1.0, STRAND_LOOSE_MOST / max(far * STRAND_LOOSE, 1e-6)));
	}

	float3 strand_guided_direction(StrandFrames frames, uint at, float3 v) {
		if (at == 0xFFFFFFFFu) return v;

		uint i = (at & 0xFFFFu) * 2u;
		return lerp(strand_rotate(frames.v[i], v), strand_rotate(frames.v[i + 2u], v), float(at >> 16u) / 65535.0);
	}

	float3 strand_previous_at(StrandVertices positions, uint i) {
		return float3(positions.v[i * 4u], positions.v[i * 4u + 1u], positions.v[i * 4u + 2u]);
	}

	float3 strand_light(float3 P, float3 N, float3 T, float3 V, float2 pixel, StrandObject object, float3 color, float open, int kind) {
		float2 screen_uv = pixel / lighting_data.render_size;
		tl_frag_coord = pixel;
		Surface s;
		default_surface_features(s);
		s.world_pos = P;
		s.V = V;
		s.geometric_N = N;
		s.vertex_N = N;
		s.N = bend_normal_to_view(N, V);
		s.albedo = color;
		s.alpha = 1.0;
		s.metallic = 0.0;
		s.emissive = float3(0.0);
		s.medium_slot = 0.0;
		s.specular = object.color_tip.w;
		s.perceptual_roughness = object.color.w;
		s.roughness_alpha = object.color.w * object.color.w;
		s.strand = object.look.x;
		s.strand_scatter = object.look.y;
		s.transmission = object.look.z;
		s.strand_T = T;
		// the shadow of the hair is that of its cards, which are not as fine as it is. Down on the skin there is no hair above
		s.strand_depth = kind == STRAND_ON_SKIN ? 0.0 : STRAND_TOP * s.strand_scatter - log(max(open, 0.1));
		s.F0 = float3(0.04 * s.specular);
		s.NdotV = max(dot(s.N, V), 0.001);
		finish_surface_features(s);
		float3 specular;
		float3 light = get_direct_light(s, specular);
		light += specular;
		// as get_indirect_light of the lighting pass
		float sky_visibility;
		// what a rough hair mirrors is mostly the skin and the hairs next to it, and not the sky behind them
		float3 irradiance = get_gi_irradiance(screen_uv, P, N, V, true, sky_visibility);
		// and gets into it through more of the hair, whose color it takes on
		irradiance *= open * pow(color / max(luminance(color), 1e-4), float3(0.5 - 0.5 * open));
		// of a round hair, in the middle between what faces the camera and its edges
		float round_NdotV = 0.7 * sqrt(saturate(1.0 - dot(T, V) * dot(T, V)));
		float2 env_brdf = sample_texture(TEXTURE(lighting_data.brdf_lut_tex), float2(round_NdotV, s.perceptual_roughness)).rg;
		float3 specular_albedo = (s.F0 * env_brdf.x + F90(s.F0) * env_brdf.y) * GGXEnergyCompensation(s.F0, env_brdf);
		light += (1.0 - specular_albedo) * irradiance * color * lerp(1.0, s.strand_scatter, s.strand) + irradiance * specular_albedo;

		if (lighting_data.fog != 0) {
			float3 through;
			float3 scattered = get_volumetric_fog(screen_uv, distance(P, lighting_data.camera_position.xyz), through) + froxel_halo(screen_uv) + froxel_droplet(screen_uv);
			light = light * through + scattered;
		}

		return light * get_pre_exposure();
	}

	void main() {
		StrandGroup group = StrandGroups(strand_data.groups).g[workgroup_id.x];
		StrandObject object = StrandObjects(strand_data.objects).o[group.object];
		uint i = group.first + workgroup_thread_id.x;

		if (i >= object.count) return;

		StrandSources sources = StrandSources(packUint2x32(object.points));
		StrandVertices vertices = StrandVertices(packUint2x32(object.vertices));
		StrandSource s = sources.s[i];
		bool is_last = ((s.packed >> 8u) & 0xFFu) != 0u;
		StrandPoint point;
		point.pixel = float2(0.0);
		point.depth = 0.0;
		point.radius = 0.0;
		point.color = uint2(0u);
		point.motion = 0u;
		point.last = is_last ? 1u : 0u;
		StrandPoints points = StrandPoints(strand_data.screen_points);
		uint to = object.first + i;
		int kind = int(object.look.w + 0.5);
		float3 rest = strand_wet_position(vertices, s, object, i, kind);
		float3 local = rest;
		uint bound = 0xFFFFFFFFu;
		float loose = 0.0;

		if (kind != STRAND_ON_CARD && any(object.bound != uint2(0u))) {
			bound = StrandWords(packUint2x32(object.bound)).w[i];
			loose = (frac(float(s.packed >> 24u) * 0.618034 + float((s.packed >> 16u) & 0xFFu) * 0.414214) - 0.5) * STRAND_LOOSE;
			local = strand_guided(StrandFrames(packUint2x32(object.frames)), bound, rest, loose);
		}

		float3 P = strand_transform(object.world, local, 1.0);
		float4 clip = mul(float4(P, 1.0), mul(lighting_data.view, lighting_data.projection));
		float3 to_camera = lighting_data.camera_position.xyz - P;
		float away = length(to_camera);
		float2 ndc = clip.xy / max(clip.w, 1e-6);

		if (clip.w < 0.01 * lighting_data.view_scale || any(abs(ndc) > float2(1.2))) {
			points.p[to] = point;
			return;
		}

		float scale = length(object.world[1].xyz);
		float to_pixels = abs(lighting_data.projection[1][1]) * 0.5 * lighting_data.render_size.y / clip.w;
		float radius = s.radius * object.thickness * scale * to_pixels;
		// where they are far thinner than a pixel, fewer and wider ones look the same
		float whole_share = ]] .. FULL_WIDTH .. [[ * scale * to_pixels;
		float share = clamp(whole_share, kind != STRAND_ON_CARD ? ]] .. LEAST_FREE .. [[ : ]] .. LEAST .. [[, 1.0);
		float order = float(s.packed >> 24u) / 255.0;
		float kept = share >= 1.0 ? 1.0 : saturate((share * 1.1 - order) / 0.1);

		if (kind == STRAND_ON_SKIN) kept *= smoothstep(]] .. SKIN_LEAST .. [[, ]] .. SKIN_ALL .. [[, whole_share);

		if (kept <= 0.0) {
			points.p[to] = point;
			return;
		}

		float3 V = to_camera / max(away, 1e-6);
		float3 before = rest, after = rest;

		if (i > 0u && ((sources.s[i - 1u].packed >> 8u) & 0xFFu) == 0u) before = strand_wet_position(vertices, sources.s[i - 1u], object, i - 1u, kind);
		if (!is_last) after = strand_wet_position(vertices, sources.s[i + 1u], object, i + 1u, kind);

		float3 along = after - before;

		if (bound != 0xFFFFFFFFu) along = strand_guided_direction(StrandFrames(packUint2x32(object.frames)), bound, along);

		float3 T = strand_transform(object.world, along, 0.0);
		T = dot(T, T) > 0.0 ? normalize(T) : float3(0.0, 1.0, 0.0);
		uint4 c = strand_corners(s, kind);
		float4 w = strand_weights(s, kind);
		float3 N;
		float at = s.at;
		float open = 1.0;
		float point_cover = 1.0;

		if (kind == STRAND_FREE) {
			float4 own = unpackUnorm4x8ToFloat(asuint(s.at));
			N = own.xyz * 2.0 - 1.0;

			if (bound != 0xFFFFFFFFu) N = strand_guided_direction(StrandFrames(packUint2x32(object.frames)), bound, N);

			open = own.w;
			at = float(s.packed & 0xFFu) / 255.0;
		} else {
			N = strand_vertex_normal(vertices, c.x) * w.x + strand_vertex_normal(vertices, c.y) * w.y + strand_vertex_normal(vertices, c.z) * w.z + strand_vertex_normal(vertices, c.w) * w.w;
		}

		if (kind == STRAND_ON_SKIN) at = float(s.packed & 0xFFu) / 255.0;

		N = normalize(strand_transform(object.world, N, 0.0) + 1e-20);

		// on the other side of the head
		if (kind == STRAND_ON_SKIN && dot(N, V) < -0.45) {
			points.p[to] = point;
			return;
		}

		// it is clear, so against the skin behind it there is little to see of it, and more where one looks along the skin
		if (kind == STRAND_ON_SKIN) point_cover = lerp(STRAND_SKIN_FACING, 1.0, pow(1.0 - saturate(dot(N, V)), 2.0));

		float tone = float((s.packed >> 16u) & 0xFFu) / 255.0;
		float3 color = lerp(object.color.rgb, object.color_tip.rgb, smoothstep(0.3, 1.0, at)) * (0.55 + 0.9 * tone);

		// water makes them darker, and their shine narrower
		if (object.wetness > 0.0) {
			color *= lerp(1.0, 0.35, object.wetness);
			object.color.w = lerp(object.color.w, 0.36, object.wetness);
		}

		float3 previous_local = local;

		if (bound != 0xFFFFFFFFu) previous_local = strand_guided(StrandFrames(packUint2x32(object.previous_frames)), bound, rest, loose);

		if (kind != STRAND_FREE && any(object.previous_positions != uint2(0u))) {
			StrandVertices previous = StrandVertices(packUint2x32(object.previous_positions));
			previous_local = strand_place(s, kind, w, strand_previous_at(previous, c.x), strand_previous_at(previous, c.y), strand_previous_at(previous, c.z), strand_previous_at(previous, c.w));

			if (object.wetness > 0.0) previous_local += rest - strand_position(vertices, s, kind);
		}

		float4 previous_clip = mul(float4(strand_transform(object.previous, previous_local, 1.0), 1.0), mul(lighting_data.prev_view, lighting_data.prev_projection));
		float2 motion = previous_clip.w > 1e-4 ? (ndc - previous_clip.xy / previous_clip.w) * 0.5 : float2(0.0);
		point.pixel = (ndc * 0.5 + 0.5) * lighting_data.render_size;
		// a little nearer, so that a root does not go in and out of the skin
		point.depth = clip.z / clip.w * (1.0 + 0.15e-3 * scale / clip.w);
		point.radius = radius * kept * point_cover / min(share, 1.0);
		float3 light = float3(0.0);
		float scene = fetch_texel(TEXTURE(strand_data.depth_tex), clamp(int2(point.pixel), int2(0), int2(strand_data.size) - 1), 0).r;

		// not for what is well behind the head
		if (scene <= 0.0 || clip.w - clip.z / scene < 0.025 * scale) light = strand_light(P, N, normalize(T + N * (tone - 0.5) * STRAND_TILT), V, point.pixel, object, clamp(color, float3(1e-3), float3(1.0)), open, kind);

		light = min(light, float3(65504.0));
		point.color = uint2(packHalf2x16(light.xy), packHalf2x16(float2(light.z, 0.0)));
		point.motion = packHalf2x16(motion);
		points.p[to] = point;
	}
]]
-- goes through the pixels that the piece of a hair from one point to the next covers, and calls strand_pixel with how much of each
local WALK_GLSL = [[
	// the integral of clamp(x, 0, 1)
	float strand_ramp(float x) {
		return x <= 0.0 ? 0.0 : (x < 1.0 ? 0.5 * x * x : x - 0.5);
	}

	// how much of the unit square whose lower edge is at 0 is below a line that crosses its middle at x and rises by `slope`
	float strand_below(float x, float slope) {
		return (strand_ramp(x + 0.5 * slope) - strand_ramp(x - 0.5 * slope)) / slope;
	}

	void main() {
		StrandGroup group = StrandGroups(strand_data.groups).g[workgroup_id.x];
		StrandObject object = StrandObjects(strand_data.objects).o[group.object];
		uint i = group.first + workgroup_thread_id.x;

		if (i + 1u >= object.count) return;

		uint id = object.first + i;
		StrandPoints points = StrandPoints(strand_data.screen_points);
		StrandPoint a = points.p[id];
		StrandPoint b = points.p[id + 1u];

		if (a.last != 0u || a.radius <= 0.0 || a.depth <= 0.0 || b.depth <= 0.0) return;

		float2 d = b.pixel - a.pixel;
		bool steep = abs(d.y) > abs(d.x);
		float2 from = steep ? a.pixel.yx : a.pixel;
		float2 to = steep ? b.pixel.yx : b.pixel;
		float2 size = steep ? strand_data.size.yx : strand_data.size;
		float2 way = to - from;

		if (abs(way.x) < 1e-4) return;

		float slope = way.y / way.x;
		// how wide a hair is measured along a column and not across itself
		float widen = sqrt(1.0 + slope * slope);
		float turned = max(abs(slope), 0.02);
		float low = max(min(from.x, to.x), 0.0), high = min(max(from.x, to.x), size.x);

		for (int x = int(floor(low)); float(x) < high; x++) {
			float part = min(high, float(x) + 1.0) - max(low, float(x));

			if (part <= 0.0) continue;

			float t = saturate((float(x) + 0.5 - from.x) / way.x);
			float center = from.y + way.y * t;
			float half_width = lerp(a.radius, b.radius, t) * widen;
			float depth = lerp(a.depth, b.depth, t);
			float reach = half_width + 0.5 * turned;
			int first = max(int(floor(center - reach)), 0);
			int last = min(int(floor(center + reach)), int(size.y) - 1);

			for (int y = first; y <= last; y++) {
				float cover = strand_below(center + half_width - float(y), turned) - strand_below(center - half_width - float(y), turned);
				cover *= part;

				if (cover > 0.0004) strand_pixel(steep ? int2(y, x) : int2(x, y), cover, depth, id);
			}
		}
	}
]]
local TILES_GLSL = [[
	static int2 strand_seen = int2(-1);

	void strand_pixel(int2 pixel, float cover, float depth, uint id) {
		int2 tile = pixel / STRAND_TILE;

		if (all(tile == strand_seen)) return;

		if (depth < fetch_texel(TEXTURE(strand_data.depth_tex), pixel, 0).r) return;

		strand_seen = tile;
		StrandWords tiles = StrandWords(strand_data.tiles);
		uint at = uint(tile.y * strand_data.tiles_x + tile.x);

		if (tiles.w[at] != 0u || atomic_or(tiles.w[at], STRAND_NO_BLOCK) != 0u) return;

		StrandWords list = StrandWords(strand_data.list);
		uint block = atomic_add(list.w[7], 1u);
		atomic_max(list.w[8], block + 1u);

		if (block >= uint(strand_data.capacity)) return;

		atomic_add(list.w[1], 1u);
		atomic_add(list.w[4], 1u);
		list.w[16u + block] = at;
		uint pixels = uint(STRAND_TILE * STRAND_TILE);

		for (uint i = 0u; i < pixels; i++) {
			for (uint k = 0u; k < uint(STRAND_LAYERS); k++) StrandLayers(strand_data.layers).l[(block * pixels + i) * uint(STRAND_LAYERS) + k] = STRAND_EMPTY;

			StrandWords(strand_data.covers).w[block * pixels + i] = 0u;
		}

		atomic_or(tiles.w[at], block + 1u);
	}
]]
local DRAW_GLSL = [[
	void strand_pixel(int2 pixel, float cover, float depth, uint id) {
		if (depth < fetch_texel(TEXTURE(strand_data.depth_tex), pixel, 0).r) return;

		int2 tile = pixel / STRAND_TILE;
		uint block = StrandWords(strand_data.tiles).w[uint(tile.y * strand_data.tiles_x + tile.x)] & ~STRAND_NO_BLOCK;

		if (block == 0u) return;

		int2 inside = pixel - tile * STRAND_TILE;
		uint at = (block - 1u) * uint(STRAND_TILE * STRAND_TILE) + uint(inside.y * STRAND_TILE + inside.x);
		cover = min(cover, 0.999);
		// far behind enough hair that nothing of it is seen
		uint covered = StrandWords(strand_data.covers).w[at];
		// the nearest has the largest depth
		uint64_t key = (uint64_t(~asuint(depth)) << 32) | (uint64_t(id & 0xFFFFFFu) << 8) | uint64_t(uint(clamp(sqrt(cover) * 255.0 + 0.5, 1.0, 255.0)));
		StrandLayers layers = StrandLayers(strand_data.layers);
		// the layers only get nearer, so what is behind the last of them stays behind it
		bool is_behind = key >= layers.l[at * uint(STRAND_LAYERS) + uint(STRAND_LAYERS - 1)];

		if (is_behind && covered > uint(8.0 * STRAND_COVER_STEPS)) return;

		atomic_add(StrandWords(strand_data.covers).w[at], uint(-log(1.0 - cover) * STRAND_COVER_STEPS + 0.5));

		if (is_behind) return;

		for (uint k = 0u; k < uint(STRAND_LAYERS); k++) {
			uint64_t other = atomic_min(layers.l[at * uint(STRAND_LAYERS) + k], key);
			key = max(other, key);

			if (key == STRAND_EMPTY) return;
		}
	}
]]
local RESOLVE_GLSL = [[
	// the light of the hairs in front of the scene and how much of it they let through
	float4 strand_resolve(uint at, float2 center, out float3 motion) {
		StrandPoints points = StrandPoints(strand_data.screen_points);
		StrandLayers layers = StrandLayers(strand_data.layers);
		float total = float(StrandWords(strand_data.covers).w[at]) / STRAND_COVER_STEPS;
		float3 light = float3(0.0);
		float3 sum = float3(0.0);
		float weight = 0.0;
		float through = 1.0;
		motion = float3(0.0);
		uint ids[STRAND_LAYERS];
		float covers[STRAND_LAYERS];

		for (int k = 0; k < STRAND_LAYERS; k++) {
			uint64_t key = layers.l[at * uint(STRAND_LAYERS) + uint(k)];
			ids[k] = uint(key >> 8) & 0xFFFFFFu;
			covers[k] = key == STRAND_EMPTY ? 0.0 : float(uint(key) & 0xFFu) / 255.0;
			covers[k] *= covers[k];
			total -= -log(1.0 - min(covers[k], 0.999));
		}

		for (int k = 0; k < STRAND_LAYERS; k++) {
			if (covers[k] <= 0.0) continue;

			float cover = covers[k];

			// two pieces of the same hair meet in this pixel
			for (int m = k + 1; m < STRAND_LAYERS; m++) {
				if (covers[m] > 0.0 && (ids[m] == ids[k] + 1u || ids[k] == ids[m] + 1u)) {
					cover += covers[m];
					covers[m] = 0.0;
				}
			}

			cover = min(cover, 1.0);
			uint id = ids[k];
			StrandPoint a = points.p[id];
			StrandPoint b = points.p[id + 1u];
			float2 way = b.pixel - a.pixel;
			float t = saturate(dot(center - a.pixel, way) / max(dot(way, way), 1e-8));
			float3 color = lerp(float3(unpackHalf2x16ToFloat(a.color.x), unpackHalf2x16ToFloat(a.color.y).x), float3(unpackHalf2x16ToFloat(b.color.x), unpackHalf2x16ToFloat(b.color.y).x), t);
			light += through * cover * color;
			motion += through * cover * float3(lerp(unpackHalf2x16ToFloat(a.motion), unpackHalf2x16ToFloat(b.motion), t), 1.0);
			sum += color * cover;
			weight += cover;
			through *= 1.0 - cover;
		}

		// those behind them, which were only counted
		if (weight > 0.0 && total > 0.002) {
			float rest = through * (1.0 - exp(-total));
			light += rest * sum / weight;
			motion += motion / max(motion.z, 1e-6) * rest;
			through -= rest;
		}

		return float4(light, through);
	}
]]

-- the points of this frame are there, which they are not while the shader is still being compiled
local function is_ready()
	return state.frame == system.GetFrameNumber() and state.group_count > 0
end

local function dispatch(self, cmd, frame, desc, bind)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}

	if bind then bind(self, cmd, desc) end

	self:UploadConstants()
	self.pipeline:Dispatch(cmd, state.group_count, 1, 1, desc, self.dynamic_offsets)
end

-- light: what the translucent pass lights a point in a compute shader with
function strand_passes.BuildPasses(light)
	local uniform_buffers = {}

	for i, block in ipairs(light.UniformBuffers) do
		-- what is written this early in the frame is not for the passes after it
		uniform_buffers[i] = table.shallow_copy(block)
		uniform_buffers[i].UploadScope = nil
	end

	uniform_buffers[#uniform_buffers + 1] = get_block()
	return {
		{
			Name = "strand_points",
			ComputePass = true,
			LocalSize = {x = LOCAL_SIZE, y = 1, z = 1},
			IsEnabled = strands.HasWork,
			UniformBuffers = uniform_buffers,
			DescriptorSets = light.DescriptorSets,
			CustomDeclarations = light.CustomDeclarations,
			OnDraw = function(self, cmd, fb, frame, desc)
				prepare(cmd)

				if not is_ready() then return end

				dispatch(self, cmd, frame, desc, light.Bind)
			end,
			Shader = light.Shader .. ibl.BEND_NORMAL_GLSL .. COMMON_GLSL .. POINTS_GLSL,
		},
		{
			Name = "strand_tiles",
			ComputePass = true,
			LocalSize = {x = LOCAL_SIZE, y = 1, z = 1},
			IsEnabled = strands.HasWork,
			UniformBuffers = {get_block()},
			OnDraw = function(self, cmd, fb, frame, desc)
				if not is_ready() then return end

				dispatch(self, cmd, frame, desc)
			end,
			Shader = COMMON_GLSL .. TILES_GLSL .. WALK_GLSL,
		},
		{
			Name = "strand_draw",
			ComputePass = true,
			LocalSize = {x = LOCAL_SIZE, y = 1, z = 1},
			IsEnabled = strands.HasWork,
			UniformBuffers = {get_block()},
			OnDraw = function(self, cmd, fb, frame, desc)
				if not is_ready() then return end

				dispatch(self, cmd, frame, desc)
				cmd:PipelineBarrier{
					srcStage = "compute",
					dstStage = {"vertex", "fragment", "compute", "draw_indirect"},
					memoryBarrier = true,
				}
			end,
			Shader = COMMON_GLSL .. DRAW_GLSL .. WALK_GLSL,
		},
		{
			Name = "strand_blend",
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			DontCreateFramebuffers = true,
			TargetFramebuffer = post_source.GetRawSceneSourceFramebuffer,
			IsEnabled = strands.HasWork,
			OnDraw = function(self, cmd)
				if not is_ready() then return end

				self:UploadConstants()
				cmd:DrawIndirect(state.list, 0, 1)
			end,
			Vertex = {
				Outputs = {{"block", "float"}},
				UniformBuffers = {get_block()},
				Shader = COMMON_GLSL .. [[
					void main() {
						uint at = StrandWords(strand_data.list).w[16u + uint(instance_id)];
						uint2 corner = uint2(uint(0x32u >> uint(vertex_id)) & 1u, uint(0x2Cu >> uint(vertex_id)) & 1u);
						float2 pixel = float2((uint2(at % uint(strand_data.tiles_x), at / uint(strand_data.tiles_x)) + corner) * uint(STRAND_TILE));
						out_block = float(instance_id);
						clip_position = float4(pixel / strand_data.size * 2.0 - 1.0, 0.5, 1.0);
					}
				]],
			},
			Fragment = {
				UniformBuffers = {get_block()},
				Shader = COMMON_GLSL .. RESOLVE_GLSL .. [[
					void main() {
						int2 pixel = int2(frag_position.xy);
						int2 inside = pixel % STRAND_TILE;
						uint at = uint(in_block + 0.5) * uint(STRAND_TILE * STRAND_TILE) + uint(inside.y * STRAND_TILE + inside.x);
						float3 motion;
						float4 color = strand_resolve(at, float2(pixel) + 0.5, motion);

						if (color.a >= 1.0) discard;

						set_color(color);
					}
				]],
			},
			CullMode = "none",
			Blend = true,
			SrcColorBlendFactor = "one",
			DstColorBlendFactor = "src_alpha",
			ColorBlendOp = "add",
			SrcAlphaBlendFactor = "zero",
			DstAlphaBlendFactor = "one",
			AlphaBlendOp = "add",
		},
	}
end

-- after the translucent pass has cleared its own: how the hairs move, for the temporal anti-aliasing
function strand_passes.BuildMotionPass()
	return {
		Name = "strand_motion",
		ComputePass = true,
		LocalSize = {x = TILE, y = TILE, z = 1},
		IsEnabled = strands.HasWork,
		StorageImages = {
			{
				Name = "out_motion",
				Format = "rgba16f",
				DstStage = "fragment",
				GetTexture = function()
					return render3d.pipelines.translucent_accumulate:GetFramebuffer():GetAttachment("motion")
				end,
			},
		},
		UniformBuffers = {get_block()},
		OnDraw = function(self, cmd, fb, frame, desc)
			if not is_ready() then return end

			self:UploadConstants()
			self.pipeline:DispatchIndirect(cmd, state.list, 16, desc, self.dynamic_offsets)
		end,
		Shader = COMMON_GLSL .. RESOLVE_GLSL .. [[
			void main() {
				uint tile = StrandWords(strand_data.list).w[16u + workgroup_id.x];
				int2 inside = int2(workgroup_thread_id.xy);
				int2 pixel = int2(int(tile) % strand_data.tiles_x, int(tile) / strand_data.tiles_x) * STRAND_TILE + inside;

				if (any(pixel >= int2(strand_data.size))) return;

				float3 motion;
				strand_resolve(workgroup_id.x * uint(STRAND_TILE * STRAND_TILE) + uint(inside.y * STRAND_TILE + inside.x), float2(pixel) + 0.5, motion);

				if (motion.z > 0.0) out_motion[pixel] = out_motion[pixel] + float4(motion, motion.z);
			}
		]],
	}
end

return strand_passes
