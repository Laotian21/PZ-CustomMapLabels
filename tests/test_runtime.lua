-- End-to-end Lua 5.1 / Kahlua2 runtime test suite for CustomMapLabels v3.0
-- Runs both under standard lua5.1 (CI) and PZ's native Kahlua2 VM (via tests/KahluaRunner.java).

if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;" .. package.path
end

local function assertEq(actual, expected, msg)
    if actual ~= expected then
        error((msg or "Assertion failed") .. " | expected=" .. tostring(expected) .. ", actual=" .. tostring(actual))
    end
end

local function assertTrue(cond, msg)
    if not cond then
        error(msg or "Expected true")
    end
end

local function assertFalse(cond, msg)
    if cond then
        error(msg or "Expected false")
    end
end

local function assertNear(actual, expected, eps, msg)
    if math.abs((actual or 0) - expected) > (eps or 1e-4) then
        error((msg or "Float assertion failed") .. " | expected=" .. tostring(expected) .. ", actual=" .. tostring(actual))
    end
end

-- =========================================================================
-- 1. Minimal Project Zomboid Build 42 API Mock
-- =========================================================================

local registeredEvents = {}
local function makeEvent(name)
    registeredEvents[name] = {}
    return {
        Add = function(fn)
            table.insert(registeredEvents[name], fn)
        end,
    }
end

local function fireEvent(name, ...)
    for _, fn in ipairs(registeredEvents[name] or {}) do
        fn(...)
    end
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
        contains = function(_, target)
            for _, v in ipairs(activeModsList) do
                if v == target then return true end
            end
            return false
        end,
    }
end

local translations = {
    -- Mod labels
    MapLabel_Willowbrook_Bastion = "柳溪镇",
    MapLabel_WreckingYardWillowbrook_Bastion = "废车场",
    MapLabel_Ashenwood = "灰木镇",
    -- Vanilla extra
    MapLabel_StorageUnitClarkStorageMuldraugh = "克拉克仓储",
    MapLabel_WreckingYardEchoCreek = "废车场",
    -- Vanilla rewrites (case-sensitive exact keys!)
    MapLabel_KentuckyStatePrison = "肯塔基州立监狱",
    MapLabel_DARKWALLOWLAKE = "黑沼湖",
    MapLabel_LouisvilleTrainStation = "路易斯维尔火车站",
    -- Third-party registered test mod
    MapLabel_ThirdPartyBase = "第三方基地",
    -- Heuristic fallback test
    MapLabel_CustomModLandmark = "模组地标",
    -- UI strings
    UI_CML_PanelTitle = "自定义地图标签",
    UI_CML_Debug_MenuTitle = "[CML 调试] 标签采集工具",
    UI_CML_Debug_CopyJson = "复制 JSON 标签模板",
    UI_CML_Debug_CopyLua = "复制 Lua 注册片段",
    UI_CML_Debug_InspectNearby = "在控制台输出附近地图符号信息",
    UI_CML_Debug_ForceSync = "强制重载全部 CML 标签",
    UI_CML_Packs_Title = "CML 标签包管理器",
}

function getTextOrNull(key)
    return translations[key]
end

function getText(key, a1, a2, a3)
    local val = translations[key] or key
    if a1 ~= nil then val = val .. "(" .. tostring(a1) .. "," .. tostring(a2) .. "," .. tostring(a3) .. ")" end
    return val
end

local debugFlag = false
function getDebug() return debugFlag end
function isClient() return false end
function getAccessLevel() return "none" end

local clipboardText = nil
Clipboard = {
    setClipboard = function(text)
        clipboardText = text
    end,
}

-- PZAPI.ModOptions mock matching D:\SteamLibrary\...\PZAPI\ModOptions.lua
PZAPI = { ModOptions = { Data = {}, Dict = {} } }
function PZAPI.ModOptions:create(modOptionsID, name)
    local panel = {
        modOptionsID = modOptionsID,
        name = name,
        data = {},
        dict = {},
        apply = function() end,
    }
    function panel:addTitle(t) table.insert(self.data, { type = "title", name = t }) end
    function panel:addSeparator() table.insert(self.data, { type = "separator" }) end
    function panel:addTickBox(id, n, val, tt)
        local opt = { type = "tickbox", id = id, name = n, value = val, tooltip = tt }
        function opt:getValue() return self.value end
        function opt:setValue(v) self.value = v end
        self.dict[id] = opt
        return opt
    end
    function panel:addMultipleTickBox(id, n, tt)
        local opt = { type = "multipletickbox", id = id, name = n, tooltip = tt, values = {} }
        function opt:addTickBox(nameKey, val)
            table.insert(self.values, { name = nameKey, value = val })
        end
        function opt:getValue(idx) return self.values[idx].value end
        function opt:setValue(idx, val) self.values[idx].value = val end
        self.dict[id] = opt
        return opt
    end
    function panel:addSlider(id, n, minV, maxV, stepV, val, tt)
        local opt = { type = "slider", id = id, name = n, min = minV, max = maxV, step = stepV, value = val, tooltip = tt }
        function opt:getValue() return self.value end
        function opt:setValue(v) self.value = v end
        self.dict[id] = opt
        return opt
    end
    function panel:addComboBox(id, n, tt)
        local opt = { type = "combobox", id = id, name = n, tooltip = tt, values = {}, selected = 1 }
        function opt:addItem(itemKey, isSel)
            table.insert(self.values, itemKey)
            if isSel then self.selected = #self.values end
        end
        function opt:getValue() return self.selected end
        function opt:setValue(v) self.selected = v end
        self.dict[id] = opt
        return opt
    end
    function panel:addButton(id, n, tt, onclick)
        local opt = { type = "button", id = id, name = n, tooltip = tt, onclick = onclick }
        self.dict[id] = opt
        return opt
    end

    table.insert(self.Data, panel)
    self.Dict[modOptionsID] = panel
    return panel
end

-- WorldMap symbols mock
local function newSymbol(text, layerID, x, y)
    local s = {
        _text = text,
        _layerID = layerID,
        _x = x, _y = y,
        _r = 0, _g = 0, _b = 0, _a = 0,
        _scale = 1.0, _rot = 0.0,
        _ax = 0.5, _ay = 0.5,
        _mp = true, _az = true,
        _minZ = 0.0, _maxZ = 24.0,
        _user = false,
    }
    function s:isText() return true end
    function s:isTexture() return false end
    function s:isUserDefined() return self._user end
    function s:isShared() return false end
    function s:getUntranslatedText() return self._text end
    function s:setUntranslatedText(t) self._text = t end
    function s:getTranslatedText() return self._text end
    function s:getWorldX() return self._x end
    function s:getWorldY() return self._y end
    function s:getLayerID() return self._layerID end
    function s:getRed() return self._r end
    function s:getGreen() return self._g end
    function s:getBlue() return self._b end
    function s:getAlpha() return self._a end
    function s:getScale() return self._scale end
    function s:getRotation() return self._rot end
    function s:getAnchorX() return self._ax end
    function s:getAnchorY() return self._ay end
    function s:isMatchPerspective() return self._mp end
    function s:isApplyZoom() return self._az end
    function s:getMinZoom() return self._minZ end
    function s:getMaxZoom() return self._maxZ end
    function s:setRGBA(r, g, b, a) self._r, self._g, self._b, self._a = r, g, b, a end
    function s:setScale(v) self._scale = v end
    function s:setRotation(v) self._rot = v end
    function s:setAnchor(ax, ay) self._ax, self._ay = ax, ay end
    function s:setMatchPerspective(v) self._mp = v end
    function s:setApplyZoom(v) self._az = v end
    function s:setMinZoom(v) self._minZ = v end
    function s:setMaxZoom(v) self._maxZ = v end
    function s:setUserDefined(v) self._user = v end
    return s
end

local mapSymbols = {}
local symAPI = {
    getSymbolCount = function() return #mapSymbols end,
    getSymbolByIndex = function(_, idx) return mapSymbols[idx + 1] end,
    removeSymbolByIndex = function(_, idx) table.remove(mapSymbols, idx + 1) end,
    addUntranslatedText = function(_, text, layerID, x, y)
        local s = newSymbol(text, layerID, x, y)
        table.insert(mapSymbols, s)
        return s
    end,
    addTranslatedText = function(_, text, layerID, x, y)
        local s = newSymbol(text, layerID, x, y)
        table.insert(mapSymbols, s)
        return s
    end,
    initDefaultAnnotations = function()
        -- Seed vanilla hardcoded texts + a user-drawn note
        table.insert(mapSymbols, newSymbol("Kentucky State<br>Prison", "text-building", 7683, 11877))
        table.insert(mapSymbols, newSymbol("DARK WALLOW LAKE", "text-water-medium", 8506, 15045))
        table.insert(mapSymbols, newSymbol("Louisville<BR>Train Station", "text-building", 12500, 1500))
        table.insert(mapSymbols, newSymbol("Custom Mod Landmark", "text-place", 5000, 5000))
        local userSym = newSymbol("My Base", "text-note", 8000, 8000)
        userSym:setUserDefined(true)
        table.insert(mapSymbols, userSym)
    end,
}

local mapAPI = {
    getSymbolsAPIv2 = function() return symAPI end,
    uiToWorldX = function(_, x, y) return x * 10 end,
    uiToWorldY = function(_, x, y) return y * 10 end,
    getZoomF = function() return 14.5 end,
}

local lastContextMenu = nil
ISContextMenu = {
    get = function(playerNum, x, y)
        local menu = { options = {}, submenus = {} }
        function menu:addOption(label, target, fn)
            local opt = { label = label, target = target, fn = fn }
            table.insert(self.options, opt)
            return opt
        end
        function menu:addSubMenu(opt, sub)
            self.submenus[opt.label] = sub
        end
        lastContextMenu = menu
        return menu
    end,
    getNew = function()
        local sub = { options = {} }
        function sub:addOption(label, target, fn)
            local opt = { label = label, target = target, fn = fn }
            table.insert(self.options, opt)
            return opt
        end
        return sub
    end,
}

local showWorldMapCalls = 0
local symbolClickHandled = false
ISWorldMap = {}
function ISWorldMap:getAbsoluteX() return 0 end
function ISWorldMap:getAbsoluteY() return 0 end
function ISWorldMap:initDataAndStyle()
    symAPI:initDefaultAnnotations()
end
function ISWorldMap:onRightMouseUp(x, y)
    if symbolClickHandled then
        return true
    end
    return false
end
function ISWorldMap.ShowWorldMap(playerNum)
    showWorldMapCalls = showWorldMapCalls + 1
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
-- 2. Load CustomMapLabels v3.0 Modules
-- =========================================================================

local Registry = require("CML_Registry")
local Options = require("CML_Options")
local Engine = require("CML_Engine")
local Hooks = require("CML_Hooks")
local DebugTool = require("CML_DebugTool")

local function findSymbolsByText(text)
    local out = {}
    for _, s in ipairs(mapSymbols) do
        if s:getUntranslatedText() == text then
            table.insert(out, s)
        end
    end
    return out
end

-- =========================================================================
-- 3. Execute End-to-End Test Cases
-- =========================================================================

-- Test 1: Boot & ModOptions ID/title fix
fireEvent("OnGameBoot")
assertTrue(PZAPI.ModOptions.Dict["CustomMapLabels"] ~= nil, "ModOptions ID must be stable 'CustomMapLabels'")
assertEq(PZAPI.ModOptions.Dict["CustomMapLabels"].name, "自定义地图标签", "ModOptions panel title should be localized")

-- Test 2: OnGameStart does NOT flicker/open ISWorldMap
activeModsList = { "\\Willowbrook Bastion! 2", "\\AshenwoodmodNewB42" }
fireEvent("OnGameStart")
assertEq(showWorldMapCalls, 0, "OnGameStart must NOT call ShowWorldMap (zero-flicker)")
assertEq(ISWorldMap_instance, nil, "ISWorldMap_instance must remain nil until player opens map")

-- Test 3: First ShowWorldMap triggers initDataAndStyle -> lazy sync
ISWorldMap.ShowWorldMap(0)
assertEq(#findSymbolsByText("MapLabel_Willowbrook_Bastion"), 1, "Alias modId '\\Willowbrook Bastion! 2' must activate Willowbrook")
assertEq(#findSymbolsByText("MapLabel_WreckingYardWillowbrook_Bastion"), 1, "Willowbrook POI label must appear")
assertEq(#findSymbolsByText("MapLabel_Ashenwood"), 1, "Ashenwood Town label must appear")
assertEq(#findSymbolsByText("MapLabel_StorageUnitClarkStorageMuldraugh"), 0, "Vanilla extra should be OFF by default")

-- Test 4: Vanilla hardcoded landmark rewrites (case-preserving + case-insensitive <BR>) + heuristic fallback
assertEq(#findSymbolsByText("MapLabel_KentuckyStatePrison"), 1, "Kentucky State<br>Prison must be rewritten")
assertEq(#findSymbolsByText("Kentucky State<br>Prison"), 0, "Original hardcoded prison text must be replaced")
assertEq(#findSymbolsByText("MapLabel_DARKWALLOWLAKE"), 1, "DARK WALLOW LAKE must be rewritten")
assertEq(#findSymbolsByText("MapLabel_LouisvilleTrainStation"), 1, "Louisville<BR>Train Station must be rewritten")
assertEq(#findSymbolsByText("MapLabel_CustomModLandmark"), 1, "Case-preserving heuristic must rewrite third-party hardcoded text")
assertEq(#findSymbolsByText("My Base"), 1, "User-defined map notes must NEVER be touched")

-- Test 5: Deactivating a map mod leaves ZERO ghost labels
activeModsList = { "\\Willowbrook Bastion! 2" } -- Ashenwood uninstalled!
Engine.sync(ISWorldMap_instance)
assertEq(#findSymbolsByText("MapLabel_Ashenwood"), 0, "Deactivated mod label must be completely removed (no ghost label)")
assertEq(#findSymbolsByText("MapLabel_Willowbrook_Bastion"), 1, "Still-active mod label must remain")

-- Test 6: Disabling vanilla rewrite restores original vanilla text live via options:apply()
Options.controls.enableVanillaRewrite:setValue(false)
Options.panel:apply()
assertEq(#findSymbolsByText("MapLabel_KentuckyStatePrison"), 0, "Rewritten prison key must be removed when disabled")
assertEq(#findSymbolsByText("Kentucky State<br>Prison"), 1, "Original prison text must be restored")
assertEq(#findSymbolsByText("DARK WALLOW LAKE"), 1, "Original lake text must be restored")

-- Re-enable vanilla rewrite
Options.controls.enableVanillaRewrite:setValue(true)
Options.panel:apply()
assertEq(#findSymbolsByText("MapLabel_KentuckyStatePrison"), 1, "Re-enabling vanilla rewrite must work live")

-- Test 7: Extra vanilla labels + Category filter + Scale multiplier + Layer color mode
Options.controls.enableVanillaExtra:setValue(true)
Options.controls.scaleMultiplier:setValue(1.5)
Options.controls.colorMode:setValue(2) -- Inherit layer style (RGBA 0,0,0,0)
Options.panel:apply()
assertEq(#findSymbolsByText("MapLabel_StorageUnitClarkStorageMuldraugh"), 1, "Vanilla extra storage label must appear")
local wbSym = findSymbolsByText("MapLabel_Willowbrook_Bastion")[1]
assertNear(wbSym:getScale(), 4.5 * 1.5, 1e-3, "Scale multiplier must scale label font size")
assertNear(wbSym:getAlpha(), 0.0, 1e-6, "ColorMode 2 must set RGBA alpha=0 to inherit map layer style")

-- Hide POI category (index 2 in CATEGORY_ORDER)
Options.controls.categoryFilter:setValue(2, false)
Options.panel:apply()
assertEq(#findSymbolsByText("MapLabel_WreckingYardWillowbrook_Bastion"), 0, "Disabling POI category must hide POI labels")
assertEq(#findSymbolsByText("MapLabel_Willowbrook_Bastion"), 1, "Town category must stay visible")

-- Test 8: Third-party public registration API with multi-level template inheritance
assertTrue(CustomMapLabels.registerTemplate("MilitaryBase", { inherits = "Town", scale = 2.5 }), "registerTemplate should succeed")
assertTrue(CustomMapLabels.registerMod({
    id = "third_party_test",
    modIds = { "ThirdPartyMapMod" },
    labels = {
        { key = "MapLabel_ThirdPartyBase", x = 3000, y = 4000, type = "MilitaryBase" },
    },
}), "registerMod should succeed")
activeModsList = { "\\ThirdPartyMapMod" }
Options.controls.scaleMultiplier:setValue(1.0)
Options.controls.colorMode:setValue(1)
Options.panel:apply()
local tpSyms = findSymbolsByText("MapLabel_ThirdPartyBase")
assertEq(#tpSyms, 1, "Third-party registered mod label must render")
assertNear(tpSyms[1]:getScale(), 2.5, 1e-3, "Inherited template scale override must apply")
assertEq(tpSyms[1]:getLayerID(), "text-town", "Inherited template layerID must propagate from parent Town")

-- Test 9: Master switch OFF clears everything managed and restores vanilla, preserving user note
Options.controls.masterSwitch:setValue(false)
Options.panel:apply()
assertEq(#findSymbolsByText("MapLabel_ThirdPartyBase"), 0, "Master OFF must remove mod labels")
assertEq(#findSymbolsByText("MapLabel_StorageUnitClarkStorageMuldraugh"), 0, "Master OFF must remove vanilla extra")
assertEq(#findSymbolsByText("Kentucky State<br>Prison"), 1, "Master OFF must restore vanilla hardcoded text")
assertEq(#findSymbolsByText("My Base"), 1, "Master OFF must preserve user-defined notes")

-- Test 10: Right-click Debug Coordinate Picker & non-interference with symbol clicks
Options.controls.debugCoordPicker:setValue(true)
symbolClickHandled = true
lastContextMenu = nil
ISWorldMap_instance:onRightMouseUp(123, 456)
assertEq(lastContextMenu, nil, "Debug picker must NOT override when user clicked an existing symbol")

symbolClickHandled = false
ISWorldMap_instance:onRightMouseUp(123, 456)
assertTrue(lastContextMenu ~= nil, "Debug picker must open context menu on map right-click")
local sub = lastContextMenu.submenus[getText("UI_CML_Debug_MenuTitle")]
assertEq(CustomMapLabels.openPackManager, nil, "Core-only mode must not expose expansion PackManagerUI")
assertTrue(sub ~= nil and #sub.options == 6, "Core-only submenu includes coverage inspector")
assertEq(sub.options[1].label,getText("UI_CML_Coverage_Title"))
sub.options[3].fn() -- Click Copy JSON
assertTrue(clipboardText ~= nil and clipboardText:find('"x": 1230') ~= nil and clipboardText:find('"y": 4560') ~= nil,
    "Copy JSON must write rounded world coordinates to Clipboard")

-- Test 11: Author Big-Label Workbench (pure-ASCII \uXXXX JSON persistence + instant live preview, zero expansion dependency)
do
    Options.controls.masterSwitch:setValue(true)
    Options.panel:apply()
    local savedDraftContent = nil
    DebugTool.setDraftStorageBackend({
        read = function() return savedDraftContent, nil end,
        write = function(content) savedDraftContent = content; return true, nil end,
    })

    -- Pure-ASCII escaping preserves non-ASCII text losslessly via \uXXXX
    local cnSample = (pcall(string.char, 0x4E2D) and string.char(0x65B0, 0x57CE)) or "\230\150\176\229\159\142"
    local escCn = DebugTool.escapeJsonString(cnSample)
    assertTrue(escCn == '"\\u65b0\\u57ce"', "escapeJsonString must encode Chinese as pure-ASCII \\uXXXX (got: " .. tostring(escCn) .. ")")

    -- Candidate discovery highlights uncataloged [NEW] mods first
    activeModsList = { "\\EchoCreek MilitaryBase", "\\BrandNewMapB42" }
    local cands = DebugTool.getActivatedModCandidates()
    assertTrue(#cands == 2, "Expected 2 activated mod candidates")
    assertEq(cands[1].modId, "BrandNewMapB42", "Uncataloged [NEW] mod must be sorted first")
    assertFalse(cands[1].isCataloged, "BrandNewMapB42 must be flagged isCataloged=false")
    assertTrue(cands[2].isCataloged, "EchoCreek MilitaryBase must be flagged isCataloged=true")

    -- Reject invalid workshopId
    local badOk, badErr = DebugTool.saveModLabelDraft({
        id = "brand_new_map", modId = "BrandNewMapB42", workshopId = "abc",
        key = "BrandNewMap", x = 9794, y = 8731, type = "Town", scale = 3.0,
        textCn = cnSample, textEn = "Brand New Map",
    }, ISWorldMap_instance)
    assertFalse(badOk, "Non-numeric workshopId must be rejected")
    assertTrue(tostring(badErr):find("Workshop ID", 1, true) ~= nil, "Error must mention Workshop ID")

    -- Valid draft persists to draft_mod_labels.json AND renders live preview on map immediately without restart!
    local okDraft, errDraft, rec = DebugTool.saveModLabelDraft({
        id = "brand_new_map", modId = "BrandNewMapB42", workshopId = "3999999999",
        key = "BrandNewMap", x = 9794, y = 8731, type = "Town", scale = 3.2,
        textCn = cnSample, textEn = "Brand New Map",
    }, ISWorldMap_instance)
    assertTrue(okDraft, "Valid author draft must save & preview: " .. tostring(errDraft))
    assertEq(rec.label.key, "MapLabel_BrandNewMap", "Auto-prefixed MapLabel_ key")
    assertTrue(savedDraftContent ~= nil and savedDraftContent:find("\\u65b0\\u57ce", 1, true) ~= nil,
        "Saved draft JSON must contain lossless \\uXXXX Chinese text")
    assertTrue(savedDraftContent:find('"workshopId":"3999999999"', 1, true) ~= nil, "Saved draft JSON must contain workshopId")

    -- Verify live preview symbol appeared on symAPI via Engine.sync even though getTextOrNull returns nil!
    local foundLive = false
    for i = 0, symAPI:getSymbolCount() - 1 do
        local s = symAPI:getSymbolByIndex(i)
        if s and s:isText() and not s:isUserDefined()
            and s:getWorldX() == 9794 and s:getWorldY() == 8731
            and (s:getTranslatedText() == "Brand New Map" or s:getTranslatedText() == cnSample)
        then
            foundLive = true
            break
        end
    end
    assertTrue(foundLive, "Author draft must render live WYSIWYG preview immediately on world map!")

    -- Appending a second draft preserves the first draft line in draft_mod_labels.json
    local okDraft2 = DebugTool.saveModLabelDraft({
        id = "brand_new_map", modId = "BrandNewMapB42", workshopId = "3999999999",
        key = "MapLabel_BrandNewMap_Dock", x = 9850, y = 8800, type = "POI", scale = 0.6,
        textCn = cnSample, textEn = "Dock",
    }, ISWorldMap_instance)
    assertTrue(okDraft2, "Second draft append must succeed")
    assertTrue(savedDraftContent:find("MapLabel_BrandNewMap\"", 1, true) ~= nil
        and savedDraftContent:find("MapLabel_BrandNewMap_Dock\"", 1, true) ~= nil,
        "Appending second draft must preserve first draft entry in JSON array")

    -- N2: Lone UTF-16 surrogate must NEVER emit invalid raw \ud800; must sanitize to \ufffd
    local okHigh, loneHigh = pcall(string.char, 0xD800)
    if okHigh and type(loneHigh) == "string" and #loneHigh == 1 then
        local escLone = DebugTool.escapeJsonString(loneHigh)
        assertEq(escLone, '"\\ufffd"', "N2 lone UTF-16 high surrogate sanitized to \\ufffd")
    end

    -- B5: ModStorage exists()=true + reader()=nil (IOException) MUST fail closed and NEVER overwrite existing drafts!
    DebugTool.resetDraftStorageBackend()
    local prevGetModStorage = getModStorage
    local writeCalledOnIoErr = false
    getModStorage = function()
        return {
            exists = function() return true end,
            reader = function() return nil end,
            writer = function()
                writeCalledOnIoErr = true
                return { write = function() end, close = function() end }
            end,
        }
    end
    local okIoFail, errIoFail = DebugTool.saveModLabelDraft({
        id = "io_fail_mod", modId = "IoFailMod", workshopId = "",
        key = "MapLabel_IoFail", x = 100, y = 200, type = "Town", scale = 3.0,
        textCn = "IoFail", textEn = "IoFail",
    }, ISWorldMap_instance)
    getModStorage = prevGetModStorage
    assertFalse(okIoFail, "B5 exists=true + reader=nil MUST reject saveModLabelDraft")
    assertFalse(writeCalledOnIoErr, "B5 MUST NOT open writer when existing draft file failed to read!")
    assertTrue(tostring(errIoFail):find("IOException", 1, true) ~= nil, "B5 error reports IOException")

    -- B5 + I4: Partially corrupted file (1 valid line + 1 truncated tail) MUST refuse overwrite (no silent drop!)
    DebugTool.setDraftStorageBackend({
        read = function() return '[\n  {"id":"ok_one"},\n  {"id":"half_written\n', nil end,
        write = function() error("must never overwrite partially corrupted file") end,
    })
    local okPartialFail = DebugTool.saveModLabelDraft({
        id = "rb_fail", modId = "RbFail", workshopId = "",
        key = "MapLabel_RbFail", x = 100, y = 200, type = "Town", scale = 3.0,
        textCn = "RbFail", textEn = "RbFail",
    }, ISWorldMap_instance)
    assertFalse(okPartialFail, "I4 partially corrupted draft file rejected without silent tail drop")

    -- R3-I4: Independent ModStorage drafts write .json, verify read-back, AND emit companion .ready marker with exact byte length!
    DebugTool.resetDraftStorageBackend()
    local msFiles = {}
    local corruptJsonReadBack = false
    getModStorage = function()
        return {
            exists = function(_, rel) return msFiles[rel] ~= nil end,
            writer = function(_, rel)
                local buf = {}
                return {
                    write = function(_, s) buf[#buf + 1] = tostring(s) end,
                    close = function() msFiles[rel] = table.concat(buf) end,
                }
            end,
            reader = function(_, rel)
                local raw = msFiles[rel]
                if raw == nil then return nil end
                if corruptJsonReadBack and rel:sub(-5) == ".json" then
                    raw = "CORRUPTED_READBACK"
                end
                local lines = {}
                for line in (raw .. "\n"):gmatch("([^\r\n]*)\r?\n") do
                    lines[#lines + 1] = line
                end
                if #lines > 0 and lines[#lines] == "" then table.remove(lines) end
                local idx = 0
                return {
                    readLine = function()
                        idx = idx + 1
                        return lines[idx]
                    end,
                    close = function() end,
                }
            end,
        }
    end
    corruptJsonReadBack = true
    local okBadRb = DebugTool.saveModLabelDraft({
        id = "bad_rb_mod", modId = "BadRbMod", workshopId = "",
        key = "MapLabel_BadRb", x = 100, y = 200, type = "Town", scale = 3.0,
        textCn = "BadRb", textEn = "BadRb",
    }, ISWorldMap_instance)
    assertFalse(okBadRb, "R3-I4 failed .json read-back must abort draft write")
    local readyCountAfterFail = 0
    for k, _ in pairs(msFiles) do
        if k:sub(-6) == ".ready" then readyCountAfterFail = readyCountAfterFail + 1 end
    end
    assertEq(readyCountAfterFail, 0, "R3-I4 MUST NOT write .ready marker when .json read-back failed!")

    msFiles = {}
    corruptJsonReadBack = false
    local okInd, errInd = DebugTool.saveModLabelDraft({
        id = "ready_mod", modId = "ReadyMod", workshopId = "12345",
        key = "MapLabel_ReadyMod", x = 333, y = 444, type = "Town", scale = 3.0,
        textCn = "ReadyMod", textEn = "ReadyMod",
    }, ISWorldMap_instance)
    getModStorage = prevGetModStorage
    assertTrue(okInd, "R3-I4 independent ModStorage draft with .ready marker succeeded: " .. tostring(errInd))
    local foundJsonPath, foundReadyPath = nil, nil
    for k, _ in pairs(msFiles) do
        if k:sub(-5) == ".json" then foundJsonPath = k end
        if k:sub(-6) == ".ready" then foundReadyPath = k end
    end
    assertTrue(foundJsonPath ~= nil and foundReadyPath ~= nil, "R3-I4 wrote both .json and companion .ready files")
    local expectedNorm = msFiles[foundJsonPath]:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("^%s+", ""):gsub("%s+$", "")
    assertEq(msFiles[foundReadyPath], "ready:" .. tostring(#expectedNorm) .. "\n", "R3-I4 .ready marker records exact normalized payload length")

    DebugTool.resetDraftStorageBackend()
    Engine.clearDraftTranslations()
end


do
    print("TEST 12: lot coverage, priorities, discovery and diagnostics")
    local mi = require("CML_MapIndex")
    local okChar, mark = pcall(string.char,8217)
    if not okChar then mark=string.char(226,128,153) end
    local atlanta = mi.catalog({modId="Atlanta - Safe Zone-Chinese Survivors" .. mark .. " Community"})
    assertEq(atlanta.id,"atlanta_safe_zone_chinese_survivors_community","preserve exact workshop variant")
    activeModsList = { "TestCity", "Lower", "NonMap" }
    local dirs = { "City", "Low", "Muldraugh, KY" }
    local function list(a)
        return { size=function() return #a end, get=function(self,i) return a[i+1] end }
    end
    getLotDirectories = function() return list(dirs) end
    getMapFoldersForMod = function(id)
        if id == "TestCity" then return list({"City"}) end
        if id == "Lower" then return list({"Low"}) end
    end
    local reads = 0
    listFilesInModDirectory = function(id,path)
        reads = reads + 1
        local files = {"map.info"}
        for x = 38,40 do
            for y = 38,41 do files[#files+1] = x .. "_" .. y .. ".lotheader" end
        end
        if id == "Lower" then files[#files+1]="worldmap-annotations.lua" end
        return list(files)
    end
    getMapInfo = function(name) return {title=name.." Title"} end
    mi.invalidate(true)
    local top = mi.at(10180,10191)
    assertEq(top.modId, "TestCity")
    assertEq(#mi.ensure().cells,4)
    local diagnostics=require("CML_Diagnostics")
    local report=diagnostics.inspect({})
    assertEq(#report.Maps,3,"core inventory without packs")
    assertEq(#report.Stacks,1,"shared grid components")
    assertTrue(report.Stacks[1].detail:find("4 ",1,true)~=nil)
    assertEq(#report.Icons,0)
    assertEq(#report.Scopes,0)
    assertEq(reads,2)
    assertEq(mi.at(10754,9926), nil, "Muldraugh outside")
    assertEq(mi.at(9899,10100),nil,"partial edge lots must not cover")
    assertEq(Options.controls.hideCovered:getValue(), true, "coverage is on by default")
    assertEq(Options.get("discoverMaps"), false, "discovery remains opt-in")
    Options.controls.hideCovered:setValue(false)
    assertEq(mi.hidden(10180,10191,nil), false, "explicit opt-out keeps vanilla labels")
    assertEq(mi.hidden(10180,10191,{"Lower"}), false, "explicit opt-out keeps lower map labels")
    Options.controls.hideCovered:setValue(true)
    assertTrue(mi.hidden(9900,9900,nil), "vanilla lower")
    assertTrue(mi.hidden(10180,10191,{"Lower"}))
    assertEq(mi.hidden(10180,10191,{"TestCity"}),false)
    assertEq(mi.hidden(10180,10191,{"unconfirmed"}),false)
    local discovered = {}
    mi.discover(function(item) discovered[#discovered+1]=item end)
    assertEq(#discovered,1)
    assertEq(discovered[1].autoText,"City Title")
    assertEq(mi.at(discovered[1].x,discovered[1].y).dir,"City")
    assertTrue(mi.setAreas("City",{exclude={{x1=10170,y1=10180,x2=10190,y2=10200}}}))
    assertEq(mi.at(10180,10191).dir,"Low")
    local report = mi.describePoint(10180,10191)
    assertEq(report.owner,"Low")
    assertEq(report.maps[1].status,"Outside")
    assertEq(report.maps[2].status,"Winner")
    assertEq(report.maps[3].status,"Base")
    report.maps[2].dir="tampered"
    assertEq(mi.at(10180,10191).dir,"Low","report never exposes mutable index records")
    mi.setAreas("City", nil)
    local hidden, reason, winner = mi.decision(10180,10191,{"Lower"})
    assertTrue(hidden)
    assertEq(reason,"Below")
    assertEq(winner,"City")
    assertEq(mi.describePoint(9899,10100).maps[1].status,"NoGrid")
    local mismatch,why=mi.decision(10180,10191,{"Unknown"})
    assertEq(mismatch,false)
    assertEq(why,"Unconfirmed")
    assertEq(reads,2, "no disk reads on repeated lookup")
    local lines,options=0,{}
    local ui={javaObject={getAPIv3=function() return {
        worldToUIX=function(_,x,y) return (x-9900)/10 end,
        worldToUIY=function(_,x,y) return (y-9900)/10 end,
    } end},getWidth=function() return 800 end,getHeight=function() return 600 end,
        drawLine=function() lines=lines+1 end}
    Options.controls.debugCoordPicker={value=true}
    mi.addMenu({addOption=function(_,text,win,fn) options[#options+1]=fn end},ui,10180,10191)
    options[1]()
    mi.render(ui)
    assertEq(lines,16)
    local captions = {}
    local originalCatalog = mi.catalog
    local oldText = getTextOrNull
    mi.catalog = function(entry)
        if entry.modId == "TestCity" then
            return {labels={{type="Town",x=10180,y=10191,key="MapLabel_TestTown"}}}
        end
    end
    getTextOrNull = function(k)
        if k == "MapLabel_TestTown" then return "Town<br>District\nCenter" end
        return oldText(k)
    end
    ui.javaObject.getAPIv3 = function() return {
        worldToUIX=function(_,x,y) return (x-9900)/3 end,
        worldToUIY=function(_,x,y) return (y-9900)/3 end,
    } end
    ui.drawTextCentre = function(_,text) captions[#captions+1]=text end
    mi.render(ui)
    assertEq(#captions,1,"four adjacent cells share one caption")
    assertEq(captions[1],"Town District Center > Low Title","translated priority and title fallback")
    mi.catalog, getTextOrNull = originalCatalog, oldText
    mi.render(ui)
    assertEq(captions[2],"City Title > Low Title","captions refresh when local data changes")
    dirs = {"Low","City","Muldraugh, KY"}
    mi.invalidate(false)
    assertEq(mi.at(10180,10191).dir,"Low")
    dirs = {"Low","Missing","Muldraugh, KY"}
    mi.invalidate(false)
    assertEq(mi.hidden(10180,10191,nil),false,"unknown order is conservative")
    local unclear=mi.describePoint(10180,10191)
    assertEq(unclear.owner,nil)
    assertEq(unclear.reason,"Unknown")
    assertEq(unclear.maps[2].status,"UnknownDir")
    local originalFolders, originalFiles = getMapFoldersForMod, listFilesInModDirectory
    local spawnFiles = {"map.info","spawnpoints.lua","thumb.png"}
    dirs = {"City","West Point, KY","Muldraugh, KY"}
    mi.invalidate(false)
    assertTrue(mi.hidden(10180,10191,nil), "stock spawn should not block priority")
    getMapFoldersForMod = function(id)
        if id == "Lower" then return list({"West Point, KY"}) end
        return originalFolders(id)
    end
    listFilesInModDirectory = function(id,path)
        if id == "Lower" then
            if not spawnFiles then error("listing failed") end
            return list(spawnFiles)
        end
        return originalFiles(id,path)
    end
    mi.invalidate(false)
    assertTrue(mi.hidden(10180,10191,nil),"verified spawn-only mod folder")
    for _, files in ipairs({{}, {"map.info"}, {"map.info","spawnpoints.lua","bad.lotheader"},
        {"map.info","spawnpoints.lua","world_38_38.lotpack"}}) do
        spawnFiles = files
        mi.invalidate(false)
        assertEq(mi.hidden(10180,10191,nil),false,"incomplete mod with stock name is unresolved")
    end
    spawnFiles = nil
    mi.invalidate(false)
    assertEq(mi.hidden(10180,10191,nil),false,"failed enumeration must not count as spawn")
    spawnFiles = {"map.info","spawnpoints.lua","38_38.lotheader","39_39.lotheader"}
    mi.invalidate(false)
    assertTrue(mi.hidden(10180,10191,{"Lower"}),"spawn folder with lots is a real map")
    getMapFoldersForMod, listFilesInModDirectory = originalFolders, originalFiles
    mi.invalidate(true)
    local callback
    Events.OnTickEvenPaused = {
        Add=function(fn) callback=fn end,
        Remove=function(fn) if callback==fn then callback=nil end end,
    }
    dirs = {"City","Low","Muldraugh, KY"}
    assertEq(mi.ensure(),nil,"wait for complete index")
    callback()
    assertEq(mi.at(10180,10191),nil,"partial index never published")
    assertEq(mi.describePoint(10180,10191).reason,"Pending")
    assertTrue(diagnostics.inspect({}).warnings.Pending,"defer until the index finishes")
    callback()
    assertEq(mi.at(10180,10191).modId,"TestCity")
    assertEq(callback,nil,"unregister when done")
    Events.OnTickEvenPaused=nil
    mi.invalidate(true)
    getMapFoldersForMod, getLotDirectories, listFilesInModDirectory, getMapInfo = nil,nil,nil,nil
end
print("ALL 12 RUNTIME TESTS PASSED!")
