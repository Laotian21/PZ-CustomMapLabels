-- End-to-end P1b runtime test suite (pure ASCII Lua source).
-- Verifies CML_Engine integration with CML_PackManager, CML_SymbolTracker, MapSymbolDefinitions,
-- reversible per-instance vanilla rewrites, active-only suppression, unified reloadAll, and Hooks.

if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;" .. package.path
end

local passed = 0
local function assertEq(actual, expected, msg)
    if actual ~= expected then
        error("ASSERT_EQ FAILED (" .. tostring(msg) .. "): expected [" .. tostring(expected) .. "], got [" .. tostring(actual) .. "]")
    end
end
local function assertTrue(cond, msg)
    if not cond then error("ASSERT_TRUE FAILED: " .. tostring(msg)) end
end
local function assertFalse(cond, msg)
    if cond then error("ASSERT_FALSE FAILED: " .. tostring(msg)) end
end
local function assertNear(actual, expected, eps, msg)
    if math.abs((actual or 0) - expected) > (eps or 1e-4) then
        error("ASSERT_NEAR FAILED (" .. tostring(msg) .. "): expected=" .. tostring(expected) .. ", actual=" .. tostring(actual))
    end
end

-- =========================================================================
-- 1. Realistic B42 Environment Mock (PooledObject + ModStorage + MapSymbolDefinitions)
-- =========================================================================

local registeredEvents = {}
local function makeEvent(name)
    registeredEvents[name] = {}
    return {
        Add = function(fn) table.insert(registeredEvents[name], fn) end,
    }
end
local function fireEvent(name, ...)
    for _, fn in ipairs(registeredEvents[name] or {}) do fn(...) end
end

Events = {
    OnGameBoot = makeEvent("OnGameBoot"),
    OnGameStart = makeEvent("OnGameStart"),
    OnMainMenuEnter = makeEvent("OnMainMenuEnter"),
}
MainScreen = { instance = { inGame = true } }

local activeModsList = {}
function getActivatedMods()
    return {
        size = function() return #activeModsList end,
        get = function(_, idx) return activeModsList[idx + 1] end,
    }
end

local translations = {
    MapLabel_Ashenwood = "Ashenwood CN",
    MapLabel_LouisvilleTrainStation = "Louisville Station CN",
    UI_CML_PanelTitle = "CML Title",
    UI_CML_Debug_MenuTitle = "Debug Menu",
    UI_CML_Debug_CopyJson = "Copy JSON",
    UI_CML_Debug_CopyLua = "Copy Lua",
    UI_CML_Debug_InspectNearby = "Inspect",
    UI_CML_Debug_ForceSync = "Force Sync",
}
function getTextOrNull(key) return translations[key] end
function getText(key) return translations[key] or key end

local debugFlag = false
function getDebug() return debugFlag end
function isClient() return false end
function getAccessLevel() return "none" end

-- MapSymbolDefinitions mock
local definedTextureSymbols = {
    car = true,
    gas = true,
    broken_tex = true, -- Defined in registry, but throws inside addTexture to test crash isolation!
}
MapSymbolDefinitions = {
    getInstance = function()
        return {
            getSymbolById = function(_, id)
                if definedTextureSymbols[id] then
                    return { id = id }
                end
                return nil
            end,
        }
    end,
}

-- ModOptions mock
PZAPI = { ModOptions = { Data = {}, Dict = {} } }
function PZAPI.ModOptions:create(modOptionsID, name)
    local panel = { modOptionsID = modOptionsID, name = name, data = {}, dict = {}, apply = function() end }
    function panel:addTitle(t) table.insert(self.data, { type = "title", name = t }) end
    function panel:addSeparator() table.insert(self.data, { type = "separator" }) end
    function panel:addTickBox(id, n, val, tt)
        local opt = { value = val }
        function opt:getValue() return self.value end
        function opt:setValue(v) self.value = v end
        self.dict[id] = opt
        return opt
    end
    function panel:addMultipleTickBox(id)
        local opt = { values = {} }
        function opt:addTickBox(nameKey, val) table.insert(self.values, { name = nameKey, value = val }) end
        function opt:getValue(idx) return self.values[idx].value end
        function opt:setValue(idx, val) self.values[idx].value = val end
        self.dict[id] = opt
        return opt
    end
    function panel:addSlider(id, n, minV, maxV, stepV, val)
        local opt = { value = val }
        function opt:getValue() return self.value end
        function opt:setValue(v) self.value = v end
        self.dict[id] = opt
        return opt
    end
    function panel:addComboBox(id)
        local opt = { values = {}, selected = 1 }
        function opt:addItem(k, isSel) table.insert(self.values, k); if isSel then self.selected = #self.values end end
        function opt:getValue() return self.selected end
        function opt:setValue(v) self.selected = v end
        self.dict[id] = opt
        return opt
    end
    function panel:addButton(id, n, tt, onclick)
        local opt = { onclick = onclick }
        self.dict[id] = opt
        return opt
    end
    self.Dict[modOptionsID] = panel
    return panel
end

-- Realistic B42 PooledObject WorldMapSymbolsV2 mock
local mapSymbols = {}
local symbolPool = {}

local function allocSym()
    return table.remove(symbolPool) or {}
end

local function initSym(obj, kind, x, y, extra)
    obj._kind = kind
    obj._x = x
    obj._y = y
    obj._user = true -- Real B42 default!
    obj._shared = false
    obj._r, obj._g, obj._b, obj._a = 0, 0, 0, 1
    obj._scale = 1.0
    obj._rot = 0.0
    obj._ax, obj._ay = 0.5, 0.5
    obj._mp = false
    obj._az = true
    obj._minZ, obj._maxZ = 0.0, 24.0
    obj._layerID = extra.layerID
    obj._untranslated = extra.untranslated
    obj._translated = extra.translated
    obj._symbolID = extra.symbolID

    obj.isText = function(self) return self._kind == "text" end
    obj.isTexture = function(self) return self._kind == "texture" end
    obj.getWorldX = function(self) return self._x end
    obj.getWorldY = function(self) return self._y end
    obj.isUserDefined = function(self) return self._user end
    obj.setUserDefined = function(self, v) self._user = (v == true) end
    obj.isShared = function(self) return self._shared end
    obj.setShared = function(self, v) self._shared = (v == true) end
    obj.getLayerID = function(self) return self._layerID end
    obj.getUntranslatedText = function(self) return self._untranslated end
    obj.getTranslatedText = function(self) return self._translated end
    obj.getSymbolID = function(self) return self._symbolID end
    obj.getRed = function(self) return self._r end
    obj.getGreen = function(self) return self._g end
    obj.getBlue = function(self) return self._b end
    obj.getAlpha = function(self) return self._a end
    obj.setRGBA = function(self, r, g, b, a) self._r, self._g, self._b, self._a = r, g, b, a end
    obj.getScale = function(self) return self._scale end
    obj.setScale = function(self, v) self._scale = v end
    obj.getRotation = function(self) return self._rot end
    obj.setRotation = function(self, v) self._rot = v end
    obj.getAnchorX = function(self) return self._ax end
    obj.getAnchorY = function(self) return self._ay end
    obj.setAnchor = function(self, ax, ay) self._ax, self._ay = ax, ay end
    obj.isMatchPerspective = function(self) return self._mp end
    obj.setMatchPerspective = function(self, v) self._mp = (v == true) end
    obj.isApplyZoom = function(self) return self._az end
    obj.setApplyZoom = function(self, v) self._az = (v == true) end
    obj.getMinZoom = function(self) return self._minZ end
    obj.setMinZoom = function(self, v) self._minZ = v end
    obj.getMaxZoom = function(self) return self._maxZ end
    obj.setMaxZoom = function(self, v) self._maxZ = v end
    return obj
end

local symAPI = {}
function symAPI:getSymbolCount() return #mapSymbols end
function symAPI:getSymbolByIndex(idx) return mapSymbols[idx + 1] end
function symAPI:removeSymbolByIndex(idx)
    local removed = table.remove(mapSymbols, idx + 1)
    if removed then table.insert(symbolPool, removed) end
end
function symAPI:addUntranslatedText(key, layerID, x, y)
    local s = initSym(allocSym(), "text", x, y, { untranslated = key, translated = key, layerID = layerID or "text-place" })
    table.insert(mapSymbols, s)
    return s
end
function symAPI:addTranslatedText(text, layerID, x, y)
    local s = initSym(allocSym(), "text", x, y, { untranslated = nil, translated = text, layerID = layerID or "text-note" })
    table.insert(mapSymbols, s)
    return s
end
function symAPI:addTexture(symbolId, x, y)
    if symbolId == "broken_tex" then
        error("simulated broken texture atlas")
    end
    local s = initSym(allocSym(), "texture", x, y, { symbolID = symbolId })
    table.insert(mapSymbols, s)
    return s
end
function symAPI:initDefaultAnnotations()
    -- Seed 2 different spellings sharing one vanilla rewriteKey + a third-party hardcoded "Ashenwood"
    local lv1 = self:addUntranslatedText("Louisville<br>Train Station", "text-building", 12500, 1500)
    lv1:setUserDefined(false)
    local lv2 = self:addUntranslatedText("Louisville<BR>Train Station", "text-building", 12600, 1600)
    lv2:setUserDefined(false)
    local ash = self:addUntranslatedText("Ashenwood", "text-town", 11500, 9500)
    ash:setUserDefined(false)
end
function symAPI:reinitDefaultAnnotations()
    for i = #mapSymbols, 1, -1 do
        if not mapSymbols[i]:isUserDefined() then
            table.insert(symbolPool, table.remove(mapSymbols, i))
        end
    end
    self:initDefaultAnnotations()
end

local mapAPI = {
    getSymbolsAPIv2 = function() return symAPI end,
    uiToWorldX = function(_, x, y) return x * 10 end,
    uiToWorldY = function(_, x, y) return y * 10 end,
    getZoomF = function() return 14.0 end,
}

local lastContextMenu = nil
ISContextMenu = {
    get = function()
        local menu = { options = {}, submenus = {} }
        function menu:addOption(label, target, fn) local o = { label = label, target = target, fn = fn }; table.insert(self.options, o); return o end
        function menu:addSubMenu(opt, sub) self.submenus[opt.label] = sub end
        lastContextMenu = menu
        return menu
    end,
    getNew = function()
        local sub = { options = {} }
        function sub:addOption(label, target, fn) local o = { label = label, target = target, fn = fn }; table.insert(self.options, o); return o end
        return sub
    end,
}

local initDataCalls = 0
ISWorldMap = {}
function ISWorldMap:getAbsoluteX() return 0 end
function ISWorldMap:getAbsoluteY() return 0 end
function ISWorldMap:initDataAndStyle()
    initDataCalls = initDataCalls + 1
    symAPI:initDefaultAnnotations()
end
function ISWorldMap:prerender() end
function ISWorldMap:onRightMouseUp() return false end
function ISWorldMap.ShowWorldMap(playerNum)
    if not ISWorldMap_instance then
        local inst = {
            playerNum = playerNum or 0,
            mapAPI = mapAPI,
            javaObject = { getAPIv3 = function() return mapAPI end },
        }
        setmetatable(inst, { __index = ISWorldMap })
        ISWorldMap_instance = inst
        ISWorldMap_instance:initDataAndStyle()
    end
end

-- =========================================================================
-- 2. Load Modules & Set Up Memory Storage Backend
-- =========================================================================

local Json = require("CML_Json")
local Storage = require("CML_Storage")
local PackManager = require("CML_PackManager")
local SymbolTracker = require("CML_SymbolTracker")
local Options = require("CML_Options")
local Engine = require("CML_Engine")
local Hooks = require("CML_Hooks")
local DebugTool = require("CML_DebugTool")

local memFiles = {}
local memStates = nil
Storage.setBackend({
    kind = "memory",
    listPacks = function()
        local out = {}
        for k, _ in pairs(memFiles) do out[#out + 1] = k end
        return out
    end,
    readPack = function(fname) return memFiles[fname] end,
    readStates = function() return memStates end,
    writeStates = function(str) memStates = str; return true end,
})

local function runTest(name, fn)
    fn()
    passed = passed + 1
    print("[PASS] " .. name)
end

local function countSymbols(pred)
    local n = 0
    for _, s in ipairs(mapSymbols) do
        if pred(s) then n = n + 1 end
    end
    return n
end

-- Boot once
fireEvent("OnGameBoot")
fireEvent("OnGameStart")

-- =========================================================================
-- Test 1: Pack Plain-Text & Texture Rendering + Zero Residue + Foreign Protection
-- =========================================================================

runTest("1. P1b pack rendering: plain text + texture, scaling, default-off & foreign protection", function()
    local labelText = (CML_JAVA_FIXTURES and CML_JAVA_FIXTURES.CN_MULDRAUGH) or "Muldraugh Scrapyard"
    local packJson = assert(Json.encode({
        schemaVersion = 1,
        packId = "guide_pack",
        name = "Guide Pack",
        defaultEnabled = true, -- Must still start OFF because it's an external file pack!
        regions = {
            {
                id = "muldraugh",
                name = "Muldraugh",
                defaultEnabled = true,
                scope = { type = "vanilla", modIds = Json.array() },
                symbols = {
                    { id = "t1", kind = "text", text = labelText, layerID = "text-note", x = 10760, y = 10485, scale = 0.8, rotation = 10, minZoom = 11, maxZoom = 22 },
                    { id = "i1", kind = "texture", symbolId = "car", x = 10760, y = 10510, scale = 0.7, minZoom = 11, maxZoom = 24 },
                },
            },
        },
    }))
    memFiles["guide.json"] = packJson

    -- Open world map -> triggers initDataAndStyle -> first sync discovers guide.json (default-off!)
    ISWorldMap.ShowWorldMap(0)

    -- Add protected foreign symbols at EXACT SAME coords & text/icon as guide_pack
    local playerNote = symAPI:addTranslatedText(labelText, "text-note", 10760, 10485)
    local sharedIcon = symAPI:addTexture("car", 10760, 10510)
    sharedIcon:setUserDefined(false)
    sharedIcon:setShared(true)
    local thirdPartyIcon = symAPI:addTexture("car", 10760, 10510)
    thirdPartyIcon:setUserDefined(false)

    assertEq(Engine.getLastSyncStats().packTextRendered, 0, "external pack starts disabled")
    assertEq(Engine.getLastSyncStats().packTextureRendered, 0, "external icons start disabled")

    -- Enable pack & region -> renders both plain text and car icon
    assertTrue(PackManager.setPackEnabled("guide_pack", true), "enable pack")
    assertTrue(PackManager.setRegionEnabled("guide_pack", "muldraugh", true), "enable region")
    Options.controls.scaleMultiplier:setValue(1.5)
    Engine.sync(ISWorldMap_instance)

    local stats = Engine.getLastSyncStats()
    assertEq(stats.packTextRendered, 1, "1 pack text rendered")
    assertEq(stats.packTextureRendered, 1, "1 pack texture rendered")

    -- Verify rendered pack text properties
    local cmlTextCount = countSymbols(function(s)
        return s:isText() and not s:isUserDefined() and s:getUntranslatedText() == nil and s:getTranslatedText() == labelText
    end)
    assertEq(cmlTextCount, 1, "rendered plain text with nil untranslatedText & exact text")

    -- Verify scale multiplier applied to texture (0.7 * 1.5 = 1.05)
    local scaledCarCount = countSymbols(function(s)
        return s:isTexture() and not s:isUserDefined() and not s:isShared() and s:getSymbolID() == "car" and math.abs(s:getScale() - 1.05) < 1e-3
    end)
    assertEq(scaledCarCount, 1, "pack texture rendered with scaled size 1.05")

    -- Turn pack OFF -> ONLY pack symbols removed; all 3 foreign symbols at identical coords survive!
    assertTrue(PackManager.setPackEnabled("guide_pack", false), "disable pack")
    Engine.sync(ISWorldMap_instance)
    assertEq(Engine.getLastSyncStats().packTextRendered, 0, "0 pack text after disable")
    assertEq(countSymbols(function(s) return s == playerNote end), 1, "playerNote survived")
    assertEq(countSymbols(function(s) return s == sharedIcon end), 1, "sharedIcon survived")
    assertEq(countSymbols(function(s) return s == thirdPartyIcon end), 1, "thirdPartyIcon survived")

    Options.controls.scaleMultiplier:setValue(1.0)
end)

-- =========================================================================
-- Test 2: Missing Icon Protection & Per-Pack Summary + Broken Texture Isolation
-- =========================================================================

runTest("2. P1b missing icon protection (MapSymbolDefinitions) & broken addTexture isolation", function()
    memFiles["icons_test.json"] = assert(Json.encode({
        schemaVersion = 1,
        packId = "icons_pack",
        name = "Icons Pack",
        regions = {
            {
                id = "r1",
                name = "R1",
                scope = { type = "vanilla", modIds = Json.array() },
                symbols = {
                    { id = "ok_txt", kind = "text", text = "Healthy Text", x = 9000, y = 9000 },
                    { id = "ok_ico", kind = "texture", symbolId = "gas", x = 9010, y = 9010 },
                    { id = "miss_1", kind = "texture", symbolId = "missing_mod_icon", x = 9020, y = 9020 },
                    { id = "miss_2", kind = "texture", symbolId = "missing_mod_icon", x = 9030, y = 9030 },
                    { id = "bad_tex", kind = "texture", symbolId = "broken_tex", x = 9040, y = 9040 },
                },
            },
        },
    }))
    Engine.reloadAll(ISWorldMap_instance)
    assertTrue(PackManager.setPackEnabled("icons_pack", true), "enable icons_pack")
    assertTrue(PackManager.setRegionEnabled("icons_pack", "r1", true), "enable r1")
    Engine.sync(ISWorldMap_instance)

    local stats = Engine.getLastSyncStats()
    assertEq(stats.packTextRendered, 1, "healthy text rendered despite missing/broken icons")
    assertEq(stats.packTextureRendered, 1, "healthy 'gas' icon rendered")
    assertEq(stats.packIconsMissing, 2, "2 missing icon occurrences skipped")
    assertEq(stats.packSymbolsFailed, 1, "1 broken addTexture failure isolated")

    local missing = Engine.getMissingIcons()
    assertTrue(missing["icons_pack"] ~= nil and #missing["icons_pack"] == 1, "deduplicated missing icon list per pack")
    assertEq(missing["icons_pack"][1], "missing_mod_icon", "exact missing icon ID reported")

    -- Clean up
    memFiles["icons_test.json"] = nil
    Engine.reloadAll(ISWorldMap_instance)
end)

-- =========================================================================
-- Test 3: Active-Only Reversible Suppression of Overlapping Third-Party Hardcoded Text
-- =========================================================================

runTest("3. P1b active-only suppression: inactive mod keeps third-party text, active suppresses & restores", function()
    -- Initially activeModsList is empty -> Ashenwood mod is NOT active!
    -- Third-party hardcoded "Ashenwood" MUST NOT have been deleted!
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" end), 1,
        "inactive mod MUST NOT suppress third-party hardcoded 'Ashenwood'")

    -- Activate Ashenwood mod -> suppressed & replaced by MapLabel_Ashenwood
    activeModsList = { "\\AshenwoodmodNewB42" }
    Engine.sync(ISWorldMap_instance)
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" end), 0,
        "active mod suppresses overlapping hardcoded 'Ashenwood'")
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "MapLabel_Ashenwood" end), 1,
        "managed MapLabel_Ashenwood rendered")

    -- Turn masterSwitch OFF -> MapLabel_Ashenwood removed AND original "Ashenwood" RESTORED!
    Options.controls.masterSwitch:setValue(false)
    Engine.sync(ISWorldMap_instance)
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "MapLabel_Ashenwood" end), 0,
        "managed label removed when master OFF")
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" end), 1,
        "original third-party 'Ashenwood' cleanly restored when master OFF")

    -- Restore masterSwitch ON and clear activeModsList
    activeModsList = {}
    Options.controls.masterSwitch:setValue(true)
    Engine.sync(ISWorldMap_instance)
end)

-- =========================================================================
-- Test 4: Per-Instance Vanilla Rewrite Restoration (Multi-Spelling Safety)
-- =========================================================================

runTest("4. P1b per-instance vanilla rewrites preserve distinct original spellings (<br> vs <BR>)", function()
    -- Both Louisville Train Station instances should currently be rewritten to MapLabel_LouisvilleTrainStation
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "MapLabel_LouisvilleTrainStation" end), 2,
        "both vanilla spellings rewritten")

    -- Disable vanilla rewrite -> each instance MUST restore its OWN exact spelling!
    Options.controls.enableVanillaRewrite:setValue(false)
    Engine.sync(ISWorldMap_instance)
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Louisville<br>Train Station" and s:getWorldX() == 12500 end), 1,
        "instance 1 restored exact '<br>' spelling at (12500, 1500)")
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Louisville<BR>Train Station" and s:getWorldX() == 12600 end), 1,
        "instance 2 restored exact '<BR>' spelling at (12600, 1600)")

    Options.controls.enableVanillaRewrite:setValue(true)
    Engine.sync(ISWorldMap_instance)
end)

-- =========================================================================
-- Test 5: Unified Hot-Reload via ModOptions Force Refresh & DebugTool Force Sync
-- =========================================================================

runTest("5. P1b unified reloadAll via ModOptions button & DebugTool submenu (update, bad-file keep, delete)", function()
    assertTrue(PackManager.setPackEnabled("guide_pack", true), "re-enable guide_pack")
    Engine.sync(ISWorldMap_instance)

    -- Update guide.json text -> click ModOptions Force Refresh button -> map updates live!
    memFiles["guide.json"] = assert(Json.encode({
        schemaVersion = 1,
        packId = "guide_pack",
        name = "Guide Pack v2",
        regions = {
            {
                id = "muldraugh",
                name = "Muldraugh",
                scope = { type = "vanilla", modIds = Json.array() },
                symbols = {
                    { id = "t1", kind = "text", text = "Updated V2 Text", x = 10760, y = 10485 },
                },
            },
        },
    }))
    Options.controls.forceRefresh.onclick()
    assertEq(countSymbols(function(s) return s:isText() and not s:isUserDefined() and s:getTranslatedText() == "Updated V2 Text" end), 1,
        "ModOptions forceRefresh rescans external file and renders V2 text")

    -- Corrupt guide.json -> trigger DebugTool Force Sync -> last-good V2 text stays intact!
    memFiles["guide.json"] = "{ broken json"
    Options.controls.debugCoordPicker:setValue(true)
    ISWorldMap_instance:onRightMouseUp(100, 100)
    local sub = lastContextMenu.submenus[getText("UI_CML_Debug_MenuTitle")]
    sub.options[4].fn() -- Click Force Sync -> calls Engine.reloadAll(self)
    assertEq(countSymbols(function(s) return s:isText() and not s:isUserDefined() and s:getTranslatedText() == "Updated V2 Text" end), 1,
        "DebugTool Force Sync preserves last-good V2 text when file is broken")

    -- Delete guide.json -> reloadAll removes V2 text cleanly!
    memFiles["guide.json"] = nil
    Engine.reloadAll(ISWorldMap_instance)
    assertEq(countSymbols(function(s) return s:isText() and not s:isUserDefined() and s:getTranslatedText() == "Updated V2 Text" end), 0,
        "deleting file and calling reloadAll removes pack symbols cleanly")
end)

-- =========================================================================
-- Test 6: reinitDefaultAnnotations() Recovery in prerender + Hook Idempotency
-- =========================================================================

runTest("6. P1b prerender recovery after reinitDefaultAnnotations() & idempotent Hooks.install()", function()
    -- Calling Hooks.install() repeatedly must not double-wrap initDataAndStyle
    Hooks.install()
    Hooks.install()
    local beforeCalls = initDataCalls
    ISWorldMap_instance:initDataAndStyle()
    assertEq(initDataCalls, beforeCalls + 1, "initDataAndStyle wrapped exactly once")

    -- Register an API pack so we have tracked symbols
    assertTrue(PackManager.registerPack({
        schemaVersion = 1,
        packId = "recover_pack",
        name = "Recover Pack",
        defaultEnabled = true,
        regions = {
            {
                id = "r1",
                name = "R1",
                defaultEnabled = true,
                scope = { type = "vanilla", modIds = Json.array() },
                symbols = {
                    { id = "k1", kind = "text", text = "Recovered Label", x = 5000, y = 5000 },
                    { id = "k2", kind = "texture", symbolId = "gas", x = 5010, y = 5010 },
                    { id = "k3", kind = "texture", symbolId = "car", x = 5020, y = 5020 },
                    { id = "k4", kind = "texture", symbolId = "car", x = 5030, y = 5030 },
                    { id = "k5", kind = "texture", symbolId = "car", x = 5040, y = 5040 },
                    { id = "k6", kind = "texture", symbolId = "car", x = 5050, y = 5050 },
                },
            },
        },
    }, "test_api"), "register recover_pack")
    Engine.sync(ISWorldMap_instance)
    assertEq(countSymbols(function(s) return s:isText() and s:getTranslatedText() == "Recovered Label" end), 1, "label present before reinit")

    -- Simulate map editor calling reinitDefaultAnnotations() in debug mode (wiping all non-user symbols)
    debugFlag = true
    symAPI:reinitDefaultAnnotations()
    assertEq(countSymbols(function(s) return s:isText() and s:getTranslatedText() == "Recovered Label" end), 0, "reinit wiped CML symbols")

    -- One prerender() call in debug mode detects wipe -> invalidates tracker generation -> recovers cleanly!
    ISWorldMap_instance:prerender()
    assertEq(countSymbols(function(s) return s:isText() and s:getTranslatedText() == "Recovered Label" end), 1, "prerender recovered CML symbols after reinit")
    debugFlag = false
    PackManager.unregisterApiPack("recover_pack")
end)

-- =========================================================================
-- Test 7: SymbolTracker Dual-Fault claim Revert Failure Propagation (P1a.3 Note)
-- =========================================================================

runTest("7. SymbolTracker propagates removeJustCreatedSymbol() failure count on dual fault", function()
    local tr = SymbolTracker.new()
    local origRemove = symAPI.removeSymbolByIndex
    symAPI.removeSymbolByIndex = function() error("boom remove during claim revert") end

    local beforeCount = symAPI:getSymbolCount()
    local okTx, _, rbFailed = tr:applyTransaction(symAPI, function(tx)
        local a = symAPI:addTranslatedText("?", "text-note", 100, 100)
        tx.claim(a, { packId = "p", regionId = "r", symbolId = "q" })
        return true
    end)
    symAPI.removeSymbolByIndex = origRemove

    assertFalse(okTx, "dual-fault transaction fails")
    assertEq(rbFailed, 1, "reports rbFailed=1 when claim revert removeSymbolByIndex threw")
    -- Clean up the un-reverted test symbol from mock mapSymbols
    if symAPI:getSymbolCount() > beforeCount then
        symAPI:removeSymbolByIndex(symAPI:getSymbolCount() - 1)
    end
end)

Storage.resetBackend()
PackManager.reset()
print("ALL " .. tostring(passed) .. " P1b RUNTIME TESTS PASSED!")
