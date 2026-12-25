local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local ground = import("goluwa/audio/ground.lua")
local audio = {}
audio.SLOT_COUNT = 32
audio.MAX_TAPS = 8
audio.BAND_COUNT = 3
audio.BUS_COUNT = 2
audio.CUE_GROUPS = 6
audio.CUE_GROUP_HEIGHT = 0.7
audio.distance_model = "inverse"
audio.listener_position = Vec3(0, 0, 0)
audio.listener_forward = Vec3(0, 0, -1)
audio.listener_up = Vec3(0, 1, 0)
audio.doppler_factor = 1
audio.speed_of_sound = 343.3
audio.ear_distance = 0.18
audio.reference_loudness = -18
audio.reference_spl = 85
audio.rain_up = Vec3(0, 1, 0)
audio.upwind = nil
audio.trace_ambience = false
audio.snow_depth = 0
audio.turbulence = 1e-6
audio.temperature_gradient = -0.0065
audio.wind = Vec3(0, 0, 0)
audio.medium_velocity = Vec3(0, 0, 0)
audio.backend_mode = "none"
audio.initialized = false
audio.DISTANCE_MODE_IDS = {
	none = 0,
	inverse = 1,
	inverse_clamped = 2,
	linear = 3,
	linear_clamped = 4,
	exponent = 5,
	exponent_clamped = 6,
}
local slot_t = ffi.typeof(
	[[
	struct {
		void* buffer;
		uint32_t buffer_len;
		double playback_pos;
		double played;
		float fade_in;
		float fade_out;
		float volume;
		float pitch;
		float sample_rate;
		uint8_t channels;
		bool looping;
		bool active;
		bool paused;
		bool spatial;
		bool draining;
		bool underwater_filter;
		bool failed;
		uint32_t loop_start;
		uint32_t start_serial;
		uint32_t param_serial;
		double param_time;
		float ear_delay[2];
		float ear_rate[2];
		float ear_rate_change[2];
		float ear_air[12];
		float send_air[6];
		float ear_gain[6];
		float ear_filter_frequency[6];
		float ear_filter_gain[6];
		float ear_filter_q[3];
		float tap_delay[$];
		float tap_rate[$];
		float tap_gain[$];
		float tap_height[$];
		float tap_front[$];
		float tap_band[3];
		float send[$];
		float tap_air[$];
		float history_seconds;
		float scintillation_depth[2];
		float scintillation_rate;
		float ground_ir[$];
		float ground_ahead;
		int32_t ground_tap;
		uint32_t ground_serial;
	}
]],
	audio.MAX_TAPS * 2,
	audio.MAX_TAPS * 2,
	audio.MAX_TAPS * 2,
	audio.MAX_TAPS,
	audio.MAX_TAPS,
	audio.BUS_COUNT,
	audio.MAX_TAPS * 6,
	ground.IR_SIZE
)
local bus_t = ffi.typeof([[
	struct {
		float t60[3];
		float predelay;
		float scale;
		float diffusion;
		float concentration;
		float ear_gain[2];
		float ear_delay[2];
	}
]])
audio.mixer_state_t = ffi.typeof(
	[[
	struct {
		$ slots[$];
		$ buses[$];
		float cue_frequency[$];
		float cue_gain[$];
		float cue_q[3];
		float master_volume;
		float output_gain;
		uint8_t output_mode;
		float air_scale;
		float air_flat_high;
		uint32_t sample_rate;
		double clock_offset;
		uint64_t mixed_frames;
		uint32_t debug_worker_stage;
		uint64_t debug_mix_callbacks;
		uint32_t debug_mix_failures;
		uint32_t debug_mix_errors;
		char debug_mix_error[2048];
		float debug_output_peak_left;
		float debug_output_peak_right;
		float debug_limiter_gain;
		float debug_ear_reduction;
		float *capture_out;
		float *capture_dry;
		float *capture_rev;
		uint32_t capture_frames;
		uint32_t capture_capacity;
		float debug_dry_rms;
		float debug_bus_rms[2];
		float debug_raw_rms;
		float ear_threshold;
		float debug_mix_seconds;
		float underwater;
		float underwater_gain;
		float underwater_cutoff;
		float underwater_crossfeed;
		bool shutdown;
	}
]],
	slot_t,
	audio.SLOT_COUNT,
	bus_t,
	audio.BUS_COUNT,
	audio.CUE_GROUPS * 3,
	audio.CUE_GROUPS * 3
)
audio.mixer_state_ptr_t = ffi.typeof("$*", audio.mixer_state_t)

function audio.CreateMixerState()
	local state = audio.mixer_state_t()
	state.master_volume = 1
	state.output_gain = 1
	state.air_scale = 1
	state.air_flat_high = audio.default_air_flat_high or 0
	state.debug_limiter_gain = 1
	state.ear_threshold = audio.reference_loudness - 4
	state.sample_rate = 44100
	state.underwater = 0
	state.underwater_gain = 1
	state.underwater_cutoff = 20000
	state.underwater_crossfeed = 1

	for i = 0, audio.CUE_GROUPS * 3 - 1 do
		state.cue_frequency[i] = 1000
	end

	for i = 0, 2 do
		state.cue_q[i] = 1
	end

	for i = 0, audio.BUS_COUNT - 1 do
		state.buses[i].t60[0] = 0.5
		state.buses[i].t60[1] = 0.5
		state.buses[i].t60[2] = 0.5
		state.buses[i].predelay = 0.01
		state.buses[i].scale = 1
		state.buses[i].diffusion = 1
		state.buses[i].concentration = 0
		state.buses[i].ear_gain[0] = 1
		state.buses[i].ear_gain[1] = 1
	end

	return state
end

-- louder than this is a mistake and not a sound: 160 dB over full scale
audio.MAX_AMPLITUDE = 1e8

function audio.IsFinite(x)
	return x - x == 0
end

function audio.IsFiniteVector(v)
	return audio.IsFinite(v.x + v.y + v.z)
end

audio.state = audio.CreateMixerState()
audio.active_sounds = {}
return audio
