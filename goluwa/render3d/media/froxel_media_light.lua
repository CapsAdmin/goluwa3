local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local froxel_fog = import("goluwa/render3d/media/froxel_fog.lua")
-- what the froxel lights know about light in the froxel grid, for any medium: how much of the local lights' light gets past the scene (shadowed over unshadowed, filtered along the brightest light's line), and the emitters' light arriving before any medium scatters it with where it comes from. froxel_lights publishes it; it is read at a world point with the camera it was made with, so a pass that runs before the fog reads last frame's
local froxel_media_light = {}
-- a 2D atlas of the slices, so any pass reads it through the bindless 2D textures
froxel_media_light.COLUMNS = 8
local published = {}

function froxel_media_light.Publish(
	visibility,
	incident,
	local_incident,
	direction,
	cell_width,
	cell_height,
	emitter_count
)
	published.visibility = visibility
	published.incident = incident
	published.local_incident = local_incident
	published.direction = direction
	published.cell_width = cell_width
	published.cell_height = cell_height
	published.emitter_count = emitter_count
	published.view = render3d.GetCamera():BuildViewMatrix():Copy()
	published.projection = render3d.GetCamera():BuildUnjitteredProjectionMatrix():Copy()
	published.frame = system.GetFrameNumber()
end

-- the multiply scattered light in the world space volume around the camera, when the froxel lights spread it
function froxel_media_light.PublishSpread(texture, toward, walls_pos, walls_neg, grid, size)
	published.spread = texture
	published.spread_toward = toward
	published.spread_walls_pos = walls_pos
	published.spread_walls_neg = walls_neg
	published.spread_grid = grid
	published.spread_size = size
	published.spread_frame = system.GetFrameNumber()
end

-- each cell of the spread volume holds how far the first surface is from its centre along the six axis directions, in cells and at most one: a lookup between cells leaves out the ones a wall parts from the point, where blending them all carries a sealed room's light into the fog outside it
froxel_media_light.SPREAD_WALLS_GLSL = [[
		#ifndef SPREAD_WALLS_GLSL
		#define SPREAD_WALLS_GLSL
		// no wall near any of the cells the samples blend
		bool spread_walls_clear(float3 pos0, float3 pos1, float3 neg0, float3 neg1) {
			return min(min(min(pos0.x, pos0.y), pos0.z), min(min(pos1.x, pos1.y), pos1.z)) > 0.999 && min(min(min(neg0.x, neg0.y), neg0.z), min(min(neg1.x, neg1.y), neg1.z)) > 0.999;
		}

		// whether a cell reaches a point offset from its centre by this much, in cells: along each axis its first surface that way lies further than the point
		float spread_wall_weight(float3 pos, float3 neg, float3 offset) {
			float3 have = float3(offset.x > 0.0 ? pos.x : neg.x, offset.y > 0.0 ? pos.y : neg.y, offset.z > 0.0 ? pos.z : neg.z);
			float3 reach = saturate((have - abs(offset)) * 20.0 + 1.0);
			return reach.x * reach.y * reach.z;
		}
		#endif
]]

function froxel_media_light.GetBlockLayout()
	return {
		{"visibility_tex", "int"},
		{"incident_tex", "int"},
		{"local_tex", "int"},
		{"direction_tex", "int"},
		{"spread_tex", "int"},
		{"spread_toward_tex", "int"},
		{"spread_walls_pos_tex", "int"},
		{"spread_walls_neg_tex", "int"},
		{"spread_size", "int"},
		{"spread_grid", "vec4"},
		{"emitter_count", "int"},
		{"view", "mat4"},
		{"projection", "mat4"},
		{"params", "vec4"},
		{"grid", "vec4"},
	}
end

local function write_spread(self, block)
	if
		not published.spread_frame or
		system.GetFrameNumber() - published.spread_frame > 1
	then
		block.spread_tex = -1
		return
	end

	block.spread_tex = self:GetTextureIndex(published.spread)
	block.spread_toward_tex = self:GetTextureIndex(published.spread_toward)
	block.spread_walls_pos_tex = self:GetTextureIndex(published.spread_walls_pos)
	block.spread_walls_neg_tex = self:GetTextureIndex(published.spread_walls_neg)
	block.spread_size = published.spread_size
	local grid = published.spread_grid
	block.spread_grid[0], block.spread_grid[1], block.spread_grid[2], block.spread_grid[3] = grid.x, grid.y, grid.z, grid.w
end

function froxel_media_light.WriteBlock(self, block)
	write_spread(self, block)

	if not published.frame or system.GetFrameNumber() - published.frame > 1 then
		block.visibility_tex = -1
		block.incident_tex = -1
		block.local_tex = -1
		block.direction_tex = -1
		block.emitter_count = 0
		return
	end

	block.visibility_tex = self:GetTextureIndex(published.visibility)
	block.incident_tex = self:GetTextureIndex(published.incident)
	block.local_tex = self:GetTextureIndex(published.local_incident)
	block.direction_tex = self:GetTextureIndex(published.direction)
	block.emitter_count = published.emitter_count
	published.view:CopyToFloatPointer(block.view)
	published.projection:CopyToFloatPointer(block.projection)
	block.params[0] = froxel_fog.DEPTH_KNEE * render3d.GetCamera():GetScale()
	block.params[1] = froxel_fog.FAR
	block.params[2] = froxel_fog.SLICES
	block.params[3] = froxel_media_light.COLUMNS
	block.grid[0] = published.cell_width
	block.grid[1] = published.cell_height
	block.grid[2] = published.visibility:GetWidth()
	block.grid[3] = published.visibility:GetHeight()
end

function froxel_media_light.GetGLSL(block)
	return (
		(
			[[
		// the two atlas points around a world point and the weight between them, false outside the grid
		bool froxel_media_light_coords(float3 world_pos, out float2 uv0, out float2 uv1, out float t) {
			float4 clip = mul(float4(world_pos, 1.0), mul(@B.view, @B.projection));

			if (!(clip.w > 0.0)) return false;

			float2 uv = clip.xy / clip.w * 0.5 + 0.5;

			if (any((uv < float2(0.0))) || any((uv > float2(1.0)))) return false;

			float slices = @B.params.z;
			float s = slices * log(1.0 + clip.w / @B.params.x) / log(1.0 + @B.params.y / @B.params.x) - 0.5;

			if (s < -0.5 || s > slices - 0.5) return false;

			float2 cell_size = @B.grid.xy;
			float2 cell = clamp(uv * cell_size, float2(0.5), cell_size - 0.5);
			float z0 = clamp(floor(s), 0.0, slices - 1.0);
			float z1 = min(z0 + 1.0, slices - 1.0);
			uv0 = (float2(floored_mod(z0, @B.params.w), floor(z0 / @B.params.w)) * cell_size + cell) / @B.grid.zw;
			uv1 = (float2(floored_mod(z1, @B.params.w), floor(z1 / @B.params.w)) * cell_size + cell) / @B.grid.zw;
			t = clamp(s - z0, 0.0, 1.0);
			return true;
		}

		// how much of the local lights' light gets here past the scene, -1 outside the grid or behind a surface, where the caller falls back to its own visibility
		float froxel_light_visibility(float3 world_pos) {
			float2 uv0;
			float2 uv1;
			float t;

			if (@B.visibility_tex < 0 || !froxel_media_light_coords(world_pos, uv0, uv1, t)) return -1.0;

			float2 v = lerp(TEXTURE(@B.visibility_tex).SampleLevel(uv0, 0.0).rg, TEXTURE(@B.visibility_tex).SampleLevel(uv1, 0.0).rg, t);
			return v.y > 0.5 ? v.x / v.y : -1.0;
		}

]] .. froxel_media_light.SPREAD_WALLS_GLSL .. [[
		// light that scattered more than once arriving here, from the world space volume around the camera, and where it comes from summed by its luminance (its length over the light's luminance is how one sided it is); nothing outside it or when it is not spread
		float3 froxel_multiple_scattering(float3 world_pos, out float3 toward) {
			toward = float3(0.0);

			if (@B.spread_tex < 0) return float3(0.0);

			float n = float(@B.spread_size);
			float3 c = (world_pos - @B.spread_grid.xyz) / @B.spread_grid.w;

			if (any((c < float3(0.0))) || any((c > float3(n)))) return float3(0.0);

			c = clamp(c, float3(0.5), float3(n - 0.5));
			float z0 = floor(c.z - 0.5);
			float z1 = min(z0 + 1.0, n - 1.0);
			float2 size = float2(n * n, n);
			float2 uv0 = float2(z0 * n + c.x, c.y) / size;
			float2 uv1 = float2(z1 * n + c.x, c.y) / size;
			float t = clamp(c.z - 0.5 - z0, 0.0, 1.0);
			// stored times how open each cell is (outside the scene's surfaces), its alpha
			float4 field;

			if (spread_walls_clear(TEXTURE(@B.spread_walls_pos_tex).SampleLevel(uv0, 0.0).xyz, TEXTURE(@B.spread_walls_pos_tex).SampleLevel(uv1, 0.0).xyz, TEXTURE(@B.spread_walls_neg_tex).SampleLevel(uv0, 0.0).xyz, TEXTURE(@B.spread_walls_neg_tex).SampleLevel(uv1, 0.0).xyz)) {
				field = lerp(TEXTURE(@B.spread_tex).SampleLevel(uv0, 0.0), TEXTURE(@B.spread_tex).SampleLevel(uv1, 0.0), t);
				toward = lerp(TEXTURE(@B.spread_toward_tex).SampleLevel(uv0, 0.0).xyz, TEXTURE(@B.spread_toward_tex).SampleLevel(uv1, 0.0).xyz, t);
			} else {
				// a wall runs between the cells around the point: each counts only if it reaches the point
				float3 base = floor(c - 0.5);
				float3 f = c - 0.5 - base;
				field = float4(0.0);

				for (int i = 0; i < 8; i++) {
					float3 corner = float3(float(i & 1), float((i >> 1) & 1), float(i >> 2));
					float3 cell = min(base + corner, float3(n - 1.0));
					float2 uv = float2(cell.z * n + cell.x + 0.5, cell.y + 0.5) / size;
					float3 w3 = lerp(1.0 - f, f, corner);
					float w = w3.x * w3.y * w3.z * spread_wall_weight(TEXTURE(@B.spread_walls_pos_tex).SampleLevel(uv, 0.0).xyz, TEXTURE(@B.spread_walls_neg_tex).SampleLevel(uv, 0.0).xyz, f - corner);

					if (w <= 0.0) continue;

					field += TEXTURE(@B.spread_tex).SampleLevel(uv, 0.0) * w;
					toward += TEXTURE(@B.spread_toward_tex).SampleLevel(uv, 0.0).xyz * w;
				}
			}

			if (!(field.a > 1e-3)) {
				toward = float3(0.0);
				return float3(0.0);
			}

			toward /= field.a;
			return field.rgb / field.a;
		}

		// the light that scattered more than once that a medium with the Henyey-Greenstein phase g scatters into direction out, per unit of its scattering: the light's own spread of directions taken as a Henyey-Greenstein lobe as one sided as it is, and the two lobes combined by multiplying their g
		float3 froxel_multiple_scattering(float3 world_pos, float3 out_dir, float g) {
			float3 toward;
			float3 light = froxel_multiple_scattering(world_pos, toward);
			float length_toward = length(toward);

			if (length_toward <= 0.0) return light / (4.0 * PI);

			float one_sided = clamp(length_toward / max(dot(light, float3(0.2126, 0.7152, 0.0722)), 1e-30), 0.0, 1.0);
			return light * phase_henyey_greenstein(dot(out_dir, -toward / length_toward), g * one_sided);
		}

		// the emitters' light arriving here before any medium scatters it, and with local lights the local lights' light too (shadowed by the scene), the mean direction toward all of it, and how much it comes from that direction (1) rather than from all around (0)
		float3 froxel_incident_light(float3 world_pos, bool local_lights, out float3 direction, out float alignment) {
			direction = float3(0.0, 1.0, 0.0);
			alignment = 0.0;
			float2 uv0;
			float2 uv1;
			float t;

			if (@B.incident_tex < 0 || !froxel_media_light_coords(world_pos, uv0, uv1, t)) return float3(0.0);

			float valid = lerp(TEXTURE(@B.visibility_tex).SampleLevel(uv0, 0.0).g, TEXTURE(@B.visibility_tex).SampleLevel(uv1, 0.0).g, t);

			if (!(valid > 0.5)) return float3(0.0);

			float3 light = lerp(TEXTURE(@B.incident_tex).SampleLevel(uv0, 0.0).rgb, TEXTURE(@B.incident_tex).SampleLevel(uv1, 0.0).rgb, t) / valid;

			float3 summed = lerp(TEXTURE(@B.direction_tex).SampleLevel(uv0, 0.0).xyz, TEXTURE(@B.direction_tex).SampleLevel(uv1, 0.0).xyz, t) / valid;

			if (local_lights) {
				float3 spread_toward;
				light += lerp(TEXTURE(@B.local_tex).SampleLevel(uv0, 0.0).rgb, TEXTURE(@B.local_tex).SampleLevel(uv1, 0.0).rgb, t) / valid + froxel_multiple_scattering(world_pos, spread_toward);
				summed += spread_toward;
			}
			float length_summed = length(summed);

			if (length_summed > 0.0) {
				direction = summed / length_summed;
				alignment = clamp(length_summed / max(dot(light, float3(0.2126, 0.7152, 0.0722)), 1e-30), 0.0, 1.0);
			}

			return light;
		}
	]]
		):gsub("@B", block)
	)
end

return froxel_media_light
