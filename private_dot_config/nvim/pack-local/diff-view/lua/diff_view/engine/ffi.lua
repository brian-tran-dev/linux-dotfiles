-- LuaJIT FFI binding to lib/libdiff_view_core.so (Rust). Returns nil from load()
-- when the library is missing, fails to load, or has a different ABI.
--
-- Protocol (ABI 1):
--   Documents hold one side of a file. Text passed in is every line followed by "\n"
--   ("" = no lines), so {} and {""} are distinct.
--     dv_doc_new() -> doc*                                    (NULL on allocation failure)
--     dv_doc_set(doc, bytes, len) -> line count               (< 0: invalid arguments)
--     dv_doc_splice(doc, first, old_count, bytes, len) -> line count  (replace lines
--         [first, first + old_count) (0-based) with the lines in bytes)
--     dv_doc_line_count(doc) -> int32
--     dv_doc_free(doc)
--   dv_diff(old, new, max_cost, word_diff_max_lines) -> record count (< 0: invalid)
--   dv_result(new) -> const int32_t*   valid until the next dv_diff on `new`
--   Records are 5 x int32 { type, a, b, c, d }:
--     1 HUNK      old_start old_count new_start new_count   (unified convention)
--     2 PAIR      old_line  new_line  0 0                   (follows its HUNK)
--     3 OLD_RANGE line byte_start byte_end 0                (0-based bytes, end exclusive)
--     4 NEW_RANGE line byte_start byte_end 0
--   Branch index (see specs/branch-index.md):
--     dv_bi_new(tips, len, count) -> bi*        tips: hex ids, each followed by "\n",
--                                               in branch order (bit i = branch i)
--     dv_bi_targets(bi, hex, len, count) -> int (count accepted, < 0 invalid)
--     dv_bi_feed(bi, bytes, len) -> 1 when every target has arrived, 0 more input
--                                  needed, < 0 invalid (`git rev-list --parents` output)
--     dv_bi_result(bi, target, out, cap) -> n branch indices in display order
--                                          (-n when cap is too small, -1 not arrived)
--     dv_bi_free(bi)
local M = {}

M.ABI = 1

local root = debug.getinfo(1, "S").source:sub(2):match("^(.*)/lua/diff_view/engine/ffi%.lua$")
M.root = root

local function lib_name()
	local sys = vim.uv.os_uname().sysname
	if sys == "Darwin" then
		return "libdiff_view_core.dylib"
	elseif sys:match("Windows") then
		return "diff_view_core.dll"
	end
	return "libdiff_view_core.so"
end
M.lib_name = lib_name()
M.lib_path = root .. "/lib/" .. M.lib_name

local lib -- nil = not tried, false = unavailable
local ffi

function M.load()
	if lib ~= nil then
		return lib or nil, ffi
	end
	lib = false
	local ok
	ok, ffi = pcall(require, "ffi")
	if not ok or not vim.uv.fs_stat(M.lib_path) then
		return nil
	end
	pcall(ffi.cdef, [[
		typedef struct dv_doc dv_doc;
		typedef struct dv_bi dv_bi;
		uint32_t dv_abi_version(void);
		dv_doc *dv_doc_new(void);
		int32_t dv_doc_set(dv_doc *doc, const char *bytes, size_t len);
		int32_t dv_doc_splice(dv_doc *doc, int32_t first, int32_t old_count, const char *bytes, size_t len);
		int32_t dv_doc_line_count(const dv_doc *doc);
		void dv_doc_free(dv_doc *doc);
		int32_t dv_diff(const dv_doc *old_doc, dv_doc *new_doc, int32_t max_cost, int32_t word_max);
		const int32_t *dv_result(const dv_doc *new_doc);
		dv_bi *dv_bi_new(const char *tips, size_t len, int32_t count);
		int32_t dv_bi_targets(dv_bi *bi, const char *hex, size_t len, int32_t count);
		int32_t dv_bi_feed(dv_bi *bi, const char *bytes, size_t len);
		int32_t dv_bi_result(const dv_bi *bi, int32_t target, int32_t *out, int32_t cap);
		void dv_bi_free(dv_bi *bi);
	]])
	local okl, l = pcall(ffi.load, M.lib_path)
	if okl and l.dv_abi_version() == M.ABI then
		lib = l
	end
	return lib or nil, ffi
end

function M.loaded()
	return lib and true or false
end

return M
