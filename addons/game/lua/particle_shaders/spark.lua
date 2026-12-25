-- sparks as tiny flakes: a burst throws them out in a few jets, they tumble and glint, and once they are slow a flow
-- field gathers them into threads and carries them along
return {
	AfterAA = true,
	Params = {
		{
			Name = "Jets",
			Type = "float",
			Default = 5,
			Min = 1,
			Max = 32,
			Group = "Shape",
			Description = "how many ways a burst goes, each somewhere within Spread. The first ones get the most sparks",
		},
		{
			Name = "JetSpread",
			Type = "float",
			Default = 2.5,
			Min = 0,
			Max = 90,
			Group = "Shape",
			Description = "how far the sparks of a jet stray from its way, in degrees",
		},
		{
			Name = "Uneven",
			Type = "float",
			Default = 0,
			Min = 0,
			Max = 1,
			Group = "Shape",
			Description = "how much bursts differ: at 0 the jets fill the cone evenly every time, at 1 it is up to chance how many there are, where they go, how fast and wide each is, and the whole burst leans to a side",
		},
		{
			Name = "Limit",
			Type = "float",
			Default = 180,
			Min = 1,
			Max = 180,
			Group = "Shape",
			Description = "no spark leaves further than this from the way of the burst, in degrees, however wide the jets are and wherever the burst leans. What would is bent back in, 180 lets all of it go",
		},
		{
			Name = "Bend",
			Type = "float",
			Default = 0,
			Min = 0,
			Max = 90,
			Group = "Motion",
			Description = "sparks leave this many degrees wider than the way they end up going and curve round to it, toward the way of the burst. None leaves further than 85 from it because of this. Not with a Ring",
		},
		{
			Name = "BendTime",
			Type = "float",
			Default = 0.12,
			Min = 0.01,
			Max = 5,
			Group = "Motion",
			Description = "seconds until about two thirds of the Bend is behind them. Most of the way is made before Drag has slowed them, 1 / Drag seconds: longer than that and they look like they turn late",
		},
		{
			Name = "BendSide",
			Type = "float",
			Default = 0,
			Min = 0,
			Max = 1,
			Group = "Motion",
			Description = "how much the jets Bend out to the Side the burst was given, the way of a cut, rather than each to a side of its own. Does nothing for a burst without one",
		},
		{
			Name = "Clump",
			Type = "float",
			Default = 0.6,
			Min = 0,
			Max = 1,
			Group = "Shape",
			Description = "how much the sparks of a jet fly in packs of the same speed",
		},
		{
			Name = "Ring",
			Type = "float",
			Default = 0,
			Min = 0,
			Max = 50,
			Group = "Shape",
			Description = "radius in meters of a ring around the way of the burst: every jet leaves from a place of its own on it and goes outward instead",
		},
		{
			Name = "RingTwist",
			Type = "float",
			Default = 0,
			Min = -1,
			Max = 1,
			Group = "Shape",
			Description = "turns the jets of a ring from straight outward to along it, one way or the other",
		},
		{
			Name = "Hold",
			Type = "float",
			Default = 0,
			Min = 0,
			Max = 10,
			Group = "Motion",
			Description = "seconds until the flow has about half its hold on sparks, it comes in gradually. With a Ring they all leave from one place and ride around it for that long",
		},
		{
			Name = "Tumble",
			Type = "float",
			Default = 5,
			Min = 0,
			Max = 30,
			Group = "Look",
			Description = "turns per second of the fastest flakes",
		},
		{
			Name = "Glint",
			Type = "float",
			Default = 0.85,
			Min = 0,
			Max = 1,
			Group = "Look",
			Description = "how much of the light comes in flashes, as a flake turns its flat side to the camera. The light over time stays the same",
		},
		{
			Name = "GlintSharpness",
			Type = "float",
			Default = 20,
			Min = 1,
			Max = 200,
			Group = "Look",
			Description = "higher is shorter and brighter flashes",
		},
		{
			Name = "FlowSpeed",
			Type = "float",
			Default = 3,
			Min = 0.01,
			Max = 50,
			Group = "Motion",
			Description = "the flow has no hold on sparks faster than this, in m/s, and all of it on those that stand still",
		},
		{
			Name = "FlowForce",
			Type = "float",
			Default = 6,
			Min = 0,
			Max = 100,
			Group = "Motion",
			Description = "how hard slow sparks are carried along, in m/s2",
		},
		{
			Name = "Gather",
			Type = "float",
			Default = 10,
			Min = 0,
			Max = 200,
			Group = "Motion",
			Description = "how hard slow sparks are pulled together into threads, in m/s2",
		},
		{
			Name = "FlowSize",
			Type = "float",
			Default = 0.8,
			Min = 0.05,
			Max = 20,
			Group = "Motion",
			Description = "how wide the bends of the flow are, in meters",
		},
		{
			Name = "Cool",
			Type = "float",
			Default = 0.35,
			Min = 0,
			Max = 10,
			Group = "Look",
			Description = "seconds until sparks of a burst with a Tint have gone from that color to the Color of the emitter, some sooner and some later. Does nothing for a burst without one",
		},
	},
	Source = [[
// 0 is none
uint pack_tint(float3 color) {
	float3 c = saturate(color / max(max(color.r, max(color.g, color.b)), 1e-4));
	uint3 v = uint3(c * float3(31.0, 63.0, 31.0) + 0.5);
	return (v.r << 11u) | (v.g << 5u) | v.b;
}

float3 unpack_tint(uint packed) {
	return float3(float((packed >> 11u) & 31u) / 31.0, float((packed >> 5u) & 63u) / 63.0, float(packed & 31u) / 31.0);
}

// a direction in the 24 bits a float holds exactly
float pack_way(float3 v) {
	float2 o = v.xz / (abs(v.x) + abs(v.y) + abs(v.z));

	if (v.y < 0.0) o = (1.0 - abs(o.yx)) * float2(o.x < 0.0 ? -1.0 : 1.0, o.y < 0.0 ? -1.0 : 1.0);

	float2 cell = floor((o * 0.5 + 0.5) * 4095.0 + 0.5);
	return cell.x * 4096.0 + cell.y;
}

float3 unpack_way(float packed) {
	float2 o = float2(floor(packed / 4096.0), floored_mod(packed, 4096.0)) / 4095.0 * 2.0 - 1.0;
	float3 v = float3(o.x, 1.0 - abs(o.x) - abs(o.y), o.y);

	if (v.y < 0.0) v.xz = (1.0 - abs(v.zx)) * float2(v.x < 0.0 ? -1.0 : 1.0, v.z < 0.0 ? -1.0 : 1.0);

	return normalize(v);
}

void spawn(emitters_t e, uint index, uint generation, inout Particle p) {
	float3 r = pcg3d_unorm(uint3(index, generation, uint(e.seed) + 611953u));
	float3 r2 = pcg3d_unorm(uint3(index, generation, uint(e.seed) + 746773u));
	// everything that leaves in one frame shares its jets
	uint burst = uint(particle_data.frame) * 31u + uint(e.slot);
	float3 chance = pcg3d_unorm(uint3(burst, 0u, 433494437u));
	float jets = max(floor(Jets * lerp(1.0, lerp(0.5, 1.4, chance.z), Uneven) + 0.5), 1.0);
	uint jet = uint(floor(jets * pow(r.x, 1.5)));
	float3 way = pcg3d_unorm(uint3(burst, jet, 15731u));
	float3 pace = pcg3d_unorm(uint3(burst, jet, 789221u));
	float3 axis = emitter_axis;
	float3 across = emitter_across;
	float3 along = cross(axis, across);

	if (Ring > 0.0) {
		// evenly around it, but not in step
		float place = 6.2831853 * ((Hold > 0.0 ? 0.0 : float(jet) * 0.6180339) + pcg3d_unorm(uint3(burst, 0u, 433494437u)).x);
		float3 outward = across * cos(place) + along * sin(place);
		float3 around = along * cos(place) - across * sin(place);
		p.position += outward * Ring;
		axis = outward * cos(1.5707963 * RingTwist) + around * sin(1.5707963 * RingTwist);
		across = e.axis;
		along = cross(axis, across);
	}

	if (Uneven > 0.0) {
		float3 side = pcg3d_unorm(uint3(burst, 1u, 433494437u));
		float lean = e.spread * 0.7 * Uneven * sqrt(side.x);
		axis = axis * cos(lean) + (across * cos(6.2831853 * side.y) + along * sin(6.2831853 * side.y)) * sin(lean);
		across = normalize(cross(axis, abs(axis.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0)));
		along = cross(axis, across);
	}

	float tilt = e.spread * sqrt(way.x);
	float turn = 6.2831853 * way.y;

	// evenly over the cone, by chance alone some would lie on top of each other
	if (Ring <= 0.0) {
		tilt = e.spread * sqrt(lerp((float(jet) + way.x) / ceil(jets), way.x, Uneven));
		turn = 2.3999632 * float(jet) + 6.2831853 * chance.y + (way.y - 0.5) * lerp(0.8, 6.2831853, Uneven);
	}

	float3 jet_way = axis * cos(tilt) + (across * cos(turn) + along * sin(turn)) * sin(tilt);
	// most of a jet flies close to its middle
	float stray = radians(JetSpread) * lerp(1.0, lerp(0.3, 1.7, way.z), Uneven) * r2.x * r2.x * 2.0;
	float3 jet_across = normalize(cross(jet_way, abs(jet_way.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0)));
	float3 jet_along = cross(jet_way, jet_across);
	float3 direction = jet_way * cos(stray) + (jet_across * cos(6.2831853 * r2.y) + jet_along * sin(6.2831853 * r2.y)) * sin(stray);

	// eased toward the limit, cut off there they would pile up on its edge
	if (Limit < 180.0 && Ring <= 0.0) {
		float ahead = clamp(dot(direction, emitter_axis), -1.0, 1.0);
		float3 aside = direction - emitter_axis * ahead;
		float widest = radians(Limit);
		float angle = widest * (1.0 - exp(-acos(ahead) / widest));
		direction = emitter_axis * cos(angle) + aside / max(length(aside), 1e-4) * sin(angle);
	}

	// a whole jet to the same side, each spark to its own would open it like a flower
	if (Bend > 0.0 && Ring <= 0.0) {
		float3 aside = jet_way - emitter_axis * dot(jet_way, emitter_axis);
		aside = length(aside) > 1e-3 ? normalize(aside) : emitter_across;

		if (emitter_has_side) {
			aside = lerp(aside, emitter_across, BendSide);
			aside = length(aside) > 1e-3 ? normalize(aside) : emitter_across;
		}

		float from_way = acos(clamp(dot(direction, emitter_axis), -1.0, 1.0));
		float wider = min(radians(Bend), max(radians(85.0) - from_way, 0.0));
		direction = particle_flake_turn(direction, cross(emitter_axis, aside), wider);
	}

	float pack = floor(r.y * 5.0);
	float pack_speed = pcg3d_unorm(uint3(burst, jet * 8u + uint(pack), 1376312u)).x;
	float speed = lerp(r.z, saturate(pack_speed + (r.z - 0.5) * 0.12), Clump) * lerp(lerp(0.45, 0.2, Uneven), 1.0, pace.x);
	p.velocity = direction * lerp(e.speed_min, e.speed_max, speed) + emitter_carry;
	particle_make_flake(p, r2.z, 6.2831853 * r.z);

	// the upper half is for places on a path, which a burst has none of
	if (max(e.tint.r, max(e.tint.g, e.tint.b)) > 0.0) p.spare |= pack_tint(e.tint) << 16u;

	// the emitter may be at the next burst before this one has turned. A flake has no use for sprite.y, below zero it is not spun
	if (Bend > 0.0 && Ring <= 0.0) p.sprite.y = -1.0 - pack_way(emitter_axis);
}

void update(emitters_t e, uint index, float dt, float t, inout Particle p) {
	float turning = frac(p.sprite.z * 211.7);
	p.sprite.x += 6.2831853 * Tumble * lerp(0.25, 1.0, turning) * (turning * 64.0 % 1.0 < 0.5 ? -1.0 : 1.0) * dt;

	// it keeps its speed and a lane of its own on the ring, and flies on from wherever it is let go
	if (Ring > 0.0 && p.age < Hold * lerp(0.5, 1.2, frac(p.sprite.z * 331.3))) {
		float3 from_middle = p.position - e.position;
		float height = dot(from_middle, e.axis);
		float3 outward = from_middle - e.axis * height;
		float away = max(length(outward), 1e-3);
		outward /= away;
		float2 lane = (frac(p.sprite.z * float2(71.3, 743.1)) - 0.5) * 0.12;
		lane.y += sin(atan2(outward.z, outward.x) * 3.0) * Ring * 0.08;
		float3 back = outward * (Ring + lane.x - away) + e.axis * (lane.y - height);
		// a flake has no use for sprite.y, it is how fast it goes along the ring: the velocity has the way back in it too
		p.sprite.y = p.sprite.y == 0.0 ? -length(p.velocity) : p.sprite.y * exp(-e.drag_min * dt);
		p.velocity = cross(e.axis, outward) * -p.sprite.y + back * 10.0;
		return;
	}

	if (Bend > 0.0 && Ring <= 0.0 && p.sprite.y < 0.0) {
		float3 way = unpack_way(-1.0 - p.sprite.y);
		float3 own = p.velocity - e.attached;
		float3 around = cross(own, way);
		float turn = radians(Bend) * (exp(-max(p.age - dt, 0.0) / BendTime) - exp(-p.age / BendTime));

		if (length(around) > 1e-4) {
			turn = min(turn, atan2(length(around), dot(own, way)));
			p.velocity = e.attached + particle_flake_turn(own, normalize(around), turn);
		}
	}

	float hold = 1.0 - smoothstep(0.0, FlowSpeed, length(p.velocity - e.attached));

	// faintly from the start and sooner in some places than in others: all at once it looks like a switch, and by place
	// what is close together stays together
	if (Hold > 0.0 && Ring <= 0.0) {
		float wait = Hold * lerp(0.5, 1.5, value_noise3(p.position * 1.1 + 11.3));
		hold *= smoothstep(0.0, wait * 2.2, p.age);
	}

	if (hold <= 0.0) return;

	// two noises are both zero along threads: down their slopes lies the nearest one, and across both slopes its way
	float3 q = p.position / FlowSize;
	float s = 0.15;
	float3 slope_a = float3(value_noise3(q + float3(s, 0.0, 0.0)) - value_noise3(q - float3(s, 0.0, 0.0)), value_noise3(q + float3(0.0, s, 0.0)) - value_noise3(q - float3(0.0, s, 0.0)), value_noise3(q + float3(0.0, 0.0, s)) - value_noise3(q - float3(0.0, 0.0, s))) / (2.0 * s);
	float3 o = q + 37.7;
	float3 slope_b = float3(value_noise3(o + float3(s, 0.0, 0.0)) - value_noise3(o - float3(s, 0.0, 0.0)), value_noise3(o + float3(0.0, s, 0.0)) - value_noise3(o - float3(0.0, s, 0.0)), value_noise3(o + float3(0.0, 0.0, s)) - value_noise3(o - float3(0.0, 0.0, s))) / (2.0 * s);
	float a = value_noise3(q) - 0.5;
	float b = value_noise3(o) - 0.5;
	p.velocity += (cross(slope_a, slope_b) * FlowForce - (slope_a * a + slope_b * b) * Gather) * hold * dt;
}

void shade(emitters_t e, uint index, float t, inout Particle p) {
	uint packed = p.spare >> 16u;

	if (packed != 0u && e.path_taper <= 0.0) {
		// as saturated as embers are and as bright, or pale elements look white and deep ones go out
		float3 tint = pow(unpack_tint(packed), float3(1.8));
		float3 luma = float3(0.2126, 0.7152, 0.0722);
		float bright = dot(p.radiance, luma);
		tint *= bright / max(dot(tint, luma), 0.12);
		// each at a time of its own and fast, halfway between blue and orange is grey
		float turns = Cool * lerp(0.5, 1.6, frac(p.sprite.z * 173.3));
		p.radiance = lerp(tint, p.radiance, smoothstep(turns * 0.75, turns * 1.15 + 1e-3, p.age));
	}

	float facing = particle_flake_facing(p, particle_data.camera_position);
	p.radiance *= lerp(1.0, (GlintSharpness + 1.0) * pow(max(facing, 1e-3), GlintSharpness), Glint);
}
]],
	Preview = {Emitter = "glow_preview", Offset = {0, 1, 0}},
}
