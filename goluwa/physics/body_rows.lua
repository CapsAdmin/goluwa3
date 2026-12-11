local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix33 = import("goluwa/structs/matrix33.lua")
local body_rows = {}
-- what the main state reads of a body, in the order of the struct
body_rows.SHARED_FIELDS = {
	{"Position", "position", Vec3},
	{"Rotation", "rotation", Quat},
	{"Velocity", "velocity", Vec3},
	{"AngularVelocity", "angular_velocity", Vec3},
	{"PreviousPosition", "previous_position", Vec3},
	{"PreviousRotation", "previous_rotation", Quat},
	{"StepStartPosition", "step_start_position", Vec3},
	{"StepStartRotation", "step_start_rotation", Quat},
	{"GroundNormal", "ground_normal", Vec3},
}
body_rows.SOLVER_FIELDS = {
	{"SolverVelocity0", "solver_velocity0", Vec3},
	{"SolverAngularVelocity0", "solver_angular_velocity0", Vec3},
	{"AccumulatedForce", "accumulated_force", Vec3},
	{"AccumulatedTorque", "accumulated_torque", Vec3},
	{"PendingPosition", "pending_position", Vec3},
	{"PendingRotation", "pending_rotation", Quat},
	{"KinematicStartPosition", "kinematic_start_position", Vec3},
	{"KinematicStartRotation", "kinematic_start_rotation", Quat},
	{"KinematicTargetPosition", "kinematic_target_position", Vec3},
	{"KinematicTargetRotation", "kinematic_target_rotation", Quat},
	{"GroundSupportNormal", "ground_support_normal", Vec3},
	{"GroundSupportPoint", "ground_support_point", Vec3},
	{"GroundSupportTangent", "ground_support_tangent", Vec3},
	{"GroundSupportBitangent", "ground_support_bitangent", Vec3},
	{"InertiaTensor", "inertia_tensor", Matrix33},
	{"InverseInertiaTensor", "inverse_inertia_tensor", Matrix33},
}

do
	local members = {}
	local types = {}

	for _, list in ipairs{body_rows.SHARED_FIELDS, body_rows.SOLVER_FIELDS} do
		for _, field in ipairs(list) do
			members[#members + 1] = "$ " .. field[2] .. ";"
			types[#types + 1] = field[3]
		end
	end

	-- the scalars the main state reads are written by the physics state when it publishes a body
	body_rows.Row = ffi.typeof(
		"struct { " .. table.concat(members, " ") .. [[
			int32_t ground_handle;
			int32_t ground_owner;
			float submerged_fraction;
			float sleep_timer;
			uint8_t awake;
			uint8_t grounded;
		}]],
		unpack(types)
	)
end

body_rows.SHARED_SIZE = ffi.offsetof(body_rows.Row, body_rows.SOLVER_FIELDS[1][2])
body_rows.RowPointer = ffi.typeof("$ *", body_rows.Row)
body_rows.RowArray = ffi.typeof("$[?]", body_rows.Row)
body_rows.CHUNK_SIZE = 256

function body_rows.Reset(row)
	ffi.fill(row, ffi.sizeof(body_rows.Row))

	for _, list in ipairs{body_rows.SHARED_FIELDS, body_rows.SOLVER_FIELDS} do
		for _, field in ipairs(list) do
			if field[3] == Quat then row[field[2]].w = 1 end
		end
	end

	row.ground_normal.y = 1
	return row
end

function body_rows.New()
	return body_rows.Reset(body_rows.Row())
end

function body_rows.Bind(body, row, fields)
	for _, field in ipairs(fields) do
		body[field[1]] = row[field[2]]
	end
end

-- binds every field a body has not been given to a row of its own, which also keeps that row alive
function body_rows.BindMissing(body)
	local row

	for _, list in ipairs{body_rows.SHARED_FIELDS, body_rows.SOLVER_FIELDS} do
		for _, field in ipairs(list) do
			if not body[field[1]] then
				row = row or body_rows.New()
				body[field[1]] = row[field[2]]
			end
		end
	end

	if row then body.PrivateRow = row end
end

return body_rows
