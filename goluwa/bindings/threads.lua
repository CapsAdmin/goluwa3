local ffi = require("ffi")
local buffer = require("string.buffer")
local setmetatable = import("goluwa/table/setmetatable_gc.lua")
local LuaState = import("goluwa/bindings/luajit.lua")
local threads = {}
local live_threads = {}
local pool_signal_fields
ffi.cdef[[
	void *malloc(size_t size);
	void free(void *ptr);
]]

local function retain_thread(thread)
	live_threads[thread] = true
	return thread
end

local function release_thread(thread)
	live_threads[thread] = nil
	return thread
end

local function is_thread_dead(thread)
	if not thread or thread.id == nil then return false end

	if not thread.input_data then return false end

	return threads.get_status(thread) ~= threads.STATUS_UNDEFINED
end

local function release_dead_threads()
	for thread in pairs(live_threads) do
		if is_thread_dead(thread) then release_thread(thread) end
	end
end

local init_thread_signal
local signal_thread_done
local is_thread_signal_done
local close_thread_signal
local init_pool_signals
local signal_pool_work
local wait_pool_work
local reset_pool_done
local is_pool_done
local signal_pool_done
local wait_pool_done
local close_pool_signals

if ffi.os == "Windows" then
	ffi.cdef[[
		typedef uint32_t (__stdcall *thread_callback)(void*);
		typedef unsigned long (__stdcall *LPTHREAD_START_ROUTINE)(void*);
		uintptr_t _beginthreadex(
			void* security,
			uint32_t stack_size,
			thread_callback start_address,
			void* arglist,
			uint32_t initflag,
			uint32_t* thrdaddr
		);
		void* CreateThread(
			void* lpThreadAttributes,
			size_t dwStackSize,
			LPTHREAD_START_ROUTINE lpStartAddress,
			void* lpParameter,
			uint32_t dwCreationFlags,
			uint32_t* lpThreadId
		);

        uint32_t WaitForSingleObject(void* hHandle, uint32_t dwMilliseconds);
        int CloseHandle(void* hObject);
        uint32_t GetLastError(void);
        int32_t GetExitCodeThread(void* hThread, uint32_t* lpExitCode);
		void* CreateEventA(void* lpEventAttributes, int bManualReset, int bInitialState, const char* lpName);
		int SetEvent(void* hEvent);
		int ResetEvent(void* hEvent);

		typedef struct _SYSTEM_INFO {
            union {
                uint32_t dwOemId;
                struct {
                    uint16_t wProcessorArchitecture;
                    uint16_t wReserved;
                };
            };
            uint32_t dwPageSize;
            void* lpMinimumApplicationAddress;
            void* lpMaximumApplicationAddress;
            size_t dwActiveProcessorMask;
            uint32_t dwNumberOfProcessors;
            uint32_t dwProcessorType;
            uint32_t dwAllocationGranularity;
            uint16_t wProcessorLevel;
            uint16_t wProcessorRevision;
        } SYSTEM_INFO;

        void GetSystemInfo(SYSTEM_INFO* lpSystemInfo);

		void Sleep(uint32_t dwMilliseconds);
		uint32_t timeBeginPeriod(uint32_t uPeriod);

    ]]
	local kernel32 = ffi.load("kernel32")
	local crt = ffi.load("ucrtbase")
	local WAIT_OBJECT_0 = 0
	local WAIT_TIMEOUT = 0x102

	local function check_win_error(success)
		if success ~= 0 then return end

		local error_code = kernel32.GetLastError()
		local error_messages = {
			[5] = "Access denied",
			[6] = "Invalid handle",
			[8] = "Not enough memory",
			[87] = "Invalid parameter",
			[1455] = "Page file quota exceeded",
		}
		local err_msg = error_messages[error_code] or "unknown error"
		error(
			string.format("Thread operation failed: %s (Error code: %d)", err_msg, error_code),
			2
		)
	end

	local INFINITE = ffi.new("uint32_t", 0xFFFFFFFF)
	local WAIT_FAILED = 0xFFFFFFFF
	local THREAD_ALL_ACCESS = 0x1F03FF
	pool_signal_fields = [[
			void *work_ready_event;
			void *work_done_event;
	]]

	function init_thread_signal(data)
		data.completed_event = kernel32.CreateEventA(nil, 1, 0, nil)

		if data.completed_event == nil then check_win_error(0) end
	end

	function signal_thread_done(data)
		if kernel32.SetEvent(data.completed_event) == 0 then check_win_error(0) end
	end

	function is_thread_signal_done(data)
		if data == nil or data.completed_event == nil then return false end

		local result = tonumber(kernel32.WaitForSingleObject(data.completed_event, 0))

		if result == WAIT_OBJECT_0 then return true end

		if result == WAIT_TIMEOUT then return false end

		check_win_error(0)
		return false
	end

	function close_thread_signal(data)
		if data == nil or data.completed_event == nil then return end

		if kernel32.CloseHandle(data.completed_event) == 0 then check_win_error(0) end

		data.completed_event = nil
	end

	function init_pool_signals(control)
		control.work_ready_event = kernel32.CreateEventA(nil, 0, 0, nil)

		if control.work_ready_event == nil then check_win_error(0) end

		control.work_done_event = kernel32.CreateEventA(nil, 1, 1, nil)

		if control.work_done_event == nil then
			kernel32.CloseHandle(control.work_ready_event)
			control.work_ready_event = nil
			check_win_error(0)
		end
	end

	function signal_pool_work(control)
		if kernel32.SetEvent(control.work_ready_event) == 0 then check_win_error(0) end
	end

	function wait_pool_work(control)
		local result = tonumber(kernel32.WaitForSingleObject(control.work_ready_event, INFINITE))

		if result ~= WAIT_OBJECT_0 then check_win_error(0) end
	end

	function reset_pool_done(control)
		if kernel32.ResetEvent(control.work_done_event) == 0 then check_win_error(0) end
	end

	function signal_pool_done(control)
		if kernel32.SetEvent(control.work_done_event) == 0 then check_win_error(0) end
	end

	function wait_pool_done(control)
		local result = tonumber(kernel32.WaitForSingleObject(control.work_done_event, INFINITE))

		if result ~= WAIT_OBJECT_0 then check_win_error(0) end
	end

	function is_pool_done(control)
		return tonumber(kernel32.WaitForSingleObject(control.work_done_event, 0)) == WAIT_OBJECT_0
	end

	function close_pool_signals(control)
		if control.work_ready_event ~= nil then
			if kernel32.CloseHandle(control.work_ready_event) == 0 then
				check_win_error(0)
			end

			control.work_ready_event = nil
		end

		if control.work_done_event ~= nil then
			if kernel32.CloseHandle(control.work_done_event) == 0 then check_win_error(0) end

			control.work_done_event = nil
		end
	end

	function threads.run_thread(func_ptr, udata)
		local thread_id = ffi.new("uint32_t[1]")
		local start_routine = ffi.cast("LPTHREAD_START_ROUTINE", func_ptr)
		local handle = kernel32.CreateThread(nil, 0, start_routine, udata, 0, thread_id)

		if handle == nil then check_win_error(0) end

		return {handle = handle, id = thread_id[0]}
	end

	function threads.join_thread(thread_data)
		local handle = thread_data.handle

		if handle == nil then error("join_thread: handle is nil", 2) end

		local wait_result = tonumber(kernel32.WaitForSingleObject(handle, INFINITE))

		if wait_result == WAIT_FAILED then check_win_error(0) end

		local exit_code = ffi.new("uint32_t[1]")

		if kernel32.GetExitCodeThread(handle, exit_code) == 0 then
			check_win_error(0)
		end

		if kernel32.CloseHandle(handle) == 0 then check_win_error(0) end

		return tonumber(exit_code[0])
	end

	function threads.get_thread_count()
		local sysinfo = ffi.new("SYSTEM_INFO")
		kernel32.GetSystemInfo(sysinfo)
		return tonumber(sysinfo.dwNumberOfProcessors)
	end

	ffi.load("winmm").timeBeginPeriod(1)

	function threads.sleep(ms)
		ffi.C.Sleep(ms)
	end

	ffi.cdef("int SwitchToThread(void);")

	-- lets another thread run, if there is one that waits
	function threads.yield()
		kernel32.SwitchToThread()
	end

	ffi.cdef[[
		void InitializeSRWLock(void *lock);
		void AcquireSRWLockExclusive(void *lock);
		uint8_t TryAcquireSRWLockExclusive(void *lock);
		void ReleaseSRWLockExclusive(void *lock);
		void InitializeConditionVariable(void *condition);
		int SleepConditionVariableSRW(void *condition, void *lock, uint32_t milliseconds, uint32_t flags);
		void WakeConditionVariable(void *condition);
	]]

	function threads.init_mutex(mutex)
		kernel32.InitializeSRWLock(mutex)
	end

	function threads.lock_mutex(mutex)
		kernel32.AcquireSRWLockExclusive(mutex)
	end

	function threads.try_lock_mutex(mutex)
		return kernel32.TryAcquireSRWLockExclusive(mutex) ~= 0
	end

	function threads.unlock_mutex(mutex)
		kernel32.ReleaseSRWLockExclusive(mutex)
	end

	function threads.destroy_mutex() end

	function threads.init_condition(condition)
		kernel32.InitializeConditionVariable(condition)
	end

	function threads.wait_condition(condition, mutex)
		check_win_error(kernel32.SleepConditionVariableSRW(condition, mutex, INFINITE, 0))
	end

	function threads.signal_condition(condition)
		kernel32.WakeConditionVariable(condition)
	end

	function threads.destroy_condition() end
else
	ffi.cdef[[
		typedef uint64_t pthread_t;

		typedef struct {
			uint32_t flags;
			void * stack_base;
			size_t stack_size;
			size_t guard_size;
			int32_t sched_policy;
			int32_t sched_priority;
		} pthread_attr_t;

		int pthread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*start_routine)(void *), void *arg);
		int pthread_join(pthread_t thread, void **value_ptr);

		long sysconf(int name);

		int usleep(unsigned int usecs);
	]]
	local pt = pcall(function()
			return ffi.C.pthread_create
		end) and
		ffi.C or
		ffi.load("pthread")

	local function check_pthread(int)
		if int == 0 then return end

		local error_messages = {
			[11] = "System lacks resources or reached thread limit",
			[22] = "Invalid thread attributes specified",
			[1] = "Insufficient permissions to set scheduling parameters",
			[3] = "Thread not found",
			[35] = "Deadlock condition detected",
			[12] = "Insufficient memory to create thread",
		}
		local err_msg = error_messages[int] or "unknown error"

		if err_msg then
			error(string.format("Thread operation failed: %s (Error code: %d)", err_msg, int), 2)
		end
	end

	function threads.run_thread(func_ptr, udata)
		local thread_id = ffi.new("pthread_t[1]", 1)
		check_pthread(pt.pthread_create(thread_id, nil, func_ptr, udata))
		return thread_id[0]
	end

	function threads.join_thread(id)
		local out = ffi.new("void*[1]")
		check_pthread(pt.pthread_join(id, out))
		return out[0]
	end

	local FLAG_SC_NPROCESSORS_ONLN = 83

	if jit.os == "OSX" then
		FLAG_SC_NPROCESSORS_ONLN = 58
	elseif import("goluwa/bindings/android.lua").active then
		FLAG_SC_NPROCESSORS_ONLN = 0x61
	end

	function threads.get_thread_count()
		return tonumber(ffi.C.sysconf(FLAG_SC_NPROCESSORS_ONLN))
	end

	function threads.sleep(ms)
		ffi.C.usleep(ms * 1000)
	end

	ffi.cdef("int sched_yield(void);")

	-- lets another thread run, if there is one that waits
	function threads.yield()
		ffi.C.sched_yield()
	end

	ffi.cdef[[
		int pthread_mutex_init(void *mutex, const void *attributes);
		int pthread_mutex_lock(void *mutex);
		int pthread_mutex_trylock(void *mutex);
		int pthread_mutex_unlock(void *mutex);
		int pthread_mutex_destroy(void *mutex);
		int pthread_cond_init(void *condition, const void *attributes);
		int pthread_cond_wait(void *condition, void *mutex);
		int pthread_cond_signal(void *condition);
		int pthread_cond_destroy(void *condition);
	]]

	function threads.init_mutex(mutex)
		check_pthread(pt.pthread_mutex_init(mutex, nil))
	end

	function threads.lock_mutex(mutex)
		check_pthread(pt.pthread_mutex_lock(mutex))
	end

	function threads.try_lock_mutex(mutex)
		return pt.pthread_mutex_trylock(mutex) == 0
	end

	function threads.unlock_mutex(mutex)
		check_pthread(pt.pthread_mutex_unlock(mutex))
	end

	function threads.destroy_mutex(mutex)
		check_pthread(pt.pthread_mutex_destroy(mutex))
	end

	function threads.init_condition(condition)
		check_pthread(pt.pthread_cond_init(condition, nil))
	end

	function threads.wait_condition(condition, mutex)
		check_pthread(pt.pthread_cond_wait(condition, mutex))
	end

	function threads.signal_condition(condition)
		check_pthread(pt.pthread_cond_signal(condition))
	end

	function threads.destroy_condition(condition)
		check_pthread(pt.pthread_cond_destroy(condition))
	end

	local pollfd_t = ffi.typeof[[
		struct {
			int fd;
			short events;
			short revents;
		}
	]]
	ffi.cdef(
		[[
		int poll_thread($ *fds, unsigned long nfds, int timeout) asm("poll");
		int pipe(int pipefd[2]);
		long read(int fd, void *buf, size_t count);
		long write(int fd, const void *buf, size_t count);
		int close(int fd);
	]],
		pollfd_t
	)
	local POLLIN = 0x0001
	local signal_byte = ffi.new("uint8_t[1]", 1)
	local drain_byte = ffi.new("uint8_t[1]")
	pool_signal_fields = [[
			int work_read_fd;
			int work_write_fd;
			int done_read_fd;
			int done_write_fd;
	]]
	local pollfd_array_t = ffi.typeof("$[?]", pollfd_t)
	local pollfd_ptr_t = ffi.typeof("$*", pollfd_t)

	local function poll_fd(fd, timeout)
		local pfd = ffi.new(pollfd_array_t, 1)
		pfd[0].fd = fd
		pfd[0].events = POLLIN
		local ret = ffi.C.poll_thread(pfd, 1, timeout)

		if ret < 0 then error("poll failed while synchronizing thread state", 2) end

		return ret > 0 and bit.band(pfd[0].revents, POLLIN) ~= 0
	end

	local function write_signal(fd)
		if ffi.C.write(fd, signal_byte, 1) ~= 1 then
			error("failed to signal thread state", 2)
		end
	end

	local function read_signal(fd)
		if ffi.C.read(fd, drain_byte, 1) ~= 1 then
			error("failed to receive thread state signal", 2)
		end
	end

	function init_thread_signal(data)
		local pipefd = ffi.new("int[2]")

		if ffi.C.pipe(pipefd) ~= 0 then error("failed to create completion pipe", 2) end

		data.completed_read_fd = pipefd[0]
		data.completed_write_fd = pipefd[1]
	end

	function signal_thread_done(data)
		write_signal(data.completed_write_fd)
	end

	function is_thread_signal_done(data)
		if data == nil or data.completed_read_fd < 0 then return false end

		return poll_fd(data.completed_read_fd, 0)
	end

	function close_thread_signal(data)
		if data == nil then return end

		if data.completed_read_fd >= 0 then
			ffi.C.close(data.completed_read_fd)
			data.completed_read_fd = -1
		end

		if data.completed_write_fd >= 0 then
			ffi.C.close(data.completed_write_fd)
			data.completed_write_fd = -1
		end
	end

	function init_pool_signals(control)
		local work_pipe = ffi.new("int[2]")

		if ffi.C.pipe(work_pipe) ~= 0 then
			error("failed to create pool work pipe", 2)
		end

		local done_pipe = ffi.new("int[2]")

		if ffi.C.pipe(done_pipe) ~= 0 then
			ffi.C.close(work_pipe[0])
			ffi.C.close(work_pipe[1])
			error("failed to create pool completion pipe", 2)
		end

		control.work_read_fd = work_pipe[0]
		control.work_write_fd = work_pipe[1]
		control.done_read_fd = done_pipe[0]
		control.done_write_fd = done_pipe[1]
	end

	function signal_pool_work(control)
		write_signal(control.work_write_fd)
	end

	function wait_pool_work(control)
		read_signal(control.work_read_fd)
	end

	function reset_pool_done(control)
		if poll_fd(control.done_read_fd, 0) then
			read_signal(control.done_read_fd)
		end
	end

	function signal_pool_done(control)
		write_signal(control.done_write_fd)
	end

	function wait_pool_done(control)
		read_signal(control.done_read_fd)
	end

	function is_pool_done(control)
		return poll_fd(control.done_read_fd, 0)
	end

	function close_pool_signals(control)
		if control.work_read_fd >= 0 then
			ffi.C.close(control.work_read_fd)
			control.work_read_fd = -1
		end

		if control.work_write_fd >= 0 then
			ffi.C.close(control.work_write_fd)
			control.work_write_fd = -1
		end

		if control.done_read_fd >= 0 then
			ffi.C.close(control.done_read_fd)
			control.done_read_fd = -1
		end

		if control.done_write_fd >= 0 then
			ffi.C.close(control.done_write_fd)
			control.done_write_fd = -1
		end
	end
end

function threads.pointer_encode(obj)
	local buf = buffer.new()
	buf:encode(obj)
	local ptr, len = buf:ref()
	return buf, ptr, len
end

function threads.pointer_encode_owned(obj, blob, blob_len)
	local buf = buffer.new()
	buf:encode(obj)
	local ptr, len = buf:ref()
	len = tonumber(len)
	local alloc_len = len + (blob and blob_len or 0)

	if alloc_len == 0 then return nil, 0 end

	local mem = ffi.cast("char *", ffi.C.malloc(alloc_len))

	if mem == nil then error("failed to allocate thread buffer", 2) end

	ffi.copy(mem, ptr, len)

	if blob then ffi.copy(mem + len, blob, blob_len) end

	return mem, alloc_len
end

function threads.pointer_decode(ptr, len)
	local buf = buffer.new()
	buf:set(ptr, len)
	return buf:decode()
end

function threads.pointer_free(ptr)
	if ptr == nil then return end

	ffi.C.free(ptr)
end

threads.STATUS_UNDEFINED = 0
threads.STATUS_COMPLETED = 1
threads.STATUS_ERROR = 2
local thread_data_t = ffi.typeof([[
	struct {
		char *input_buffer;
		uint32_t input_buffer_len;
		char *output_buffer;
		uint32_t output_buffer_len;
		void *shared_pointer;
		uint8_t status;
		void *completed_event;
		int completed_read_fd;
		int completed_write_fd;
	}
]])
threads.thread_data_ptr_t = ffi.typeof("$*", thread_data_t)
threads.signal_thread_done = signal_thread_done
threads.wait_pool_work = wait_pool_work
threads.signal_pool_done = signal_pool_done
-- storage for a pthread mutex or condition variable, or an SRW lock or condition variable on Windows
threads.mutex_t = ffi.typeof("struct { int64_t storage[16]; }")
threads.condition_t = ffi.typeof("struct { int64_t storage[16]; }")
threads.thread_entry_t = ffi.typeof(ffi.os == "Windows" and "thread_callback" or "void *(*)(void *)")

-- another thread may enter a lua state through a callback while this one blocks on a lock; LuaJIT aborts the process when that happens during a C call made from a trace
for _, name in ipairs{
	"lock_mutex",
	"try_lock_mutex",
	"unlock_mutex",
	"wait_condition",
	"signal_condition",
} do
	jit.off(threads[name])
end

local worker_bootstrap = [=[
    local run = assert(load(...))
	local ffi = require("ffi")
	local callback_result = ffi.os == "Windows" and 0 or nil

	if ffi.os == "Windows" then
		ffi.cdef[[
			typedef uint32_t (__stdcall *thread_callback)(void*);
		]]
	end

	local function get_threads()
		if rawget(_G, "import") == nil or rawget(_G, "require") == nil then
			require("goluwa.global_environment")
		end

		return import("goluwa/bindings/threads.lua")
	end

	local function main(udata)
		_G._WORKER_THREAD = true

		local threads = get_threads()

		local roots = rawget(_G, "GOLUWA_ADDON_LUA_ROOTS")

		if roots and not rawget(import, "addon_lua_roots_set") then
			import.addon_lua_roots_set = true
			import.SetAddonLuaRoots(roots)
		end

        local data = ffi.cast(threads.thread_data_ptr_t, udata)

        if data.shared_pointer ~= nil then
			run(data.shared_pointer)

            data.status = threads.STATUS_COMPLETED
			threads.signal_thread_done(data)

			return callback_result
		end

		local input = threads.pointer_decode(data.input_buffer, tonumber(data.input_buffer_len))
		local ptr, len = threads.pointer_encode_owned((run(input)))

		data.output_buffer = ptr
		data.output_buffer_len = len

		data.status = threads.STATUS_COMPLETED
		threads.signal_thread_done(data)

		return callback_result
    end

	local function main_protected(udata)
		local ok, err_or_ptr = pcall(main, udata)

		if not ok then
			local threads = get_threads()
			local data = ffi.cast(threads.thread_data_ptr_t, udata)

			data.status = threads.STATUS_ERROR

			local ptr, len = threads.pointer_encode_owned({ok, err_or_ptr})
			data.output_buffer = ptr
			data.output_buffer_len = len
			threads.signal_thread_done(data)
		end

		return callback_result
	end

	_G.main_ref = main_protected
	_G.main_ref_ptr = ffi.cast(ffi.os == "Windows" and "thread_callback" or "void *(*)(void *)", main_protected)

    return tostring(ffi.new("uintptr_t", ffi.cast("uintptr_t", _G.main_ref_ptr)))
]=]

do
	local meta = {}
	meta.__index = meta

	function meta:__gc()
		if self.id ~= nil then
			if not is_thread_dead(self) then return end

			threads.join_thread(self.id)
			self.id = nil
		end

		release_thread(self)

		if self.input_data then
			if self.input_data.output_buffer ~= nil then
				threads.pointer_free(self.input_data.output_buffer)
				self.input_data.output_buffer = nil
				self.input_data.output_buffer_len = 0
			end

			close_thread_signal(self.input_data)
			self.input_data = nil
		end

		if self.thread_state then
			self.thread_state:Close()
			self.thread_state = nil
		end
	end

	function threads.new(worker_source)
		release_dead_threads()
		assert(type(worker_source) == "string", "threads.new requires a worker source string")
		local self = setmetatable({}, meta)
		self.thread_state = LuaState.New()
		local roots = {}

		for i, root in ipairs(import("goluwa/vfs.lua").GetAddonLuaRoots()) do
			roots[i] = string.format("%q", root)
		end

		local ptr = self.thread_state:Run(
			"_G.GOLUWA_ADDON_LUA_ROOTS = {" .. table.concat(roots, ",") .. "}\n" .. worker_bootstrap,
			worker_source
		)

		if ffi.os == "Windows" then
			self.func_ptr = ffi.cast("thread_callback", ptr)
		else
			self.func_ptr = ffi.cast("void *(*)(void *)", ptr)
		end

		return self
	end

	function meta:run(obj, shared_ptr)
		if self.id ~= nil then error("thread is already running", 2) end

		if shared_ptr then
			self.buffer = nil
			self.shared_ptr_ref = obj
			self.input_data = thread_data_t{
				shared_pointer = ffi.cast("void *", obj),
				completed_read_fd = -1,
				completed_write_fd = -1,
			}
			self.shared_mode = true
		else
			local buf, ptr, len = threads.pointer_encode(obj)
			self.buffer = buf
			self.input_data = thread_data_t{
				input_buffer = ptr,
				input_buffer_len = len,
				completed_read_fd = -1,
				completed_write_fd = -1,
			}
			self.shared_mode = false
		end

		init_thread_signal(self.input_data)
		retain_thread(self)
		self.id = threads.run_thread(self.func_ptr, self.input_data)
	end

	function threads.get_status(thread)
		if not thread or not thread.input_data then return nil end

		if thread.id == nil then return tonumber(thread.input_data.status) end

		if not is_thread_signal_done(thread.input_data) then
			return threads.STATUS_UNDEFINED
		end

		return tonumber(thread.input_data.status)
	end

	-- shows an error of another thread as one of this thread, --exit-on-error stops at it like at any other
	function threads.RaiseError(message)
		local ok, err = import("goluwa/protected_call.lua").call(error, message, 0)

		if not ok then wlog("%s", err) end
	end

	-- a thread that runs on its own ends without anybody asking for its result: the main loop calls this every frame, so its
	-- error is not lost. Threads whose owner looks for the error set owner_reports_errors
	function threads.ReportCrashes()
		local crashed

		for thread in pairs(live_threads) do
			local data = thread.input_data

			if
				data and
				not thread.owner_reports_errors and
				not thread.crash_reported and
				tonumber(data.status) == threads.STATUS_ERROR and
				is_thread_signal_done(data)
			then
				crashed = crashed or {}
				crashed[#crashed + 1] = thread
			end
		end

		if not crashed then return end

		for _, thread in ipairs(crashed) do
			thread.crash_reported = true
			local data = thread.input_data
			local err = "no error message"

			if data.output_buffer ~= nil then
				err = threads.pointer_decode(data.output_buffer, data.output_buffer_len)[2]
			end

			threads.RaiseError(string.format("%s crashed: %s", thread.name or "a worker thread", tostring(err)))
		end
	end

	function meta:is_done()
		if not self.input_data then return false end

		local done = threads.get_status(self) ~= threads.STATUS_UNDEFINED

		if done then release_thread(self) end

		return done
	end

	function meta:join()
		if not self.id then return nil end

		local exit_code = threads.join_thread(self.id)
		self.id = nil
		release_thread(self)
		local status = tonumber(self.input_data.status)
		local thread_error

		if
			status == threads.STATUS_UNDEFINED and
			tonumber(exit_code) ~= 0 and
			self.thread_state
		then
			thread_error = self.thread_state:GetTopString() or
				(
					"worker thread failed with lua_pcall status " .. tonumber(exit_code)
				)
			status = threads.STATUS_ERROR
		end

		if self.shared_mode then
			local result, err

			if status == threads.STATUS_ERROR then
				if self.input_data.output_buffer ~= nil then
					local res = threads.pointer_decode(self.input_data.output_buffer, self.input_data.output_buffer_len)
					threads.pointer_free(self.input_data.output_buffer)
					self.input_data.output_buffer = nil
					self.input_data.output_buffer_len = 0
					result, err = res[1], res[2]
				else
					err = thread_error or "worker thread terminated without reporting status"
				end
			end

			self.buffer = nil
			close_thread_signal(self.input_data)
			self.input_data = nil
			self.shared_ptr_ref = nil

			if status == threads.STATUS_ERROR then return result, err end

			return nil
		else
			local result

			if self.input_data.output_buffer ~= nil then
				result = threads.pointer_decode(self.input_data.output_buffer, self.input_data.output_buffer_len)
				threads.pointer_free(self.input_data.output_buffer)
				self.input_data.output_buffer = nil
				self.input_data.output_buffer_len = 0
			end

			self.buffer = nil
			close_thread_signal(self.input_data)
			self.input_data = nil

			if status == threads.STATUS_ERROR then
				if result ~= nil then return result[1], result[2] end

				return nil, thread_error or "worker thread terminated without reporting status"
			end

			return result
		end
	end

	function meta:close()
		if self.id ~= nil then return nil, "cannot close running thread; join first" end

		release_thread(self)

		if self.thread_state then
			self.thread_state:Close()
			self.thread_state = nil
		end

		self.func_ptr = nil
		return true
	end
end

do
	local function on_error(err)
		return debug.traceback(tostring(err), 2)
	end

	local function decode_and_run(worker_func, slot)
		return worker_func(threads.pointer_decode(slot.work_data, slot.work_data_len))
	end

	-- on a worker: runs the serialized work of a slot and leaves its serialized result there
	function threads.run_work(worker_func, slot)
		local ok, result, blob = xpcall(decode_and_run, on_error, worker_func, slot)
		local payload

		if ok then
			payload = {ok = true, result = result}
		else
			payload = {ok = false, err = result}
			blob = nil
		end

		local blob_len

		if type(blob) == "string" then
			blob_len = #blob
		elseif blob ~= nil then
			blob_len = ffi.sizeof(blob)
		end

		slot.result_data, slot.result_data_len = threads.pointer_encode_owned(payload, blob, blob_len)
	end

	-- in kb, how much there can be until the next collection
	local most = 128 * 1024

	-- jobs allocate mostly through big ffi buffers and strings, which never trigger a collector step. What is still in use after one
	-- does not count, or a thread that keeps a lot would do nothing else
	function threads.collect_worker()
		if collectgarbage("count") > most then
			collectgarbage()
			most = collectgarbage("count") + 128 * 1024
		end
	end
end

local take_result

do
	local uint8_ptr_t = ffi.typeof("uint8_t *")

	-- returns what the work of a slot returned, nil and the error, and the blob if there is one
	function take_result(slot)
		local owner = ffi.cast(uint8_ptr_t, slot.result_data)
		local len = tonumber(slot.result_data_len)
		slot.result_data = nil
		slot.result_data_len = 0
		local buf = buffer.new()
		buf:set(owner, len)
		local payload = buf:decode()
		local blob_ptr, blob_len = buf:ref()
		local blob

		if blob_len > 0 then
			blob = {
				ptr = blob_ptr,
				len = tonumber(blob_len),
				owner = ffi.gc(owner, ffi.C.free),
				malloced = true,
			}
		else
			ffi.C.free(owner)
		end

		if payload.ok then return payload.result, nil, blob end

		return nil, payload.err
	end
end

do
	local QUEUE_SIZE = 64
	local queue_meta = {}
	queue_meta.__index = queue_meta
	local queue_control_t = ffi.typeof(
		[[
		struct {
			$ mutex;
			$ work;
			$ done;
			int should_exit;
			const char *worker_source;
			size_t worker_source_len;
			// positions that only grow (or shrink at the front), the slots are at these modulo the size
			uint32_t first;
			uint32_t next;
			uint32_t finished_next;
			uint8_t queued[$];
			uint8_t finished[$];
			struct {
				const char *work_data;
				size_t work_data_len;
				char *result_data;
				size_t result_data_len;
			} slots[$];
		}
	]],
		threads.mutex_t,
		threads.condition_t,
		threads.condition_t,
		QUEUE_SIZE,
		QUEUE_SIZE,
		QUEUE_SIZE
	)
	threads.queue_control_ptr_t = ffi.typeof("$*", queue_control_t)
	threads.QUEUE_SIZE = QUEUE_SIZE
	local queue_worker = [=[
		local shared_ptr = ...
		local ffi = require("ffi")
		local threads = import("goluwa/bindings/threads.lua")
		local control = ffi.cast(threads.queue_control_ptr_t, shared_ptr)
		local worker_func = assert(load(ffi.string(control.worker_source, control.worker_source_len)))
		local SIZE = threads.QUEUE_SIZE

		while true do
			threads.lock_mutex(control.mutex)

			while control.first == control.next and control.should_exit == 0 do
				threads.wait_condition(control.work, control.mutex)
			end

			if control.should_exit == 1 then
				-- wakes the next worker, each one does
				threads.signal_condition(control.work)
				threads.unlock_mutex(control.mutex)

				break
			end

			local index = control.queued[control.first % SIZE]
			control.first = control.first + 1
			threads.unlock_mutex(control.mutex)
			threads.run_work(worker_func, control.slots[index])
			threads.lock_mutex(control.mutex)
			control.finished[control.finished_next % SIZE] = index
			control.finished_next = control.finished_next + 1
			threads.signal_condition(control.done)
			threads.unlock_mutex(control.mutex)
			threads.collect_worker()
		end

		-- what has to be closed before the state is
		if _G.on_thread_exit then _G.on_thread_exit() end
	]=]

	-- workers that take their work from one queue, so none is idle while there is any
	function threads.new_queue(worker_source, num_threads)
		local self = setmetatable({}, queue_meta)
		self.num_threads = num_threads
		self.worker_source = worker_source
		self.thread_objects = {}
		self.work_buffers = {}
		self.free_slots = {}
		self.taken = 0
		self.control = queue_control_t()
		self.control.worker_source = worker_source
		self.control.worker_source_len = #worker_source
		self.control.first = 2 ^ 31
		self.control.next = 2 ^ 31
		threads.init_mutex(self.control.mutex)
		threads.init_condition(self.control.work)
		threads.init_condition(self.control.done)

		for i = 1, QUEUE_SIZE do
			self.free_slots[i] = QUEUE_SIZE - i
		end

		return self
	end

	function queue_meta:get_spawned_count()
		return #self.thread_objects
	end

	function queue_meta:has_room()
		return self.free_slots[1] ~= nil
	end

	-- returns the slot the work is in until its result is taken
	function queue_meta:submit(work, at_front)
		local control = self.control
		local slot = table.remove(self.free_slots)
		local buf, pointer, length = threads.pointer_encode(work)
		self.work_buffers[slot] = buf
		control.slots[slot].work_data = pointer
		control.slots[slot].work_data_len = length
		threads.lock_mutex(control.mutex)

		if at_front then
			control.first = control.first - 1
			control.queued[control.first % QUEUE_SIZE] = slot
		else
			control.queued[control.next % QUEUE_SIZE] = slot
			control.next = control.next + 1
		end

		threads.signal_condition(control.work)
		threads.unlock_mutex(control.mutex)
		local spawned = #self.thread_objects

		if spawned < self.num_threads and spawned < QUEUE_SIZE - #self.free_slots then
			local thread = threads.new(queue_worker)
			thread:run(control, true)
			self.thread_objects[spawned + 1] = thread
		end

		return slot
	end

	-- the slot of some work that is done, nil when there is none
	function queue_meta:poll()
		local control = self.control

		if self.taken == control.finished_next then return nil end

		threads.lock_mutex(control.mutex)
		local slot = control.finished[self.taken % QUEUE_SIZE]
		threads.unlock_mutex(control.mutex)
		self.taken = (self.taken + 1) % 2 ^ 32
		return slot
	end

	-- until some work is done. There has to be some
	function queue_meta:wait()
		local control = self.control
		threads.lock_mutex(control.mutex)

		while self.taken == control.finished_next do
			threads.wait_condition(control.done, control.mutex)
		end

		threads.unlock_mutex(control.mutex)
	end

	function queue_meta:take_result(slot)
		self.work_buffers[slot] = nil
		self.free_slots[#self.free_slots + 1] = slot
		return take_result(self.control.slots[slot])
	end

	-- takes back what no worker has started, returns the slots
	function queue_meta:cancel()
		local control = self.control
		local slots = {}
		threads.lock_mutex(control.mutex)

		while control.first ~= control.next do
			slots[#slots + 1] = control.queued[control.first % QUEUE_SIZE]
			control.first = control.first + 1
		end

		threads.unlock_mutex(control.mutex)

		for _, slot in ipairs(slots) do
			self.work_buffers[slot] = nil
			self.free_slots[#self.free_slots + 1] = slot
		end

		return slots
	end

	-- all work has to be taken or cancelled before
	function queue_meta:shutdown()
		local control = self.control
		threads.lock_mutex(control.mutex)
		control.should_exit = 1
		threads.signal_condition(control.work)
		threads.unlock_mutex(control.mutex)

		for _, thread in ipairs(self.thread_objects) do
			thread:join()
			thread:close()
		end

		self.thread_objects = {}
		threads.destroy_condition(control.done)
		threads.destroy_condition(control.work)
		threads.destroy_mutex(control.mutex)
	end
end

do
	local pool_meta = {}
	pool_meta.__index = pool_meta
	local thread_control_t = ffi.typeof(
		[[
		struct {
			volatile int should_exit;
			const char* worker_source;  // Worker source code string
			size_t worker_source_len;  // Length of worker source
			const char* work_data;  // Serialized work data
			size_t work_data_len;  // Length of work data
			char* result_data;  // Serialized result payload followed by the raw blob
			size_t result_data_len;  // Length of result payload and blob
			int thread_id;
			int padding;  // Alignment
		]] .. pool_signal_fields .. [[
		}
	]]
	)
	threads.thread_control_t = thread_control_t
	threads.thread_control_ptr_t = ffi.typeof("$*", thread_control_t)
	local thread_control_array_t = ffi.typeof("$[?]", thread_control_t)
	local persistent_worker = [=[
		local shared_ptr = ...
		local ffi = require("ffi")
		local threads = import("goluwa/bindings/threads.lua")
		local control = ffi.cast(threads.thread_control_ptr_t, shared_ptr)
		local thread_id = control.thread_id
		local worker_func = assert(load(ffi.string(control.worker_source, control.worker_source_len)))

		while true do
			threads.wait_pool_work(control)

			if control.should_exit == 1 then break end

			threads.run_work(worker_func, control)
			threads.signal_pool_done(control)
			threads.collect_worker()
		end

		-- what has to be closed before the state is
		if _G.on_thread_exit then _G.on_thread_exit() end

		return thread_id
	]=]

	function threads.new_pool(worker_source, num_threads)
		local self = setmetatable({}, pool_meta)
		self.num_threads = num_threads or 8
		assert(
			type(worker_source) == "string",
			"threads.new_pool requires a worker source string"
		)
		self.worker_source = worker_source
		self.thread_objects = {}
		self.busy = {}
		self.control = thread_control_array_t(self.num_threads)
		self.work_buffers = {}

		for i = 0, self.num_threads - 1 do
			local ctrl = self.control[i]
			ctrl.should_exit = 0
			ctrl.worker_source = worker_source
			ctrl.worker_source_len = #worker_source
			ctrl.work_data = nil
			ctrl.work_data_len = 0
			ctrl.result_data = nil
			ctrl.result_data_len = 0
			ctrl.thread_id = i + 1

			if ffi.os ~= "Windows" then
				ctrl.work_read_fd = -1
				ctrl.work_write_fd = -1
				ctrl.done_read_fd = -1
				ctrl.done_write_fd = -1
			end
		end

		return self
	end

	function pool_meta:spawn(thread_id)
		local ctrl = self.control + (thread_id - 1)
		init_pool_signals(ctrl)
		local thread = threads.new(persistent_worker)
		thread:run(ctrl, true)
		self.thread_objects[thread_id] = thread
	end

	function pool_meta:is_busy(thread_id)
		return self.busy[thread_id] == true
	end

	function pool_meta:is_done(thread_id)
		if not self.busy[thread_id] then return false end

		return is_pool_done(self.control[thread_id - 1])
	end

	function pool_meta:submit(thread_id, work)
		local idx = thread_id - 1
		assert(not self.busy[thread_id], "Thread " .. thread_id .. " is still busy")

		if not self.thread_objects[thread_id] then self:spawn(thread_id) end

		local buf, work_ptr, work_len = threads.pointer_encode(work)
		self.work_buffers[thread_id] = buf
		self.control[idx].work_data = work_ptr
		self.control[idx].work_data_len = work_len
		self.busy[thread_id] = true
		reset_pool_done(self.control[idx])
		signal_pool_work(self.control[idx])
	end

	function pool_meta:wait(thread_id)
		local idx = thread_id - 1
		wait_pool_done(self.control[idx])
		self.busy[thread_id] = false
		self.work_buffers[thread_id] = nil
		return take_result(self.control[idx])
	end

	-- the collector counts a result buffer as a pointer, not the megabytes behind it, so a load that decodes
	-- gigabytes of textures piles them up unfreed: whoever is done with the data frees it
	function threads.release_blob(blob)
		if not blob.malloced then return end

		blob.malloced = false
		ffi.gc(blob.owner, nil)
		ffi.C.free(blob.owner)
		blob.owner = nil
		blob.ptr = nil
	end

	function pool_meta:submit_all(work_items)
		assert(
			#work_items == self.num_threads,
			"Must provide work for all " .. self.num_threads .. " threads"
		)

		for i = 1, self.num_threads do
			self:submit(i, work_items[i])
		end
	end

	function pool_meta:wait_all()
		local results = {}
		local blobs = {}
		local errs

		for i = 1, self.num_threads do
			local result, err, blob = self:wait(i)
			results[i] = result
			blobs[i] = blob

			if err then
				errs = errs or {}
				errs[i] = err
			end
		end

		return results, errs, blobs
	end

	function pool_meta:shutdown()
		for i, thread in pairs(self.thread_objects) do
			self.control[i - 1].should_exit = 1
			signal_pool_work(self.control[i - 1])
		end

		for i, thread in pairs(self.thread_objects) do
			thread:join()
			thread:close()
		end

		for i = 0, self.num_threads - 1 do
			if self.control[i].result_data ~= nil then
				threads.pointer_free(self.control[i].result_data)
				self.control[i].result_data = nil
				self.control[i].result_data_len = 0
			end

			if self.thread_objects[i + 1] then close_pool_signals(self.control[i]) end
		end

		self.thread_objects = {}
		self.busy = {}
	end

	function pool_meta:__gc()
		if self.thread_objects and next(self.thread_objects) then self:shutdown() end
	end
end

return threads
