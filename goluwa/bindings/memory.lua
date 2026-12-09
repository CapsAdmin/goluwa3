local ffi = require("ffi")
local memory = {}
ffi.cdef[[
	void *malloc(size_t size);
	void *calloc(size_t count, size_t size);
	void *realloc(void *ptr, size_t size);
	void free(void *ptr);
	void* memcpy(void* dest, const void* src, size_t n);
	int memcmp(const void* lhs, const void* rhs, size_t n);
]]
memory.free = ffi.C.free
memory.realloc = ffi.C.realloc
memory.malloc = ffi.C.malloc
memory.memcpy = ffi.C.memcpy
memory.memcmp = ffi.C.memcmp

do
	local pointer_types = setmetatable({}, {__mode = "k"})

	-- outside the Lua heap: a big ffi.new adds its size to the collector's debt, which it pays with
	-- one long step. Zeroed, freed when the returned pointer is collected, keep that pointer alive.
	function memory.NewArray(ctype, count)
		local pointer_type = pointer_types[ctype]

		if not pointer_type then
			pointer_type = ffi.typeof("$*", ctype)
			pointer_types[ctype] = pointer_type
		end

		local pointer = ffi.C.calloc(count, ffi.sizeof(ctype))

		if pointer == nil then
			error("out of memory allocating " .. count .. " x " .. tostring(ctype), 2)
		end

		return ffi.gc(ffi.cast(pointer_type, pointer), ffi.C.free)
	end
end

if ffi.os == "Windows" then
	ffi.cdef[[
		void *VirtualAlloc(void *address, size_t size, uint32_t allocation_type, uint32_t protect);
		int VirtualProtect(void *address, size_t size, uint32_t new_protect, uint32_t *old_protect);
		int VirtualFree(void *address, size_t size, uint32_t free_type);
		void *LoadLibraryA(const char *name);
		void *GetModuleHandleA(const char *name);
		void *GetProcAddress(void *module, const char *name);
	]]
	local MEM_COMMIT = 0x1000
	local MEM_RESERVE = 0x2000
	local MEM_RELEASE = 0x8000
	local PAGE_READWRITE = 0x04
	local PAGE_EXECUTE_READ = 0x20

	local function free_executable(pointer)
		ffi.C.VirtualFree(pointer, 0, MEM_RELEASE)
	end

	function memory.NewExecutable(source, size)
		local pointer = ffi.C.VirtualAlloc(nil, size, bit.bor(MEM_COMMIT, MEM_RESERVE), PAGE_READWRITE)

		if pointer == nil then
			error("VirtualAlloc failed for " .. size .. " bytes", 2)
		end

		ffi.copy(pointer, source, size)

		if
			ffi.C.VirtualProtect(pointer, size, PAGE_EXECUTE_READ, ffi.new("uint32_t[1]")) == 0
		then
			free_executable(pointer)
			error("VirtualProtect failed", 2)
		end

		return ffi.gc(pointer, free_executable)
	end

	function memory.GetSymbolAddress(name, library)
		local module = library and ffi.C.LoadLibraryA(library) or ffi.C.GetModuleHandleA(nil)

		if module == nil then error("failed to load " .. tostring(library), 2) end

		local pointer = ffi.C.GetProcAddress(module, name)

		if pointer == nil then error("symbol " .. name .. " not found", 2) end

		return pointer
	end
else
	ffi.cdef[[
		void *mmap(void *addr, size_t length, int prot, int flags, int fd, long offset);
		int munmap(void *addr, size_t length);
		int mprotect(void *addr, size_t length, int prot);
		void *dlopen(const char *filename, int flag);
		char *dlerror(void);
		void *dlsym(void *handle, const char *symbol);
		char *strerror(int errnum);
	]]
	local PROT_READ = 0x1
	local PROT_WRITE = 0x2
	local PROT_EXEC = 0x4
	local MAP_PRIVATE = 0x02
	local MAP_ANONYMOUS = ffi.os == "OSX" and 0x1000 or 0x20
	local RTLD_LAZY = 1
	local MAP_FAILED = ffi.cast("void *", -1)

	function memory.NewExecutable(source, size)
		local pointer = ffi.C.mmap(
			nil,
			size,
			bit.bor(PROT_READ, PROT_WRITE),
			bit.bor(MAP_PRIVATE, MAP_ANONYMOUS),
			-1,
			0
		)

		if pointer == MAP_FAILED then
			error("mmap failed: " .. ffi.string(ffi.C.strerror(ffi.errno())), 2)
		end

		ffi.copy(pointer, source, size)

		if ffi.C.mprotect(pointer, size, bit.bor(PROT_READ, PROT_EXEC)) ~= 0 then
			local err = ffi.string(ffi.C.strerror(ffi.errno()))
			ffi.C.munmap(pointer, size)
			error("mprotect failed: " .. err, 2)
		end

		return ffi.gc(pointer, function(pointer)
			ffi.C.munmap(pointer, size)
		end)
	end

	function memory.GetSymbolAddress(name, library)
		local handle = ffi.C.dlopen(library, RTLD_LAZY)

		if handle == nil then
			error("failed to load " .. tostring(library) .. ": " .. ffi.string(ffi.C.dlerror()), 2)
		end

		local pointer = ffi.C.dlsym(handle, name)

		if pointer == nil then error("symbol " .. name .. " not found", 2) end

		return pointer
	end
end

return memory
