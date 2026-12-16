-- Comprehensive P1a runtime test suite (pure ASCII Lua source).
-- Designed to run identically under BOTH PZ's real Kahlua2 VM (UTF-16 strings)
-- and standard Lua 5.1 (UTF-8 byte strings).

if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;" .. package.path
end

local Json = require("CML_Json")
local Schema = require("CML_PackSchema")
local Storage = require("CML_Storage")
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

    -- Empty container round-trip
    local encEmpty, encErr = Json.encode({ arr = Json.array(), obj = Json.object() })
    assertEq(encErr, nil, "encode empty containers")
    assertEq(encEmpty, '{"arr":[],"obj":{}}', "empty array vs object preserved")
end)

-- =========================================================================
-- 2. JSON Unicode (Dual-Runtime Kahlua2 UTF-16 & Lua 5.1 UTF-8)
-- =========================================================================

runTest("2. JSON Unicode: \\uXXXX, surrogate pairs, Emoji, BOM, lone surrogates", function()
    -- Decode \u4E2D\u6587 ("ZhongWen") and surrogate pair \uD83D\uDE00 (Grinning Face Emoji)
    local d, err = Json.decode('{"cn":"\\u4E2D\\u6587","emoji":"\\uD83D\\uDE00"}')
    assertEq(err, nil, "unicode decode")

    if CML_JAVA_FIXTURES then
        -- Authentic Java UTF-16 comparison inside Kahlua2 VM
        assertTrue(Json.IS_UTF16_STRING, "Kahlua2 detected as UTF-16 runtime")
        assertEq(d.cn, CML_JAVA_FIXTURES.CN_ZHONGWEN, "Kahlua2 \\u4E2D\\u6587 matches Java UTF-16")
        assertEq(d.emoji, CML_JAVA_FIXTURES.EMOJI_GRIN, "Kahlua2 surrogate pair matches Java Emoji")

        -- BOM-prefixed authentic Java JSON
        local bomVal, bomErr = Json.decode(CML_JAVA_FIXTURES.BOM_JSON)
        assertEq(bomErr, nil, "BOM JSON decode")
        assertEq(bomVal.raw, CML_JAVA_FIXTURES.CN_MULDRAUGH, "raw Chinese preserved")
        assertEq(bomVal.esc, CML_JAVA_FIXTURES.CN_ZHONGWEN, "escaped Chinese matches")
        assertEq(bomVal.emoji, CML_JAVA_FIXTURES.EMOJI_GRIN, "escaped Emoji matches")

        -- Encoded output must NOT have leading BOM and must round-trip cleanly
        local reEnc, reErr = Json.encode(bomVal)
        assertEq(reErr, nil, "re-encode unicode")
        assertTrue(string.byte(reEnc, 1) == 123, "encoded output starts with '{' (no BOM)")
        local rt, rtErr = Json.decode(reEnc)
        assertEq(rtErr, nil, "round-trip unicode decode")
        assertEq(rt.raw, CML_JAVA_FIXTURES.CN_MULDRAUGH, "round-trip raw Chinese")
        assertEq(rt.emoji, CML_JAVA_FIXTURES.EMOJI_GRIN, "round-trip emoji")
    else
        -- Standard Lua 5.1 UTF-8 byte sequence check
        assertFalse(Json.IS_UTF16_STRING, "Lua 5.1 detected as UTF-8 byte runtime")
        local expectedCn = string.char(0xE4, 0xB8, 0xAD, 0xE6, 0x96, 0x87)
        local expectedEmoji = string.char(0xF0, 0x9F, 0x98, 0x80)
        assertEq(d.cn, expectedCn, "Lua 5.1 UTF-8 Chinese bytes")
        assertEq(d.emoji, expectedEmoji, "Lua 5.1 UTF-8 Emoji bytes")

        local bomUtf8 = string.char(0xEF, 0xBB, 0xBF) .. '{"k":"v"}'
        local bv, bErr = Json.decode(bomUtf8)
        assertEq(bErr, nil, "Lua 5.1 UTF-8 BOM decode")
        assertEq(bv.k, "v", "BOM stripped")
    end

    -- Reject lone high surrogate, lone low surrogate, and invalid second surrogate
    local v1, e1 = Json.decode('"\\uD83D"')
    assertEq(v1, nil, "lone high surrogate rejected")
    assertTrue(e1 ~= nil, "lone high err")

    local v2, e2 = Json.decode('"\\uDE00"')
    assertEq(v2, nil, "lone low surrogate rejected")
    assertTrue(e2 ~= nil, "lone low err")

    local v3, e3 = Json.decode('"\\uD83D\\u0041"')
    assertEq(v3, nil, "high surrogate + non-low rejected")
    assertTrue(e3 ~= nil, "bad surrogate pair err")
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

    -- Max depth exceeded (33 nested arrays > 32)
    local deep = string.rep("[", 33) .. string.rep("]", 33)
    local dv, derr = Json.decode(deep)
    assertEq(dv, nil, "depth > 32 rejected")
    assertTrue(derr:find("depth") ~= nil, "depth error message")

    -- Max length exceeded
    local lv, lerr = Json.decode('{"a":"1234567890"}', { maxLength = 10 })
    assertEq(lv, nil, "maxLength exceeded rejected")
    assertTrue(lerr:find("max length") ~= nil, "length error message")
end)

-- =========================================================================
-- 4. JSON Encoder Safety: Cycles, Sparse Arrays, Mixed Tables, Float Round-Trip
-- =========================================================================

runTest("4. JSON encoder rejects cycles, sparse arrays, mixed tables, NaN/Inf; floats round-trip", function()
    -- Cycle
    local cyc = {}
    cyc.self = cyc
    local s1, e1 = Json.encode(cyc)
    assertEq(s1, nil, "cycle rejected")
    assertTrue(e1:find("circular") ~= nil, "cycle err")

    -- Sparse array
    local sparse = { [1] = "a", [3] = "c" }
    local s2, e2 = Json.encode(sparse)
    assertEq(s2, nil, "sparse array rejected")
    assertTrue(e2:find("sparse") ~= nil, "sparse err")

    -- Mixed table
    local mixed = { [1] = "a", key = "b" }
    local s3, e3 = Json.encode(mixed)
    assertEq(s3, nil, "mixed table rejected")
    assertTrue(e3:find("mixes") ~= nil, "mixed err")

    -- Non-finite numbers
    local huge = math.huge or (1 / 0)
    local s4, e4 = Json.encode({ x = huge })
    assertEq(s4, nil, "Infinity rejected")
    local s5, e5 = Json.encode({ x = 0 / 0 })
    assertEq(s5, nil, "NaN rejected")

    -- Float round-trip
    local nums = { a = 0, b = -0.125, c = 10760.5, d = 0.000123456, e = 24.0 }
    local enc, err = Json.encode(nums)
    assertEq(err, nil, "encode floats")
    local dec, derr = Json.decode(enc)
    assertEq(derr, nil, "decode floats")
    assertEq(dec.a, 0, "0")
    assertEq(dec.b, -0.125, "-0.125")
    assertEq(dec.c, 10760.5, "10760.5")
    assertTrue(math.abs(dec.d - 0.000123456) < 1e-12, "small float")
    assertEq(dec.e, 24, "24")
end)

-- =========================================================================
-- 5. Pack Schema v1 Validation & Normalization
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
                scope = { type = "vanilla", modIds = {} },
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

runTest("5. Schema v1: valid normalization + rejection of invalid fields & limits", function()
    local norm, err = Schema.validatePack(makeValidPack("valid_1"))
    assertEq(err, nil, "valid pack passes")
    assertEq(norm.packId, "valid_1", "packId")
    assertEq(norm.symbolCount, 2, "symbolCount")
    local s1 = norm.regions[1].symbols[1]
    assertEq(s1.uid, "valid_1/muldraugh/txt_1", "canonical uid")
    assertEq(s1.anchorX, 0.25, "anchorX preserved")
    assertEq(s1.anchorY, 0.75, "anchorY preserved")
    assertEq(s1.matchPerspective, true, "matchPerspective preserved")
    assertEq(s1.applyZoom, false, "applyZoom preserved")
    assertEq(s1.rotation, 15.0, "rotation preserved")

    -- Invalid schemaVersion
    local n1, e1 = Schema.validatePack(makeValidPack("p1", { schemaVersion = 2 }))
    assertEq(n1, nil, "version 2 rejected")

    -- Unsafe packId (path traversal)
    local n2, e2 = Schema.validatePack(makeValidPack("../evil"))
    assertEq(n2, nil, "path traversal packId rejected")

    -- Numeric workshopId rejected (must be decimal string)
    local pBadWid = makeValidPack("p_wid")
    pBadWid.requiredIconMods[1].workshopId = 2701170568
    local n3 = Schema.validatePack(pBadWid)
    assertEq(n3, nil, "numeric workshopId rejected")

    -- scope.type == "mod" with empty modIds rejected
    local pBadScope = makeValidPack("p_scope")
    pBadScope.regions[1].scope = { type = "mod", modIds = {} }
    local n4, e4 = Schema.validatePack(pBadScope)
    assertEq(n4, nil, "mod scope with empty modIds rejected")
    assertTrue(e4:find("modIds") ~= nil, "modIds error msg")

    -- Duplicate region id rejected
    local pDupReg = makeValidPack("p_dupreg")
    pDupReg.regions[2] = pDupReg.regions[1]
    assertEq(Schema.validatePack(pDupReg), nil, "duplicate region id rejected")

    -- Duplicate symbol id rejected
    local pDupSym = makeValidPack("p_dupsym")
    pDupSym.regions[1].symbols[2].id = "txt_1"
    assertEq(Schema.validatePack(pDupSym), nil, "duplicate symbol id rejected")

    -- Missing text for text kind, missing symbolId for texture kind
    local pNoText = makeValidPack("p_notext")
    pNoText.regions[1].symbols[1].text = ""
    assertEq(Schema.validatePack(pNoText), nil, "empty text rejected")

    local pNoSym = makeValidPack("p_nosym")
    pNoSym.regions[1].symbols[2].symbolId = nil
    assertEq(Schema.validatePack(pNoSym), nil, "missing symbolId rejected")

    -- Invalid style: minZoom > maxZoom, scale <= 0, RGBA out of bounds
    local pZoom = makeValidPack("p_zoom")
    pZoom.regions[1].symbols[1].minZoom = 18
    pZoom.regions[1].symbols[1].maxZoom = 12
    assertEq(Schema.validatePack(pZoom), nil, "minZoom > maxZoom rejected")

    local pScale = makeValidPack("p_scale")
    pScale.regions[1].symbols[1].scale = 0
    assertEq(Schema.validatePack(pScale), nil, "scale <= 0 rejected")

    local pRgba = makeValidPack("p_rgba")
    pRgba.regions[1].symbols[1].r = 1.5
    assertEq(Schema.validatePack(pRgba), nil, "r > 1 rejected")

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
-- 6. Storage Layer: ModStorage Primary, Legacy Fallback, Corruption & Errors
-- =========================================================================

runTest("6. Storage: ModStorage primary (Java List), legacy fallback, corruption & write errors", function()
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

    -- 6a. ModStorage with Java-like List (0-indexed get(i) + size())
    local msFiles = {
        ["packs/alpha.json"] = '{"ok":true}',
        ["pack_states.json"] = '{"alpha":{"enabled":true,"regions":{"r1":true}}}',
    }
    local writtenStates = nil
    _G.getModStorage = function()
        return {
            list = function(_, dir)
                assertEq(dir, "packs", "ModStorage list dir")
                local arr = { "alpha.json", "readme.txt", "../escape.json", "beta.JSON" }
                return {
                    size = function() return #arr end,
                    get = function(_, i) return arr[i + 1] end,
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
                    close = function() writtenStates = table.concat(buf) end,
                }
            end,
        }
    end

    assertEq(Storage.getBackendKind(), "mod_storage", "detects ModStorage")
    local listed, lErr = Storage.listPacks()
    assertEq(lErr, nil, "ModStorage list ok")
    assertEq(#listed, 2, "only safe .json files returned")
    assertEq(listed[1], "alpha.json", "sorted 1")
    assertEq(listed[2], "beta.JSON", "sorted 2")

    local content, rErr = Storage.readPack("alpha.json")
    assertEq(rErr, nil, "ModStorage read ok")
    assertEq(content, '{"ok":true}', "ModStorage content")

    -- Unsafe filename rejected
    local badC, badErr = Storage.readPack("../secret.json")
    assertEq(badC, nil, "traversal rejected")
    assertTrue(badErr ~= nil, "traversal err")

    local st, stErr = Storage.loadStates()
    assertEq(stErr, nil, "states loaded")
    assertEq(st.alpha.enabled, true, "alpha enabled")
    assertEq(st.alpha.regions.r1, true, "r1 enabled")

    local saveOk, saveErr = Storage.saveStates(st)
    assertTrue(saveOk, "states saved")
    assertEq(saveErr, nil, "no save err")
    assertTrue(writtenStates ~= nil and writtenStates:find('"alpha"') ~= nil, "encoded JSON written")

    -- 6b. Corrupted pack_states.json handled gracefully
    msFiles["pack_states.json"] = "{corrupted json"
    local badSt, badStErr = Storage.loadStates()
    assertTrue(type(badSt) == "table", "returns empty table on corruption")
    assertTrue(badStErr ~= nil and badStErr:find("corrupted") ~= nil, "reports corruption error")

    -- 6c. Legacy fallback when getModStorage is nil
    _G.getModStorage = nil
    _G.listFilesInZomboidLuaDirectory = function(dir)
        assertEq(dir, "CustomMapLabels/packs", "legacy dir")
        return { "legacy_pack.json" }
    end
    _G.getFileReader = function(path)
        if path == "CustomMapLabels/packs/legacy_pack.json" then
            return makeMockReader('{"legacy":1}')
        end
        return nil
    end
    _G.getFileWriter = function() return nil end -- simulate write failure

    assertEq(Storage.getBackendKind(), "legacy", "detects legacy fallback")
    local legList = Storage.listPacks()
    assertEq(#legList, 1, "legacy list")
    assertEq(legList[1], "legacy_pack.json", "legacy filename")
    local legTxt = Storage.readPack("legacy_pack.json")
    assertEq(legTxt, '{"legacy":1}', "legacy read")

    local missSt, missErr = Storage.loadStates()
    assertEq(missErr, nil, "missing states file is not an error")
    local missCount = 0
    for _ in pairs(missSt) do missCount = missCount + 1 end
    assertEq(missCount, 0, "missing states -> empty table")

    local failSave, failSaveErr = Storage.saveStates({})
    assertFalse(failSave, "write failure returns false")
    assertTrue(failSaveErr ~= nil, "write failure error message")

    -- 6d. No storage API available
    _G.listFilesInZomboidLuaDirectory = nil
    _G.getFileReader = nil
    _G.getFileWriter = nil
    assertEq(Storage.getBackendKind(), "none", "detects unavailable backend")
    local noList, noListErr = Storage.listPacks()
    assertEq(noList, nil, "listPacks nil when unavailable")
    assertTrue(noListErr ~= nil, "listPacks err")

    -- Restore globals
    _G.getModStorage = savedGetModStorage
    _G.listFilesInZomboidLuaDirectory = savedListLegacy
    _G.getFileReader = savedReaderLegacy
    _G.getFileWriter = savedWriterLegacy
end)

-- =========================================================================
-- 7. PackManager: Default-Off, Conflicts, Atomic Hot-Reload, Active Collection
-- =========================================================================

runTest("7. PackManager: default-off external packs, conflicts, atomic reload, strict mod matching", function()
    PackManager.reset()
    local memFiles = {}
    local memStates = nil
    local failScan = false

    Storage.setBackend({
        kind = "memory",
        listPacks = function()
            if failScan then return nil, "simulated I/O failure" end
            local out = {}
            for k, _ in pairs(memFiles) do table.insert(out, k) end
            return out
        end,
        readPack = function(fname)
            return memFiles[fname]
        end,
        readStates = function()
            return memStates
        end,
        writeStates = function(str)
            memStates = str
            return true
        end,
    })

    -- File pack trying to force defaultEnabled=true MUST stay disabled by default!
    if CML_JAVA_FIXTURES then
        memFiles["cn_pack.json"] = CML_JAVA_FIXTURES.RAW_CN_PACK_JSON
    else
        local pExt = makeValidPack("cn_fixture", { defaultEnabled = true })
        pExt.regions[1].defaultEnabled = true
        memFiles["cn_pack.json"] = assert(Json.encode(pExt))
    end

    -- Mod-scoped pack with workshopId (must NOT match by workshopId alone!)
    local pMod = makeValidPack("mod_guide")
    pMod.regions[1].id = "custom_town"
    pMod.regions[1].scope = {
        type = "mod",
        modIds = { "MyCustomMap_B42" },
        workshopId = "3528889511",
    }
    memFiles["mod_guide.json"] = assert(Json.encode(pMod))

    -- Register an API pack separately
    local pApi = makeValidPack("api_pack", { defaultEnabled = true })
    pApi.regions[1].defaultEnabled = true
    local regOk, regErr = PackManager.registerPack(pApi, "thirdparty_mod")
    assertTrue(regOk, "API pack registered: " .. tostring(regErr))

    -- Duplicate API registration from a different source tag MUST be rejected
    local dupApiOk = PackManager.registerPack(pApi, "other_mod")
    assertFalse(dupApiOk, "cross-source duplicate API packId rejected")

    -- Initial reload
    local okReload = PackManager.reload()
    assertTrue(okReload, "initial reload clean")
    assertEq(#PackManager.getPacks(), 3, "1 API + 2 file packs loaded")

    -- Verify default-off policy on external file pack even though JSON had defaultEnabled=true
    assertFalse(PackManager.isPackEnabled("cn_fixture"), "external pack forced off by default")
    assertFalse(PackManager.isRegionEnabled("cn_fixture", "muldraugh"), "external region forced off by default")
    assertTrue(PackManager.isPackEnabled("api_pack"), "API pack honors defaultEnabled=true")

    -- Enable external pack & region -> persists to storage
    assertTrue(PackManager.setPackEnabled("cn_fixture", true), "enable cn_fixture")
    assertTrue(PackManager.setRegionEnabled("cn_fixture", "muldraugh", true), "enable region")
    assertTrue(memStates ~= nil and memStates:find("cn_fixture") ~= nil, "states persisted")

    -- Enable mod_guide & check strict mod matching (unmatched mod -> 0 symbols, matched mod -> 2 symbols)
    assertTrue(PackManager.setPackEnabled("mod_guide", true), "enable mod_guide")
    assertTrue(PackManager.setRegionEnabled("mod_guide", "custom_town", true), "enable custom_town")

    local symsNoMod = PackManager.collectActiveSymbols({ "UnrelatedMod" })
    -- api_pack (2) + cn_fixture (2) = 4; mod_guide excluded
    assertEq(#symsNoMod, 4, "mod_guide inactive without matching modId")

    local symsWithSlashMod = PackManager.collectActiveSymbols({ "\\MyCustomMap_B42" })
    assertEq(#symsWithSlashMod, 6, "mod_guide active with leading-slash modId")

    -- Cross-source conflict: file trying to hijack api_pack ID must fail & leave API pack intact
    memFiles["hijack.json"] = assert(Json.encode(makeValidPack("api_pack")))
    local hijackOk = PackManager.reload()
    assertFalse(hijackOk, "conflict reload reports error")
    local _, ownerSrc = PackManager.getPack("api_pack")
    assertEq(ownerSrc, "api", "API pack retains ownership against file hijack")
    memFiles["hijack.json"] = nil

    -- Broken update to an existing file MUST preserve last-good snapshot!
    memFiles["mod_guide.json"] = "{ broken json update"
    local brokenOk = PackManager.reload()
    assertFalse(brokenOk, "broken file reports error")
    local keptPack = PackManager.getPack("mod_guide")
    assertTrue(keptPack ~= nil and keptPack.symbolCount == 2, "last-good snapshot preserved on bad update")
    local diags = PackManager.getDiagnostics()
    assertTrue(#diags >= 1 and diags[1].source == "mod_guide.json", "diagnostic names offending file")

    -- Directory scan failure MUST preserve entire previous snapshot!
    failScan = true
    local scanOk = PackManager.reload()
    assertFalse(scanOk, "scan failure returns false")
    assertEq(#PackManager.getPacks(), 3, "all 3 packs preserved on scan failure")
    failScan = false

    -- Deleting a file MUST cleanly revoke it while keeping API pack untouched
    memFiles["mod_guide.json"] = nil
    local delOk = PackManager.reload()
    assertTrue(delOk, "reload after deletion succeeds")
    assertEq(PackManager.getPack("mod_guide"), nil, "deleted file pack revoked")
    assertTrue(PackManager.getPack("api_pack") ~= nil, "API pack untouched by reload")
    assertTrue(PackManager.getPack("cn_fixture") ~= nil, "other file pack remains")

    Storage.resetBackend()
    PackManager.reset()
end)

-- =========================================================================
-- 8. SymbolTracker: Realistic B42 PooledObject Mock, Protection, Rollback & Perf
-- =========================================================================

local function createRealisticB42SymbolsMock()
    local list = {}
    local pool = {}

    local function allocWrapper()
        local obj = table.remove(pool)
        if not obj then
            obj = {}
        end
        return obj
    end

    local function initSymbol(obj, kind, x, y, extra)
        -- Real B42 WorldMapBaseSymbol starts with userDefined = true!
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
            untranslated = nil, -- Real B42: getUntranslatedText() returns nil for translated text!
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
        local obj = initSymbol(allocWrapper(), "texture", x, y, {
            symbolID = symbolId,
        })
        table.insert(list, obj)
        return obj
    end

    function api:getSymbolCount()
        return #list
    end

    function api:getSymbolByIndex(idx)
        return list[idx + 1]
    end

    function api:removeSymbolByIndex(idx)
        local removed = table.remove(list, idx + 1)
        if removed then
            -- Simulate PooledObject.release() returning wrapper to pool!
            table.insert(pool, removed)
        end
    end

    function api:reinitDefaultAnnotations()
        for i = #list, 1, -1 do
            if not list[i]:isUserDefined() then
                local removed = table.remove(list, i)
                table.insert(pool, removed)
            end
        end
    end

    return api
end

runTest("8. SymbolTracker: protection of player/shared/third-party symbols & PooledObject reuse", function()
    local api = createRealisticB42SymbolsMock()
    local tr = Tracker.new()

    -- Pre-existing protected symbols at EXACT SAME coordinates & text/icon as CML symbols:
    local playerNote = api:addTranslatedText("Scrapyard", "text-note", 10760, 10485)
    assertTrue(playerNote:isUserDefined(), "newly added player note starts userDefined=true")

    local sharedNote = api:addTranslatedText("Scrapyard", "text-note", 10760, 10485)
    sharedNote:setUserDefined(false)
    sharedNote:setShared(true)

    local thirdPartyIcon = api:addTexture("car", 10760, 10510)
    thirdPartyIcon:setUserDefined(false)

    -- CML adds its own plain text and texture at the exact same coords
    local cmlText = api:addTranslatedText("Scrapyard", "text-note", 10760, 10485)
    tr:claim(api, cmlText, { packId = "p1", regionId = "r1", symbolId = "s1", kind = "text" })
    cmlText:setScale(0.75)
    cmlText:setRGBA(0.1, 0.1, 0.1, 1.0)
    tr:finalize(api, cmlText)
    assertFalse(cmlText:isUserDefined(), "CML symbol immediately marked userDefined=false")

    local cmlIcon = api:addTexture("car", 10760, 10510)
    tr:claim(api, cmlIcon, { packId = "p1", regionId = "r1", symbolId = "s2", kind = "texture" })
    cmlIcon:setScale(0.7)
    tr:finalize(api, cmlIcon)

    assertEq(api:getSymbolCount(), 5, "3 foreign + 2 CML symbols")
    assertEq(tr:getCount(), 2, "tracker tracks 2 CML symbols")

    -- Simulate PooledObject reuse:
    -- External code removes cmlIcon (putting its exact Lua table back into the pool!),
    -- then a third-party mod calls addTexture("gun", 9000, 9000) which pops the EXACT SAME wrapper!
    api:removeSymbolByIndex(4) -- removes cmlIcon
    local recycledThirdParty = api:addTexture("gun", 9000, 9000)
    recycledThirdParty:setUserDefined(false)
    assertTrue(recycledThirdParty == cmlIcon, "mock verified PooledObject wrapper was recycled")

    -- Cleanup MUST remove ONLY cmlText, detect recycledThirdParty mismatch & PRESERVE it + all 3 other foreign symbols!
    local removed, pruned, reused = tr:cleanup(api)
    assertEq(removed, 1, "only genuine cmlText removed")
    assertEq(reused, 1, "recycled PooledObject detected and preserved")
    assertEq(tr:getCount(), 0, "tracker cleanly emptied")
    assertEq(api:getSymbolCount(), 4, "player + shared + thirdPartyIcon + recycledThirdParty ALL preserved")
    assertEq(api:getSymbolByIndex(0), playerNote, "playerNote intact")
    assertEq(api:getSymbolByIndex(1), sharedNote, "sharedNote intact")
    assertEq(api:getSymbolByIndex(2), thirdPartyIcon, "thirdPartyIcon intact")
    assertEq(api:getSymbolByIndex(3), recycledThirdParty, "recycledThirdParty intact")
end)

runTest("9. SymbolTracker: transaction rollback, reinitDefaultAnnotations pruning, and API swap", function()
    local api1 = createRealisticB42SymbolsMock()
    local tr = Tracker.new()

    -- Pre-existing CML symbol from earlier committed batch
    local existing = api1:addTexture("gas", 1000, 1000)
    tr:track(api1, existing, { packId = "base", regionId = "r1", symbolId = "g1", kind = "texture" })
    assertEq(api1:getSymbolCount(), 1, "1 pre-existing CML symbol")

    -- Failed transaction creates 2 symbols then throws: ONLY those 2 must be rolled back!
    local okTx, errTx = tr:applyTransaction(api1, function(tx)
        local a = api1:addTranslatedText("Temp A", "text-note", 2000, 2000)
        tx.claim(a, { packId = "bad", regionId = "r1", symbolId = "a" })
        tx.finalize(a)
        local b = api1:addTexture("car", 2010, 2010)
        tx.claim(b, { packId = "bad", regionId = "r1", symbolId = "b" })
        error("simulated styling error")
    end)
    assertFalse(okTx, "failed transaction returns false")
    assertTrue(errTx:find("simulated") ~= nil, "returns error reason")
    assertEq(api1:getSymbolCount(), 1, "batch symbols rolled back, pre-existing kept")
    assertEq(tr:getCount(), 1, "tracker count restored to 1")

    -- External reinitDefaultAnnotations clears non-user symbols -> cleanup prunes stale entries
    api1:reinitDefaultAnnotations()
    assertEq(api1:getSymbolCount(), 0, "reinit cleared non-user symbols")
    local rem, pruned = tr:cleanup(api1)
    assertEq(rem, 0, "nothing to remove")
    assertEq(pruned, 1, "stale entry pruned")
    assertEq(tr:getCount(), 0, "tracker empty after prune")

    -- API swap invalidates stale tracking without touching new API
    local sOld = api1:addTexture("gas", 1000, 1000)
    tr:track(api1, sOld, { packId = "p", regionId = "r", symbolId = "1" })
    local api2 = createRealisticB42SymbolsMock()
    local foreignOnApi2 = api2:addTexture("gas", 1000, 1000)
    foreignOnApi2:setUserDefined(false)

    local remSwap = tr:cleanup(api2)
    assertEq(remSwap, 0, "cross-API cleanup touches nothing")
    assertEq(api2:getSymbolCount(), 1, "api2 symbol untouched")
    assertEq(tr:getCount(), 0, "old records invalidated on API swap")
end)

runTest("10. Performance & stability: 2,000 symbols batch + 100 refresh cycles with zero growth", function()
    local api = createRealisticB42SymbolsMock()
    local tr = Tracker.new()

    -- Keep 1 permanent player symbol throughout
    local playerPin = api:addTranslatedText("Home", "text-note", 5000, 5000)

    -- 2,000-symbol pack JSON encode + decode + validate + track + cleanup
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

    local enc, encErr = Json.encode(bigPack)
    assertEq(encErr, nil, "encode 2000-symbol pack")
    local dec, decErr = Json.decode(enc)
    assertEq(decErr, nil, "decode 2000-symbol pack")
    local norm, valErr = Schema.validatePack(dec)
    assertEq(valErr, nil, "validate 2000-symbol pack")
    assertEq(norm.symbolCount, 2000, "2000 validated symbols")

    local okBatch = tr:applyTransaction(api, function(tx)
        for _, s in ipairs(norm.regions[1].symbols) do
            local obj
            if s.kind == "text" then
                obj = api:addTranslatedText(s.text, s.layerID, s.x, s.y)
            else
                obj = api:addTexture(s.symbolId, s.x, s.y)
            end
            tx.claim(obj, { packId = norm.packId, regionId = "muldraugh", symbolId = s.id, kind = s.kind })
            obj:setScale(s.scale)
            obj:setMinZoom(s.minZoom)
            tx.finalize(obj)
        end
    end)
    assertTrue(okBatch, "2000-symbol transaction succeeded")
    assertEq(api:getSymbolCount(), 2001, "1 player + 2000 CML")
    assertEq(tr:getCount(), 2000, "tracker has 2000")

    local removed2k = tr:cleanup(api)
    assertEq(removed2k, 2000, "all 2000 removed cleanly")
    assertEq(api:getSymbolCount(), 1, "only playerPin remains")

    -- 100 consecutive refresh cycles with 50 symbols -> zero symbol leak
    for cycle = 1, 100 do
        tr:cleanup(api)
        local okC = tr:applyTransaction(api, function(tx)
            for j = 1, 50 do
                local obj = api:addTexture("car", 1000 + j, 2000 + j)
                tx.claim(obj, { packId = "cycle", regionId = "r1", symbolId = "c_" .. tostring(j), kind = "texture" })
                obj:setScale(0.8)
                tx.finalize(obj)
            end
        end)
        assertTrue(okC, "cycle " .. tostring(cycle) .. " ok")
        assertEq(api:getSymbolCount(), 51, "no symbol leak on cycle " .. tostring(cycle))
        assertEq(tr:getCount(), 50, "tracker stable on cycle " .. tostring(cycle))
    end

    tr:cleanup(api)
    assertEq(api:getSymbolCount(), 1, "final cleanup leaves only playerPin")
    assertEq(api:getSymbolByIndex(0), playerPin, "playerPin survived 100 cycles")
end)

print("ALL " .. tostring(passed) .. " P1a RUNTIME TESTS PASSED!")
