-- CustomMapLabels P1a -- Strict Pure-Lua JSON Codec (Dual-Runtime: Kahlua2 UTF-16 & Lua 5.1 UTF-8)
-- Strictly pure ASCII source code. Zero loadstring / dynamic code execution.

local Json = {}

Json.DEFAULT_MAX_DEPTH = 32
Json.DEFAULT_MAX_LENGTH = 1048576 -- 1 MiB / 1M code units

local HUGE = math.huge or (1 / 0)
local MAX_SAFE_INTEGER = 9007199254740991 -- 2^53 - 1

-- Runtime detection:
-- In PZ's Kahlua2 StringLib, string.char / string.byte / #str operate on Java UTF-16 char units.
-- In standard Lua 5.1, string.char only accepts 0..255 bytes and throws for 0x4E2D.
local IS_UTF16_STRING = false
do
    local ok, ch = pcall(string.char, 0x4E2D)
    if ok and type(ch) == "string" and #ch == 1 and string.byte(ch, 1) == 0x4E2D then
        IS_UTF16_STRING = true
    end
end

Json.IS_UTF16_STRING = IS_UTF16_STRING

-- Sentinel for JSON null (prevents Lua table holes)
local NULL_MT = {
    __tostring = function()
        return "null"
    end,
}
Json.null = setmetatable({ __cml_json_null = true }, NULL_MT)

local ARRAY_MT = { __cml_json_type = "array" }
local OBJECT_MT = { __cml_json_type = "object" }

function Json.isNull(v)
    return v == Json.null
end

function Json.array(tbl)
    local t = tbl or {}
    return setmetatable(t, ARRAY_MT)
end

function Json.object(tbl)
    local t = tbl or {}
    return setmetatable(t, OBJECT_MT)
end

function Json.getContainerType(tbl)
    if type(tbl) ~= "table" then
        return nil
    end
    local mt = getmetatable(tbl)
    if mt == ARRAY_MT or (type(mt) == "table" and mt.__cml_json_type == "array") then
        return "array"
    end
    if mt == OBJECT_MT or (type(mt) == "table" and mt.__cml_json_type == "object") then
        return "object"
    end
    return nil
end

local function isFiniteNumber(n)
    return type(n) == "number" and n == n and n ~= HUGE and n ~= -HUGE
end

local function encodeCodePointLua51(cp)
    if cp <= 0x7F then
        return string.char(cp)
    elseif cp <= 0x7FF then
        local b1 = 0xC0 + math.floor(cp / 0x40)
        local b2 = 0x80 + (cp % 0x40)
        return string.char(b1, b2)
    elseif cp <= 0xFFFF then
        local b1 = 0xE0 + math.floor(cp / 0x1000)
        local b2 = 0x80 + (math.floor(cp / 0x40) % 0x40)
        local b3 = 0x80 + (cp % 0x40)
        return string.char(b1, b2, b3)
    elseif cp <= 0x10FFFF then
        local b1 = 0xF0 + math.floor(cp / 0x40000)
        local b2 = 0x80 + (math.floor(cp / 0x1000) % 0x40)
        local b3 = 0x80 + (math.floor(cp / 0x40) % 0x40)
        local b4 = 0x80 + (cp % 0x40)
        return string.char(b1, b2, b3, b4)
    end
    return nil
end

local function decodeUnicodeEscape(code1, code2)
    if IS_UTF16_STRING then
        if code2 then
            return string.char(code1, code2)
        end
        return string.char(code1)
    else
        if code2 then
            local cp = 0x10000 + (code1 - 0xD800) * 0x400 + (code2 - 0xDC00)
            return encodeCodePointLua51(cp)
        end
        return encodeCodePointLua51(code1)
    end
end

local ESCAPE_MAP = {
    [34] = '"',   -- \"
    [92] = "\\",  -- \\
    [47] = "/",   -- \/
    [98] = "\b",  -- \b
    [102] = "\f", -- \f
    [110] = "\n", -- \n
    [114] = "\r", -- \r
    [116] = "\t", -- \t
}

local function parseHex4(str, pos)
    local hex = string.sub(str, pos, pos + 3)
    if #hex ~= 4 then
        return nil
    end
    if not string.find(hex, "^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$") then
        return nil
    end
    return tonumber(hex, 16)
end

-- =========================================================================
-- Decoder
-- =========================================================================

function Json.decode(text, opts)
    if type(text) ~= "string" then
        return nil, "JSON input must be a string"
    end

    opts = opts or {}
    local maxDepth = opts.maxDepth or Json.DEFAULT_MAX_DEPTH
    local maxLength = opts.maxLength or Json.DEFAULT_MAX_LENGTH

    local len = #text
    if len == 0 then
        return nil, "JSON input is empty"
    end
    if len > maxLength then
        return nil, "JSON input exceeds max length (" .. tostring(len) .. " > " .. tostring(maxLength) .. ")"
    end

    local pos = 1

    -- Strip leading BOM (UTF-16 U+FEFF in Kahlua2, or UTF-8 EF BB BF in Lua 5.1)
    if IS_UTF16_STRING then
        if string.byte(text, 1) == 0xFEFF then
            pos = 2
        end
    else
        if len >= 3
            and string.byte(text, 1) == 0xEF
            and string.byte(text, 2) == 0xBB
            and string.byte(text, 3) == 0xBF
        then
            pos = 4
        end
    end

    -- B42 logs even caught Lua errors to the red error counter. Invalid
    -- clipboard data is expected input. Keep its first diagnostic local to
    -- this call. JSON null has its own sentinel, so only nil means failure.
    local parseError
    local function fail(msg, atPos)
        parseError = "at pos " .. tostring(atPos or pos) .. ": " .. msg
        return nil
    end

    local function skipWhitespace()
        while pos <= len do
            local b = string.byte(text, pos)
            if b == 32 or b == 9 or b == 10 or b == 13 then
                pos = pos + 1
            else
                return b
            end
        end
        return nil
    end

    local parseValue

    local function parseString()
        -- Opening quote already verified at pos
        pos = pos + 1
        local chunks
        local chunkCount = 0
        local chunkStart = pos

        while pos <= len do
            local b = string.byte(text, pos)
            if b == 34 then -- '"'
                if not chunks then
                    pos = pos + 1
                    return string.sub(text, chunkStart, pos - 2)
                end
                if pos > chunkStart then
                    chunkCount = chunkCount + 1
                    chunks[chunkCount] = string.sub(text, chunkStart, pos - 1)
                end
                pos = pos + 1
                if chunkCount == 1 then
                    return chunks[1]
                else
                    return table.concat(chunks)
                end
            elseif b == 92 then -- '\'
                chunks = chunks or {}
                if pos > chunkStart then
                    chunkCount = chunkCount + 1
                    chunks[chunkCount] = string.sub(text, chunkStart, pos - 1)
                end
                pos = pos + 1
                if pos > len then
                    return fail("unterminated escape sequence", pos)
                end
                local esc = string.byte(text, pos)
                local mapped = ESCAPE_MAP[esc]
                if mapped then
                    chunkCount = chunkCount + 1
                    chunks[chunkCount] = mapped
                    pos = pos + 1
                elseif esc == 117 then -- 'u'
                    local code1 = parseHex4(text, pos + 1)
                    if not code1 then
                        return fail("invalid unicode escape sequence", pos)
                    end
                    pos = pos + 5
                    if code1 >= 0xDC00 and code1 <= 0xDFFF then
                        return fail("unpaired low surrogate in unicode escape", pos - 6)
                    elseif code1 >= 0xD800 and code1 <= 0xDBFF then
                        if pos + 5 > len
                            or string.byte(text, pos) ~= 92
                            or string.byte(text, pos + 1) ~= 117
                        then
                            return fail("unpaired high surrogate in unicode escape", pos - 6)
                        end
                        local code2 = parseHex4(text, pos + 2)
                        if not code2 or code2 < 0xDC00 or code2 > 0xDFFF then
                            return fail("invalid low surrogate after high surrogate", pos)
                        end
                        pos = pos + 6
                        local decoded = decodeUnicodeEscape(code1, code2)
                        if not decoded then
                            return fail("failed to encode surrogate pair", pos)
                        end
                        chunkCount = chunkCount + 1
                        chunks[chunkCount] = decoded
                    else
                        local decoded = decodeUnicodeEscape(code1, nil)
                        if not decoded then
                            return fail("failed to encode unicode scalar", pos)
                        end
                        chunkCount = chunkCount + 1
                        chunks[chunkCount] = decoded
                    end
                else
                    return fail("invalid escape character", pos)
                end
                chunkStart = pos
            elseif b < 0x20 then
                return fail("unescaped control character in string", pos)
            elseif IS_UTF16_STRING then
                if b >= 0xD800 and b <= 0xDBFF then
                    if pos + 1 > len then
                        return fail("unpaired raw high surrogate in string", pos)
                    end
                    local b2 = string.byte(text, pos + 1)
                    if not b2 or b2 < 0xDC00 or b2 > 0xDFFF then
                        return fail("unpaired raw high surrogate in string", pos)
                    end
                    pos = pos + 2
                elseif b >= 0xDC00 and b <= 0xDFFF then
                    return fail("unpaired raw low surrogate in string", pos)
                else
                    pos = pos + 1
                end
            elseif b >= 0x80 then
                -- Validate raw UTF-8 byte sequence in Lua 5.1 runtime
                if b >= 0xC2 and b <= 0xDF then
                    local b2 = string.byte(text, pos + 1)
                    if not b2 or b2 < 0x80 or b2 > 0xBF then
                        return fail("invalid raw UTF-8 2-byte sequence", pos)
                    end
                    pos = pos + 2
                elseif b >= 0xE0 and b <= 0xEF then
                    local b2 = string.byte(text, pos + 1)
                    local b3 = string.byte(text, pos + 2)
                    if not b2 or not b3 or b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then
                        return fail("invalid raw UTF-8 3-byte sequence", pos)
                    end
                    if b == 0xE0 and b2 < 0xA0 then
                        return fail("overlong raw UTF-8 3-byte sequence", pos)
                    end
                    if b == 0xED and b2 >= 0xA0 then
                        return fail("surrogate code point in raw UTF-8 string", pos)
                    end
                    pos = pos + 3
                elseif b >= 0xF0 and b <= 0xF4 then
                    local b2 = string.byte(text, pos + 1)
                    local b3 = string.byte(text, pos + 2)
                    local b4 = string.byte(text, pos + 3)
                    if not b2 or not b3 or not b4
                        or b2 < 0x80 or b2 > 0xBF
                        or b3 < 0x80 or b3 > 0xBF
                        or b4 < 0x80 or b4 > 0xBF
                    then
                        return fail("invalid raw UTF-8 4-byte sequence", pos)
                    end
                    if (b == 0xF0 and b2 < 0x90) or (b == 0xF4 and b2 > 0x8F) then
                        return fail("out-of-range raw UTF-8 4-byte sequence", pos)
                    end
                    pos = pos + 4
                else
                    return fail("invalid raw UTF-8 lead byte", pos)
                end
            else
                pos = pos + 1
            end
        end

        return fail("unterminated string", pos)
    end

    local function parseNumber(b)
        local startPos = pos

        -- Optional minus
        if b == 45 then -- '-'
            pos = pos + 1
            if pos > len then
                return fail("invalid number", startPos)
            end
            b = string.byte(text, pos)
        end

        -- Integer part
        if b == 48 then -- '0'
            pos = pos + 1
            if pos <= len then
                local nextB = string.byte(text, pos)
                if nextB >= 48 and nextB <= 57 then
                    return fail("leading zero in number", startPos)
                end
            end
        elseif b >= 49 and b <= 57 then -- '1'..'9'
            pos = pos + 1
            while pos <= len do
                local nb = string.byte(text, pos)
                if nb >= 48 and nb <= 57 then
                    pos = pos + 1
                else
                    break
                end
            end
        else
            return fail("invalid number", startPos)
        end

        local hasFraction = false
        local hasExponent = false

        -- Fractional part
        if pos <= len and string.byte(text, pos) == 46 then -- '.'
            hasFraction = true
            pos = pos + 1
            if pos > len then
                return fail("incomplete fractional number", startPos)
            end
            local fb = string.byte(text, pos)
            if fb < 48 or fb > 57 then
                return fail("expected digit after decimal point", pos)
            end
            pos = pos + 1
            while pos <= len do
                local nb = string.byte(text, pos)
                if nb >= 48 and nb <= 57 then
                    pos = pos + 1
                else
                    break
                end
            end
        end

        -- Exponent part
        if pos <= len then
            local eb = string.byte(text, pos)
            if eb == 101 or eb == 69 then -- 'e' or 'E'
                hasExponent = true
                pos = pos + 1
                if pos <= len then
                    local sb = string.byte(text, pos)
                    if sb == 43 or sb == 45 then -- '+' or '-'
                        pos = pos + 1
                    end
                end
                if pos > len then
                    return fail("incomplete exponent in number", startPos)
                end
                local db = string.byte(text, pos)
                if db < 48 or db > 57 then
                    return fail("expected digit in exponent", pos)
                end
                pos = pos + 1
                while pos <= len do
                    local nb = string.byte(text, pos)
                    if nb >= 48 and nb <= 57 then
                        pos = pos + 1
                    else
                        break
                    end
                end
            end
        end

        local rawNum = string.sub(text, startPos, pos - 1)
        local num = tonumber(rawNum)
        if not isFiniteNumber(num) then
            return fail("number overflow or non-finite value: " .. rawNum, startPos)
        end
        if not hasFraction and not hasExponent and math.abs(num) > MAX_SAFE_INTEGER then
            return fail("integer exceeds safe IEEE-754 exact range (use string for IDs): " .. rawNum, startPos)
        end
        return num
    end

    local function parseArray(depth)
        if depth > maxDepth then
            return fail("max nesting depth exceeded (" .. tostring(maxDepth) .. ")", pos)
        end
        pos = pos + 1 -- skip '['
        local arr = Json.array({})
        local count = 0

        local first = skipWhitespace()
        if first == 93 then -- ']'
            pos = pos + 1
            return arr
        end

        while true do
            if pos > len then
                return fail("unterminated array", pos)
            end
            local val = parseValue(depth, first)
            if val == nil then return nil end
            count = count + 1
            arr[count] = val

            local sep = skipWhitespace()
            if not sep then
                return fail("unterminated array", pos)
            end
            if sep == 44 then -- ','
                pos = pos + 1
                first = skipWhitespace()
                if first == 93 then
                    return fail("trailing comma in array", pos)
                end
            elseif sep == 93 then -- ']'
                pos = pos + 1
                return arr
            else
                return fail("expected ',' or ']' in array", pos)
            end
        end
    end

    local function parseObject(depth)
        if depth > maxDepth then
            return fail("max nesting depth exceeded (" .. tostring(maxDepth) .. ")", pos)
        end
        pos = pos + 1 -- skip '{'
        local obj = Json.object({})

        local first = skipWhitespace()
        if first == 125 then -- '}'
            pos = pos + 1
            return obj
        end

        while true do
            if pos > len then
                return fail("unterminated object", pos)
            end
            if first ~= 34 then
                return fail("expected string key in object", pos)
            end
            local keyPos = pos
            local key = parseString()
            if key == nil then return nil end
            if obj[key] ~= nil then
                return fail("duplicate object key '" .. key .. "'", keyPos)
            end

            if skipWhitespace() ~= 58 then -- ':'
                return fail("expected ':' after object key", pos)
            end
            pos = pos + 1

            local val = parseValue(depth)
            if val == nil then return nil end
            obj[key] = val

            local sep = skipWhitespace()
            if not sep then
                return fail("unterminated object", pos)
            end
            if sep == 44 then -- ','
                pos = pos + 1
                first = skipWhitespace()
                if first == 125 then
                    return fail("trailing comma in object", pos)
                end
            elseif sep == 125 then -- '}'
                pos = pos + 1
                return obj
            else
                return fail("expected ',' or '}' in object", pos)
            end
        end
    end

    parseValue = function(depth, first)
        local b = first or skipWhitespace()
        if not b then
            return fail("unexpected end of JSON input", pos)
        end
        if b == 34 then -- '"'
            return parseString()
        elseif b == 123 then -- '{'
            return parseObject(depth + 1)
        elseif b == 91 then -- '['
            return parseArray(depth + 1)
        elseif b == 116 then -- 't'
            if string.sub(text, pos, pos + 3) == "true" then
                pos = pos + 4
                return true
            end
            return fail("invalid literal", pos)
        elseif b == 102 then -- 'f'
            if string.sub(text, pos, pos + 4) == "false" then
                pos = pos + 5
                return false
            end
            return fail("invalid literal", pos)
        elseif b == 110 then -- 'n'
            if string.sub(text, pos, pos + 3) == "null" then
                pos = pos + 4
                return Json.null
            end
            return fail("invalid literal", pos)
        elseif b == 45 or (b >= 48 and b <= 57) then
            return parseNumber(b)
        else
            return fail("unexpected token", pos)
        end
    end

    local ok, result = pcall(function()
        local val = parseValue(0)
        if val == nil then return nil end
        skipWhitespace()
        if pos <= len then
            return fail("unexpected trailing data after JSON value", pos)
        end
        return val
    end)

    if not ok then return nil, tostring(result) end
    return result, parseError
end

-- =========================================================================
-- Encoder
-- =========================================================================

local ENCODE_ESCAPES = {
    [34] = '\\"',
    [92] = "\\\\",
    [8] = "\\b",
    [12] = "\\f",
    [10] = "\\n",
    [13] = "\\r",
    [9] = "\\t",
}

local function validateRawUnicodeString(str)
    local len = #str
    local i = 1
    local needsEscape = false
    if IS_UTF16_STRING then
        while i <= len do
            local b = string.byte(str, i)
            if b < 0x20 or b == 34 or b == 92 then needsEscape = true end
            if b >= 0xD800 and b <= 0xDBFF then
                if i + 1 > len then
                    return false, "unpaired high surrogate in string"
                end
                local b2 = string.byte(str, i + 1)
                if not b2 or b2 < 0xDC00 or b2 > 0xDFFF then
                    return false, "unpaired high surrogate in string"
                end
                i = i + 2
            elseif b >= 0xDC00 and b <= 0xDFFF then
                return false, "unpaired low surrogate in string"
            else
                i = i + 1
            end
        end
    else
        while i <= len do
            local b = string.byte(str, i)
            if b < 0x20 or b == 34 or b == 92 then needsEscape = true end
            if b < 0x80 then
                i = i + 1
            elseif b >= 0xC2 and b <= 0xDF then
                local b2 = string.byte(str, i + 1)
                if not b2 or b2 < 0x80 or b2 > 0xBF then
                    return false, "invalid UTF-8 2-byte sequence in string"
                end
                i = i + 2
            elseif b >= 0xE0 and b <= 0xEF then
                local b2 = string.byte(str, i + 1)
                local b3 = string.byte(str, i + 2)
                if not b2 or not b3 or b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then
                    return false, "invalid UTF-8 3-byte sequence in string"
                end
                if b == 0xE0 and b2 < 0xA0 then
                    return false, "overlong UTF-8 3-byte sequence in string"
                end
                if b == 0xED and b2 >= 0xA0 then
                    return false, "surrogate code point in UTF-8 string"
                end
                i = i + 3
            elseif b >= 0xF0 and b <= 0xF4 then
                local b2 = string.byte(str, i + 1)
                local b3 = string.byte(str, i + 2)
                local b4 = string.byte(str, i + 3)
                if not b2 or not b3 or not b4
                    or b2 < 0x80 or b2 > 0xBF
                    or b3 < 0x80 or b3 > 0xBF
                    or b4 < 0x80 or b4 > 0xBF
                then
                    return false, "invalid UTF-8 4-byte sequence in string"
                end
                if (b == 0xF0 and b2 < 0x90) or (b == 0xF4 and b2 > 0x8F) then
                    return false, "out-of-range UTF-8 4-byte sequence in string"
                end
                i = i + 4
            else
                return false, "invalid UTF-8 lead byte in string"
            end
        end
    end
    return true, nil, needsEscape
end

local function encodeString(str)
    local okUni, uniErr, needsEscape = validateRawUnicodeString(str)
    if not okUni then
        return nil, uniErr
    end
    if not needsEscape then return '"' .. str .. '"', nil end
    local len = #str
    local out = { '"' }
    local outCount = 1
    local chunkStart = 1

    for i = 1, len do
        local b = string.byte(str, i)
        local esc = ENCODE_ESCAPES[b]
        if esc or b < 0x20 then
            if i > chunkStart then
                outCount = outCount + 1
                out[outCount] = string.sub(str, chunkStart, i - 1)
            end
            outCount = outCount + 1
            if esc then
                out[outCount] = esc
            else
                out[outCount] = string.format("\\u%04x", b)
            end
            chunkStart = i + 1
        end
    end

    if chunkStart <= len then
        outCount = outCount + 1
        out[outCount] = string.sub(str, chunkStart, len)
    end
    outCount = outCount + 1
    out[outCount] = '"'
    return table.concat(out), nil
end

local function isValidJsonNumberText(s)
    if type(s) ~= "string" then
        return false
    end
    local rest = s
    if rest:sub(1, 1) == "-" then
        rest = rest:sub(2)
    end
    -- Split optional exponent
    local mantissa, exp = rest:match("^([^eE]+)[eE](.+)$")
    if not mantissa then
        mantissa = rest
    else
        if not exp:find("^[+-]?[0-9]+$") then
            return false
        end
    end
    local intPart, fracPart = mantissa:match("^([^%.]+)%.(.+)$")
    if intPart then
        if not fracPart:find("^[0-9]+$") then
            return false
        end
    else
        intPart = mantissa
    end
    if intPart == "0" then
        return true
    end
    return intPart:find("^[1-9][0-9]*$") ~= nil
end

local function tryExactNumberFormat(n, candidate)
    if type(candidate) ~= "string" then
        return nil
    end
    local s = candidate:gsub(",", ".")
    if isValidJsonNumberText(s) and tonumber(s) == n then
        return s
    end
    return nil
end

local function encodeNumber(n)
    if not isFiniteNumber(n) then
        return nil, "cannot encode non-finite number (NaN or Infinity)"
    end
    if n == 0 then
        return "0", nil
    end

    -- Reject integers beyond IEEE-754 exact safe integer range (cannot guarantee integer fidelity)
    if math.floor(n) == n and math.abs(n) > MAX_SAFE_INTEGER then
        return nil, "integer exceeds safe IEEE-754 exact range (use string for IDs): " .. tostring(n)
    end

    -- 1. Try tostring(n) first: in Kahlua2 this uses Java Double.toString() (exact IEEE-754 round-trip!)
    local raw = tostring(n)
    if type(raw) == "string" then
        -- Plain nonzero integers already satisfy the JSON grammar.
        if raw:find("^-?[1-9][0-9]*$") and tonumber(raw) == n then
            return raw, nil
        end
        -- Clean trailing ".0" on exact integers (e.g. 10760.0 -> 10760)
        local stripped = raw:match("^(-?[0-9]+)%.0$")
        if stripped then
            local okInt = tryExactNumberFormat(n, stripped)
            if okInt then
                return okInt, nil
            end
        end
        local okRaw = tryExactNumberFormat(n, raw)
        if okRaw then
            return okRaw, nil
        end
    end

    -- 2. Fallback for standard Lua 5.1 where tostring uses %.14g
    local g17 = tryExactNumberFormat(n, string.format("%.17g", n))
    if g17 then
        return g17, nil
    end

    if math.floor(n) == n then
        local f0 = tryExactNumberFormat(n, string.format("%.0f", n))
        if f0 then
            return f0, nil
        end
    end

    return nil, "number cannot be encoded with exact round-trip precision: " .. tostring(n)
end

local function classifyTable(tbl)
    local explicit = Json.getContainerType(tbl)
    local strCount = 0
    local intCount = 0
    local maxInt = 0

    for k, _ in pairs(tbl) do
        local kt = type(k)
        if kt == "number" then
            if not isFiniteNumber(k) or k < 1 or math.floor(k) ~= k then
                return nil, "table contains invalid numeric key: " .. tostring(k)
            end
            intCount = intCount + 1
            if k > maxInt then
                maxInt = k
            end
        elseif kt == "string" then
            strCount = strCount + 1
        else
            return nil, "table contains unsupported key type: " .. kt
        end
    end

    if strCount > 0 and intCount > 0 then
        return nil, "table mixes array indices and string keys"
    end

    if explicit == "array" then
        if strCount > 0 then
            return nil, "explicit JSON array contains string keys"
        end
        if maxInt ~= intCount then
            return nil, "sparse array is not allowed in JSON (max index " .. tostring(maxInt) .. ", count " .. tostring(intCount) .. ")"
        end
        return "array", intCount
    end

    if explicit == "object" then
        if intCount > 0 then
            return nil, "explicit JSON object contains numeric keys"
        end
        return "object", strCount
    end

    -- Unmarked table
    if intCount == 0 and strCount == 0 then
        return "object", 0
    end
    if intCount > 0 then
        if maxInt ~= intCount then
            return nil, "sparse array is not allowed in JSON (max index " .. tostring(maxInt) .. ", count " .. tostring(intCount) .. ")"
        end
        return "array", intCount
    end
    return "object", strCount
end

-- B42's table.sort can exhaust the Kahlua stack on large dictionaries
-- (notably the 5000 source IDs of a canvas import). Keep the same string
-- order without recursion. Small DTOs need no temporary merge buffer.
local function sortedKeys(keys, n)
    if n <= 32 then
        if n > 1 then table.sort(keys) end
        return keys
    end
    local buf, width = {}, 1
    while width < n do
        for first = 1, n, width * 2 do
            local mid, last = math.min(first + width, n + 1), math.min(first + width * 2 - 1, n)
            local i, j = first, mid
            for k = first, last do
                if j > last or (i < mid and keys[i] < keys[j]) then
                    buf[k], i = keys[i], i + 1
                else
                    buf[k], j = keys[j], j + 1
                end
            end
        end
        keys, buf, width = buf, keys, width * 2
    end
    return keys
end

function Json.encode(value, opts)
    opts = opts or {}
    local maxDepth = opts.maxDepth or Json.DEFAULT_MAX_DEPTH
    local visiting = {}
    -- Bound per-call reuse to short repeated field names. Only memoize
    -- successful encodings, preserving validation and sorted error order.
    local encodedKeys, cachedKeys = {}, 0

    local encodeError
    local function fail(msg)
        encodeError = msg
        return nil
    end

    local function encodeValue(v, depth)
        if v == nil or v == Json.null then
            return "null"
        end
        local vt = type(v)
        if vt == "boolean" then
            return v and "true" or "false"
        elseif vt == "number" then
            local s, err = encodeNumber(v)
            if not s then
                return fail(err)
            end
            return s
        elseif vt == "string" then
            local es, sErr = encodeString(v)
            if not es then
                return fail(sErr)
            end
            return es
        elseif vt == "table" then
            if depth >= maxDepth then
                return fail("max nesting depth exceeded (" .. tostring(maxDepth) .. ")")
            end
            if visiting[v] then
                return fail("circular reference detected")
            end
            visiting[v] = true

            local kind, countOrErr = classifyTable(v)
            if not kind then
                visiting[v] = nil
                return fail(countOrErr)
            end

            local result
            if kind == "array" then
                local parts = {}
                for i = 1, countOrErr do
                    parts[i] = encodeValue(v[i], depth + 1)
                    if not parts[i] then return nil end
                end
                result = "[" .. table.concat(parts, ",") .. "]"
            else
                local keys = {}
                local kc = 0
                for k, _ in pairs(v) do
                    kc = kc + 1
                    keys[kc] = k
                end
                keys = sortedKeys(keys, kc)
                local parts = {}
                for i = 1, kc do
                    local k = keys[i]
                    local ek = encodedKeys[k]
                    if not ek then
                        local kErr
                        ek, kErr = encodeString(k)
                        if not ek then
                            visiting[v] = nil
                            return fail(kErr)
                        end
                        if cachedKeys < 128 and #k <= 64 then
                            encodedKeys[k] = ek
                            cachedKeys = cachedKeys + 1
                        end
                    end
                    local valueText = encodeValue(v[k], depth + 1)
                    if not valueText then return nil end
                    parts[i] = ek .. ":" .. valueText
                end
                result = "{" .. table.concat(parts, ",") .. "}"
            end

            visiting[v] = nil
            return result
        else
            return fail("unsupported value type: " .. vt)
        end
    end

    local ok, encoded = pcall(encodeValue, value, 0)
    if not ok then return nil, tostring(encoded) end
    return encoded, encodeError
end

return Json
