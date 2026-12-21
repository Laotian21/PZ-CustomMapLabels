-- End-to-end P1b runtime test suite (pure ASCII Lua source).
-- Verifies CML_Engine integration with CML_PackManager, CML_SymbolTracker, MapSymbolDefinitions,
-- reversible per-instance vanilla rewrites, active-only suppression, unified reloadAll, and Hooks.

if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;" .. package.path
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
    obj.setUntranslatedText = function(self, t) self._untranslated = t; self._translated = t end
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
local defaultAnnotationsInitialized = false
function symAPI:initDefaultAnnotations()
    -- Mirror real B42: no-op if already initialized until reinitDefaultAnnotations() clears it!
    if defaultAnnotationsInitialized then
        return
    end
    defaultAnnotationsInitialized = true
    -- Seed 2 different spellings sharing one vanilla rewriteKey + a nearby & a distant third-party "Ashenwood"
    local lv1 = self:addUntranslatedText("Louisville<br>Train Station", "text-building", 12500, 1500)
    lv1:setUserDefined(false)
    local lv2 = self:addUntranslatedText("Louisville<BR>Train Station", "text-building", 12600, 1600)
    lv2:setUserDefined(false)
    local ashNear = self:addUntranslatedText("Ashenwood", "text-town", 11535, 11424)
    ashNear:setUserDefined(false)
    local ashFar = self:addUntranslatedText("Ashenwood", "text-town", 30, 30)
    ashFar:setUserDefined(false)
end
function symAPI:reinitDefaultAnnotations()
    for i = #mapSymbols, 1, -1 do
        if not mapSymbols[i]:isUserDefined() then
            table.insert(symbolPool, table.remove(mapSymbols, i))
        end
    end
    defaultAnnotationsInitialized = false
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

local showNames=true
WorldMapOptions = {onTickBox=function(_,idx,selected,opt)
    if opt:getName()=="PlaceNames" then showNames=selected end
end}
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
local PacksBootstrap = require("CML_Packs_Bootstrap")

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

    -- Nit 2: Verify missing-icon log anti-spam (3 consecutive syncs emit log ONLY ONCE!)
    local origPrint = _G.print
    local missingLogHits = 0
    _G.print = function(msg)
        if type(msg) == "string" and msg:find("Missing texture symbol definitions", 1, true) then
            missingLogHits = missingLogHits + 1
        end
    end
    -- Reset logged digest once, then run 3 consecutive identical syncs
    PacksBootstrap.resetMissingIconLogDigest()
    Engine.sync(ISWorldMap_instance)
    Engine.sync(ISWorldMap_instance)
    Engine.sync(ISWorldMap_instance)
    assertTrue(PackManager.setPackEnabled("icons_pack", false), "hide icon pack")
    Engine.sync(ISWorldMap_instance)
    assertTrue(PackManager.setPackEnabled("icons_pack", true), "show icon pack")
    Engine.sync(ISWorldMap_instance)
    _G.print = origPrint
    assertEq(missingLogHits, 1, "identical missing icons logged once even after toggling")

    -- Clean up
    memFiles["icons_test.json"] = nil
    Engine.reloadAll(ISWorldMap_instance)
end)

-- =========================================================================
-- Test 3: Active-Only Spatial Suppression & Retryable Restore (B3)
-- =========================================================================

runTest("3. P1b B3: spatial suppression, master-OFF foreign MapLabel_ keep, retryable restore", function()
    -- B3a: Master OFF MUST keep a third-party non-user symbol named "MapLabel_Ashenwood"
    local foreignManaged = symAPI:addUntranslatedText("MapLabel_Ashenwood", "text-town", 4000, 4000)
    foreignManaged:setUserDefined(false)
    Options.controls.masterSwitch:setValue(false)
    Engine.sync(ISWorldMap_instance)
    assertEq(countSymbols(function(s) return s == foreignManaged end), 1,
        "B3a: third-party MapLabel_Ashenwood preserved when master OFF")
    -- Remove test foreignManaged cleanly before continuing
    for i = symAPI:getSymbolCount() - 1, 0, -1 do
        if symAPI:getSymbolByIndex(i) == foreignManaged then symAPI:removeSymbolByIndex(i) end
    end
    Options.controls.masterSwitch:setValue(true)
    Engine.sync(ISWorldMap_instance)

    -- Initially activeModsList is empty -> BOTH near (11535,11424) and far (30,30) "Ashenwood" untouched!
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" end), 2,
        "inactive mod preserves both 'Ashenwood' symbols")

    -- B3b: Activate Ashenwood mod -> suppresses ONLY nearby (11535,11424), keeps distant (30,30)!
    activeModsList = { "\\AshenwoodmodNewB42" }
    Engine.sync(ISWorldMap_instance)
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 0,
        "B3b: overlapping nearby 'Ashenwood' suppressed")
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 30 end), 1,
        "B3b: distant 'Ashenwood' at (30,30) preserved!")
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "MapLabel_Ashenwood" end), 1,
        "managed MapLabel_Ashenwood rendered")

    -- B3c: Deactivate mod while addUntranslatedText throws ONCE -> retains snapshot -> next sync restores!
    activeModsList = {}
    local origAddUntran = symAPI.addUntranslatedText
    local failOnce = true
    symAPI.addUntranslatedText = function(self, ...)
        if failOnce then
            failOnce = false
            error("simulated restore failure")
        end
        return origAddUntran(self, ...)
    end
    Engine.sync(ISWorldMap_instance)
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 0,
        "B3c: first restore attempt failed gracefully")

    -- Retry sync now that API recovered -> original nearby "Ashenwood" MUST be restored!
    symAPI.addUntranslatedText = origAddUntran
    Engine.sync(ISWorldMap_instance)
    assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 1,
        "B3c: retry sync restored original nearby 'Ashenwood' cleanly!")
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
    local reload
    for _,opt in ipairs(sub.options) do
        if opt.label == getText("UI_CML_Debug_ForceSync") then reload=opt.fn end
    end
    assertTrue(reload~=nil)
    reload()
    assertEq(countSymbols(function(s) return s:isText() and not s:isUserDefined() and s:getTranslatedText() == "Updated V2 Text" end), 1,
        "DebugTool Force Sync preserves last-good V2 text when file is broken")

    -- Delete guide.json -> reloadAll removes V2 text cleanly!
    memFiles["guide.json"] = nil
    Engine.reloadAll(ISWorldMap_instance)
    assertEq(countSymbols(function(s) return s:isText() and not s:isUserDefined() and s:getTranslatedText() == "Updated V2 Text" end), 0,
        "deleting file and calling reloadAll removes pack symbols cleanly")
end)

-- =========================================================================
-- Test 6: I1 Single-Icon Recovery, Idempotent initDataAndStyle, Nit 1 Hook Count
-- =========================================================================

runTest("6. P1b I1 & Nit1: single-icon recovery, no duplicate on repeat initDataAndStyle, hook count", function()
    -- Nit 1: Verify Hooks.install() idempotency by counting Engine.sync calls directly
    Hooks.install()
    Hooks.install()
    local syncCalls = 0
    local origSync = Engine.sync
    Engine.sync = function(...)
        syncCalls = syncCalls + 1
        return origSync(...)
    end

    -- Register a 1-icon API pack (symCount of 4 default annotations >> trackedCount of 1!)
    assertTrue(PackManager.registerPack({
        schemaVersion = 1,
        packId = "single_icon_pack",
        name = "Single Icon Pack",
        defaultEnabled = true,
        regions = {
            {
                id = "r1",
                name = "R1",
                defaultEnabled = true,
                scope = { type = "vanilla", modIds = Json.array() },
                symbols = {
                    { id = "only_one", kind = "texture", symbolId = "gas", x = 5010, y = 5010 },
                },
            },
        },
    }, "test_api"), "register single_icon_pack")
    Engine.sync(ISWorldMap_instance)
    assertEq(countSymbols(function(s) return s:isTexture() and s:getSymbolID() == "gas" and s:getWorldX() == 5010 end), 1,
        "1 gas icon present")

    -- I1b + Nit 1: Calling initDataAndStyle() again when initDefaultAnnotations is a no-op
    -- MUST invoke Engine.sync exactly once AND keep 1 icon (NEVER duplicate to 2!)
    syncCalls = 0
    ISWorldMap_instance:initDataAndStyle()
    assertEq(syncCalls, 1, "Nit1: initDataAndStyle calls Engine.sync exactly once")
    assertEq(countSymbols(function(s) return s:isTexture() and s:getSymbolID() == "gas" and s:getWorldX() == 5010 end), 1,
        "I1b: repeat initDataAndStyle keeps 1 icon (no orphan duplicate)")

    -- I1a: Wipe the 1 tracked icon while 4 default annotations exist (symCount=4 >= trackedCount=1!)
    debugFlag = true
    Hooks.DEBUG_LIVENESS_INTERVAL = 1
    symAPI:reinitDefaultAnnotations()
    assertEq(countSymbols(function(s) return s:isTexture() and s:getSymbolID() == "gas" and s:getWorldX() == 5010 end), 0,
        "reinit wiped the 1 tracked icon")
    assertTrue(symAPI:getSymbolCount() >= 4, "default annotations still outnumber tracked count")

    syncCalls = 0
    ISWorldMap_instance:prerender()
    assertEq(syncCalls, 1, "I1a: prerender detected missing anchor and re-synced once")
    assertEq(countSymbols(function(s) return s:isTexture() and s:getSymbolID() == "gas" and s:getWorldX() == 5010 end), 1,
        "I1a: single gas icon recovered alongside 4 default annotations!")

    -- Next prerender() must be a no-op (0 syncs)
    ISWorldMap_instance:prerender()
    assertEq(syncCalls, 1, "I1a: subsequent prerender does not re-sync")

    Engine.sync = origSync
    debugFlag = false
    Hooks.DEBUG_LIVENESS_INTERVAL = 15
    PackManager.unregisterApiPack("single_icon_pack")
    Engine.sync(ISWorldMap_instance)
end)

-- =========================================================================
-- Test 7: P1b.1 Fault Injection (B1 In-Place Rewrite, B2 Cleanup Failure, I2, I3)
-- =========================================================================

runTest("7. P1b.1 fault injection: B1 in-place rewrite throw, B2 3x remove fail, I2 getter throw, I3 O(N) rollback", function()
    -- --- B1: In-place vanilla rewrite failure leaves original untouched with 0 userDefined=true ---
    do
        Options.controls.enableVanillaRewrite:setValue(false)
        Engine.sync(ISWorldMap_instance)
        local lvSym = nil
        for _, s in ipairs(mapSymbols) do
            if s:isText() and s:getUntranslatedText() == "Louisville<br>Train Station" then
                lvSym = s
                break
            end
        end
        assertTrue(lvSym ~= nil, "B1 found original Louisville symbol")
        local origSet = lvSym.setUntranslatedText
        lvSym.setUntranslatedText = function() error("simulated setUntranslatedText throw") end

        Options.controls.enableVanillaRewrite:setValue(true)
        Engine.sync(ISWorldMap_instance)
        assertEq(lvSym:getUntranslatedText(), "Louisville<br>Train Station", "B1 original text untouched on throw")
        assertFalse(lvSym:isUserDefined(), "B1 original symbol stays userDefined=false (no save pollution)")
        assertEq(countSymbols(function(s) return s:isText() and s:getWorldX() == 12500 and s:getWorldY() == 1500 end), 1,
            "B1 zero duplicates at Louisville coords")
        lvSym.setUntranslatedText = origSet
        Engine.sync(ISWorldMap_instance)
    end

    -- --- B2: Cleanup removeSymbolByIndex throws 3x in a row -> symbol count NEVER grows (stays 1)! ---
    do
        assertTrue(PackManager.registerPack({
            schemaVersion = 1,
            packId = "b2_gas_pack",
            name = "B2 Gas",
            defaultEnabled = true,
            regions = {
                {
                    id = "r1",
                    name = "R1",
                    defaultEnabled = true,
                    scope = { type = "vanilla", modIds = Json.array() },
                    symbols = {
                        { id = "g1", kind = "texture", symbolId = "gas", x = 7777, y = 7777 },
                    },
                },
            },
        }, "b2_api"), "B2 register gas pack")
        assertTrue(Engine.sync(ISWorldMap_instance), "B2 initial sync ok")
        assertEq(countSymbols(function(s) return s:isTexture() and s:getWorldX() == 7777 end), 1, "B2 initial 1 gas icon")

        local origRemove = symAPI.removeSymbolByIndex
        symAPI.removeSymbolByIndex = function() error("persistent remove failure") end
        for attempt = 1, 3 do
            local ok = Engine.sync(ISWorldMap_instance)
            assertFalse(ok, "B2 sync #" .. tostring(attempt) .. " returns false on cleanup failure")
            assertFalse(Engine.isDirty(), "B2 dirty cleared so prerender does not spin")
            assertEq(Engine.getLastSyncStats().cleanupFailures, 1, "B2 reports cleanupFailures=1")
            assertEq(countSymbols(function(s) return s:isTexture() and s:getWorldX() == 7777 end), 1,
                "B2 icon count stays 1 on sync #" .. tostring(attempt) .. " (no growth!)")
        end

        -- Restore removeSymbolByIndex -> next sync recovers cleanly!
        symAPI.removeSymbolByIndex = origRemove
        assertTrue(Engine.sync(ISWorldMap_instance), "B2 recovery sync succeeds")
        assertEq(countSymbols(function(s) return s:isTexture() and s:getWorldX() == 7777 end), 1, "B2 still cleanly 1 icon")
        PackManager.unregisterApiPack("b2_gas_pack")
        Engine.sync(ISWorldMap_instance)
    end

    -- --- I2: Throwing getScale() on one symbol during sync MUST NOT abort entire Engine.sync() ---
    do
        local badSym = symAPI:addUntranslatedText("Ashenwood", "text-town", 11535, 11424)
        badSym:setUserDefined(false)
        badSym.getScale = function() error("boom getScale") end
        activeModsList = { "\\AshenwoodmodNewB42" }
        local okCall, syncRes = pcall(Engine.sync, ISWorldMap_instance)
        assertTrue(okCall, "I2 Engine.sync never throws on bad symbol getter")
        assertTrue(syncRes, "I2 sync completes for other symbols")
        assertEq(countSymbols(function(s) return s == badSym end), 1, "I2 bad symbol safely preserved")
        activeModsList = {}
        -- Remove badSym cleanly
        for i = symAPI:getSymbolCount() - 1, 0, -1 do
            if symAPI:getSymbolByIndex(i) == badSym then symAPI:removeSymbolByIndex(i) end
        end
        Engine.sync(ISWorldMap_instance)
    end

    -- --- I3: Empty batch rollback MUST NOT scan entire map (100 symbols + 100 throwing icons << 10,100) ---
    do
        local seedSyms = {}
        for i = 1, 100 do
            local s = symAPI:addTexture("car", 100 + i, 100 + i)
            s:setUserDefined(false)
            seedSyms[i] = s
        end
        local badIcons = {}
        for i = 1, 100 do
            badIcons[i] = { id = "b_" .. tostring(i), kind = "texture", symbolId = "broken_tex", x = i, y = i }
        end
        assertTrue(PackManager.registerPack({
            schemaVersion = 1,
            packId = "i3_perf_pack",
            name = "I3 Perf",
            defaultEnabled = true,
            regions = {
                {
                    id = "r1",
                    name = "R1",
                    defaultEnabled = true,
                    scope = { type = "vanilla", modIds = Json.array() },
                    symbols = badIcons,
                },
            },
        }, "i3_api"), "I3 register 100 throwing icons")

        local getByIdxCalls = 0
        local origGetByIdx = symAPI.getSymbolByIndex
        symAPI.getSymbolByIndex = function(self, idx)
            getByIdxCalls = getByIdxCalls + 1
            return origGetByIdx(self, idx)
        end
        Engine.sync(ISWorldMap_instance)
        symAPI.getSymbolByIndex = origGetByIdx

        assertTrue(getByIdxCalls < 500, "I3 linear scan (<500 calls, got " .. tostring(getByIdxCalls) .. ", NOT 10,100!)")
        PackManager.unregisterApiPack("i3_perf_pack")
        for i = symAPI:getSymbolCount() - 1, 0, -1 do
            local cur = symAPI:getSymbolByIndex(i)
            for _, ss in ipairs(seedSyms) do
                if cur == ss then
                    symAPI:removeSymbolByIndex(i)
                    break
                end
            end
        end
        Engine.sync(ISWorldMap_instance)
    end

    -- --- Dual-fault claim revert failure propagation ---
    do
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
        if symAPI:getSymbolCount() > beforeCount then
            symAPI:removeSymbolByIndex(symAPI:getSymbolCount() - 1)
        end
    end
end)

-- =========================================================================
-- Test 8: P1b.2 Repros (B1 Partial Anchor Delete, B2 Enum Throw, B3 Reinit+Dirty, I1-I3, Rewrite-Only Reset)
-- =========================================================================

runTest("8. P1b.2 repros: B1-B3, I1-I3, and rewrite-only editor reset recovery", function()
    -- --- B1: 2 tracked icons -> delete 1 externally -> initDataAndStyle() -> count stays 2, master OFF -> 0! ---
    do
        assertTrue(PackManager.registerPack({
            schemaVersion = 1,
            packId = "b1_two_icons",
            name = "B1 Two Icons",
            defaultEnabled = true,
            regions = {
                {
                    id = "r1",
                    name = "R1",
                    defaultEnabled = true,
                    scope = { type = "vanilla", modIds = Json.array() },
                    symbols = {
                        { id = "i1", kind = "texture", symbolId = "gas", x = 6100, y = 6100 },
                        { id = "i2", kind = "texture", symbolId = "car", x = 6200, y = 6200 },
                    },
                },
            },
        }, "b1_api"), "B1 register 2 icons")
        assertTrue(Engine.sync(ISWorldMap_instance), "B1 initial sync")
        assertEq(countSymbols(function(s) return s:isTexture() and (s:getWorldX() == 6100 or s:getWorldX() == 6200) end), 2, "B1 2 icons initially")

        -- Delete the first tracked icon externally (6100) while keeping 6200 alive
        for i = symAPI:getSymbolCount() - 1, 0, -1 do
            local s = symAPI:getSymbolByIndex(i)
            if s:isTexture() and s:getWorldX() == 6100 then
                symAPI:removeSymbolByIndex(i)
                break
            end
        end
        assertEq(countSymbols(function(s) return s:isTexture() and (s:getWorldX() == 6100 or s:getWorldX() == 6200) end), 1, "B1 1 icon left after external delete")

        ISWorldMap_instance:initDataAndStyle()
        assertEq(countSymbols(function(s) return s:isTexture() and (s:getWorldX() == 6100 or s:getWorldX() == 6200) end), 2,
            "B1 initDataAndStyle restores exactly 2 icons (not 3!)")

        Options.controls.masterSwitch:setValue(false)
        Engine.sync(ISWorldMap_instance)
        assertEq(countSymbols(function(s) return s:isTexture() and (s:getWorldX() == 6100 or s:getWorldX() == 6200) end), 0,
            "B1 master OFF leaves 0 icons (zero orphans!)")
        Options.controls.masterSwitch:setValue(true)
        PackManager.unregisterApiPack("b1_two_icons")
        Engine.sync(ISWorldMap_instance)
    end

    -- --- B2: Cleanup getSymbolByIndex() throws ONCE -> sync fails safely, next sync leaves 0 dupes & 0 residue! ---
    do
        assertTrue(PackManager.registerPack({
            schemaVersion = 1,
            packId = "b2_enum_pack",
            name = "B2 Enum",
            defaultEnabled = true,
            regions = {
                {
                    id = "r1",
                    name = "R1",
                    defaultEnabled = true,
                    scope = { type = "vanilla", modIds = Json.array() },
                    symbols = {
                        { id = "e1", kind = "texture", symbolId = "gas", x = 6300, y = 6300 },
                        { id = "e2", kind = "texture", symbolId = "car", x = 6400, y = 6400 },
                    },
                },
            },
        }, "b2_enum_api"), "B2 register 2 icons")
        assertTrue(Engine.sync(ISWorldMap_instance), "B2 initial sync")

        local origGet = symAPI.getSymbolByIndex
        local threwOnce = false
        symAPI.getSymbolByIndex = function(self, idx)
            if not threwOnce then
                threwOnce = true
                error("simulated getSymbolByIndex transient throw")
            end
            return origGet(self, idx)
        end
        local okDuringThrow = Engine.sync(ISWorldMap_instance)
        symAPI.getSymbolByIndex = origGet
        assertFalse(okDuringThrow, "B2 sync returns false when cleanup enumeration threw")

        -- Next sync recovers with exactly 2 icons; master OFF cleans all to 0!
        assertTrue(Engine.sync(ISWorldMap_instance), "B2 recovery sync succeeds")
        assertEq(countSymbols(function(s) return s:isTexture() and (s:getWorldX() == 6300 or s:getWorldX() == 6400) end), 2,
            "B2 exactly 2 icons after recovery (no duplicate)")
        Options.controls.masterSwitch:setValue(false)
        Engine.sync(ISWorldMap_instance)
        assertEq(countSymbols(function(s) return s:isTexture() and (s:getWorldX() == 6300 or s:getWorldX() == 6400) end), 0,
            "B2 master OFF leaves 0 icons (zero residue)")
        Options.controls.masterSwitch:setValue(true)
        PackManager.unregisterApiPack("b2_enum_pack")
        Engine.sync(ISWorldMap_instance)
    end

    -- --- B3: Editor reinitDefaultAnnotations() + Engine.markDirty(false) on same frame -> exactly 1 restored Ashenwood! ---
    do
        activeModsList = { "\\AshenwoodmodNewB42" }
        Engine.sync(ISWorldMap_instance)
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 0,
            "B3 nearby Ashenwood suppressed")

        debugFlag = true
        symAPI:reinitDefaultAnnotations()
        Engine.markDirty(false)
        ISWorldMap_instance:prerender()

        Options.controls.masterSwitch:setValue(false)
        Engine.sync(ISWorldMap_instance)
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 1,
            "B3 master OFF restores EXACTLY 1 nearby Ashenwood (no duplicate!)")
        debugFlag = false
        activeModsList = {}
        Options.controls.masterSwitch:setValue(true)
        Engine.sync(ISWorldMap_instance)
    end

    -- --- I1: Previously suppressed Ashenwood restored immediately if replacement label creation fails on next sync! ---
    do
        activeModsList = { "\\AshenwoodmodNewB42" }
        Engine.sync(ISWorldMap_instance)
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 0,
            "I1 suppressed on sync 1")

        local origAddUntran = symAPI.addUntranslatedText
        symAPI.addUntranslatedText = function(self, key, layerID, x, y)
            if key == "MapLabel_Ashenwood" then
                error("simulated replacement creation failure")
            end
            return origAddUntran(self, key, layerID, x, y)
        end
        Engine.sync(ISWorldMap_instance)
        symAPI.addUntranslatedText = origAddUntran
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 1,
            "I1 original Ashenwood immediately restored when replacement failed to render")
        activeModsList = {}
        Engine.sync(ISWorldMap_instance)
    end

    -- --- I2: Master OFF MUST NOT mutate an untracked third-party MapLabel_LouisvilleTrainStation! ---
    do
        local foreignRewriteKey = symAPI:addUntranslatedText("MapLabel_LouisvilleTrainStation", "text-building", 9999, 9999)
        foreignRewriteKey:setUserDefined(false)
        Options.controls.masterSwitch:setValue(false)
        Engine.sync(ISWorldMap_instance)
        assertEq(foreignRewriteKey:getUntranslatedText(), "MapLabel_LouisvilleTrainStation",
            "I2 untracked third-party rewrite key MUST NOT be mutated on master OFF")
        for i = symAPI:getSymbolCount() - 1, 0, -1 do
            if symAPI:getSymbolByIndex(i) == foreignRewriteKey then symAPI:removeSymbolByIndex(i) end
        end
        Options.controls.masterSwitch:setValue(true)
        Engine.sync(ISWorldMap_instance)
    end

    -- --- I3: Dual-fault during suppressed-original restore (setUserDefined + remove throw) propagates rollbackFailures & avoids duplicate on retry! ---
    do
        activeModsList = { "\\AshenwoodmodNewB42" }
        Engine.sync(ISWorldMap_instance)
        activeModsList = {}

        local origAddUntran = symAPI.addUntranslatedText
        local origRemove = symAPI.removeSymbolByIndex
        local leakedSym = nil
        local origSetUser = nil
        symAPI.addUntranslatedText = function(self, text, layerID, x, y)
            local s = origAddUntran(self, text, layerID, x, y)
            if text == "Ashenwood" then
                leakedSym = s
                origSetUser = s.setUserDefined
                s.setUserDefined = function() error("boom setUserDefined on restore") end
            end
            return s
        end
        symAPI.removeSymbolByIndex = function(self, idx)
            if self:getSymbolByIndex(idx) == leakedSym then
                error("boom revert remove on restore")
            end
            return origRemove(self, idx)
        end

        local okDual = Engine.sync(ISWorldMap_instance)
        symAPI.addUntranslatedText = origAddUntran
        symAPI.removeSymbolByIndex = origRemove
        if leakedSym and origSetUser then
            leakedSym.setUserDefined = origSetUser
        end

        assertFalse(okDual, "I3/B3 sync returns false on dual-fault restore revert failure")
        assertTrue(Engine.getLastSyncStats().rollbackFailures >= 1, "I3/B3 rollbackFailures >= 1 reported")
        assertTrue(leakedSym:isUserDefined(), "B3 leaked symbol temporarily userDefined=true before repair")

        -- B3: Once API recovers, next sync MUST automatically repair userDefined=false with zero duplicate!
        assertTrue(Engine.sync(ISWorldMap_instance), "B3 repair sync succeeds")
        assertFalse(leakedSym:isUserDefined(), "B3 leaked symbol automatically repaired to userDefined=false!")
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 1,
            "B3 exactly 1 Ashenwood after automatic repair")

        -- B3: Re-enabling Ashenwood mod suppresses the repaired original cleanly (no duplicate pair!)
        activeModsList = { "\\AshenwoodmodNewB42" }
        assertTrue(Engine.sync(ISWorldMap_instance), "B3 re-enable Ashenwood succeeds")
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 0,
            "B3 repaired Ashenwood cleanly suppressed on re-enable")
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "MapLabel_Ashenwood" end), 1,
            "B3 exactly 1 MapLabel_Ashenwood on re-enable")
        activeModsList = {}
        assertTrue(Engine.sync(ISWorldMap_instance), "B3 clean teardown")
    end

    -- --- Editor reset recovery when ONLY vanilla rewrites are active (Tracker count == 0)! ---
    do
        activeModsList = {}
        assertEq(Engine.getTrackedCount(), 0, "rewrite-only mode: tracker count is 0")
        Engine.sync(ISWorldMap_instance)
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "MapLabel_LouisvilleTrainStation" end), 2,
            "rewrite-only: 2 rewritten Louisville labels before reset")

        debugFlag = true
        Hooks.DEBUG_LIVENESS_INTERVAL = 1
        symAPI:reinitDefaultAnnotations()
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "MapLabel_LouisvilleTrainStation" end), 0,
            "rewrite-only: reset wiped rewrites")
        ISWorldMap_instance:prerender()
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "MapLabel_LouisvilleTrainStation" end), 2,
            "rewrite-only: prerender recovered vanilla rewrites after reset!")
        debugFlag = false
        Hooks.DEBUG_LIVENESS_INTERVAL = 15
    end
end)

-- =========================================================================
-- Test 9: P1b.3 Repros (B1 Last Tracked Removed Keeps Suppressed Snapshot, B2 Rewrite Enum Throw)
-- =========================================================================

runTest("9. P1b.3 repros: B1 suppressed snapshot survives last-tracked removal, B2 rewrite enum throw preserves rewrites", function()
    -- --- B1 exact Codex repro ---
    do
        activeModsList = { "\\AshenwoodmodNewB42" }
        assertTrue(Engine.sync(ISWorldMap_instance), "B1 initial Ashenwood sync")
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 0,
            "B1 nearby Ashenwood suppressed")
        assertEq(Engine.getTrackedCount(), 1, "B1 exactly 1 tracked replacement label")

        -- Externally remove the SOLE tracked replacement label
        for i = symAPI:getSymbolCount() - 1, 0, -1 do
            local s = symAPI:getSymbolByIndex(i)
            if s:isText() and s:getUntranslatedText() == "MapLabel_Ashenwood" then
                symAPI:removeSymbolByIndex(i)
                break
            end
        end

        -- initDataAndStyle() triggers onAnnotationsReinitialized() -> MUST NOT discard _suppressedOriginals!
        ISWorldMap_instance:initDataAndStyle()
        Options.controls.masterSwitch:setValue(false)
        assertTrue(Engine.sync(ISWorldMap_instance), "B1 master OFF sync")
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 1,
            "B1 original nearby Ashenwood restored (snapshot NOT lost!)")

        Options.controls.masterSwitch:setValue(true)
        activeModsList = {}
        assertTrue(Engine.sync(ISWorldMap_instance), "B1 teardown")
    end

    -- --- B2 exact Codex repro ---
    do
        -- Ensure Louisville texts are rewritten & tracked
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "MapLabel_LouisvilleTrainStation" end), 2,
            "B2 both Louisville texts rewritten")

        -- Inject a single getSymbolByIndex() throw during Step 3 rewrite scan (Tracker count == 0)
        local origGet = symAPI.getSymbolByIndex
        local threw = false
        symAPI.getSymbolByIndex = function(self, idx)
            if not threw then
                threw = true
                error("transient rewrite scan enum error")
            end
            return origGet(self, idx)
        end
        local okDuringThrow = Engine.sync(ISWorldMap_instance)
        symAPI.getSymbolByIndex = origGet
        assertFalse(okDuringThrow, "B2 sync returns false when rewrite enumeration had an error")

        local victim
        for sym,rec in pairs(Engine._rewritesBySymbol) do
            if rec.rewriteKey=="MapLabel_LouisvilleTrainStation" then victim=sym; break end
        end
        assertTrue(victim~=nil)
        for _,k in ipairs({"isShared","isText","getUntranslatedText","getScale"}) do
            local old=victim[k]
            victim[k]=function() error("transient "..k) end
            assertFalse(Engine.sync(ISWorldMap_instance),k)
            assertTrue(Engine._rewritesBySymbol[victim]~=nil,"retain unreadable rewrite")
            victim[k]=old
        end
        -- Once API recovers, master OFF MUST STILL restore both exact Louisville originals!
        Options.controls.masterSwitch:setValue(false)
        assertTrue(Engine.sync(ISWorldMap_instance), "B2 master OFF succeeds after recovery")
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Louisville<br>Train Station" end), 1,
            "B2 Louisville <br> restored intact!")
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Louisville<BR>Train Station" end), 1,
            "B2 Louisville <BR> restored intact!")
        Options.controls.masterSwitch:setValue(true)
        assertTrue(Engine.sync(ISWorldMap_instance), "B2 final restore")
    end
end)

-- =========================================================================
-- Test 10: P1b.4 Repros (B1 Reverted Restore Keeps Snapshot, B2 Full-FP Reuse Guard, Transient isShared Throw)
-- =========================================================================

runTest("10. P1b.4 repros: B1 reverted restore retry, B2 full-FP recycled player guard, transient isShared throw", function()
    -- --- B1: setScale() throws once during restore while revert succeeds -> next sync restores original! ---
    do
        activeModsList = { "\\AshenwoodmodNewB42" }
        assertTrue(Engine.sync(ISWorldMap_instance), "B1 suppress Ashenwood")
        activeModsList = {}

        local origAddUntran = symAPI.addUntranslatedText
        local threwOnce = false
        symAPI.addUntranslatedText = function(self, text, layerID, x, y)
            local s = origAddUntran(self, text, layerID, x, y)
            if text == "Ashenwood" and not threwOnce then
                threwOnce = true
                s.setScale = function() error("boom setScale once") end
            end
            return s
        end
        Engine.sync(ISWorldMap_instance)
        symAPI.addUntranslatedText = origAddUntran

        assertEq(#Engine._pendingLeakedRestores, 0, "B1 reverted restore MUST NOT enqueue _pendingLeakedRestores")
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 0,
            "B1 reverted symbol cleanly removed on failed attempt")

        assertTrue(Engine.sync(ISWorldMap_instance), "B1 retry sync succeeds")
        assertEq(countSymbols(function(s) return s:isText() and s:getUntranslatedText() == "Ashenwood" and s:getWorldX() == 11535 end), 1,
            "B1 original Ashenwood restored cleanly on retry!")
    end

    -- --- B2: Dual-fault leaked wrapper recycled into same-pos/same-text player symbol with scale=2.5 MUST NOT be mutated! ---
    do
        activeModsList = { "\\AshenwoodmodNewB42" }
        assertTrue(Engine.sync(ISWorldMap_instance), "B2 suppress Ashenwood")
        activeModsList = {}

        local origAddUntran = symAPI.addUntranslatedText
        local origRemove = symAPI.removeSymbolByIndex
        local leakedSym = nil
        symAPI.addUntranslatedText = function(self, text, layerID, x, y)
            local s = origAddUntran(self, text, layerID, x, y)
            if text == "Ashenwood" then
                leakedSym = s
                s.setUserDefined = function() error("boom setUserDefined") end
            end
            return s
        end
        symAPI.removeSymbolByIndex = function(self, idx)
            if self:getSymbolByIndex(idx) == leakedSym then
                error("boom remove revert")
            end
            return origRemove(self, idx)
        end
        assertFalse(Engine.sync(ISWorldMap_instance), "B2 dual-fault fails")
        symAPI.addUntranslatedText = origAddUntran
        symAPI.removeSymbolByIndex = origRemove

        -- Remove leakedSym to return wrapper to pool, then create player symbol at EXACT same pos/text/layer with scale=2.5
        for i = symAPI:getSymbolCount() - 1, 0, -1 do
            if symAPI:getSymbolByIndex(i) == leakedSym then
                symAPI:removeSymbolByIndex(i)
                break
            end
        end
        local playerReused = symAPI:addUntranslatedText("Ashenwood", "text-town", 11535, 11424)
        playerReused:setScale(2.5)
        assertTrue(playerReused == leakedSym, "B2 verified wrapper recycled")
        assertTrue(playerReused:isUserDefined(), "B2 player symbol starts userDefined=true")

        assertTrue(Engine.sync(ISWorldMap_instance), "B2 sync runs")
        assertTrue(playerReused:isUserDefined(), "B2 recycled player symbol stays userDefined=true!")
        assertNear(playerReused:getScale(), 2.5, 1e-4, "B2 recycled player symbol keeps scale=2.5!")
        -- Clean up playerReused and re-seed normal Ashenwood for next sub-test
        for i = symAPI:getSymbolCount() - 1, 0, -1 do
            if symAPI:getSymbolByIndex(i) == playerReused then symAPI:removeSymbolByIndex(i) end
        end
        local fresh = symAPI:addUntranslatedText("Ashenwood", "text-town", 11535, 11424)
        fresh:setUserDefined(false)
    end

    -- --- Important: Transient isShared() throw during pending repair keeps record & retries cleanly ---
    do
        activeModsList = { "\\AshenwoodmodNewB42" }
        assertTrue(Engine.sync(ISWorldMap_instance), "Imp suppress Ashenwood")
        activeModsList = {}

        local origAddUntran = symAPI.addUntranslatedText
        local origRemove = symAPI.removeSymbolByIndex
        local leakedSym = nil
        local origSetUser = nil
        symAPI.addUntranslatedText = function(self, text, layerID, x, y)
            local s = origAddUntran(self, text, layerID, x, y)
            if text == "Ashenwood" then
                leakedSym = s
                origSetUser = s.setUserDefined
                s.setUserDefined = function() error("boom setUserDefined") end
            end
            return s
        end
        symAPI.removeSymbolByIndex = function(self, idx)
            if self:getSymbolByIndex(idx) == leakedSym then error("boom remove revert") end
            return origRemove(self, idx)
        end
        assertFalse(Engine.sync(ISWorldMap_instance), "Imp dual-fault fails")
        symAPI.addUntranslatedText = origAddUntran
        symAPI.removeSymbolByIndex = origRemove
        leakedSym.setUserDefined = origSetUser

        -- Inject transient isShared() throw on next sync -> MUST fail & keep pending record!
        local origIsShared = leakedSym.isShared
        leakedSym.isShared = function() error("transient isShared throw") end
        assertFalse(Engine.sync(ISWorldMap_instance), "Imp sync returns false when isShared threw")
        assertEq(#Engine._pendingLeakedRestores, 1, "Imp pending repair record RETAINED after isShared throw")
        assertTrue(leakedSym:isUserDefined(), "Imp still userDefined=true before recovery")

        -- Recover isShared() -> third sync repairs cleanly!
        leakedSym.isShared = origIsShared
        assertTrue(Engine.sync(ISWorldMap_instance), "Imp third sync succeeds")
        assertEq(#Engine._pendingLeakedRestores, 0, "Imp pending queue cleared after repair")
        assertFalse(leakedSym:isUserDefined(), "Imp repaired to userDefined=false cleanly!")
    end

    -- --- P1b.5: Leaked non-user symbol (setUserDefined succeeded, style+remove threw) recycled into identical-style player symbol MUST NOT be mutated! ---
    do
        activeModsList = { "\\AshenwoodmodNewB42" }
        assertTrue(Engine.sync(ISWorldMap_instance), "P1b.5 suppress Ashenwood")
        activeModsList = {}

        local origAddUntran = symAPI.addUntranslatedText
        local origRemove = symAPI.removeSymbolByIndex
        local leakedNonUser = nil
        symAPI.addUntranslatedText = function(self, text, layerID, x, y)
            local s = origAddUntran(self, text, layerID, x, y)
            if text == "Ashenwood" then
                leakedNonUser = s
                -- setUserDefined(false) SUCCEEDS, then setScale throws + remove throws!
                s.setScale = function() error("boom setScale after setUserDefined(false)") end
            end
            return s
        end
        symAPI.removeSymbolByIndex = function(self, idx)
            if self:getSymbolByIndex(idx) == leakedNonUser then error("boom revert remove") end
            return origRemove(self, idx)
        end
        assertFalse(Engine.sync(ISWorldMap_instance), "P1b.5 style+revert dual-fault fails")
        symAPI.addUntranslatedText = origAddUntran
        symAPI.removeSymbolByIndex = origRemove
        assertFalse(leakedNonUser:isUserDefined(), "P1b.5 leaked symbol had userDefined=false")

        -- Remove leakedNonUser to pool, then recycle EXACT same wrapper as identical-style PLAYER symbol (userDefined=true!)
        for i = symAPI:getSymbolCount() - 1, 0, -1 do
            if symAPI:getSymbolByIndex(i) == leakedNonUser then
                symAPI:removeSymbolByIndex(i)
                break
            end
        end
        local playerSameStyle = symAPI:addUntranslatedText("Ashenwood", "text-town", 11535, 11424)
        assertTrue(playerSameStyle == leakedNonUser, "P1b.5 verified wrapper recycled")
        assertTrue(playerSameStyle:isUserDefined(), "P1b.5 player symbol starts userDefined=true")

        assertTrue(Engine.sync(ISWorldMap_instance), "P1b.5 sync runs")
        assertTrue(playerSameStyle:isUserDefined(), "P1b.5 recycled player symbol stays userDefined=true!")

        -- Re-enabling Ashenwood MUST NOT suppress the player symbol!
        activeModsList = { "\\AshenwoodmodNewB42" }
        assertTrue(Engine.sync(ISWorldMap_instance), "P1b.5 re-enable Ashenwood")
        assertEq(countSymbols(function(s) return s == playerSameStyle and s:isUserDefined() end), 1,
            "P1b.5 player symbol still untouched after re-enabling Ashenwood!")
        activeModsList = {}
    end
end)

runTest("11. Early map render, late OnGameStart and map replacement", function()
    fireEvent("OnMainMenuEnter")
    PackManager.reset()
    memFiles, memStates = {}, nil
    mapSymbols, symbolPool = {}, {}
    defaultAnnotationsInitialized = false
    ISWorldMap_instance = nil
    definedTextureSymbols.Raccoon = true
    memFiles["early.json"] = assert(Json.encode({
        schemaVersion = 1, packId = "early", name = "Early map",
        regions = {{
            id = "town", name = "Town", defaultEnabled = true,
            scope = { type = "vanilla", modIds = Json.array() },
            symbols = {
                { id = "ico", kind = "texture", symbolId = "Raccoon", x = 10613.76, y = 9642.36 },
                { id = "txt", kind = "text", text = "Diner", x = 10621.93, y = 9661.74 },
            },
        }},
    }))
    memStates = '{"early":{"enabled":true,"regions":{"town":true},"source":"file","sourceId":"early.json"}}'
    local function isIcon(s) return s:isTexture() and s:getSymbolID() == "Raccoon" end
    local function isLabel(s) return s:isText() and s:getTranslatedText() == "Diner" end
    ISWorldMap.ShowWorldMap(0)
    assertEq(countSymbols(isIcon), 1, "pack icon already rendered at startup")
    assertEq(countSymbols(isLabel), 1, "pack text already rendered at startup")
    local player = symAPI:addTexture("Raccoon", 10613.76, 9642.36)
    local foreign = symAPI:addTexture("Raccoon", 10613.76, 9642.36)
    foreign:setUserDefined(false)
    local oldCount = Engine.getTrackedCount()
    local getAPI = mapAPI.getSymbolsAPIv2
    mapAPI.getSymbolsAPIv2 = function() error("map temporarily not ready") end
    fireEvent("OnGameStart")
    assertFalse(Engine.sync(ISWorldMap_instance), "missing API defers rebuild")
    assertEq(Engine.getTrackedCount(), oldCount, "keep ownership during startup")
    mapAPI.getSymbolsAPIv2 = getAPI
    ISWorldMap_instance:prerender()
    assertEq(countSymbols(isIcon), 3, "no duplicate icon after late startup")
    assertEq(countSymbols(isLabel), 1, "no duplicate note after late startup")
    fireEvent("OnGameStart")
    assertTrue(PackManager.setPackEnabled("early", false), "disable before next render")
    assertTrue(Engine.sync(ISWorldMap_instance), "reconcile once")
    assertEq(countSymbols(isIcon), 2, "only the foreign and player icons remain")
    assertEq(countSymbols(isLabel), 0, "no stale pack text")
    assertEq(countSymbols(function(s) return s == player and s:isUserDefined() end), 1, "player survives")
    assertEq(countSymbols(function(s) return s == foreign end), 1, "third-party icon survives")

    assertTrue(PackManager.setPackEnabled("early", true), "enable for second map")
    assertTrue(Engine.sync(ISWorldMap_instance), "re-enable")
    assertEq(countSymbols(isIcon), 3, "one new pack icon")
    local oldGeneration = Engine._tracker:getGeneration()
    fireEvent("OnGameStart")
    -- A different symbols API must discard prior restoration data even
    -- when the menu transition was skipped. Do not touch the old map.
    local oldMap = mapSymbols
    mapSymbols, symbolPool = {}, {}
    local otherAPI = setmetatable({}, { __index = symAPI })
    mapAPI.getSymbolsAPIv2 = function() return otherAPI end
    assertTrue(Engine.sync(ISWorldMap_instance), "second map first render")
    assertTrue(Engine._tracker:getGeneration() > oldGeneration, "new ownership generation")
    assertEq(countSymbols(isIcon), 1, "new map has one icon")
    assertEq(countSymbols(isLabel), 1, "new map has one note")
    local oldIcons = 0
    for _, sym in ipairs(oldMap) do if isIcon(sym) then oldIcons = oldIcons + 1 end end
    assertEq(oldIcons, 3, "no deletion through stale API")
    fireEvent("OnMainMenuEnter")
    assertEq(Engine.getTrackedCount(), 0, "menu releases all references")
    mapAPI.getSymbolsAPIv2 = getAPI
end)

-- Real text-town controls, including native raw strings, translated strings,
-- stock keys, player-owned symbols, and an already hidden foreign symbol.
local function seedTown(text,x,y,plain,layer)
    local s
    if plain then s=symAPI:addTranslatedText(text,layer or "text-town",x,y)
    else s=symAPI:addUntranslatedText(text,layer or "text-town",x,y) end
    s:setUserDefined(false)
    s._visible=true
    s.setVisible=function(self,v) self._visible=v end
    s.isVisible=function(self) return self._visible end
    return s
end

local function setupTowns(ids,dirs)
    Engine.resetSession()
    PackManager.reset()
    memFiles,memStates={},nil
    mapSymbols,symbolPool={},{}
    activeModsList=ids
    getLotDirectories=function() return dirs end
    getMapFoldersForMod=function(id) return {id} end
    getMapInfo=function(dir) return {title=dir.." Town"} end
    Options.controls.masterSwitch={value=true}
    Options.controls.enableModLabels={value=true}
    Options.controls.hideCovered={value=true}
    Options.controls.discoverMaps={value=true}
    Options.controls.categoryFilter=nil
    listFilesInModDirectory=function()
        return {"38_38.lotheader","39_39.lotheader","40_40.lotheader",
            "41_38.lotheader","42_38.lotheader","42_39.lotheader","worldmap-annotations.lua"}
    end
end

runTest("12. Town ownership, exact native sites, distant aliases and reversible suppression",function()
    local registry = require("CML_Registry")
    local mi = require("CML_MapIndex")
    registry.registerMod({id="u_test",modIds={"Upper"},labels={
        {key="MapLabel_NewCity",x=10040,y=10040,type="Town"},
        {key="MapLabel_SecondTown",x=10230,y=10230,type="Town"}}})
    registry.registerMod({id="l_test",modIds={"Lower"},labels={
        {key="MapLabel_OldCity",x=10030,y=10030,type="Town"}}})
    translations.MapLabel_NewCity="New City"
    translations.UI_CML_Author_en_MapLabel_NewCity="New<br>City"
    translations.MapLabel_SecondTown="Second Town"
    translations.MapLabel_OldCity="Old City"
    setupTowns({"Upper","Lower"},{"Upper","Lower","Muldraugh, KY"})
    local stock=seedTown("MapLabel_Muldraugh",10754,9926)
    local wrong=seedTown("MapLabel_Muldraugh",10755,9926)
    local near=seedTown("NEW CITY",10055,10055)
    local far=seedTown("New City",10350,10350,true)
    local unrelated=seedTown("New City South",10045,10045)
    local outside=seedTown("New City",9899,10040)
    local lower=seedTown("OLD CITY",10028,10030)
    local road=seedTown("New City",10045,10045,false,"text-building")
    local note=seedTown("NEW CITY",10045,10045)
    note:setUserDefined(true)
    local shared=seedTown("New City",10065,10070)
    shared:setShared(true)
    local other=seedTown("NEW CITY",10045,10052)
    other:setVisible(false)
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertFalse(stock:isVisible(),"covered vanilla town")
    local prefs,layers=require("CML_Visibility"),require("CML_ConstantLayers")
    local read,resolve=prefs.get,layers.resolve
    stock.setLayerID=function(self,id) self._layerID=id end
    stock.setPosition=function(self,x,y) self._x,self._y=x,y end
    prefs.get=function(scope,id) return scope=="vanilla" and id=="10754_9926" end
    layers.resolve=function() return "cml-always-text-town" end
    for i=1,2 do
        assertTrue(Engine.sync(ISWorldMap_instance))
        assertEq(stock:getLayerID(),"cml-always-text-town")
        assertFalse(stock:isVisible(),"local pin must respect town suppression")
    end
    prefs.get,layers.resolve=read,resolve
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertEq(stock:getLayerID(),"text-town")
    assertFalse(stock:isVisible(),"unpin must respect town suppression")
    assertTrue(Engine.activeSites["10754_9926"]~=nil,"editor keeps exact site")
    assertTrue(wrong:isVisible(),"offset stock key is not a native site")
    assertFalse(near:isVisible())
    assertFalse(far:isVisible(),"same town beyond legacy 150 radius")
    assertFalse(lower:isVisible(),"lower mod town")
    assertTrue(unrelated:isVisible() and outside:isVisible(),"different name or map")
    assertTrue(note:isVisible() and shared:isVisible() and road:isVisible())
    assertEq(countSymbols(function(s) return s==road end),1,"no cross-layer deletion")
    assertEq(Engine.getLastSyncStats().hiddenTowns,4)
    local report=require("CML_Coverage").inspect(10045,10045)
    local nativeCount=0
    for _,row in ipairs(report.labels) do
        if row.reason=="TownBelow" or row.reason=="TownDuplicate" then
            nativeCount=nativeCount+1
            assertTrue(row.hidden)
        end
    end
    assertEq(nativeCount,2,"only native lower and matching town, not notes or shared")
    assertTrue(Engine.sync(ISWorldMap_instance),"repeat sync")
    assertEq(Engine.getLastSyncStats().hiddenTowns,4)
    Options.controls.hideCovered.value=false
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertTrue(stock:isVisible() and lower:isVisible(),"coverage off restores lower layers")
    assertFalse(near:isVisible(),"same town still has its translation")
    Options.controls.hideCovered.value=true
    local menu={}
    mi.addMenu({addOption=function(_,n,ui,fn) menu[#menu+1]=fn end},ISWorldMap_instance,10045,10045)
    menu[2]()
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertTrue(stock:isVisible() and lower:isVisible(),"session exemption")
    assertEq(mi.describePoint(10045,10045).reason,"Exception")
    menu[2]()
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertFalse(stock:isVisible())
    local original=symAPI.addUntranslatedText
    symAPI.addUntranslatedText=function() error("missing substitute") end
    Engine.sync(ISWorldMap_instance)
    symAPI.addUntranslatedText=original
    assertTrue(near:isVisible() and far:isVisible(),"failed translation restores native names")
    assertTrue(Engine.sync(ISWorldMap_instance))
    Options.controls.masterSwitch.value=false
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertTrue(stock:isVisible() and near:isVisible() and far:isVisible() and lower:isVisible())
    assertFalse(other:isVisible(),"never reveal another mod's hidden town")
    assertEq(far:getTranslatedText(),"New City","plain text is not converted")
end)

runTest("13. Automatic names use live town inventory, not file existence",function()
    setupTowns({"Mystery"},{"Mystery","Muldraugh, KY"})
    local function autoCount()
        return countSymbols(function(s) return s:getTranslatedText()=="Mystery Town" end)
    end
    local stock=seedTown("MapLabel_Muldraugh",10754,9926)
    seedTown("Village Road",10040,10040,true,"text-place")
    local mine=seedTown("My House",10042,10042)
    mine:setUserDefined(true)
    local shared=seedTown("Shared",10043,10043)
    shared:setShared(true)
    assertTrue(Engine.sync(ISWorldMap_instance))
    local maps=require("CML_AuthorMaps")
    local function expectState(state)
        local rows=maps.inspect(ISWorldMap_instance)
        assertEq(#rows,1)
        assertEq(rows[1].state,state)
        return rows[1]
    end
    local auto=expectState("Auto")
    assertEq(auto.name,"Mystery Town")
    assertEq(autoCount(),1,"annotations with only POI/notes need a title")
    assertFalse(stock:isVisible(),"auto name replaces covered vanilla")
    local original=symAPI.addTranslatedText
    symAPI.addTranslatedText=function() error("injected failure") end
    Engine.sync(ISWorldMap_instance)
    symAPI.addTranslatedText=original
    assertTrue(stock:isVisible(),"no replacement: keep original")
    expectState("Todo")
    local native=seedTown("Mystery",10040,10040,true)
    local placeOption={getName=function() return "PlaceNames" end}
    mapAPI.getBoolean=function(_,key) return showNames end
    WorldMapOptions:onTickBox(1,false,placeOption)
    assertTrue(Engine.isDirty(),"user toggle forces one inventory refresh")
    native:setVisible(false)
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertEq(autoCount(),0,"disabled layer is not an empty map")
    expectState("Check")
    WorldMapOptions:onTickBox(1,true,placeOption)
    native:setVisible(true)
    mapAPI.getBoolean=nil
    local originalShared=native.isShared
    native.isShared=function() error("unknown ownership") end
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertEq(autoCount(),0,"ownership failure blocks speculative discovery")
    native.isShared=originalShared
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertEq(autoCount(),0,"actual native town wins")
    local seen=expectState("Named")
    assertEq(seen.x,10040)
    assertEq(seen.name,"Mystery")
    assertFalse(maps.current(ISWorldMap_instance,auto))
    assertFalse(stock:isVisible(),"native upper town replaces stock")
    assertEq(Engine._tracker:getCount(),0)
    assertTrue(Engine.hasActiveTrackedState(),"hidden native town is the only anchor")
    assertTrue(Engine.areTrackedSymbolsAlive(ISWorldMap_instance))
    stock:setVisible(true)
    assertFalse(Engine.areTrackedSymbolsAlive(ISWorldMap_instance),"native visibility reset")
    Engine.onAnnotationsReinitialized()
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertFalse(stock:isVisible(),"restore suppression after native reset")
    native:setVisible(false)
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertEq(autoCount(),1,"invisible original does not block auto label")
    native:setVisible(true)
    local getter=native.getWorldX
    native.getWorldX=function() error("unreadable town") end
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertEq(autoCount(),0,"incomplete scan never adds speculative names")
    expectState("Check")
    assertTrue(stock:isVisible())
    native.getWorldX=getter
    local mi=require("CML_MapIndex")
    getLotDirectories=function() return {"Mystery","Unknown","Muldraugh, KY"} end
    mi.invalidate(false)
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertTrue(stock:isVisible(),"unknown priority preserves originals")
    expectState("Check")
    assertEq(autoCount(),0)
end)

runTest("14. Maplewood case-insensitive exact name, failed restore and pooled note",function()
    setupTowns({"Maplewood"},{"Maplewood","Muldraugh, KY"})
    listFilesInModDirectory=function() return {"31_32.lotheader","31_33.lotheader",
        "32_32.lotheader","32_33.lotheader","worldmap-annotations.lua"} end
    translations.MapLabel_Maplewood="Localized"
    translations.UI_CML_Author_en_MapLabel_Maplewood="Maplewood"
    local native=seedTown("MAPLEWOOD",8273,8560)
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertFalse(native:isVisible(),"raw uppercase name matches English translation")
    local write=native.setVisible
    native.setVisible=function() error("retry") end
    Options.controls.enableModLabels.value=false
    assertFalse(Engine.sync(ISWorldMap_instance))
    native.setVisible=write
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertTrue(native:isVisible(),"next sync restores")
    Options.controls.enableModLabels.value=true
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertFalse(native:isVisible())
    native:setUserDefined(true)
    native.setVisible=function() error("must not touch pooled player note") end
    Options.controls.masterSwitch.value=false
    assertTrue(Engine.sync(ISWorldMap_instance))
    assertFalse(native:isVisible())
    fireEvent("OnMainMenuEnter")
    getLotDirectories,getMapFoldersForMod,listFilesInModDirectory,getMapInfo=nil,nil,nil,nil
end)

runTest("15. Modern halo ownership, zoom, subtitles, print restore and draw failure",function()
    local Theme=require("CML_Theme")
    local ui=ISWorldMap_instance
    Engine.resetSession()
    mapSymbols,symbolPool={},{}
    activeModsList={"Upper"}
    Options.controls.masterSwitch={value=true}
    Options.controls.enableModLabels={value=true}
    Options.controls.enableVanillaRewrite={value=true}
    Options.controls.discoverMaps={value=false}
    Options.controls.categoryFilter=nil
    local make=symAPI.addUntranslatedText
    function symAPI:addUntranslatedText(...)
        local sym=make(self,...)
        sym._visible=true
        sym.isVisible=function(v) return v._visible end
        sym.setVisible=function(v,b) v._visible=b end
        return sym
    end
    mapAPI.getStyleAPI=function() return {getLayerByName=function(_,id)
        return {getFillStops=function() return 2 end,getFillZoom=function(_,i) return 13+i*.5 end,
            getFillRed=function() return 0 end,getFillGreen=function() return 0 end,
            getFillBlue=function() return 0 end,getFillAlpha=function(_,i) return i==0 and 255 or 0 end}
    end} end
    local native=seedTown("Louisville<br>Train Station",12500,1500,false,"text-building")
    local stock=seedTown("MapLabel_Muldraugh",10754,9926)
    local secondStock=seedTown("MapLabel_Muldraugh",10754,9926)
    local detailStock=seedTown("MapLabel_Muldraugh",10754,9926)
    detailStock:setMinZoom(12)
    stock.hasCustomColor=function() return false end
    secondStock.hasCustomColor,detailStock.hasCustomColor=stock.hasCustomColor,stock.hasCustomColor
    stock.setPosition=function(self,x,y) self._x,self._y=x,y end
    secondStock.setPosition,detailStock.setPosition=stock.setPosition,stock.setPosition
    native.hasCustomColor=stock.hasCustomColor
    translations.MapLabel_Muldraugh="Muldraugh"
    local note=seedTown("Louisville<br>Train Station",12500,1500)
    note:setUserDefined(true)
    local shared=seedTown("Louisville<br>Train Station",12500,1500)
    shared:setShared(true)
    local function deny() error("protected symbol was mutated") end
    shared.setVisible,note.setVisible=deny,deny
    local zoom=11
    mapAPI.getZoomF=function() return zoom end
    -- Separate the fixture towns so the bilingual test exercises a clear
    -- view. A projection mapping every anchor to one pixel is a collision.
    mapAPI.worldToUIX=function(_,x) return 80+(x-10040)*.8 end
    mapAPI.worldToUIY=function(_,x,y) return 220+(y-10040)*.8 end
    mapAPI.getBoolean=function() return showNames end
    showNames=true
    UIFont={Small="small",Medium="medium",SdfBold="bold"}
    ui.width,ui.height=800,600
    translations.UI_CML_Author_cn_MapLabel_NewCity="New City CN"
    translations.UI_CML_Author_en_MapLabel_NewCity="New City EN"
    translations.UI_CML_Author_cn_MapLabel_Muldraugh="stock CN"
    translations.UI_CML_Author_en_MapLabel_Muldraugh="stock EN"
    local drawn={}
    ui.drawTextZoomed=function(_,text,x,y,scale,r,g,b,a,font)
        drawn[text]=true
        if a==.92 then drawn.halo=r end
        if text=="New City" then
            drawn.modInk,drawn.modAlpha=r,a
            drawn.modCalls=(drawn.modCalls or 0)+1
        end
        if text=="New City" and a==.94 then drawn.modHalo=g end
    end
    local priorTranslator=Translator
    Translator={getLanguage=function() return {name=function() return "CN" end} end}
    assertTrue(Theme.setPreferences({uiMode="classic",bigLabelStyle="modern_halo",showBilingualSubtitle=true}))
    assertTrue(Engine.sync(ui))
    assertTrue(Theme.getBigLabelStyle().id=="vanilla_print" and #Engine._activeLabelOverlay==0,
        "legacy explicit style cannot override classic")
    assertTrue(Theme.setPreferences({uiMode="modern"}))
    assertTrue(Theme.getBigLabelStyle().showBilingualSubtitle,"modern preference survives classic")
    assertTrue(Engine.sync(ui))
    assertTrue(native:isVisible(),"building uses native rendering by default")
    local cats=Theme.getPreferences().haloCategories
    cats.Building=true
    assertTrue(Theme.setPreferences({haloCategories=cats}))
    assertTrue(Engine.sync(ui))
    assertFalse(native:isVisible(),"verified vanilla rewrite hidden when selected")
    assertTrue(note:isVisible() and shared:isVisible(),"protected symbols remain")
    ui:prerender()
    assertTrue(drawn["New City"] and drawn["New City EN"],"bilingual overlay")
    assertTrue(drawn["Muldraugh"] and not stock:isVisible(),"known vanilla site without rewrite")
    assertTrue(drawn["stock EN"] and not secondStock:isVisible(),"duplicate native sites retain one bilingual visual")
    local stockCount,detailCount=0,0
    for _,entry in ipairs(Engine._activeLabelOverlay) do
        if entry.x==10754 and entry.y==9926 then
            if entry.minZoom==12 then detailCount=detailCount+1 else stockCount=stockCount+1 end
        end
    end
    assertEq(stockCount,1,"duplicate native sites draw once")
    assertEq(detailCount,1,"different zoom bands remain independent")
    assertNear(drawn.halo,245/255,.001,"ivory outline")
    assertNear(drawn.modInk,22/255,.001,"mod map ink")
    assertNear(drawn.modHalo,244/255,.001,"mod map halo")
    drawn={}
    assertTrue(Engine.sync(ui))
    ui:prerender()
    assertTrue(drawn["Muldraugh"] and drawn["stock EN"],"Simplified Chinese uses the stock English subtitle")
    Translator={getLanguage=function() return {name=function() return "CH" end} end}
    drawn={}
    ui:prerender()
    assertFalse(drawn["New City EN"] or drawn["stock EN"],"cached subtitles require CN even for a Chinese primary")
    Translator={getLanguage=function() return {name=function() return "EN" end} end}
    drawn={}
    ui:prerender()
    assertFalse(drawn["New City EN"] or drawn["stock EN"],"no cached subtitles after a locale switch")
    assertTrue(Theme.setPreferences({showBilingualSubtitle=true}))
    drawn={}
    assertTrue(Engine.sync(ui))
    ui:prerender()
    assertTrue(drawn["New City"] or drawn["Muldraugh"],"English locale keeps the primary label")
    assertFalse(drawn["New City EN"] or drawn["stock EN"],"non-Chinese locale never draws an English subtitle")
    for _,lang in ipairs({"CH","ZH","FR","RU","KO","JP","DE"}) do
        Translator={getLanguage=function() return {name=function() return lang end} end}
        drawn={}
        assertTrue(Engine.sync(ui))
        ui:prerender()
        assertTrue(drawn["New City"] and drawn["Muldraugh"],"keep both primary labels "..lang)
        assertFalse(drawn["stock CN"] or drawn["New City CN"] or drawn["New City EN"] or drawn["stock EN"],"no subtitle "..lang)
    end
    Translator=priorTranslator
    assertTrue(Engine.setDraftTranslation("freshLocaleTest","A CN only name",nil))
    assertFalse(Engine._draftTranslations.freshLocaleTest.en,"never synthesize an English name")
    Engine.setDraftTranslation("freshLocaleTest",nil,nil)
    translations.MapLabel_Muldraugh="Muldraugh"
    local personal=require("CML_PersonalLabels")
    local getPersonal=personal.get
    personal.get=function(scope,id,key)
        if scope=="vanilla" and id=="10754_9926" then return {cn="my stock name"} end
        return getPersonal(scope,id,key)
    end
    drawn={}
    assertTrue(Engine.sync(ui))
    ui:prerender()
    assertTrue(drawn["Muldraugh"] and not drawn["my stock name"] and not drawn["stock EN"],"non-Chinese locale has no subtitle")
    personal.get=getPersonal
    local index=require("CML_MapIndex")
    local discover,translated=index.discover,symAPI.addTranslatedText
    Options.controls.discoverMaps.value=true
    index.discover=function(add)
        add({key="CML_Auto_Test",modIds={"Upper"},autoText="Auto Town",autoDir="Upper",
            type="Town",x=10070,y=10050})
    end
    function symAPI:addTranslatedText(...)
        local sym=translated(self,...)
        sym._visible=true
        sym.isVisible=function(v) return v._visible end
        sym.setVisible=function(v,b) v._visible=b end
        return sym
    end
    assertTrue(Engine.sync(ui))
    local discovered
    for _,record in ipairs(Engine._activeLabelOverlay) do
        if record.rows[1].text=="Auto Town" then discovered=record end
    end
    assertTrue(discovered and discovered.source=="mod","uncatalogued map uses the mod track")
    index.discover,symAPI.addTranslatedText=discover,translated
    Options.controls.discoverMaps.value=false
    local original=Theme.getPreferences()
    local profiles=Theme.copy(original.sourceProfiles)
    profiles.vanilla.followMapColor=false
    profiles.vanilla.textColor="#334455"
    assertTrue(Theme.setPreferences({splitModAndVanilla=false,sourceProfiles=profiles,haloThicknessPreset="none"}))
    assertTrue(Theme.preview({splitModAndVanilla=true,haloThicknessPreset="bold"}))
    drawn={}
    assertTrue(Engine.sync(ui))
    ui:prerender()
    assertNear(drawn.modInk,51/255,.001,"committed shared ink despite preview")
    assertEq(drawn.modCalls,1,"no outline during preview")
    Theme.preview(nil)
    local city
    for _,entry in ipairs(require("CML_Registry").mods) do
        if entry.id=="u_test" then city=entry.labels[1] end
    end
    city.r,city.g,city.b,city.a=.8,.3,.1,.65
    drawn={}
    assertTrue(Engine.sync(ui))
    ui:prerender()
    assertNear(drawn.modInk,.8,.001,"explicit author ink overrides shared ink")
    assertNear(drawn.modAlpha,.65,.001,"explicit author alpha")
    city.rotation=15
    drawn={}
    assertTrue(Engine.sync(ui))
    ui:prerender()
    assertFalse(drawn["New City"],"missing rotation API keeps native appearance")
    do
        local function rotatedCity()
            for _,s in ipairs(mapSymbols) do
                if s:getRotation()==15 and s:getUntranslatedText()=="MapLabel_NewCity" then return s end
            end
        end
        assertTrue(rotatedCity():isVisible(),"native rotation visible before takeover")
        assertTrue(Theme.setPreferences({haloThicknessPreset="standard"}))
        local oldJava=ui.javaObject
        local turns,personalTurns=0,0
        personal.get=function(scope,id,key)
            if scope=="vanilla" and id=="10754_9926" then return {rotation=35} end
            return getPersonal(scope,id,key)
        end
        ui.javaObject={getAPIv3=oldJava.getAPIv3,DrawTextSdfRotated=function(_,id,text,x,y,ax,ay,angle)
            if text=="New City" and angle==15 then turns=turns+1 end
            if text=="Muldraugh" and angle==35 then personalTurns=personalTurns+1 end
        end}
        symAPI.getTextLayoutHeight=function() return 20 end
        symAPI.getTextLayoutWidth=function(_,s) return #s*10 end
        symAPI.getDisplayScale=function() return 1 end
        assertTrue(Engine.sync(ui))
        assertFalse(rotatedCity():isVisible(),"modern rotation hides the matching native symbol")
        ui:prerender()
        assertTrue(turns>=5,"authored rotation includes the modern halo")
        assertTrue(personalTurns>=5 and not stock:isVisible(),"personal rotation keeps the modern halo")
        ui.javaObject.DrawTextSdfRotated=function() error("widget replaced") end
        ui:prerender()
        assertTrue(Engine._dirty,"failed rotated draw schedules restoration")
        ui:prerender()
        assertTrue(rotatedCity():isVisible(),"native rotation restored after Java failure")
        assertTrue(stock:isVisible() and stock:getRotation()==35,"personal angle survives native recovery")
        local beforeTurns=turns
        ui.javaObject={getAPIv3=oldJava.getAPIv3,DrawTextSdfRotated=function(_,id,text,x,y,ax,ay,angle)
            if text=="New City" and angle==15 then turns=turns+1 end
        end}
        assertTrue(Engine.sync(ui))
        ui:prerender()
        assertTrue(turns>beforeTurns and not rotatedCity():isVisible(),"replacement map widget retries modern rotation")
        personal.get=getPersonal
        assertFalse(ui._cmlOverlayFailed,"other overlays stay enabled")
        symAPI.getTextLayoutHeight,symAPI.getTextLayoutWidth,symAPI.getDisplayScale=nil,nil,nil
        ui.javaObject,ui._cmlNoGround=oldJava,nil
    end
    city.r,city.g,city.b,city.a,city.rotation=nil,nil,nil,nil,nil
    assertTrue(Theme.setPreferences(original))
    assertTrue(Engine.sync(ui))
    zoom,drawn=18,{}
    ui:prerender()
    assertFalse(drawn["New City"] or drawn["Muldraugh"],"outside town range")
    assertTrue(Theme.setPreferences({uiMode="classic",bigLabelStyle="follow"}))
    assertTrue(Engine.sync(ui))
    assertTrue(stock:isVisible() and secondStock:isVisible() and detailStock:isVisible()
        and native:isVisible() and #Engine._activeLabelOverlay==0,"print restored")
    assertTrue(Theme.setPreferences({uiMode="modern",showBilingualSubtitle=false}))
    assertTrue(Engine.sync(ui))
    zoom,drawn=11,{}
    ui:prerender()
    assertTrue(drawn["New City"] and not drawn["New City EN"])
    assertTrue(drawn["Muldraugh"] and not drawn["stock CN"],"stock subtitle is optional too")
    ui.drawTextZoomed=function() error("draw failure") end
    ui:prerender()
    ui:prerender()
    assertTrue(native:isVisible() and #Engine._activeLabelOverlay==0,"native fallback")
end)

runTest("Menu refreshes the two cached listings without changing authors or other mods", function()
    local locale = require("CML_Locale")
    local oldInfo, oldTr = getModInfoByID, Translator
    local lang, calls, lookups = "CN", 0, 0
    local function newListing(id)
        return { id=id, name="Old", desc="Old", author="Unchanged",
            getId=function(self) return self.id end }
    end
    local mods = { CustomMapLabels=newListing("CustomMapLabels"),
        CustomMapLabels_Packs=newListing("CustomMapLabels_Packs"), other=newListing("other") }
    getModInfoByID = function(id) lookups=lookups+1; return mods[id] end
    Translator = { readModTranslation=function(m)
        calls=calls+1
        m.name=m.id..lang
        m.desc=lang.." body"
    end }
    local function check(count)
        fireEvent("OnMainMenuEnter")
        assertEq(calls,count,"one native refresh per loaded module")
        for _,id in ipairs({"CustomMapLabels","CustomMapLabels_Packs"}) do
            assertEq(mods[id].name,id..lang,"cached name")
            assertEq(mods[id].desc,lang.." body","cached description")
            assertEq(mods[id].author,"Unchanged","author")
        end
        assertEq(mods.other.name,"Old","foreign manifest untouched")
    end
    check(2)
    lang="EN"
    check(4)
    local before=lookups
    assertFalse(locale.refreshModListing("other"),"unrelated ID")
    assertEq(lookups,before,"reject before looking up other mods")
    getModInfoByID=function() return mods.other end
    assertFalse(locale.refreshModListing("CustomMapLabels"),"wrong ID")
    getModInfoByID=function() return nil end
    assertFalse(locale.refreshModListing("CustomMapLabels"),"missing manifest")
    assertEq(calls,4,"never translate another entry")
    getModInfoByID=function() error("lookup unavailable") end
    assertFalse(locale.refreshModListing("CustomMapLabels"),"lookup fault")
    getModInfoByID=function() return mods.CustomMapLabels end
    Translator.readModTranslation=function() error("reader unavailable") end
    assertFalse(locale.refreshModListing("CustomMapLabels"),"native error")
    Translator.readModTranslation=nil
    assertFalse(locale.refreshModListing("CustomMapLabels"),"missing binding")
    getModInfoByID,Translator=oldInfo,oldTr
end)

Storage.resetBackend()
PackManager.reset()
print("ALL " .. tostring(passed) .. " P1b.5 RUNTIME TESTS PASSED!")
