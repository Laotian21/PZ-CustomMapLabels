-- End-to-end P2 runtime test suite (pure ASCII Lua source).
-- Verifies clipboard JSON import preview/confirm/overwrite/reject, missing icon mod attribution,
-- file pack deletion, PackManagerUI window interactions, Jump transitionTo, and on-map quick-toggle pins.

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

-- =========================================================================
-- 1. Minimal B42 ISUI + WorldMap + Clipboard + MapSymbolDefinitions Mock
-- =========================================================================

Events = {
    OnGameBoot = { Add = function() end },
    OnGameStart = { Add = function() end },
    OnMainMenuEnter = { Add = function() end },
}
MainScreen = { instance = { inGame = true } }
UIFont = { Small = "Small", Medium = "Medium" }
Translator = {
    getLanguage = function()
        return { name = function() return "CN" end }
    end,
}

function getCore()
    return {
        getScreenWidth = function() return 1280 end,
        getScreenHeight = function() return 720 end,
    }
end
function getTextManager()
    return {
        MeasureStringX = function(_, _, text) return #(text or "") * 7 end,
        getFontHeight = function() return 16 end,
    }
end
function getActivatedMods()
    return { size = function() return 0 end, get = function() return nil end }
end
function getTextOrNull() return nil end
function getText(key, a1, a2, a3, a4)
    local s = tostring(key)
    if a1 ~= nil then s = s .. "|" .. tostring(a1) end
    if a2 ~= nil then s = s .. "|" .. tostring(a2) end
    if a3 ~= nil then s = s .. "|" .. tostring(a3) end
    if a4 ~= nil then s = s .. "|" .. tostring(a4) end
    return s
end
function getDebug() return false end

local clipboardVal = ""
Clipboard = {
    getClipboard = function() return clipboardVal end,
    setClipboard = function(t) clipboardVal = t end,
}

local definedIcons = { car = true, gas = true }
MapSymbolDefinitions = {
    getInstance = function()
        return {
            getSymbolById = function(_, id) return definedIcons[id] and { id = id } or nil end,
        }
    end,
}

-- Minimal ISUI widget base mocks
local function makeBaseWidget(clsName)
    local cls = { Type = clsName }
    cls.__index = cls
    function cls:derive(name)
        local sub = { Type = name }
        sub.__index = sub
        setmetatable(sub, { __index = self })
        return sub
    end
    function cls:new(x, y, w, h)
        local o = setmetatable({
            x = x or 0, y = y or 0, width = w or 100, height = h or 100,
            children = {}, visible = true, enabled = true, title = "",
        }, self)
        return o
    end
    function cls:initialise()
        if self.createChildren then self:createChildren() end
    end
    function cls:instantiate() end
    function cls:createChildren() end
    function cls:addChild(c) table.insert(self.children, c) end
    function cls:addToUIManager() self.inUIManager = true end
    function cls:removeFromUIManager() self.inUIManager = false end
    function cls:setVisible(v) self.visible = v == true end
    function cls:isVisible() return self.visible == true end
    function cls:setEnable(v) self.enabled = v == true end
    function cls:setTitle(t) self.title = t end
    function cls:setTooltip(t) self.tooltip = t end
    function cls:setX(v) self.x = v end
    function cls:setY(v) self.y = v end
    function cls:getWidth() return self.width end
    function cls:titleBarHeight() return 20 end
    function cls:drawRect() end
    function cls:drawRectBorder() end
    function cls:drawText() end
    function cls:render() end
    function cls:bringToTop() end
    function cls:isMouseOver() return false end
    return cls
end

ISCollapsableWindow = makeBaseWidget("ISCollapsableWindow")
ISButton = makeBaseWidget("ISButton")
function ISButton:new(x, y, w, h, title, target, onclick)
    local o = setmetatable({
        x = x, y = y, width = w, height = h, title = title,
        target = target, onclick = onclick, enabled = true, visible = true,
    }, self)
    return o
end

ISScrollingListBox = makeBaseWidget("ISScrollingListBox")
function ISScrollingListBox:new(x, y, w, h)
    local o = setmetatable({
        x = x, y = y, width = w, height = h, items = {}, selected = 0, _mouseX = 10,
    }, self)
    return o
end
function ISScrollingListBox:clear() self.items = {}; self.selected = 0 end
function ISScrollingListBox:addItem(text, data)
    local idx = #self.items + 1
    self.items[idx] = { text = text, item = data, index = idx }
end
function ISScrollingListBox:setOnMouseDownFunction(target, fn)
    self.onMouseTarget = target
    self.onMouseFn = fn
end
function ISScrollingListBox:getMouseX() return self._mouseX end

-- WorldMap symbols & mapAPI mock
local mapSymbols = {}
local function makeSym(kind, x, y, extra)
    local s = {
        _kind = kind, _x = x, _y = y, _user = true, _shared = false,
        _r = 0, _g = 0, _b = 0, _a = 1, _scale = 1, _rot = 0,
        _ax = 0.5, _ay = 0.5, _mp = false, _az = true, _minZ = 0, _maxZ = 24,
        _layerID = extra.layerID, _untran = extra.untran, _tran = extra.tran, _symId = extra.symId,
    }
    function s:isText() return self._kind == "text" end
    function s:isTexture() return self._kind == "texture" end
    function s:getWorldX() return self._x end
    function s:getWorldY() return self._y end
    function s:isUserDefined() return self._user end
    function s:setUserDefined(v) self._user = v == true end
    function s:isShared() return self._shared end
    function s:getLayerID() return self._layerID end
    function s:getUntranslatedText() return self._untran end
    function s:setUntranslatedText(t) self._untran = t; self._tran = t end
    function s:getTranslatedText() return self._tran end
    function s:getSymbolID() return self._symId end
    function s:getRed() return self._r end
    function s:getGreen() return self._g end
    function s:getBlue() return self._b end
    function s:getAlpha() return self._a end
    function s:setRGBA(r, g, b, a) self._r, self._g, self._b, self._a = r, g, b, a end
    function s:getScale() return self._scale end
    function s:setScale(v) self._scale = v end
    function s:getRotation() return self._rot end
    function s:setRotation(v) self._rot = v end
    function s:getAnchorX() return self._ax end
    function s:getAnchorY() return self._ay end
    function s:setAnchor(ax, ay) self._ax, self._ay = ax, ay end
    function s:isMatchPerspective() return self._mp end
    function s:setMatchPerspective(v) self._mp = v == true end
    function s:isApplyZoom() return self._az end
    function s:setApplyZoom(v) self._az = v == true end
    function s:getMinZoom() return self._minZ end
    function s:setMinZoom(v) self._minZ = v end
    function s:getMaxZoom() return self._maxZ end
    function s:setMaxZoom(v) self._maxZ = v end
    return s
end

local symAPI = {
    getSymbolCount = function() return #mapSymbols end,
    getSymbolByIndex = function(_, idx) return mapSymbols[idx + 1] end,
    removeSymbolByIndex = function(_, idx) table.remove(mapSymbols, idx + 1) end,
    addUntranslatedText = function(_, k, l, x, y) local s = makeSym("text", x, y, { untran = k, tran = k, layerID = l }); table.insert(mapSymbols, s); return s end,
    addTranslatedText = function(_, t, l, x, y) local s = makeSym("text", x, y, { untran = nil, tran = t, layerID = l }); table.insert(mapSymbols, s); return s end,
    addTexture = function(_, id, x, y) local s = makeSym("texture", x, y, { symId = id }); table.insert(mapSymbols, s); return s end,
}

local lastJump = nil
local currentZoom = 12.0
local mapAPI = {
    getSymbolsAPIv2 = function() return symAPI end,
    getZoomF = function() return currentZoom end,
    worldToUIX = function(_, wx) return wx / 20 end,
    worldToUIY = function(_, wy) return wy / 20 end,
    transitionTo = function(_, x, y, z) lastJump = { x = x, y = y, z = z } end,
}

ISWorldMap = {
    createChildren = function() end,
    initDataAndStyle = function() end,
    ShowWorldMap = function() end,
    prerender = function() end,
    render = function() end,
    onMouseDown = function() return false end,
    close = function() end,
}

local function makeMockWorldMap()
    local m = setmetatable({
        width = 1280, height = 720,
        buttonPanel = { x = 800, y = 660, width = 460, height = 48 },
        mapAPI = mapAPI,
        javaObject = { getAPIv3 = function() return mapAPI end },
        children = {},
        _mx = -999, _my = -999,
    }, { __index = ISWorldMap })
    function m:addChild(c) table.insert(self.children, c) end
    function m:drawRect() end
    function m:drawRectBorder() end
    function m:drawText() end
    function m:getMouseX() return self._mx end
    function m:getMouseY() return self._my end
    return m
end

-- =========================================================================
-- 2. Load Modules & Memory Storage Backend
-- =========================================================================

local Json = require("CML_Json")
local Storage = require("CML_Storage")
local PackManager = require("CML_PackManager")
local Engine = require("CML_Engine")
local Hooks = require("CML_Hooks")
local PackManagerUI = require("CML_PackManagerUI")

local memFiles = {}
local memStates = nil
Storage.setBackend({
    kind = "memory",
    listPacks = function()
        local out = {}
        for k, _ in pairs(memFiles) do out[#out + 1] = k end
        return out
    end,
    readPack = function(f) return memFiles[f] end,
    writePack = function(f, s) memFiles[f] = s; return true end,
    deletePack = function(f)
        if not memFiles[f] then return false, "not found" end
        memFiles[f] = nil
        return true
    end,
    readStates = function() return memStates end,
    writeStates = function(s) memStates = s; return true end,
})

local function runTest(name, fn)
    fn()
    passed = passed + 1
    print("[PASS] " .. name)
end

local samplePackTable = {
    schemaVersion = 1,
    packId = "muldraugh_guide",
    name = { en = "Muldraugh Guide", cn = "Muldraugh CN Guide" },
    author = "Zhizi",
    version = "1.0.0",
    defaultEnabled = true, -- Must stay OFF on external import!
    requiredIconMods = {
        {
            modId = "ExtraMapSymbols",
            workshopId = "2701170568",
            name = "Extra Map Symbols",
            symbolIds = { "gun", "medical" },
        },
    },
    regions = {
        {
            id = "muldraugh",
            name = { en = "Muldraugh", cn = "Muldraugh Town" },
            defaultEnabled = true,
            scope = { type = "vanilla", modIds = Json.array(), center = { x = 10680, y = 9850 } },
            symbols = {
                { id = "s1", kind = "text", text = "Scrapyard", x = 10760, y = 10485 },
                { id = "s2", kind = "texture", symbolId = "car", x = 10760, y = 10510 },
                { id = "s3", kind = "texture", symbolId = "gun", x = 10770, y = 10510 },
                { id = "s4", kind = "texture", symbolId = "mystery_icon", x = 10780, y = 10510 },
            },
        },
    },
}

-- =========================================================================
-- Test 1: Pure Preview + Missing Icon Workshop Attribution + Default-Off Import
-- =========================================================================

runTest("1. P2 previewJsonImport & importFromJson: missing icon attribution, overwrite guard, default-off", function()
    PackManager.reset()
    local rawJson = assert(Json.encode(samplePackTable))

    -- Pure preview touches nothing on disk
    local prev = PackManager.previewJsonImport(rawJson)
    assertTrue(prev.ok, "preview valid")
    assertEq(prev.textCount, 1, "1 text")
    assertEq(prev.textureCount, 3, "3 textures")
    assertEq(#prev.missingIcons, 2, "gun & mystery_icon missing")
    assertEq(prev.conflictType, "none", "no conflict initially")
    assertEq(#prev.missingIconMods, 2, "1 attributed mod + 1 unattributed bucket")
    assertEq(prev.missingIconMods[1].workshopId, "2701170568", "Workshop ID attributed to gun")
    assertEq(prev.missingIconMods[1].url, "https://steamcommunity.com/sharedfiles/filedetails/?id=2701170568", "Steam URL built")
    assertEq(memFiles["muldraugh_guide.json"], nil, "pure preview writes nothing to disk")

    -- Import writes to safe filename & starts disabled by default
    local okImp, impErr, _, fname = PackManager.importFromJson(rawJson)
    assertTrue(okImp, "import succeeds: " .. tostring(impErr))
    assertEq(fname, "muldraugh_guide.json", "safe filename chosen")
    assertTrue(memFiles[fname] ~= nil, "written to storage")
    assertFalse(PackManager.isPackEnabled("muldraugh_guide"), "imported external pack starts disabled")

    -- Re-importing without allowOverwrite MUST be blocked
    local okDup = PackManager.importFromJson(rawJson)
    assertFalse(okDup, "duplicate import blocked without allowOverwrite")

    -- Re-importing WITH allowOverwrite succeeds and reuses same filename
    local okOver, _, _, fname2 = PackManager.importFromJson(rawJson, { allowOverwrite = true })
    assertTrue(okOver, "overwrite succeeds when allowed")
    assertEq(fname2, "muldraugh_guide.json", "reuses existing filename")

    -- API-owned pack CANNOT be overwritten even with allowOverwrite=true
    assertTrue(PackManager.registerPack({
        schemaVersion = 1, packId = "api_locked", name = "API",
        regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = {} } },
    }, "mod_a"), "register api_locked")
    local rawApiConflict = assert(Json.encode({
        schemaVersion = 1, packId = "api_locked", name = "Hijack",
        regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = {} } },
    }))
    local okHijack = PackManager.importFromJson(rawApiConflict, { allowOverwrite = true })
    assertFalse(okHijack, "API pack cannot be overwritten by clipboard import")
    PackManager.unregisterApiPack("api_locked")
end)

-- =========================================================================
-- Test 2: PackManagerUI Window, Clipboard Preview Modal, Toggle, Jump, Copy URL, Delete
-- =========================================================================

runTest("2. P2 PackManagerUI: open, clipboard import modal, toggle live sync, Jump, copy URL, delete", function()
    local worldMap = makeMockWorldMap()
    ISWorldMap_instance = worldMap
    worldMap:createChildren()
    assertTrue(worldMap._cmlPacksBtn ~= nil, "CML button attached to WorldMap")

    -- Click CML button -> opens PackManagerWindow
    worldMap._cmlPacksBtn.onclick(worldMap)
    local win = worldMap._cmlPackManagerWin
    assertTrue(win ~= nil and win:isVisible(), "PackManagerWindow opened")
    assertEq(#win.packList.items, 1, "lists muldraugh_guide")
    assertEq(win.selectedWorkshopUrl, "https://steamcommunity.com/sharedfiles/filedetails/?id=2701170568", "selected pack exposes Workshop URL")

    -- Copy Workshop URL button copies link to Clipboard
    win:onCopySelectedWorkshop()
    assertEq(clipboardVal, "https://steamcommunity.com/sharedfiles/filedetails/?id=2701170568", "Workshop URL copied")

    -- Click region row left side -> auto-enables pack + region & renders on map!
    win.regionList._mouseX = 20
    win:onClickRegionRow(win.regionList.items[1].item)
    assertTrue(PackManager.isPackEnabled("muldraugh_guide"), "clicking region auto-enabled pack")
    assertTrue(PackManager.isRegionEnabled("muldraugh_guide", "muldraugh"), "region enabled")
    assertEq(Engine.getLastSyncStats().packTextRendered, 1, "1 text rendered live")
    assertEq(Engine.getLastSyncStats().packTextureRendered, 1, "1 available icon rendered live")
    assertEq(Engine.getLastSyncStats().packIconsMissing, 2, "2 missing icons safely skipped")

    -- Click region row right side ([Jump] pill) -> calls mapAPI:transitionTo(10680, 9850, 13.5)!
    lastJump = nil
    win.regionList._mouseX = win.regionList:getWidth() - 30
    win:onClickRegionRow(win.regionList.items[1].item)
    assertTrue(lastJump ~= nil and lastJump.x == 10680 and lastJump.y == 9850, "Jump calls mapAPI:transitionTo")

    -- Import a second pack via Clipboard -> opens ImportPreviewWindow -> Confirm imports!
    local pack2 = {
        schemaVersion = 1,
        packId = "westpoint_clip",
        name = { en = "West Point", cn = "West Point CN" },
        regions = {
            {
                id = "wp",
                name = "WP",
                scope = { type = "vanilla", modIds = Json.array(), center = { x = 11900, y = 6900 } },
                symbols = { { id = "w1", kind = "text", text = "WP Gun Store", x = 11900, y = 6900 } },
            },
        },
    }
    clipboardVal = assert(Json.encode(pack2))
    win:onImportClipboard()
    assertTrue(win.previewModal ~= nil and win.previewModal:isVisible(), "ImportPreviewWindow opened")
    win.previewModal:onConfirmImport()
    assertEq(win.previewModal, nil, "modal closed after confirm")
    assertEq(#win.packList.items, 2, "second pack loaded into manager")
    assertFalse(PackManager.isPackEnabled("westpoint_clip"), "newly imported pack starts OFF")

    -- Two-click Delete removes westpoint_clip file pack cleanly
    win:onSelectPack(win.packList.items[2].item)
    win:onDeleteSelectedPack() -- First click arms confirmation
    assertTrue(PackManager.getPack("westpoint_clip") ~= nil, "first delete click asks confirmation")
    win:onDeleteSelectedPack() -- Second click deletes
    assertEq(PackManager.getPack("westpoint_clip"), nil, "second delete click deletes local pack file")

    -- Closing WorldMap automatically closes PackManagerWindow
    worldMap:close()
    assertEq(worldMap._cmlPackManagerWin, nil, "closing world map closes PackManagerWindow")
end)

-- =========================================================================
-- Test 3: On-Map Town Quick-Toggle Pins Render & Click Interception
-- =========================================================================

runTest("3. P2 on-map quick-toggle pins: render in zoom range, click toggles region live, respects symbol tool", function()
    local worldMap = makeMockWorldMap()
    ISWorldMap_instance = worldMap
    worldMap:createChildren()

    -- Currently muldraugh_guide / muldraugh is ON from Test 2
    assertTrue(PackManager.isRegionEnabled("muldraugh_guide", "muldraugh"), "starts ON")

    -- Render pins at zoom 12.0 -> 1 pin rect generated around (10680/20=534, 9850/20=492.5)
    currentZoom = 12.0
    worldMap:render()
    assertEq(#worldMap._cmlQuickPinRects, 1, "1 quick-toggle pin rendered")
    local pin = worldMap._cmlQuickPinRects[1]
    local clickX = math.floor((pin.x1 + pin.x2) / 2)
    local clickY = math.floor((pin.y1 + pin.y2) / 2)

    -- Active symbolsUI drawing tool MUST block quick-pin clicks!
    worldMap.symbolsUI = { currentTool = "AddNote" }
    assertFalse(worldMap:onMouseDown(clickX, clickY), "drawing tool active -> quick pin does not intercept click")
    worldMap.symbolsUI = nil

    -- Clicking pin toggles region OFF & clears map symbols live!
    assertTrue(worldMap:onMouseDown(clickX, clickY), "quick pin consumes click")
    assertFalse(PackManager.isRegionEnabled("muldraugh_guide", "muldraugh"), "region toggled OFF")
    assertEq(Engine.getLastSyncStats().packTextRendered, 0, "0 pack texts after quick toggle OFF")

    -- Clicking again toggles region back ON & re-renders live!
    worldMap:render()
    assertTrue(worldMap:onMouseDown(clickX, clickY), "second click toggles back ON")
    assertTrue(PackManager.isRegionEnabled("muldraugh_guide", "muldraugh"), "region toggled ON")
    assertEq(Engine.getLastSyncStats().packTextRendered, 1, "1 pack text after quick toggle ON")

    -- Zoomed in past QUICK_PIN_MAX_ZOOM (18.0) -> pins hide so street drawing isn't cluttered!
    currentZoom = 18.0
    worldMap:render()
    assertEq(#worldMap._cmlQuickPinRects, 0, "quick pins hidden when zoomed in past 16.5")
end)

Storage.resetBackend()
PackManager.reset()
print("ALL " .. tostring(passed) .. " P2 RUNTIME TESTS PASSED!")
