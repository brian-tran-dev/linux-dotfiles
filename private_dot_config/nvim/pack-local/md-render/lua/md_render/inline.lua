-- Inline markdown conceal analysis (pure Lua twin of rust/src/inline.rs).
--
-- Mirrors what Neovim hides with the markdown_inline highlights query and
-- conceallevel >= 2: code span / emphasis / strikethrough delimiters, link
-- brackets + destinations, and a few HTML entities (shown as one char).
-- Backslashes are NOT concealed (the query does not conceal them).
local byte, sub = string.byte, string.sub
local width = require("md_render.width").width

local M = {}

local ENTITIES = {
	["&nbsp;"] = " ",
	["&lt;"] = "<",
	["&gt;"] = ">",
	["&amp;"] = "&",
	["&quot;"] = '"',
	["&ensp;"] = " ",
	["&emsp;"] = " ",
}

local function is_punct(b)
	return b ~= nil and ((b >= 33 and b <= 47) or (b >= 58 and b <= 64) or (b >= 91 and b <= 96) or (b >= 123 and b <= 126))
end

local function is_space(b)
	return b == nil or b == 32 or b == 9 or b == 10 or b == 11 or b == 12 or b == 13
end

local function is_alpha(b)
	return b ~= nil and ((b >= 65 and b <= 90) or (b >= 97 and b <= 122))
end

local function is_alnum(b)
	return is_alpha(b) or (b ~= nil and b >= 48 and b <= 57)
end

--- Match an autolink starting at i ('<'); returns end index or nil.
local function autolink(s, i, n)
	-- URI: <scheme:...> scheme = [A-Za-z][A-Za-z0-9+.-]{1,31}
	local j = i + 1
	if is_alpha(byte(s, j)) then
		local k = j + 1
		while k <= n do
			local b = byte(s, k)
			if is_alnum(b) or b == 43 or b == 46 or b == 45 then
				k = k + 1
			else
				break
			end
		end
		local slen = k - j
		if slen >= 2 and slen <= 32 and byte(s, k) == 58 then
			k = k + 1
			while k <= n do
				local b = byte(s, k)
				if b == 62 then
					return k
				elseif b <= 32 or b == 60 then
					break
				end
				k = k + 1
			end
		end
	end
	-- email: <local@domain>
	local k = i + 1
	local saw_local = false
	while k <= n do
		local b = byte(s, k)
		if is_alnum(b) or (b ~= nil and sub(s, k, k):find("^[%.!#%$%%&'%*%+/=%?%^_`{|}~%-]$")) then
			saw_local = true
			k = k + 1
		else
			break
		end
	end
	if not saw_local or byte(s, k) ~= 64 then
		return nil
	end
	k = k + 1
	local saw_domain = false
	while k <= n do
		local b = byte(s, k)
		if is_alnum(b) or b == 45 or b == 46 then
			saw_domain = true
			k = k + 1
		elseif b == 62 and saw_domain then
			return k
		else
			return nil
		end
	end
	return nil
end

--- Parse "(dest "title")" starting at p (the '('). Returns end index (')'),
--- and the byte ranges to hide: '(' , dest range (may be empty), ')'.
local function inline_link(s, p, n)
	if byte(s, p) ~= 40 then
		return nil
	end
	local q = p + 1
	while q <= n and (byte(s, q) == 32 or byte(s, q) == 9) do
		q = q + 1
	end
	local ds, de
	if byte(s, q) == 60 then
		local k = q + 1
		while true do
			local b = byte(s, k)
			if b == nil or b == 60 or b == 10 then
				return nil
			elseif b == 92 and is_punct(byte(s, k + 1)) then
				k = k + 2
			elseif b == 62 then
				break
			else
				k = k + 1
			end
		end
		ds, de = q, k
		q = k + 1
	else
		local depth, k = 0, q
		while k <= n do
			local b = byte(s, k)
			if b == 92 and is_punct(byte(s, k + 1)) then
				k = k + 2
			elseif b == 40 then
				depth = depth + 1
				if depth > 32 then
					return nil
				end
				k = k + 1
			elseif b == 41 then
				if depth == 0 then
					break
				end
				depth = depth - 1
				k = k + 1
			elseif b <= 32 then
				break
			else
				k = k + 1
			end
		end
		if depth ~= 0 then
			return nil
		end
		ds, de = q, k - 1
		q = k
	end
	local ws = q
	while q <= n and (byte(s, q) == 32 or byte(s, q) == 9) do
		q = q + 1
	end
	local b = byte(s, q)
	if q > ws and (b == 34 or b == 39 or b == 40) then
		local closer = (b == 40) and 41 or b
		local k = q + 1
		while true do
			local c = byte(s, k)
			if c == nil then
				return nil
			elseif c == 92 and is_punct(byte(s, k + 1)) then
				k = k + 2
			elseif c == closer then
				break
			elseif b == 40 and c == 40 then
				return nil
			else
				k = k + 1
			end
		end
		q = k + 1
		while q <= n and (byte(s, q) == 32 or byte(s, q) == 9) do
			q = q + 1
		end
	end
	if byte(s, q) ~= 41 then
		return nil
	end
	return q, ds, de
end

--- Analyze an inline string.
--- Returns hide (table byte->true), repl (byte->replacement char), links {pos, type}.
--- Link types: 1 link (inline/reference), 2 image, 3 shortcut link.
function M.analyze(s)
	local n = #s
	local hide, repl = {}, {}
	local delims = {} -- { ch, pos, len, orig, open, close }
	local brackets = {} -- stack { pos, image, active, bottom }
	local links = {}

	local function hide_range(a, b)
		for k = a, b do
			hide[k] = true
		end
	end

	local function process_emphasis(bottom)
		local openers_bottom = {}
		local cur = bottom + 1
		while cur <= #delims do
			local d = delims[cur]
			if d.len > 0 and d.close then
				local key = d.ch * 8 + (d.orig % 3) * 2 + (d.open and 1 or 0)
				local lb = math.max(bottom, openers_bottom[key] or bottom)
				local found
				local k = cur - 1
				while k > lb do
					local o = delims[k]
					if o.ch == d.ch and o.open and o.len > 0 then
						-- tree-sitter-markdown does not apply CommonMark's "rule of 3".
						do
							found = k
							break
						end
					end
					k = k - 1
				end
				if found then
					local o = delims[found]
					local use = (o.len >= 2 and d.len >= 2) and 2 or 1
					hide_range(o.pos + o.len - use, o.pos + o.len - 1)
					hide_range(d.pos, d.pos + use - 1)
					o.len = o.len - use
					d.len = d.len - use
					d.pos = d.pos + use
					for m = found + 1, cur - 1 do
						delims[m].len = 0
					end
					if d.len == 0 then
						cur = cur + 1
					end
				else
					openers_bottom[key] = cur - 1
					if not d.open then
						d.len = 0
					end
					cur = cur + 1
				end
			else
				cur = cur + 1
			end
		end
		for k = #delims, bottom + 1, -1 do
			delims[k] = nil
		end
	end

	local function link_found(opener, typ)
		links[#links + 1] = { opener.pos, typ }
		hide[opener.pos] = true
		if opener.image then
			hide[opener.pos + 1] = true
		end
		process_emphasis(opener.bottom)
		brackets[#brackets] = nil
		if not opener.image then
			for _, br in ipairs(brackets) do
				if not br.image then
					br.active = false
				end
			end
		end
	end

	local i = 1
	while i <= n do
		local b = byte(s, i)
		if b == 92 and is_punct(byte(s, i + 1)) then
			i = i + 2
		elseif b == 96 then
			local r = 1
			while byte(s, i + r) == 96 do
				r = r + 1
			end
			local k = i + r
			local found
			while k <= n do
				if byte(s, k) == 96 then
					local rr = 1
					while byte(s, k + rr) == 96 do
						rr = rr + 1
					end
					if rr == r then
						found = k
						break
					end
					k = k + rr
				else
					k = k + 1
				end
			end
			if found then
				hide_range(i, i + r - 1)
				hide_range(found, found + r - 1)
				i = found + r
			else
				i = i + r
			end
		elseif b == 38 then
			local m = s:match("^&[%w#]+;", i)
			if m then
				local rep = ENTITIES[m]
				if rep then
					repl[i] = rep
					hide_range(i + 1, i + #m - 1)
				end
				i = i + #m
			else
				i = i + 1
			end
		elseif b == 60 then
			local e = autolink(s, i, n)
			i = e and (e + 1) or (i + 1)
		elseif b == 42 or b == 95 or b == 126 then
			local r = 1
			while byte(s, i + r) == b do
				r = r + 1
			end
			do
				local prev, nxt = byte(s, i - 1), byte(s, i + r)
				local left = not is_space(nxt) and (not is_punct(nxt) or is_space(prev) or is_punct(prev))
				local right = not is_space(prev) and (not is_punct(prev) or is_space(nxt) or is_punct(nxt))
				local open, close
				if b == 95 then
					open = left and (not right or is_punct(prev))
					close = right and (not left or is_punct(nxt))
				else
					open, close = left, right
				end
				delims[#delims + 1] = { ch = b, pos = i, len = r, orig = r, open = open, close = close }
			end
			i = i + r
		elseif b == 33 and byte(s, i + 1) == 91 then
			brackets[#brackets + 1] = { pos = i, image = true, active = true, bottom = #delims }
			i = i + 2
		elseif b == 91 then
			brackets[#brackets + 1] = { pos = i, image = false, active = true, bottom = #delims }
			i = i + 1
		elseif b == 93 then
			local opener = brackets[#brackets]
			if not opener then
				i = i + 1
			elseif not opener.active then
				brackets[#brackets] = nil
				i = i + 1
			else
				local q, ds, de = inline_link(s, i + 1, n)
				if q then
					hide[i] = true
					hide[i + 1] = true
					if de >= ds then
						hide_range(ds, de)
					end
					hide[q] = true
					link_found(opener, opener.image and 2 or 1)
					i = q + 1
				elseif byte(s, i + 1) == 91 then
					-- reference link: [text][label] or collapsed [text][]
					local k = i + 2
					local ok = false
					while k <= n do
						local c = byte(s, k)
						if c == 92 and is_punct(byte(s, k + 1)) then
							k = k + 2
						elseif c == 91 then
							break
						elseif c == 93 then
							ok = true
							break
						else
							k = k + 1
						end
					end
					local label = ok and sub(s, i + 2, k - 1) or nil
					if label and (label == "" or label:find("%S")) then
						hide_range(i, k)
						link_found(opener, opener.image and 2 or 1)
						i = k + 1
					else
						hide[i] = true
						link_found(opener, 3)
						i = i + 1
					end
				elseif i > opener.pos + (opener.image and 2 or 1) then
					hide[i] = true
					link_found(opener, 3)
					i = i + 1
				else
					brackets[#brackets] = nil
					i = i + 1
				end
			end
		else
			i = i + 1
		end
	end
	process_emphasis(0)
	table.sort(links, function(a, b)
		return a[1] < b[1]
	end)
	return hide, repl, links
end

--- Visible text for a conceal mode. mode 0: raw, 1: each hidden run -> one space, 2: hidden.
function M.visible(s, mode, hide, repl)
	if mode == 0 then
		return s
	end
	local out, run = {}, false
	for k = 1, #s do
		if repl[k] then
			out[#out + 1] = repl[k]
			run = false
		elseif hide[k] then
			if mode == 1 and not run then
				out[#out + 1] = " "
			end
			run = true
		else
			out[#out + 1] = sub(s, k, k)
			run = false
		end
	end
	return table.concat(out)
end

--- Concealed display width of s.
function M.width(s, mode)
	if mode == 0 then
		return width(s)
	end
	local hide, repl = M.analyze(s)
	return width(M.visible(s, mode, hide, repl))
end

return M
