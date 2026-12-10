local render3d = import("goluwa/render3d/render3d.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local air_grid = import("goluwa/render3d/media/air_grid.lua")
local debug_block = {render3d.camera_block, air_grid.GetBlockLayout(), {"debug_view", "int"}}
return RenderPass.RegisterPass{
	Name = "air_grid",
	Group = "global illumination",
	Pipelines = {
		{
			Name = "air_grid",
			ComputePass = true,
			ComputeInput = true,
			OnDraw = function(self, cmd)
				air_grid.Update(cmd)
			end,
		},
		{
			Name = "air_grid_debug",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			Resolution = "internal",
			IsEnabled = function()
				return air_grid.GetDebugView() ~= 0
			end,
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			UniformBuffers = {
				{
					Name = "debug_data",
					Block = debug_block,
					Write = function(self, block)
						air_grid.WriteBlock(block)
						block.debug_view = air_grid.GetDebugView()
						return block
					end,
				},
			},
			Shader = air_grid.GetGLSL("debug_data") .. [[
			static const float3 LEVEL_TINT[5] = float3[](float3(0.95, 0.92, 0.85), float3(0.55, 0.8, 1.0), float3(0.6, 1.0, 0.6), float3(1.0, 0.85, 0.45), float3(0.9, 0.6, 1.0));

			void main() {
				if (!pass_init()) return;
				float2 uv = pass_coord / debug_data.render_size;
				float4 clip_pos = float4(uv * 2.0 - 1.0, 0.0, 1.0);
				float4 view_pos = mul(clip_pos, debug_data.inv_projection);
				float3 dir = normalize(mul((view_pos.xyz / view_pos.w), float3x3(debug_data.inv_view)));
				float3 origin = debug_data.camera_position;
				float3 shown = float3(0.02, 0.02, 0.03) + max(dir.y, 0.0) * float3(0.05, 0.07, 0.1);
				float unknown = 0.0;
				int last_level = debug_data.debug_view == 2 ? 0 : AIR_GRID_LEVELS - 1;
				float t = 0.0;
				int steps = 0;

				if (air_grid_available()) {
					for (int level = 0; level <= last_level && steps < 1024; level++) {
						float cs = air_grid_cell_size(level);
						int4 origin_brick = int4(debug_data.air_grid_origin[level]);

						if (origin_brick.w == 0) continue;

						float3 region_min = float3(origin_brick.xyz * 32) * cs;
						float3 region_max = region_min + 256.0 * cs;
						float3 p = origin + dir * t;

						if (any((p < region_min)) || any((p >= region_max))) continue;

						float3 inv = 1.0 / max(abs(dir), float3(1e-9));
						float3 pa = p / cs;
						int3 c = int3(floor(pa));
						int3 step_dir = int3(sign(dir));
						float3 t_max = t + (step(0.0, dir) * (float3(c) + 1.0 - pa) + step(dir, float3(0.0)) * (pa - float3(c))) * inv * cs;
						float3 t_delta = inv * cs;
						int3 brick = int3(-2147483647);
						int slot = -1;
						int axis = -1;
						bool hit = false;

						int3 region_cell_min = origin_brick.xyz * 32;

						while (steps < 1024 && all((c >= region_cell_min)) && all((c < region_cell_min + 256))) {
							steps++;
							int3 cell_brick = c >> 5;

							if (any(cell_brick != brick)) {
								brick = cell_brick;
								slot = air_grid_slot(level, brick);

								// consumers fall back to the next coarser level at a hole, so the ray does too
								if (slot < 0) {
									if (level == last_level) unknown = 1.0;

									break;
								}
							}

							int3 local_cell = c & 31;
							uint word = AirGridBits(debug_data.air_grid_bits).w[uint(slot) * 1024u + uint(local_cell.z * 32 + local_cell.y)];

							if ((word & (1u << uint(local_cell.x))) != 0u) {
								hit = true;
								break;
							}

							if (t_max.x < t_max.y && t_max.x < t_max.z) {
								t = t_max.x; t_max.x += t_delta.x; c.x += step_dir.x; axis = 0;
							} else if (t_max.y < t_max.z) {
								t = t_max.y; t_max.y += t_delta.y; c.y += step_dir.y; axis = 1;
							} else {
								t = t_max.z; t_max.z += t_delta.z; c.z += step_dir.z; axis = 2;
							}
						}

						if (hit) {
							float3 n = axis < 0 ? -dir : -float3(equal(int3(axis), int3(0, 1, 2))) * float3(step_dir);
							float3 hit_pos = origin + dir * t;
							float3 f = frac(hit_pos / cs);
							float3 edge = min(f, 1.0 - f);
							edge = lerp(edge, float3(1.0), abs(n));
							float cell_pixels = cs * abs(debug_data.projection[1][1]) * debug_data.render_size.y / (2.0 * max(t, 1e-3));
							float line = (1.0 - smoothstep(0.03, 0.08, min(edge.x, min(edge.y, edge.z)))) * smoothstep(4.0, 10.0, cell_pixels);
							float light = 0.45 + 0.35 * max(dot(n, normalize(float3(0.4, 0.8, 0.3))), 0.0) + 0.2 * abs(n.y);
							float3 tint = LEVEL_TINT[level];

							if (debug_data.debug_view == 3) {
								tint = float3(0.35);

								for (int field_level = 0; field_level < AIR_GRID_LEVELS; field_level++) {
									int d = air_grid_sky_distance(field_level, hit_pos + n * (0.75 * air_grid_field_cell(field_level)));

									if (d < 0 || d == AIR_GRID_SOLID) continue;

									float meters = float(d) * air_grid_field_cell(field_level);
									float x = clamp(meters / 12.0, 0.0, 1.0);
									tint = d == AIR_GRID_FAR ? float3(0.3, 0.03, 0.03) : x < 0.4 ? lerp(float3(0.2, 0.9, 1.0), float3(1.0, 0.9, 0.2), x / 0.4) : lerp(float3(1.0, 0.9, 0.2), float3(1.0, 0.15, 0.08), (x - 0.4) / 0.6);
									break;
								}
							}

							shown = tint * light * (1.0 - 0.6 * line);
							shown *= lerp(1.0, 0.35, clamp(t / 200.0, 0.0, 1.0));
							break;
						}

						// a surface on the border of this level can be voxelized into the cell just past it, the coarser
						// level marches the last cell again
						t = max(t - 2.0 * cs, 0.0);
					}
				}

				shown = lerp(shown, float3(1.0, 0.1, 0.05), 0.35 * unknown);
				set_color(float4(shown, 1.0));
			}
		]],
		},
	},
}
