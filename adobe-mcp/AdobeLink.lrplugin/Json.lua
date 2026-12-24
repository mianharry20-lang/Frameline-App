-- Small JSON encoder / decoder (enough for Adobe Link's commands and answers).
local M = {}

local function esc(s)
	return (s:gsub('[%c"\\]', function(c)
		local map = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
		return map[c] or string.format('\\u%04x', c:byte())
	end))
end

local function isArray(t)
	local n = 0
	for k in pairs(t) do
		if type(k) ~= 'number' then return false end
		n = n + 1
	end
	return n == #t
end

function M.encode(v)
	local t = type(v)
	if v == nil or v == M.null then return 'null'
	elseif t == 'boolean' then return tostring(v)
	elseif t == 'number' then
		if v ~= v or v == math.huge or v == -math.huge then return 'null' end
		if math.floor(v) == v and math.abs(v) < 1e15 then return string.format('%d', v) end
		return string.format('%.6g', v)
	elseif t == 'string' then return '"' .. esc(v) .. '"'
	elseif t == 'table' then
		local out = {}
		if next(v) == nil then return '[]' end
		if isArray(v) then
			for i = 1, #v do out[#out + 1] = M.encode(v[i]) end
			return '[' .. table.concat(out, ',') .. ']'
		end
		for k, x in pairs(v) do out[#out + 1] = '"' .. esc(tostring(k)) .. '":' .. M.encode(x) end
		return '{' .. table.concat(out, ',') .. '}'
	end
	return '"' .. esc(tostring(v)) .. '"'
end

M.null = setmetatable({}, { __tostring = function() return 'null' end })

function M.decode(s)
	local i = 1
	local function ws() i = s:find('[^ \t\r\n]', i) or (#s + 1) end
	local value
	local function str()
		i = i + 1
		local out = {}
		while true do
			local c = s:sub(i, i)
			if c == '' then error('unterminated string') end
			if c == '"' then i = i + 1; break end
			if c == '\\' then
				local n = s:sub(i + 1, i + 1)
				local map = { b = '\b', f = '\f', n = '\n', r = '\r', t = '\t', ['"'] = '"', ['\\'] = '\\', ['/'] = '/' }
				if n == 'u' then
					local code = tonumber(s:sub(i + 2, i + 5), 16) or 63
					if code < 128 then out[#out + 1] = string.char(code)
					elseif code < 2048 then out[#out + 1] = string.char(192 + math.floor(code / 64), 128 + code % 64)
					else out[#out + 1] = string.char(224 + math.floor(code / 4096), 128 + math.floor(code / 64) % 64, 128 + code % 64) end
					i = i + 6
				else
					out[#out + 1] = map[n] or n
					i = i + 2
				end
			else
				out[#out + 1] = c
				i = i + 1
			end
		end
		return table.concat(out)
	end
	function value()
		ws()
		local c = s:sub(i, i)
		if c == '{' then
			i = i + 1
			local t = {}
			ws()
			if s:sub(i, i) == '}' then i = i + 1; return t end
			while true do
				ws()
				local k = str()
				ws(); i = i + 1 -- :
				t[k] = value()
				ws()
				local d = s:sub(i, i); i = i + 1
				if d == '}' then return t end
			end
		elseif c == '[' then
			i = i + 1
			local t = {}
			ws()
			if s:sub(i, i) == ']' then i = i + 1; return t end
			while true do
				t[#t + 1] = value()
				ws()
				local d = s:sub(i, i); i = i + 1
				if d == ']' then return t end
			end
		elseif c == '"' then return str()
		elseif s:sub(i, i + 3) == 'true' then i = i + 4; return true
		elseif s:sub(i, i + 4) == 'false' then i = i + 5; return false
		elseif s:sub(i, i + 3) == 'null' then i = i + 4; return nil
		else
			local num = s:match('^-?%d+%.?%d*[eE]?[-+]?%d*', i)
			if not num or num == '' then error('bad JSON at ' .. i) end
			i = i + #num
			return tonumber(num)
		end
	end
	return value()
end

return M
