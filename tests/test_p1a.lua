-- Comprehensive P1a + P1a.1 runtime & adversarial test suite (pure ASCII Lua source).
-- Designed to run identically under BOTH PZ's real Kahlua2 VM (UTF-16 strings)
-- and standard Lua 5.1 (UTF-8 byte strings).

if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;" .. package.path
end

local Json = require("CML_Json")
local Schema = require("CML_PackSchema")
local Storage = require("CML_Storage")
local ModIndex = require("CML_ModIndex")
local PackManager = require("CML_PackManager")
local Tracker = require("CML_SymbolTracker")

local passed = 0
local function assertEq(actual, expected, msg)
    if actual ~= expected then
        error("ASSERT_EQ FAILED (" .. tostring(msg) .. "): expected [" .. tostring(expected) .. "], got [" .. tostring(actual) .. "]")
    end
end

local function assertTrue(cond, msg)
    if not cond then
        error("ASSERT_TRUE FAILED: " .. tostring(msg))
    end
end

local function assertFalse(cond, msg)
    if cond then
        error("ASSERT_FALSE FAILED: " .. tostring(msg))
    end
end

local function runTest(name, fn)
    fn()
    passed = passed + 1
    print("[PASS] " .. name)
end

-- =========================================================================
-- 1. JSON Basic Decoding & Encoding
-- =========================================================================

runTest("1. JSON basics: primitives, containers, null, escapes, exponents", function()
    local val, err = Json.decode('{"a":1,"b":-2.5,"c":1.5e2,"d":1e-3,"e":true,"f":false,"g":null,"arr":[1,null,false,"hi\\n\\t\\"\\\\\\/\\b\\f\\r"],"emptyArr":[],"emptyObj":{}}')
    assertEq(err, nil, "decode err")
    assertEq(val.a, 1, "int")
    assertEq(val.b, -2.5, "neg float")
    assertEq(val.c, 150, "pos exp")
    assertTrue(math.abs(val.d - 0.001) < 1e-12, "neg exp")
    assertEq(val.e, true, "true")
    assertEq(val.f, false, "false")
    assertTrue(Json.isNull(val.g), "null sentinel")
    assertEq(#val.arr, 4, "array length preserved with null sentinel")
    assertTrue(Json.isNull(val.arr[2]), "null inside array")
    assertEq(val.arr[3], false, "false inside array")
    assertEq(val.arr[4], 'hi\n\t"\\/\b\f\r', "all standard escapes")
    assertEq(Json.getContainerType(val.emptyArr), "array", "emptyArr marker")
    assertEq(Json.getContainerType(val.emptyObj), "object", "emptyObj marker")

    local encEmpty, encErr = Json.encode({ arr = Json.array(), obj = Json.object() })
    assertEq(encErr, nil, "encode empty containers")
    assertEq(encEmpty, '{"arr":[],"obj":{}}', "empty array vs object preserved")
end)

-- =========================================================================
-- 2. JSON Unicode (Dual-Runtime Kahlua2 UTF-16 & Lua 5.1 UTF-8 + Raw Invalid)
-- =========================================================================

runTest("2. JSON Unicode: \\uXXXX, surrogates, Emoji, BOM, raw unpaired surrogates / bad UTF-8", function()
    local d, err = Json.decode('{"cn":"\\u4E2D\\u6587","emoji":"\\uD83D\\uDE00"}')
    assertEq(err, nil, "unicode decode")

    if CML_JAVA_FIXTURES then
        assertTrue(Json.IS_UTF16_STRING, "Kahlua2 detected as UTF-16 runtime")
        assertEq(d.cn, CML_JAVA_FIXTURES.CN_ZHONGWEN, "Kahlua2 \\u4E2D\\u6587 matches Java UTF-16")
        assertEq(d.emoji, CML_JAVA_FIXTURES.EMOJI_GRIN, "Kahlua2 surrogate pair matches Java Emoji")

        local bomVal, bomErr = Json.decode(CML_JAVA_FIXTURES.BOM_JSON)
        assertEq(bomErr, nil, "BOM JSON decode")
        assertEq(bomVal.raw, CML_JAVA_FIXTURES.CN_MULDRAUGH, "raw Chinese preserved")
        assertEq(bomVal.esc, CML_JAVA_FIXTURES.CN_ZHONGWEN, "escaped Chinese matches")
        assertEq(bomVal.emoji, CML_JAVA_FIXTURES.EMOJI_GRIN, "escaped Emoji matches")

        local reEnc, reErr = Json.encode(bomVal)
        assertEq(reErr, nil, "re-encode unicode")
        assertTrue(string.byte(reEnc, 1) == 123, "encoded output starts with '{' (no BOM)")
        local rt, rtErr = Json.decode(reEnc)
        assertEq(rtErr, nil, "round-trip unicode decode")
        assertEq(rt.raw, CML_JAVA_FIXTURES.CN_MULDRAUGH, "round-trip raw Chinese")
        assertEq(rt.emoji, CML_JAVA_FIXTURES.EMOJI_GRIN, "round-trip emoji")

        -- Unescaped raw lone UTF-16 surrogates MUST be rejected
        local rh, rhErr = Json.decode(CML_JAVA_FIXTURES.RAW_LONE_HIGH_SURROGATE_JSON)
        assertEq(rh, nil, "raw lone high surrogate rejected")
        assertTrue(rhErr ~= nil, "raw high surrogate err")
        local rl, rlErr = Json.decode(CML_JAVA_FIXTURES.RAW_LONE_LOW_SURROGATE_JSON)
        assertEq(rl, nil, "raw lone low surrogate rejected")
        assertTrue(rlErr ~= nil, "raw low surrogate err")
    else
        assertFalse(Json.IS_UTF16_STRING, "Lua 5.1 detected as UTF-8 byte runtime")
        local expectedCn = string.char(0xE4, 0xB8, 0xAD, 0xE6, 0x96, 0x87)
        local expectedEmoji = string.char(0xF0, 0x9F, 0x98, 0x80)
        assertEq(d.cn, expectedCn, "Lua 5.1 UTF-8 Chinese bytes")
        assertEq(d.emoji, expectedEmoji, "Lua 5.1 UTF-8 Emoji bytes")

        local bomUtf8 = string.char(0xEF, 0xBB, 0xBF) .. '{"k":"v"}'
        local bv, bErr = Json.decode(bomUtf8)
        assertEq(bErr, nil, "Lua 5.1 UTF-8 BOM decode")
        assertEq(bv.k, "v", "BOM stripped")

        -- Invalid raw UTF-8 sequences MUST be rejected
        local badUtf8 = '"' .. string.char(0xC0, 0xAF) .. '"'
        assertEq(Json.decode(badUtf8), nil, "overlong UTF-8 rejected")
        local badSurrUtf8 = '"' .. string.char(0xED, 0xA0, 0x80) .. '"'
        assertEq(Json.decode(badSurrUtf8), nil, "UTF-8 surrogate rejected")
    end

    assertEq(Json.decode('"\\uD83D"'), nil, "lone high surrogate rejected")
    assertEq(Json.decode('"\\uDE00"'), nil, "lone low surrogate rejected")
    assertEq(Json.decode('"\\uD83D\\u0041"'), nil, "high surrogate + non-low rejected")
end)

-- =========================================================================
-- 3. JSON Invalid Inputs & Resource Limits
-- =========================================================================

runTest("3. JSON strict rejection: duplicate keys, trailing comma/garbage, bad numbers, depth/length", function()
    local badInputs = {
        '{"a":1,"a":2}',
        '{"a":null,"a":1}',
        '{"a":false,"a":true}',
        '[1,2,]',
        '{"a":1,}',
        '{"a":1} trailing',
        '{"a":01}',
        '{"a":+1}',
        '{"a":.5}',
        '{"a":1.}',
        '{"a":1e}',
        '{"a":1e999}',
        '{"a":NaN}',
        '{"a":Infinity}',
        '{"a":"unterminated',
        '{"a":"bad\\xescape"}',
        '{"a":"raw\nnewline"}',
        '',
        '   ',
    }
    for i, s in ipairs(badInputs) do
        local v, err = Json.decode(s)
        assertEq(v, nil, "bad input #" .. tostring(i) .. " must fail: " .. s)
        assertTrue(type(err) == "string" and #err > 0, "bad input #" .. tostring(i) .. " has error message")
    end

    -- pcall does not suppress B42's on-screen exception counter.
    local thrown, original = 0, error
    error = function(...) thrown = thrown + 1 return original(...) end
    local badKey, keyErr = Json.decode('[{"truncated')
    local badValue, valueErr = Json.decode('{"ok":false,"data":[1,{"a":"half')
    local badNumber, numberErr = Json.decode('[false,[1e+]]')
    local invalid = Json.array({false, {bad=Json.array({[2]=1})}})
    local badEncoded, encodeErr = Json.encode(invalid)
    error = original
    assertEq(thrown, 0, "expected JSON rejection must not throw")
    assertTrue(badKey==nil and keyErr:find("at pos 13: unterminated string",1,true))
    assertTrue(badValue==nil and valueErr:find("unterminated string",1,true))
    assertTrue(badNumber==nil and numberErr:find("exponent",1,true))
    assertTrue(badEncoded==nil and encodeErr:find("sparse array",1,true))
    local okFalse, noErr = Json.decode("false")
    assertTrue(okFalse==false and noErr==nil, "boolean false is a valid document")

    local deep = string.rep("[", 33) .. string.rep("]", 33)
    local dv, derr = Json.decode(deep)
    assertEq(dv, nil, "depth > 32 rejected")
    assertTrue(derr:find("depth") ~= nil, "depth error message")

    local lv, lerr = Json.decode('{"a":"1234567890"}', { maxLength = 10 })
    assertEq(lv, nil, "maxLength exceeded rejected")
    assertTrue(lerr:find("max length") ~= nil, "length error message")
end)

-- =========================================================================
-- 4. JSON Encoder Safety & Exact IEEE-754 Number Round-Trip (I5)
-- =========================================================================

runTest("4. JSON encoder safety & exact IEEE-754 number round-trip (I5)", function()
    local cyc = {}
    cyc.self = cyc
    local s1, e1 = Json.encode(cyc)
    assertEq(s1, nil, "cycle rejected")
    assertTrue(e1:find("circular") ~= nil, "cycle err")

    local sparse = { [1] = "a", [3] = "c" }
    local s2, e2 = Json.encode(sparse)
    assertEq(s2, nil, "sparse array rejected")
    assertTrue(e2:find("sparse") ~= nil, "sparse err")

    local mixed = { [1] = "a", key = "b" }
    local s3, e3 = Json.encode(mixed)
    assertEq(s3, nil, "mixed table rejected")
    assertTrue(e3:find("mixes") ~= nil, "mixed err")

    local huge = math.huge or (1 / 0)
    assertEq(Json.encode({ x = huge }), nil, "Infinity rejected")
    assertEq(Json.encode({ x = 0 / 0 }), nil, "NaN rejected")

    -- Unsafe integer beyond 2^53 - 1 rejected explicitly
    local unsafeInt = 9007199254740992 -- 2^53
    local sUnsafe, eUnsafe = Json.encode({ id = unsafeInt })
    assertEq(sUnsafe, nil, "integer > MAX_SAFE_INTEGER rejected")
    assertTrue(eUnsafe ~= nil, "unsafe integer err")

    -- Exact round-trip on Codex I5 adversarial numbers!
    local hardNumbers = {
        "9007199254740991",
        "0.12345678901234566",
        "1e-20",
        "0.3333333333333333",
        "10760.25",
        "-0.125",
        "0",
    }
    for _, numLit in ipairs(hardNumbers) do
        local orig = assert(Json.decode(numLit))
        local encoded, encErr = Json.encode(orig)
        assertEq(encErr, nil, "encode hard number " .. numLit)
        local roundTripped, decErr = Json.decode(encoded)
        assertEq(decErr, nil, "decode hard number " .. numLit .. " (" .. tostring(encoded) .. ")")
        assertEq(roundTripped, orig, "EXACT round-trip for " .. numLit .. " -> " .. tostring(encoded))
    end
end)

-- =========================================================================
-- 5. Pack Schema v1 Validation & Normalization (N1, N2, I6)
-- =========================================================================

local function makeValidPack(packId, overrides)
    local p = {
        schemaVersion = 1,
        packId = packId or "sample_pack",
        name = { en = "Sample Pack", cn = "Sample CN" },
        author = "Tester",
        version = "1.0.0",
        defaultEnabled = false,
        requiredIconMods = {
            { modId = "ExtraMapSymbols", workshopId = "2701170568", name = "Extra Symbols", symbolIds = { "car" } },
        },
        regions = {
            {
                id = "muldraugh",
                name = { en = "Muldraugh", cn = "Muldraugh CN" },
                defaultEnabled = false,
                scope = { type = "vanilla", modIds = Json.array() },
                symbols = {
                    {
                        id = "txt_1",
                        kind = "text",
                        text = "Scrapyard",
                        layerID = "text-note",
                        x = 10760,
                        y = 10485,
                        r = 0.1, g = 0.2, b = 0.3, a = 1.0,
                        scale = 0.75,
                        rotation = 15.0,
                        anchorX = 0.25,
                        anchorY = 0.75,
                        matchPerspective = true,
                        applyZoom = false,
                        minZoom = 11.0,
                        maxZoom = 22.0,
                    },
                    {
                        id = "ico_1",
                        kind = "texture",
                        symbolId = "car",
                        x = 10760,
                        y = 10510,
                        scale = 0.7,
                    },
                },
            },
        },
    }
    if overrides then
        for k, v in pairs(overrides) do
            p[k] = v
        end
    end
    return p
end

runTest("5. Schema v1: valid normalization + N1/N2/I6 edge rejections", function()
    local norm, err = Schema.validatePack(makeValidPack("valid_1"))
    assertEq(err, nil, "valid pack passes")
    assertEq(norm.symbolCount, 2, "symbolCount")
    assertEq(norm.regions[1].symbols[1].uid, "valid_1/muldraugh/txt_1", "canonical uid")

    -- N2: Json.null for one side of name should gracefully fall back to the other side!
    local pNullEn = makeValidPack("null_en")
    pNullEn.name = { en = Json.null, cn = "OnlyCN" }
    local normNull, errNull = Schema.validatePack(pNullEn)
    assertEq(errNull, nil, "name.en = Json.null handled cleanly (N2)")
    assertEq(normNull.name.en, "OnlyCN", "en falls back to cn")

    -- N1: Non-ASCII packId (e.g. cafe with acute accent) MUST be rejected even in Kahlua2!
    if CML_JAVA_FIXTURES then
        assertEq(Schema.validatePack(makeValidPack(CML_JAVA_FIXTURES.NON_ASCII_PACK_ID)), nil, "non-ASCII packId rejected (N1)")
    end

    -- N2: Empty JSON object "{}" masquerading as "symbols" array MUST be rejected!
    local rawObjSyms = assert(Json.decode(
        '{"schemaVersion":1,"packId":"obj_syms","name":"ObjSyms","regions":[{"id":"r1","name":"R1","scope":{"type":"vanilla","modIds":[]},"symbols":{}}]}'
    ))
    assertEq(Schema.validatePack(rawObjSyms), nil, 'empty object "{}" rejected for symbols array (N2)')

    -- N2: modIds containing only backslashes ("\\") MUST be rejected after trimming!
    local pSlashOnly = makeValidPack("slash_only")
    pSlashOnly.regions[1].scope = { type = "mod", modIds = { "\\\\" } }
    assertEq(Schema.validatePack(pSlashOnly), nil, "backslash-only modId rejected (N2)")

    -- Standard rejections
    assertEq(Schema.validatePack(makeValidPack("p1", { schemaVersion = 2 })), nil, "version 2 rejected")
    assertEq(Schema.validatePack(makeValidPack("../evil")), nil, "traversal packId rejected")

    local pBadWid = makeValidPack("p_wid")
    pBadWid.requiredIconMods[1].workshopId = 2701170568
    assertEq(Schema.validatePack(pBadWid), nil, "numeric workshopId rejected")

    local pBadScope = makeValidPack("p_scope")
    pBadScope.regions[1].scope = { type = "mod", modIds = {} }
    assertEq(Schema.validatePack(pBadScope), nil, "mod scope with empty modIds rejected")

    local pDupReg = makeValidPack("p_dupreg")
    pDupReg.regions[2] = pDupReg.regions[1]
    assertEq(Schema.validatePack(pDupReg), nil, "duplicate region id rejected")

    local pDupSym = makeValidPack("p_dupsym")
    pDupSym.regions[1].symbols[2].id = "txt_1"
    assertEq(Schema.validatePack(pDupSym), nil, "duplicate symbol id rejected")

    local pZoom = makeValidPack("p_zoom")
    pZoom.regions[1].symbols[1].minZoom = 18
    pZoom.regions[1].symbols[1].maxZoom = 12
    assertEq(Schema.validatePack(pZoom), nil, "minZoom > maxZoom rejected")

    -- Symbol budget > 2000 rejected
    local pHuge = makeValidPack("p_huge")
    local many = {}
    for i = 1, 2001 do
        many[i] = { id = "s_" .. tostring(i), kind = "texture", symbolId = "car", x = i, y = i }
    end
    pHuge.regions[1].symbols = many
    assertEq(Schema.validatePack(pHuge), nil, ">2000 symbols rejected")
end)

-- =========================================================================
-- 6. Storage Layer: ModStorage, Java List Throw Propagation (I2), Write Read-Back (I3)
-- =========================================================================

runTest("6. Storage: ModStorage, Java List mid-enumeration error (I2), read-back verify (I3)", function()
    Storage.resetBackend()
    local savedGetModStorage = _G.getModStorage
    local savedListLegacy = _G.listFilesInZomboidLuaDirectory
    local savedReaderLegacy = _G.getFileReader
    local savedWriterLegacy = _G.getFileWriter

    local function makeMockReader(str)
        local lines = {}
        for line in (str .. "\n"):gmatch("(.-)\n") do
            table.insert(lines, line)
        end
        local idx = 0
        return {
            readLine = function()
                idx = idx + 1
                return lines[idx]
            end,
            close = function() end,
        }
    end

    local msFiles = {
        ["packs/alpha.json"] = '{"ok":true}',
        ["pack_states.json"] = '{"alpha":{"enabled":true,"regions":{"r1":true}}}',
    }
    local throwOnGet = false
    local dropWriteSilently = false

    _G.getModStorage = function()
        return {
            list = function(_, dir)
                assertEq(dir, "packs", "ModStorage list dir")
                local arr = { "alpha.json", "readme.txt", "../escape.json", "beta.JSON" }
                return {
                    size = function() return #arr end,
                    get = function(_, i)
                        if throwOnGet and i == 1 then
                            error("I/O error on get(1)")
                        end
                        return arr[i + 1]
                    end,
                }
            end,
            exists = function(_, path) return msFiles[path] ~= nil end,
            reader = function(_, path)
                if msFiles[path] then return makeMockReader(msFiles[path]) end
                return nil
            end,
            writer = function(_, path)
                local buf = {}
                return {
                    write = function(_, s) table.insert(buf, s) end,
                    close = function()
                        if not dropWriteSilently then
                            msFiles[path] = table.concat(buf)
                        end
                    end,
                }
            end,
        }
    end

    assertEq(Storage.getBackendKind(), "mod_storage", "detects ModStorage")
    local listed, lErr = Storage.listPacks()
    assertEq(lErr, nil, "ModStorage list ok")
    assertEq(#listed, 2, "only safe .json files returned")

    -- I2: Java List get(i) throwing mid-enumeration MUST return nil + err!
    throwOnGet = true
    local failList, failListErr = Storage.listPacks()
    assertEq(failList, nil, "mid-enumeration exception returns nil (I2)")
    assertTrue(failListErr ~= nil and failListErr:find("get%(1%)") ~= nil, "reports get(1) failure (I2)")
    throwOnGet = false

    -- Save + read-back success
    local st, stErr = Storage.loadStates()
    assertEq(stErr, nil, "states loaded")
    local saveOk, saveErr = Storage.saveStates(st)
    assertTrue(saveOk, "save + read-back ok")
    assertEq(saveErr, nil, "no save err")

    -- I3: Silent PrintWriter write drop caught by read-back verification!
    dropWriteSilently = true
    st.alpha.enabled = false
    local silentOk, silentErr = Storage.saveStates(st)
    assertFalse(silentOk, "silent write drop detected by read-back (I3)")
    assertTrue(silentErr ~= nil and silentErr:find("read%-back") ~= nil, "read-back mismatch error (I3)")
    dropWriteSilently = false

    -- A broken modern API may not accidentally read or mutate the legacy tree.
    local legacyCalls=0
    local function legacy() legacyCalls=legacyCalls+1 end
    _G.listFilesInZomboidLuaDirectory,_G.getFileReader,_G.getFileWriter=legacy,legacy,legacy
    for _,resolve in ipairs({function() error("io") end,function() return nil end,function() return {} end}) do
        _G.getModStorage=resolve
        assertEq(Storage.listPacks(),nil)
        assertEq(Storage.readPack("alpha.json"),nil)
        assertFalse(Storage.writePack("alpha.json","{}"))
        assertFalse(Storage.deletePack("alpha.json"))
        local _,_,status=Storage.loadStates()
        assertEq(status,"io_error")
        local _,_,lockStatus=Storage.loadEditingLock()
        assertEq(lockStatus,"io_error")
        assertFalse(Storage.saveStates({}))
        assertFalse(Storage.saveEditingLock(nil))
    end
    local payload=""
    _G.getModStorage=function()
        return {list=function() return {} end,exists=function() return true end,
            reader=function() return makeMockReader(payload) end}
    end
    assertEq(#Storage.listPacks(),0)
    local _,_,emptyLock=Storage.loadEditingLock()
    assertEq(emptyLock,"corrupted","torn empty lock must block new editing")
    local _,_,emptyStates=Storage.loadStates()
    assertEq(emptyStates,"corrupted")
    payload="{}"
    local _,_,cleared=Storage.loadEditingLock()
    assertEq(cleared,"missing","explicit clear marker")
    payload="new"
    assertEq(Storage.readPack("legacy.json"),"new")
    assertEq(legacyCalls,0)
    -- Legacy fallback
    _G.getModStorage = nil
    _G.listFilesInZomboidLuaDirectory = function() return { "legacy.json" } end
    _G.getFileReader = function(p)
        if p == "CustomMapLabels_Packs/packs/legacy.json" then return makeMockReader('{"legacy":1}') end
        return nil
    end
    _G.getFileWriter = function() return nil end
    assertEq(Storage.getBackendKind(), "legacy", "legacy fallback")
    assertEq(Storage.readPack("legacy.json"), '{"legacy":1}', "legacy read")

    _G.getModStorage = savedGetModStorage
    _G.listFilesInZomboidLuaDirectory = savedListLegacy
    _G.getFileReader = savedReaderLegacy
    _G.getFileWriter = savedWriterLegacy
end)

-- =========================================================================
-- 7. PackManager: Anti-Hijack (B3), Atomic States (I3), ModIndex (I4), Budget (I6), Copy (N3)
-- =========================================================================

runTest("7. PackManager: B3 anti-hijack, I3 atomic states & diag, I4 ModIndex, I6 budget, N3 copies", function()
    PackManager.reset()
    local memFiles = {}
    local memStates = nil
    local failWrite = false

    Storage.setBackend({
        kind = "memory",
        listPacks = function()
            local out = {}
            for k, _ in pairs(memFiles) do table.insert(out, k) end
            return out
        end,
        readPack = function(fname) return memFiles[fname] end,
        readStates = function() return memStates end,
        writeStates = function(str)
            if failWrite then return false, "disk full" end
            memStates = str
            return true
        end,
    })

    -- I3: Corrupted pack_states.json diagnostic MUST survive reload()!
    memStates = "{ corrupted states"
    PackManager.reload()
    assertTrue(PackManager.hasCorruptedStates(), "corrupted state flagged")
    local initDiags = PackManager.getDiagnostics()
    local sawStatesErr = false
    for _, d in ipairs(initDiags) do
        if d.code == "STATES_LOAD_ERROR" then sawStatesErr = true end
    end
    assertTrue(sawStatesErr, "STATES_LOAD_ERROR preserved across reload() (I3)")
    memStates = nil
    PackManager.reset()

    -- B3 exact Codex repro: z.json (packId="x") enabled -> add a.json (packId="x") -> z.json MUST keep ownership!
    local pOld = makeValidPack("x")
    pOld.regions[1].symbols[1].text = "old_content"
    memFiles["z.json"] = assert(Json.encode(pOld))

    assertTrue(PackManager.reload(), "load z.json")
    assertFalse(PackManager.isPackEnabled("x"), "external z.json starts disabled")
    assertTrue(PackManager.setPackEnabled("x", true), "user enables z.json")
    assertTrue(PackManager.setRegionEnabled("x", "muldraugh", true), "user enables region")

    local pHijack = makeValidPack("x")
    pHijack.regions[1].symbols[1].text = "hijacked_content"
    memFiles["a.json"] = assert(Json.encode(pHijack))

    local hijackReloadOk = PackManager.reload()
    assertFalse(hijackReloadOk, "conflict reported on hijack attempt")
    local packX, _, ownerX = PackManager.getPack("x")
    assertEq(ownerX, "z.json", "z.json retains ownership over alphabetically earlier a.json (B3)")
    assertEq(packX.regions[1].symbols[1].text, "old_content", "active content stays old_content (B3)")

    -- B3: Two brand-new colliding files m1.json & m2.json -> BOTH quarantined!
    memFiles["m1.json"] = assert(Json.encode(makeValidPack("dup_new")))
    memFiles["m2.json"] = assert(Json.encode(makeValidPack("dup_new")))
    assertFalse(PackManager.reload(), "colliding newcomers report error")
    assertEq(PackManager.getPack("dup_new"), nil, "both colliding newcomers quarantined (B3)")
    memFiles["m1.json"] = nil
    memFiles["m2.json"] = nil

    -- B3: Source replacement (z.json deleted, later a.json claims packId="x") MUST NOT inherit old authorization!
    memFiles["z.json"] = nil
    assertTrue(PackManager.reload(), "reload after z.json removed lets a.json load cleanly")
    local _, _, newOwner = PackManager.getPack("x")
    assertEq(newOwner, "a.json", "a.json now owns x")
    assertFalse(PackManager.isPackEnabled("x"), "new source a.json does NOT inherit z.json enablement (B3)")

    -- I3: Failed saveStates MUST NOT mutate in-memory enabled state!
    assertTrue(PackManager.setPackEnabled("x", true), "enable a.json")
    failWrite = true
    local toggleOk, toggleErr = PackManager.setPackEnabled("x", false)
    assertFalse(toggleOk, "failed save returns false (I3)")
    assertTrue(toggleErr ~= nil, "failed save err")
    assertTrue(PackManager.isPackEnabled("x"), "in-memory state unchanged after failed save (I3)")
    failWrite = false

    -- N3: Defensive copies on public API prevent external mutation!
    local pubPack = PackManager.getPack("x")
    pubPack.packId = "MUTATED"
    pubPack.regions[1].symbols[1].text = "MUTATED"
    local pubPack2 = PackManager.getPack("x")
    assertEq(pubPack2.packId, "x", "internal packId immutable (N3)")
    assertEq(pubPack2.regions[1].symbols[1].text, "hijacked_content", "internal symbol immutable (N3)")

    -- I4: Unified ModIndex ambiguous normalized matching (a-b & a_b active, pack wants a.b -> 0 symbols!)
    local pAmb = makeValidPack("amb_mod")
    pAmb.regions[1].scope = { type = "mod", modIds = { "a.b" } }
    memFiles["amb.json"] = assert(Json.encode(pAmb))
    assertTrue(PackManager.reload(), "load amb_mod")
    assertTrue(PackManager.setPackEnabled("amb_mod", true), "enable amb_mod")
    assertTrue(PackManager.setRegionEnabled("amb_mod", "muldraugh", true), "enable amb_mod region")
    assertTrue(PackManager.setPackEnabled("x", false), "disable x for clean count")

    local idxBuilt = ModIndex.build({ "a-b", "a_b" })
    assertEq(#PackManager.collectActiveSymbols({ "a-b", "a_b" }), 0, "ambiguous raw list -> 0 symbols (I4)")
    assertEq(#PackManager.collectActiveSymbols(idxBuilt), 0, "ambiguous ModIndex -> 0 symbols (I4)")
    -- Legacy index missing normalizedCount disables normalized fallback safely
    local legacyNoCount = { exact = { ["a-b"] = true }, trimmed = { ["a-b"] = true }, normalized = { ["ab"] = true } }
    assertEq(#PackManager.collectActiveSymbols(legacyNoCount), 0, "missing normalizedCount disables fallback (I4)")
    -- Unambiguous single normalized match succeeds
    assertEq(#PackManager.collectActiveSymbols(ModIndex.build({ "a-b" })), 2, "unambiguous match -> 2 symbols (I4)")

    -- I6: Upfront global symbol budget rejects over-budget API registration immediately!
    local savedBudget = Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET
    Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET = 4 -- currently x(2) + amb_mod(2) = 4
    local overOk, overErr = PackManager.registerPack(makeValidPack("over_budget"), "mod_over")
    assertFalse(overOk, "over-budget API pack rejected immediately (I6)")
    assertTrue(overErr ~= nil and overErr:find("budget") ~= nil, "budget err msg (I6)")
    assertEq(PackManager.getPack("over_budget"), nil, "over-budget pack not stored (I6)")
    Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET = savedBudget

    Storage.resetBackend()
    PackManager.reset()
end)

-- =========================================================================
-- 8 & 9. SymbolTracker: B1 Plain-Text Reuse, B2 Safe Rollback & Finalize, I1 Fail-Closed
-- =========================================================================

local function createRealisticB42SymbolsMock()
    local list = {}
    local pool = {}

    local function allocWrapper()
        return table.remove(pool) or {}
    end

    local function initSymbol(obj, kind, x, y, extra)
        obj._kind = kind
        obj._x = x
        obj._y = y
        obj._userDefined = true
        obj._shared = false
        obj._scale = 1.0
        obj._rotation = 0.0
        obj._anchorX = 0.5
        obj._anchorY = 0.5
        obj._minZoom = 0.0
        obj._maxZoom = 24.0
        obj._r = 0.0
        obj._g = 0.0
        obj._b = 0.0
        obj._a = 1.0
        obj._matchPerspective = false
        obj._applyZoom = true
        obj._layerID = extra.layerID
        obj._translated = extra.translated
        obj._untranslated = extra.untranslated
        obj._symbolID = extra.symbolID

        obj.isText = function(self) return self._kind == "text" end
        obj.isTexture = function(self) return self._kind == "texture" end
        obj.getWorldX = function(self) return self._x end
        obj.getWorldY = function(self) return self._y end
        obj.isUserDefined = function(self) return self._userDefined end
        obj.setUserDefined = function(self, v) self._userDefined = v == true end
        obj.isShared = function(self) return self._shared end
        obj.setShared = function(self, v) self._shared = v == true end
        obj.getLayerID = function(self) return self._layerID end
        obj.getTranslatedText = function(self) return self._translated end
        obj.getUntranslatedText = function(self) return self._untranslated end
        obj.getSymbolID = function(self) return self._symbolID end
        obj.getScale = function(self) return self._scale end
        obj.setScale = function(self, v) self._scale = v end
        obj.getRotation = function(self) return self._rotation end
        obj.setRotation = function(self, v) self._rotation = v end
        obj.getAnchorX = function(self) return self._anchorX end
        obj.getAnchorY = function(self) return self._anchorY end
        obj.setAnchor = function(self, ax, ay) self._anchorX = ax; self._anchorY = ay end
        obj.getMinZoom = function(self) return self._minZoom end
        obj.setMinZoom = function(self, v) self._minZoom = v end
        obj.getMaxZoom = function(self) return self._maxZoom end
        obj.setMaxZoom = function(self, v) self._maxZoom = v end
        obj.getRed = function(self) return self._r end
        obj.getGreen = function(self) return self._g end
        obj.getBlue = function(self) return self._b end
        obj.getAlpha = function(self) return self._a end
        obj.setRGBA = function(self, r, g, b, a) self._r = r; self._g = g; self._b = b; self._a = a end
        obj.isMatchPerspective = function(self) return self._matchPerspective end
        obj.setMatchPerspective = function(self, v) self._matchPerspective = v == true end
        obj.isApplyZoom = function(self) return self._applyZoom end
        obj.setApplyZoom = function(self, v) self._applyZoom = v == true end
        return obj
    end

    local api = {}
    function api:addTranslatedText(text, layerID, x, y)
        local obj = initSymbol(allocWrapper(), "text", x, y, {
            translated = text,
            untranslated = nil,
            layerID = layerID or "text-note",
        })
        table.insert(list, obj)
        return obj
    end
    function api:addUntranslatedText(key, layerID, x, y)
        local obj = initSymbol(allocWrapper(), "text", x, y, {
            translated = key,
            untranslated = key,
            layerID = layerID or "text-town",
        })
        table.insert(list, obj)
        return obj
    end
    function api:addTexture(symbolId, x, y)
        local obj = initSymbol(allocWrapper(), "texture", x, y, { symbolID = symbolId })
        table.insert(list, obj)
        return obj
    end
    function api:getSymbolCount() return #list end
    function api:getSymbolByIndex(idx) return list[idx + 1] end
    function api:removeSymbolByIndex(idx)
        local removed = table.remove(list, idx + 1)
        if removed then table.insert(pool, removed) end
    end
    function api:reinitDefaultAnnotations()
        for i = #list, 1, -1 do
            if not list[i]:isUserDefined() then
                table.insert(pool, table.remove(list, i))
            end
        end
    end
    return api
end

runTest("8. SymbolTracker: B1 same-coord plain-text reuse + I1 throwing getter fail-closed", function()
    local api = createRealisticB42SymbolsMock()
    local tr = Tracker.new()

    -- B1 exact Codex repro: plain text "A" removed & recycled into plain text "B" at EXACT SAME coords & style!
    local a = api:addTranslatedText("A", "text-note", 100, 100)
    tr:track(api, a, { packId = "p1", regionId = "r1", symbolId = "a" })
    api:removeSymbolByIndex(0)

    local b = api:addTranslatedText("B", "text-note", 100, 100)
    b:setUserDefined(false)
    assertTrue(a == b, "verified PooledObject wrapper recycled")

    local remB1, _, reusedB1 = tr:cleanup(api)
    assertEq(remB1, 0, "foreign plain text B MUST NOT be deleted (B1)")
    assertEq(reusedB1, 1, "B1 reuse detected and untracked")
    assertEq(api:getSymbolCount(), 1, "foreign plain text B still present")
    assertEq(api:getSymbolByIndex(0):getTranslatedText(), "B", "B intact")

    -- I1 exact Codex repro: getter throws on recycled symbol -> fail-closed preserved!
    local c = api:addTexture("car", 200, 200)
    tr:track(api, c, { packId = "p1", regionId = "r1", symbolId = "c" })
    c.isUserDefined = function() error("simulated getter crash") end

    local remI1 = tr:cleanup(api)
    assertEq(remI1, 0, "throwing isUserDefined() MUST preserve symbol fail-closed (I1)")
    assertEq(api:getSymbolCount(), 2, "both B and throwing-getter symbol preserved")
end)

runTest("9. SymbolTracker: B2 mid-tx reuse rollback protection, unfinalized reject, nil return reject", function()
    local api = createRealisticB42SymbolsMock()
    local tr = Tracker.new()

    -- B2 exact Codex repro: symbol A claimed in tx -> externally removed -> recycled into foreign icon B -> tx returns false!
    local foreignRef = nil
    local okTx, _ = tr:applyTransaction(api, function(tx)
        local symA = api:addTexture("car", 100, 100)
        tx.claim(symA, { packId = "p", regionId = "r", symbolId = "a" })
        symA:setScale(0.7)
        tx.finalize(symA)

        -- External deletion & third-party reuse with different coords & symbolId
        api:removeSymbolByIndex(0)
        local symB = api:addTexture("gun", 999, 999)
        symB:setUserDefined(false)
        assertTrue(symB == symA, "verified mid-transaction PooledObject reuse")
        foreignRef = symB

        return false, "abort transaction"
    end)
    assertFalse(okTx, "aborted tx returns false")
    assertEq(api:getSymbolCount(), 1, "foreign icon B MUST survive rollback (B2)")
    assertEq(api:getSymbolByIndex(0), foreignRef, "foreignRef intact (B2)")

    -- B2: Callback forgets tx.finalize() and returns true -> MUST roll back and return false!
    local okUnfin, errUnfin = tr:applyTransaction(api, function(tx)
        local tmp = api:addTexture("gas", 300, 300)
        tx.claim(tmp, { packId = "p", regionId = "r", symbolId = "u" })
        tmp:setScale(1.5)
        -- Forgot tx.finalize(tmp)!
        return true
    end)
    assertFalse(okUnfin, "unfinalized symbol fails transaction (B2)")
    assertTrue(errUnfin:find("unfinalized") ~= nil, "unfinalized error message (B2)")
    assertEq(api:getSymbolCount(), 1, "unfinalized tmp rolled back, foreignRef still intact (B2)")

    -- B2: Callback returns nil, err -> MUST roll back (not treated as success!)
    local okNil, errNil = tr:applyTransaction(api, function(tx)
        local tmp2 = api:addTranslatedText("Nope", "text-note", 400, 400)
        tx.claim(tmp2, { packId = "p", regionId = "r", symbolId = "n" })
        tx.finalize(tmp2)
        return nil, "explicit nil error"
    end)
    assertFalse(okNil, "nil return treated as failure (B2)")
    assertEq(errNil, "explicit nil error", "err propagated")
    assertEq(api:getSymbolCount(), 1, "tmp2 rolled back cleanly (B2)")
end)

-- =========================================================================
-- 10. Batch 2,000 Symbols + 100 Refresh Cycles Stability
-- =========================================================================

runTest("10. Batch stability: 2,000 symbols + 100 refresh cycles with zero growth", function()
    local api = createRealisticB42SymbolsMock()
    local tr = Tracker.new()
    local playerPin = api:addTranslatedText("Home", "text-note", 5000, 5000)

    local syms = {}
    for i = 1, 2000 do
        if i % 2 == 0 then
            syms[i] = { id = "t_" .. tostring(i), kind = "text", text = "Label " .. tostring(i), x = i, y = i, minZoom = 11 }
        else
            syms[i] = { id = "i_" .. tostring(i), kind = "texture", symbolId = "car", x = i, y = i, scale = 0.7, minZoom = 11 }
        end
    end
    local bigPack = makeValidPack("perf_2000")
    bigPack.regions[1].symbols = syms

    local enc = assert(Json.encode(bigPack))
    local dec = assert(Json.decode(enc))
    local norm = assert(Schema.validatePack(dec))
    assertEq(norm.symbolCount, 2000, "2000 validated symbols")

    local okBatch, errBatch = tr:applyTransaction(api, function(tx)
        for _, s in ipairs(norm.regions[1].symbols) do
            local obj = (s.kind == "text")
                and api:addTranslatedText(s.text, s.layerID, s.x, s.y)
                or api:addTexture(s.symbolId, s.x, s.y)
            tx.claim(obj, { packId = norm.packId, regionId = "muldraugh", symbolId = s.id, kind = s.kind })
            obj:setScale(s.scale)
            obj:setMinZoom(s.minZoom)
            tx.finalize(obj)
        end
        return true
    end)
    assertTrue(okBatch, "2000-symbol transaction succeeded: " .. tostring(errBatch))
    assertEq(api:getSymbolCount(), 2001, "1 player + 2000 CML")
    assertEq(tr:cleanup(api), 2000, "all 2000 removed")

    for cycle = 1, 100 do
        tr:cleanup(api)
        local okC = tr:applyTransaction(api, function(tx)
            for j = 1, 50 do
                local obj = api:addTexture("car", 1000 + j, 2000 + j)
                tx.claim(obj, { packId = "cycle", regionId = "r1", symbolId = "c_" .. tostring(j), kind = "texture" })
                obj:setScale(0.8)
                tx.finalize(obj)
            end
            return true
        end)
        assertTrue(okC, "cycle " .. tostring(cycle) .. " ok")
        assertEq(api:getSymbolCount(), 51, "zero leak cycle " .. tostring(cycle))
    end

    tr:cleanup(api)
    assertEq(api:getSymbolCount(), 1, "only playerPin remains")
    assertEq(api:getSymbolByIndex(0), playerPin, "playerPin survived")
end)

-- =========================================================================
-- 11. P1a.2 Adversarial Repros: B1, B2, I1-I5, JSON Decode/Encode Nits
-- =========================================================================

runTest("11. P1a.2 repros: B1 pre-finalize reuse, B2 claim/finalize/remove throws, I1-I5, JSON nits", function()
    -- --- B1: Wrapper recycled into a player symbol BETWEEN claim() and finalize() ---
    do
        local api = createRealisticB42SymbolsMock()
        local tr = Tracker.new()
        local playerRef = nil
        local finResult = nil

        local okTx = tr:applyTransaction(api, function(tx)
            local a = api:addTranslatedText("A", "text-note", 100, 100)
            tx.claim(a, { packId = "p", regionId = "r", symbolId = "a" })

            api:removeSymbolByIndex(0)
            local b = api:addTranslatedText("PLAYER", "text-note", 300, 300)
            assertTrue(b == a, "B1 wrapper recycled")
            assertTrue(b:isUserDefined(), "B1 player symbol starts userDefined=true")
            playerRef = b

            finResult = tx.finalize(a)
            return false
        end)
        assertFalse(okTx, "B1 tx fails")
        assertFalse(finResult, "B1 finalize rejects recycled player symbol")
        assertTrue(playerRef:isUserDefined(), "B1 player symbol stays userDefined=true (not mutated!)")
        assertEq(api:getSymbolCount(), 1, "B1 player symbol preserved on rollback")
        assertEq(api:getSymbolByIndex(0), playerRef, "B1 playerRef intact")
    end

    -- --- B2a: getScale() throws on finalize(), callback ignores false and returns true ---
    do
        local api = createRealisticB42SymbolsMock()
        local tr = Tracker.new()
        local okTx = tr:applyTransaction(api, function(tx)
            local s = api:addTexture("car", 100, 100)
            tx.claim(s, { packId = "p", regionId = "r", symbolId = "s" })
            s.getScale = function() error("boom getScale") end
            local finOk = tx.finalize(s)
            assertFalse(finOk, "B2a finalize returns false when getScale throws")
            return true -- callback tries to commit anyway!
        end)
        assertFalse(okTx, "B2a transaction MUST fail when finalize failed")
        assertEq(api:getSymbolCount(), 0, "B2a rolled back via immutable baseFingerprint")
        assertEq(tr:getCount(), 0, "B2a tracker clean")
    end

    -- --- B2b: setUserDefined(false) throws during claim(), callback still returns true ---
    do
        local api = createRealisticB42SymbolsMock()
        local tr = Tracker.new()
        local okTx = tr:applyTransaction(api, function(tx)
            local s = api:addTexture("car", 100, 100)
            s.setUserDefined = function() error("boom setUserDefined") end
            local rec = tx.claim(s, { packId = "p", regionId = "r", symbolId = "s" })
            assertEq(rec, nil, "B2b claim returns nil on throw")
            return true
        end)
        assertFalse(okTx, "B2b transaction MUST abort when claim failed")
        assertEq(tr:getCount(), 0, "B2b nothing tracked")
    end

    -- --- B2c: removeSymbolByIndex() throws during cleanup() -> keep record for retry ---
    do
        local api = createRealisticB42SymbolsMock()
        local tr = Tracker.new()
        local s = api:addTexture("car", 100, 100)
        assertTrue(tr:track(api, s, { packId = "p", regionId = "r", symbolId = "s" }) ~= nil, "B2c track")

        local origRemove = api.removeSymbolByIndex
        api.removeSymbolByIndex = function() error("boom remove") end
        local removed1, _, _, failed1 = tr:cleanup(api)
        assertEq(removed1, 0, "B2c reports 0 actually removed")
        assertEq(failed1, 1, "B2c reports 1 remove failure")
        assertEq(api:getSymbolCount(), 1, "B2c symbol still in api")
        assertEq(tr:getCount(), 1, "B2c tracking record retained for retry")

        api.removeSymbolByIndex = origRemove
        local removed2, _, _, failed2 = tr:cleanup(api)
        assertEq(removed2, 1, "B2c retry succeeds")
        assertEq(failed2, 0, "B2c retry 0 failures")
        assertEq(api:getSymbolCount(), 0, "B2c symbol removed on retry")
        assertEq(tr:getCount(), 0, "B2c tracker empty")
    end

    -- --- I4: Illiterate trait masks text to "?" -> unreliable, never mis-deleted ---
    do
        local api = createRealisticB42SymbolsMock()
        local tr = Tracker.new()
        local a = api:addTranslatedText("?", "text-note", 100, 100)
        local rec, err = tr:track(api, a, { packId = "p", regionId = "r", symbolId = "illit" })
        assertEq(rec, nil, "I4 masked '?' text refused as unreliable fingerprint")
        assertTrue(err ~= nil, "I4 error returned")

        -- Also verify if symbol becomes masked AFTER tracking (e.g. trait/runtime change), cleanup preserves it
        local normal = api:addTranslatedText("SafeHouse", "text-note", 200, 200)
        assertTrue(tr:track(api, normal, { packId = "p", regionId = "r", symbolId = "n" }) ~= nil, "I4 track normal")
        normal._translated = "?????????"
        local remIllit = tr:cleanup(api)
        assertEq(remIllit, 0, "I4 newly masked symbol conservatively preserved")
    end

    -- --- I5: ModIndex partial Java List enumeration failure disables normalized fallback ---
    do
        local brokenList = {
            size = function() return 2 end,
            get = function(_, i)
                if i == 0 then return "a-b" end
                error("boom get(1)")
            end,
        }
        local idx = ModIndex.build(brokenList)
        assertFalse(idx.complete, "I5 index marked incomplete")
        assertTrue(ModIndex.isAnyActivated({ "a-b" }, idx), "I5 exact match still works")
        assertFalse(ModIndex.isAnyActivated({ "a.b" }, idx), "I5 normalized fallback disabled when incomplete")
    end

    -- --- I1, I2, I3: Legacy unbound state, transient I/O state recovery, budget non-eviction ---
    do
        PackManager.reset()
        local memFiles = {}
        local memStates = '{"x":{"enabled":true,"regions":{"muldraugh":true}}}'
        local failReadStates = false

        Storage.setBackend({
            kind = "memory",
            listPacks = function()
                local out = {}
                for k, _ in pairs(memFiles) do out[#out + 1] = k end
                return out
            end,
            readPack = function(fname) return memFiles[fname] end,
            readStates = function()
                if failReadStates then return nil, "temporary I/O failure" end
                return memStates
            end,
            writeStates = function(str) memStates = str; return true end,
        })

        -- I1: Legacy unbound state (missing source/sourceId) MUST NOT auto-enable external file pack!
        memFiles["x.json"] = assert(Json.encode(makeValidPack("x")))
        assertTrue(PackManager.reload(), "I1 reload x.json")
        assertFalse(PackManager.isPackEnabled("x"), "I1 legacy unbound state does NOT enable x")
        assertEq(#PackManager.collectActiveSymbols({}), 0, "I1 legacy active=0")

        -- I2: Disk has enabled pack Y -> transient I/O error -> blocked write -> recovery preserves Y!
        PackManager.reset()
        memFiles = {
            ["x.json"] = assert(Json.encode(makeValidPack("x"))),
            ["y.json"] = assert(Json.encode(makeValidPack("y"))),
        }
        memStates = '{"y":{"enabled":true,"source":"file","sourceId":"y.json","regions":{"muldraugh":true}}}'
        failReadStates = true

        assertTrue(PackManager.reload(), "I2 reload packs during state I/O outage")
        assertEq(PackManager.getStatesLoadStatus(), "io_error", "I2 status is io_error")
        local blockedOk = PackManager.setPackEnabled("x", true)
        assertFalse(blockedOk, "I2 state write blocked during io_error so disk Y is not wiped")

        failReadStates = false
        assertTrue(PackManager.reload(), "I2 reload retries and recovers states")
        assertEq(PackManager.getStatesLoadStatus(), "ok", "I2 states recovered")
        assertTrue(PackManager.isPackEnabled("y"), "I2 disk pack Y preserved!")
        assertTrue(PackManager.setPackEnabled("x", true), "I2 enabling X now succeeds")
        assertTrue(PackManager.isPackEnabled("y") and PackManager.isPackEnabled("x"), "I2 both X and Y enabled")

        -- I3: Updating a.json from 2 -> 3 symbols under total budget 4 MUST NOT evict z.json (2 symbols)!
        PackManager.reset()
        memStates = nil
        memFiles = {
            ["a.json"] = assert(Json.encode(makeValidPack("pack_a"))),
            ["z.json"] = assert(Json.encode(makeValidPack("pack_z"))),
        }
        local savedBudget = Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET
        Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET = 4
        assertTrue(PackManager.reload(), "I3 initial load a(2) + z(2) = 4")

        local pAGrow = makeValidPack("pack_a")
        pAGrow.regions[1].symbols[3] = { id = "extra_3", kind = "texture", symbolId = "gas", x = 1, y = 1 }
        memFiles["a.json"] = assert(Json.encode(pAGrow))

        assertFalse(PackManager.reload(), "I3 oversized update reports budget error")
        local pa = PackManager.getPack("pack_a")
        local pz = PackManager.getPack("pack_z")
        assertTrue(pa ~= nil and pa.symbolCount == 2, "I3 a.json preserved at 2 symbols")
        assertTrue(pz ~= nil and pz.symbolCount == 2, "I3 sibling z.json NOT evicted!")
        Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET = savedBudget

        Storage.resetBackend()
        PackManager.reset()
    end

    -- --- JSON Nits: decode unsafe integer > 2^53-1 rejected, encode raw lone surrogate rejected ---
    do
        local vBig, eBig = Json.decode("9007199254740993")
        assertEq(vBig, nil, "Nit1 decode 9007199254740993 rejected")
        assertTrue(eBig ~= nil and eBig:find("safe") ~= nil, "Nit1 unsafe integer err")

        local vMax, eMax = Json.decode("9007199254740991")
        assertEq(eMax, nil, "Nit1 decode 2^53-1 still allowed")
        assertEq(vMax, 9007199254740991, "Nit1 2^53-1 value exact")

        if Json.IS_UTF16_STRING then
            local encBad, encErr = Json.encode(string.char(0xD800))
            assertEq(encBad, nil, "Nit2 encode lone UTF-16 surrogate rejected")
            assertTrue(encErr ~= nil, "Nit2 surrogate err")
        else
            local encBad, encErr = Json.encode(string.char(0xED, 0xA0, 0x80))
            assertEq(encBad, nil, "Nit2 encode invalid UTF-8 surrogate rejected")
            assertTrue(encErr ~= nil, "Nit2 utf8 err")
        end
    end
end)

-- =========================================================================
-- 12. P1a.3 Repros: B1 Claim Leak, B2 PendingRollback Retry, I1 ModStorage exists+nil
-- =========================================================================

runTest("12. P1a.3 repros: B1 zero orphan on failed claim, B2 pendingRollback retry, I1 ModStorage exists+nil", function()
    -- --- B1: 3 consecutive failed transactions with "?" or Illiterate masked text leave 0 symbols! ---
    do
        local api = createRealisticB42SymbolsMock()
        local tr = Tracker.new()
        assertFalse(Tracker.isTrackableText("?"), "B1 isTrackableText rejects '?'")
        assertTrue(Tracker.isTrackableText("SafeHouse"), "B1 isTrackableText accepts normal text")

        -- Raw claim path (exact Codex repro)
        for attempt = 1, 3 do
            local okTx = tr:applyTransaction(api, function(tx)
                local a = api:addTranslatedText("?", "text-note", 100, 100)
                tx.claim(a, { packId = "p", regionId = "r", symbolId = "q" })
                tx.finalize(a)
                return true
            end)
            assertFalse(okTx, "B1 raw attempt #" .. tostring(attempt) .. " fails")
            assertEq(api:getSymbolCount(), 0, "B1 raw attempt #" .. tostring(attempt) .. " leaves 0 symbols on map")
            assertEq(tr:getCount(), 0, "B1 raw attempt #" .. tostring(attempt) .. " leaves 0 tracked")
        end

        -- Controlled creator path under simulated Illiterate trait masking normal text to "???"
        local origAdd = api.addTranslatedText
        api.addTranslatedText = function(self, text, layerID, x, y)
            return origAdd(self, "?????????", layerID, x, y)
        end
        for attempt = 1, 3 do
            local okTx = tr:applyTransaction(api, function(tx)
                local sym = tx.createTranslatedText("SafeHouse", "text-note", 100, 100, { packId = "p", regionId = "r", symbolId = "s" })
                if sym then
                    sym:setScale(0.8)
                    tx.finalize(sym)
                end
                return true
            end)
            assertFalse(okTx, "B1 illiterate attempt #" .. tostring(attempt) .. " fails")
            assertEq(api:getSymbolCount(), 0, "B1 illiterate attempt #" .. tostring(attempt) .. " leaves 0 symbols")
            assertEq(tr:getCount(), 0, "B1 illiterate attempt #" .. tostring(attempt) .. " leaves 0 tracked")
        end
    end

    -- --- B2: Unfinalized symbol fails rollback remove -> retry cleanup() succeeds via pendingRollback ---
    do
        local api = createRealisticB42SymbolsMock()
        local tr = Tracker.new()
        local origRemove = api.removeSymbolByIndex
        api.removeSymbolByIndex = function() error("temp remove failure") end

        local okTx, _, rbFailed = tr:applyTransaction(api, function(tx)
            local s = tx.createTexture("car", 150, 150, { packId = "p", regionId = "r", symbolId = "c" })
            s:setScale(1.4)
            -- Style error happens BEFORE tx.finalize(s)!
            error("mid-styling failure")
        end)
        assertFalse(okTx, "B2 tx aborted")
        assertEq(rbFailed, 1, "B2 reports 1 rollback failure")
        assertEq(api:getSymbolCount(), 1, "B2 symbol still in api after temp remove fail")
        assertEq(tr:getCount(), 1, "B2 record retained with pendingRollback=true")

        -- Restore removeSymbolByIndex and retry cleanup()
        api.removeSymbolByIndex = origRemove
        local rem, _, reused, failed = tr:cleanup(api)
        assertEq(rem, 1, "B2 retry cleanup removes pendingRollback unfinalized symbol")
        assertEq(reused, 0, "B2 not misclassified as reused")
        assertEq(failed, 0, "B2 0 failures on retry")
        assertEq(api:getSymbolCount(), 0, "B2 map clean")
        assertEq(tr:getCount(), 0, "B2 tracker empty")
    end

    -- --- I1: Real getModStorage() where exists()==true and reader()==nil (Java IOException) ---
    do
        Storage.resetBackend()
        PackManager.reset()
        local savedGetModStorage = _G.getModStorage
        local function makeReader(str)
            local lines = {}
            for line in (str .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
            local i = 0
            return {
                readLine = function() i = i + 1; return lines[i] end,
                close = function() end,
            }
        end

        local disk = {
            ["packs/x.json"] = assert(Json.encode(makeValidPack("x"))),
            ["packs/y.json"] = assert(Json.encode(makeValidPack("y"))),
            ["pack_states.json"] = '{"y":{"enabled":true,"source":"file","sourceId":"y.json","regions":{"muldraugh":true}}}',
        }
        local readerReturnsNil = true

        _G.getModStorage = function()
            return {
                list = function(_, dir)
                    local arr = { "x.json", "y.json" }
                    return { size = function() return #arr end, get = function(_, idx) return arr[idx + 1] end }
                end,
                exists = function(_, path) return disk[path] ~= nil end,
                reader = function(_, path)
                    if path == "pack_states.json" and readerReturnsNil then
                        return nil -- Simulates real B42 ModStorage.reader() catching IOException!
                    end
                    if disk[path] then return makeReader(disk[path]) end
                    return nil
                end,
                writer = function(_, path)
                    local buf = {}
                    return {
                        write = function(_, s) buf[#buf + 1] = s end,
                        close = function() disk[path] = table.concat(buf) end,
                    }
                end,
            }
        end

        assertTrue(PackManager.reload(), "I1 reload packs while ModStorage.reader returns nil")
        assertEq(PackManager.getStatesLoadStatus(), "io_error", "I1 exists=true + reader=nil MUST be io_error")
        assertFalse(PackManager.setPackEnabled("x", true), "I1 save blocked so disk Y is NOT overwritten")

        readerReturnsNil = false
        assertTrue(PackManager.reload(), "I1 reload recovers once ModStorage.reader works again")
        assertEq(PackManager.getStatesLoadStatus(), "ok", "I1 recovered to ok")
        assertTrue(PackManager.isPackEnabled("y"), "I1 original pack Y recovered intact")
        assertTrue(PackManager.setPackEnabled("x", true), "I1 enabling X succeeds after recovery")
        assertTrue(PackManager.isPackEnabled("x") and PackManager.isPackEnabled("y"), "I1 both X and Y preserved")

        _G.getModStorage = savedGetModStorage
        PackManager.reset()
    end
end)

runTest("13. Tracker preserves a retryable batch on uncertain identity and partial enumeration",function()
    local api=createRealisticB42SymbolsMock()
    local tr=Tracker.new()
    local a=api:addTexture("car",10,20)
    local b=api:addTexture("car",20,30)
    local calls=0
    local original=a.getScale
    a.getScale=function(self) calls=calls+1;return original(self) end
    assertTrue(tr:track(api,a,{})~=nil)
    assertEq(calls,1,"only read style after finalize")
    assertTrue(tr:track(api,b,{})~=nil)
    local function blocked()
        local removed,pruned,reused,failed=tr:cleanup(api)
        assertEq(removed+pruned+reused,0)
        assertEq(failed,1)
        assertEq(api:getSymbolCount(),2)
        assertEq(tr:getCount(),2)
    end
    a.getScale=function() error("transient read") end
    blocked()
    a.getScale=original
    assertEq(Tracker.buildBaseFingerprint(a),"texture:tex|3:car:1000:2000")
    for _,field in ipairs({"getWorldX","getWorldY","isText","isTexture","getSymbolID",
        "getRed","getGreen","getBlue","getAlpha","getScale","getRotation","getAnchorX","getAnchorY",
        "getMinZoom","getMaxZoom","isMatchPerspective","isApplyZoom"}) do
        local old=a[field]
        a[field]=function() error("read error") end
        blocked()
        a[field]=function() return nil end
        blocked()
        a[field]=old
    end
    local get=api.getSymbolByIndex
    api.getSymbolByIndex=function(self,i) if i~=1 then return get(self,i) end end
    blocked()
    api.getSymbolByIndex=get
    b:setUserDefined(true)
    assertEq(tr:cleanup(api),1)
    assertEq(api:getSymbolByIndex(0),b,"player symbol preserved")
    for _,method in ipairs({"getSymbolCount","getSymbolByIndex","isShared"}) do
        local target=api
        local prior
        local ok,_,failed=tr:applyTransaction(api,function(tx)
            local sym=tx.createTexture("car",1,2,{})
            if method=="isShared" then target=sym end
            prior=target[method]
            target[method]=function() error("transient rollback read") end
            return false
        end)
        assertFalse(ok)
        assertEq(failed,1,method)
        assertEq(tr:getCount(),1)
        target[method]=prior
        assertEq(tr:cleanup(api),1)
        assertEq(api:getSymbolCount(),1)
        assertEq(api:getSymbolByIndex(0),b)
    end
end)

print("ALL " .. tostring(passed) .. " P1a.3 RUNTIME TESTS PASSED!")
