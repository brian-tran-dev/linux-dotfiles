-- Macro slots: q record/stop, Q play, <C-q> switch slot, cq edit, yq yank, dq delete all,
-- <F9> breakpoint (mapped only while recording or playing).
-- Replaces the brian-tran-dev/nvim-recorder fork. Status line: require("macro_slots").recordingStatus()/displaySlots().
-- Source: pack-local/macro-slots (specs in pack-local/macro-slots/specs/index.md)
require("config.pack").add_local("macro-slots")

require("macro_slots").setup({
	slots = { "a", "b", "c" },
	lessNotifications = true,
	logLevel = vim.log.levels.INFO,
})
