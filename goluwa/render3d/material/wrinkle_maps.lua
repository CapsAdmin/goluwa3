-- skin with textures of its own for where the flexes of a face press it together and where they stretch it. How much they do is in
-- their Wrinkles (Polygon3D.Skin.Flexes), and comes here in the vertex color, see skinning.lua
local surface_programs = import("goluwa/render3d/material/surface_programs.lua")
local wrinkle_maps = {}
local SOURCE = [[
void SP_MAIN(float2 uv, inout SurfaceProgramResult r) {
	float amount = clamp(in_vertex_color.x - in_vertex_color.y, -1.0, 1.0);
	float3 albedo = sample_texture(TEXTURE(model.AlbedoTexture), uv).rgb;
	float4 bump = sample_texture(TEXTURE(model.NormalTexture), uv);
	int side = amount < 0.0 ? 0 : 2;
	// both are sampled everywhere, so that the derivatives are there
	float3 other_albedo = sample_texture(TEXTURE(sp_texture(side)), uv).rgb;
	float4 other_bump = sample_texture(TEXTURE(sp_texture(side + 1)), uv);
	r.albedo = lerp(albedo, other_albedo, abs(amount));
	r.normal = normalize(lerp(decode_normal_map(bump.xy), decode_normal_map(other_bump.xy), abs(amount)));
	r.roughness = lerp(bump.a, other_bump.a, abs(amount));
}
]]
local PROGRAM

-- squeezed and stretched are {albedo =, normal =}, textures of the same kind as those the material has: the roughness is in the alpha of
-- the normals
function wrinkle_maps.Apply(material, squeezed, stretched)
	PROGRAM = PROGRAM or
		surface_programs.Register("wrinkle maps", SOURCE, "wrinkle_maps", true)
	material:SetSurfaceProgramTexture0(squeezed.albedo)
	material:SetSurfaceProgramTexture1(squeezed.normal)
	material:SetSurfaceProgramTexture2(stretched.albedo)
	material:SetSurfaceProgramTexture3(stretched.normal)
	material:SetSurfaceProgram(PROGRAM)
end

return wrinkle_maps
