-- diff-view's binding of the shared Kitty graphics transport (pack_local.kitty,
-- pack-local/core/specs/kitty.md) to its options: `connector_renderer` picks the
-- renderer for the connectors, `kitty_cell_px` the cell size when the terminal reports
-- none. Everything else (placeholders, transmit, detection state) is the shared module.
local core = require("pack_local.kitty")

local M = setmetatable({}, { __index = core })

local function options()
	return require("diff_view.config").options
end

local function forced_cells()
	return options().connector_renderer == "cells"
end

--- Renderer for the connectors: "kitty" or "cells" ("unknown"/"probing" draw cells).
function M.resolve()
	return core.resolve(options().connector_renderer)
end

--- status, reason, medium: the shared detection, unless the option forces cells.
function M.status()
	if forced_cells() then
		return "cells", 'connector_renderer = "cells"', core._st.medium
	end
	return core.status()
end

function M.cell_size()
	return core.cell_size(options().kitty_cell_px)
end

--- One line for :DiffViewInfo.
function M.describe()
	if forced_cells() then
		return 'connectors: block characters (connector_renderer = "cells")'
	end
	return core.describe("connectors")
end

return M
