-- Ground truth: display width of an inline markdown string as Neovim renders it
-- with treesitter highlighting and conceallevel=2 (markdown_inline highlights.scm).
local M = {}
local query
function M.width(text)
  query = query or vim.treesitter.query.get("markdown_inline", "highlights")
  local parser = vim.treesitter.get_string_parser(text, "markdown_inline")
  local tree = parser:parse()[1]
  local hidden = {} -- byte index (1-based) -> replacement string or ""
  for id, node, metadata in query:iter_captures(tree:root(), text, 0, -1) do
    local conceal = metadata.conceal or (metadata[id] and metadata[id].conceal)
    if conceal ~= nil then
      local _, sc, _, ec = node:range()
      for b = sc + 1, ec do
        if hidden[b] == nil then hidden[b] = (b == sc + 1) and conceal or "" end
      end
    end
  end
  local out = {}
  local i = 1
  while i <= #text do
    local h = hidden[i]
    if h ~= nil then
      out[#out + 1] = h
      i = i + 1
    else
      out[#out + 1] = text:sub(i, i)
      i = i + 1
    end
  end
  return vim.fn.strdisplaywidth(table.concat(out)), table.concat(out)
end
return M
