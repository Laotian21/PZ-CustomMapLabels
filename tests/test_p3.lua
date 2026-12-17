-- End-to-end P3a + P3b + P3c runtime test suite (pure ASCII Lua source).
-- Verifies area selection geometry, read-only Java symbol extraction & zero-mutation invariant,
-- privacy/ownership filters, B42 91-icon attribution, scope auto-detection, pure JSON round-trip export,
-- interactive selection gesture lifecycle, isometric drawing, DebugTool right-click guard,
-- focused textbox ESC debounce, and frozen-snapshot local overwrite confirmation.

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
-- 1. Minimal B42 ISUI + WorldMap + Debug + Clipboard + MapSymbolDefinitions Mock
-- =========================================================================

UIFont = { Small = "Small", Medium = "Medium", Large = "Large" }
Keyboard = { KEY_ESCAPE = 1, KEY_BACK = 14, KEY_RETURN = 28, KEY_S = 31, KEY_C = 46, KEY_M = 50, KEY_SPACE = 57 }
KeybindId = { MAP = "MAP", TOGGLE_UI = "TOGGLE_UI" }
TextManager = {
    getFontHeight = function() return 16 end,
    MeasureStringX = function(_, _, s) return #(s or "") * 7 end,
}
Translator = { getLanguage = function() return { name = function() return "CN" end } end }
MainScreen = { instance = { inGame = true } }
Events = {
    OnGameBoot = { Add = function() end },
    OnGameStart = { Add = function() end },
    OnMainMenuEnter = { Add = function() end },
}
function getCore()
    return {
        getScreenWidth = function() return 1280 end,
        getScreenHeight = function() return 720 end,
        isKey = function(_, bindId, key)
            if bindId == KeybindId.MAP then return key == Keyboard.KEY_M end
            return false
        end,
    }
end
local MOCK_UI_LABELS = {
    UI_CML_Sel_ModeRect = "Rect",
    UI_CML_Sel_ModePen = "Pen",
    UI_CML_Sel_ModePan = "Pan",
    UI_CML_Sel_ClosePoly = "Close",
    UI_CML_Sel_Undo = "Undo",
    UI_CML_Sel_Clear = "Clear",
    UI_CML_Sel_Export = "Export...",
    UI_CML_Sel_Exit = "Exit",
}
function getText(k, ...) return MOCK_UI_LABELS[k] or k end
function getTextOrNull(k)
    if k == "MapLabel_Muldraugh" then return "Muldraugh_CN" end
    if k == "MapLabel_Ashenwood" then return "Ashenwood_CN" end
    return k
end

local mockClockMs = 1000
function getTimestampMs() return mockClockMs end

local mockIsDebug = false
function getDebug() return mockIsDebug end
local mockIsClient = false
function isClient() return mockIsClient end
function getAccessLevel() return "none" end

local shiftDown = false
local altDown = false
local spaceDown = false
function isShiftKeyDown() return shiftDown end
function isAltKeyDown() return altDown end
function isKeyDown(code)
    if code == Keyboard.KEY_SPACE then return spaceDown end
    return false
end

local mockActiveMods = { "ExtraMapSymbols", "AshenwoodmodNewB42" }
function getActivatedMods()
    return {
        size = function() return #mockActiveMods end,
        get = function(_, i) return mockActiveMods[i + 1] end,
    }
end
function getModInfoByID(id)
    if id == "ExtraMapSymbols" then
        return {
            getName = function() return "Extra Map Symbols" end,
            getWorkshopID = function() return "2701170568" end,
        }
    end
    if id == "CustomIconPackMod" then
        return {
            getName = function() return "Custom Icon Pack" end,
            getWorkshopID = function() return "3333333333" end,
        }
    end
    return nil
end

local clipboardVal = ""
Clipboard = {
    getClipboard = function() return clipboardVal end,
    setClipboard = function(s) clipboardVal = s end,
}

local definedIcons = {
    House = "media/ui/LootableMaps/map_house.png",
    Fuel = "media/ui/LootableMaps/map_fuel.png",
    ems_sniper = "media/ui/LootableMaps/extramapsymbols/ems_sniper.png",
    custom_vault = "media/ui/LootableMaps/CustomIconPackMod/vault.png",
    mystery_custom = "media/ui/LootableMaps/unknown_icon.png",
}
MapSymbolDefinitions = {
    getInstance = function()
        return {
            getSymbolById = function(_, id)
                local p = definedIcons[id]
                if not p then return nil end
                return { getTexturePath = function() return p end }
            end,
        }
    end,
}

local function makeWidgetBase(clsName)
    local cls = {}
    cls.__index = cls
    function cls:derive(name)
        local sub = {}
        setmetatable(sub, { __index = self })
        sub.__index = sub
        sub._type = name
        return sub
    end
    function cls:new(x, y, w, h)
        return setmetatable({
            x = x or 0, y = y or 0, width = w or 100, height = h or 30,
            visible = true, children = {}, enabled = true,
        }, self)
    end
    function cls:initialise() if self.createChildren then self:createChildren() end end
    function cls:instantiate() end
    function cls:createChildren() end
    function cls:addChild(c) table.insert(self.children, c) end
    function cls:removeChild(c)
        for i = #self.children, 1, -1 do
            if self.children[i] == c then table.remove(self.children, i) end
        end
    end
    function cls:addToUIManager() self.inUIManager = true end
    function cls:removeFromUIManager() self.inUIManager = false end
    function cls:bringToTop() self.broughtToTop = true end
    function cls:setVisible(v) self.visible = v == true end
    function cls:isVisible() return self.visible == true end
    function cls:setX(v) self.x = v end
    function cls:setY(v) self.y = v end
    function cls:setEnable(v) self.enabled = v == true end
    function cls:setTitle(t) self.title = t end
    function cls:setTooltip(t) self.tooltip = t end
    function cls:titleBarHeight() return 24 end
    function cls:render() end
    function cls:drawText() end
    function cls:drawRect() end
    function cls:drawRectBorder() end
    function cls:isMouseOver() return false end
    return cls
end

ISPanel = makeWidgetBase("ISPanel")
function ISPanel:prerender() end
function ISPanel:setStencilRect() end
function ISPanel:clearStencilRect() end
function ISPanel:addScrollBars() self._hasScrollBars = true end
function ISPanel:setScrollChildren(b) self._scrollChildren = b == true end
function ISPanel:setScrollHeight(h) self._scrollHeight = h end
function ISPanel:getYScroll() return self._yScroll or 0 end
function ISPanel:setYScroll(v) self._yScroll = v end

ISCollapsableWindow = makeWidgetBase("ISCollapsableWindow")
ISButton = makeWidgetBase("ISButton")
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
        target = target, onclick = onclick, visible = true, enabled = true, children = {},
    }, self)
    return o
end
ISScrollingListBox = makeWidgetBase("ISScrollingListBox")
function ISScrollingListBox:new(x, y, w, h)
    local o = makeWidgetBase("ISScrollingListBox").new(self, x, y, w, h)
    o.items = {}
    o.selected = 0
    return o
end
function ISScrollingListBox:clear() self.items = {}; self.selected = 0 end
function ISScrollingListBox:addItem(text, data) table.insert(self.items, { text = text, item = data }) end
function ISScrollingListBox:setOnMouseDownFunction(target, fn) self._onTarget = target; self._onFn = fn end

ISTextEntryBox = makeWidgetBase("ISTextEntryBox")
function ISTextEntryBox:new(title, x, y, w, h)
    local o = setmetatable({
        x = x, y = y, width = w, height = h, title = tostring(title or ""),
        visible = true, enabled = true, focused = false, unfocusCalls = 0, children = {},
    }, self)
    return o
end
function ISTextEntryBox:getText() return self.title end
function ISTextEntryBox:getInternalText() return self.title end
function ISTextEntryBox:setText(s)
    self.title = tostring(s or "")
    if self.onTextChange then self:onTextChange() end
end
function ISTextEntryBox:focus() self.focused = true end
function ISTextEntryBox:unfocus() self.focused = false; self.unfocusCalls = self.unfocusCalls + 1 end

local debugMenuOpened = false
ISContextMenu = {
    get = function()
        debugMenuOpened = true
        local m = { options = {}, submenus = {} }
        function m:addOption(t, tgt, fn) local o = { label = t, target = tgt, fn = fn }; table.insert(self.options, o); return o end
        function m:addSubMenu(opt, sub) self.submenus[opt.label] = sub end
        return m
    end,
    getNew = function()
        local s = { options = {} }
        function s:addOption(t, tgt, fn) local o = { label = t, target = tgt, fn = fn }; table.insert(self.options, o); return o end
        return s
    end,
}

local mapSymbols = {}
local createCopyCalled = 0
local outlineCalls = {}

local function makeSym(kind, x, y, extra)
    extra = extra or {}
    local s = {
        _kind = kind, _x = x, _y = y,
        _user = extra.user ~= false,
        _shared = extra.shared == true,
        _localAuthor = extra.localAuthor ~= false,
        _r = extra.r or 0.1, _g = extra.g or 0.2, _b = extra.b or 0.3, _a = extra.a or 1.0,
        _scale = extra.scale or 1.0, _rot = extra.rot or 0.0,
        _ax = extra.ax or 0.5, _ay = extra.ay or 0.5,
        _mp = extra.mp == true, _az = extra.az ~= false,
        _minZ = extra.minZ or 0.0, _maxZ = extra.maxZ or 24.0,
        _layerID = extra.layerID or "text-note",
        _untran = extra.untran, _tran = extra.tran, _symId = extra.symId,
        _throwUser = extra.throwUser == true,
    }
    function s:isText() return self._kind == "text" end
    function s:isTexture() return self._kind == "texture" end
    function s:getWorldX() return self._x end
    function s:getWorldY() return self._y end
    function s:isUserDefined()
        if self._throwUser then error("simulated getter throw") end
        return self._user
    end
    function s:setUserDefined(v) self._user = v == true end
    function s:isShared() return self._shared end
    function s:isAuthorLocalPlayer() return self._localAuthor end
    function s:canClientModify() return self._localAuthor end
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
    function s:createCopy() createCopyCalled = createCopyCalled + 1; return self end
    function s:renderOutline(r, g, b, a, t) table.insert(outlineCalls, { sym = self, r = r, g = g, b = b, a = a, t = t }) end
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

-- Isometric-like projection (world -> screen rotates/shears so rectangle != axis-aligned screen box)
local mapAPI = {
    getSymbolsAPIv2 = function() return symAPI end,
    getZoomF = function() return 12.0 end,
    uiToWorldX = function(_, sx, sy) return sx * 10 + 10000 end,
    uiToWorldY = function(_, sx, sy) return sy * 10 + 9000 end,
    worldToUIX = function(_, wx, wy) return (wx - 10000) / 10 + (wy - 9000) / 100 end,
    worldToUIY = function(_, wx, wy) return (wy - 9000) / 10 end,
    transitionTo = function() end,
}

local mapPanDragged = false
local mapWheelZoomed = false
local mapClosedByEsc = false
local mapHotkeyHit = false
local linesDrawn = 0

ISWorldMap = {
    createChildren = function() end,
    initDataAndStyle = function() end,
    ShowWorldMap = function() end,
    prerender = function() end,
    render = function() end,
    onMouseDown = function(self) self.dragging = true; mapPanDragged = true; return true end,
    onMouseMove = function(self) return true end,
    onMouseUp = function(self) self.dragging = false; return true end,
    onMouseUpOutside = function(self) self.dragging = false; return true end,
    onMouseWheel = function() mapWheelZoomed = true; return true end,
    onRightMouseDown = function() return false end,
    onRightMouseUp = function() return false end,
    isKeyConsumed = function() return false end,
    onKeyPress = function() return false end,
    onKeyRelease = function(_, key)
        if key == Keyboard.KEY_ESCAPE then mapClosedByEsc = true; return true end
        if key == Keyboard.KEY_C or key == Keyboard.KEY_S then mapHotkeyHit = true; return true end
        return false
    end,
    close = function() end,
}

local function makeMockWorldMap()
    local m = setmetatable({
        width = 1280, height = 720,
        buttonPanel = { x = 800, y = 660, width = 460, height = 48 },
        mapAPI = mapAPI,
        javaObject = { getAPIv3 = function() return mapAPI end },
        children = {},
        _mx = 0, _my = 0,
        symbolsUI = {
            currentTool = "AddSymbol",
            setCurrentTool = function(sSelf, t) sSelf.currentTool = t end,
        },
    }, { __index = ISWorldMap })
    function m:addChild(c) table.insert(self.children, c) end
    function m:removeChild(c)
        for i = #self.children, 1, -1 do
            if self.children[i] == c then table.remove(self.children, i) end
        end
    end
    function m:getAbsoluteX() return 0 end
    function m:getAbsoluteY() return 0 end
    function m:drawRect() end
    function m:drawRectBorder() end
    function m:drawText() end
    function m:drawLine() linesDrawn = linesDrawn + 1 end
    function m:getMouseX() return self._mx end
    function m:getMouseY() return self._my end
    return m
end

-- =========================================================================
-- 2. Load Core + Expansion Modules & Memory Backend
-- =========================================================================

local Json = require("CML_Json")
local Schema = require("CML_PackSchema")
local Storage = require("CML_Storage")
local PackManager = require("CML_PackManager")
local Engine = require("CML_Engine")
local Hooks = require("CML_Hooks")
local DebugTool = require("CML_DebugTool")
local PackManagerUI = require("CML_PackManagerUI")
local PackExporter = require("CML_PackExporter")
local SelectionTool = require("CML_SelectionTool")
local PacksBootstrap = require("CML_Packs_Bootstrap")

local memFiles = {}
local memStates = nil
local failStorageList = false

local function installMemoryBackend()
    Storage.setBackend({
        kind = "p3_memory",
        listPacks = function()
            if failStorageList then return nil, "simulated disk unavailable" end
            local out = {}
            for k, _ in pairs(memFiles) do out[#out + 1] = k end
            table.sort(out)
            return out
        end,
        readPack = function(f) return memFiles[f] end,
        writePack = function(f, s) memFiles[f] = s; return true end,
        deletePack = function(f) memFiles[f] = nil; return true end,
        readStates = function() return memStates end,
        writeStates = function(s) memStates = s; return true end,
    })
end

local function runTest(name, fn)
    fn()
    passed = passed + 1
    print("[PASS] " .. name)
end

-- =========================================================================
-- Test 1: P3a Geometry Engine (Rect, Concave Polygon, Self-Intersection, Boolean Sub)
-- =========================================================================

runTest("1. P3a geometry: concave polygon, boundary add/sub, self-intersection & degenerate rejection", function()
    -- L-shaped concave polygon: (0,0)-(100,0)-(100,40)-(40,40)-(40,100)-(0,100)
    local lPts = {
        { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 100, y = 40 },
        { x = 40, y = 40 }, { x = 40, y = 100 }, { x = 0, y = 100 },
        { x = 0, y = 0 }, -- trailing closing duplicate should normalize cleanly
    }
    local opL, errL = PackExporter.makePolyOp("add", lPts)
    assertTrue(opL ~= nil, "concave L-polygon valid: " .. tostring(errL))
    assertEq(#opL.points, 6, "trailing closing duplicate deduplicated")

    assertTrue(PackExporter.containsPoint({ opL }, 20, 20), "inside L bottom-left")
    assertTrue(PackExporter.containsPoint({ opL }, 20, 80), "inside L vertical arm")
    assertTrue(PackExporter.containsPoint({ opL }, 80, 20), "inside L horizontal arm")
    assertFalse(PackExporter.containsPoint({ opL }, 70, 70), "outside L concave notch!")
    assertTrue(PackExporter.containsPoint({ opL }, 40, 40), "inclusive vertex boundary")
    assertTrue(PackExporter.containsPoint({ opL }, 50, 0), "inclusive edge boundary")

    -- Subtract rectangle sharing boundary x=40 -> boundary subtract wins!
    local opSub = assert(PackExporter.makeRectOp("sub", 0, 0, 40, 40))
    assertFalse(PackExporter.containsPoint({ opL, opSub }, 20, 20), "subtracted interior removed")
    assertFalse(PackExporter.containsPoint({ opL, opSub }, 40, 40), "boundary subtract wins over earlier add")
    assertTrue(PackExporter.containsPoint({ opL, opSub }, 80, 20), "unsubtracted arm remains")

    -- Re-add small patch inside subtracted zone -> later op wins!
    local opReAdd = assert(PackExporter.makeRectOp("add", 10, 10, 20, 20))
    assertTrue(PackExporter.containsPoint({ opL, opSub, opReAdd }, 15, 15), "re-added patch restored")

    -- Reject self-intersecting bowtie polygon
    local bowtie = { { x = 0, y = 0 }, { x = 100, y = 100 }, { x = 100, y = 0 }, { x = 0, y = 100 } }
    local badBow, errBow = PackExporter.makePolyOp("add", bowtie)
    assertEq(badBow, nil, "self-intersecting bowtie rejected")
    assertTrue(tostring(errBow):find("self%-intersecting") ~= nil, "error mentions self-intersecting")

    -- Reject collinear / zero-area polygon & <3 vertices
    local collin = { { x = 0, y = 0 }, { x = 50, y = 0 }, { x = 100, y = 0 } }
    local badCol = PackExporter.makePolyOp("add", collin)
    assertEq(badCol, nil, "collinear zero-area polygon rejected")
    assertEq(PackExporter.makePolyOp("add", { { x = 0, y = 0 }, { x = 10, y = 10 } }), nil, "<3 vertices rejected")
end)

-- =========================================================================
-- Test 2: P3a Safe Symbol Extraction, Privacy/Ownership Filters & Zero-Mutation Invariant
-- =========================================================================

runTest("2. P3a extraction: filters CML/leaked/vanilla/illiterate/foreign-shared, zero mutation invariant", function()
    installMemoryBackend()
    Engine.resetSession()
    mapSymbols = {}
    createCopyCalled = 0

    local cnText = (CML_JAVA_FIXTURES and CML_JAVA_FIXTURES.CN_MULDRAUGH) or "Muldraugh Base"
    -- 1. Valid player text & textures inside (10600..10800, 9800..10000)
    local pTxt = makeSym("text", 10650, 9850, { tran = cnText, scale = 1.3, maxZ = 8.0, r = 0.8, g = 0.1, b = 0.1 })
    local pIcoVan = makeSym("texture", 10680, 9860, { symId = "House", scale = 1.1 })
    local pIcoEms = makeSym("texture", 10700, 9870, { symId = "ems_sniper", scale = 0.9 })
    local pIcoUnk = makeSym("texture", 10710, 9875, { symId = "mystery_custom" })
    -- 2. Excluded symbols inside the exact same rectangle:
    local vanAnno = makeSym("text", 10660, 9855, { tran = "Vanilla Street", user = false })
    local illitTxt = makeSym("text", 10665, 9858, { tran = "?????", user = true })
    local foreignShared = makeSym("text", 10670, 9860, { tran = "Enemy Stash", user = true, shared = true, localAuthor = false })
    local localShared = makeSym("text", 10672, 9862, { tran = "My Shared Camp", user = true, shared = true, localAuthor = true })
    local throwingSym = makeSym("text", 10675, 9865, { tran = "Broken", throwUser = true })
    local leakedRestore = makeSym("text", 10678, 9868, { tran = "Leaked CML Restore", user = true })
    local cmlManaged = nil

    for _, s in ipairs({ pTxt, pIcoVan, pIcoEms, pIcoUnk, vanAnno, illitTxt, foreignShared, localShared, throwingSym, leakedRestore }) do
        table.insert(mapSymbols, s)
    end
    -- Register a genuine CML-tracked symbol
    Engine._tracker:applyTransaction(symAPI, function(tx)
        cmlManaged = tx.createTranslatedText("CML Rendered", "text-note", 10690, 9880, { uid = "p/r/s" })
        tx.finalize(cmlManaged)
        return true
    end)

    local beforeCount = #mapSymbols
    local opAll = assert(PackExporter.makeRectOp("add", 10600, 9800, 10800, 10000))

    -- Phase A: With REAL pending leaked restore record (fullFp + expectedUserDefined) -> excluded (B1/I3)!
    local SymbolTracker = require("CML_SymbolTracker")
    local leakFp, leakOk = SymbolTracker.buildFingerprint(leakedRestore)
    assertTrue(leakOk and leakFp ~= nil, "leakedRestore fingerprint built")
    table.insert(Engine._pendingLeakedRestores, {
        sym = leakedRestore,
        api = symAPI,
        fullFp = leakFp,
        expectedUserDefined = true,
    })
    mockIsClient = true
    local scanWithLeaked = PackExporter.scanSymbols(symAPI, { opAll }, { includeShared = false })
    assertTrue(scanWithLeaked.ok, "scanWithLeaked ok")
    assertEq(scanWithLeaked.exportedCount, 4, "B1/I3 real leaked restore excluded -> exactly 4 clean symbols")

    -- I3 PooledObject reuse test: same wrapper `leakedRestore` recycled with NEW player text -> NOT mis-excluded!
    leakedRestore:setUntranslatedText("Fresh Player Base Note")
    local scanAfterRecycle = PackExporter.scanSymbols(symAPI, { opAll }, { includeShared = false })
    assertEq(scanAfterRecycle.exportedCount, 5, "I3 recycled PooledObject with different fullFp is NOT mis-excluded!")
    Engine._pendingLeakedRestores = {}

    -- Remove leakedRestore placeholder from map so Phase B checks clean skip reasons
    for i = #mapSymbols, 1, -1 do
        if mapSymbols[i] == leakedRestore then table.remove(mapSymbols, i) end
    end
    beforeCount = #mapSymbols

    -- Phase B: Default (includeShared = false): verify every skip reason accurately!
    local scan1 = PackExporter.scanSymbols(symAPI, { opAll }, { includeShared = false })
    assertTrue(scan1.ok, "scan1 ok")
    assertEq(scan1.textCount, 1, "only 1 player text")
    assertEq(scan1.textureCount, 3, "3 player icons")
    assertEq(scan1.exportedCount, 4, "total 4 clean symbols")
    assertEq(scan1.skippedByReason.non_user_defined, 1, "vanilla annotation skipped")
    assertEq(scan1.skippedByReason.untrackable_text, 1, "illiterate '?' text skipped")
    assertEq(scan1.skippedByReason.shared_excluded, 2, "both shared notes excluded by default (I3)")
    assertEq(scan1.skippedByReason.cml_managed, 1, "CML tracked symbol excluded (B1)")
    assertEq(scan1.skippedByReason.user_getter_error, 1, "throwing userDefined getter skipped")

    -- With includeShared = true in multiplayer: local shared INCLUDED, foreign shared STILL EXCLUDED!
    local scan2 = PackExporter.scanSymbols(symAPI, { opAll }, { includeShared = true })
    assertEq(scan2.exportedCount, 5, "local shared included, foreign shared still excluded")
    assertEq(scan2.skippedByReason.foreign_shared_excluded, 1, "foreign shared strictly blocked")

    -- Sort-before-truncation test
    local scanTrunc = PackExporter.scanSymbols(symAPI, { opAll }, { includeShared = false, maxSymbols = 2 })
    assertTrue(scanTrunc.truncated, "truncated flag set")
    assertEq(scanTrunc.matchedTotal, 4, "matchedTotal reports full 4")
    assertEq(scanTrunc.exportedCount, 2, "exportedCount capped at 2")
    assertEq(scanTrunc.items[1].y, 9850, "deterministic sort keeps smallest Y first before truncating")

    -- HARD INVARIANT: original map symbols untouched & createCopy NEVER called!
    assertEq(#mapSymbols, beforeCount, "map symbol count 100% unchanged")
    assertEq(createCopyCalled, 0, "sym:createCopy() NEVER called!")
    assertEq(pTxt:getTranslatedText(), cnText, "original text untouched")
    assertTrue(pTxt:isUserDefined(), "original userDefined untouched")

    Engine._pendingLeakedRestores = {}
    mockIsClient = false
end)

-- =========================================================================
-- Test 3: P3a Icon Attribution, Scope Suggestion & Pure DTO Export (Disk-Independent)
-- =========================================================================

runTest("3. P3a attribution, scope suggestion, and pure DTO JSON round-trip (independent of disk)", function()
    installMemoryBackend()
    -- Analyze icons: House (vanilla), ems_sniper (ExtraMapSymbols), custom_vault (CustomIconPackMod), mystery_custom (unattributed)
    local items = {
        { kind = "text", text = "Base", x = 10680, y = 9850, scale = 1.2, minZoom = 0, maxZoom = 8.0, r = 0.9, g = 0.2, b = 0.1, a = 1, hasColor = true },
        { kind = "texture", symbolId = "House", x = 10685, y = 9855, scale = 1.0, minZoom = 0, maxZoom = 24, r = 0, g = 0, b = 0, a = 1, hasColor = true },
        { kind = "texture", symbolId = "ems_sniper", x = 10690, y = 9860, scale = 1.0, minZoom = 0, maxZoom = 24, r = 0, g = 0, b = 0, a = 1, hasColor = true },
        { kind = "texture", symbolId = "custom_vault", x = 10695, y = 9865, scale = 1.0, minZoom = 0, maxZoom = 24, r = 0, g = 0, b = 0, a = 1, hasColor = true },
        { kind = "texture", symbolId = "mystery_custom", x = 10700, y = 9870, scale = 1.0, minZoom = 0, maxZoom = 24, r = 0, g = 0, b = 0, a = 1, hasColor = true },
    }
    mockActiveMods = { "ExtraMapSymbols", "CustomIconPackMod", "AshenwoodmodNewB42" }
    local analysis = PackExporter.analyzeCustomIcons(items)
    assertEq(#analysis.customIcons, 3, "3 non-vanilla icons detected (House excluded)")
    assertEq(#analysis.requiredIconMods, 2, "2 mods attributed (ExtraMapSymbols + CustomIconPackMod)")
    assertEq(#analysis.unattributedIcons, 1, "1 unattributed icon kept honest (no fabricated ID)")
    assertEq(analysis.unattributedIcons[1], "mystery_custom", "mystery_custom unattributed")

    -- Scope suggestion: near Muldraugh -> vanilla muldraugh; near Ashenwood (11535, 11424) -> mod Ashenwood!
    local sugVan = PackExporter.suggestScopeFromCenter(10680, 9850, Engine.buildActivatedModsIndex())
    assertEq(sugVan.scopeType, "vanilla", "Muldraugh suggested as vanilla")
    assertEq(sugVan.regionId, "muldraugh", "Muldraugh regionId")

    local sugMod = PackExporter.suggestScopeFromCenter(11535, 11424, Engine.buildActivatedModsIndex())
    assertEq(sugMod.scopeType, "mod", "Ashenwood suggested as mod scope")
    assertTrue(#sugMod.modIds >= 1, "Ashenwood modIds populated")

    -- Pure DTO export succeeds even when local storage fails completely (I4) + clamps maxZoom >= minZoom!
    failStorageList = true
    local jsonStr, err, dto = PackExporter.exportToJson(items, {
        packId = "muldraugh_export",
        packNameEn = "Muldraugh Export",
        packNameCn = "Muldraugh CN",
        regionId = "muldraugh",
        regionNameEn = "Muldraugh",
        regionNameCn = "Muldraugh CN",
        author = "Tester",
        scopeType = "vanilla",
        requiredIconMods = analysis.requiredIconMods,
        applyRecommendedMinZoom = true,
    })
    assertTrue(jsonStr ~= nil, "pure JSON export succeeds despite disk failure: " .. tostring(err))
    assertEq(dto.regionsById, nil, "DTO never contains Schema runtime fields")
    assertEq(dto.symbolCount, nil, "DTO never contains Schema runtime symbolCount")
    -- Symbol #1 originally had maxZoom=8.0 -> minZoom=11.0 MUST clamp maxZoom=11.0!
    assertEq(dto.regions[1].symbols[1].minZoom, 11.0, "recommended minZoom applied")
    assertEq(dto.regions[1].symbols[1].maxZoom, 11.0, "maxZoom clamped >= minZoom to stay Schema-valid")
    failStorageList = false
end)

-- =========================================================================
-- Test 4: P3b SelectionTool Gestures, Space Pan Lock, Pen Right-Click vs DebugTool & Stale Outline Guard
-- =========================================================================

runTest("4. P3b gestures: Space pan lock, isometric draw, Pen right-click blocks DebugTool, stale outline guard", function()
    installMemoryBackend()
    PackManager.reset()
    Engine.resetSession()
    mapSymbols = {
        makeSym("text", 10200, 9200, { tran = "Loot Spot A" }),
        makeSym("texture", 10300, 9300, { symId = "Fuel" }),
    }

    local wm = makeMockWorldMap()
    ISWorldMap_instance = wm
    wm:createChildren()

    -- Start Selection Mode -> deactivates vanilla symbolsUI.currentTool & clears quick-pin rects!
    wm._cmlQuickPinRects = { { x1 = 0, y1 = 0, x2 = 50, y2 = 50 } }
    assertTrue(SelectionTool.start(wm), "SelectionTool started")
    assertEq(wm.symbolsUI.currentTool, nil, "vanilla drawing tool deactivated cleanly (I2)")
    assertEq(#wm._cmlQuickPinRects, 0, "quick pin click rects cleared (I2)")

    -- Space-pan gesture lock: hold Space -> MouseDown locks dragOwner="pan" -> release Space mid-drag -> STILL pans!
    spaceDown = true
    mapPanDragged = false
    wm._mx, wm._my = 10, 10
    wm:onMouseDown(10, 10)
    assertTrue(mapPanDragged, "Space+MouseDown passed through to map pan")
    spaceDown = false -- Release Space mid-drag!
    wm._mx, wm._my = 30, 30
    wm:onMouseMove(20, 20)
    assertEq(#wm._cmlSelectionSession.ops, 0, "releasing Space mid-pan did NOT create selection")
    wm:onMouseUp(30, 30)

    -- Normal Rect drag covering (10100..10400, 9100..9400) -> UI (10..40, 10..40)
    wm._mx, wm._my = 10, 10
    wm:onMouseDown(10, 10)
    wm._mx, wm._my = 40, 40
    wm:onMouseMove(30, 30)
    wm:onMouseUp(40, 40)
    assertEq(#wm._cmlSelectionSession.ops, 1, "1 rect op committed")
    assertEq(wm._cmlSelectionSession.cachedScan.exportedCount, 2, "both symbols matched")

    -- Render draws world lines + live symbol outlines
    linesDrawn = 0
    outlineCalls = {}
    wm:render()
    assertTrue(linesDrawn >= 4, "isometric-safe 4 rect lines drawn")
    assertEq(#outlineCalls, 2, "2 live symbol outlines rendered")

    -- B4: Swap symbol at index 0 with a different symbol (same total count!) -> stale fingerprint skips wrong outline & invalidates!
    mapSymbols[1] = makeSym("text", 10200, 9200, { tran = "Replaced By Pool" })
    outlineCalls = {}
    wm:render()
    assertEq(#outlineCalls, 1, "B4 swapped symbol did NOT receive stale outline on mismatched fingerprint")

    -- Pen mode: place 3 vertices below top toolbar, Right-click undoes last vertex AND blocks DebugTool menu!
    SelectionTool.setMode(wm, "pen")
    wm:onMouseDown(100, 140)
    wm:onMouseDown(160, 140)
    wm:onMouseDown(160, 200)
    assertEq(#wm._cmlSelectionSession.penVertices, 3, "3 pen vertices placed")

    mockIsDebug = true
    debugMenuOpened = false
    assertTrue(wm:onRightMouseDown(160, 200), "B3 rightMouseDown consumed")
    assertTrue(wm:onRightMouseUp(160, 200), "B3 rightMouseUp consumed")
    assertEq(#wm._cmlSelectionSession.penVertices, 2, "Right-click undid 3rd vertex")
    assertFalse(debugMenuOpened, "B3 DebugTool right-click menu blocked during Pen undo!")
    mockIsDebug = false

    -- MouseUpOutside cleanly resets drag state
    SelectionTool.setMode(wm, "rect")
    wm._mx, wm._my = 100, 140
    wm:onMouseDown(100, 140)
    wm:onMouseUpOutside(200, 200)
    assertEq(wm._cmlSelectionSession.dragOwner, nil, "MouseUpOutside cleared dragOwner")

    SelectionTool.stop(wm)
end)

-- =========================================================================
-- Test 5: P3c Export Modal, Textbox ESC Debounce, Hotkey Lock & Frozen Overwrite Snapshot
-- =========================================================================

runTest("5. P3c export modal: textbox ESC debounce, full ESC stack, pure copy, frozen overwrite protection", function()
    installMemoryBackend()
    PackManager.reset()
    Engine.resetSession()
    memFiles = {}
    memStates = nil
    mapSymbols = {
        makeSym("text", 10680, 9850, { tran = "Muldraugh Depot" }),
        makeSym("texture", 10690, 9860, { symId = "House" }),
    }

    local wm = makeMockWorldMap()
    ISWorldMap_instance = wm
    wm:createChildren()

    SelectionTool.start(wm)
    -- Select both symbols around (10680, 9850) -> UI (68, 85)
    wm._mx, wm._my = 50, 100
    wm:onMouseDown(50, 100)
    wm._mx, wm._my = 80, 70
    wm:onMouseMove(30, -30)
    wm:onMouseUp(80, 70)

    local modal = SelectionTool.openExportModal(wm)
    assertTrue(modal ~= nil and SelectionTool.isExportModalOpen(wm), "Export modal opened")

    -- Wheel & C/S hotkeys blocked while Export Modal is open!
    mapWheelZoomed = false
    mapHotkeyHit = false
    assertTrue(wm:onMouseWheel(1), "wheel blocked while modal open")
    assertFalse(mapWheelZoomed, "map did NOT zoom behind modal")
    assertTrue(wm:isKeyConsumed(Keyboard.KEY_C), "C key consumed while modal open")
    wm:onKeyRelease(Keyboard.KEY_C)
    assertFalse(mapHotkeyHit, "C hotkey did NOT leak to ISWorldMap")

    -- Pure Copy JSON works even when local storage is failing!
    failStorageList = true
    clipboardVal = ""
    assertTrue(modal:onCopyJson(), "I4 Copy JSON succeeds despite local disk error")
    assertTrue(clipboardVal:find("Muldraugh Depot", 1, true) ~= nil, "Clipboard contains exported JSON")
    failStorageList = false

    -- Save brand-new pack locally -> succeeds and starts default-off!
    modal.packIdBox:setText("my_muldraugh_export")
    assertTrue(modal:onSaveLocal(), "new pack saved locally")
    assertTrue(PackManager.getPack("my_muldraugh_export") ~= nil, "saved pack loaded in PackManager")
    assertFalse(PackManager.isPackEnabled("my_muldraugh_export"), "newly saved pack starts disabled by default")

    -- Saving same packId again requires explicit 2-click Confirm Overwrite!
    assertFalse(modal:onSaveLocal(), "first click arms overwrite confirmation")
    assertTrue(modal.pendingOverwrite ~= nil, "frozen overwrite snapshot armed")

    -- Editing any field immediately invalidates overwrite confirmation (I5)!
    modal.authorBox:setText("Changed Author")
    assertEq(modal.pendingOverwrite, nil, "I5 editing field invalidated stale overwrite confirm")

    -- Re-arm overwrite, then simulate external disk swap before 2nd click -> MUST abort cleanly!
    assertFalse(modal:onSaveLocal(), "re-armed overwrite confirm")
    local externalJson = assert(Json.encode({
        schemaVersion = 1, packId = "someone_else", name = "External",
        regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
    }))
    memFiles["my_muldraugh_export.json"] = externalJson
    assertFalse(modal:onSaveLocal(), "I5 overwrite aborted when target file changed on disk")
    assertEq(memFiles["my_muldraugh_export.json"], externalJson, "I5 external disk file NOT clobbered!")

    -- B2: Focused textbox ESC (onOtherKey(1)) + same-tap ISWorldMap:onKeyRelease(1) closes ONLY modal, NOT selection mode!
    mockClockMs = 5000
    modal.authorBox:focus()
    modal.authorBox:onOtherKey(Keyboard.KEY_ESCAPE)
    assertFalse(SelectionTool.isExportModalOpen(wm), "B2 textbox ESC closed Export Modal")
    assertTrue(modal.authorBox.unfocusCalls >= 1, "B2 textbox unfocused on close")
    wm:onKeyRelease(Keyboard.KEY_ESCAPE) -- same tap 0ms later -> debounced!
    assertTrue(SelectionTool.isActive(wm), "B2 same-tap onKeyRelease did NOT double-close Selection Mode!")

    -- Full ESC priority stack after debounce window: Pen draft -> Selection Mode -> WorldMap!
    mockClockMs = 6000
    SelectionTool.setMode(wm, "pen")
    wm:onMouseDown(120, 140)
    assertEq(#wm._cmlSelectionSession.penVertices, 1, "1 pen vertex placed")

    wm:onKeyPress(Keyboard.KEY_ESCAPE)
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertEq(#wm._cmlSelectionSession.penVertices, 0, "ESC #1 cleared Pen draft only")
    assertTrue(SelectionTool.isActive(wm), "Selection Mode stayed open")

    mapClosedByEsc = false
    wm:onKeyPress(Keyboard.KEY_ESCAPE)
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertFalse(SelectionTool.isActive(wm), "ESC #2 exited Selection Mode")
    assertFalse(mapClosedByEsc, "WorldMap stayed open")

    wm:onKeyPress(Keyboard.KEY_ESCAPE)
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(mapClosedByEsc, "ESC #3 closed WorldMap")
end)

-- =========================================================================
-- Test 6: P3.1 Release-Gate Suite (B1, B2, B3, I1, I2, I3, I4)
-- =========================================================================

runTest("6. P3.1 gates: B1 shared-toggle fail-closed, B2 incomplete scan blocks overwrite, B3 no substring attribution, I1-I4", function()
    installMemoryBackend()
    PackManager.reset()
    Engine.resetSession()
    memFiles = {}
    memStates = nil

    -- --- B3: No unverified workshopId & NO symbolId substring false-attribution ("items_custom" contains "ems_") ---
    do
        for _, km in ipairs(PackExporter.KNOWN_ICON_MODS) do
            assertFalse(km.workshopId == "2850935956", "B3 unverified Boots Expanded ID removed")
        end
        mockActiveMods = {}
        local resB3 = PackExporter.analyzeCustomIcons({
            { kind = "texture", symbolId = "items_custom" },
        })
        assertEq(#resB3.requiredIconMods, 0, "B3 'items_custom' NOT mis-attributed to ExtraMapSymbols via substring!")
        assertEq(#resB3.unattributedIcons, 1, "B3 'items_custom' stays unattributed")
        assertEq(resB3.unattributedIcons[1], "items_custom", "B3 exact unattributed ID")
    end

    -- --- B1: Missing / non-boolean isShared() fails closed; failed rescan on uncheck clears snapshot (zero shared leak!) ---
    do
        local badSharedSym = makeSym("text", 10680, 9850, { tran = "Ambiguous Shared" })
        badSharedSym.isShared = function() return "not_a_bool" end
        mapSymbols = { badSharedSym }
        local op = assert(PackExporter.makeRectOp("add", 10600, 9800, 10800, 10000))
        local scBad = PackExporter.scanSymbols(symAPI, { op }, { includeShared = false })
        assertEq(scBad.exportedCount, 0, "B1 non-boolean isShared rejected fail-closed")
        assertFalse(scBad.complete, "B1 non-boolean isShared marks scan incomplete")
        assertEq(scBad.skippedByReason.shared_unknown, 1, "B1 recorded as shared_unknown")

        -- Now test toggle Include Shared ON -> API disappears -> toggle Include Shared OFF -> Copy JSON MUST fail!
        mockIsClient = true
        mapSymbols = {
            makeSym("text", 10680, 9850, { tran = "Private Note", shared = false }),
            makeSym("text", 10685, 9855, { tran = "My Shared Secret", shared = true, localAuthor = true }),
        }
        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()
        SelectionTool.start(wm)
        wm._mx, wm._my = 50, 100; wm:onMouseDown(50, 100)
        wm._mx, wm._my = 80, 70; wm:onMouseMove(30, -30); wm:onMouseUp(80, 70)

        local modal = SelectionTool.openExportModal(wm)
        assertTrue(modal ~= nil, "B1 modal opened")
        assertTrue(modal:onToggleIncludeShared(), "B1 toggle shared ON scanned 2 symbols")
        assertEq(modal.scan.exportedCount, 2, "B1 both private + shared scanned")

        -- Simulate mapAPI temporarily unavailable -> toggle shared OFF!
        local savedJavaObj = wm.javaObject
        wm.javaObject = nil
        assertFalse(modal:onToggleIncludeShared(), "B1 toggle shared OFF reports scan failure")
        assertEq(modal.scan.exportedCount, 0, "B1 old snapshot cleared immediately")
        assertFalse(modal.copyJsonBtn.enabled, "B1 Copy JSON button disabled")
        assertFalse(modal.saveLocalBtn.enabled, "B1 Save Local button disabled")
        clipboardVal = ""
        assertFalse(modal:onCopyJson(), "B1 Copy JSON refused (zero shared note leak!)")
        assertEq(clipboardVal, "", "B1 clipboard untouched")
        wm.javaObject = savedJavaObj
        modal:close()
        SelectionTool.stop(wm)
        mockIsClient = false
    end

    -- --- B2: Enumeration throw marks scan incomplete and blocks overwriting existing 2-symbol pack! ---
    do
        mapSymbols = {
            makeSym("text", 10680, 9850, { tran = "Keep One" }),
            makeSym("text", 10685, 9855, { tran = "Keep Two" }),
        }
        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()
        SelectionTool.start(wm)
        wm._mx, wm._my = 50, 100; wm:onMouseDown(50, 100)
        wm._mx, wm._my = 80, 70; wm:onMouseMove(30, -30); wm:onMouseUp(80, 70)

        local modal = SelectionTool.openExportModal(wm)
        modal.packIdBox:setText("b2_guard_pack")
        assertTrue(modal:onSaveLocal(), "B2 initial 2-symbol pack saved")
        assertTrue(memFiles["b2_guard_pack.json"]:find("Keep Two", 1, true) ~= nil, "B2 Keep Two stored on disk")
        modal:close()

        -- Inject getSymbolByIndex throw on index 1 -> scan MUST have complete=false and refuse overwrite!
        local origGetByIdx = symAPI.getSymbolByIndex
        symAPI.getSymbolByIndex = function(selfApi, idx)
            if idx == 1 then error("simulated enum error") end
            return origGetByIdx(selfApi, idx)
        end
        local modal2 = SelectionTool.openExportModal(wm)
        assertTrue(modal2 ~= nil, "B2 modal2 opened")
        assertFalse(modal2.scan.complete, "B2 scan marked incomplete")
        assertTrue(modal2.scan.readErrorCount >= 1, "B2 readErrorCount >= 1")
        modal2.packIdBox:setText("b2_guard_pack")
        assertFalse(modal2:onSaveLocal(), "B2 incomplete scan refused to overwrite existing pack!")
        assertTrue(memFiles["b2_guard_pack.json"]:find("Keep Two", 1, true) ~= nil, "B2 original Keep Two preserved on disk!")
        symAPI.getSymbolByIndex = origGetByIdx
        modal2:close()
        SelectionTool.stop(wm)
    end

    -- --- I2 + I4: Selection with ONLY local shared note CAN open Export Modal + M keybind consumed! ---
    do
        mockIsClient = true
        mapSymbols = {
            makeSym("text", 10680, 9850, { tran = "Only Shared Note", shared = true, localAuthor = true }),
        }
        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()
        SelectionTool.start(wm)
        wm._mx, wm._my = 50, 100; wm:onMouseDown(50, 100)
        wm._mx, wm._my = 80, 70; wm:onMouseMove(30, -30); wm:onMouseUp(80, 70)

        assertEq(wm._cmlSelectionSession.cachedScan.exportedCount, 0, "I2 default scan excludes shared -> 0")
        assertTrue(wm._cmlSelectionSession.toolbar.exportBtn.enabled, "I2 Export button STILL enabled because #ops > 0")
        local modal = SelectionTool.openExportModal(wm)
        assertTrue(modal ~= nil, "I2 Export Modal opens with 0 default matches")
        assertFalse(modal.copyJsonBtn.enabled, "I2 Copy disabled until user includes shared")
        assertTrue(wm:isKeyConsumed(Keyboard.KEY_M), "I4 bound MAP key (M) consumed while Export Modal is open!")

        assertTrue(modal:onToggleIncludeShared(), "I2 user ticks Include My Shared Notes")
        assertEq(modal.scan.exportedCount, 1, "I2 local shared note now scanned")
        assertTrue(modal.copyJsonBtn.enabled, "I2 Copy button enabled after scanning shared note")
        modal:close()
        SelectionTool.stop(wm)
        mockIsClient = false
    end

    -- --- I1: Reverse hook install order (Bootstrap inner, DebugTool outer) -> Pen right-click STILL undoes ONCE! ---
    do
        local savedRmu = ISWorldMap.onRightMouseUp
        local savedDebugFlag = CustomMapLabels._debugToolInstalled
        local savedPacksFlag = CustomMapLabels._packsHooksInstalled
        ISWorldMap.onRightMouseUp = function() return false end
        CustomMapLabels._packsHooksInstalled = false
        CustomMapLabels._debugToolInstalled = false

        -- Install Bootstrap FIRST (inner), then DebugTool SECOND (outer)!
        PacksBootstrap.installHooks()
        DebugTool.install()

        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()
        SelectionTool.start(wm)
        SelectionTool.setMode(wm, "pen")
        wm:onMouseDown(100, 140)
        wm:onMouseDown(140, 140)
        wm:onMouseDown(140, 180)
        assertEq(#wm._cmlSelectionSession.penVertices, 3, "I1 3 vertices placed")

        mockIsDebug = true
        debugMenuOpened = false
        wm:onRightMouseDown(140, 180)
        wm:onRightMouseUp(140, 180)
        assertEq(#wm._cmlSelectionSession.penVertices, 2, "I1 reverse load order STILL undid exactly 1 vertex (3 -> 2)!")
        assertFalse(debugMenuOpened, "I1 DebugTool context menu NOT opened in reverse load order!")
        mockIsDebug = false

        SelectionTool.stop(wm)
        ISWorldMap.onRightMouseUp = savedRmu
        CustomMapLabels._debugToolInstalled = savedDebugFlag
        CustomMapLabels._packsHooksInstalled = savedPacksFlag
    end
end)

-- =========================================================================
-- Test 7: P3.2 Fault Injection Suite (B1 all required getters, B2 scan throw, I1 nil fullFp & unrelated sym)
-- =========================================================================

runTest("7. P3.2 gates: all required getter throws mark incomplete, uncaught toggle throw clears snapshot, I1 pending leak", function()
    installMemoryBackend()
    PackManager.reset()
    Engine.resetSession()
    memFiles = {}
    memStates = nil

    local op = assert(PackExporter.makeRectOp("add", 10600, 9800, 10800, 10000))

    -- --- B1: Every required getter throw MUST set complete=false and readErrorCount>=1 ---
    local getterCases = {
        { name = "getSymbolID", make = function()
            local s = makeSym("texture", 10680, 9850, { symId = "House" })
            s.getSymbolID = function() error("boom getSymbolID") end
            return s, false
        end },
        { name = "getTranslatedText", make = function()
            local s = makeSym("text", 10680, 9850, { tran = "Hello" })
            s.getTranslatedText = function() error("boom getTranslatedText") end
            return s, false
        end },
        { name = "isText", make = function()
            local s = makeSym("text", 10680, 9850, { tran = "Hello" })
            s.isText = function() error("boom isText") end
            return s, false
        end },
        { name = "isAuthorLocalPlayer", make = function()
            local s = makeSym("text", 10680, 9850, { tran = "Shared", shared = true, localAuthor = true })
            s.isAuthorLocalPlayer = function() error("boom isAuthorLocalPlayer") end
            return s, true
        end },
    }
    mockIsClient = true
    for _, tc in ipairs(getterCases) do
        local badSym, incShared = tc.make()
        mapSymbols = { makeSym("text", 10670, 9840, { tran = "Healthy" }), badSym }
        local sc = PackExporter.scanSymbols(symAPI, { op }, { includeShared = incShared })
        assertFalse(sc.complete, "B1 " .. tc.name .. " throw MUST mark complete=false")
        assertTrue(sc.readErrorCount >= 1, "B1 " .. tc.name .. " throw MUST increment readErrorCount")
    end
    mockIsClient = false

    -- --- B2: Uncaught exception inside onToggleIncludeShared() STILL wipes old snapshot & blocks Copy JSON ---
    do
        mockIsClient = true
        mapSymbols = {
            makeSym("text", 10680, 9850, { tran = "Private", shared = false }),
            makeSym("text", 10685, 9855, { tran = "Shared Secret", shared = true, localAuthor = true }),
        }
        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()
        SelectionTool.start(wm)
        wm._mx, wm._my = 50, 100; wm:onMouseDown(50, 100)
        wm._mx, wm._my = 80, 70; wm:onMouseMove(30, -30); wm:onMouseUp(80, 70)

        local modal = SelectionTool.openExportModal(wm)
        assertTrue(modal:onToggleIncludeShared(), "B2 toggle shared ON succeeded")
        assertEq(modal.scan.exportedCount, 2, "B2 2 symbols scanned")

        local origScan = PackExporter.scanSymbols
        PackExporter.scanSymbols = function() error("uncaught scan crash") end
        local okOff = modal:onToggleIncludeShared()
        PackExporter.scanSymbols = origScan

        assertFalse(okOff, "B2 toggle shared OFF returned false on uncaught throw")
        assertEq(modal.scan.exportedCount, 0, "B2 old snapshot wiped BEFORE throw")
        assertFalse(modal.copyJsonBtn.enabled, "B2 Copy JSON disabled")
        clipboardVal = ""
        assertFalse(modal:onCopyJson(), "B2 Copy JSON refused after uncaught throw")
        assertEq(clipboardVal, "", "B2 clipboard empty (zero shared leak)")
        modal:close()
        SelectionTool.stop(wm)
        mockIsClient = false
    end

    -- --- I1: Pending leak with fullFp=nil excluded + marks incomplete; unrelated throwing sym NOT masked as cml_managed! ---
    do
        local leakNoFp = makeSym("text", 10680, 9850, { tran = "Unverified Leak", user = true })
        local unrelatedBad = makeSym("text", 10690, 9860, { tran = "Player Note", throwUser = true })
        mapSymbols = { leakNoFp, unrelatedBad }
        Engine._pendingLeakedRestores = {
            { sym = leakNoFp, api = symAPI, fullFp = nil, expectedUserDefined = true },
        }
        local sc = PackExporter.scanSymbols(symAPI, { op }, { includeShared = false })
        assertEq(sc.exportedCount, 0, "I1 leakNoFp was NOT exported")
        assertFalse(sc.complete, "I1 fullFp=nil leak + unrelated throw marked scan incomplete")
        assertEq(sc.skippedByReason.identity_read_error, 1, "I1 fullFp=nil recorded as identity_read_error")
        assertEq(sc.skippedByReason.user_getter_error, 1, "I1 unrelated sym kept user_getter_error (NOT masked as cml_managed!)")
        assertEq(sc.readErrorCount, 2, "I1 both counted in readErrorCount")
        Engine._pendingLeakedRestores = {}
    end
end)

-- =========================================================================
-- Test 8: Adaptive Large-Font Layout, Short Viewport Scroll (I1/I2) & SharedPopup Ownership (I4)
-- =========================================================================

runTest("8. Adaptive large-font layout: 800x600 flow-wrap & scroll, truncated warn visible, SharedPopup ESC", function()
    local prevGetTM = getTextManager
    local prevCore = getCore
    local prevTickBox = ISTickBox
    local prevComboBox = ISComboBox

    local function rectsOverlap(a, b)
        return (a.x < b.x + b.width) and (a.x + a.width > b.x)
            and (a.y < b.y + b.height) and (a.y + a.height > b.y)
    end

    -- Simulate large CJK UI font (28px height, 15px average char width) on constrained 800x600 viewport!
    local simW, simH = 800, 600
    getTextManager = function()
        return {
            getFontHeight = function() return 28 end,
            MeasureStringX = function(_, _, s) return #tostring(s or "") * 15 end,
        }
    end
    getCore = function()
        return {
            getScreenWidth = function() return simW end,
            getScreenHeight = function() return simH end,
            isKey = function() return false end,
        }
    end

    -- Mock B42 native ISTickBox & ISComboBox (with shared global popup like vanilla ISComboBox.SharedPopup!)
    ISTickBox = {}
    ISTickBox.__index = ISTickBox
    function ISTickBox:new(x, y, w, h, name, target, method)
        return setmetatable({
            x = x, y = y, width = w, height = h, boxSize = h,
            name = name, target = target, method = method,
            options = {}, selected = {},
        }, self)
    end
    function ISTickBox:initialise() end
    function ISTickBox:addOption(label, data)
        self.options[#self.options + 1] = { label = label, data = data }
        self.height = #self.options * (math.max(self.boxSize, 28) + 10) - 10
        return #self.options
    end
    function ISTickBox:setSelected(idx, val) self.selected[idx] = val == true end
    function ISTickBox:isSelected(idx) return self.selected[idx] == true end
    function ISTickBox:getHeight() return self.height end
    function ISTickBox:simulateClick(idx)
        self.selected[idx] = not self.selected[idx]
        if self.method then
            self.method(self.target, idx, self.selected[idx])
        end
    end

    local sharedPopup = { parentCombo = nil }
    ISComboBox = {}
    ISComboBox.__index = ISComboBox
    function ISComboBox:new(x, y, w, h, target, onChange)
        return setmetatable({
            x = x, y = y, width = w, height = h,
            target = target, onChange = onChange,
            options = {}, selected = 1, disabled = false, expanded = false,
            popup = sharedPopup, hideCount = 0,
        }, self)
    end
    function ISComboBox:initialise() end
    function ISComboBox:addOption(text) self.options[#self.options + 1] = { text = text } end
    function ISComboBox:addOptionWithData(text, data) self.options[#self.options + 1] = { text = text, data = data } end
    function ISComboBox:setSelected(idx) self.selected = idx end
    function ISComboBox:getSelected() return self.selected end
    function ISComboBox:setEnabled(en) self.disabled = not en end
    function ISComboBox:hidePopup() self.expanded = false; self.hideCount = self.hideCount + 1 end

    mockIsClient = true
    -- Place symbols around world (10680, 12850) -> UI (68, 385), well below multi-row 800x600 toolbar!
    mapSymbols = {
        makeSym("text", 10680, 12850, { tran = "Private Note", shared = false }),
        makeSym("text", 10685, 12855, { tran = "Shared Note", shared = true, localAuthor = true }),
    }

    local wm = makeMockWorldMap()
    wm.width = simW
    wm.height = simH
    ISWorldMap_instance = wm
    wm:createChildren()
    assertTrue(SelectionTool.start(wm), "toolbar built at 800x600 under large font")

    local tb = wm._cmlSelectionSession.toolbar
    assertTrue(tb ~= nil, "toolbar exists")
    local tbBtns = { tb.rectBtn, tb.penBtn, tb.panBtn, tb.closePolyBtn, tb.undoBtn, tb.clearBtn, tb.exportBtn, tb.exitBtn }
    for i = 1, #tbBtns do
        assertTrue(tbBtns[i].x + tbBtns[i].width <= tb.width, "I1 toolbar btn " .. i .. " fits inside toolbar width")
        for j = i + 1, #tbBtns do
            assertFalse(rectsOverlap(tbBtns[i], tbBtns[j]), "I1 toolbar btns " .. i .. " and " .. j .. " do NOT overlap at 800x600")
        end
    end
    assertTrue(tb.metrics.statusY + 28 <= tb.height, "toolbar height fits large-font status text")

    wm._mx, wm._my = 50, 350; wm:onMouseDown(50, 350)
    wm._mx, wm._my = 90, 410; wm:onMouseMove(40, 60); wm:onMouseUp(90, 410)

    local modal = SelectionTool.openExportModal(wm)
    assertTrue(modal ~= nil, "export modal opened at 800x600 under large font")
    assertTrue(modal.optionTickBox ~= nil, "native ISTickBox used for export options")
    assertTrue(modal.modCombo ~= nil, "native ISComboBox used for mod map selection")
    assertTrue(modal.formScrollPanel ~= nil, "I2 scrollable form panel created")
    assertTrue(modal.formScrollPanel._hasScrollBars == true, "I2 scrollbars enabled when 800x600 viewport clamps modal height")
    assertTrue(modal.formScrollPanel.y + modal.formScrollPanel.height <= modal.dividerY, "I2 form panel never overlaps footer divider/status")

    -- Verify zero label/field overlap and zero button overlap under vanilla ISButton min-width rule at 800x600!
    assertTrue(modal.packIdBox.x >= modal.layoutPad + modal.layoutLabelW, "entry box clears label column")
    local mBtns = { modal.copyJsonBtn, modal.saveLocalBtn, modal.cancelBtn }
    for i = 1, #mBtns do
        for j = i + 1, #mBtns do
            assertFalse(rectsOverlap(mBtns[i], mBtns[j]), "I1 modal btns " .. i .. " and " .. j .. " do NOT overlap at 800x600")
        end
    end

    -- I2: Even at 800x600 + 28px font, 2000-symbol truncation warning MUST be rendered visibly!
    modal.scan.truncated = true
    modal.scan.matchedTotal = 2500
    local drawn = {}
    modal.drawText = function(_, txt) drawn[#drawn + 1] = tostring(txt) end
    modal:render()
    local sawTrunc = false
    for _, t in ipairs(drawn) do
        if t:find("UI_CML_Export_TruncatedWarn", 1, true) ~= nil then
            sawTrunc = true
            break
        end
    end
    assertTrue(sawTrunc, "I2 truncation warning rendered visibly even on clamped 800x600 modal!")

    -- ISTickBox toggle drives shared rescan cleanly
    assertEq(modal.scan.exportedCount, 1, "starts with 1 non-shared symbol")
    modal.optionTickBox:simulateClick(1)
    assertTrue(modal.includeShared, "ISTickBox toggled includeShared ON")
    assertEq(modal.scan.exportedCount, 2, "rescan included local shared symbol")

    -- I4: Closing modal when combo is NOT expanded NEVER calls hidePopup() (protects global SharedPopup)
    modal.modCombo.expanded = false
    sharedPopup.parentCombo = {} -- Owned by some unrelated widget!
    modal.modCombo.hideCount = 0
    modal:close()
    assertEq(modal.modCombo.hideCount, 0, "I4 close() did NOT call hidePopup() when combo not expanded")

    -- Re-open and test I4 ownership + unified focused textbox ESC!
    modal = SelectionTool.openExportModal(wm)
    modal.modCombo.expanded = true
    sharedPopup.parentCombo = {} -- Owned by another combo -> must NOT touch hidePopup!
    modal.modCombo.hideCount = 0
    assertFalse(modal:closeOwnedComboPopup(), "I4 refused to close foreign-owned SharedPopup")
    assertEq(modal.modCombo.hideCount, 0, "I4 foreign SharedPopup untouched")

    -- Now combo genuinely owns SharedPopup -> textbox onOtherKey(ESC) collapses ONLY dropdown first!
    modal.modCombo.expanded = true
    sharedPopup.parentCombo = modal.modCombo
    modal.authorBox:focus()
    modal.authorBox:onOtherKey(Keyboard.KEY_ESCAPE)
    assertFalse(modal.modCombo.expanded, "I4 focused textbox ESC collapsed owned ISComboBox popup first")
    assertEq(modal.modCombo.hideCount, 1, "I4 hidePopup called exactly once when owned")
    assertTrue(SelectionTool.isExportModalOpen(wm), "I4 modal stayed open after collapsing dropdown")

    -- Next ESC closes modal cleanly without calling hidePopup() a second time!
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertFalse(SelectionTool.isExportModalOpen(wm), "I4 second ESC closed export modal")
    assertEq(modal.modCombo.hideCount, 1, "I4 modal:close() did NOT double-call hidePopup()")

    SelectionTool.stop(wm)
    mockIsClient = false
    getTextManager = prevGetTM
    getCore = prevCore
    ISTickBox = prevTickBox
    ISComboBox = prevComboBox
end)

-- =========================================================================
-- Test 9: P3.5a Whole-Map Export, Auto-Group, Tolerance Merge, Incremental Update & canClientModify
-- =========================================================================

runTest("9. P3.5a whole-map export, auto multi-region group, 1.25 merge, incremental multi-region preserve, canClientModify", function()
    installMemoryBackend()
    PackManager.reset()
    Engine.resetSession()
    memFiles = {}
    memStates = nil

    -- 1. canClientModify() fail-closed & exclusion in MP shared mode (B42.23)
    do
        mockIsClient = true
        local editableShared = makeSym("text", 10680, 9850, { tran = "My Editable Shared", shared = true, localAuthor = true })
        editableShared.canClientModify = function() return true end
        local lockedShared = makeSym("text", 10690, 9860, { tran = "Readonly Shared", shared = true, localAuthor = true })
        lockedShared.canClientModify = function() return false end
        local brokenShared = makeSym("text", 10700, 9870, { tran = "Broken Shared", shared = true, localAuthor = true })
        brokenShared.canClientModify = function() error("canClientModify boom") end

        mapSymbols = { editableShared, lockedShared }
        local scOk = PackExporter.scanSymbols(symAPI, nil, { fullMap = true, includeShared = true })
        assertTrue(scOk.ok and scOk.complete, "fullMap scan complete with valid canClientModify")
        assertEq(scOk.exportedCount, 1, "only editableShared exported")
        assertEq(scOk.items[1].text, "My Editable Shared", "correct editable shared text kept")
        assertEq(scOk.skippedByReason.foreign_shared_excluded, 1, "non-modifiable shared excluded")

        mapSymbols = { editableShared, brokenShared }
        local scErr = PackExporter.scanSymbols(symAPI, nil, { fullMap = true, includeShared = true })
        assertFalse(scErr.complete, "throwing canClientModify marks scan incomplete")
        assertEq(scErr.readErrorCount, 1, "canClientModify error counted")
        mockIsClient = false
    end

    -- 2. Whole-map scan + Auto-group by known vanilla towns / active mod maps / misc_region
    do
        -- Muldraugh (10680, 9850), Riverside (6350, 5350), far wilderness (1000, 1000)
        mapSymbols = {
            makeSym("text", 10680, 9850, { tran = "Muldraugh Gas" }),
            makeSym("texture", 10695, 9860, { symId = "House" }),
            makeSym("text", 6360, 5360, { tran = "Riverside School" }),
            makeSym("text", 1000, 1000, { tran = "Deep Forest Cabin" }),
        }
        local fullScan = PackExporter.scanSymbols(symAPI, nil, { fullMap = true, includeShared = false })
        assertTrue(fullScan.ok and fullScan.complete, "full-map scan succeeds without selection ops")
        assertEq(fullScan.exportedCount, 4, "all 4 symbols captured across entire map")

        local groups = PackExporter.groupItemsByKnownRegions(fullScan.items, Engine.buildActivatedModsIndex())
        assertEq(#groups, 3, "auto-grouped into 3 regions (muldraugh, riverside, misc_region)")
        local byId = {}
        for _, g in ipairs(groups) do byId[g.id] = g end
        assertEq(#byId.muldraugh.items, 2, "muldraugh got 2 items")
        assertEq(#byId.riverside.items, 1, "riverside got 1 item")
        assertEq(#byId.misc_region.items, 1, "wilderness fell back to misc_region")

        local jsonStr, err, dto = PackExporter.exportToJson(fullScan.items, {
            packId = "kentucky_full",
            packNameEn = "Kentucky Full",
            packNameCn = "Kentucky Full",
            multiRegions = groups,
        })
        assertTrue(jsonStr ~= nil and err == nil, "multi-region full-map JSON built & validated: " .. tostring(err))
        assertEq(#dto.regions, 3, "DTO contains all 3 auto-grouped regions")
    end

    -- 3. Tolerance merge (EPSILON = 1.25) + Incremental update preserving unmodified regions + version bump!
    do
        local basePack = {
            schemaVersion = 1,
            packId = "multi_town_guide",
            name = { en = "Multi Town", cn = "Multi Town" },
            author = "Mapper",
            version = "1.2.3",
            requiredIconMods = {
                { modId = "ExtraMapSymbols", workshopId = "2701170568", name = "Extra Map Symbols", symbolIds = { "ems_keep_in_r2" } },
            },
            regions = {
                {
                    id = "muldraugh",
                    name = { en = "Muldraugh", cn = "Muldraugh" },
                    scope = { type = "vanilla", modIds = Json.array(), center = { x = 10680, y = 9850 } },
                    symbols = {
                        { id = "t1", kind = "text", text = "Old Warehouse", x = 10680, y = 9850, layerID = "text-note", scale = 1.0, r = 0, g = 0, b = 0, a = 1 },
                        { id = "t2", kind = "text", text = "Far South Depot", x = 10680, y = 10200, layerID = "text-note", scale = 1.0, r = 0, g = 0, b = 0, a = 1 },
                        { id = "i1", kind = "texture", symbolId = "House", x = 10690, y = 9855, scale = 1.0, r = 0, g = 0, b = 0, a = 1 },
                    },
                },
                {
                    id = "west_point",
                    name = { en = "West Point", cn = "West Point" },
                    scope = { type = "vanilla", modIds = Json.array(), center = { x = 11900, y = 6900 } },
                    symbols = {
                        { id = "wp1", kind = "text", text = "WP Gun Store", x = 11905, y = 6910, layerID = "text-note", scale = 1.0, r = 0, g = 0, b = 0, a = 1 },
                        { id = "wp2", kind = "texture", symbolId = "ems_keep_in_r2", x = 11910, y = 6915, scale = 1.0, r = 0, g = 0, b = 0, a = 1 },
                    },
                },
            },
        }
        local rawBase = assert(Json.encode(basePack))
        assertTrue(PackManager.importFromJson(rawBase, { allowOverwrite = false }), "imported 2-region base pack")

        -- Player drew 2 notes in Muldraugh:
        --   (10680.6, 9850.4) -> within 1.25 of "Old Warehouse" (REPLACES it!)
        --   (10710, 9860)     -> brand new note (ADDS it!)
        mapSymbols = {
            makeSym("text", 10680.6, 9850.4, { tran = "Updated Warehouse v2" }),
            makeSym("text", 10710, 9860, { tran = "New Clinic" }),
        }

        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()

        -- Standalone Full-Map Export Modal (WITHOUT entering Selection Mode: s.active == false!)
        local modal = SelectionTool.openFullMapExportModal(wm)
        assertTrue(modal ~= nil and modal.fullMapMode == true, "standalone full-map export modal opened")
        assertFalse(SelectionTool.isActive(wm), "selection mode stays inactive for standalone full-map modal")
        assertTrue(SelectionTool.isExportModalOpen(wm), "isExportModalOpen true in standalone mode")

        -- Standalone modal MUST block wheel, map drag, and M/C keys!
        mapWheelZoomed = false
        mapPanDragged = false
        assertTrue(wm:onMouseWheel(1), "standalone modal blocks wheel zoom")
        assertFalse(mapWheelZoomed, "map did NOT zoom behind standalone modal")
        assertTrue(wm:onMouseDown(200, 200), "standalone modal blocks map drag")
        assertFalse(mapPanDragged, "map did NOT drag behind standalone modal")
        assertTrue(wm:isKeyConsumed(Keyboard.KEY_M), "standalone modal consumes M key")

        -- Switch target to Update Existing Pack -> auto-selects multi_town_guide & merge_pack & bumps version to 1.2.4!
        modal:onToggleTargetMode()
        assertEq(modal.targetMode, "update", "switched to update existing pack")
        assertEq(modal.sourceMode, "merge_pack", "defaulted to merge_pack mode")
        assertEq(modal.exportVersion, "1.2.4", "patch version auto-bumped 1.2.3 -> 1.2.4")
        assertEq(modal.scan.baseCount, 3, "base region had 3 symbols")
        assertEq(modal.scan.replacedCount, 1, "1 old symbol replaced within 1.25 tolerance")
        assertEq(modal.scan.addedCount, 1, "1 new symbol added")
        assertEq(modal.scan.keptCount, 2, "2 untouched base symbols kept")
        assertEq(modal.scan.exportedCount, 4, "merged region total = 4")

        -- Copy JSON and verify BOTH muldraugh (updated) AND west_point (preserved untouched + icon mod kept!)
        clipboardVal = ""
        assertTrue(modal:onCopyJson(), "incremental merged JSON copied")
        local parsed = assert(Json.decode(clipboardVal))
        assertEq(parsed.version, "1.2.4", "exported version is 1.2.4")
        assertEq(#parsed.regions, 2, "unmodified west_point region preserved!")
        assertEq(parsed.regions[1].id, "muldraugh", "region 1 is muldraugh")
        assertEq(#parsed.regions[1].symbols, 4, "muldraugh updated to 4 symbols")
        assertEq(parsed.regions[2].id, "west_point", "region 2 west_point preserved intact")
        assertEq(#parsed.regions[2].symbols, 2, "west_point kept its 2 symbols")
        assertTrue(parsed.requiredIconMods ~= nil and #parsed.requiredIconMods == 1, "west_point icon mod attribution preserved")

        -- Cycle source mode to pack_only -> exports pure base pack even if mapSymbols were empty
        modal:onCycleSourceMode()
        assertEq(modal.sourceMode, "pack_only", "switched to pack_only mode")
        assertEq(modal.scan.exportedCount, 3, "pack_only exports original 3 muldraugh symbols without player notes")

        -- Focused textbox ESC + same-tap onKeyRelease(ESC) in standalone mode MUST NOT close ISWorldMap!
        mockClockMs = 9000
        mapClosedByEsc = false
        modal.authorBox:focus()
        modal.authorBox:onOtherKey(Keyboard.KEY_ESCAPE)
        assertFalse(SelectionTool.isExportModalOpen(wm), "standalone modal closed by textbox ESC")
        wm:onKeyRelease(Keyboard.KEY_ESCAPE)
        assertFalse(mapClosedByEsc, "debounced same-tap ESC did NOT close ISWorldMap in standalone mode!")

        -- API built-in base pack defaults packId to <packId>_local to avoid api_conflict!
        assertTrue(PackManager.registerPack({
            schemaVersion = 1,
            packId = "builtin_mod_pack",
            name = { en = "Builtin Pack", cn = "Builtin Pack" },
            version = "2.0.0",
            regions = { { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = { { id = "s1", kind = "text", text = "BuiltIn", x = 100, y = 100 } } } },
        }, "api_mod"), "registered API built-in pack")
        local modal2 = SelectionTool.openFullMapExportModal(wm)
        modal2:onToggleTargetMode()
        -- Find builtin_mod_pack index
        for idx, ent in ipairs(modal2.existingPacks) do
            if ent.packId == "builtin_mod_pack" then
                modal2.selectedBasePackIdx = idx
                modal2.selectedBaseRegionIdx = 1
                modal2:applySelectedBasePackToForm()
                break
            end
        end
        assertEq(modal2:readBoxText(modal2.packIdBox), "builtin_mod_pack_local", "API base pack defaulted packId to _local copy")
        assertEq(modal2.exportVersion, "2.0.1", "API base pack bumped version to 2.0.1")
        modal2:close()
    end
end)

-- =========================================================================
-- Test 10: P3.5a.1 Release Gates (B1-B3, I1-I3, N1-N2 Adversarial Repros)
-- =========================================================================

runTest("10. P3.5a.1 release gates: B1 consecutive region updates, B2 no silent truncate, B3 unactivated mod scope, I1-I3, N1-N2", function()
    installMemoryBackend()
    PackManager.reset()
    Engine.resetSession()
    memFiles = {}
    memStates = nil

    -- --- B1 + I1 + I2 + N2: Consecutive region updates keep first save, lossless unmodified region, CML btn locked, long region ID truncated ---
    do
        local longRegionId = "west_point_" .. string.rep("x", 45)
        local basePack = {
            schemaVersion = 1,
            packId = "consec_pack",
            name = { en = "Consecutive Pack", cn = "Consecutive Pack" },
            author = "Tester",
            version = "1.2.3",
            defaultEnabled = true,
            regions = {
                {
                    id = "muldraugh",
                    name = { en = "Muldraugh", cn = "Muldraugh" },
                    defaultEnabled = true,
                    scope = { type = "vanilla", modIds = Json.array(), center = { x = 10680, y = 9850 } },
                    symbols = {
                        { id = "m1", kind = "text", text = "Old Warehouse", x = 10680, y = 9850, layerID = "text-note", scale = 1.0, r = 0, g = 0, b = 0, a = 1 },
                    },
                },
                {
                    id = longRegionId,
                    name = { en = "West Point Long", cn = "West Point Long" },
                    defaultEnabled = true,
                    scope = { type = "vanilla", modIds = Json.array(), center = { x = 11905.12345, y = 6910.54321 } },
                    symbols = {
                        { id = "wp1", kind = "text", text = "WP Precision", x = 11905.12345, y = 6910.54321, layerID = "text-note", scale = 1.0, r = 0, g = 0, b = 0, a = 1 },
                    },
                },
            },
        }
        assertTrue(PackManager.importFromJson(assert(Json.encode(basePack)), { allowOverwrite = false }), "B1 base imported")

        mapSymbols = {
            makeSym("text", 10680.5, 9850.2, { tran = "Updated Warehouse v2" }),
            makeSym("text", 11920, 6920, { tran = "New WP Cafe" }),
        }
        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()

        local modal = SelectionTool.openFullMapExportModal(wm)
        assertTrue(modal ~= nil, "B1 full-map modal opened")

        -- I2: Cannot reopen PackManagerWindow while standalone ExportPackWindow is open & CML btn disabled!
        assertEq(PackManagerUI.open(wm), nil, "I2 PackManagerUI.open blocked while ExportPackWindow open")
        PackManagerUI.syncButtonPosition(wm)
        if wm._cmlPacksBtn then
            assertFalse(wm._cmlPacksBtn.enabled, "I2 CML map button disabled while ExportPackWindow open")
        end

        -- Step 1: Update region 1 (muldraugh) and confirm overwrite save
        modal:onToggleTargetMode()
        assertEq(modal.exportVersion, "1.2.4", "B1 version 1.2.4 before save #1")
        assertFalse(modal:onSaveLocal(), "B1 save #1 arms overwrite confirm")
        assertTrue(modal:onSaveLocal(), "B1 save #1 succeeded")

        -- I1: Verify unmodified region 2 preserved exact float precision AND defaultEnabled!
        local afterSave1 = assert(Json.decode(memFiles["consec_pack.json"]))
        assertEq(afterSave1.defaultEnabled, true, "I1 pack defaultEnabled preserved")
        assertEq(afterSave1.regions[2].defaultEnabled, true, "I1 unmodified region defaultEnabled preserved")
        assertEq(afterSave1.regions[2].symbols[1].x, 11905.12345, "I1 unmodified region exact float x preserved")

        -- Step 2: Switch to region 2 in the SAME modal -> must see bumped version 1.2.5 and KEEP muldraugh's Updated Warehouse v2!
        modal:onCycleTargetRegion()
        assertEq(modal.exportVersion, "1.2.5", "B1 version auto-bumped to 1.2.5 after save #1")
        -- N2: Long region ID truncated on button title with full tooltip
        assertTrue(#modal.targetRegionBtn.title < #longRegionId + 6, "N2 long region button title truncated")
        assertTrue(tostring(modal.targetRegionBtn.tooltip):find(longRegionId, 1, true) ~= nil, "N2 full region ID preserved in tooltip")

        assertFalse(modal:onSaveLocal(), "B1 save #2 arms overwrite confirm")
        assertTrue(modal:onSaveLocal(), "B1 save #2 succeeded")

        local afterSave2 = assert(Json.decode(memFiles["consec_pack.json"]))
        assertEq(afterSave2.version, "1.2.5", "B1 final version is 1.2.5")
        local sawUpdatedMuldraugh = false
        for _, s in ipairs(afterSave2.regions[1].symbols) do
            if s.text == "Updated Warehouse v2" then sawUpdatedMuldraugh = true end
        end
        assertTrue(sawUpdatedMuldraugh, "B1 consecutive save #2 PRESERVED save #1 update to muldraugh!")

        -- B1 external disk drift check: mutate disk file externally -> first click MUST reject stale base!
        memFiles["consec_pack.json"] = assert(Json.encode({
            schemaVersion = 1, packId = "consec_pack", name = "External Edit", version = "9.9.9",
            regions = { { id = "muldraugh", name = "M", scope = { type = "vanilla", modIds = Json.array() }, symbols = Json.array() } },
        }))
        assertFalse(modal:onSaveLocal(), "B1 stale base rejected when disk changed externally")
        assertTrue(modal.statusIsError, "B1 error status shown on stale base pack")
        assertEq(modal.pendingOverwrite, nil, "B1 overwrite NOT armed on stale base pack")
        modal:close()
    end

    -- --- B2: Incremental merge exceeding 2000 symbols MUST NOT silently drop existing base symbols! ---
    do
        PackManager.reset()
        memFiles = {}
        local bigSyms = {}
        for i = 1, 2000 do
            bigSyms[i] = {
                id = "o_" .. tostring(i), kind = "text", text = "O" .. tostring(i),
                x = 12000 + (i % 100), y = 12000 + math.floor(i / 100),
                layerID = "text-note", scale = 1.0, r = 0, g = 0, b = 0, a = 1,
            }
        end
        local bigPack = {
            schemaVersion = 1, packId = "big_2000_pack", name = "Big 2000", version = "1.0.0",
            regions = { { id = "r_big", name = "Big", scope = { type = "vanilla", modIds = Json.array(), center = { x = 12050, y = 12010 } }, symbols = bigSyms } },
        }
        assertTrue(PackManager.importFromJson(assert(Json.encode(bigPack)), { allowOverwrite = false }), "B2 imported 2000-sym base pack")

        -- 1 brand-new player note sorting BEFORE all 2000 existing notes (x=100, y=100)
        mapSymbols = { makeSym("text", 100, 100, { tran = "New Top Note" }) }
        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()
        local modal = SelectionTool.openFullMapExportModal(wm)
        modal:onToggleTargetMode()
        assertTrue(modal.scan.overLimit == true, "B2 detected 2001 > 2000 overLimit")
        assertTrue(modal.scan.incrementalBlocked == true, "B2 incremental overwrite blocked")
        assertFalse(modal.saveLocalBtn.enabled, "B2 Save button disabled")
        assertFalse(modal.copyJsonBtn.enabled, "B2 Copy button disabled")
        assertFalse(modal:onSaveLocal(), "B2 onSaveLocal refused to truncate & overwrite base symbols")
        assertFalse(modal:onCopyJson(), "B2 onCopyJson refused to emit truncated incremental pack")

        -- Upstream truncated playerScan (>2000 player symbols) also preserves truncated & blocks incremental update!
        modal.playerScan.truncated = true
        modal.playerScan.items = {
            { kind = "text", text = "Only 1", x = 100, y = 100, layerID = "text-note", scale = 1, rotation = 0, anchorX = 0.5, anchorY = 0.5, minZoom = 0, maxZoom = 24, r = 0, g = 0, b = 0, a = 1, hasColor = true },
        }
        modal.existingPacks[1].pack.regions[1].symbols = { bigSyms[1] }
        modal:recomputeEffectiveExport()
        assertTrue(modal.scan.truncated == true, "B2 upstream playerScan.truncated preserved after merge")
        assertTrue(modal.scan.incrementalBlocked == true, "B2 upstream truncation blocks incremental overwrite")
        modal:close()
    end

    -- --- B3: Unactivated mod map region keeps exact original modIds & workshopId (NEVER bound to active mod #1!) ---
    do
        PackManager.reset()
        memFiles = {}
        local unactivePack = {
            schemaVersion = 1, packId = "unactive_mod_pack", name = "Unactive Mod", version = "1.0.0",
            regions = {
                {
                    id = "mystery_map",
                    name = { en = "Mystery Map", cn = "Mystery Map" },
                    scope = { type = "mod", modIds = { "NotInstalledMod", "NotInstalledAlias" }, workshopId = "12345", center = { x = 5000, y = 5000 } },
                    symbols = { { id = "s1", kind = "text", text = "KeepMe", x = 5000, y = 5000, layerID = "text-note", scale = 1.0, r = 0, g = 0, b = 0, a = 1 } },
                },
            },
        }
        assertTrue(PackManager.importFromJson(assert(Json.encode(unactivePack)), { allowOverwrite = false }), "B3 imported unactivated mod pack")

        mapSymbols = {}
        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()
        local modal = SelectionTool.openFullMapExportModal(wm)
        modal:onToggleTargetMode()
        modal:onCycleSourceMode() -- pack_only
        assertEq(modal.selectedModIdx, nil, "B3 selectedModIdx explicitly nil when base mod not activated")
        clipboardVal = ""
        assertTrue(modal:onCopyJson(), "B3 pack_only clone succeeded")
        local cloned = assert(Json.decode(clipboardVal))
        assertEq(cloned.regions[1].scope.modIds[1], "NotInstalledMod", "B3 original modId #1 preserved!")
        assertEq(cloned.regions[1].scope.modIds[2], "NotInstalledAlias", "B3 original modId alias #2 preserved!")
        assertEq(cloned.regions[1].scope.workshopId, "12345", "B3 original workshopId preserved!")
        modal:close()
    end

    -- --- I3: Missing canClientModify() on MP shared symbol fails closed (complete=false) ---
    do
        mockIsClient = true
        local noCanMod = makeSym("text", 10680, 9850, { tran = "Missing canClientModify", shared = true, localAuthor = true })
        noCanMod.canClientModify = nil
        mapSymbols = { noCanMod }
        local sc = PackExporter.scanSymbols(symAPI, nil, { fullMap = true, includeShared = true })
        assertFalse(sc.complete, "I3 missing canClientModify marks scan incomplete")
        assertEq(sc.exportedCount, 0, "I3 missing canClientModify symbol NOT exported")
        assertEq(sc.skippedByReason.can_modify_getter_error, 1, "I3 recorded can_modify_getter_error")
        mockIsClient = false
    end

    -- --- N1: applySymbolProps invokes setPosition(x, y) when x/y provided ---
    do
        local posCalls = 0
        local mockSym = makeSym("text", 100, 200, { tran = "PosTest" })
        mockSym.setPosition = function(self, nx, ny)
            posCalls = posCalls + 1
            self._x, self._y = nx, ny
        end
        Engine.applySymbolProps(mockSym, {
            x = 321, y = 654,
            r = 0, g = 0, b = 0, a = 1,
            scale = 1, rotation = 0, anchorX = 0.5, anchorY = 0.5,
            matchPerspective = false, applyZoom = true, minZoom = 0, maxZoom = 24,
        })
        assertEq(posCalls, 1, "N1 setPosition called once")
        assertEq(mockSym._x, 321, "N1 updated x")
        assertEq(mockSym._y, 654, "N1 updated y")
    end

    -- --- P3.5a.2 gates: B1 A/B snapshot mismatch, B2 API->_local consecutive saves, I1 region rename, I2 trailing newlines, N1 combo noSelectionText ---
    do
        -- B1: Disk mutated to B before modal opens, then PackManager.reload() loads B -> modal still holds A's rawSnapshot -> MUST reject!
        PackManager.reset()
        memFiles = {}
        local packA = assert(Json.encode({
            schemaVersion = 1, packId = "ab_pack", name = "AB", version = "1.0.0",
            regions = {
                { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = { { id = "s1", kind = "text", text = "A_R1", x = 100, y = 100 } } },
                { id = "r2", name = "R2", scope = { type = "vanilla", modIds = Json.array() }, symbols = { { id = "s2", kind = "text", text = "WP Gun Store", x = 200, y = 200 } } },
            },
        }))
        assertTrue(PackManager.importFromJson(packA, { allowOverwrite = false }), "P3.5a.2 B1 loaded A")
        -- External actor replaces disk file with B BEFORE modal opens (without reload yet)
        local packB = assert(Json.encode({
            schemaVersion = 1, packId = "ab_pack", name = "AB", version = "1.0.1",
            regions = {
                { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = { { id = "s1", kind = "text", text = "A_R1", x = 100, y = 100 } } },
                { id = "r2", name = "R2", scope = { type = "vanilla", modIds = Json.array() }, symbols = { { id = "s2", kind = "text", text = "EXTERNAL_B", x = 200, y = 200 } } },
            },
        }))
        memFiles["ab_pack.json"] = packB

        mapSymbols = { makeSym("text", 150, 150, { tran = "New Note" }) }
        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()
        local modal = SelectionTool.openFullMapExportModal(wm)
        modal:onToggleTargetMode()
        -- Now PackManager reloads B -> both disk & cache are B, while modal holds atomic A!
        PackManager.reload()
        assertFalse(modal:onSaveLocal(), "P3.5a.2 B1 rejected overwrite when modal held A but disk/cache became B")
        assertTrue(modal.statusIsError, "P3.5a.2 B1 showed stale base error")
        assertTrue(memFiles["ab_pack.json"]:find("EXTERNAL_B", 1, true) ~= nil, "P3.5a.2 B1 EXTERNAL_B NOT overwritten!")
        modal:close()

        -- I2: File with trailing CRLF/LF reloads cleanly and saves WITHOUT false stale error!
        PackManager.reset()
        memFiles = { ["nl_pack.json"] = packA .. "\r\n\n" }
        assertTrue(PackManager.reload(), "P3.5a.2 I2 reloaded pack with trailing newlines")
        local modalNl = SelectionTool.openFullMapExportModal(wm)
        modalNl:onToggleTargetMode()
        assertFalse(modalNl:onSaveLocal(), "P3.5a.2 I2 first click arms overwrite confirm (NOT stale error)")
        assertFalse(modalNl.statusIsError, "P3.5a.2 I2 no false stale error on trailing newlines")
        assertTrue(modalNl.pendingOverwrite ~= nil, "P3.5a.2 I2 overwrite armed cleanly")
        assertTrue(modalNl:onSaveLocal(), "P3.5a.2 I2 confirmed save succeeded")
        modalNl:close()

        -- B2 + I1: API base pack saved as _local, rename region 2 -> consecutive saves keep region 1 & rebind to renamed region!
        PackManager.reset()
        memFiles = {}
        assertTrue(PackManager.registerPack({
            schemaVersion = 1, packId = "api_multi", name = "API Multi", version = "1.2.3",
            regions = {
                { id = "r1", name = "R1", scope = { type = "vanilla", modIds = Json.array() }, symbols = { { id = "s1", kind = "text", text = "Old Warehouse", x = 100, y = 100 } } },
                { id = "r2", name = "R2", scope = { type = "vanilla", modIds = Json.array() }, symbols = { { id = "s2", kind = "text", text = "Orig R2", x = 200, y = 200 } } },
            },
        }, "api_src"), "P3.5a.2 B2 registered 2-region API pack")
        mapSymbols = { makeSym("text", 100.3, 100.2, { tran = "Updated Warehouse v2" }) }

        local modalApi = SelectionTool.openFullMapExportModal(wm)
        modalApi:onToggleTargetMode()
        assertEq(modalApi:readBoxText(modalApi.packIdBox), "api_multi_local", "P3.5a.2 B2 defaulted to _local")
        -- Save #1 creates api_multi_local.json (no overwrite confirm needed for brand-new file!)
        assertTrue(modalApi:onSaveLocal(), "P3.5a.2 B2 save #1 created api_multi_local.json")
        -- Modal MUST now be rebound to api_multi_local (version 1.2.4 -> next 1.2.5)!
        assertEq(modalApi:getSelectedBasePackEntry().packId, "api_multi_local", "P3.5a.2 B2 rebound to saved _local pack")
        assertEq(modalApi.exportVersion, "1.2.5", "P3.5a.2 B2 bumped version to 1.2.5 for save #2")

        -- Switch to region 2, rename regionId -> "renamed_r2", and save #2!
        modalApi:onCycleTargetRegion()
        modalApi:writeBoxText(modalApi.regionIdBox, "renamed_r2")
        assertFalse(modalApi:onSaveLocal(), "P3.5a.2 B2 save #2 arms overwrite")
        assertTrue(modalApi:onSaveLocal(), "P3.5a.2 B2 save #2 succeeded")

        local savedLocal = assert(Json.decode(memFiles["api_multi_local.json"]))
        assertEq(savedLocal.version, "1.2.5", "P3.5a.2 B2 version is 1.2.5")
        assertEq(savedLocal.regions[1].symbols[1].text, "Updated Warehouse v2", "P3.5a.2 B2 region 1 update PRESERVED after save #2!")
        assertEq(savedLocal.regions[2].id, "renamed_r2", "P3.5a.2 I1 renamed_r2 saved")
        assertEq(modalApi:getSelectedBaseRegion().id, "renamed_r2", "P3.5a.2 I1 rebound to renamed_r2 (NOT r1!)")
        clipboardVal = ""
        assertTrue(modalApi:onCopyJson(), "P3.5a.2 I1 copy JSON after rename succeeds with zero duplicate-id ErrBuild")
        modalApi:close()

        -- N1: Unactivated mod map clears ISComboBox default selected=1 to 0 and sets noSelectionText!
        local prevCombo = ISComboBox
        ISComboBox = {}
        ISComboBox.__index = ISComboBox
        function ISComboBox:new(x, y, w, h, target, onChange)
            return setmetatable({ x = x, y = y, width = w, height = h, target = target, onChange = onChange, options = {}, selected = 1, noSelectionText = "" }, self)
        end
        function ISComboBox:initialise() end
        function ISComboBox:addOption(t) self.options[#self.options + 1] = { text = t }; self.selected = 1 end
        function ISComboBox:addOptionWithData(t, d) self.options[#self.options + 1] = { text = t, data = d }; self.selected = 1 end
        function ISComboBox:clear() self.options = {} end
        function ISComboBox:setSelected(i) self.selected = i end
        function ISComboBox:getSelected() return self.selected end
        function ISComboBox:setEnabled(en) self.disabled = not en end

        PackManager.reset()
        memFiles = {}
        assertTrue(PackManager.importFromJson(assert(Json.encode({
            schemaVersion = 1, packId = "n1_unactive", name = "N1", version = "1.0.0",
            regions = { { id = "m_u", name = "MU", scope = { type = "mod", modIds = { "MissingModX" }, workshopId = "999" }, symbols = { { id = "s1", kind = "text", text = "X", x = 10, y = 10 } } } },
        })), { allowOverwrite = false }), "P3.5a.2 N1 imported unactivated mod pack")

        local modalN1 = SelectionTool.openFullMapExportModal(wm)
        modalN1:onToggleTargetMode()
        assertEq(modalN1.modCombo.selected, 0, "P3.5a.2 N1 modCombo selected cleared to 0 (not wrong active mod #1)")
        assertEq(modalN1.modCombo.noSelectionText, "MissingModX", "P3.5a.2 N1 noSelectionText displays original modId")
        modalN1:close()
        ISComboBox = prevCombo
    end
end)

Storage.resetBackend()
PackManager.reset()
print("ALL " .. tostring(passed) .. " P3.5a.1 RUNTIME TESTS PASSED!")
