local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local froxel_fog = import("goluwa/render3d/media/froxel_fog.lua")
-- the visibility of the local lights in the froxel grid, for any medium: shadowed over unshadowed local light, filtered along the brightest light's line. froxel_lights publishes it; it is read at a world point with the camera it was made with, so a pass that runs before the fog reads last frame's
local froxel_visibility = {}
-- a 2D atlas of the slices, so any pass reads it through the bindless 2D textures
froxel_visibility.COLUMNS = 8
local published = {}

function froxel_visibility.Publish(texture, cell_width, cell_height)
	published.texture = texture
	published.cell_width = cell_width
	published.cell_height = cell_height
	published.view = render3d.GetCamera():BuildViewMatrix():Copy()
	published.projection = render3d.GetCamera():BuildUnjitteredProjectionMatrix():Copy()
	published.frame = system.GetFrameNumber()
end

function froxel_visibility.GetBlockLayout()
	return {
		{"tex", "int"},
		{"view", "mat4"},
		{"projection", "mat4"},
		{"params", "vec4"},
		{"grid", "vec4"},
	}
end

function froxel_visibility.WriteBlock(self, block)
	if not published.frame or system.GetFrameNumber() - published.frame > 1 then
		block.tex = -1
		return
	end

	block.tex = self:GetTextureIndex(published.texture)
	published.view:CopyToFloatPointer(block.view)
	published.projection:CopyToFloatPointer(block.projection)
	block.params[0] = froxel_fog.DEPTH_KNEE * render3d.GetCamera():GetScale()
	block.params[1] = froxel_fog.FAR
	block.params[2] = froxel_fog.SLICES
	block.params[3] = froxel_visibility.COLUMNS
	block.grid[0] = published.cell_width
	block.grid[1] = published.cell_height
	block.grid[2] = published.texture:GetWidth()
	block.grid[3] = published.texture:GetHeight()
end

-- -1 outside the grid or behind a surface, where the caller falls back to its own visibility
function froxel_visibility.GetGLSL(block)
	return (([[
		float froxel_light_visibility(vec3 world_pos) {
			if (@B.tex < 0) return -1.0;

			vec4 clip = @B.projection * @B.view * vec4(world_pos, 1.0);

			if (!(clip.w > 0.0)) return -1.0;

			vec2 uv = clip.xy / clip.w * 0.5 + 0.5;

			if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) return -1.0;

			float slices = @B.params.z;
			float s = slices * log(1.0 + clip.w / @B.params.x) / log(1.0 + @B.params.y / @B.params.x) - 0.5;

			if (s < -0.5 || s > slices - 0.5) return -1.0;

			vec2 cell_size = @B.grid.xy;
			vec2 cell = clamp(uv * cell_size, vec2(0.5), cell_size - 0.5);
			float z0 = clamp(floor(s), 0.0, slices - 1.0);
			float z1 = min(z0 + 1.0, slices - 1.0);
			vec2 tile0 = vec2(mod(z0, @B.params.w), floor(z0 / @B.params.w)) * cell_size;
			vec2 tile1 = vec2(mod(z1, @B.params.w), floor(z1 / @B.params.w)) * cell_size;
			vec2 v = mix(textureLod(TEXTURE(@B.tex), (tile0 + cell) / @B.grid.zw, 0.0).rg, textureLod(TEXTURE(@B.tex), (tile1 + cell) / @B.grid.zw, 0.0).rg, clamp(s - z0, 0.0, 1.0));
			return v.y > 0.5 ? v.x / v.y : -1.0;
		}
	]]):gsub("@B", block))
end

return froxel_visibility
