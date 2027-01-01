local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local mod = {}
local lib
local global_session
local spirv_profile
local blob_box
local SLANG_SOURCE_LANGUAGE_SLANG = 1
local SLANG_SPIRV = 6
local SLANG_TARGET_FLAG_GENERATE_SPIRV_DIRECTLY = bit.lshift(1, 10)
local SLANG_MATRIX_LAYOUT_ROW_MAJOR = 1
local SLANG_DEBUG_INFO_LEVEL_NONE = 0
local SLANG_DEBUG_INFO_LEVEL_STANDARD = 2
local stages = {
	vertex = 1,
	tessellation_control = 2,
	tessellation_evaluation = 3,
	geometry = 4,
	fragment = 5,
	compute = 6,
	raygeneration = 7,
	intersection = 8,
	anyhit = 9,
	closesthit = 10,
	miss = 11,
	callable = 12,
	mesh_ext = 13,
	task_ext = 14,
}
mod.identity = ""
mod.debug_info = os.getenv("GOLUWA_SHADER_DEBUG") == "1"
mod.optimization_level = tonumber(os.getenv("GOLUWA_SLANG_OPTIMIZE") or 3)

function mod.Initialize(slang_lib)
	if not blob_box then
		ffi.cdef[[
			typedef struct SlangGlobalSession SlangGlobalSession;
			typedef struct SlangCompileRequest SlangCompileRequest;
			typedef struct SlangBlob SlangBlob;
			typedef struct {
				void *query_interface;
				uint32_t (*add_ref)(SlangBlob *self);
				uint32_t (*release)(SlangBlob *self);
				const void *(*get_buffer_pointer)(SlangBlob *self);
				size_t (*get_buffer_size)(SlangBlob *self);
			} SlangBlobVtable;
			struct SlangBlob { SlangBlobVtable *vtable; };
			int32_t slang_createGlobalSession2(const void *desc, SlangGlobalSession **out);
			const char *spGetBuildTagString(void);
			int spFindProfile(SlangGlobalSession *session, const char *name);
			int spFindCapability(SlangGlobalSession *session, const char *name);
			void spAddTargetCapability(SlangCompileRequest *request, int target, int capability);
			SlangCompileRequest *spCreateCompileRequest(SlangGlobalSession *session);
			void spDestroyCompileRequest(SlangCompileRequest *request);
			int spAddCodeGenTarget(SlangCompileRequest *request, int target);
			void spSetTargetProfile(SlangCompileRequest *request, int target, int profile);
			void spSetTargetFlags(SlangCompileRequest *request, int target, uint32_t flags);
			void spSetTargetForceGLSLScalarBufferLayout(SlangCompileRequest *request, int target, bool force);
			void spSetMatrixLayoutMode(SlangCompileRequest *request, int mode);
			void spSetOptimizationLevel(SlangCompileRequest *request, int level);
			void spSetDebugInfoLevel(SlangCompileRequest *request, int level);
			int spAddTranslationUnit(SlangCompileRequest *request, int language, const char *name);
			void spAddTranslationUnitSourceString(SlangCompileRequest *request, int index, const char *path, const char *source);
			int spAddEntryPoint(SlangCompileRequest *request, int index, const char *name, int stage);
			int32_t spCompile(SlangCompileRequest *request);
			const char *spGetDiagnosticOutput(SlangCompileRequest *request);
			int32_t spGetEntryPointCodeBlob(SlangCompileRequest *request, int entry_point, int target, SlangBlob **out);
		]]
		blob_box = ffi.new("SlangBlob *[1]")
	end

	lib = slang_lib
	global_session = nil
	mod.identity = "slang " .. ffi.string(lib.spGetBuildTagString())
	mod.initialized = true
end

-- takes a tenth of a second, and nothing is compiled when all shaders are cached
local function create_session()
	local desc = ffi.new([[struct {
		uint32_t structure_size;
		uint32_t api_version;
		uint32_t min_language_version;
		bool enable_glsl;
		uint32_t reserved[16];
	}]])
	desc.structure_size = ffi.sizeof(desc)
	desc.min_language_version = 2025
	local session_box = ffi.new("SlangGlobalSession *[1]")
	assert(
		lib.slang_createGlobalSession2(desc, session_box) >= 0,
		"slang_createGlobalSession2 failed"
	)
	global_session = session_box[0]
	spirv_profile = lib.spFindProfile(global_session, "spirv_1_6")
end

-- the first error of a compile error message: the file named by a `#line n file` directive (or the shader), its line and the message
function mod.ParseError(message)
	local summary, file, line = message:match("error%[%w+%]: ([^\n]*)\n%s*%-%->%s*([^\n]-):(%d+):%d+")

	if not summary then return nil end

	local detail = message:match("\n[%s|]*%^+ ([^\n]*)")
	return file, tonumber(line), detail or summary
end

local function fail(request, source)
	local text = ffi.string(lib.spGetDiagnosticOutput(request))
	lib.spDestroyCompileRequest(request)
	local path = "./storage/logs/last_shader_error.slang"
	fs.write_file(path, source)
	error("\n" .. text:gsub("shader%.slang", path), 3)
end

local capability_ids = {}

local function get_global_param_names(spirv, size)
	local words = ffi.cast("const uint32_t *", spirv)
	local type_names = {}
	local member_names = {}
	local i = 5

	while i < size / 4 do
		local word_count = bit.rshift(words[i], 16)
		local opcode = bit.band(words[i], 0xffff)

		if opcode == 5 then
			type_names[words[i + 1]] = ffi.string(ffi.cast("const char *", words + i + 2))
		elseif opcode == 6 then
			member_names[#member_names + 1] = {words[i + 1], ffi.string(ffi.cast("const char *", words + i + 3))}
		end

		i = i + word_count
	end

	local names = {}

	for _, member in ipairs(member_names) do
		if (type_names[member[1]] or ""):find("GlobalParams", 1, true) then
			names[#names + 1] = member[2]
		end
	end

	return names
end

function mod.compile(source, shader_type, capabilities)
	assert(mod.initialized, "slang is not initialized")
	local stage = assert(stages[shader_type], "unknown shader type " .. tostring(shader_type))

	if not global_session then create_session() end

	local request = lib.spCreateCompileRequest(global_session)
	local target = lib.spAddCodeGenTarget(request, SLANG_SPIRV)
	lib.spSetTargetProfile(request, target, spirv_profile)
	lib.spSetTargetFlags(request, target, SLANG_TARGET_FLAG_GENERATE_SPIRV_DIRECTLY)
	lib.spSetTargetForceGLSLScalarBufferLayout(request, target, true)

	for _, capability in ipairs(capabilities or {}) do
		capability_ids[capability] = capability_ids[capability] or lib.spFindCapability(global_session, capability)
		lib.spAddTargetCapability(request, target, capability_ids[capability])
	end

	-- slang names layouts by its own row/column convention, which is transposed relative to spir-v: this emits ColMajor like glsl
	lib.spSetMatrixLayoutMode(request, SLANG_MATRIX_LAYOUT_ROW_MAJOR)
	lib.spSetOptimizationLevel(request, mod.optimization_level)
	lib.spSetDebugInfoLevel(
		request,
		mod.debug_info and SLANG_DEBUG_INFO_LEVEL_STANDARD or SLANG_DEBUG_INFO_LEVEL_NONE
	)
	local unit = lib.spAddTranslationUnit(request, SLANG_SOURCE_LANGUAGE_SLANG, nil)
	lib.spAddTranslationUnitSourceString(request, unit, "shader.slang", source)
	lib.spAddEntryPoint(request, unit, "main", stage)

	if
		lib.spCompile(request) < 0 or
		lib.spGetEntryPointCodeBlob(request, 0, target, blob_box) < 0
	then
		fail(request, source)
	end

	local blob = blob_box[0]
	local size = tonumber(blob.vtable.get_buffer_size(blob))
	local spirv = ffi.new("uint8_t[?]", size)
	ffi.copy(spirv, blob.vtable.get_buffer_pointer(blob), size)
	blob.vtable.release(blob)

	-- slang turns a global variable that is not static into a member of an implicit uniform buffer instead of a private variable
	if ffi.string(spirv, size):find("globalParams", 1, true) then
		lib.spDestroyCompileRequest(request)
		local path = "./storage/logs/last_shader_error.slang"
		fs.write_file(path, source)
		error(
			"\n" .. path .. ": these global variables are not static, so slang made them uniforms: " .. table.concat(get_global_param_names(spirv, size), ", "),
			2
		)
	end

	lib.spDestroyCompileRequest(request)
	return spirv, size
end

return mod
