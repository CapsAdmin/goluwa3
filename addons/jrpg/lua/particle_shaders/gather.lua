return {
	Params = {
		{
			Name = "Pull",
			Type = "float",
			Default = 7,
			Min = 0,
			Max = 40,
			Group = "Motion",
			Description = "how hard the particles are drawn to where the emitter is",
		},
		{
			Name = "Orbit",
			Type = "float",
			Default = 5,
			Min = -40,
			Max = 40,
			Group = "Motion",
			Description = "how fast they go around it on the way in",
		},
	},
	Source = [[
void update(emitters_t e, uint index, float dt, float t, inout Particle p) {
	float3 to = e.position - p.position;
	float reach = max(length(to), 1e-3);
	float3 inward = to / reach;
	float3 around = normalize(cross(inward, float3(0.0, 1.0, 0.0)) + 1e-4);
	p.velocity = lerp(p.velocity, inward * Pull * (0.3 + t * 1.4) * min(reach * 2.0, 1.0) + around * Orbit * reach, saturate(dt * 12.0));
}

float visibility(emitters_t e, uint index, float t, Particle p) {
	return smoothstep(0.0, 0.2, t) * smoothstep(0.02, 0.12, length(e.position - p.position));
}
]],
	Preview = {Emitter = "blade_gather", Offset = {0, 0, 0}},
}
