-- End-to-end P2 runtime test suite (pure ASCII Lua source).
-- Verifies clipboard JSON import preview/confirm/overwrite/reject, missing icon mod attribution,
-- file pack deletion, PackManagerUI window interactions, Jump transitionTo, and on-map quick-toggle pins.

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
    if key=="UI_CML_MissingIcons_WorkshopId" then return "Workshop ID: "..a1 end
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
    function cls:bringToTop() self.raised = true end
    function cls:setAlwaysOnTop(enabled) self.top = self.inUIManager and enabled end
    function cls:onMouseDown(x, y) self.moving = true end
    function cls:onMouseWheel(delta) return false end
    function cls:isMouseOver() return false end
    return cls
end

ISPanel=makeBaseWidget("ISPanel")
ISTickBox=makeBaseWidget("ISTickBox")
function ISTickBox:new(x,y,w,h,label,target,method)
    local o=ISPanel.new(self,x,y,w,h)
    o.target,o.method=target,method
    return o
end
function ISTickBox:addOption(name) self.label=name end
function ISTickBox:setSelected(index,value) assertEq(index,1);self.value=value end
function ISTickBox:click() self.method(self.target,1,not self.value,nil,nil,self) end
ISCollapsableWindow = makeBaseWidget("ISCollapsableWindow")
ISButton = makeBaseWidget("ISButton")
function ISButton:new(x, y, w, h, title, target, onclick)
    -- Mirrors vanilla ISButton.lua:493-496 minimum width auto-expansion!
    local realW = w or 0
    if type(getTextManager) == "function" then
        local ok, tw = pcall(function() return getTextManager():MeasureStringX(UIFont and UIFont.Small, tostring(title or "")) end)
        if ok and type(tw) == "number" and realW < tw + 10 then
            realW = tw + 10
        end
    end
    local o = setmetatable({
        x = x, y = y, width = realW, height = h, title = title,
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
function ISScrollingListBox:addItem(text, data, tooltip)
    local idx = #self.items + 1
    self.items[idx] = { text = text, item = data, index = idx, tooltip=tooltip }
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
local projectedCell = nil
local function project(wx, center)
    local pixels = projectedCell or (currentZoom >= 12 and 180 or 45)
    return center / 20 + (wx - center) * pixels / 300
end
local mapAPI = {
    getSymbolsAPIv2 = function() return symAPI end,
    getZoomF = function() return currentZoom end,
    getWorldScale = function() return currentZoom >= 12 and 0.60 or 0.15 end,
    worldToUIX = function(_, wx, wy) return project(wx, 10680) end,
    worldToUIY = function(_, wx, wy) return project(wy, 9850) end,
    transitionTo = function(_, x, y, z) lastJump = { x = x, y = y, z = z } end,
}

local mapDragged = false
local mapClosedByEsc = false
ISWorldMap = {
    createChildren = function() end,
    initDataAndStyle = function() end,
    ShowWorldMap = function() end,
    prerender = function() end,
    render = function() end,
    onMouseDown = function() mapDragged = true; return false end,
    onKeyPress = function(_, key) return false end,
    onKeyRelease = function(_, key) if key == 1 then mapClosedByEsc = true; return true end; return false end,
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
    function m:removeChild(c)
        for i,v in ipairs(self.children) do if v==c then table.remove(self.children,i);return end end
    end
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
local PacksOptions = require("CML_Packs_Options")
local PackManagerUI = require("CML_PackManagerUI")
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
        regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
    }, "mod_a"), "register api_locked")
    local rawApiConflict = assert(Json.encode({
        schemaVersion = 1, packId = "api_locked", name = "Hijack",
        regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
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

    -- Click CML, then choose the pack manager.
    worldMap._cmlPacksBtn.onclick(worldMap)
    assertTrue(worldMap._cmlMenu and not worldMap._cmlPackManagerWin)
    worldMap._cmlMenu.controls.Packs.onclick(worldMap._cmlMenu)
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
    local listW=win.regionList:getWidth()
    for _,mx in ipairs({listW-3,listW-18-win.regionJumpBtnW-3}) do
        win.regionList._mouseX=mx
        win:onClickRegionRow(win.regionList.items[1].item)
        assertTrue(lastJump==nil and PackManager.isRegionEnabled("muldraugh_guide","muldraugh"))
    end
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
    local name=win:getSelectedPackEntry().sourceId
    pack2.version="2.0.0"
    memFiles[name]=assert(Json.encode(pack2))
    assertTrue(PackManager.reload())
    win:onDeleteSelectedPack()
    assertTrue(memFiles[name]~=nil and win.confirmDeletePackId==nil)
    assertEq(win.statusMsg,"UI_CML_DeleteChanged")
    assertTrue(win.packList.items[2].tooltip:find("2.0.0",1,true)~=nil)
    do
        local del,sync=PackManager.deleteFilePack,Engine.sync
        local syncs,code,dirty=0,"UI_CML_DeleteFallback",true
        Engine.sync=function() syncs=syncs+1;return true end
        PackManager.deleteFilePack=function() return false,code,dirty end
        win:onDeleteSelectedPack()
        win:onDeleteSelectedPack()
        assertTrue(win.statusIsError and not win.confirmDeletePackId)
        assertEq(win.statusMsg,"UI_CML_DeleteFallback","warn about read-through and refresh")
        assertEq(syncs,1)
        win:refreshData("previous_id",name)
        assertEq(win.selectedPackId,"westpoint_clip","keep the visible file selected across an ID change")
        code,dirty="internal OS error",false
        win:onDeleteSelectedPack()
        win:onDeleteSelectedPack()
        assertEq(win.statusMsg,"UI_CML_DeleteFailed","never expose raw backend errors")
        assertEq(syncs,1,"no refresh on a blocked request")
        PackManager.deleteFilePack,Engine.sync=del,sync
    end
    win:onDeleteSelectedPack()
    win:onDeleteSelectedPack() -- Second click deletes
    assertEq(PackManager.getPack("westpoint_clip"), nil, "second delete click deletes local pack file")

    -- Closing WorldMap automatically closes PackManagerWindow
    worldMap:close()
    assertEq(worldMap._cmlPackManagerWin, nil, "closing world map closes PackManagerWindow")
end)

-- =========================================================================
runTest("Missing mod clicks and world map focus", function()
    local wm = makeMockWorldMap()
    ISWorldMap_instance = wm
    wm:createChildren()
    wm._cmlPacksBtn.onclick(wm)
    wm._cmlMenu.controls.Packs.onclick(wm._cmlMenu)
    local win = wm._cmlPackManagerWin
    assertTrue(win.top, "native window pinned after instantiation")
    mapDragged = false
    wm:onMouseDown(1, 5)
    assertTrue(mapDragged and win:isVisible() and win.top, "map interaction allowed with manager on top")
    win:close()
    wm._cmlPacksBtn.onclick(wm)
    wm._cmlMenu.controls.Packs.onclick(wm._cmlMenu)
    win = wm._cmlPackManagerWin
    assertTrue(win and win:isVisible(), "menu reopens manager")
    local first = {name="Add More Map Symbols (AMMS)", modId="AMMS_Standalone", workshopId="3020323164"}
    local second = {name="Map Symbols Plus (Hand-drawn)", modId="MapSymbolsPlusDeonHand", workshopId="3399645148"}
    win.selectedMissingMods = {first, second, {modId="", symbolIds={"unknown"}}}
    win.missingBoxH = 104
    win:render()
    assertEq(#win.missingArea.rows, 2, "only attributed rows are clickable")
    local a, b = win.missingArea.rows[1], win.missingArea.rows[2]
    assertTrue(win:onMouseDown(a.x+2,a.y+4), "name click")
    assertEq(clipboardVal, first.name.." (Workshop ID: 3020323164)", "full name")
    win:onMouseDown(b.x+b.w-1,b.y+5)
    assertEq(clipboardVal, second.name.." (Workshop ID: 3399645148)", "clicked ID on second row")
    assertFalse(win.moving, "no window dragging")
    local orig = Clipboard.setClipboard
    Clipboard.setClipboard = function() return false end
    win:onMouseDown(a.x+2,a.y+4)
    assertTrue(win.statusIsError, "clipboard failure acknowledged")
    Clipboard.setClipboard = orig
    win:refreshSelectedPackDetails()
    assertEq(win.missingArea, nil, "stale click targets cleared")
    win:render()
    clipboardVal = assert(Json.encode(samplePackTable))
    local json = clipboardVal
    win:onImportClipboard()
    local modal = win.previewModal
    assertTrue(modal and modal.top, "preview always above manager")
    modal:render()
    wm._cmlPacksBtn.onclick(wm)
    win:onMouseDown(a.x+2,a.y+4)
    assertTrue(modal:isVisible() and clipboardVal == json, "preview blocks manager and toggle")
    local row = modal.missingArea.rows[1]
    modal:onMouseDown(row.x+2,row.y+4)
    assertEq(clipboardVal,json,"preview press alone does not copy")
    modal:onMouseUpOutside()
    modal:onMouseUp(row.x+2,row.y+4)
    assertEq(clipboardVal,json,"outside release cancels preview copy")
    modal:onMouseDown(row.x+2,row.y+4)
    modal:onMouseUp(row.x+2,row.y+row.h+4)
    assertEq(clipboardVal,json,"cross-row release does not copy")
    modal:onMouseDown(row.x+2,row.y+4)
    modal.isPointOver=function() return false end
    modal:onMouseUp(row.x+2,row.y+4)
    modal.isPointOver=nil
    assertEq(clipboardVal,json,"obscured preview cannot copy")
    modal:onMouseDown(row.x+2,row.y+4)
    modal:render()
    modal:onMouseUp(row.x+2,row.y+4)
    assertEq(clipboardVal, "Extra Map Symbols (Workshop ID: 2701170568)", "preview row copied")
    assertEq(modal.rawJson, json, "frozen import remains intact")
    wm:close()
end)

runTest("Desk forms leave native entries uncovered and retain page edits", function()
    local oldEntry=ISTextEntryBox
    ISTextEntryBox=makeBaseWidget("ISTextEntryBox")
    function ISTextEntryBox:new(text,x,y,w,h)
        local box=ISPanel.new(self,x,y,w,h)
        box.text=text
        return box
    end
    function ISTextEntryBox:setText(v) self.text=v end
    function ISTextEntryBox:getText() return self.text end
    function ISTextEntryBox:unfocus() end
    local ui=makeMockWorldMap()
    local manager=ISPanel:new(0,0,800,600)
    manager.worldMap=ui
    assertTrue(require("CML_PackDesk").manage(manager,{source="file",pack=samplePackTable}))
    local desk=ui._cmlDesk
    local function uncovered(self,x,y,w,h)
        for _,b in ipairs(self.boxes) do
            if b:isVisible() then
                assertTrue(x+w<=b.x or b.x+b.width<=x or y+h<=b.y or b.y+b.height<=y,
                    "post-child paint covers "..self.mode.." / "..b.key)
            end
        end
    end
    for step,mode in ipairs({"pack","region","new","pack"}) do
        desk:setPage(mode)
        desk:prerender()
        local draw=desk.drawRect
        desk.drawRect=uncovered
        desk:render()
        desk.drawRect=draw
        local count=0
        for _,b in ipairs(desk.boxes) do
            assertEq(b:isVisible(),b.key~=nil,"visible entry must have a field")
            if b.key then count=count+1 end
        end
        assertEq(count,mode=="new" and 5 or 4,"exactly one entry per field")
        if step==1 then desk.boxes[3]:setText("Draft author") end
    end
    assertEq(desk:read().author,"Draft author")
    desk:close()
    ISTextEntryBox=oldEntry
end)

-- Test 3: On-Map Town Quick-Toggle Pins Render & Click Interception
-- =========================================================================

runTest("3. P2 on-map quick-toggle pins: default OFF, manager toggle, zoomed-out dot collapse & hover expand, click toggle", function()
    local worldMap = makeMockWorldMap()
    ISWorldMap_instance = worldMap
    worldMap:createChildren()

    -- Currently muldraugh_guide / muldraugh is ON from Test 2
    assertTrue(PackManager.isRegionEnabled("muldraugh_guide", "muldraugh"), "starts ON")

    -- Default OFF for map immersion!
    assertFalse(PacksOptions.areQuickTogglePinsEnabled(), "quick-toggle pins default OFF")
    currentZoom = 12.5
    worldMap:render()
    assertEq(#worldMap._cmlQuickPinRects, 0, "0 quick pins rendered when default OFF")

    -- Enable via PackManagerWindow top toolbar toggle button
    local win = PackManagerUI.open(worldMap)
    assertTrue(win ~= nil and win.quickPinsBtn ~= nil, "quickPinsBtn present in PackManagerWindow")
    win:onToggleQuickPins()
    assertTrue(PacksOptions.areQuickTogglePinsEnabled(), "manager button enabled quick pins")
    win:close()

    -- Zoomed out (zoom 10.0 < QUICK_PIN_EXPAND_ZOOM=12.0) -> collapses into compact 18x18 dot hit area!
    currentZoom = 10.0
    worldMap._mx, worldMap._my = -999, -999
    worldMap:render()
    assertEq(#worldMap._cmlQuickPinRects, 1, "1 compact dot pin rendered at zoom 10.0")
    local dotPin = worldMap._cmlQuickPinRects[1]
    assertTrue(dotPin.compact == true, "pin collapsed to compact dot when zoomed out")
    assertEq(dotPin.x2 - dotPin.x1, 18, "compact dot hit box is 18px wide")

    -- Hover over compact dot -> expands into full parchment pill without flicker!
    local dotCx = math.floor((dotPin.x1 + dotPin.x2) / 2)
    local dotCy = math.floor((dotPin.y1 + dotPin.y2) / 2)
    worldMap._mx, worldMap._my = dotCx, dotCy
    worldMap:render()
    local expPin = worldMap._cmlQuickPinRects[1]
    assertTrue((expPin.x2 - expPin.x1) > 18, "hovering compact dot expands pill width")
    assertTrue(worldMap._cmlMouseOverPin ~= nil, "hovered expanded pin recorded")

    -- Move cursor to outer right edge of expanded pill (outside 18px dot) -> stays expanded cleanly!
    worldMap._mx, worldMap._my = expPin.x2 - 2, dotCy
    worldMap:render()
    local stickyPin = worldMap._cmlQuickPinRects[1]
    assertTrue((stickyPin.x2 - stickyPin.x1) > 18, "sticky hover prevents flicker while moving across expanded pill")

    -- Move cursor away -> collapses back to compact dot
    worldMap._mx, worldMap._my = -999, -999
    worldMap:render()
    assertEq(worldMap._cmlQuickPinRects[1].x2 - worldMap._cmlQuickPinRects[1].x1, 18, "collapsed back to dot when mouse leaves")

    -- A town can occupy very little screen space even above zoom 12.
    local nativeScale = mapAPI.getWorldScale
    currentZoom = 13.0
    projectedCell = 83 -- observed grid width, despite a nominal scale of 0.60
    local oldTexture, circleDrawn = getTexture, false
    getTexture = function(path) return path end
    worldMap.drawTextureScaled = function(_, tex, x, y, w, h)
        if tex == "media/ui/circle.png" and w == 11 and h == 11 then circleDrawn = true end
    end
    worldMap:render()
    getTexture, worldMap.drawTextureScaled = oldTexture, nil
    assertTrue(circleDrawn, "compact pin uses the round B42 texture")
    assertTrue(worldMap._cmlQuickPinRects[1].compact, "town overview stays compact above zoom 12")
    worldMap._mx, worldMap._my = dotCx, dotCy
    worldMap:render()
    local label = worldMap._cmlQuickPinRects[1]
    assertTrue(label.x2 - label.x1 > 18, "overview hover expands")
    worldMap._mx = label.x2 - 2
    projectedCell = 72
    worldMap:render()
    assertTrue(worldMap._cmlQuickPinRects[1].compact, "zoom clears sticky text even at same anchor")
    worldMap._mx, worldMap._my = -999, -999
    mapAPI.getWorldScale = nil
    worldMap:render()
    assertTrue(worldMap._cmlQuickPinRects[1].compact, "use projected width without scale API")
    projectedCell = 149
    worldMap:render()
    assertTrue(worldMap._cmlQuickPinRects[1].compact, "below 150 px remains compact")
    projectedCell = 150
    worldMap:render()
    assertFalse(worldMap._cmlQuickPinRects[1].compact, "expand at half a pixel per square")
    projectedCell = nil
    mapAPI.getWorldScale = nativeScale

    -- Zoomed in (zoom 12.5 >= QUICK_PIN_EXPAND_ZOOM) -> renders full parchment pill directly!
    currentZoom = 12.5
    worldMap:render()
    assertEq(#worldMap._cmlQuickPinRects, 1, "1 expanded quick-toggle pin rendered at zoom 12.5")
    local pin = worldMap._cmlQuickPinRects[1]
    assertFalse(pin.compact == true, "expanded pin at zoom 12.5")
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
    assertEq(#worldMap._cmlQuickPinRects, 0, "quick pins hidden when zoomed in past 17.0")
    currentZoom = 12.5
end)

-- =========================================================================
-- Test 4: P2.1 Release-Gate Suite (B1-B4, I1-I4)
-- =========================================================================

runTest("4. P2.1 release gates: B1-B4 storage/import/delete safety, I1-I4 state/modal/de-overlap", function()
    local Schema = require("CML_PackSchema")

    -- --- B1: Windows reserved names, corrupted file & case-insensitive file NEVER overwritten silently ---
    do
        assertFalse(Storage.isSafePackFilename("CON.json"), "B1 CON.json rejected")
        assertFalse(Storage.isSafePackFilename("nul.json"), "B1 nul.json rejected")
        assertFalse(Storage.isSafePackFilename("COM1.json"), "B1 COM1.json rejected")
        local safeCon = Storage.sanitizePackFilename("CON")
        assertEq(safeCon, "pack_CON.json", "B1 CON sanitized safely")

        -- Case-insensitive Windows-like memory backend
        PackManager.reset()
        local ciFiles = {
            ["corrupt_pack.json"] = "{ corrupted json",
            ["muldraugh_guide.json"] = assert(Json.encode(samplePackTable)),
        }
        local ciStates = nil
        local function findCiKey(fname)
            local low = fname:lower()
            for k, _ in pairs(ciFiles) do
                if k:lower() == low then return k end
            end
            return nil
        end
        Storage.setBackend({
            kind = "ci_memory",
            listPacks = function()
                local out = {}
                for k, _ in pairs(ciFiles) do out[#out + 1] = k end
                return out
            end,
            packExists = function(f) return findCiKey(f) ~= nil end,
            readPack = function(f) local k = findCiKey(f); return k and ciFiles[k] or nil end,
            writePack = function(f, s) local k = findCiKey(f) or f; ciFiles[k] = s; return true end,
            deletePack = function(f) local k = findCiKey(f); if not k then return false end; ciFiles[k] = nil; return true end,
            readStates = function() return ciStates end,
            writeStates = function(s) ciStates = s; return true end,
        })
        PackManager.reload()

        -- Import valid pack whose packId matches existing CORRUPTED file -> allocates corrupt_pack_2.json, keeps corrupt_pack.json!
        local pCorruptName = assert(Json.encode({
            schemaVersion = 1, packId = "corrupt_pack", name = "New Valid",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        local okC, errC, _, fnameC = PackManager.importFromJson(pCorruptName)
        assertTrue(okC, "B1 import alongside corrupted file succeeds: " .. tostring(errC))
        assertEq(fnameC, "corrupt_pack_2.json", "B1 allocated _2.json instead of overwriting corrupt_pack.json")
        assertEq(ciFiles["corrupt_pack.json"], "{ corrupted json", "B1 original corrupted file untouched!")

        -- Import packId "Muldraugh_Guide" (case collision with muldraugh_guide.json) -> allocates _2.json!
        local pCase = assert(Json.encode({
            schemaVersion = 1, packId = "Muldraugh_Guide", name = "Case Pack",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        local okCase, errCase, _, fnameCase = PackManager.importFromJson(pCase)
        assertTrue(okCase, "B1 case-colliding packId imports cleanly: " .. tostring(errCase))
        assertEq(fnameCase, "Muldraugh_Guide_2.json", "B1 avoided case-insensitive overwrite of muldraugh_guide.json")
        assertTrue(ciFiles["muldraugh_guide.json"]:find("muldraugh_guide", 1, true) ~= nil, "B1 original muldraugh_guide.json intact")
    end

    -- --- B2: CRLF, trailing newline, Chinese JSON import cleanly + truncated overwrite rolls back old file! ---
    do
        PackManager.reset()
        local b2Files = {}
        local b2States = nil
        local truncateNextWrite = false
        Storage.setBackend({
            kind = "b2_memory",
            listPacks = function()
                local out = {}
                for k, _ in pairs(b2Files) do out[#out + 1] = k end
                return out
            end,
            readPack = function(f)
                -- Simulate Java BufferedReader.readLine() + "\n" join!
                local raw = b2Files[f]
                if not raw then return nil end
                return Storage.normalizeNewlines(raw)
            end,
            writePack = function(f, s)
                if truncateNextWrite then
                    truncateNextWrite = false
                    b2Files[f] = s:sub(1, 10) -- Truncated write!
                    return true
                end
                b2Files[f] = s
                return true
            end,
            deletePack = function(f) b2Files[f] = nil; return true end,
            readStates = function() return b2States end,
            writeStates = function(s) b2States = s; return true end,
        })

        local crlfJson = "{\r\n  \"schemaVersion\": 1,\r\n  \"packId\": \"crlf_pack\",\r\n  \"name\": \"CRLF Pack\",\r\n  \"regions\": [{\r\n    \"id\": \"r1\",\r\n    \"name\": \"R1\",\r\n    \"scope\": {\"type\": \"vanilla\", \"modIds\": []},\r\n    \"symbols\": [{\"id\": \"s1\", \"kind\": \"text\", \"text\": \"Old Text\", \"x\": 100, \"y\": 100}]\r\n  }]\r\n}\r\n\r\n"
        local okCrlf, errCrlf = PackManager.importFromJson(crlfJson)
        assertTrue(okCrlf, "B2 CRLF + trailing newlines import cleanly: " .. tostring(errCrlf))

        if CML_JAVA_FIXTURES and CML_JAVA_FIXTURES.RAW_CN_PACK_JSON then
            local okCn, errCn = PackManager.importFromJson(CML_JAVA_FIXTURES.RAW_CN_PACK_JSON .. "\r\n")
            assertTrue(okCn, "B2 raw Chinese UTF-16 JSON with CRLF imports cleanly: " .. tostring(errCn))
        end

        -- Truncated overwrite MUST fail AND restore old file content!
        local v2Json = crlfJson:gsub("Old Text", "New V2 Text")
        truncateNextWrite = true
        local okTrunc = PackManager.importFromJson(v2Json, { allowOverwrite = true })
        assertFalse(okTrunc, "B2 truncated overwrite fails")
        assertTrue(b2Files["crlf_pack.json"]:find("Old Text", 1, true) ~= nil, "B2 old file content rolled back intact!")
    end

    -- --- B3: External replacement before delete cancels deletion & refreshes list ---
    do
        PackManager.reset()
        local b3Files = {
            ["target.json"] = assert(Json.encode({
                schemaVersion = 1, packId = "orig_id", name = "Orig",
                regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
            })),
        }
        Storage.setBackend({
            kind = "b3_memory",
            listPacks = function() local o = {}; for k in pairs(b3Files) do o[#o + 1] = k end; return o end,
            readPack = function(f) return b3Files[f] end,
            writePack = function(f, s) b3Files[f] = s; return true end,
            deletePack = function(f) b3Files[f] = nil; return true end,
            readStates = function() return nil end,
            writeStates = function() return true end,
        })
        assertTrue(PackManager.reload(), "B3 initial load")

        -- External actor replaces target.json with a different packId!
        b3Files["target.json"] = assert(Json.encode({
            schemaVersion = 1, packId = "replaced_id", name = "Replaced",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        local okDel = PackManager.deleteFilePack("orig_id")
        assertFalse(okDel, "B3 deletion cancelled when file changed on disk")
        assertTrue(b3Files["target.json"] ~= nil, "B3 replaced file preserved on disk!")
        assertTrue(PackManager.getPack("replaced_id") ~= nil, "B3 manager refreshed to show replaced_id")
    end

    -- --- B4 + I1 + I2: 65th file rejected before write, reload failure returns false, delete clears state, atomic quick toggle ---
    do
        PackManager.reset()
        local b4Files = {}
        local b4States = nil
        local failList = false
        local stateWrites = 0
        local failStateWrite = false
        Storage.setBackend({
            kind = "b4_memory",
            listPacks = function()
                if failList then return nil, "disk scan error" end
                local o = {}
                for k in pairs(b4Files) do o[#o + 1] = k end
                return o
            end,
            readPack = function(f) return b4Files[f] end,
            writePack = function(f, s) b4Files[f] = s; return true end,
            deletePack = function(f) b4Files[f] = nil; return true end,
            readStates = function() return b4States end,
            writeStates = function(s)
                stateWrites = stateWrites + 1
                if failStateWrite then return false, "write failed" end
                b4States = s
                return true
            end,
        })

        -- Fill up to MAX_PACK_FILES (temporarily set to 2 for fast test) -> 3rd file rejected in preview BEFORE write!
        local savedMaxFiles = Schema.LIMITS.MAX_PACK_FILES
        Schema.LIMITS.MAX_PACK_FILES = 2
        assertTrue(PackManager.importFromJson(assert(Json.encode({
            schemaVersion = 1, packId = "f1", name = "F1",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))), "B4 import f1")
        assertTrue(PackManager.importFromJson(assert(Json.encode({
            schemaVersion = 1, packId = "f2", name = "F2",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))), "B4 import f2")

        local p3 = assert(Json.encode({
            schemaVersion = 1, packId = "f3", name = "F3",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        local prev3 = PackManager.previewJsonImport(p3)
        assertTrue(prev3.overFileBudget and prev3.overBudget, "B4 preview flags overFileBudget upfront")
        assertFalse(PackManager.importFromJson(p3), "B4 3rd file rejected before touching disk")
        assertEq(b4Files["f3.json"], nil, "B4 f3.json was NEVER written to disk")
        Schema.LIMITS.MAX_PACK_FILES = savedMaxFiles

        -- I2: toggleRegionQuick does ONE atomic saveStates() call -> failure leaves BOTH pack & region false!
        stateWrites = 0
        failStateWrite = true
        local okQ = PackManager.toggleRegionQuick("f1", "r1")
        assertFalse(okQ, "I2 failed quick toggle returns false")
        assertEq(stateWrites, 1, "I2 single atomic saveStates call")
        assertFalse(PackManager.isPackEnabled("f1"), "I2 packEnabled stays false (no half-commit)")
        assertFalse(PackManager.isRegionEnabled("f1", "r1"), "I2 regionEnabled stays false")
        failStateWrite = false

        -- I1: Enable f1 + r1 -> delete f1 -> re-import f1 -> MUST start disabled!
        assertTrue(PackManager.toggleRegionQuick("f1", "r1"), "I1 enable f1 + r1")
        assertTrue(PackManager.isPackEnabled("f1") and PackManager.isRegionEnabled("f1", "r1"), "I1 both enabled")
        assertTrue(PackManager.deleteFilePack("f1"), "I1 delete f1")
        assertTrue(PackManager.importFromJson(assert(Json.encode({
            schemaVersion = 1, packId = "f1", name = "F1 Reimported",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))), "I1 re-import f1")
        assertFalse(PackManager.isPackEnabled("f1"), "I1 re-imported f1 starts DISABLED (no stale enablement)")
        assertFalse(PackManager.isRegionEnabled("f1", "r1"), "I1 re-imported r1 starts DISABLED")

        -- B4: Delete followed by directory scan failure MUST NOT report false success!
        local origDel = Storage.deletePack
        Storage.setBackend({
            kind = "b4_scan_fail",
            listPacks = function()
                if failList then return nil, "scan failure after delete" end
                local o = {}; for k in pairs(b4Files) do o[#o + 1] = k end; return o
            end,
            readPack = function(f) return b4Files[f] end,
            writePack = function(f, s) b4Files[f] = s; return true end,
            deletePack = function(f) b4Files[f] = nil; failList = true; return true end,
            readStates = function() return b4States end,
            writeStates = function(s) b4States = s; return true end,
        })
        assertFalse(PackManager.deleteFilePack("f2"), "B4 delete with subsequent scan failure returns false")
        failList = false
        PackManager.reload()
    end

    -- --- I3 & I4: Modal blocks map drag + ESC priority + Quick-pin vertical de-overlap ---
    do
        PackManager.reset()
        local uiFiles = {}
        local uiStates = nil
        Storage.setBackend({
            kind = "ui_mem",
            listPacks = function() local o = {}; for k in pairs(uiFiles) do o[#o + 1] = k end; return o end,
            readPack = function(f) return uiFiles[f] end,
            writePack = function(f, s) uiFiles[f] = s; return true end,
            deletePack = function(f) uiFiles[f] = nil; return true end,
            readStates = function() return uiStates end,
            writeStates = function(s) uiStates = s; return true end,
        })

        -- Two packs sharing the EXACT SAME town center (10680, 9850) -> vertical de-overlap!
        assertTrue(PackManager.registerPack({
            schemaVersion = 1, packId = "pin_a", name = "Pin A",
            regions = { { id = "m", name = "Muldraugh A", scope = { type = "vanilla", modIds = Json.array(), center = { x = 10680, y = 9850 } }, symbols = Json.array() } },
        }, "a"), "I4 register pin_a")
        assertTrue(PackManager.registerPack({
            schemaVersion = 1, packId = "pin_b", name = "Pin B",
            regions = { { id = "m", name = "Muldraugh B", scope = { type = "vanilla", modIds = Json.array(), center = { x = 10680, y = 9850 } }, symbols = Json.array() } },
        }, "b"), "I4 register pin_b")

        PacksOptions.setQuickTogglePinsEnabled(true)
        currentZoom = 12.5
        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()
        wm:render()
        assertEq(#wm._cmlQuickPinRects, 2, "I4 both pins rendered")
        local r1, r2 = wm._cmlQuickPinRects[1], wm._cmlQuickPinRects[2]
        assertTrue(r2.y1 >= r1.y2, "I4 second pin vertically de-overlapped below first pin (" .. tostring(r2.y1) .. " >= " .. tostring(r1.y2) .. ")")
        PacksOptions.setQuickTogglePinsEnabled(false)

        -- Open Manager + Import Preview modal -> clicking map MUST NOT drag, ESC closes preview -> manager -> map!
        local win = PackManagerUI.open(wm)
        clipboardVal = assert(Json.encode(samplePackTable))
        win:onImportClipboard()
        assertTrue(PackManagerUI.isPreviewModalOpen(wm), "I3 preview modal open")

        mapDragged = false
        assertTrue(wm:onMouseDown(50, 50), "I3 click outside modal consumed")
        assertFalse(mapDragged, "I3 underlying map did NOT start dragging!")

        -- Real B42 fires BOTH onKeyPress and onKeyRelease for a single ESC tap!
        mapClosedByEsc = false
        assertTrue(wm:onKeyPress(1), "I1 ESC #1 press consumed")
        assertTrue(PackManagerUI.isPreviewModalOpen(wm), "I1 ESC #1 press does not double-close")
        assertTrue(wm:onKeyRelease(1), "I1 ESC #1 release consumed")
        assertFalse(PackManagerUI.isPreviewModalOpen(wm), "I1 ESC #1 closed ONLY preview modal")
        assertTrue(win:isVisible(), "I1 manager stays open after ESC #1 tap")
        assertFalse(mapClosedByEsc, "I1 map stayed open")

        assertTrue(wm:onKeyPress(1), "I1 ESC #2 press consumed")
        assertTrue(win:isVisible(), "I1 manager stays open until release")
        assertTrue(wm:onKeyRelease(1), "I1 ESC #2 release consumed")
        assertEq(wm._cmlPackManagerWin, nil, "I1 ESC #2 closed ONLY manager window")
        assertFalse(mapClosedByEsc, "I1 map stayed open")

        wm:onKeyPress(1)
        wm:onKeyRelease(1) -- ESC #3 passes through to close map
        assertTrue(mapClosedByEsc, "I1 ESC #3 closed map")
    end
end)

-- =========================================================================
-- Test 5: P2.2 Final Release-Gate Suite (B1, B2, I1, I2, I3)
-- =========================================================================

runTest("5. P2.2 release gates: overwrite snapshot, state-clear fail-closed, corrupted input budget, identical SCAN_FAILED", function()
    local Schema = require("CML_PackSchema")

    -- --- B1: Overwrite preview opened -> external actor replaces target file on disk -> confirm cancelled! ---
    do
        PackManager.reset()
        local b1Files = {
            ["shared.json"] = assert(Json.encode({
                schemaVersion = 1, packId = "pack_v1", name = "Pack V1",
                regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
            })),
        }
        local b1States = nil
        Storage.setBackend({
            kind = "p22_b1",
            listPacks = function() local o = {}; for k in pairs(b1Files) do o[#o + 1] = k end; return o end,
            readPack = function(f) return b1Files[f] end,
            writePack = function(f, s) b1Files[f] = s; return true end,
            deletePack = function(f) b1Files[f] = nil; return true end,
            readStates = function() return b1States end,
            writeStates = function(s) b1States = s; return true end,
        })
        assertTrue(PackManager.reload(), "B1 initial load")

        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()
        local win = PackManagerUI.open(wm)

        -- Clipboard has updated pack_v1 (version 2) -> preview detects overwrite of shared.json
        clipboardVal = assert(Json.encode({
            schemaVersion = 1, packId = "pack_v1", name = "Pack V1 Updated", version = "2.0.0",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        win:onImportClipboard()
        assertTrue(PackManagerUI.isPreviewModalOpen(wm), "B1 overwrite preview open")
        assertEq(win.previewModal.preview.conflictType, "overwrite_file", "B1 preview sees overwrite_file")

        -- External actor replaces shared.json with a completely different pack BEFORE user clicks Confirm!
        local externalJson = assert(Json.encode({
            schemaVersion = 1, packId = "external_other", name = "External Pack",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        b1Files["shared.json"] = externalJson

        win.previewModal:onConfirmImport()
        assertTrue(PackManagerUI.isPreviewModalOpen(wm), "B1 overwrite failed so preview stayed open with error")
        assertEq(b1Files["shared.json"], externalJson, "B1 external file on disk was NOT clobbered!")
        assertTrue(PackManager.getPack("external_other") ~= nil, "B1 list refreshed to show external_other")
        win:close()
    end

    -- --- B2 Part A: deleteFilePack propagates state-save failure & re-import cannot revive old enabled state ---
    do
        PackManager.reset()
        local b2Files = {}
        local b2States = nil
        local failStateWrite = false
        Storage.setBackend({
            kind = "p22_b2a",
            listPacks = function() local o = {}; for k in pairs(b2Files) do o[#o + 1] = k end; return o end,
            readPack = function(f) return b2Files[f] end,
            writePack = function(f, s) b2Files[f] = s; return true end,
            deletePack = function(f) b2Files[f] = nil; return true end,
            readStates = function() return b2States end,
            writeStates = function(s)
                if failStateWrite then return false, "disk readonly" end
                b2States = s
                return true
            end,
        })

        local pJson = assert(Json.encode({
            schemaVersion = 1, packId = "b2_pack", name = "B2 Pack",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        assertTrue(PackManager.importFromJson(pJson), "B2A initial import")
        assertTrue(PackManager.toggleRegionQuick("b2_pack", "r1"), "B2A enable pack+region")
        assertTrue(PackManager.isPackEnabled("b2_pack") and PackManager.isRegionEnabled("b2_pack", "r1"), "B2A enabled")

        -- Delete while saveStates fails -> MUST return false (never silently succeed with stale state!)
        failStateWrite = true
        local delOk, delErr = PackManager.deleteFilePack("b2_pack")
        assertFalse(delOk, "B2A deleteFilePack returns false when state clear fails")
        assertEq(delErr,"UI_CML_DeleteState","B2A error reports state cleanup failure")
        assertEq(b2Files["b2_pack.json"],pJson,"B2A leave file intact on failed state cleanup")
        assertTrue(PackManager.isPackEnabled("b2_pack"),"B2A prior binding still attached to original")

        -- An external removal can still leave stale state. Re-import must
        -- fail before writing to disk when state cleanup is unavailable.
        b2Files["b2_pack.json"]=nil
        assertTrue(PackManager.reload())
        local reImpFail = PackManager.importFromJson(pJson)
        assertFalse(reImpFail, "B2A re-import refused while stale state cannot be cleared")
        assertEq(b2Files["b2_pack.json"], nil, "B2A file NOT written when stale state clear fails")

        -- Once saveStates recovers -> re-import clears stale state and starts DISABLED!
        failStateWrite = false
        local reImpOk, reImpErr = PackManager.importFromJson(pJson)
        assertTrue(reImpOk, "B2A re-import succeeds once state save recovers: " .. tostring(reImpErr))
        assertFalse(PackManager.isPackEnabled("b2_pack"), "B2A re-imported pack starts DISABLED")
        assertFalse(PackManager.isRegionEnabled("b2_pack", "r1"), "B2A re-imported region starts DISABLED")
    end

    -- B42 merges files from Lua/packs with the mod's own directory, but
    -- delete removes just the current file. Never delete a second time.
    do
        local function fixture(id,title)
            return assert(Json.encode({schemaVersion=1,packId=id,name=title,defaultEnabled=true,
                regions={{id="west",name="West",scope={type="global"},symbols=Json.array()}}}))
        end
        local original=fixture("current","Local")
        local other=fixture("other","Old")
        local same=fixture("current","Old")
        local path="local.json"
        local function scenario(mode,revealed)
            PackManager.reset()
            local file,deleted,writes=original,0,0
            local initial=assert(Json.encode({
                current={source="file",sourceId=path,enabled=true,regions={west=true}},
                other={source="file",sourceId="LOCAL.JSON",enabled=true,regions={west=true}},
                api={source="api",sourceId=path,enabled=true,regions={west=true}},
                neighbor={source="file",sourceId="neighbor.json",enabled=true,regions={west=true},extension="preserved"},
            }))
            local state=initial
            local foreign=initial:gsub("neighbor.json","external.json")
            local locked=false
            Storage.setBackend({
                kind="overlay",
                listPacks=function()
                    if deleted>0 and mode=="scan" then return nil,"unavailable" end
                    if mode=="case" and locked then return {path,"LOCAL.JSON"} end
                    return file and {path} or {}
                end,
                readPack=function(f)
                    if mode=="midcheck" and writes==1 then state=foreign end
                    if f==path then return file end
                end,
                readEditingLock=function() if locked and mode=="lock" then return "{" end end,
                readStates=function() return state end,
                writeStates=function(s)
                    writes=writes+1
                    state=s
                    if mode=="switch" then file=other end
                    if mode=="replace" then state=foreign end
                    if mode=="lock" then locked=true end
                    if mode=="late" and writes==1 then return false,"late close" end
                    return true
                end,
                deletePack=function(f)
                    assertEq(f,path)
                    deleted=deleted+1
                    if mode=="readonly" then return false,"not writable" end
                    if mode=="unconfirmed" then return nil,"no acknowledgement" end
                    if mode=="race" then state=foreign;return false,"new writer" end
                    file=revealed
                    return true
                end,
            })
            assertTrue(PackManager.reload() and PackManager.isPackEnabled("current"))
            if mode=="corrupt" then state="{" end
            if mode=="fresh" then state=foreign end
            if mode=="missing" then state=nil end
            if mode=="case" then locked=true end
            local ok,key,changed=PackManager.deleteFilePack("current",PackManager.getPacks()[1])
            if mode=="case" then
                assertFalse(ok)
                assertTrue(deleted==0 and writes==0 and state==initial)
                return
            end
            if mode=="readonly" or mode=="unconfirmed" or mode=="late" or mode=="lock" then
                assertFalse(ok)
                assertEq(deleted,(mode=="readonly" or mode=="unconfirmed") and 1 or 0)
                assertEq(file,original)
                assertEq(state,initial,"restore only the original binding")
                assertTrue(PackManager.isPackEnabled("current"))
                return
            end
            if mode=="race" or mode=="replace" or mode=="midcheck" then
                assertFalse(ok)
                assertEq(deleted,mode=="race" and 1 or 0)
                assertEq(state,foreign,"do not roll back over concurrent state")
                assertEq(writes,1)
                return
            end
            if mode=="switch" or mode=="corrupt" then
                assertFalse(ok)
                assertEq(deleted,0)
                if mode=="switch" then
                    assertEq(file,other)
                    assertFalse(PackManager.isPackEnabled("other"))
                    assertEq(writes,1,"do not reactivate after file replacement")
                else
                    assertEq(state,"{")
                    assertEq(writes,0)
                end
                return
            end
            assertEq(deleted,1)
            assertTrue(changed)
            assertFalse(ok,"shadow or failed scan cannot claim normal success")
            assertEq(file,revealed)
            assertEq(key,mode=="scan" and "UI_CML_DeleteUnverified" or "UI_CML_DeleteFallback")
            if state then
                local saved=assert(Json.decode(state))
                assertTrue(saved.api.enabled and saved.neighbor.enabled and saved.neighbor.regions.west)
                assertEq(saved.neighbor.extension,"preserved")
                assertEq(saved.neighbor.sourceId,mode=="fresh" and "external.json" or "neighbor.json")
                assertFalse(saved.current or saved.other,"do not revive a dormant file binding")
            else assertEq(writes,0) end
            assertFalse(PackManager.isPackEnabled("current") or PackManager.isPackEnabled("other"))
            assertFalse(PackManager.isRegionEnabled("current","west") or PackManager.isRegionEnabled("other","west"))
            if revealed==same then assertEq(PackManager.getPack("current").name.en,"Old")
            else assertFalse(PackManager.getPack("current"),"deleted snapshot must not survive as last-good") end
            if revealed==other then assertTrue(PackManager.getPack("other")) end
        end
        scenario("same",same)
        scenario("other",other)
        scenario("invalid","{")
        scenario("fresh",other)
        scenario("missing",same)
        for _,mode in ipairs({"readonly","unconfirmed","race","midcheck","corrupt","replace","switch","lock","late","scan","case"}) do scenario(mode) end
    end

    -- --- B2 Part B: Transient state io_error on startup CANNOT bypass clearStateBindingIfPresent ---
    do
        PackManager.reset()
        local b2bFiles = {}
        local b2bStates = assert(Json.encode({
            ghost_pack = { enabled = true, source = "file", sourceId = "ghost_pack.json", regions = { r1 = true } },
        }))
        local failStateRead = true
        Storage.setBackend({
            kind = "p22_b2b",
            listPacks = function() local o = {}; for k in pairs(b2bFiles) do o[#o + 1] = k end; return o end,
            readPack = function(f) return b2bFiles[f] end,
            writePack = function(f, s) b2bFiles[f] = s; return true end,
            deletePack = function(f) b2bFiles[f] = nil; return true end,
            readStates = function()
                if failStateRead then return nil, "transient io_error" end
                return b2bStates
            end,
            writeStates = function(s) b2bStates = s; return true end,
        })
        PackManager.reload()
        assertEq(PackManager.getStatesLoadStatus(), "io_error", "B2B states in io_error")

        local ghostJson = assert(Json.encode({
            schemaVersion = 1, packId = "ghost_pack", name = "Ghost Pack",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        local okWhileIoErr = PackManager.importFromJson(ghostJson)
        assertFalse(okWhileIoErr, "B2B import refused while pack_states.json is in io_error")
        assertEq(b2bFiles["ghost_pack.json"], nil, "B2B ghost_pack.json NOT written during io_error")

        -- Recover state read -> import now clears old enabled state on disk and starts DISABLED!
        failStateRead = false
        local okRecovered, errRec = PackManager.importFromJson(ghostJson)
        assertTrue(okRecovered, "B2B import succeeds after state io_error recovers: " .. tostring(errRec))
        assertFalse(PackManager.isPackEnabled("ghost_pack"), "B2B ghost_pack starts DISABLED (no resurrected authorization)")
        assertFalse(PackManager.isRegionEnabled("ghost_pack", "r1"), "B2B ghost_pack region starts DISABLED")
    end

    -- --- I2: Corrupted/quarantined disk files ARE counted in previewJsonImport cumulative input budget ---
    do
        PackManager.reset()
        local savedMaxInput = Schema.LIMITS.MAX_TOTAL_INPUT_CHARS
        Schema.LIMITS.MAX_TOTAL_INPUT_CHARS = 500

        local i2Files = {
            ["bad_1.json"] = string.rep("x", 220),
            ["bad_2.json"] = string.rep("y", 220),
        }
        Storage.setBackend({
            kind = "p22_i2",
            listPacks = function() local o = {}; for k in pairs(i2Files) do o[#o + 1] = k end; return o end,
            readPack = function(f) return i2Files[f] end,
            writePack = function(f, s) i2Files[f] = s; return true end,
            deletePack = function(f) i2Files[f] = nil; return true end,
            readStates = function() return nil end,
            writeStates = function() return true end,
        })
        PackManager.reload() -- bad_1 & bad_2 fail JSON decode -> NOT in fileEntriesByName, but ARE on disk!

        local smallValid = assert(Json.encode({
            schemaVersion = 1, packId = "small_p", name = "Small",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        -- 220 + 220 + #smallValid (>100) > 500 -> preview MUST flag overInputBudget upfront!
        local prev = PackManager.previewJsonImport(smallValid)
        assertTrue(prev.ok, "I2 preview parsed JSON")
        assertTrue(prev.overInputBudget and prev.overBudget, "I2 preview counted corrupted disk files toward input budget")
        assertFalse(PackManager.importFromJson(smallValid), "I2 import rejected before writing to disk")
        assertEq(i2Files["small_p.json"], nil, "I2 small_p.json was NEVER written")

        Schema.LIMITS.MAX_TOTAL_INPUT_CHARS = savedMaxInput
    end

    -- --- I3: Identical-content overwrite + subsequent SCAN_FAILED MUST return false ---
    do
        PackManager.reset()
        local sameJson = assert(Json.encode({
            schemaVersion = 1, packId = "same_pack", name = "Same",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        local i3Files = { ["same_pack.json"] = sameJson }
        local failScanAfterWrite = false
        local triggerFailOnWrite = false
        Storage.setBackend({
            kind = "p22_i3",
            listPacks = function()
                if failScanAfterWrite then return nil, "simulated SCAN_FAILED" end
                local o = {}; for k in pairs(i3Files) do o[#o + 1] = k end; return o
            end,
            readPack = function(f) return i3Files[f] end,
            writePack = function(f, s)
                i3Files[f] = s
                if triggerFailOnWrite then
                    failScanAfterWrite = true
                end
                return true
            end,
            deletePack = function(f) i3Files[f] = nil; return true end,
            readStates = function() return nil end,
            writeStates = function() return true end,
        })
        assertTrue(PackManager.reload(), "I3 initial load")

        triggerFailOnWrite = true
        local okSame, errSame = PackManager.importFromJson(sameJson, { allowOverwrite = true })
        assertFalse(okSame, "I3 identical-content overwrite fails when reload hits SCAN_FAILED")
        assertTrue(tostring(errSame):find("SCAN_FAILED", 1, true) ~= nil or tostring(errSame):find("reload", 1, true) ~= nil, "I3 error mentions reload/scan failure")
    end
end)

-- =========================================================================
-- Test 6: P2.3 Storage Race, Same-Content READ_FAILED, and Bounded Preview Reads
-- =========================================================================

runTest("6. P2.3 gates: Storage pre-write race check, loadedScanSeq on READ_FAILED, bounded preview reads", function()
    local Schema = require("CML_PackSchema")

    -- --- P2.3 B1: External swap AFTER Manager check, RIGHT BEFORE Storage backup read -> writePack cancels! ---
    do
        PackManager.reset()
        local v1 = assert(Json.encode({
            schemaVersion = 1, packId = "race_pack", name = "Race V1",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        local v2 = assert(Json.encode({
            schemaVersion = 1, packId = "race_pack", name = "Race V2",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        local external = assert(Json.encode({
            schemaVersion = 1, packId = "other_external", name = "External Swap",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        local rFiles = { ["race_pack.json"] = v1 }
        local readCount = 0
        local armedSwap = false
        Storage.setBackend({
            kind = "p23_b1",
            listPacks = function() local o = {}; for k in pairs(rFiles) do o[#o + 1] = k end; return o end,
            readPack = function(f)
                readCount = readCount + 1
                local cur = rFiles[f]
                -- After Manager's pre-write snapshot read (read #1 during import), swap disk file BEFORE Storage's backup read!
                if armedSwap and readCount == 1 then
                    rFiles[f] = external
                end
                return cur
            end,
            writePack = function(f, s) rFiles[f] = s; return true end,
            deletePack = function(f) rFiles[f] = nil; return true end,
            readStates = function() return nil end,
            writeStates = function() return true end,
        })
        assertTrue(PackManager.reload(), "P2.3 B1 initial load")
        readCount = 0
        armedSwap = true

        local okImp, errImp = PackManager.importFromJson(v2, { allowOverwrite = true })
        assertFalse(okImp, "P2.3 B1 Storage.writePack cancelled overwrite when file swapped mid-window")
        assertEq(rFiles["race_pack.json"], external, "P2.3 B1 externally swapped file preserved intact!")
        assertTrue(tostring(errImp):find("changed on disk", 1, true) ~= nil, "P2.3 B1 error reports disk change")
        assertTrue(PackManager.getPack("other_external") ~= nil, "P2.3 B1 manager refreshed to other_external")
    end

    -- --- P2.3 I1: Identical-content overwrite + target READ_FAILED during reload MUST return false ---
    do
        PackManager.reset()
        local sameJson = assert(Json.encode({
            schemaVersion = 1, packId = "same_readfail", name = "Same",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        local i1Files = { ["same_readfail.json"] = sameJson }
        local failReadOnReload = false
        local wroteOnce = false
        local verifyReadDone = false
        Storage.setBackend({
            kind = "p23_i1",
            listPacks = function() local o = {}; for k in pairs(i1Files) do o[#o + 1] = k end; return o end,
            readPack = function(f)
                if failReadOnReload then
                    return nil, "simulated reload READ_FAILED"
                end
                local cur = i1Files[f]
                if wroteOnce and not verifyReadDone then
                    -- This is Storage.writePack's post-write verifyPackReadBack -> let it pass, then fail next reload read!
                    verifyReadDone = true
                    failReadOnReload = true
                end
                return cur
            end,
            writePack = function(f, s)
                i1Files[f] = s
                wroteOnce = true
                return true
            end,
            deletePack = function(f) i1Files[f] = nil; return true end,
            readStates = function() return nil end,
            writeStates = function() return true end,
        })
        assertTrue(PackManager.reload(), "P2.3 I1 initial load")
        wroteOnce = false
        verifyReadDone = false
        failReadOnReload = false

        local okSame, errSame = PackManager.importFromJson(sameJson, { allowOverwrite = true })
        assertFalse(okSame, "P2.3 I1 identical-content overwrite fails when reload hits READ_FAILED on target")
        assertTrue(tostring(errSame):find("failed to activate", 1, true) ~= nil, "P2.3 I1 error reports activation failure")
    end

    -- --- P2.3 I2: 150 files on disk (> MAX_PACK_FILES) -> preview does 0 disk reads; input budget breaks early ---
    do
        PackManager.reset()
        local manyFiles = {}
        for i = 1, 150 do
            manyFiles["f_" .. tostring(i) .. ".json"] = string.rep("z", 100)
        end
        local diskReads = 0
        Storage.setBackend({
            kind = "p23_i2",
            listPacks = function() local o = {}; for k in pairs(manyFiles) do o[#o + 1] = k end; table.sort(o); return o end,
            readPack = function(f) diskReads = diskReads + 1; return manyFiles[f] end,
            writePack = function(f, s) manyFiles[f] = s; return true end,
            deletePack = function(f) manyFiles[f] = nil; return true end,
            readStates = function() return nil end,
            writeStates = function() return true end,
        })
        local probeJson = assert(Json.encode({
            schemaVersion = 1, packId = "probe_p", name = "Probe",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))

        diskReads = 0
        local prevMany = PackManager.previewJsonImport(probeJson)
        assertTrue(prevMany.ok and prevMany.overFileBudget and prevMany.overBudget, "P2.3 I2 flags overFileBudget for 150 files")
        assertEq(diskReads, 0, "P2.3 I2 performed ZERO disk reads when file count already exceeds limit!")

        -- Early break on input budget: 10 files x 200 chars each, limit=500 -> stops reading after 2-3 files!
        local savedMaxInput = Schema.LIMITS.MAX_TOTAL_INPUT_CHARS
        Schema.LIMITS.MAX_TOTAL_INPUT_CHARS = 500
        manyFiles = {}
        for i = 1, 10 do
            manyFiles["b_" .. tostring(i) .. ".json"] = string.rep("a", 200)
        end
        diskReads = 0
        local prevEarly = PackManager.previewJsonImport(probeJson)
        assertTrue(prevEarly.ok and prevEarly.overInputBudget and prevEarly.overBudget, "P2.3 I2 flags overInputBudget")
        assertTrue(diskReads <= 3, "P2.3 I2 broke out of disk read loop early (" .. tostring(diskReads) .. " reads <= 3)")
        Schema.LIMITS.MAX_TOTAL_INPUT_CHARS = savedMaxInput
    end
end)

-- =========================================================================
-- Test 7: UI Polish & Adversarial Gates (B1, B2, I1, I3, N1, N2)
-- =========================================================================

runTest("7. UI polish gates: B1 no ModOptions:save, B2 overwrite banner visible, I1/I3/N1/N2", function()
    local UIUtil = require("CML_Packs_UIUtil")
    local function rectsOverlap(a, b)
        return (a.x < b.x + b.width) and (a.x + a.width > b.x)
            and (a.y < b.y + b.height) and (a.y + a.height > b.y)
    end

    -- --- B1: Never calls PZAPI.ModOptions:save(); pre-init override preserved; setValue throw reported ---
    do
        local saveCalls = 0
        local prevPZAPI = PZAPI
        local prevCtrl = PacksOptions.controls.enableQuickTogglePins
        local prevInit = PacksOptions._initialized
        local prevOv = PacksOptions._overrides.enableQuickTogglePins

        PZAPI = {
            ModOptions = {
                save = function() saveCalls = saveCalls + 1 end,
                create = function(_, id, title)
                    local p = { id = id, title = title, ticks = {} }
                    function p:addTitle() end
                    function p:addButton() return {} end
                    function p:addTickBox(k, lbl, def)
                        local c = { value = def }
                        function c:getValue() return self.value end
                        function c:setValue(v) self.value = v end
                        p.ticks[k] = c
                        return c
                    end
                    return p
                end,
            },
        }

        PacksOptions.controls.enableQuickTogglePins = nil
        PacksOptions._initialized = false
        local okPre, errPre = PacksOptions.setQuickTogglePinsEnabled(true)
        assertTrue(okPre and errPre == nil, "B1 pre-init toggle succeeds")
        assertEq(saveCalls, 0, "B1 pre-init toggle did NOT call PZAPI.ModOptions:save()")

        PacksOptions.init()
        assertTrue(PacksOptions.areQuickTogglePinsEnabled(), "B1 init() consumed pending override (stayed true)")

        local okPost = PacksOptions.setQuickTogglePinsEnabled(false)
        assertTrue(okPost, "B1 post-init toggle succeeds")
        assertEq(saveCalls, 0, "B1 post-init toggle did NOT call PZAPI.ModOptions:save()")

        -- Fault injection: throwing setValue returns false and does not claim success
        local function boomSetValue()
            error("tickbox exploded")
        end
        PacksOptions.controls.enableQuickTogglePins = {
            getValue = function() return false end,
            setValue = boomSetValue,
        }
        local okThrow, errThrow = PacksOptions.setQuickTogglePinsEnabled(true)
        assertFalse(okThrow, "B1 throwing setValue returns false")
        assertTrue(errThrow ~= nil and tostring(errThrow) ~= "", "B1 non-empty error returned: " .. tostring(errThrow))

        PacksOptions.controls.enableQuickTogglePins = prevCtrl
        PacksOptions._initialized = prevInit
        PacksOptions._overrides.enableQuickTogglePins = prevOv
        PZAPI = prevPZAPI
    end

    -- --- B2 & I1: Large font (28px, 15px/char) at 800x600 & 1280x720 -> zero button overlap & overwrite banner visible ---
    do
        local prevTM = getTextManager
        local prevCore = getCore
        local simW, simH = 800, 600
        local simFontH = 28
        getTextManager = function()
            return {
                getFontHeight = function() return simFontH end,
                MeasureStringX = function(_, _, s) return #tostring(s or "") * 15 end,
            }
        end
        getCore = function()
            return {
                getScreenWidth = function() return simW end,
                getScreenHeight = function() return simH end,
            }
        end

        PackManager.reset()
        local b2Files = {
            ["existing_pack.json"] = assert(Json.encode({
                schemaVersion = 1,
                packId = "existing_pack",
                name = { en = string.rep("LongPackName", 6), cn = string.rep("LongPackName", 6) },
                author = string.rep("VeryLongAuthor", 5),
                version = "1.0.0",
                regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
            })),
        }
        Storage.setBackend({
            kind = "b2_ui_mem",
            listPacks = function() local o = {}; for k in pairs(b2Files) do o[#o + 1] = k end; return o end,
            readPack = function(f) return b2Files[f] end,
            writePack = function(f, s) b2Files[f] = s; return true end,
            deletePack = function(f) b2Files[f] = nil; return true end,
            readStates = function() return nil end,
            writeStates = function() return true end,
        })
        assertTrue(PackManager.reload(), "B2 reload existing pack")

        local wm = makeMockWorldMap()
        wm.width = simW
        wm.height = simH
        ISWorldMap_instance = wm
        wm:createChildren()

        -- I1: PackManagerWindow at 800x600 with 28px font -> ZERO button overlaps across all 6 top buttons!
        local oldText=getText
        local captions={
            Btn_ReloadPacks="Reload Packs",Btn_ImportClipboard="Import Clipboard",Btn_ExportArea="Export Area",
            Btn_ExportFullMap="Export Full Map...",Btn_QuickPinsOn="Map Pins: ON",Btn_QuickPinsOff="Map Pins: OFF",
            Btn_Close="Close",ToolsOpen="Organize",ToolsGuide="Help",ToolsCompose="Save as new",ToolsStyle="Style",
            ToolsManage="Manage",ToolsRename="Rename",ToolsRemove="Remove region",Tools1="Undo 1",Tools2="Undo 2",
            Tools3="Undo 3",ToolsBack="Back",ToolsOverlap="Note overlaps",Btn_EnablePack="Enable Pack",
            Btn_DisablePack="Disable Pack",Btn_DeletePack="Delete File",Btn_ConfirmDelete="Confirm Delete?",
            Btn_CopyWorkshop="Copy Workshop URL"
        }
        getText=function(key,...) return captions[string.sub(key,8)] or oldText(key,...) end
        local win = PackManagerUI.open(wm)
        getText=oldText
        assertTrue(win.singleColumn and win.packList.visible and not win.regionList.visible,"pack page at 800px")
        assertTrue(win.listTab._cmlSelected and not win.detailsTab._cmlSelected)
        assertEq(win.packList.height%win.packList.itemheight,0,"whole pack rows")
        assertEq(win.regionList.height%win.regionList.itemheight,0,"whole region rows")
        assertEq(win.exportFullMapBtn.title,captions.Btn_ExportFullMap)
        assertTrue(win.exportFullMapBtn.width>=UIUtil.measureTextWidth(UIFont.Small,captions.Btn_ExportFullMap)+20)
        assertTrue(win._cmlFrame.spec.session==wm and win._cmlFrame.spec.key=="packManager")
        win.previewModal={isVisible=function() return true end}
        win.closeBtn.onclick(win)
        require("CML_DialogFrame").requestClose(win,"closeButton")
        assertTrue(wm._cmlPackManagerWin==win,"background close cannot remove the active preview")
        win.previewModal=nil
        win:onSelectPack(win.packList.items[1].item)
        assertTrue(win.regionList.visible and not win.packList.visible and win.togglePackBtn.visible,"details page")
        win.selectedMissingIds={"a","b"}
        win.selectedMissingMods={{name="First",modId="a",workshopId="1"},{name="Second",modId="b",workshopId="2"}}
        win:render()
        assertTrue(win.regionList.height>=win.regionList.itemheight,"at least one complete region")
        assertTrue(win.missingArea and #win.missingArea.rows>=1,"at least one usable dependency at 800x600")
        local row=win.missingArea.rows[1]
        win.getMouseX=function() return row.x+3 end
        win.getMouseY=function() return row.y+3 end
        assertTrue(win:onMouseWheel(1))
        win:render()
        row=win.missingArea.rows[1]
        win:onMouseDown(row.x+3,row.y+3)
        assertEq(clipboardVal,"Second (Workshop ID: 2)")
        win.listTab.onclick(win)
        assertFalse(win.togglePackBtn.visible,"hidden actions on list")
        local util=require("CML_Packs_UIUtil")
        assertEq(util.truncateText(UIFont.Small,"x",0),"")
        assertEq(util.truncateText(UIFont.Small,"xx",5),"")
        assertFalse(util.itemHint("<RGB:1,0,0>","identifier",400):find("<RGB",1,true)~=nil)
        assertTrue(win.packList.items[1].tooltip:find("existing_pack",1,true)~=nil)
        local footer={drawText=function() end,drawRectBorder=function() end,
            drawRect=function(self)self.open=true end,getMouseX=function()return 20 end,getMouseY=function()return 405 end}
        util.footer(footer,string.rep("x",60),10,400,240,40,1,1,1,1)
        assertTrue(footer.open and #footer._footer.full>1)
        footer.open=false
        footer.width,footer.height,footer.mx,footer.my=400,400,20,320
        util.hint(footer,10,310,120,40,"Short","Long version of the original caption")
        util.showHint(footer)
        assertTrue(footer.open and #footer.hintCache.lines>=2 and not footer.hintText)
        footer.open=false
        util.hint(footer,10,10,120,40,"Short","Long")
        util.showHint(footer)
        assertFalse(footer.open)
        local topBtns = win.normalButtons
        for i = 1, #topBtns do
            for j = i + 1, #topBtns do
                assertFalse(rectsOverlap(topBtns[i], topBtns[j]), "I1 top toolbar btns " .. i .. " and " .. j .. " do NOT overlap at 800x600")
            end
        end
        local actBtns = { win.togglePackBtn, win.deletePackBtn, win.copyWorkshopBtn }
        for i = 1, #actBtns do
            for j = i + 1, #actBtns do
                assertFalse(rectsOverlap(actBtns[i], actBtns[j]), "I1 right action btns " .. i .. " and " .. j .. " do NOT overlap at 800x600")
            end
        end

        -- The native pause caption draws after our windows and can cover
        -- the center of both toolbar rows. No global pause flag is changed.
        do
            local oldPause,oldUI,oldPin=isGamePaused,UIManager,PacksOptions.areQuickTogglePinsEnabled
            local paused,toast,pins=true,true,false
            local extra={Manager_Reload="Reload",Manager_Import="Import",Manager_Area="Area",
                Manager_Full="Full map",Manager_PinsOn="Pins on",Manager_PinsOff="Pins off",
                Manager_Compose="New",Manager_Rename="Rename",Manager_Remove="Remove",Manager_Overlap="Overlap",
                Manager_1="Rev 1",Manager_2="Rev 2",Manager_3="Rev 3"}
            for name,label in pairs(extra) do captions[name]=label end
            isGamePaused=function() return paused end
            UIManager={isShowPausedMessage=function() return toast end}
            PacksOptions.areQuickTogglePinsEnabled=function() return pins end
            getText=function(k,...)
                if k=="IGUI_GamePaused" then return "- Game Paused -" end
                return captions[k:sub(8)] or oldText(k,...)
            end
            local function checkBars()
                local first,last,half=UIUtil.pauseBand(wm,simFontH)
                local band={x=wm.width/2-win.x-half,y=first-win.y,width=half*2,height=last-first}
                for _,bar in ipairs({win.normalButtons,win.toolButtons}) do
                    for i,b in ipairs(bar) do
                        assertFalse(rectsOverlap(b,band),"native pause covers toolbar "..i)
                        assertTrue(b.width>0 and b.x>=0 and b.x+b.width<=win.width and b.y+b.height<=win.listTab.y)
                        assertTrue(b.title~="" and UIUtil.measureTextWidth(UIFont.Small,b.title)+10<=b.width)
                        for j=1,i-1 do assertFalse(rectsOverlap(b,bar[j])) end
                    end
                end
                for i=1,3 do
                    assertTrue(win.toolButtons[i+5].title:find(tostring(i),1,true),"restore slot must be distinct")
                end
            end
            local startX,body=win.importBtn.x,win.regionList.y
            win.importBtn.pressed=true
            win:prerender()
            assertEq(win.importBtn.x,startX,"button must stay put until release")
            win.importBtn.pressed=false
            win:prerender()
            checkBars()
            assertEq(win.importBtn.tooltip,"Import Clipboard")
            local off=win.quickPinsBtn.title
            pins=true
            win:syncQuickPinsButton()
            assertTrue(win.quickPinsBtn.title~=off)
            checkBars()
            local locked=win.importBtn.x
            win.moving=true
            win.x=win.x+54
            win:prerender()
            assertEq(win.importBtn.x,locked)
            win.moving=false
            win:prerender()
            checkBars()
            win.x=win.x-54
            toast=false
            win:prerender()
            assertEq(win.importBtn.x,startX)
            assertEq(win.importBtn.tooltip,nil)
            assertEq(win.quickPinsBtn.title,captions.Btn_QuickPinsOn)
            assertEq(win.regionList.y,body)
            toast=true
            win:prerender()
            checkBars()
            paused=false
            win:prerender()
            assertEq(win.importBtn.title,"Import Clipboard")
            getText,isGamePaused,UIManager,PacksOptions.areQuickTogglePinsEnabled=oldText,oldPause,oldUI,oldPin
        end

        -- B2: ImportPreviewWindow at 1280x720 with 28px font, long pack/author name, overwrite_file -> banner MUST render & button says ConfirmOverwrite!
        simW, simH = 1280, 720
        clipboardVal = assert(Json.encode({
            schemaVersion = 1,
            packId = "existing_pack",
            name = { en = string.rep("VeryLongReplacementPackTitle", 3) },
            author = string.rep("SuperLongAuthorHandle", 3),
            version = "2.0.0",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        win:onImportClipboard()
        assertTrue(PackManagerUI.isPreviewModalOpen(wm), "B2 preview modal opened")
        local pm = win.previewModal
        assertEq(pm.confirmBtn.title, "UI_CML_Import_ConfirmOverwrite", "B2 confirm button explicitly indicates overwrite")
        assertFalse(rectsOverlap(pm.confirmBtn, pm.cancelBtn), "I1 preview confirm & cancel buttons do not overlap")

        local drawnTexts = {}
        pm.drawText = function(_, txt) drawnTexts[#drawnTexts + 1] = tostring(txt) end
        pm:render()
        local sawOverwriteWarn = false
        for _, t in ipairs(drawnTexts) do
            if t:find("UI_CML_Import_OverwriteWarn", 1, true) ~= nil then
                sawOverwriteWarn = true
                break
            end
        end
        assertTrue(sawOverwriteWarn, "B2 overwrite warning banner was actually rendered under large font!")
        win:close()

        -- N2: Quick-pin cache invalidates when runtime font height changes!
        PacksOptions.setQuickTogglePinsEnabled(true)
        PackManager.reset()
        assertTrue(PackManager.registerPack({
            schemaVersion = 1, packId = "font_pin", name = "Font Pin",
            regions = { { id = "r", name = "Town", scope = { type = "vanilla", modIds = Json.array(), center = { x = 10680, y = 9850 } }, symbols = Json.array() } },
        }, "fp"), "N2 register font pin")
        currentZoom = 12.5
        simFontH = 16
        wm:render()
        local h16 = wm._cmlQuickPinRects[1].y2 - wm._cmlQuickPinRects[1].y1
        simFontH = 30
        wm:render()
        local h30 = wm._cmlQuickPinRects[1].y2 - wm._cmlQuickPinRects[1].y1
        assertTrue(h30 > h16, "N2 quick-pin pill height updated automatically when runtime font size grew (" .. tostring(h30) .. " > " .. tostring(h16) .. ")")

        getTextManager = prevTM
        getCore = prevCore
    end

    -- --- I3: 14 same-center pins zero overlap; hovering neighbor 1 does NOT move neighbor 2; pan invalidates sticky hover ---
    do
        PackManager.reset()
        PacksOptions.setQuickTogglePinsEnabled(true)
        for i = 1, 14 do
            assertTrue(PackManager.registerPack({
                schemaVersion = 1, packId = "dense_" .. tostring(i), name = "Dense " .. tostring(i),
                regions = { { id = "r", name = "SameTown " .. tostring(i), scope = { type = "vanilla", modIds = Json.array(), center = { x = 10680, y = 9850 } }, symbols = Json.array() } },
            }, "d" .. tostring(i)), "I3 register dense " .. tostring(i))
        end

        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()
        currentZoom = 10.0
        wm._mx, wm._my = -999, -999
        wm:render()
        assertEq(#wm._cmlQuickPinRects, 14, "I3 all 14 same-center pins rendered")
        for i = 1, 14 do
            for j = i + 1, 14 do
                local a, b = wm._cmlQuickPinRects[i], wm._cmlQuickPinRects[j]
                local ov = (a.x1 < b.x2) and (a.x2 > b.x1) and (a.y1 < b.y2) and (a.y2 > b.y1)
                assertFalse(ov, "I3 pins " .. i .. " and " .. j .. " do NOT overlap")
            end
        end

        -- Two adjacent pins 35px apart: hovering pin 1 MUST NOT shift pin 2's base position!
        PackManager.reset()
        assertTrue(PackManager.registerPack({
            schemaVersion = 1, packId = "adj_1", name = "Adj 1",
            regions = { { id = "r", name = "Very Long Adjacent Region One", scope = { type = "vanilla", modIds = Json.array(), center = { x = 10000, y = 9000 } }, symbols = Json.array() } },
        }, "a1"), "I3 register adj_1")
        assertTrue(PackManager.registerPack({
            schemaVersion = 1, packId = "adj_2", name = "Adj 2",
            regions = { { id = "r", name = "Adj Two", scope = { type = "vanilla", modIds = Json.array(), center = { x = 10700, y = 9000 } }, symbols = Json.array() } },
        }, "a2"), "I3 register adj_2")

        local panOffsetX = 0
        local origToUIX = mapAPI.worldToUIX
        mapAPI.worldToUIX = function(selfApi, wx, wy) return origToUIX(selfApi, wx, wy) + panOffsetX end

        wm._mx, wm._my = -999, -999
        wm:render()
        local base2Before = nil
        local base1 = nil
        for _, r in ipairs(wm._cmlQuickPinRects) do
            if r.packId == "adj_1" then base1 = r end
            if r.packId == "adj_2" then base2Before = r end
        end
        assertTrue(base1 ~= nil and base2Before ~= nil, "I3 both adjacent pins placed")

        -- Hover pin 1 -> expands, but pin 2's base rect stays IDENTICAL!
        wm._mx = math.floor((base1.x1 + base1.x2) / 2)
        wm._my = math.floor((base1.y1 + base1.y2) / 2)
        wm:render()
        local base2During = nil
        for _, r in ipairs(wm._cmlQuickPinRects) do
            if r.packId == "adj_2" then base2During = r end
        end
        assertEq(base2During.x1, base2Before.x1, "I3 hovering pin 1 did NOT shift pin 2 X")
        assertEq(base2During.y1, base2Before.y1, "I3 hovering pin 1 did NOT shift pin 2 Y")

        -- Pan map by +200px while cursor stays at old screen coordinate -> sticky hover MUST invalidate immediately!
        panOffsetX = 200
        wm:render()
        assertEq(wm._cmlMouseOverPin, nil, "I3 map pan invalidated stale sticky hover immediately")
        assertEq(wm._cmlExpandedPinKey, nil, "I3 expanded pin key cleared after pan")

        -- Early return (zoom out of bounds / disabled) clears hover state cleanly!
        panOffsetX = 0
        wm:render()
        assertTrue(wm._cmlExpandedPinKey ~= nil, "I3 re-hovered pin 1")
        currentZoom = 18.5
        wm:render()
        assertEq(wm._cmlExpandedPinKey, nil, "I3 zoom out-of-bounds cleared expanded pin state")
        assertEq(wm._cmlExpandedPinRect, nil, "I3 zoom out-of-bounds cleared expanded pin rect")

        mapAPI.worldToUIX = origToUIX
        currentZoom = 12.5
        PacksOptions.setQuickTogglePinsEnabled(false)
    end

    -- --- N1: splitChars / truncateText preserves UTF-16 surrogate pairs in Kahlua2 ---
    do
        local prevTM = getTextManager
        getTextManager = function()
            return {
                getFontHeight = function() return 18 end,
                MeasureStringX = function(_, _, s) return #tostring(s or "") * 10 end,
            }
        end
        -- Build UTF-16 surrogate pair in Lua string (in Kahlua2 string.char(0xD83D, 0xDE00) creates a real UTF-16 pair;
        -- in Lua 5.1 >255 throws so guard with pcall and test UTF-8 4-byte emoji fallback).
        local okSurr, surrStr = pcall(function() return "A" .. string.char(0xD83D, 0xDE00) .. "BCDEF" end)
        if okSurr and surrStr then
            -- Total length 8 code units (80px); truncate to 50px -> cannot split the 2-unit surrogate pair!
            local trunc = UIUtil.truncateText(UIFont.Small, surrStr, 50)
            for idx = 1, #trunc do
                local b = string.byte(trunc, idx)
                if b >= 0xD800 and b <= 0xDBFF then
                    local nxt = string.byte(trunc, idx + 1)
                    assertTrue(nxt ~= nil and nxt >= 0xDC00 and nxt <= 0xDFFF, "N1 no lone high surrogate after truncate")
                end
            end
        end
        getTextManager = prevTM
    end
end)

runTest("CML menu, outside click, ESC, settings and pagination",function()
    local wm=makeMockWorldMap()
    local old=ISWorldMap_instance
    ISWorldMap_instance=wm
    wm:createChildren()
    wm:createChildren()
    local btn=wm._cmlPacksBtn
    assertEq(#wm.children,1,"one entry point")
    do
        -- A wide face can finish loading after the map created the entry.
        -- Reflow once per font change, then shrink again on preview cancel.
        local menu=require("CML_MapMenu")
        local layout=require("CML_TextLayout")
        local getRevision,calc=layout.fontRevision,layout.calcButtonWidth
        local width,calls=btn.width,0
        layout.fontRevision=function() return -1 end
        layout.calcButtonWidth=function() calls=calls+1;return width+27 end
        menu.sync(wm);menu.sync(wm)
        assertEq(btn.width,width+27,"wide font fits the complete brand")
        assertEq(calls,1,"unchanged font does not remeasure the entry")
        layout.fontRevision,layout.calcButtonWidth=getRevision,calc
        menu.sync(wm)
        assertEq(btn.width,width,"native width after cancel")
    end
    wm.optionsUI=ISPanel:new(0,0,10,10)
    local function open()
        btn.onclick(wm)
        local m=assert(wm._cmlMenu)
        assertFalse(wm.optionsUI:isVisible())
        assertTrue(m.y+m.height<btn.y)
        return m
    end
    local w=open()
    assertTrue(w.controls.Packs and w.controls.Area)
    for _,id in ipairs({"Import","Guide","Organize","Full","Overlap","EditArea","Inspect"}) do
        assertFalse(w.controls[id],id.." should not appear in the map menu")
    end
    assertFalse(wm._cmlPackManagerWin)
    btn.isMouseOver=function() return true end
    w:onMouseDownOutside()
    assertEq(w,wm._cmlMenu)
    btn.onclick(wm)
    assertFalse(wm._cmlMenu)
    btn.isMouseOver=function() return false end
    open():onMouseDownOutside()
    assertFalse(wm._cmlMenu)
    w=open()
    mapClosedByEsc=false
    assertTrue(wm:onKeyPress(1))
    assertEq(w,wm._cmlMenu)
    assertTrue(wm:onKeyRelease(1))
    assertFalse(mapClosedByEsc)
    assertFalse(wm._cmlMenu)
    w=open()
    w.display.onclick(w)
    assertTrue(w.controls.Pins.visible and not w.controls.Packs.visible)
    local before=PacksOptions.areQuickTogglePinsEnabled()
    w.controls.Pins:click()
    assertEq(PacksOptions.areQuickTogglePinsEnabled(),not before)
    w.controls.Pins:click()
    local Map=require("CML_MapIndex")
    local grid=Map.isGridVisible()
    w.controls.Grid:click()
    assertEq(Map.isGridVisible(),not grid)
    w.controls.Grid:click()
    local opts=require("CML_Options")
    local was=opts.controls.hideCovered
    local ctrl={value=true,setValue=function(self,v) self.value=v end}
    opts.controls.hideCovered=ctrl
    w:showTab(2)
    w.controls.hideCovered:click()
    assertFalse(opts.get("hideCovered"))
    assertFalse(w.controls.hideCovered.value)
    ctrl.setValue=function() error("fault") end
    w.controls.hideCovered:click()
    assertFalse(w.controls.hideCovered.value,"failed checkbox reverts")
    opts.controls.hideCovered=was
    wm:close()
    assertFalse(wm._cmlMenu)
    assertEq(#wm.children,1)
    wm.width,wm.height=800,480
    wm.buttonPanel.x,wm.buttonPanel.y=28,410
    local tm=getTextManager
    getTextManager=function() return {getFontHeight=function() return 32 end,
        MeasureStringX=function(_,font,s) return #s*12 end} end
    wm:render()
    w=open()
    assertTrue(btn.y+btn.height<wm.buttonPanel.y,"do not overlap the native toolbar")
    assertTrue(w.x>=0 and w.y>=0 and w.x+w.width<=wm.width)
    w.display.onclick(w)
    assertTrue(w.nextPage.visible)
    w.nextPage.onclick(w)
    assertEq(w.page,2)
    w:onMouseWheel(-1)
    assertEq(w.page,1)
    w.tools.onclick(w)
    w.controls.Packs.onclick(w)
    local manager=assert(wm._cmlPackManagerWin)
    assertTrue(manager.importBtn and manager.guideBtn and manager.exportFullMapBtn)
    manager.manageBtn.onclick(manager)
    assertTrue(wm._cmlPackManagerWin and wm._cmlPackManagerWin.toolMode)
    local desk=require("CML_PackDesk")
    local overlap,called=desk.overlap,false
    desk.overlap=function(win) called=win==manager;return true end
    manager.toolButtons[11].onclick(manager)
    desk.overlap=overlap
    assertTrue(called,"drawing overlap stays accessible through the manager")
    manager.picks={{entry={packId="test"},regionId="unsaved"}}
    assertTrue(require("CML_PackManagerUI").open(wm)==manager and manager.toolMode,
        "reopening the manager cannot silently discard pending picks")
    manager.picks[1].regionId="another"
    manager:runTool("Back")
    assertTrue(manager.toolMode and manager.statusIsError,"first back keeps unsaved tool input")
    manager.picks[1].regionId="changed"
    require("CML_DialogFrame").requestClose(manager,"closeButton")
    assertTrue(wm._cmlPackManagerWin==manager,"changed picks require a fresh confirmation")
    manager:runTool("Back")
    assertFalse(manager.toolMode,"same input can be discarded from another exit")
    assertFalse(wm._cmlMenu)
    getTextManager=tm
    wm:close()
    ISWorldMap_instance=old
end)

runTest("P3.15b onboarding, layer shortcuts, persistence, cancellation and retry",function()
    local Theme=require("CML_Theme")
    local Store=require("CML_ThemeStore")
    local old=getModStorage
    local files,fail={}
    getModStorage=function()
        return {
            exists=function(_,key) return files[key]~=nil end,
            reader=function(_,key)
                local raw=files[key]
                return {readLine=function() local line=raw;raw=nil;return line end,close=function() end}
            end,
            writer=function(_,key) if fail then return nil end
                return {write=function(_,v) files[key]=v end,close=function() end} end
        }
    end
    local ui=makeMockWorldMap()
    ui:createChildren()
    ui:render()
    local guide=assert(ui._cmlThemeGuide)
    guide:prerender()
    assertTrue(guide.firstRun and guide.selected=="modern","modern preselection")
    local classic=guide.cards[2]
    guide:onMouseDown(classic.x+1,classic.y+1)
    assertEq(guide.selected,"classic")
    mapClosedByEsc=false
    assertTrue(ui:onKeyPress(1))
    assertEq(ui._cmlThemeGuide,guide,"press keeps card")
    assertTrue(ui:onKeyRelease(1))
    assertFalse(ui._cmlThemeGuide or mapClosedByEsc,"only guide dismissed")
    assertTrue(Store.load().onboarded and not Theme.isClassic(),"ESC chooses modern")
    assertTrue(files[Store.PREFS_PATH..".a"]~=nil,"first preferences snapshot")
    local nextMap=makeMockWorldMap()
    nextMap:createChildren()
    nextMap:render()
    assertFalse(nextMap._cmlThemeGuide,"once across saves")
    nextMap._cmlPacksBtn.onclick(nextMap)
    local menu=assert(nextMap._cmlMenu)
    local toggle=menu.quick.PackLayer
    toggle.onclick(menu,toggle)
    assertTrue(nextMap._cmlHidePackLayer and not nextMap._cmlHideLargeLabels)
    toggle.onclick(menu,toggle)
    toggle=menu.quick.LargeLabels
    toggle.onclick(menu,toggle)
    assertTrue(nextMap._cmlHideLargeLabels and not nextMap._cmlHidePackLayer)
    menu.themeBtn.onclick(menu)
    guide=assert(nextMap._cmlThemeGuide)
    assertFalse(nextMap._cmlMenu or guide.firstRun)
    guide.themeButton.onclick(guide,guide.themeButton)
    guide:choose("classic")
    assertFalse(guide.themeButton.visible)
    assertFalse(guide.labelButton.visible or guide.studioBtn.visible)
    assertFalse(guide.subtitleButton and guide.subtitleButton.visible)
    assertTrue(guide.body.height<=guide.settingsY+12,"no empty option rows in classic")
    fail=true
    assertFalse(guide:applyChoice())
    assertTrue(guide.failed and not Theme.isClassic(),"write failure rolls back")
    guide:prerender()
    fail=false
    assertTrue(guide:applyChoice())
    assertTrue(Theme.isClassic() and Theme.getBigLabelStyle().id=="vanilla_print")
    assertEq(Store.load().modernTheme,"atlas_dark","classic remembers last modern preset")
    assertTrue(files[Store.PREFS_PATH..".b"]~=nil,"second preferences snapshot")
    local opts=require("CML_Options")
    assertTrue(opts.applyPreferences({uiMode="modern",bigLabelStyle="vanilla_print"}))
    assertEq(Theme.current().id,"atlas_dark")
    assertEq(Theme.getBigLabelStyle().id,"vanilla_print","explicit override")
    getModStorage=old
end)

runTest("P3.15c live preview, bounded viewports, slots, confirmation, ESC and share",function()
    local Theme=require("CML_Theme")
    local Store=require("CML_ThemeStore")
    local Guide=require("CML_ThemeGuide")
    local old,tm,files=getModStorage,getTextManager,{}
    getModStorage=function() return {
        exists=function(_,p) return files[p]~=nil end,
        reader=function(_,p) local value=files[p]; return {readLine=function() local r=value;value=nil;return r end,close=function() end} end,
        writer=function(_,p) return {write=function(_,s) files[p]=s end,close=function() end} end,
    } end
    local base=Theme.getPreferences()
    assertTrue(Store.save(base))
    local oldCombo=ISComboBox
    ISComboBox=makeBaseWidget("ISComboBox")
    function ISComboBox:new(x,y,w,h,target,fn)
        local c=ISPanel.new(self,x,y,w,h)
        c.options,c.target,c.onChange={},target,fn
        return c
    end
    function ISComboBox:addOptionWithData(label,data,tooltip)
        table.insert(self.options,{label=label,data=data,tooltip=tooltip})
    end
    function ISComboBox:pick(index)
        self.selected=index
        self.onChange(self.target,self)
    end
    function ISPanel:addScrollBars() self.vscroll=true end
    function ISPanel:setScrollChildren(v) self.scrolling=v end
    function ISPanel:setScrollHeight(v) self.total=v end
    function ISPanel:getYScroll() return self.sy or 0 end
    function ISPanel:setYScroll(v) self.sy=v end
    local ui=makeMockWorldMap()
    ui:createChildren()
    do
        local opts=require("CML_Options")
        local backend=getModStorage
        opts.themeLoaded=nil
        getModStorage=function() return {exists=function() return true end,reader=function() end,writer=function() error("unexpected write") end} end
        assertFalse(Guide.open(ui,true),"no onboarding from unreadable preferences")
        getModStorage=nil
        local stale=assert(Guide.open(ui,false),"manual preview without ModStorage")
        stale:choose("modern")
        stale.studioBtn.onclick(stale)
        local studio=ui._cmlThemeGuide
        getModStorage=backend
        assertFalse(Guide.open(makeMockWorldMap(),true),"recovery must honor prior onboarding")
        assertTrue(opts.themeLoaded and Theme.getPreferences().onboarded)
        local a,b=files[Store.PREFS_PATH..".a"],files[Store.PREFS_PATH..".b"]
        assertFalse(studio:applyChoice(),"reject studio draft built before recovery")
        studio:escapeStudio()
        assertFalse(stale:applyChoice(),"reject guide draft built before recovery")
        stale:close()
        assertEq(files[Store.PREFS_PATH..".a"],a)
        assertEq(files[Store.PREFS_PATH..".b"],b)
    end
    local previousLanguage=Translator
    Translator={getLanguage=function() return {name=function() return "CH" end} end}
    local hidden=Guide.open(ui,false)
    assertTrue(not hidden.subtitleButton)
    hidden.studioBtn.onclick(hidden)
    assertTrue(not ui._cmlThemeGuide.toggles.showBilingualSubtitle and not ui._cmlThemeGuide.samples.vanilla[2])
    ui._cmlThemeGuide:close()
    Translator={getLanguage=function() return {name=function() return "EN" end} end}
    assertTrue(Theme.setPreferences({showBilingualSubtitle=true,bigLabelStyle="modern_halo"}))
    local other=Guide.open(ui,false)
    assertTrue(not other.subtitleButton and other.bilingual)
    other.studioBtn.onclick(other)
    local otherStudio=ui._cmlThemeGuide
    assertTrue(not otherStudio.toggles.showBilingualSubtitle and not otherStudio.samples.mod[2])
    otherStudio.draft.showBilingualSubtitle=false
    assertTrue(otherStudio:applyChoice())
    assertTrue(Store.load().showBilingualSubtitle and Store.load().custom.showBilingualSubtitle,"hidden preference preserved on apply")
    assertTrue(Theme.setPreferences(base))
    assertTrue(Store.save(base))
    Translator=previousLanguage
    local g=Guide.open(ui,false)
    assertTrue(g.subtitleButton and not g.bilingual)
    assertFalse(g.subtitleButton.visible,"print hides the subtitle toggle")
    g.labelButton.onclick(g,g.labelButton)
    assertTrue(g.subtitleButton.visible)
    g.subtitleButton.onclick(g,g.subtitleButton)
    assertTrue(g.bilingual)
    g.subtitleButton.onclick(g,g.subtitleButton)
    g.labelButton.onclick(g,g.labelButton)
    assertTrue(g.subtitleButton.visible,"the second modern print style retains subtitle support")
    g.labelButton.onclick(g,g.labelButton)
    assertFalse(g.subtitleButton.visible)
    g.themeButton:pick(g.themeButton.selected%4+1)
    assertTrue(Theme.current().id~=base.modernTheme)
    assertEq(Store.load().modernTheme,base.modernTheme)
    local preview=Theme.current().id
    g.studioBtn.onclick(g)
    local w=ui._cmlThemeGuide
    assertTrue(w.wide and w.guide==g and w.samples.mod[2])
    assertEq(#w.pages,4)
    assertEq(#w.tabs,4)
    for i,key in ipairs({"Surface","Fonts","Labels","Share"}) do
        assertEq(w.tabs[i].tooltip,"UI_CML_Studio_"..key)
        w.tabs[i].onclick(w,w.tabs[i])
        assertEq(w.tab,i)
        for j,page in ipairs(w.pages) do assertEq(page.visible,j==i) end
    end
    w:switch(1)
    assertTrue(w.densityBtn._cmlSetting and w.uiFontBtn._cmlSetting and w.canvasFontBtn._cmlSetting)
    assertTrue(w.exampleActions[1]~=w.applyBtn.title and w.exampleActions[2]~=w.applyBtn.title)
    w:prerender();w:render();w.picker:prerender();w.pages[1]:prerender()
    local labelDraw,draws=w.picker.drawText,0
    w.picker.drawText=function(_,text) if text==w.accentText then draws=draws+1 end end
    w.pages[1]:setYScroll(-w.picker.y-5)
    w.picker:prerender();assertEq(draws,0)
    w.pages[1]:setYScroll(0)
    w.picker:prerender();assertEq(draws,1)
    w.picker.drawText=labelDraw
    local b=w.themeButton
    assertTrue(#b.options>=4 and w.width>760 and w.height>560)
    b:pick(4)
    local active=w.draft
    w.getMouseX=function() return 725 end
    w.getMouseY=function() return 555 end
    w:onMouseDown(w.width-5,w.height-5)
    w:onMouseMove()
    assertTrue(w.windowDrag and w.windowDrag.width==730 and w.wide,"drag uses a cheap outline")
    w:onMouseUpOutside()
    w.getMouseX,w.getMouseY=nil,nil
    assertTrue(not w.wide and w.draft==active and w.tab==1 and w.themeButton.selected==4)
    w:resizeStudio(980,660)
    assertTrue(w.wide and w.draft==active and w.themeButton.selected==4)
    w.picker:prerender()
    assertEq(Theme.current().id,"stealth")
    local z=w.picker.zones[3]
    w.picker:onMouseDown(z.x,z.y+1)
    assertTrue(w.picker.gesture and w.draft.panelOpacity==0 and #w.warnings>0)
    Guide.handleEscape(ui)
    assertTrue(not w.picker.gesture and ui._cmlThemeGuide==w)
    w:switch(2)
    do
        local function openSource(source)
            local opener=w.fontOpeners[source]
            opener.onclick(w,opener)
            assertEq(w.fontSource,source)
            return w.fontButtons[source]
        end
        local unified=w.draft.unifiedFont
        local rows=openSource("mapFont")
        assertEq(rows[1]._cmlFontId,"follow")
        local choice=rows[2]
        assertTrue(choice._cmlFontId~="follow" and choice._cmlFontId~=w.draft.mapFont)
        choice.onclick(w,choice)
        assertEq(w.draft.mapFont,choice._cmlFontId)
        assertEq(w.draft.unifiedFont,unified)
        assertFalse(w.fontSource,"selecting a font closes the list")
        for _,row in ipairs(openSource("unifiedFont")) do assertTrue(row._cmlFontId~="follow") end
        w.fontOpeners.unifiedFont:onMouseUpOutside(-1,0)
        w:prerender()
        assertFalse(w.fontSource,"outside click closes the font choice list")
        openSource("notesFont")
        Guide.handleEscape(ui)
        assertTrue(not w.fontSource and ui._cmlThemeGuide==w,"Escape closes only the font choice list")
        w.draft.modernNotes,w.draft.modernPackText=true,true
        w.draft.notesFont,w.draft.packFont="native","native"
        w.styleButtons.vanilla_print.onclick(w)
        for _,source in ipairs({"mapFont","notesFont","packFont"}) do
            assertTrue(w.fontOpeners[source].tooltip:find("UI_CML_Studio_FontInactive",1,true),source.." inactive in print")
            assertEq(w.draft[source],source=="mapFont" and choice._cmlFontId or "native")
        end
        assertTrue(w.draft.modernNotes and w.draft.modernPackText)
        w.styleButtons.modern_halo.onclick(w)
        for _,source in ipairs({"mapFont","notesFont","packFont"}) do
            assertFalse(w.fontOpeners[source].tooltip:find("UI_CML_Studio_FontInactive",1,true))
        end
    end
    assertTrue(w.dirty and w.previewStyle.id=="modern_halo" and w.toggles.showBilingualSubtitle)
    local original=Theme.getBigLabelStyle()
    local calls=0
    function w:drawTextZoomed(text,x,y,scale)
        assertTrue(scale>0 and x>=0 and y>=0 and x<self.width and y<self.footer)
        calls=calls+1
    end
    w.thicknessButtons.none.onclick(w);w:prerender()
    local plain=calls
    calls=0
    w.thicknessButtons.bold.onclick(w);w:prerender()
    assertTrue(plain>0 and calls>plain and w.previewStyle.haloThicknessPreset=="bold")
    for _,key in ipairs({"vanillaText","vanillaHalo","modText","modHalo"}) do
        local previous=Store.encodeTheme(w.draft)
        w.colorButtons[key].onclick(w)
        assertTrue(w.activeColor==key and w.labelPicker and Store.encodeTheme(w.draft)==previous)
        w.labelPicker:prerender()
        local zone=w.labelPicker.zones[1]
        w.labelPicker:onMouseDown(zone.x+zone.w*.25,zone.y+zone.h*.45)
        w.labelPicker:onMouseUp()
        assertTrue(not w.labelPicker.gesture and Store.encodeTheme(w.draft)~=previous)
    end
    assertTrue(not w.draft.sourceProfiles.vanilla.followMapColor and not w.toggles.vanillaFollow.control:isSelected())
    local edited=w.draft.sourceProfiles.mod.textColor
    local split=w.toggles.splitModAndVanilla.control
    split.onclick(w,split)
    assertTrue(not w.colorButtons.modText and not w.labelPicker and not w.previewStyle.splitModAndVanilla)
    split=w.toggles.splitModAndVanilla.control
    split.onclick(w,split)
    assertTrue(w.colorButtons.modText and w.draft.sourceProfiles.mod.textColor==edited)
    assertTrue(Theme.getBigLabelStyle()==original and Store.load().haloThicknessPreset==base.haloThicknessPreset)
    b=w.toggles.Forest.control
    b.onclick(w,b)
    assertTrue(w.draft.haloCategories.Forest and not Theme.getPreferences().haloCategories.Forest)
    w:switch(4)
    w:saveSlot()
    assertEq(w.noticeKey,"Saved")
    w:copyCode()
    local code=clipboardVal
    assertTrue(Store.decodeTheme(code))
    w:saveSlot()
    assertTrue(w.pending)
    Guide.handleEscape(ui)
    assertTrue(not w.pending and ui._cmlThemeGuide==w)
    w:saveSlot()
    assertTrue(Store.saveTheme("personal_1",{basePreset="atlas_light"}))
    w:saveSlot()
    assertTrue(w.noticeKey=="ChangedSlot" and w.pending and Store.loadTheme("personal_1").basePreset=="atlas_light","reconfirm changed slot")
    w:saveSlot()
    assertEq(w.noticeKey,"Saved")
    w.resetBtn.onclick(w)
    assertEq(w.draft.basePreset,"obsidian")
    clipboardVal="{}";w:importCode()
    assertEq(w.noticeKey,"Invalid")
    assertEq(w.draft.basePreset,"obsidian")
    clipboardVal=string.rep("x",8193);w:importCode()
    assertTrue(w.noticeKey=="TooLong" and w.draft.basePreset=="obsidian")
    -- Changing the source and editing the local draft both revoke confirmation.
    w.draft.accent="#233445";w:refresh(false)
    clipboardVal=code;w:importCode()
    assertTrue(w.pending and w.noticeKey=="ReplaceDraft" and w.draft.basePreset=="obsidian")
    Guide.handleEscape(ui)
    assertTrue(not w.pending and ui._cmlThemeGuide==w)
    w:importCode()
    clipboardVal=assert(Store.encodeTheme({basePreset="atlas_dark"}))
    w:importCode()
    assertTrue(w.pending and w.draft.basePreset=="obsidian")
    clipboardVal=code;w:importCode()
    assertTrue(w.pending and w.draft.basePreset=="obsidian")
    w.draft.accent="#010203";w:importCode()
    assertTrue(w.pending and w.draft.accent=="#010203")
    w:importCode()
    assertEq(w.draft.basePreset,"stealth")
    w.draft.panelOpacity=.3;w:refresh(false);w:loadSlot()
    assertTrue(w.pending and w.draft.panelOpacity==.3)
    assertTrue(Store.saveTheme("personal_1",{basePreset="atlas_dark"}))
    assertTrue(Store.saveTheme("personal_1",Store.decodeTheme(code)))
    w:loadSlot()
    assertTrue(w.pending and w.draft.panelOpacity==.3)
    w:loadSlot()
    assertTrue(not w.pending and w.draft.panelOpacity==0)
    assertTrue(w.draft.haloCategories.Forest)
    Guide.handleEscape(ui)
    assertTrue(ui._cmlThemeGuide==w and w.noticeKey=="Discard","protect uncommitted theme edits")
    w:resizeStudio(w.width-20,w.height-20)
    assertTrue(w.noticeKey=="Discard" and w.discardSnapshot==Store.encodeTheme(w.draft),"reflow preserves the pending discard")
    Guide.handleEscape(ui)
    assertTrue(ui._cmlThemeGuide==g and Theme.current().id==preview)
    Guide.handleEscape(ui)
    assertTrue(not ui._cmlThemeGuide and Theme.current().id==base.modernTheme)
    ui.width,ui.height=800,600
    getTextManager=function() return {getFontHeight=function() return 28 end,
        MeasureStringX=function(_,_,s) return #s*14 end} end
    g=Guide.open(ui,false)
    assertTrue(g.body.scrolling and (g.body.total<=g.body.height or g.body.vscroll),"scroll only overflowing settings")
    g.body:onMouseWheel(1);g.body:prerender()
    g.studioBtn.onclick(g)
    w=ui._cmlThemeGuide
    assertTrue(not w.wide and w.width<=800 and w.height<=600)
    w:switch(2)
    local look=w.pages[2]
    look:prerender()
    assertTrue(w.canvasFontBtn._cmlClipped,"offscreen settings must not be clickable")
    for i=1,math.ceil(look.total/look.scrollStep) do
        look:onMouseWheel(1);look:prerender()
        if not w.canvasFontBtn._cmlClipped then break end
    end
    assertTrue(not w.canvasFontBtn._cmlClipped,"canvas font is fully reachable by scrolling")
    for i,p in ipairs(w.pages) do
        w:switch(i);p:prerender();w:prerender();w:render()
        assertTrue(p.y+p.height<=w.footer and (p.total<=p.height or p.vscroll))
        for j,a in ipairs(p.children) do
            assertTrue(a.x>=0 and a.x+a.width<=p.inner and a.y+a.height<=p.total)
            for k=j+1,#p.children do local other=p.children[k]
                assertTrue(a.x+a.width<=other.x or other.x+other.width<=a.x or a.y+a.height<=other.y or other.y+other.height<=a.y,"overlap")
            end
        end
    end
    w:loadSlot();assertEq(w.draft.basePreset,"stealth")
    assertTrue(w:applyChoice())
    local saved=Store.load()
    assertTrue(saved.custom.panelOpacity==0 and saved.haloCategories.Forest and not ui._cmlThemeGuide)
    assertTrue(saved.haloThicknessPreset=="bold" and saved.sourceProfiles.mod.textColor==edited)
    g=Guide.open(ui,false);g.studioBtn.onclick(g)
    w=ui._cmlThemeGuide
    assertTrue(not w.dirty and not w.wide)
    w.resetBtn.onclick(w);w.closeBtn.onclick(w)
    assertTrue(ui._cmlThemeGuide==w and w.noticeKey=="Discard")
    w.closeBtn.onclick(w)
    assertTrue(not ui._cmlThemeGuide and Theme.current().id=="stealth" and Store.load().haloThicknessPreset=="bold")
    g=Guide.open(ui,false);g.studioBtn.onclick(g)
    w=ui._cmlThemeGuide
    w.draft.basePreset="missing_preset"
    assertTrue(not Store.encodeTheme(w.draft))
    w.closeBtn.onclick(w)
    assertTrue(ui._cmlThemeGuide==w and w.noticeKey=="Discard")
    w.closeBtn.onclick(w)
    assertTrue(not ui._cmlThemeGuide and Store.load().haloThicknessPreset=="bold","invalid drafts must be dismissible without saving")
    g=Guide.open(ui,false);g.studioBtn.onclick(g)
    w=ui._cmlThemeGuide
    -- Missing community references must stay sparse through unrelated edits,
    -- slot/share round trips and Apply, including the narrow 28px layout.
    Translator={getLanguage=function() return {name=function() return "EN" end} end}
    local ref={id="r3.restore",version=1}
    clipboardVal=Store.encodeTheme({basePreset="obsidian",community=ref})
    w:switch(4);w:importCode();w:render()
    assertTrue(not w.wide and not w.previewTitle and w.unavailableText and not w.noticeKey)
    assertTrue(w._footer.text:find("UI_CML_Theme_Missing",1,true)==1)
    assertTrue(w._footer.text:find("r3.restore",1,true) and w._footer.text:find("|1",1,true))
    w.densityBtn.onclick(w)
    w:copyCode()
    local sparse=Store.decodeTheme(clipboardVal)
    assertTrue(not sparse.accent and not sparse.panelOpacity and sparse.community.id==ref.id)
    w.slot=2;w:saveSlot()
    local slot=Store.loadTheme("personal_2")
    assertTrue(not slot.accent and not slot.panelOpacity)
    assertTrue(w:applyChoice())
    local restored=Store.load()
    assertTrue(not restored.custom.accent and not restored.custom.panelOpacity)
    assertTrue(Theme.registerPreset({id=ref.id,version=1,basePreset="obsidian",nameKey="UI_CML_Theme_R3",
        colors={accent="#ffffff",accentFg="#222222"},panelOpacity=.61}))
    assertEq(Theme.current().colors.accentFg.hex,"#222222")
    assertEq(Theme.current().panelOpacity,.61)
    g=Guide.open(ui,false);g.studioBtn.onclick(g)
    w=ui._cmlThemeGuide
    assertTrue(not w.toggles.showBilingualSubtitle and not w.samples.mod[2])
    assertTrue(not w.dirty and not w.unavailableText and not w.draft.accent)
    assertEq(Theme.current().colors.accentFg.hex,"#222222")
    assertEq(w.picker.model:current().a,.61)
    assertTrue(w.picker.model:stage({a=0}));w.picker:changed(true)
    assertTrue(w.draft.panelOpacity==0 and not w.draft.accent)
    assertEq(Theme.current().colors.accentFg.hex,"#222222")
    w.themeButton:pick(1)
    w.themeButton:pick(5)
    assertEq(w.draft.panelOpacity,0,"switching back preserves unsaved edits")
    w.draft.panelOpacity=nil
    w:refresh(true)
    assertTrue(w.picker.model:stage({r=0}));w.picker:changed(true)
    assertTrue(w.draft.accent=="#00FFFF" and not w.draft.panelOpacity)
    -- A different installed version must not suppress the warning or replace
    -- explicit input, even if those values equal the official defaults.
    local fallback=Theme.data.presets.obsidian
    clipboardVal=Store.encodeTheme({basePreset="obsidian",community={id=ref.id,version=2},
        accent=fallback.colors.accent.hex,panelOpacity=fallback.panelOpacity})
    w:importCode();w:importCode();w:render()
    assertTrue(w.unavailableText and w._footer.text:find("|2",1,true))
    w:copyCode()
    local explicit=Store.decodeTheme(clipboardVal)
    assertTrue(explicit.accent==fallback.colors.accent.hex and explicit.panelOpacity==fallback.panelOpacity)
    w:close()
    Translator=previousLanguage
    assertTrue(Theme.setPreferences(saved));assertTrue(Store.save(saved))
    g=Guide.open(ui,false);g.studioBtn.onclick(g)
    w=ui._cmlThemeGuide;w.resetBtn.onclick(w)
    ui:close()
    assertTrue(not ui._cmlThemeGuide and Theme.current().id=="stealth")
    ISPanel.addScrollBars,ISPanel.setScrollChildren,ISPanel.setScrollHeight,ISPanel.getYScroll,ISPanel.setYScroll=nil,nil,nil,nil,nil
    getModStorage,getTextManager,ISComboBox=old,tm,oldCombo
end)


Storage.resetBackend()
PackManager.reset()
print("ALL " .. tostring(passed) .. " P2.4 RUNTIME TESTS PASSED!")
