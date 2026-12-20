-- Regression for the JSON codec. Run under Lua 5.1 or KahluaRunner.
if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;" .. package.path
end
local Json = require("CML_JsonCodec")
local function invalid(raw, expected)
    local value, err = Json.decode(raw)
    assert(value == nil and err == expected, tostring(err))
end
local raw = ' { "a" : [ false , null , "" , "\\t" , "a\\n\\txyz" ] , "z" : -12 } '
local canonical = '{"a":[false,null,"","\\t","a\\n\\txyz"],"z":-12}'
assert(Json.encode(assert(Json.decode(raw))) == canonical)
invalid('[ 1,  ]', "at pos 7: trailing comma in array")
invalid('{"a":1 ,  }', "at pos 11: trailing comma in object")
invalid('[  ', "at pos 4: unterminated array")
invalid('{"a" : ', "at pos 8: unexpected end of JSON input")
invalid('{"a":1, "\\u0061":2}', "at pos 9: duplicate object key 'a'")
invalid('[ -01 ]', "at pos 3: leading zero in number")
local rows = Json.array({})
for i = 1, 160 do
    local row = {["a\nb"] = i, ["z"] = -i}
    row["name" .. i] = "plain"
    rows[i] = row
end
local encoded = assert(Json.encode(rows))
assert(encoded:find('{"a\\nb":160,"name160":"plain","z":-160}', 1, true))
assert(Json.encode(assert(Json.decode(encoded))) == encoded)
local malformed = Json.IS_UTF16_STRING and string.char(0xD800) or string.char(0xC0)
rows[160][malformed] = 1
local value, err = Json.encode(rows)
assert(value == nil and err == (Json.IS_UTF16_STRING and "unpaired high surrogate in string" or "invalid UTF-8 lead byte in string"))
print("JSON codec regression passed")
