local ffi = require("ffi")
local LuaState = import("goluwa/bindings/luajit.lua")
local installed_handlers = {}
local installed = false
local crash_trace = {}
local write_stderr

if ffi.os == "Windows" then
	ffi.cdef([[ 
		typedef long LONG;
		typedef unsigned long DWORD;
		typedef unsigned short WORD;
		typedef int BOOL;
		typedef void *HANDLE;
		typedef void *PVOID;
		typedef DWORD *PDWORD;
		typedef struct _EXCEPTION_RECORD {
			DWORD ExceptionCode;
			DWORD ExceptionFlags;
			struct _EXCEPTION_RECORD *ExceptionRecord;
			PVOID ExceptionAddress;
			DWORD NumberParameters;
			uintptr_t ExceptionInformation[15];
		} EXCEPTION_RECORD;
		typedef struct _EXCEPTION_POINTERS {
			EXCEPTION_RECORD *ExceptionRecord;
			void *ContextRecord;
		} EXCEPTION_POINTERS;
		typedef LONG (__stdcall *PTOP_LEVEL_EXCEPTION_FILTER)(EXCEPTION_POINTERS *ExceptionInfo);
		typedef void (__cdecl *sighandler_t)(int32_t);
		PTOP_LEVEL_EXCEPTION_FILTER SetUnhandledExceptionFilter(PTOP_LEVEL_EXCEPTION_FILTER top_level_exception_filter);
		sighandler_t signal(int32_t signum, sighandler_t handler);
		BOOL SetConsoleCtrlHandler(void *handler, BOOL add);
		HANDLE GetStdHandle(DWORD nStdHandle);
		BOOL WriteFile(HANDLE hFile, const void *lpBuffer, DWORD nNumberOfBytesToWrite, DWORD *lpNumberOfBytesWritten, void *lpOverlapped);
		HANDLE GetCurrentProcess(void);
		BOOL TerminateProcess(HANDLE hProcess, unsigned int uExitCode);
		WORD RtlCaptureStackBackTrace(DWORD frames_to_skip, DWORD frames_to_capture, void **backtrace, DWORD *backtrace_hash);
	]])
	local kernel32 = ffi.load("kernel32")
	local STDERR_HANDLE = ffi.cast("DWORD", -12)
	local EXCEPTION_CONTINUE_SEARCH = 0
	local EXCEPTION_EXECUTE_HANDLER = 1
	local exception_codes = {
		[0xC0000005] = "EXCEPTION_ACCESS_VIOLATION",
		[0xC000001D] = "EXCEPTION_ILLEGAL_INSTRUCTION",
		[0xC000008C] = "EXCEPTION_ARRAY_BOUNDS_EXCEEDED",
		[0xC0000094] = "EXCEPTION_INT_DIVIDE_BY_ZERO",
		[0xC0000095] = "EXCEPTION_INT_OVERFLOW",
		[0xC00000FD] = "EXCEPTION_STACK_OVERFLOW",
		[0x80000003] = "EXCEPTION_BREAKPOINT",
	}
	local fatal_exception_lookup = {
		[0xC0000005] = true,
		[0xC000001D] = true,
		[0xC000008C] = true,
		[0xC0000094] = true,
		[0xC0000095] = true,
		[0xC00000FD] = true,
	}
	write_stderr = function(str)
		local stderr_handle = kernel32.GetStdHandle(STDERR_HANDLE)

		if stderr_handle == nil then return end

		local written = ffi.new("DWORD[1]")
		kernel32.WriteFile(stderr_handle, str, #str, written, nil)
	end

	local function write_lua_trace(prefix)
		local ok, trace = pcall(debug.traceback, prefix, 2)

		if ok and trace and trace ~= "" then write_stderr(trace .. "\n") end
	end

	local function write_native_stack()
		local frames = ffi.new("void *[64]")
		local count = tonumber(kernel32.RtlCaptureStackBackTrace(0, 64, frames, nil)) or 0

		if count == 0 then
			write_stderr("native stack traceback unavailable\n")
			return
		end

		write_stderr("native stack traceback:\n")

		for i = 0, count - 1 do
			write_stderr(string.format("  #%02d %p\n", i, frames[i]))
		end
	end

	local reported_exception = false

	local function handle_windows_exception(info)
		local record = info ~= nil and info.ExceptionRecord or nil
		local code = record ~= nil and tonumber(record.ExceptionCode) or 0

		if not fatal_exception_lookup[code] then
			return EXCEPTION_CONTINUE_SEARCH
		end

		if reported_exception then return EXCEPTION_CONTINUE_SEARCH end

		reported_exception = true
		local address = record ~= nil and record.ExceptionAddress or nil
		local name = exception_codes[code] or string.format("0x%08X", code)
		write_stderr("\nreceived structured exception " .. name)

		if address ~= nil then write_stderr(string.format(" at %p", address)) end

		write_stderr("\n")
		write_lua_trace("Lua stack traceback:")
		write_native_stack()
		kernel32.TerminateProcess(kernel32.GetCurrentProcess(), code ~= 0 and code or 1)
		return EXCEPTION_EXECUTE_HANDLER
	end

	function crash_trace.Install()
		if installed then return end

		installed_handlers.unhandled_exception = ffi.cast("PTOP_LEVEL_EXCEPTION_FILTER", handle_windows_exception)
		kernel32.SetUnhandledExceptionFilter(installed_handlers.unhandled_exception)
		installed = true
	end
else
	local signals = {
		SIGHUP = 1,
		SIGINT = 2,
		SIGQUIT = 3,
		SIGILL = 4,
		SIGABRT = 6,
		SIGFPE = 8,
		SIGSEGV = 11,
		SIGPIPE = 13,
		SIGALRM = 14,
		SIGTERM = 15,
	}
	local crash_signals = {"SIGSEGV", "SIGILL", "SIGFPE", "SIGABRT"}
	local term_signals = {"SIGINT", "SIGTERM", "SIGHUP", "SIGQUIT"}
	ffi.cdef([[ 
		typedef void (*sighandler_t)(int32_t);
		sighandler_t signal(int32_t signum, sighandler_t handler);
		uint32_t getpid(void);
		int kill(uint32_t pid, int sig);
		int backtrace(void **buffer, int size);
		void backtrace_symbols_fd(void *const *buffer, int size, int fd);
		intptr_t write(int fd, const void *buf, size_t count);
		void _exit(int status);
		typedef int (*lua_CFunction)(lua_State *L);
		lua_CFunction lua_atpanic(lua_State *L, lua_CFunction panicf);
	]])
	write_stderr = function(str)
		ffi.C.write(2, str, #str)
	end

	local function reset_signal(signum)
		ffi.C.signal(signum, ffi.cast("sighandler_t", 0))
	end

	-- luajit cannot enter a lua callback, such as the signal handlers here, while compiled code runs. It calls the panic
	-- function and exits instead, which can hang on what the crashed code holds. The panic function has to belong to
	-- another lua state, since it is a lua callback too
	local panic_source = [=[
		local ffi = require("ffi")
		jit.off()
		ffi.cdef([[
			typedef struct lua_State lua_State;
			typedef int (*lua_CFunction)(lua_State *L);
			lua_State *luaL_newstate(void);
			void luaL_traceback(lua_State *L, lua_State *L1, const char *msg, int level);
			const char *lua_tolstring(lua_State *L, int index, size_t *len);
			typedef void (*sighandler_t)(int32_t);
			sighandler_t signal(int32_t signum, sighandler_t handler);
			uint32_t getpid(void);
			int kill(uint32_t pid, int sig);
			int backtrace(void **buffer, int size);
			void backtrace_symbols_fd(void *const *buffer, int size, int fd);
			intptr_t write(int fd, const void *buf, size_t count);
			void _exit(int status);
		]])
		local scratch = ffi.C.luaL_newstate()
		local frames = ffi.new("void *[64]")
		local SIGABRT = 6

		local function write_stderr(str)
			ffi.C.write(2, str, #str)
		end

		local panicked

		local function report()
			local count = 0

			while count < 64 and frames[count] ~= nil do
				count = count + 1
			end

			write_stderr("C stack traceback:\n")
			ffi.C.backtrace_symbols_fd(frames, count, 2)
			ffi.C.signal(SIGABRT, ffi.cast("sighandler_t", 0))
			ffi.C.luaL_traceback(scratch, panicked, "Lua stack traceback (compiled code shows the line it was entered at):", 0)
			write_stderr(ffi.string(ffi.C.lua_tolstring(scratch, -1, nil)) .. "\n")
		end

		-- the unwinder aborts at a frame of compiled lua code, with the frames up to it collected
		on_unwinder_abort = ffi.cast("sighandler_t", report)
		on_panic = ffi.cast("lua_CFunction", function(L)
			panicked = L
			local message = ffi.C.lua_tolstring(L, -1, nil)
			message = message ~= nil and ffi.string(message) or "unknown error"
			write_stderr("\nPANIC: " .. message .. "\n")

			if message == "bad callback" then
				write_stderr("usually a crash inside compiled lua code or on a worker thread, see the C stack for where\n")
			end

			ffi.C.signal(SIGABRT, on_unwinder_abort)
			ffi.C.backtrace(frames, 64)
			report()
			ffi.C.kill(ffi.C.getpid(), SIGABRT)
			ffi.C._exit(1)
			return 0
		end)
		return tostring(ffi.cast("uintptr_t", on_panic))
	]=]

	function crash_trace.Install()
		if installed then return end

		for _, what in ipairs(crash_signals) do
			local signum = signals[what]
			installed_handlers[what] = ffi.cast("sighandler_t", function(received)
				write_stderr("\nreceived signal " .. what .. "\n")
				local ok, trace = pcall(debug.traceback, "Lua stack traceback:", 2)

				if ok and trace and trace ~= "" then write_stderr(trace .. "\n") end

				write_stderr("C stack traceback:\n")
				local frames = ffi.new("void *[64]")
				local size = ffi.C.backtrace(frames, 64)
				ffi.C.backtrace_symbols_fd(frames, size, 2)
				reset_signal(received)
				ffi.C.kill(ffi.C.getpid(), received)
			end)
			ffi.C.signal(signum, installed_handlers[what])
		end

		installed_handlers.panic_state = LuaState.New()
		ffi.C.lua_atpanic(
			LuaState.GetMainLuaState(),
			ffi.cast("lua_CFunction", installed_handlers.panic_state:Run(panic_source))
		)
		installed = true
	end
end

function crash_trace.Run(func, ...)
	local std_err = io.stderr

	if not rawget(_G, "_WORKER_THREAD") then crash_trace.Install() end

	local args = {...}
	local result = {
		xpcall(function()
			return func(unpack(args))
		end, debug.traceback),
	}

	if result[1] then return unpack(result, 2) end

	std_err:write(result[2], "\n")
	os.realexit(1)
end

return crash_trace
