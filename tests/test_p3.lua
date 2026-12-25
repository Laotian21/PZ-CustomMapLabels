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
function ISScrollingListBox:addItem(text, data, tip) table.insert(self.items, { text = text, item = data, tooltip = tip }) end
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
    function s:setTranslatedText(t) self._untran = nil; self._tran = t end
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
    onMouseDownOutside = function() return false end,
    onMouseMove = function(self) return true end,
    onMouseMoveOutside = function(self,dx,dy) return self:onMouseMove(dx,dy) end,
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
    setVisible = function(self,v) self.visible=v end,
    onJoypadDown = function(self,button,data,extra)
        self.joyCalls=(self.joyCalls or 0)+1
        if button==Joypad.BButton then
            if self.stashMapUI and self.stashMapUI.visible then self:closeStashMap();return "stash" end
            return self:close()
        end
        return data,extra
    end,
    close = function(self) self:setVisible(false) end,
}

-- Keep an unhooked template for tests that install hooks in a different order.
local vanillaWorldMap = {}
for name, method in pairs(ISWorldMap) do vanillaWorldMap[name] = method end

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
    function m:drawLine(texture, x1, y1, x2, y2, thickness, a, r, g, b)
        assertEq(texture, nil, "B42 untextured lines need a nil texture before coordinates")
        assertTrue(type(x1) == "number" and type(y1) == "number"
            and type(x2) == "number" and type(y2) == "number", "drawLine coordinates")
        assertTrue(type(thickness) == "number" and thickness > 0, "drawLine thickness")
        assertTrue(type(a) == "number" and type(r) == "number"
            and type(g) == "number" and type(b) == "number", "drawLine ARGB")
        linesDrawn = linesDrawn + 1
    end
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
local PackEditor = require("CML_PackEditor")
ISWorldMapSymbolTool = {
    syncMapItem = function(self) self.syncCount = (self.syncCount or 0) + 1; return self.syncCount end,
}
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

if CML_BENCH then
    getTimestampMs=benchClock
    CML_BENCH({
        make=makeSym,api=symAPI,outline=function() end,
        reset=function(overlap)
            mapSymbols={}
            mockActiveMods=overlap and {"TopMod","OtherMod"} or {"TopMod"}
            getLotDirectories=function()
                if overlap then return {"Top","Other","Muldraugh, KY"} end
                return {"Top","Muldraugh, KY"}
            end
            getMapFoldersForMod=function(id) return {id=="TopMod" and "Top" or "Other"} end
            getMapInfo=function(dir) return {title=dir} end
            listFilesInModDirectory=function()
                local files={}
                for x=38,43 do for y=35,39 do files[#files+1]=x.."_"..y..".lotheader" end end
                return files
            end
            return makeMockWorldMap(),mapSymbols,mapAPI
        end,
    })
    return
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
    local initialMouse=isMouseButtonDown
    isMouseButtonDown=function(i) return i==2 end
    assertTrue(SelectionTool.start(wm), "SelectionTool started")
    assertTrue(wm._cmlSelectionSession.middleHeld,"opening selection consumes a held middle press")
    isMouseButtonDown=function() return false end
    wm:render()
    isMouseButtonDown=initialMouse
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

    local oldMouse, held, moves = isMouseButtonDown, false, 0
    isMouseButtonDown = function(i) return held and i == 2 end
    mapAPI.getCenterWorldX = function() return 10100 end
    mapAPI.getCenterWorldY = function() return 9400 end
    mapAPI.centerOn = function(_,x,y)
        moves=moves+1
        assertEq(x,9900,"middle pan X")
        assertEq(y,9450,"middle pan Y")
    end
    local session = wm._cmlSelectionSession
    session.statusMsg=string.rep("selection",30)
    session.toolbar:render()
    assertTrue(#session.toolbar.hintLayout.lines>1)
    assertEq(table.concat(session.toolbar.hintLayout.lines),session.statusMsg)
    session.statusMsg=nil
    session.toolbar:render()
    held, wm._mx, wm._my = true, 260, 360
    wm:render()
    wm._mx,wm._my = 280,355
    wm:render()
    assertEq(moves,1)
    assertTrue(SelectionTool.onWorldMapMouseWheel(wm),"wheel locked during pan")
    wm:onMouseDown(280,355)
    wm:onRightMouseDown(280,355)
    wm:onRightMouseUp(280,355)
    assertEq(#session.penVertices,3,"middle pan preserves pen vertices")
    assertEq(#session.ops,1,"committed rectangle retained")
    held=false
    wm:render()
    assertEq(session.middlePan,nil,"release without movement")
    held, wm._mx,wm._my=true,session.toolbar.x+2,session.toolbar.y+2
    wm:render()
    wm._mx,wm._my=280,355
    wm:render()
    assertEq(session.middlePan,nil,"toolbar press cannot start pan")
    held=false
    wm:render()
    isMouseButtonDown = oldMouse
    mapAPI.getCenterWorldX,mapAPI.getCenterWorldY,mapAPI.centerOn=nil,nil,nil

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

    -- Focus -> modal -> selection. A single release must not consume two layers.
    mockClockMs = 5000
    modal.authorBox:focus()
    modal.authorBox:onOtherKey(Keyboard.KEY_ESCAPE)
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(SelectionTool.isExportModalOpen(wm), "textbox ESC only blurs")
    mockClockMs=5300
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertFalse(SelectionTool.isExportModalOpen(wm), "second ESC closes export modal")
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
        local savedMap, savedInstance = ISWorldMap, ISWorldMap_instance
        local savedDebugFlag = CustomMapLabels._debugToolInstalled
        local savedPacksFlag = CustomMapLabels._packsHooksInstalled
        ISWorldMap = {}
        for name, method in pairs(vanillaWorldMap) do ISWorldMap[name] = method end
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
        ISWorldMap, ISWorldMap_instance = savedMap, savedInstance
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
    assertTrue(modal._cmlFrame and modal._cmlFrame.native,"export uses the shared native frame")
    assertTrue(modal.optionTickBox ~= nil, "native ISTickBox used for export options")
    assertTrue(modal.modCombo ~= nil, "native ISComboBox used for mod map selection")
    assertTrue(modal.formScrollPanel ~= nil, "I2 scrollable form panel created")
    assertTrue(modal.formScrollPanel._hasScrollBars == true, "I2 scrollbars enabled when 800x600 viewport clamps modal height")
    assertTrue(modal.formScrollPanel.y + modal.formScrollPanel.height <= modal.dividerY, "I2 form panel never overlaps footer divider/status")
    local form,field=modal.formScrollPanel,modal.packIdBox
    local originalId=field:getText()
    form:setYScroll(-field.y-1)
    form:prerender()
    assertFalse(field:isVisible(),"partly clipped export input is not interactive")
    form:setYScroll(-field.y)
    form:prerender()
    assertTrue(field:isVisible(),"input returns as a complete row")
    assertEq(field:getText(),originalId,"scrolling does not change export data")
    form:setYScroll(0)
    form:prerender()

    -- Verify zero label/field overlap and zero button overlap under vanilla ISButton min-width rule at 800x600!
    assertEq(modal.packIdBox.x,modal.layoutPad,"full-width field")
    assertEq(#modal.formLabels,12,"one heading per form row")
    for _,heading in ipairs(modal.formLabels) do
        local field=modal.rowY[heading.key] or modal[heading.key.."RowY"]
        assertTrue(heading.y+#heading.lines*31<=field,"no label overlap: "..heading.key)
    end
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

    -- Focus and the owned shared popup consume separate taps.
    modal.modCombo.expanded = true
    sharedPopup.parentCombo = modal.modCombo
    modal.authorBox:focus()
    modal.authorBox:onOtherKey(Keyboard.KEY_ESCAPE)
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(modal.modCombo.expanded,"first tap only releases focus")
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertFalse(modal.modCombo.expanded, "next tap collapses owned popup")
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

        -- Player drew 2 notes in Muldraugh. The changed text remains distinct
        -- because proximity alone cannot prove the authored source was edited.
        --   (10680.6, 9850.4) -> nearby, changed body (COEXISTS)
        --   (10710, 9860)     -> brand new note (ADDS it!)
        mapSymbols = {
            makeSym("text", 10680.6, 9850.4, { tran = "Updated Warehouse v2" }),
            makeSym("text", 10710, 9860, { tran = "New Clinic" }),
        }

        local wm = makeMockWorldMap()
        ISWorldMap_instance = wm
        wm:createChildren()

        local reads=0
        local scale=mapSymbols[1].getScale
        mapSymbols[1].getScale=function(self) reads=reads+1;return scale(self) end
        -- Standalone Full-Map Export Modal (WITHOUT entering Selection Mode: s.active == false!)
        local modal = SelectionTool.openFullMapExportModal(wm)
        assertTrue(modal ~= nil and modal.fullMapMode == true, "standalone full-map export modal opened")
        assertEq(reads,1,"frozen snapshot does not re-read style for an unused outline")
        assertTrue(modal.playerScan.items[1].fp==nil)
        mapSymbols[1].getScale=scale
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

        -- The review and locator own input even when the export form is hidden.
        do
            local originalState,top = modal._cmlConflictState,nil
            local function raise(self) top=self end
            local panel,locator={bringToTop=raise},{bringToTop=raise}
            modal._cmlConflictState={panel=panel}
            modal:setVisible(false)
            assertTrue(SelectionTool.hasReview(wm) and SelectionTool.isExportModalOpen(wm))
            assertTrue(wm:isKeyConsumed(Keyboard.KEY_RETURN))
            assertTrue(wm:onMouseDown(200,200) and top==panel)
            assertTrue(wm:onRightMouseDown(200,200) and wm:onRightMouseUp(200,200))
            assertTrue(wm:onMouseWheel(1) and not mapWheelZoomed and not mapPanDragged)
            modal._cmlConflictState.locator=locator
            assertTrue(wm:onMouseDown(200,200) and top==locator)
            assertTrue(SelectionTool.onKeyPress(wm,1))
            modal._cmlConflictState.locator=nil
            assertTrue(SelectionTool.onKeyRelease(wm,1))
            assertEq(modal._cmlConflictState.panel,panel,"same tap cannot dismiss the next layer")
            assertFalse(modal:isVisible(),"review must not resurrect its hidden parent")
            modal._cmlConflictState=originalState
            modal:setVisible(true)
        end

        -- Switch target to Update Existing Pack -> auto-selects multi_town_guide & merge_pack & bumps version to 1.2.4!
        -- New destination: choose a read-only source without populating target fields.
        local originalId = modal:readBoxText(modal.packIdBox)
        modal:writeBoxText(modal.authorBox,"Me")
        modal:onCycleSourceMode()
        assertEq(modal:readBoxText(modal.authorBox),"Mapper","source credit suggested")
        assertEq(modal.sourceMode, "merge_pack")
        assertEq(modal.scan.replacedCount, 0, "changed nearby text is retained")
        assertEq(modal.scan.addedCount, 2, "changed and new text coexist")
        modal:onCycleSourceMode()
        modal:onCycleTargetRegion()
        assertEq(modal:readBoxText(modal.packIdBox), originalId)
        assertEq(modal.scan.exportedCount, 2)
        modal:writeBoxText(modal.packIdBox, "multi_town_guide")
        assertFalse(modal:onSaveLocal(), "no overwrite of source")
        modal:writeBoxText(modal.packIdBox, "slice_guide")
        local slice = assert(PackExporter.buildPackDto(modal.scan.items, modal:collectMeta()))
        assertEq(#slice.regions, 1)
        assertEq(slice.author,"Mapper")
        assertEq(slice.requiredIconMods[1].workshopId, "2701170568")
        modal:onCycleTargetRegion()
        local oldSession = modal.session
        modal.fullMapMode = false
        modal.session = { ops = { PackExporter.makeRectOp("add",10600,9800,10800,10000),
            PackExporter.makeRectOp("sub",10688,9851,10700,9860) } }
        modal:recomputeEffectiveExport()
        assertEq(modal.scan.exportedCount, 1, "outside and subtracted symbols excluded")
        assertEq(modal.scan.items[1].text, "Old Warehouse")
        local readPack = Storage.readPack
        Storage.readPack = function() return "external edit" end
        assertFalse(modal:onSaveLocal(), "stale source")
        Storage.readPack = readPack
        assertTrue(modal:onSaveLocal(), "save new independent slice")
        assertEq(modal:getSelectedBasePackEntry().packId, "multi_town_guide")
        assertEq(PackManager.getPack("slice_guide").symbolCount, 1)
        assertEq(PackManager.getPack("multi_town_guide").symbolCount, 5)
        modal.fullMapMode = true
        modal.session = oldSession
        modal:onCycleSourceMode()
        assertEq(modal:readBoxText(modal.authorBox),"Me","restore player credit")
        modal:writeBoxText(modal.packIdBox, originalId)
        modal:onToggleTargetMode()
        assertEq(modal.targetMode, "update", "switched to update existing pack")
        assertEq(modal.sourceMode, "merge_pack", "defaulted to merge_pack mode")
        assertEq(modal.exportVersion, "1.2.4", "patch version auto-bumped 1.2.3 -> 1.2.4")
        assertEq(modal.scan.baseCount, 3, "base region had 3 symbols")
        assertEq(modal.scan.replacedCount, 0, "changed nearby text is not assumed to be an edit")
        assertEq(modal.scan.addedCount, 2, "changed and new text coexist")
        assertEq(modal.scan.keptCount, 3, "all original base symbols are retained")
        assertEq(modal.scan.exportedCount, 5, "merged region total = 5")

        -- Copy JSON and verify BOTH muldraugh (updated) AND west_point (preserved untouched + icon mod kept!)
        clipboardVal = ""
        assertTrue(modal:onCopyJson(), "incremental merged JSON copied")
        local parsed = assert(Json.decode(clipboardVal))
        assertEq(parsed.version, "1.2.4", "exported version is 1.2.4")
        assertEq(#parsed.regions, 2, "unmodified west_point region preserved!")
        assertEq(parsed.regions[1].id, "muldraugh", "region 1 is muldraugh")
        assertEq(#parsed.regions[1].symbols, 5, "muldraugh keeps the nearby changed text")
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
        wm:onKeyRelease(Keyboard.KEY_ESCAPE)
        assertTrue(SelectionTool.isExportModalOpen(wm),"standalone first ESC only blurs")
        mockClockMs=9300
        wm:onKeyRelease(Keyboard.KEY_ESCAPE)
        assertFalse(SelectionTool.isExportModalOpen(wm), "standalone modal closed by second ESC")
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
        assertFalse(modal:onCopyJson(), "B1 stale base cannot be copied after external change")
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
        local sawOldWarehouse, sawUpdatedWarehouse = false, false
        for _, symbol in ipairs(savedLocal.regions[1].symbols) do
            if symbol.text == "Old Warehouse" then sawOldWarehouse = true end
            if symbol.text == "Updated Warehouse v2" then sawUpdatedWarehouse = true end
        end
        assertEq(#savedLocal.regions[1].symbols, 2, "P3.5a.2 B2 region 1 keeps both ambiguous-origin labels after save #2")
        assertTrue(sawOldWarehouse, "P3.5a.2 B2 original region 1 label remains")
        assertTrue(sawUpdatedWarehouse, "P3.5a.2 B2 new region 1 label remains after save #2")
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

-- =========================================================================
-- Test 11: AMMS & MapSymbolsPlus Exact Icon Attribution + Manual Workshop ID Fallback
-- =========================================================================

runTest("11. AMMS / MapSymbolsPlus exact attribution + manual Workshop ID fallback", function()
    local fakeDefLookup = function(sid)
        -- Both AMMS and MapSymbolsPlus live under vanilla media/ui/LootableMaps/ (no mod directory segment!)
        return {
            getTexturePath = function()
                return "media/ui/LootableMaps/" .. tostring(sid) .. ".png"
            end,
        }
    end
    local items = {
        { kind = "texture", symbolId = "AmmSCar_1", x = 100, y = 100 },
        { kind = "texture", symbolId = "AmmSTool_20", x = 110, y = 100 },
        { kind = "texture", symbolId = "MGasStation", x = 120, y = 100 },
        { kind = "texture", symbolId = "MSafehouse", x = 130, y = 100 },
        { kind = "texture", symbolId = "MysteryMod_Icon99", x = 140, y = 100 },
    }
    local analysis = PackExporter.analyzeCustomIcons(items, {
        getSymbolDefFn = fakeDefLookup,
        activatedMods = {},
    })
    assertEq(#analysis.requiredIconMods, 2, "Attributed both AMMS and MapSymbolsPlus without mod folder segments")
    assertEq(analysis.requiredIconMods[1].modId, "AMMS_Standalone", "AMMS attributed")
    assertEq(analysis.requiredIconMods[1].workshopId, "3020323164", "AMMS Workshop ID")
    assertEq(#analysis.requiredIconMods[1].symbolIds, 2, "AMMS matched 2 icons")
    assertEq(analysis.requiredIconMods[2].modId, "MapSymbolsPlusDeonHand", "MapSymbolsPlus attributed")
    assertEq(analysis.requiredIconMods[2].workshopId, "3399645148", "MapSymbolsPlus Workshop ID")
    assertEq(#analysis.requiredIconMods[2].symbolIds, 2, "MapSymbolsPlus matched 2 icons")
    assertEq(#analysis.unattributedIcons, 1, "Unknown icon remains unattributed")
    assertEq(analysis.unattributedIcons[1], "MysteryMod_Icon99", "Unknown icon ID preserved")

    -- Manual Workshop ID fallback in ExportPackWindow
    PackManager.reset()
    memFiles = {}
    mapSymbols = {
        makeSym("texture", 10680, 9850, { symId = "MysteryMod_Icon99" }),
    }
    local wm = makeMockWorldMap()
    ISWorldMap_instance = wm
    wm:createChildren()
    local modal = SelectionTool.openFullMapExportModal(wm)
    assertTrue(modal ~= nil, "Opened export modal for unknown icon test")
    modal:writeBoxText(modal.extraIconWidBox, "not_numeric")
    assertFalse(modal:onCopyJson(), "Non-numeric Extra Icon Workshop ID rejected")
    assertTrue(modal.statusIsError, "Error status set on invalid Extra Icon Workshop ID")

    modal:writeBoxText(modal.extraIconWidBox, "987654321")
    clipboardVal = ""
    assertTrue(modal:onCopyJson(), "Valid numeric Extra Icon Workshop ID accepted")
    local exported = assert(Json.decode(clipboardVal))
    assertTrue(exported.requiredIconMods ~= nil and #exported.requiredIconMods == 1, "Fallback Workshop mod recorded")
    assertEq(exported.requiredIconMods[1].workshopId, "987654321", "Fallback Workshop ID matches")
    assertEq(exported.requiredIconMods[1].symbolIds[1], "MysteryMod_Icon99", "Unattributed icon attached to fallback mod")
    modal:close()
end)

-- =========================================================================
-- Test 12: P3.5b Per-Region Lock / Unlock In-Place Editing Workflow
-- =========================================================================

runTest("12. P3.5b unlock/edit/diff/crash-recovery/save/discard/API-fork & personal note protection", function()
    local memEditLock = nil
    Storage.setBackend({
        kind = "mem_p35b",
        listPacks = function()
            local list = {}
            for k, _ in pairs(memFiles) do list[#list + 1] = k end
            table.sort(list)
            return list
        end,
        readPack = function(fname) return memFiles[fname] end,
        writePack = function(fname, content) memFiles[fname] = content; return true end,
        deletePack = function(fname) memFiles[fname] = nil; return true end,
        readStates = function() return memStates end,
        writeStates = function(content) memStates = content; return true end,
        readEditingLock = function() return memEditLock end,
        writeEditingLock = function(content)
            if content == "{}" then memEditLock = nil else memEditLock = content end
            return true
        end,
    })
    PackManager.reset()
    memFiles = {}
    memStates = nil
    memEditLock = nil
    mapSymbols = {}
    Engine.resetSession()

    -- Create a 2-region pack (r1 in Muldraugh + r2 in West Point) with 1 missing icon in r1
    local initPack = {
        schemaVersion = 1,
        packId = "edit_pack",
        name = { en = "Edit Pack", cn = "Edit Pack" },
        author = "Tester",
        version = "1.0.0",
        regions = {
            {
                id = "r1",
                name = { en = "Region 1", cn = "Region 1" },
                scope = { type = "global", modIds = Json.array(), center = { x = 10680, y = 9850 } },
                symbols = {
                    { id = "t1", kind = "text", text = "Gas Station", x = 10680, y = 9850, layerID = "text-note", scale = 1.0, r = 0, g = 0, b = 0, a = 1 },
                    { id = "t2", kind = "text", text = "Old Clinic", x = 10720, y = 9880, layerID = "text-note", scale = 1.0, r = 0, g = 0, b = 0, a = 1 },
                    { id = "i1", kind = "texture", symbolId = "House", x = 10690, y = 9860, scale = 1.0, r = 1, g = 0, b = 0, a = 1 },
                    { id = "m1", kind = "texture", symbolId = "UninstalledIcon_XYZ", x = 10700, y = 9870, scale = 1.0, r = 1, g = 1, b = 1, a = 1 },
                },
            },
            {
                id = "r2",
                name = { en = "Region 2", cn = "Region 2" },
                scope = { type = "vanilla", modIds = Json.array(), center = { x = 11900, y = 6900 } },
                symbols = {
                    { id = "r2_1", kind = "text", text = "WP Preserve Me", x = 11905.25, y = 6905.75, layerID = "text-note", scale = 1.2, r = 0, g = 0, b = 0, a = 1 },
                },
            },
        },
    }
    assertTrue(PackManager.importFromJson(assert(Json.encode(initPack)), { allowOverwrite = false }), "Imported edit_pack")
    assertTrue(PackManager.setPackAndRegionEnabled("edit_pack", true, "r1", true), "Enabled r1")
    assertTrue(PackManager.setRegionEnabled("edit_pack", "r2", true), "Enabled r2")

    -- Add pre-existing personal note inside r1's editBounds!
    local personalNote = makeSym("text", 10685, 9855, { tran = "My Personal Stash", user = true })
    mapSymbols = { personalNote }
    local wm = makeMockWorldMap()
    ISWorldMap_instance = wm
    wm:createChildren()

    -- Unlock r1
    local okU, errU, infoU = PackEditor.unlockRegion(wm, "edit_pack", "r1")
    assertTrue(okU, "unlockRegion r1 succeeded: " .. tostring(errU))
    assertEq(infoU.spawned, 3, "Spawned 3 defined symbols (2 text + 1 defined texture)")
    assertEq(infoU.preservedMissing, 1, "Preserved 1 uninstalled icon safely instead of dropping")
    assertTrue(memEditLock ~= nil, "editing_lock.json persisted to storage")
    assertTrue(PackEditor.isEditing(), "PackEditor reports active editing")
    assertTrue(PackManager.isRegionEditing("edit_pack", "r1"), "PackManager reports r1 editing")
    assertFalse(PackManager.isRegionEditing("edit_pack", "r2"), "r2 is NOT editing")

    -- Exercise the actual world map render hook with an active editing lock.
    linesDrawn = 0
    wm:render()
    assertEq(linesDrawn, 4, "editing area draws all four edges via B42 drawLine")
    -- A map child stays above the map when a vanilla annotation tool takes focus.
    do
        local banner = wm._cmlEditBanner
        assertTrue(banner and not banner.inUIManager, "HUD is not a floating top-level window")
        local oldH=banner.height
        banner.statusMsg=string.rep("abcdefgh",36)
        banner:render()
        assertTrue(banner.height>oldH)
        assertEq(table.concat(banner.statusLayout.lines),banner.statusMsg)
        banner.statusMsg=nil
        banner.lastDiff=nil
        local function childCount()
            local n = 0
            for _, child in ipairs(wm.children) do if child == banner then n = n + 1 end end
            return n
        end
        assertEq(childCount(), 1, "HUD belongs to map")
        local tool = setmetatable({ mapUI = wm }, { __index = ISWorldMapSymbolTool })
        wm.symbolsUI.currentTool = tool
        local initialCount = #mapSymbols
        for i = 1, 105 do
            mapSymbols[#mapSymbols + 1] = makeSym("texture", 14000 + i, 9855, {symId = "House"})
        end
        local reads, originalGet = 0, symAPI.getSymbolByIndex
        symAPI.getSymbolByIndex = function(self, index)
            reads = reads + 1
            return originalGet(self, index)
        end
        local function tick()
            mockClockMs = mockClockMs + 300
            local prev = reads
            local diff = banner:refreshDiffIfNeeded(false)
            assertTrue(reads - prev <= PackEditor.PREVIEW_BATCH_SIZE, "preview obeys per-frame budget")
            return diff
        end
        local preview
        for i = 1, 8 do preview = tick() end
        assertTrue(preview and preview.ok and preview.complete, "batched HUD completes")
        assertEq(reads, #mapSymbols, "single batched pass")
        reads = 0
        for i = 1, 20 do tick() end
        assertEq(reads, 0, "no idle rescan")
        local changed
        for _, v in ipairs(mapSymbols) do if v._tran == "Gas Station" and v._user then changed = v end end
        changed._tran = "New Clinic"
        assertEq(tool:syncMapItem(), 1, "vanilla sync still runs once")
        tool.dragging = changed
        tick()
        tool.dragging = nil
        wm.dragging = true
        tick()
        wm.dragging = false
        tool.modal = {}
        tick()
        tool.modal = nil
        tick()
        local getZoom = mapAPI.getZoomF
        mapAPI.getZoomF = function() return 13 end
        tick()
        mapAPI.getZoomF = getZoom
        tick()
        assertEq(reads, 0, "no drag, dialog, or zoom scans")
        for i = 1, 8 do preview = tick() end
        assertEq(preview.modified, 1, "same-count note edits invalidate HUD")
        assertEq(reads, #mapSymbols, "exactly one more preview pass")
        assertTrue(preview.draftRecords[1].sym == nil, "no Java symbol cached across frames")
        assertTrue(PackEditor.syncBanner(wm) == banner and childCount() == 1, "no duplicate child")
        changed._tran = "Gas Station"
        symAPI.getSymbolByIndex = originalGet
        while #mapSymbols > initialCount do table.remove(mapSymbols) end
        wm.symbolsUI.currentTool = nil
        PackEditor.closeBanner(wm)
        assertEq(childCount(), 0, "close removes map child")
        wm:render()
        assertTrue(wm._cmlEditBanner ~= nil, "reopen restores HUD")
    end

    -- Active read-only collector skips r1 while keeping r2!
    local activeRo = PackManager.collectActiveSymbols({})
    assertEq(#activeRo, 1, "Only r2 read-only symbol active while r1 is unlocked")
    assertEq(activeRo[1].regionId, "r2", "Active read-only symbol belongs to r2")

    -- Delete pack & SelectionTool blocked while editing
    local delOk = PackManager.deleteFilePack("edit_pack")
    assertFalse(delOk, "Cannot delete pack while region is unlocked for editing")
    assertFalse(SelectionTool.start(wm), "SelectionTool.start blocked while editing")
    assertEq(SelectionTool.openFullMapExportModal(wm), nil, "FullMapExport blocked while editing")

    -- Simulate player edits with vanilla tools:
    -- 1) Modify "Gas Station" -> "Gas Station v2" (same coord)
    -- 2) Delete "Old Clinic"
    -- 3) Add brand-new "Police Armory"
    for i = #mapSymbols, 1, -1 do
        local s = mapSymbols[i]
        if s:isText() and s:getTranslatedText() == "Gas Station" then
            s._tran = "Gas Station v2"
        elseif s:isText() and s:getTranslatedText() == "Old Clinic" then
            table.remove(mapSymbols, i)
        end
    end
    local addedArmory = symAPI:addTranslatedText("Police Armory", "text-note", 10750, 9900)
    if wm._cmlPackCanvas then PackEditor.registerDraftRef(symAPI, addedArmory) end

    -- Compute diff before crash recovery
    local diff1 = PackEditor.computeEditDiff(wm)
    assertTrue(diff1.ok and diff1.complete, "computeEditDiff ok & complete")
    assertEq(diff1.added, 1, "diff added = 1 (Police Armory)")
    assertEq(diff1.modified, 1, "diff modified = 1 (Gas Station -> v2)")
    assertEq(diff1.deleted, 1, "diff deleted = 1 (Old Clinic)")
    assertEq(diff1.unchanged, 1, "diff unchanged = 1 (House)")
    assertEq(diff1.preservedMissing, 1, "diff preservedMissing = 1 (UninstalledIcon_XYZ)")
    assertEq(diff1.totalRegionSymbols, 4, "totalRegionSymbols = 3 draft + 1 preserved missing = 4 (personal note excluded!)")

    -- Simulate game restart / crash recovery: reset PackManager + reload from storage!
    PackManager.reset()
    assertTrue(PackManager.reload(), "Reloaded after simulated game restart")
    assertTrue(PackManager.isRegionEditing("edit_pack", "r1"), "editing_lock.json recovered across restart!")
    local activeAfterRestart = PackManager.collectActiveSymbols({})
    assertEq(#activeAfterRestart, 1, "Zero double-ghosting after restart: r1 stays suppressed!")

    -- Save & Relock!
    local okSave, errSave = PackEditor.saveAndRelock(wm)
    assertTrue(okSave, "saveAndRelock succeeded: " .. tostring(errSave))
    assertEq(memEditLock, nil, "editing_lock.json cleared after saveAndRelock")
    assertFalse(PackEditor.isEditing(), "PackEditor no longer editing")

    -- Verify saved pack file: version bumped 1.0.0 -> 1.0.1, r1 updated + missing icon preserved, r2 lossless, personal note NOT in pack!
    local savedPack = assert(Json.decode(memFiles["edit_pack.json"]))
    assertEq(savedPack.version, "1.0.1", "Patch version bumped to 1.0.1")
    assertEq(#savedPack.regions, 2, "Both regions preserved")
    assertEq(savedPack.regions[1].scope.type,"global","editing lock retains global scope after restart")
    assertEq(savedPack.regions[2].symbols[1].text, "WP Preserve Me", "Unmodified r2 preserved")
    assertEq(savedPack.regions[2].symbols[1].x, 11905.25, "Unmodified r2 exact float preserved")

    local sawGasV2, sawArmory, sawOldClinic, sawMissing, sawPersonalInPack = false, false, false, false, false
    for _, s in ipairs(savedPack.regions[1].symbols) do
        if s.text == "Gas Station v2" then sawGasV2 = true end
        if s.text == "Police Armory" then sawArmory = true end
        if s.text == "Old Clinic" then sawOldClinic = true end
        if s.symbolId == "UninstalledIcon_XYZ" then sawMissing = true end
        if s.text == "My Personal Stash" then sawPersonalInPack = true end
    end
    assertTrue(sawGasV2, "Modified Gas Station v2 saved")
    assertTrue(sawArmory, "Added Police Armory saved")
    assertFalse(sawOldClinic, "Deleted Old Clinic removed from pack")
    assertTrue(sawMissing, "Uninstalled icon preserved safely on save!")
    assertFalse(sawPersonalInPack, "Player personal note NEVER leaked into saved pack!")

    -- Verify map symbols after relock: personalNote STILL ALIVE (userDefined=true), zero draft userDefined symbols left!
    local userNotesLeft = {}
    for _, s in ipairs(mapSymbols) do
        if s:isUserDefined() then
            userNotesLeft[#userNotesLeft + 1] = s:isText() and s:getTranslatedText() or s:getSymbolID()
        end
    end
    assertEq(#userNotesLeft, 1, "Only 1 userDefined symbol remains on map")
    assertEq(userNotesLeft[1], "My Personal Stash", "Player personal note 100% preserved after draft cleanup!")

    -- Test Discard & Relock preserves personal notes and reverts draft changes
    local okU2, errU2 = PackEditor.unlockRegion(wm, "edit_pack", "r1")
    assertTrue(okU2, "Second unlock succeeded: " .. tostring(errU2))
    local throwaway = symAPI:addTranslatedText("Throwaway Edit", "text-note", 10760, 9910)
    if wm._cmlPackCanvas then PackEditor.registerDraftRef(symAPI, throwaway) end
    local okDisc, errDisc = PackEditor.discardAndRelock(wm)
    assertTrue(okDisc, "discardAndRelock succeeded: " .. tostring(errDisc))
    assertEq(memEditLock, nil, "Lock cleared after discard")
    local userAfterDiscard = {}
    for _, s in ipairs(mapSymbols) do
        if s:isUserDefined() then
            userAfterDiscard[#userAfterDiscard + 1] = s:isText() and s:getTranslatedText() or s:getSymbolID()
        end
    end
    assertEq(#userAfterDiscard, 1, "All draft symbols cleaned on discard")
    assertEq(userAfterDiscard[1], "My Personal Stash", "Personal note preserved on discard")

    do
        assertTrue(PackEditor.unlockRegion(wm,"edit_pack","r1"),"open isolated copy test")
        local review=PackEditor.computeEditDiff(wm,{strictDisk=true})
        local initial=PackManager.getCurrentEditingLockSummary()
        local original=Storage.readPack(initial.sourceId)
        local banner=wm._cmlEditBanner
        local reviewed=false
        local sample={ok=true,added=0,modified=1,deleted=1,deletedLabels={"Private"},
            modifiedItems={{before={text="Old",x=1,y=2},after={text="New",x=3,y=2}}}}
        local popup=require("CML_PackDiffReview")
        assertTrue(popup.open(banner,sample,function() reviewed=true end))
        local panel=banner._cmlPackDiffReview
        panel:prerender();panel:render()
        assertFalse(panel.okBtn.enabled,"explicit deletion must be checked")
        panel.okBtn.onclick()
        assertFalse(reviewed,"unchecked callback cannot bypass deletion gate")
        for _,a in ipairs(panel.actions) do
            assertTrue(a.button.x>=0 and a.button.x+a.button.width<=panel.width,"review action within frame")
        end
        panel.deleteBtn.onclick()
        assertTrue(panel.okBtn.enabled,"checked deletion enables confirmation")
        panel.okBtn.onclick()
        assertTrue(reviewed and not popup.isOpen(banner),"confirmation closes review")
        assertFalse(PackEditor.saveCopy(wm,{expectedSessionId=initial.sessionId,expectedSig="stale"}),"stale copy rejected")
        assertTrue(memEditLock~=nil,"stale copy keeps lock")
        local write=Storage.writePack
        Storage.writePack=function() return false,"simulated write error" end
        assertFalse(PackEditor.saveAndRelock(wm,{expectedSessionId=initial.sessionId,expectedSig=review.sig}),"failed reviewed write")
        Storage.writePack=write
        assertEq(PackManager.getCurrentEditingLockSummary().phase,"EDITING","proven unwritten draft can fork")
        memFiles[initial.sourceId]=original.." "
        banner:onSaveAndRelock()
        assertTrue(banner._cmlPackDiffReview.copyBtn and not banner._cmlPackDiffReview.okBtn,"conflict prevents overwrite")
        assertTrue(popup.handleEscape(banner),"escape closes conflict review")
        assertFalse(PackEditor.saveAndRelock(wm,{expectedSessionId=initial.sessionId,expectedSig=review.sig}),"external edit prevents overwrite")
        local okCopy,whyCopy,resultCopy=PackEditor.saveCopy(wm,{expectedSessionId=initial.sessionId,expectedSig=review.sig})
        assertTrue(okCopy,"save copy: "..tostring(whyCopy))
        assertEq(Storage.readPack(initial.sourceId),original.." ","copy never changes external edit")
        memFiles[initial.sourceId]=original
        PackManager.reload()
        assertEq(memEditLock,nil,"verified fork closes lock")
        assertEq(resultCopy.targetPackId,"edit_pack_draft","new copy identity")
        local copy=PackManager.getPack(resultCopy.targetPackId)
        assertTrue(copy and copy.regionsById.r1 and copy.regionsById.r2,"copy preserves all regions")
    end

    -- Test stage-spawn rollback on mid-spawn failure!
    local origAddTex = symAPI.addTexture
    local function failTex() error("injected spawn failure") end
    symAPI.addTexture = failTex
    local okFailU = PackEditor.unlockRegion(wm, "edit_pack", "r1")
    symAPI.addTexture = origAddTex
    assertFalse(okFailU, "unlockRegion failed cleanly on injected texture spawn error")
    assertEq(memEditLock, nil, "Lock rolled back cleanly on spawn failure")
    local userAfterRollback = 0
    for _, s in ipairs(mapSymbols) do
        if s:isUserDefined() then userAfterRollback = userAfterRollback + 1 end
    end
    assertEq(userAfterRollback, 1, "Partially spawned text drafts rolled back; only personal note remains!")

    -- Test API pack unlock -> saveAndRelock creates <packId>_local without mutating API pack
    assertTrue(PackManager.registerPack({
        schemaVersion = 1, packId = "api_edit_base", name = "API Edit", version = "2.0.0",
        regions = { { id = "ar1", name = "AR1", scope = { type = "vanilla", modIds = Json.array(), center = { x = 3000, y = 3000 } }, symbols = { { id = "as1", kind = "text", text = "API Note", x = 3000, y = 3000 } } } },
    }, "api_src"), "Registered API pack for P3.5b fork test")
    local okApiU, errApiU = PackEditor.unlockRegion(wm, "api_edit_base", "ar1")
    assertTrue(okApiU, "Unlocked API pack region: " .. tostring(errApiU))
    local apiExtra = symAPI:addTranslatedText("API Extra", "text-note", 3020, 3020)
    if wm._cmlPackCanvas then PackEditor.registerDraftRef(symAPI, apiExtra) end
    do
        local originalSave = Storage.saveEditingLock
        Storage.saveEditingLock = function(obj)
            if obj and obj.phase == "SAVE_CLEANUP_PENDING" then return false, "API checkpoint failed" end
            return originalSave(obj)
        end
        assertFalse(PackEditor.saveAndRelock(wm), "API fork interrupted after import")
        Storage.saveEditingLock = originalSave
        local apiWal = assert(Json.decode(memEditLock))
        assertEq(apiWal.pendingSaveMeta.expectedFilename, "api_edit_base_local.json", "API filename frozen")
        apiWal.pendingSaveMeta.expectedFilename = "unrelated.json"
        assertFalse(Storage.saveEditingLock(apiWal), "R4-I2 refuses unrelated API target")
    end
    local okApiSave, errApiSave, apiRes = PackEditor.saveAndRelock(wm)
    assertTrue(okApiSave, "API fork saveAndRelock succeeded: " .. tostring(errApiSave))
    assertEq(apiRes.targetPackId, "api_edit_base_local", "Saved into _local fork")
    assertTrue(memFiles["api_edit_base_local.json"] ~= nil, "api_edit_base_local.json written on disk")
    -- Trying to unlock API pack again while _local already exists fails closed cleanly
    local okApiAgain = PackEditor.unlockRegion(wm, "api_edit_base", "ar1")
    assertFalse(okApiAgain, "Refuses to unlock API pack when _local fork already exists")

    -- =====================================================================
    -- Codex Adversarial Regression Gates (B1, B2, B3, B4, I1, I2, I3, N1)
    -- =====================================================================
    local activeSaveName = "SaveA"
    PackEditor.setSaveContextProvider(function()
        return { saveName = activeSaveName, serverKey = "singleplayer", characterKey = "Hero1" }
    end)

    -- B1 (same-session): Editing personal note in-place NEVER leaks into pack & NEVER gets deleted!
    local okB1Unlock = PackEditor.unlockRegion(wm, "edit_pack", "r1")
    assertTrue(okB1Unlock, "B1 unlocked r1")
    personalNote._tran = "private change"
    local diffB1Same = PackEditor.computeEditDiff(wm)
    assertTrue(diffB1Same.ok and not diffB1Same.personalConflict, "B1 same-session edited personal note recognized cleanly")
    assertEq(diffB1Same.added, 0, "B1 edited personal note NOT counted as added pack draft")
    local okB1Save, errB1Save = PackEditor.saveAndRelock(wm)
    assertTrue(okB1Save, "B1 saveAndRelock succeeded: " .. tostring(errB1Save))
    assertTrue(memFiles["edit_pack.json"]:find("private change", 1, true) == nil, "B1 personal edit NEVER leaked into JSON")
    local sawPrivateAlive = false
    for _, s in ipairs(mapSymbols) do
        if s:isUserDefined() and s:isText() and s:getTranslatedText() == "private change" then sawPrivateAlive = true end
    end
    assertTrue(sawPrivateAlive, "B1 edited personal note STILL alive on map after saveAndRelock!")

    -- B1 (cross-session): Modifying personal note after restart triggers personalConflict & blocks save/discard!
    assertTrue(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "B1-cross unlocked r1")
    assertTrue(PackEditor.computeEditDiff(wm).liveSession)
    Engine.resetSession() -- Same API wrapper reused in a new game.
    assertFalse(PackEditor.computeEditDiff(wm).liveSession,"session reset releases personal and draft references")
    personalNote._tran = "cross session modified"
    local diffB1Cross = PackEditor.computeEditDiff(wm)
    assertTrue(diffB1Cross.ok and diffB1Cross.personalConflict == true, "B1 cross-session missing personal note sets personalConflict")
    assertFalse(PackEditor.saveAndRelock(wm), "B1 cross-session personalConflict blocks saveAndRelock")
    assertFalse(PackEditor.discardAndRelock(wm), "B1 cross-session personalConflict blocks discardAndRelock")
    assertFalse(PackEditor.exportEditingJson(wm), "B1 cross-session personalConflict blocks exportEditingJson")
    -- Restore original personal note text so we can test B2/B3/B4 cleanly
    personalNote._tran = "private change"

    -- B2 (cross-save): Switching to SaveB blocks computeEditDiff/save/discard and NEVER touches SaveB notes!
    activeSaveName = "SaveB"
    local diffB2Wrong = PackEditor.computeEditDiff(wm)
    assertFalse(diffB2Wrong.ok, "B2 foreign save blocks computeEditDiff")
    assertTrue(diffB2Wrong.contextMismatch == true, "B2 reports contextMismatch")
    assertFalse(PackEditor.saveAndRelock(wm), "B2 foreign save blocks saveAndRelock")
    assertFalse(PackEditor.discardAndRelock(wm), "B2 foreign save blocks discardAndRelock")
    wm:render()
    assertEq(wm._cmlEditBanner, nil, "foreign lock does not show the HUD")
    assertFalse(PackEditor.isEditing(), "foreign lock not editing this map")
    assertFalse(PackManager.isRegionEditing("edit_pack", "r1"), "foreign region badge hidden")
    assertTrue(PackManager.isPackEditing("edit_pack"), "global file protection retained")
    assertTrue(SelectionTool.start(wm), "other save may select/export")
    SelectionTool.stop(wm)
    assertFalse(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "cannot replace another save's lock")
    activeSaveName = "SaveA"

    -- B3 (importFromJson blocked while pack locked): External import cannot overwrite locked pack!
    local extImportOk = PackManager.importFromJson(memFiles["edit_pack.json"], { allowOverwrite = true })
    assertFalse(extImportOk, "B3 external importFromJson blocked while edit_pack is locked for editing")

    -- Clean up current lock for B2 crash-before-save test
    assertTrue(PackEditor.discardAndRelock(wm), "Cleaned up lock after B1/B2/B3 checks")

    -- B2 (crash-before-save): Unlocked in SaveA, crash before map_symbols.bin saved -> 0 drafts on map -> save blocked, discard works!
    assertTrue(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "B2 crash test unlock")
    -- Wipe spawned drafts from mapSymbols (simulating map_symbols.bin never saved!) while keeping personalNote
    mapSymbols = { personalNote }
    PackEditor.resetSessionRefs()
    local diffCrash = PackEditor.computeEditDiff(wm)
    assertTrue(diffCrash.ok and diffCrash.draftsUncommitted == true, "B2 detected uncommitted crash drafts")
    assertFalse(PackEditor.saveAndRelock(wm), "B2 uncommitted crash blocks saveAndRelock (prevents wiping pack!)")
    assertTrue(PackEditor.discardAndRelock(wm), "B2 discardAndRelock safely restores locked pack after crash")

    -- B3 (missing preExistingFps / corrupted lock / concurrent disk lock):
    local tampered = assert(Json.decode(memEditLock or "{}"))
    -- First create a valid lock on disk, then strip preExistingFps -> MUST load as corrupted!
    assertTrue(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "Unlock for B3 tamper test")
    local validLockJson = memEditLock
    local tamperedObj = assert(Json.decode(validLockJson))
    tamperedObj.preExistingFps = nil
    memEditLock = assert(Json.encode(tamperedObj))
    local _, _, stTamper = Storage.loadEditingLock()
    assertEq(stTamper, "corrupted", "B3 lock missing preExistingFps MUST fail closed as corrupted!")
    assertFalse(PackEditor.unlockRegion(wm, "edit_pack", "r2"), "B3 corrupted lock blocks unlocking another region")
    local newJson=assert(Json.encode({schemaVersion=1,packId="fork_local",name="Fork",regions={
        {id="one",name="One",scope={type="vanilla"},symbols=Json.array()}}}))
    assertTrue(PackManager.previewJsonImport(newJson).ok)
    local imported,lockErr=PackManager.importFromJson(newJson)
    assertFalse(imported)
    assertTrue(lockErr:find("editing_lock",1,true)~=nil)
    assertEq(memFiles["fork_local.json"],nil)
    -- Restore valid lock & discard cleanly
    memEditLock = validLockJson
    assertTrue(PackEditor.discardAndRelock(wm), "Restored & discarded lock cleanly")

    -- B3 (stale cached missing vs new disk lock):
    assertEq(PackManager.getEditingLockStatus(true), "missing", "Cache is missing")
    memEditLock = validLockJson -- Another session wrote a lock on disk!
    assertFalse(PackEditor.unlockRegion(wm, "edit_pack", "r2"), "B3 re-reads disk and refuses to overwrite concurrent disk lock")
    memEditLock = nil
    PackManager.getEditingLockStatus(true)

    -- B4 (Engine.sync failure aborts unlock cleanly with 0 drafts spawned):
    local origSync = Engine.sync
    Engine.sync = function() return false end
    local okSyncFail = PackEditor.unlockRegion(wm, "edit_pack", "r1")
    Engine.sync = origSync
    assertFalse(okSyncFail, "B4 Engine.sync()==false aborts unlockRegion")
    assertEq(memEditLock, nil, "B4 lock cleared cleanly when Engine.sync failed before spawn")
    local userAfterSyncFail = 0
    for _, s in ipairs(mapSymbols) do if s:isUserDefined() then userAfterSyncFail = userAfterSyncFail + 1 end end
    assertEq(userAfterSyncFail, 1, "B4 zero drafts spawned when Engine.sync failed")

    -- B4 (discard remove throw keeps lock in DISCARD_CLEANUP_PENDING; save blocked, retry discard cleans up!):
    assertTrue(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "Unlock for B4 remove-throw test")
    local origRm = symAPI.removeSymbolByIndex
    local function failRm() error("simulated remove failure") end
    symAPI.removeSymbolByIndex = failRm
    local okDiscFail = PackEditor.discardAndRelock(wm)
    symAPI.removeSymbolByIndex = origRm
    assertFalse(okDiscFail, "B4 discardAndRelock returns false when removeSymbolByIndex throws")
    assertTrue(memEditLock ~= nil, "B4 lock NOT cleared when draft removal failed!")
    assertEq(PackManager.getEditingLockSummary().phase, "DISCARD_CLEANUP_PENDING", "B2 transitioned to DISCARD_CLEANUP_PENDING")
    -- B2 repro #1: Clicking Save while in DISCARD_CLEANUP_PENDING MUST be rejected (never silently pretend saved!)
    assertFalse(PackEditor.saveAndRelock(wm), "B2 saveAndRelock rejected while in DISCARD_CLEANUP_PENDING")
    assertTrue(PackEditor.discardAndRelock(wm), "B4 retry discardAndRelock cleans drafts and releases lock")
    assertEq(memEditLock, nil, "B4 lock cleared once cleanup truly succeeded")

    -- =====================================================================
    -- Round 2 Adversarial Gates (B1, B2, B3, B4, I1, I2, I3)
    -- =====================================================================

    -- B1: readEditingLock IO error before discard MUST NOT delete any drafts!
    assertTrue(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "R2-B1 unlock")
    local countBeforeIo = #mapSymbols
    local failLockRead = false
    Storage.setBackend({
        kind = "mem_p35b_r2",
        listPacks = function()
            local list = {}
            for k, _ in pairs(memFiles) do list[#list + 1] = k end
            table.sort(list)
            return list
        end,
        readPack = function(fname) return memFiles[fname] end,
        writePack = function(fname, content) memFiles[fname] = content; return true end,
        deletePack = function(fname) memFiles[fname] = nil; return true end,
        readStates = function() return memStates end,
        writeStates = function(content) memStates = content; return true end,
        readEditingLock = function()
            if failLockRead then return nil, "injected lock IO error" end
            return memEditLock
        end,
        writeEditingLock = function(content)
            if content == "{}" then memEditLock = nil else memEditLock = content end
            return true
        end,
    })
    failLockRead = true
    assertFalse(PackEditor.discardAndRelock(wm), "R2-B1 discard rejected on lock IO error")
    assertEq(#mapSymbols, countBeforeIo, "R2-B1 ZERO drafts deleted when lock read failed!")
    failLockRead = false

    -- B1: Another session replacing disk lock -> frozen session cannot discard/clear foreign lock!
    local origLockStr = memEditLock
    assertFalse(PackManager.importFromJson(memFiles["edit_pack.json"], {
        allowOverwrite=true,editingSessionId=assert(Json.decode(origLockStr)).sessionId}),
        "An EDITING session is not a committed write intent")
    local foreignLock = assert(Json.decode(origLockStr))
    foreignLock.sessionId = "foreign_session_999"
    memEditLock = assert(Json.encode(foreignLock))
    assertFalse(PackEditor.discardAndRelock(wm), "R2-B1 cannot discard foreign sessionId lock")
    assertTrue(memEditLock:find("foreign_session_999", 1, true) ~= nil, "R2-B1 foreign lock untouched on disk!")
    -- B1: Disappearing lock before importFromJson with editingSessionId MUST fail!
    memEditLock = nil
    assertFalse(PackManager.importFromJson(memFiles["edit_pack.json"], { allowOverwrite = true, editingSessionId = "cml_fake" }),
        "R2-B1 importFromJson with editingSessionId fails when disk lock disappeared")
    memEditLock = origLockStr
    assertTrue(PackEditor.discardAndRelock(wm), "R2-B1 restored & discarded cleanly")

    -- B2 repro #2: Save writes pack, cleanup throws -> player adds brand-new note -> retry Save cleans ONLY bound targets & PRESERVES new note!
    assertTrue(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "R2-B2 unlock")
    symAPI.removeSymbolByIndex = failRm
    assertFalse(PackEditor.saveAndRelock(wm), "R2-B2 save returns false when cleanup fails")
    symAPI.removeSymbolByIndex = origRm
    assertEq(PackManager.getEditingLockSummary().phase, "SAVE_CLEANUP_PENDING", "R2-B2 lock is SAVE_CLEANUP_PENDING")
    assertFalse(PackEditor.discardAndRelock(wm), "R2-B2 discard blocked while SAVE_CLEANUP_PENDING")
    symAPI:addTranslatedText("Brand New Note After Save", "text-note", 10760, 9915)
    assertTrue(PackEditor.saveAndRelock(wm), "R2-B2 retry save finishes cleanup")
    local sawPostSaveNote = false
    for i = #mapSymbols, 1, -1 do
        local s = mapSymbols[i]
        if s:isUserDefined() and s:isText() and s:getTranslatedText() == "Brand New Note After Save" then
            sawPostSaveNote = true
            table.remove(mapSymbols, i)
        end
    end
    assertTrue(sawPostSaveNote, "R2-B2 new note added after SAVE_CLEANUP_PENDING was PRESERVED (not swept by cleanup!)")

    -- B3: Outside personal note dragged INTO editBounds is protected, AND recreated personal note on same symAPI raises personalConflict!
    local outsidePersonal = makeSym("text", 100, 100, { tran = "Outside Personal", user = true })
    table.insert(mapSymbols, outsidePersonal)
    -- A locked note outside the bounds could regain access and move in.
    -- Do not start an edit with an incomplete personal baseline.
    mockIsClient=true
    outsidePersonal._localAuthor=false
    assertFalse(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "locked outside personal note must block unlock")
    outsidePersonal._localAuthor=true
    mockIsClient=false
    assertTrue(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "R2-B3 unlock with outside personal note")
    -- Drag outsidePersonal INTO r1 editBounds
    outsidePersonal._x, outsidePersonal._y = 10695, 9865
    local diffOutDrag = PackEditor.computeEditDiff(wm)
    assertEq(diffOutDrag.added, 0, "R2-B3 outside personal note dragged into editBounds NOT counted as draft!")
    -- Recreate personalNote object with modified text on SAME symAPI -> MUST trigger personalConflict even in liveSession!
    local oldPersonalRef = personalNote
    for i = 1, #mapSymbols do
        if mapSymbols[i] == personalNote then
            mapSymbols[i] = makeSym("text", 10685, 9855, { tran = "Recreated Personal Text", user = true })
            break
        end
    end
    local diffRecreated = PackEditor.computeEditDiff(wm)
    assertTrue(diffRecreated.personalConflict == true, "R2-B3 recreated personal note triggers personalConflict EVEN in liveSession!")
    assertFalse(PackEditor.saveAndRelock(wm), "R2-B3 recreated personal note blocks saveAndRelock")
    -- Restore original personalNote (keep outsidePersonal on map until after discard so R3-B1 reconciliation stays clean!)
    for i = #mapSymbols, 1, -1 do
        if mapSymbols[i]:isText() and mapSymbols[i]:getTranslatedText() == "Recreated Personal Text" then
            mapSymbols[i] = oldPersonalRef
        end
    end
    assertTrue(PackEditor.discardAndRelock(wm), "R2-B3 cleaned up")
    for i = #mapSymbols, 1, -1 do
        if mapSymbols[i] == outsidePersonal then
            table.remove(mapSymbols, i)
        end
    end

    -- B4: Corrupt baselineSymbols[1]=1 and preExistingFps count=0 MUST BOTH load as corrupted!
    assertTrue(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "R2-B4 unlock")
    local goodLockB4 = memEditLock
    local badEl = assert(Json.decode(goodLockB4))
    badEl.baselineSymbols[1] = 1
    memEditLock = assert(Json.encode(badEl))
    local _, _, stBadEl = Storage.loadEditingLock()
    assertEq(stBadEl, "corrupted", "R2-B4 baselineSymbols[1]=1 rejected as corrupted!")

    local badZero = assert(Json.decode(goodLockB4))
    for k, _ in pairs(badZero.preExistingFps) do badZero.preExistingFps[k] = 0 end
    memEditLock = assert(Json.encode(badZero))
    local _, _, stBadZero = Storage.loadEditingLock()
    assertEq(stBadZero, "corrupted", "R2-B4 preExistingFps count=0 rejected as corrupted!")

    memEditLock = goodLockB4
    assertTrue(PackEditor.discardAndRelock(wm), "R2-B4 restored & discarded cleanly")

    -- I1 + I2 + I3: minZoom, OOB, illiterate/oversized text (both save & discard blocked!), content-bound discard sig, cross-session partial-deletion confirm!
    assertTrue(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "Unlock for I1/I2/I3 tests")
    local targetDraft = nil
    for _, s in ipairs(mapSymbols) do
        if s:isUserDefined() and s:isText() and s:getTranslatedText() == "Gas Station v2" then
            targetDraft = s
            break
        end
    end
    assertTrue(targetDraft ~= nil, "Found spawned Gas Station v2 draft")
    -- P6.3: revocation or conversion to a shared note cannot be
    -- interpreted as deletion, copied, saved or swept up by cleanup.
    local oldModify=targetDraft.canClientModify
    mockIsClient=true
    targetDraft.canClientModify=function() return false end
    assertTrue(PackEditor.computeEditDiff(wm).hasUntrackableDraft)
    assertFalse(PackEditor.exportEditingJson(wm))
    assertFalse(PackEditor.saveAndRelock(wm))
    assertFalse(PackEditor.discardAndRelock(wm))
    targetDraft.canClientModify=oldModify
    targetDraft._shared=true
    assertTrue(PackEditor.computeEditDiff(wm).hasUntrackableDraft)
    assertFalse(PackEditor.exportEditingJson(wm))
    assertFalse(PackEditor.discardAndRelock(wm))
    targetDraft._shared=false
    mockIsClient=false
    targetDraft._minZ = 11.0
    local diffZoom = PackEditor.computeEditDiff(wm)
    assertEq(diffZoom.modified, 1, "I1 minZoom-only change detected as modified=1")

    -- Drag draft outside editBounds -> blocks saveAndRelock!
    local origX = targetDraft._x
    targetDraft._x = 100
    targetDraft._throwUser=true
    assertFalse(PackEditor.computeEditDiff(wm).complete,"unreadable moved draft is not a deletion")
    assertFalse(PackEditor.saveAndRelock(wm))
    assertFalse(PackEditor.discardAndRelock(wm))
    targetDraft._throwUser=false
    local diffOob = PackEditor.computeEditDiff(wm)
    assertTrue(diffOob.hasOutOfBoundsDraft == true, "I1 out-of-bounds moved draft detected")
    assertFalse(PackEditor.saveAndRelock(wm), "I1 out-of-bounds draft blocks saveAndRelock")
    targetDraft._x = origX

    -- I2: Illiterate '???' AND >512-char oversized text block BOTH saveAndRelock AND discardAndRelock!
    local origTran = targetDraft._tran
    targetDraft._tran = "???"
    assertTrue(PackEditor.computeEditDiff(wm).hasUntrackableDraft == true, "I2 illiterate '???' detected")
    assertFalse(PackEditor.saveAndRelock(wm), "I2 illiterate '???' blocks saveAndRelock")
    assertFalse(PackEditor.discardAndRelock(wm), "I2 illiterate '???' blocks discardAndRelock (no orphan draft!)")
    targetDraft._tran = string.rep("A", 1025)
    assertTrue(PackEditor.computeEditDiff(wm).hasUntrackableDraft == true, "I2 oversized 1025-char text detected")
    assertFalse(PackEditor.saveAndRelock(wm), "I2 oversized text blocks saveAndRelock")
    assertFalse(PackEditor.discardAndRelock(wm), "I2 oversized text blocks discardAndRelock")
    targetDraft._tran = origTran

    -- I1: Same-count text edit ("edited1" -> "edited2") MUST invalidate banner confirmDiscardSig!
    local banner = PackEditor.syncBanner(wm)
    assertTrue(banner ~= nil, "EditDraftBanner synced")
    targetDraft._tran = "edited1"
    assertFalse(banner:onDiscard(), "I1 first discard click arms confirmDiscardSig for edited1")
    local sig1 = banner.confirmDiscardSig
    targetDraft._tran = "edited2"
    assertFalse(banner:onDiscard(), "I1 editing edited1->edited2 changes content sig and MUST re-arm (not delete)!")
    assertTrue(banner.confirmDiscardSig ~= sig1, "I1 content-bound signature changed on same-count text edit")
    assertTrue(banner:onDiscard(), "I1 confirming matching diff discards cleanly")
    assertEq(memEditLock, nil, "Lock released after confirmed banner discard")

    -- I3: Cross-session partial recovery (1 of 3 drafts left) blocks blind save without explicit confirmation!
    assertTrue(PackEditor.unlockRegion(wm, "edit_pack", "r1"), "I3 unlock")
    -- Remove 2 of the 3 spawned drafts before simulating restart
    local removedDrafts = 0
    for i = #mapSymbols, 1, -1 do
        if mapSymbols[i]:isUserDefined() and mapSymbols[i] ~= personalNote and removedDrafts < 2 then
            table.remove(mapSymbols, i)
            removedDrafts = removedDrafts + 1
        end
    end
    PackEditor.resetSessionRefs()
    local diffPartial = PackEditor.computeEditDiff(wm)
    assertTrue(diffPartial.ok and diffPartial.crossSessionDeletions == true, "I3 detected cross-session partial deletions")
    assertFalse(PackEditor.saveAndRelock(wm), "I3 blind save blocked without cross-session deletion confirm")
    assertTrue(PackEditor.discardAndRelock(wm), "I3 discard restores locked pack safely")

    -- I3: Manual Extra Icon Workshop ID auto-clears when unattributedIcons set changes!
    PackManager.reset()
    memFiles = {}
    local baseIconPack = {
        schemaVersion = 1, packId = "base_icon_p", name = "BaseIcon", version = "1.0.0",
        regions = { { id = "r_ico", name = "RIco", scope = { type = "vanilla", modIds = Json.array() }, symbols = { { id = "u1", kind = "texture", symbolId = "UninstalledIcon_XYZ", x = 500, y = 500 } } } },
    }
    assertTrue(PackManager.importFromJson(assert(Json.encode(baseIconPack)), { allowOverwrite = false }), "I3 imported base pack")
    mapSymbols = { makeSym("texture", 10680, 9850, { symId = "UnknownPersonal_ABC" }) }
    local modalI3 = SelectionTool.openFullMapExportModal(wm)
    modalI3:writeBoxText(modalI3.extraIconWidBox, "12345")
    modalI3:onToggleTargetMode() -- switch to update base_icon_p (merge_pack)
    modalI3:onCycleSourceMode()  -- switch to pack_only (only UninstalledIcon_XYZ!)
    assertEq(modalI3:readBoxText(modalI3.extraIconWidBox), "", "I3 stale manual Workshop ID auto-cleared when unattributed icon set changed!")
    clipboardVal = ""
    assertTrue(modalI3:onCopyJson(), "I3 copy JSON succeeds")
    local expI3 = assert(Json.decode(clipboardVal))
    assertEq(expI3.requiredIconMods, nil, "I3 UninstalledIcon_XYZ was NOT misattributed to stale 12345!")
    modalI3:close()

    -- =====================================================================
    -- Round 3 Adversarial Gates (B1, B2, B3, I1, I2, I3)
    -- =====================================================================
    do
        -- Reset clean pack for R3 tests
        PackManager.reset()
        memFiles = {}
        memStates = nil
        memEditLock = nil
        local r3FailLockWrite = false
        local r3FailLockWritePhase = nil
        Storage.setBackend({
            kind = "mem_p35b_r3",
            listPacks = function()
                local list = {}
                for k, _ in pairs(memFiles) do list[#list + 1] = k end
                table.sort(list)
                return list
            end,
            readPack = function(fname) return memFiles[fname] end,
            writePack = function(fname, content) memFiles[fname] = content; return true end,
            deletePack = function(fname) memFiles[fname] = nil; return true end,
            readStates = function() return memStates end,
            writeStates = function(content) memStates = content; return true end,
            readEditingLock = function() return memEditLock end,
            writeEditingLock = function(content)
                if r3FailLockWrite then
                    return false, "injected lock write failure"
                end
                if r3FailLockWritePhase and content:find('"phase":"' .. r3FailLockWritePhase .. '"', 1, true) then
                    return false, "injected phase write failure: " .. r3FailLockWritePhase
                end
                if content == "{}" then memEditLock = nil else memEditLock = content end
                return true
            end,
        })

        local r3Pack = {
            schemaVersion = 1,
            packId = "r3_pack",
            name = { en = "R3 Pack", cn = "R3 Pack" },
            author = "R3Tester",
            version = "1.0.0",
            regions = {
                {
                    id = "r1",
                    name = { en = "R3 Region", cn = "R3 Region" },
                    scope = { type = "vanilla", modIds = Json.array(), center = { x = 10700, y = 9880 } },
                    symbols = {
                        { id = "s1", kind = "text", text = "Gas Station", x = 10680, y = 9850, layerID = "text-note", scale = 1.0, r = 0.8, g = 0.1, b = 0.1, a = 1.0 },
                        { id = "s2", kind = "text", text = "Old Clinic", x = 10720, y = 9900, layerID = "text-note", scale = 1.0, r = 0.1, g = 0.5, b = 0.1, a = 1.0 },
                    },
                },
            },
        }
        assertTrue(PackManager.importFromJson(assert(Json.encode(r3Pack)), { allowOverwrite = false }), "R3 base pack imported")

        -- R3-B1: Outside personal note dragged INTO editBounds before restart MUST trigger personalConflict!
        local otherPrivate = makeSym("text", 100, 100, { tran = "OTHER_PRIVATE", user = true })
        mapSymbols = { otherPrivate }
        assertTrue(PackEditor.unlockRegion(wm, "r3_pack", "r1"), "R3-B1 unlock with outside personal note")
        otherPrivate._x, otherPrivate._y = 10700, 9875 -- drag into editBounds
        PackEditor.resetSessionRefs() -- simulate restart (cross-session)
        local diffR3B1 = PackEditor.computeEditDiff(wm)
        assertTrue(diffR3B1.ok and diffR3B1.missingPersonalCount == 1 and diffR3B1.personalConflict == true,
            "R3-B1 outside personal note dragged inside + restart raises missingPersonalCount=1 & personalConflict=true")
        assertFalse(PackEditor.saveAndRelock(wm), "R3-B1 save blocked (protects OTHER_PRIVATE)")
        assertFalse(PackEditor.discardAndRelock(wm), "R3-B1 discard blocked (protects OTHER_PRIVATE)")
        -- Move OTHER_PRIVATE back outside -> reconciliation succeeds and discard cleans cleanly
        otherPrivate._x, otherPrivate._y = 100, 100
        assertTrue(PackEditor.discardAndRelock(wm), "R3-B1 discard succeeds once OTHER_PRIVATE reconciled")
        local stillHasOther = false
        for _, s in ipairs(mapSymbols) do
            if s == otherPrivate then stillHasOther = true end
        end
        assertTrue(stillHasOther, "R3-B1 OTHER_PRIVATE preserved on map!")

        -- R3-B2: Partial cleanup deletes Gas Station, fails on Old Clinic -> player redraws IDENTICAL Gas Station -> retry preserves redrawn note!
        mapSymbols = {}
        assertTrue(PackEditor.unlockRegion(wm, "r3_pack", "r1"), "R3-B2 unlock")
        local origRmR3 = symAPI.removeSymbolByIndex
        symAPI.removeSymbolByIndex = function(self, idx)
            local s = mapSymbols[idx + 1]
            if s and s:isText() and s:getTranslatedText() == "Old Clinic" then
                error("injected Old Clinic remove failure")
            end
            return origRmR3(self, idx)
        end
        assertFalse(PackEditor.saveAndRelock(wm), "R3-B2 save returns false on partial cleanup failure")
        symAPI.removeSymbolByIndex = origRmR3
        local lockAfterPartial = PackManager.getEditingLockStrict()
        assertEq(lockAfterPartial.phase, "SAVE_CLEANUP_PENDING", "R3-B2 lock is SAVE_CLEANUP_PENDING")
        assertEq(#lockAfterPartial.cleanupTargets, 1, "R3-B2 cleanupTargets shrunk on disk to ONLY 1 remaining unremoved symbol!")
        assertTrue(lockAfterPartial.cleanupTargets[1]:find("Old Clinic", 1, true) ~= nil, "R3-B2 remaining cleanupTarget is Old Clinic only")
        -- Player redraws an IDENTICAL Gas Station (same x, y, text, color, style)
        local redrawnGas = makeSym("text", 10680, 9850, { tran = "Gas Station", user = true, r = 0.8, g = 0.1, b = 0.1, a = 1.0 })
        table.insert(mapSymbols, redrawnGas)
        assertTrue(PackEditor.saveAndRelock(wm), "R3-B2 retry save succeeds")
        local redrawnSurvived = false
        local oldClinicLeft = false
        for _, s in ipairs(mapSymbols) do
            if s == redrawnGas then redrawnSurvived = true end
            if s:isUserDefined() and s:isText() and s:getTranslatedText() == "Old Clinic" then oldClinicLeft = true end
        end
        assertTrue(redrawnSurvived, "R3-B2 newly redrawn identical Gas Station SURVIVED retry cleanup!")
        assertFalse(oldClinicLeft, "R3-B2 Old Clinic draft was cleanly removed!")

        -- R3-I1: setRGBA throws partway through spawn + rollback remove throws -> residual actual-state fingerprint matches & cleans cleanly!
        mapSymbols = {}
        local origAddText = symAPI.addTranslatedText
        local injectedOnce = false
        symAPI.addTranslatedText = function(self, txt, layer, x, y)
            local s = origAddText(self, txt, layer, x, y)
            if not injectedOnce and txt == "Gas Station" then
                injectedOnce = true
                local origSetRGBA = s.setRGBA
                s.setRGBA = function()
                    s.setRGBA = origSetRGBA
                    error("injected setRGBA boom")
                end
            end
            return s
        end
        symAPI.removeSymbolByIndex = function() error("injected rollback remove boom") end
        local okSpawnI1, errSpawnI1 = PackEditor.unlockRegion(wm, "r3_pack", "r1")
        symAPI.addTranslatedText = origAddText
        symAPI.removeSymbolByIndex = origRmR3
        assertFalse(okSpawnI1, "R3-I1 unlock failed on setRGBA throw: " .. tostring(errSpawnI1))
        local lockI1 = PackManager.getEditingLockStrict()
        assertEq(lockI1.phase, "ROLLBACK_CLEANUP_PENDING", "R3-I1 transitioned to ROLLBACK_CLEANUP_PENDING")
        assertEq(#lockI1.cleanupTargets, 1, "R3-I1 recorded 1 actual residual target")
        assertTrue(PackEditor.discardAndRelock(wm), "R3-I1 discard cleanly removes actual-state residual symbol")
        local userLeftI1 = 0
        for _, s in ipairs(mapSymbols) do
            if s:isUserDefined() then userLeftI1 = userLeftI1 + 1 end
        end
        assertEq(userLeftI1, 0, "R3-I1 ZERO orphan user symbols left after rollback discard!")
        assertEq(memEditLock, nil, "R3-I1 editing lock cleared cleanly")

        -- R3-B3: Rollback write lock failure leaves lock in PREPARING -> cross-session discard MUST NOT rescan and delete new personal note!
        mapSymbols = {}
        local origAddTextB3 = symAPI.addTranslatedText
        symAPI.addTranslatedText = function(self, txt, layer, x, y)
            local s = origAddTextB3(self, txt, layer, x, y)
            s.setRGBA = function() error("injected B3 spawn fail") end
            return s
        end
        symAPI.removeSymbolByIndex = function() error("injected B3 rollback remove fail") end
        r3FailLockWritePhase = "ROLLBACK_CLEANUP_PENDING"
        local okB3, errB3 = PackEditor.unlockRegion(wm, "r3_pack", "r1")
        symAPI.addTranslatedText = origAddTextB3
        symAPI.removeSymbolByIndex = origRmR3
        r3FailLockWritePhase = nil
        assertFalse(okB3, "R3-B3 unlock failed")
        assertTrue(tostring(errB3):find("ROLLBACK_CLEANUP_PENDING", 1, true) ~= nil, "R3-B3 error explicitly reports rollback lock write failure")
        local lockB3 = PackManager.getEditingLockStrict()
        assertEq(lockB3.phase, "PREPARING", "R3-B3 lock remained in PREPARING on disk")
        local newPersonalB3 = makeSym("text", 10710, 9890, { tran = "New Personal During Preparing", user = true })
        table.insert(mapSymbols, newPersonalB3)
        -- Simulate restart (no live cleanupRefSet) -> discard MUST refuse blind rescan!
        PackEditor.resetSessionRefs()
        assertFalse(PackEditor.discardAndRelock(wm), "R3-B3 cross-session PREPARING discard blocked without trusted cleanupTargets!")
        local survivedB3 = false
        for _, s in ipairs(mapSymbols) do
            if s == newPersonalB3 then survivedB3 = true end
        end
        assertTrue(survivedB3, "R3-B3 new personal note NOT deleted when PREPARING lock lacked trusted cleanupTargets!")
        memEditLock = nil
        mapSymbols = {}

        -- R3-I2: Pack writes OK, but SAVE_CLEANUP_PENDING lock write fails -> lock stays SAVING -> retry save resumes WITHOUT ErrBasePackStale!
        assertTrue(PackEditor.unlockRegion(wm, "r3_pack", "r1"), "R3-I2 unlock")
        r3FailLockWritePhase = "SAVE_CLEANUP_PENDING"
        local okI2Fail, errI2Fail = PackEditor.saveAndRelock(wm)
        r3FailLockWritePhase = nil
        assertFalse(okI2Fail, "R3-I2 save reported failure when SAVE_CLEANUP_PENDING write failed: " .. tostring(errI2Fail))
        local lockI2 = PackManager.getEditingLockStrict()
        assertEq(lockI2.phase, "SAVING", "R3-I2 lock remained in SAVING with WAL pendingSaveMeta")
        assertTrue(lockI2.pendingSaveMeta ~= nil and lockI2.pendingSaveMeta.expectedVersion == "1.0.2",
            "R3-I2 WAL recorded expectedVersion 1.0.2")
        assertFalse(PackEditor.discardAndRelock(wm), "R3-I2 discard blocked because pack already landed on disk")
        -- R4-B1/I2: A hot cache is not proof that the file remained on disk.
        do
            local walRaw = memEditLock
            local fname = lockI2.pendingSaveMeta.expectedFilename
            local savedRaw = memFiles[fname]
            local options={allowOverwrite=true,editingSessionId=lockI2.sessionId,
                expectedOriginalRaw=lockI2.rawSnapshot,expectedFilename=fname}
            memFiles[fname]=lockI2.rawSnapshot
            assertFalse(PackManager.importFromJson(savedRaw.." ",options),"Reject a different WAL payload")
            activeSaveName="ForeignSave"
            assertFalse(PackManager.importFromJson(savedRaw,options),"Reject another save's WAL")
            activeSaveName="SaveA"
            assertEq(memFiles[fname],lockI2.rawSnapshot)
            memFiles[fname]=savedRaw
            local before = #mapSymbols
            local function rejectMeta(field, badValue)
                local broken = assert(Json.decode(walRaw))
                broken.pendingSaveMeta[field] = badValue
                memEditLock = assert(Json.encode(broken))
                local _, _, status = Storage.loadEditingLock()
                assertEq(status, "corrupted", "R4-I2 reject " .. field)
                memEditLock = walRaw
            end
            rejectMeta("expectedJson", "not JSON")
            rejectMeta("expectedJson", "{}")
            rejectMeta("expectedVersion", "9.9.9")
            rejectMeta("expectedFilename", "other.json")
            rejectMeta("targetPackId", "other")
            memFiles[fname] = nil
            assertFalse(PackEditor.saveAndRelock(wm), "R4-B1 missing file blocks cached success")
            memFiles[fname] = savedRaw .. "changed"
            assertFalse(PackEditor.saveAndRelock(wm), "R4-B1 external change blocks cleanup")
            assertEq(#mapSymbols, before, "R4-B1 all drafts preserved")
            assertEq(memEditLock, walRaw, "R4-B1 WAL intact")
            memFiles[fname] = savedRaw
        end
        local okI2Resume, errI2Resume, resI2 = PackEditor.saveAndRelock(wm)
        assertTrue(okI2Resume, "R3-I2 retry save seamlessly resumed from SAVING without ErrBasePackStale: " .. tostring(errI2Resume))
        assertTrue(resI2 and resI2.resumedSave == true, "R3-I2 flagged resumedSave=true")
        assertEq(memEditLock, nil, "R3-I2 lock cleared after resumed save cleanup")
        local userLeftI2 = 0
        for _, s in ipairs(mapSymbols) do
            if s:isUserDefined() then userLeftI2 = userLeftI2 + 1 end
        end
        assertEq(userLeftI2, 0, "R3-I2 all drafts cleaned after resumed save")

        -- R3-I3: Invalid symbol style field (rotation="invalid") AND missing outsidePersonalFps MUST BOTH fail strict schema validation!
        assertTrue(PackEditor.unlockRegion(wm, "r3_pack", "r1"), "R3-I3 unlock")
        local goodR3Lock = memEditLock
        local badRot = assert(Json.decode(goodR3Lock))
        badRot.baselineSymbols[1].rotation = "invalid"
        memEditLock = assert(Json.encode(badRot))
        local _, _, stBadRot = Storage.loadEditingLock()
        assertEq(stBadRot, "corrupted", "R3-I3 string rotation rejected as corrupted!")

        local missingOut = assert(Json.decode(goodR3Lock))
        missingOut.outsidePersonalFps = nil
        memEditLock = assert(Json.encode(missingOut))
        local _, _, stMissingOut = Storage.loadEditingLock()
        assertEq(stMissingOut, "corrupted", "R3-I3 missing outsidePersonalFps rejected as corrupted!")

        memEditLock = goodR3Lock
        assertTrue(PackEditor.discardAndRelock(wm), "R3-I3 restored & discarded cleanly")

        -- R4-I1: successful Java invocation can still leave every symbol in place.
        mapSymbols = {}
        assertTrue(PackEditor.unlockRegion(wm, "r3_pack", "r1"), "R4-I1 unlock")
        symAPI.removeSymbolByIndex = function() end
        assertFalse(PackEditor.saveAndRelock(wm), "R4-I1 silent no-op cannot clear the lock")
        symAPI.removeSymbolByIndex = origRmR3
        local pending = PackManager.getEditingLockStrict()
        assertEq(#pending.cleanupTargets, 2, "R4-I1 both undeleted records retained")
        local landed = memFiles[pending.sourceId]
        memFiles[pending.sourceId] = pending.rawSnapshot
        assertFalse(PackEditor.saveAndRelock(wm), "R4-B1 check disk before retrying cleanup too")
        memFiles[pending.sourceId] = landed
        assertTrue(PackEditor.saveAndRelock(wm), "R4-I1 retry removes verified residuals")

        -- R4-B2: deletion succeeds for one object, then writing the reduced list fails.
        mapSymbols = {}
        assertTrue(PackEditor.unlockRegion(wm, "r3_pack", "r1"), "R4-B2 unlock")
        symAPI.removeSymbolByIndex = function(self, idx)
            local item = mapSymbols[idx + 1]
            if item:getTranslatedText() == "Old Clinic" then error("remove failed") end
            return origRmR3(self, idx)
        end
        local saveLock = Storage.saveEditingLock
        Storage.saveEditingLock = function(obj)
            if obj and obj.phase == "SAVE_CLEANUP_PENDING" and #obj.cleanupTargets == 1 then
                return false, "failed to persist shrink"
            end
            return saveLock(obj)
        end
        assertFalse(PackEditor.saveAndRelock(wm), "R4-B2 failed shrink reported")
        Storage.saveEditingLock = saveLock
        symAPI.removeSymbolByIndex = origRmR3
        local interrupted = PackManager.getEditingLockStrict()
        assertTrue(interrupted.cleanupInProgress, "R4-B2 durable deletion marker left behind")
        assertEq(#interrupted.cleanupTargets, 2, "R4-B2 old target list still on disk")
        local replacement = makeSym("text", 10680, 9850, { tran = "Gas Station", user = true,
            r = 0.8, g = 0.1, b = 0.1, a = 1.0 })
        table.insert(mapSymbols, replacement)
        PackEditor.resetSessionRefs()
        PackManager.reset()
        PackManager.reload()
        local before = #mapSymbols
        assertFalse(PackEditor.saveAndRelock(wm), "R4-B2 cannot blindly resume interrupted cleanup")
        assertEq(#mapSymbols, before, "R4-B2 zero deletions")
        assertTrue(mapSymbols[before] == replacement, "R4-B2 replacement preserved")
        assertTrue(memEditLock ~= nil, "R4-B2 interrupted lock retained")
        local recovery = PackEditor.syncBanner(wm)
        assertFalse(recovery:onKeepNotes(), "recovery must be confirmed")
        assertTrue(recovery:onKeepNotes(), "explicit keep-notes recovery")
        assertEq(memEditLock, nil, "recovery released the lock")
        assertTrue(replacement:isUserDefined(), "recovery preserves private note")
        mapSymbols = {}

        -- Prohibit an ambiguous ownership baseline before writing or spawning.
        local dup = makeSym("text", 10680, 9850, {tran="Gas Station", user=true})
        mapSymbols = {dup}
        local okDup, why = PackEditor.unlockRegion(wm, "r3_pack", "r1")
        assertFalse(okDup, "same place and content block unlock even if colors differ")
        assertEq(why, "UI_CML_Edit_ErrOverlap", "explain collision")
        assertEq(memEditLock, nil, "collision does not write a lock")
        assertTrue(#mapSymbols == 1 and mapSymbols[1] == dup, "collision leaves notes untouched")
        mapSymbols = {}
        assertTrue(PackEditor.unlockRegion(wm, "r3_pack", "r1"), "open for old-lock simulation")
        local oldLock = assert(Json.decode(memEditLock))
        oldLock.phase = "SAVE_CLEANUP_PENDING"
        oldLock.pendingSaveMeta = nil
        memEditLock = assert(Json.encode(oldLock))
        PackEditor.resetSessionRefs()
        PackManager.reset()
        PackManager.reload()
        local oldRaw = memFiles["r3_pack.json"]
        assertFalse(PackEditor.saveAndRelock(wm), "legacy pending cleanup cannot erase notes")
        local legacy = PackEditor.syncBanner(wm)
        assertFalse(legacy:onKeepNotes(), "confirm legacy recovery")
        assertTrue(legacy:onKeepNotes(), "release verified owner only")
        assertEq(memFiles["r3_pack.json"], oldRaw, "no pack write during recovery")
        local kept = 0
        for _, v in ipairs(mapSymbols) do if v._user then kept = kept + 1 end end
        assertEq(kept, 2, "legacy recovery keeps both drafts as notes")
        mapSymbols = {}

        -- A legacy MP lock lacks account and port. It may release ownership
        -- with explicit confirmation, never export, overwrite or delete.
        do
            assertTrue(PackEditor.unlockRegion(wm,"r3_pack","r1"))
            local lock=assert(Json.decode(memEditLock))
            local oldContext=PackEditor.getCurrentSaveContext
            local now={saveName="World",serverKey="mp2:opaque",legacyServerKey="mp:test@host",characterKey="Hero"}
            lock.saveContext={saveName=now.saveName,serverKey=now.legacyServerKey,characterKey=now.characterKey}
            memEditLock=assert(Json.encode(lock))
            PackEditor.getCurrentSaveContext=function() return now end
            PackEditor.resetSessionRefs()
            PackManager.reset()
            PackManager.reload()
            local n=#mapSymbols
            assertTrue(PackManager.getCurrentEditingLockSummary().needsRecovery)
            assertFalse(PackEditor.computeEditDiff(wm).ok)
            assertFalse(PackEditor.exportEditingJson(wm))
            assertFalse(PackEditor.saveAndRelock(wm))
            assertFalse(PackEditor.discardAndRelock(wm))
            local banner=PackEditor.syncBanner(wm)
            assertFalse(banner:onKeepNotes())
            now.characterKey="Other"
            assertFalse(banner:onKeepNotes())
            assertTrue(memEditLock~=nil)
            now.characterKey="Hero"
            assertFalse(banner:onKeepNotes())
            assertTrue(banner:onKeepNotes())
            assertEq(memEditLock,nil)
            assertEq(#mapSymbols,n)
            assertEq(memFiles["r3_pack.json"],oldRaw)
            PackEditor.getCurrentSaveContext=oldContext
            mapSymbols={}
        end

        -- Java persists the color as (byte)(channel * 255f).
        assertTrue(PackEditor.unlockRegion(wm, "r3_pack", "r1"), "open color test")
        local colorNote = symAPI:addTranslatedText("Gray", "text-note", 10689, 9850)
        if wm._cmlPackCanvas then PackEditor.registerDraftRef(symAPI, colorNote) end
        colorNote:setRGBA(0.129, 0.129, 0.129, 1)
        symAPI.removeSymbolByIndex = function(self, index)
            if mapSymbols[index+1] == colorNote then error("hold gray draft") end
            origRmR3(self, index)
        end
        assertFalse(PackEditor.saveAndRelock(wm), "one color draft awaits cleanup")
        symAPI.removeSymbolByIndex = origRmR3
        colorNote:setRGBA(32/255, 32/255, 32/255, 1)
        PackEditor.resetSessionRefs()
        PackManager.reset()
        PackManager.reload()
        assertTrue(PackEditor.saveAndRelock(wm), "cleanup survives byte quantization")
        for _, v in ipairs(mapSymbols) do assertFalse(v == colorNote, "no orphan color draft") end
        for b = 0, 255 do
            local channel = b / 255
            local a = PackEditor.buildSnapshotKey({kind="text",text="x",r=channel})
            local bKey = PackEditor.buildSnapshotKey({kind="text",text="x",r=math.min(1,channel + 0.0002)})
            assertEq(a, bKey, "byte stability")
        end
    end

    PackEditor.setSaveContextProvider(nil)
    PackEditor.resetSessionRefs()
end)

runTest("13. R4-B3 real ModStorage editing lock read limits", function()
    local original = getModStorage
    Storage.resetBackend()
    local limit = Schema.LIMITS.MAX_FILE_CHARS
    local payload = string.rep(" ", limit * 2) .. "{}"
    getModStorage = function()
        return {
            exists = function() return true end,
            reader = function()
                local line = payload
                return {
                    readLine = function() local result = line; line = nil; return result end,
                    close = function() end,
                }
            end,
        }
    end
    local _, _, valid = Storage.loadEditingLock()
    payload = string.rep(" ", limit * 4) .. "{}"
    local _, _, oversized = Storage.loadEditingLock()
    getModStorage = original
    assertEq(valid, "missing", "R4-B3 >2 Mi lock gets through physical reader and JSON decoder")
    assertEq(oversized, "io_error", "R4-B3 >4 Mi lock rejected by physical reader")
end)

runTest("14. B42 map open reads save context without raising on absent methods", function()
    local oldWorld, oldError = getWorld, error
    local raised = 0
    local mode = { toString = function() return "Sandbox" end }
    local world = {
        getGameMode = function() return mode end,
        getWorld = function() return "TestSave" end,
    }
    getWorld = function() return world end
    -- B42 logs error() even when pcall catches it. Check the call, not just the result.
    error = function(msg)
        raised = raised + 1
        return oldError(msg)
    end
    local savedIP,savedPort,savedName,savedMode,savedSteam,savedPlayer=
        getServerIP,getServerPort,getClientUsername,getSteamModeActive,getCurrentUserSteamID,getPlayer
    mockIsClient=true
    getPlayer=function() return {getUsername=function() return "local" end} end
    getServerIP=function() return "localhost" end
    getServerPort=function() return "16261" end
    getClientUsername=function() return "Alice" end
    getSteamModeActive=function() return true end
    getCurrentUserSteamID=function() return "1234" end
    local mp=assert(PackEditor.getCurrentSaveContext())
    assertTrue(PackEditor.saveContextsMatch(mp,PackEditor.getCurrentSaveContext()))
    getServerPort=function() return "16262" end
    assertFalse(PackEditor.saveContextsMatch(mp,PackEditor.getCurrentSaveContext()))
    getServerPort=function() return "16261" end
    getCurrentUserSteamID=function() return "1235" end
    assertFalse(PackEditor.saveContextsMatch(mp,PackEditor.getCurrentSaveContext()))
    getCurrentUserSteamID=nil
    assertEq(PackEditor.getCurrentSaveContext(),nil)
    getSteamModeActive=function() return false end
    local lan=assert(PackEditor.getCurrentSaveContext())
    getClientUsername=function() return "Bob" end
    assertFalse(PackEditor.saveContextsMatch(lan,PackEditor.getCurrentSaveContext()))
    getServerIP,getServerPort,getClientUsername,getSteamModeActive,getCurrentUserSteamID,getPlayer=
        savedIP,savedPort,savedName,savedMode,savedSteam,savedPlayer
    mockIsClient=false
    local context = PackEditor.getCurrentSaveContext()
    local again = PackEditor.getCurrentSaveContext()
    mode = "Sandbox"
    local legacy = PackEditor.getCurrentSaveContext()
    world.getGameMode = nil
    local missing = PackEditor.getCurrentSaveContext()
    getWorld, error = oldWorld, oldError
    assertEq(raised, 0, "optional method probes must not call error()")
    assertEq(context.saveName, "Sandbox:TestSave", "GameMode.toString supplies the stable ID")
    assertTrue(PackEditor.saveContextsMatch(context, again), "repeat map open matches the lock")
    assertTrue(PackEditor.saveContextsMatch(context, legacy), "legacy game mode string matches")
    assertFalse(PackEditor.saveContextsMatch(context, missing), "unknown mode must not match a known mode")
end)


runTest("15. Author list, actual mod settings, preview and per-site native edits", function()
    Engine.resetSession()
    local wm = makeMockWorldMap()
    ISWorldMap_instance = wm
    local opts = require("CML_Options")
    local oldLanguage = getTextOrNull
    function getTextOrNull(key)
        if key == "UI_CML_Author_cn_MapLabel_Atlanta" then return "Atlanta-CN" end
        if key == "UI_CML_Author_en_MapLabel_Atlanta" then return "Atlanta" end
        return oldLanguage(key)
    end
    mockActiveMods = { "Atlanta" }
    local function river(x,y,player)
        local sym = makeSym("text", x, y, { user=player, layerID="text-water-nofade",
            untran="MapLabel_SaltRiver", scale=0.666, rot=13 })
        sym.setPosition = function(s, nx, ny) s._x, s._y = nx, ny end
        return sym
    end
    local first, other, note = river(12511,6734,false), river(12901,6907,false), river(12511,6734,true)
    mapSymbols = { first, other, note }
    assertTrue(Engine.sync(wm), "initial author map")
    local queue = nil
    DebugTool.setDraftStorageBackend({
        read = function() return queue, nil end,
        write = function(raw) queue = raw; return true end,
    })
    local win = DebugTool.openModLabelWorkbench(wm, 6388, 9346)
    assertTrue(win ~= nil, "author form opens")
    local draft = win:collectDraftTable()
    assertEq(draft.textCn, "Atlanta-CN", "independent Chinese field")
    assertEq(draft.textEn, "Atlanta", "independent English field")
    assertEq(tonumber(draft.scale), 8.5, "not template default")
    assertEq(tonumber(draft.x), 11556, "original Atlanta X")
    assertEq(tonumber(draft.y), 12987, "original Atlanta Y")
    assertEq(draft.workshopId, "3580819781", "existing workshop")
    win.pickBtn.onclick(win)
    assertFalse(win:isVisible())
    wm:onMouseDown(77,51)
    wm:onMouseUp(77,51)
    assertTrue(win:isVisible())
    assertEq(tonumber(win:collectDraftTable().x),10770)
    assertEq(tonumber(win:collectDraftTable().y),9510)
    assertEq(win:collectDraftTable().textCn,"Atlanta-CN")
    assertEq(queue,nil,"pick cannot save a draft")
    win:onNewLabel()
    assertEq(tonumber(win:collectDraftTable().x), 6388, "new label uses click")
    win.textEnBox:setText("Test place")
    win.textCnBox:setText("Test place")
    local oldClip=Clipboard.getClipboard()
    assertTrue(DebugTool.validateDraftInput(win:collectDraftTable(),true)~=nil,"coordinate key allowed for preview")
    win:onCopyEntry()
    assertTrue(win.statusIsError and win.idsOpen and Clipboard.getClipboard()==oldClip,"copy rejects placeholder")
    win.keyBox:setText("MapLabel_New_9865_9632_2")
    win:onSaveDraft()
    assertTrue(win.statusIsError and queue==nil and win.keyBox.focused,"do not persist a coordinate key")
    win.keyBox:setText("MapLabel_NewLocation")
    assertFalse(DebugTool.validateDraftInput(win:collectDraftTable()))
    win.keyBox:setText("MapLabel_NewRiverTest")
    assertTrue(DebugTool.validateDraftInput(win:collectDraftTable())~=nil,"legitimate New prefix")
    win.keyBox:setText("MapLabel_Atlanta")
    win:onSaveDraft()
    assertTrue(win.statusIsError and queue == nil, "new cannot silently overwrite a known key")
    win:openList()
    assertEq(#win.labelList.items, 1, "only active mod")
    local oldRead = getTextOrNull
    getTextOrNull = function(k)
        if k == "UI_CML_Author_cn_MapLabel_Atlanta" then return "City\r\nCommunity" end
        if k == "UI_CML_Author_en_MapLabel_Atlanta" then return "Atlanta <BR /> ChineseCommunity" end
        return oldRead(k)
    end
    win:showList("mod")
    assertEq(win.labelList.items[1].text,"City Community  /  Atlanta ChineseCommunity")
    local listWidth = win.labelList.width
    win.labelList.width = 150
    win:showList("mod")
    local short = win.labelList.items[1]
    assertTrue(short.text:sub(-3)=="..." and short.item.detail:sub(-3)=="...", "two fitted lines")
    assertTrue(short.tooltip:find("ChineseCommunity",1,true) ~= nil, "tooltip retains full label")
    assertEq(short.item.textCn, "City\r\nCommunity", "list cannot mutate original translations")
    win.labelList.width, getTextOrNull = listWidth, oldRead
    win:showList("mod")
    local jump = mapAPI.transitionTo
    local jumpX = nil
    mapAPI.transitionTo = function(_, x, y, z) jumpX = x end
    win:jumpToSelected()
    assertEq(jumpX, 11556, "jump uses label position")
    mapAPI.transitionTo = jump
    win:editSelected()
    assertTrue(win.browsing and win.switchConfirm~=nil,"editing another row protects an unsaved draft")
    win:editSelected()
    local function openStyle()
        win:onStyle()
        local panel=wm._cmlAuthorStyle
        assertTrue(panel~=nil,tostring(win.statusMsg))
        assertFalse(win:isVisible())
        panel:render()
        assertTrue(Engine.sync(wm))
        assertTrue(panel.live~=nil,"sample must be tracker-owned")
        assertFalse(mapSymbols[panel.live.index+1]:isUserDefined())
        return panel
    end
    local panel=openStyle()
    assertEq(panel.model:current().scale,8.5)
    assertEq(PackManagerUI.open(wm),nil)
    assertFalse(SelectionTool.start(wm))
    panel.rgbBox:setText("invalid")
    panel:action("Apply")
    assertEq(wm._cmlAuthorStyle,panel)
    panel.rgbBox:setText("#FF0080")
    panel:action("Tab","Size")
    panel:render()
    assertEq(mapSymbols[panel.live.index+1]:getRed(),1)
    panel:action("Anchor",0)
    assertEq(panel.model:current().anchorX,0)
    panel:action("Undo")
    assertEq(panel.model:current().anchorX,0.5)
    panel:action("Move")
    wm:onMouseDown(50,60)
    wm:onMouseUpOutside(0,0)
    assertEq(panel.model:current().x,11556)
    wm:onMouseDown(50,60)
    wm:onMouseMove(1,2)
    wm:onMouseUp(88,96)
    assertEq(panel.model:current().x,10880)
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertEq(wm._cmlAuthorStyle,nil)
    assertTrue(win:isVisible())
    assertEq(tonumber(win:collectDraftTable().x),11556)
    assertEq(queue,nil,"cancel must not queue a draft")
    panel=openStyle()
    local sample=mapSymbols[panel.live.index+1]
    panel.rgbBox:onOtherKey(Keyboard.KEY_ESCAPE)
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertEq(wm._cmlAuthorStyle,nil)
    assertTrue(win:isVisible(),"focused ESC closes one layer")
    for _,s in ipairs(mapSymbols) do assertTrue(s~=sample,"sample removed immediately") end
    panel=openStyle()
    panel:action("Tab","Range")
    panel:render()
    panel:action("UseZoom","minZoom")
    panel:action("Anchor",2)
    panel:action("Move")
    wm:onMouseDown(50,60)
    wm:onMouseUp(70,80)
    panel:action("Apply")
    assertEq(queue,nil,"apply only changes form")
    assertEq(tonumber(win:collectDraftTable().x),10700)
    assertEq(win.stylePatch.anchorX,1)
    assertEq(win.stylePatch.minZoom,12)
    local rec=DebugTool.validateDraftInput(win:collectDraftTable())
    assertTrue(Json.decode(DebugTool.formatModEntryJson(rec))~=nil)
    win.textEnBox:setText("ATL updated")
    win.textCnBox:setText("ATL updated")
    win:onSaveDraft()
    assertFalse(win.statusIsError, "existing label update")
    local live = 0
    for _, sym in ipairs(mapSymbols) do
        if sym:getTranslatedText() == "ATL updated" then live = live + 1 end
    end
    assertEq(live, 1, "draft overrides installed translation")
    assertTrue(queue:find('"anchorX":1',1,true)~=nil)
    panel=openStyle()
    assertEq(panel.model:current().anchorX,1)
    panel:finish(false)
    win:showList("extra")
    assertTrue(#win.labelList.items >= 19, "vanilla extras")
    local oldScroll=win.labelList.vscroll
    win.labelList.vscroll={setHeight=function(s,h) s.height=h end,
        setAnchorBottom=function(s,b) s.bottom=b end}
    win:showList("vanilla")
    assertEq(win.labelList.vscroll.height,win.labelList.height)
    assertEq(win.labelList.vscroll.bottom,false)
    win.labelList.vscroll=oldScroll
    assertEq(#win.labelList.items, 2, "only two genuine river locations")
    for i, item in ipairs(win.labelList.items) do
        if item.item.id == "12511_6734" then win.labelList.selected = i end
    end
    win:editSelected()
    win.textEnBox:setText("Edited river")
    win.textCnBox:setText("Edited river")
    win.xBox:setText("12518")
    win.scaleBox:setText("2.5")
    win:onSaveDraft()
    assertFalse(win.statusIsError, "native save")
    assertTrue(queue:find('"scope":"vanilla"', 1, true) ~= nil, "scope persisted")
    assertEq(first:getTranslatedText(), "Edited river", "native text edited")
    assertEq(first:getWorldX(), 12518, "native position edited")
    assertEq(first:getScale(), 2.5, "native scale edited")
    assertEq(first:getRotation(), 13, "native rotation untouched")
    panel=openStyle()
    assertEq(panel.model:current().rotation,13)
    panel.rgbBox:setText("0,255,0")
    panel:action("Tab","Size")
    panel:action("Anchor",6)
    assertTrue(panel.model:commit({rotation=-34,a=0.45,minZoom=4,maxZoom=15}))
    panel:action("Apply")
    assertEq(first:getRotation(),13,"only detached sample changed")
    win:onSaveDraft()
    assertEq(first:getRotation(),-34)
    assertEq(first:getAnchorY(),1)
    assertEq(first:getGreen(),1)
    assertEq(first:getAlpha(),0.45)
    assertEq(first:getMinZoom(),4)
    assertEq(note:getRotation(),13)
    assertEq(other:getRotation(),13)
    assertEq(other:getUntranslatedText(), "MapLabel_SaltRiver", "other same-name site untouched")
    assertEq(note:getUntranslatedText(), "MapLabel_SaltRiver", "personal note untouched")
    assertTrue(Engine.sync(wm), "repeat sync")
    local oldGet = opts.get
    opts.get = function(key)
        if key == "enableVanillaRewrite" then return false end
        return oldGet(key)
    end
    assertTrue(Engine.sync(wm), "disable native changes")
    assertEq(first:getUntranslatedText(), "MapLabel_SaltRiver", "native text restored")
    assertEq(first:getWorldX(), 12511, "position restored")
    assertEq(first:getScale(), 0.666, "scale restored")
    assertEq(first:getRotation(),13)
    assertEq(first:getGreen(),0.2)
    assertEq(first:getAlpha(),1)
    assertEq(first:getAnchorY(),0.5)
    assertEq(first:getMinZoom(),0)
    assertEq(first:getMaxZoom(),24)
    opts.get = oldGet
    assertTrue(Engine.sync(wm))
    local function selectNative(id)
        win:showList("vanilla")
        for i,item in ipairs(win.labelList.items) do
            if item.item.id==id then win.labelList.selected=i end
        end
        win:reviewRemoval()
    end
    local beforeDelete=queue
    selectNative("12901_6907")
    assertEq(win.removal,nil,"no default-only removal")
    selectNative("12511_6734")
    assertTrue(win.removal~=nil)
    win:handleEscape()
    assertTrue(win.browsing and win.removal==nil)
    assertEq(queue,beforeDelete)
    selectNative("12511_6734")
    local override=Engine.vanillaSites["12511_6734"].override
    override.rotation=5
    win:confirmRemoval()
    assertEq(queue,beforeDelete,"stale preview")
    assertEq(Engine.vanillaSites["12511_6734"].override,override)
    override.rotation=-34
    selectNative("12511_6734")
    win:confirmRemoval()
    assertEq(Engine.vanillaSites["12511_6734"].override,nil)
    assertEq(first:getRotation(),13)
    assertEq(first:getWorldX(),12511)
    assertEq(first:getUntranslatedText(),"MapLabel_SaltRiver")
    assertEq(other:getUntranslatedText(),"MapLabel_SaltRiver")
    assertEq(note:getUntranslatedText(),"MapLabel_SaltRiver")
    local nativeQueue=assert(Json.decode(queue))
    assertEq(nativeQueue[#nativeQueue].sourceKey,"MapLabel_SaltRiver")
    assertEq(nativeQueue[#nativeQueue].before.rotation,-34)
    assertEq(nativeQueue[#nativeQueue].action,"deleteLabel")
    local registry=require("CML_Registry")
    local owner=registry.mods[registry.modsById.atlanta]
    local original=owner.labels[1]
    win:showList("mod")
    win:reviewRemoval()
    assertTrue(win.removal and win.removal.last,"last label flagged")
    DebugTool.setDraftStorageBackend({
        read=function() return queue end,
        write=function() return false,"write failed" end,
    })
    win:confirmRemoval()
    assertEq(owner.labels[1],original,"no removal on IO error")
    local savedQueue=queue
    DebugTool.setDraftStorageBackend({
        read=function() return queue end,
        write=function(txt) queue=txt;return true end,
    })
    local group=registry.vanillaGroups[1]
    local clone={key=original.key,type=original.type,x=12000,y=10000}
    table.insert(group.labels,clone)
    win:reviewRemoval()
    assertEq(win.removal.shared,1)
    assertTrue(win.removal.names>=1)
    win:confirmRemoval()
    assertTrue(queue~=savedQueue)
    assertEq(#owner.labels,0)
    assertEq(group.labels[#group.labels],clone)
    assertTrue(Engine.getDraftDisplayText(original.key)~=nil,"shared translation retained")
    local deleted=assert(Json.decode(queue))
    assertTrue(deleted[#deleted].last)
    assertEq(deleted[#deleted].before.key,original.key)
    table.remove(group.labels)
    owner.labels[1]=original
    win:showList("extra")
    win:editSelected()
    local oldTM=getTextManager
    wm.width,wm.height=800,600
    getTextManager=function() return {getFontHeight=function() return 28 end,
        MeasureStringX=function(_,font,text) return #text*14 end} end
    panel=openStyle()
    assertTrue(panel.height+panel.y<=wm.height and panel.width+panel.x<wm.width)
    local saved=queue
    local handle=mapSymbols[panel.live.index+1]
    panel:render()
    for _,z in ipairs(panel.zones) do
        assertTrue(z.x>=0 and z.x+z.w<=panel.width and z.y>=0 and z.y+z.h<=panel.height)
    end
    wm:close()
    for _,s in ipairs(mapSymbols) do assertTrue(s~=handle,"no leak on map close") end
    assertEq(queue,saved)
    assertEq(wm._cmlDraftWindow,nil)
    assertEq(wm._cmlAuthorStyle,nil)
    getTextManager=oldTM
    DebugTool.resetDraftStorageBackend()
    getTextOrNull = oldLanguage
end)

runTest("16. Region split/merge, history restore, conflict guards and data preservation", function()
    installMemoryBackend()
    memFiles, memStates = {},nil
    PackManager.reset()
    Engine.resetSession()
    local function makePack(id)
        return {schemaVersion=1,packId=id,name=id,version="1.0.0",
            regions={{id="one",name={en="One",cn="CN1"},scope={type="vanilla"},
                symbols={{id="first",kind="text",text="First",x=10180,y=10191}}},
                {id="two",name="Two",scope={type="vanilla"},
                symbols={{id="second",kind="text",text="Second",x=10754,y=9926}}}}}
    end
    local localPack = makePack("a_local")
    local apiPack = makePack("b_api")
    assertTrue(PackManager.importFromJson(assert(Json.encode(localPack))))
    assertTrue(PackManager.registerPack(apiPack,"author"))
    local winMap = makeMockWorldMap()
    ISWorldMap_instance = winMap
    winMap:createChildren()
    local win = PackManagerUI.open(winMap)
    win:setToolMode(true)
    local function pick(packId,idx)
        for _, ent in ipairs(win.packsCache) do
            if ent.packId == packId then
                win:onSelectPack(ent)
                win:onClickRegionRow({packId=packId,region=ent.pack.regions[idx]})
                return
            end
        end
        error("pack not found "..packId)
    end
    pick("a_local",1)
    pick("b_api",1)
    win.outputId:setText("merged")
    win:runTool("Compose")
    assertTrue(win.previewModal ~= nil,tostring(win.statusMsg))
    assertEq(win.previewModal.preview.renamed,1)
    assertEq(win.previewModal.preview.pack.regions[2].id,"one_2")
    assertTrue(PackManager.registerPack(apiPack,"author"))
    win.previewModal:onConfirmImport()
    assertEq(PackManager.getPack("merged"),nil,"stale API binding rejected")
    win.previewModal:close()
    win:setToolMode(false)
    win:refreshData()
    win:setToolMode(true)
    pick("a_local",1)
    pick("b_api",1)
    win.outputId:setText("merged")
    win:runTool("Compose")
    win.previewModal:onConfirmImport()
    assertEq(PackManager.getPack("merged").symbolCount,2)
    assertFalse(PackManager.isPackEnabled("merged"))
    assertEq(#PackManager.getPack("a_local").regions,2)
    win:setToolMode(true)
    pick("a_local",2)
    win:runTool("Remove")
    assertTrue(win.previewModal ~= nil,tostring(win.statusMsg))
    assertEq(win.previewModal.preview.diff.removed,1)
    win.previewModal:onConfirmImport()
    assertEq(#PackManager.getPack("a_local").regions,1)
    win:setToolMode(true)
    pick("a_local",1)
    win:runTool("Remove")
    assertEq(win.previewModal,nil,"last region protected")
    win.outputName:setText("Renamed")
    win:runTool("Rename")
    assertTrue(win.previewModal ~= nil,tostring(win.statusMsg))
    win.previewModal:onConfirmImport()
    assertEq(PackManagerUI.resolveLocalizedName(PackManager.getPack("a_local").regions[1].name),"Renamed")
    win:setToolMode(true)
    win:runTool(2)
    assertTrue(win.previewModal ~= nil,tostring(win.statusMsg))
    assertEq(win.previewModal.preview.diff.added,1)
    win.previewModal:onConfirmImport()
    assertEq(#PackManager.getPack("a_local").regions,2)
    assertEq(PackManager.getPack("a_local").version,"1.0.0")
    assertEq(assert(Json.decode(Storage.readHistory("a_local.json",1))).version,"1.0.2")
    win:close()
    local unchanged = memFiles["a_local.json"]
    Storage.setBackend({
        readPack=function(f) return memFiles[f] end,
        packExists=function(f) return memFiles[f] ~= nil end,
        readHistory=function() return nil end,
        writeHistory=function() return false,"disk full" end,
        writePack=function(f,txt) memFiles[f]=txt;return true end,
    })
    assertFalse(Storage.writePack("a_local.json","{}",{allowOverwrite=true}))
    assertEq(memFiles["a_local.json"],unchanged)
end)

runTest("17. Spatial pack display and export resolution do not mutate source data",function()
    installMemoryBackend()
    memFiles, memStates = {}, nil
    PackManager.reset()
    Engine.resetSession()
    local mi = require("CML_MapIndex")
    local opts = require("CML_Options")
    local old = opts.controls.hideCovered
    local originalMods = mockActiveMods
    mockActiveMods = {"Atlanta","RaccoonCityB42"}
    getLotDirectories = function() return {"Atlanta","Atlanta Expert Spawn Point","RaccoonCity",
        "Brandenburg, KY","Echo Creek, KY","Ekron, KY","Fallas Lake, KY","Irvington, KY",
        "March Ridge, KY","Riverside, KY","Rosewood, KY","Valley Station, KY","West Point, KY","Muldraugh, KY"} end
    getMapFoldersForMod = function(id)
        if id == "Atlanta" then return {"Atlanta","Atlanta Expert Spawn Point"} end
        return {"RaccoonCity"}
    end
    listFilesInModDirectory = function(id,path)
        if id == "Atlanta" then
            if path == "media/maps/Atlanta" then return {"41_48.lotheader","42_49.lotheader"} end
            return {"map.info","spawnpoints.lua","thumb.png"}
        end
        local files = {"map.info","spawnpoints.lua"}
        for x=38,40 do for y=38,41 do files[#files+1]=x.."_"..y..".lotheader" end end
        return files
    end
    opts.controls.hideCovered=nil
    assertEq(opts.get("hideCovered"),true,"coverage default without ModOptions")
    mi.invalidate(true)
    assertTrue(mi.hidden(10390.01,10087.17,nil),"covered vanilla station")
    assertTrue(mi.hidden(10181.45,10345.08,nil),"covered vanilla clay")
    assertTrue(mi.hidden(10495.99,10092.79,nil),"anchor in last covered lot")
    assertFalse(mi.hidden(10496,10092.79,nil),"no lot 41 even inside the priority grid")
    local edge = mi.describePoint(10496,10092.79)
    assertEq(edge.maps[1].status,"NoLot")
    assertEq(edge.owner,nil)
    assertEq(edge.lx,41)
    assertEq(edge.cx,34)
    assertEq(mi.describePoint(10495.99,10092.79).owner,"RaccoonCity")
    assertFalse(mi.hidden(10500,10092.79,nil),"east edge belongs to next cell")
    assertFalse(mi.hidden(10501.13,10092.79,nil),"outside anchor remains visible even if text straddles edge")
    assertFalse(mi.hidden(10491.81,10112.52,{"RaccoonCityB42"}),"keep upper map label")
    local data = {schemaVersion=1,packId="check_map",name="Map",regions={
        {id="one",name="Area",scope={type="vanilla"},symbols={
            {id="in",kind="text",text="Old",x=10180,y=10191},
            {id="out",kind="text",text="Keep",x=10754,y=9926}}}}}
    assertTrue(PackManager.registerPack(data,"test"))
    assertTrue(PackManager.setPackAndRegionEnabled("check_map",true,"one",true))
    assertEq(#PackManager.collectActiveSymbols(),1)
    assertEq(PackManager.getPack("check_map").symbolCount,2)
    local cov = require("CML_Coverage")
    local report = cov.inspect(10180,10191)
    assertEq(report.owner,"RaccoonCity")
    assertEq(report.maps[1].rank,3,"save rank preserved, spawn-only directory omitted")
    local function find(report,source)
        for _,row in ipairs(report.labels) do if row.source==source then return row end end
        error("missing coverage source " .. source)
    end
    assertFalse(find(report,"MapLabel_RaccoonCity").hidden,"same coordinates, different map")
    assertTrue(find(report,"check_map/one/in").hidden)
    assertEq(find(report,"check_map/one/in").reason,"Below")
    local text=cov.text(cov.rows(report))
    assertTrue(text:find("check_map/one/in",1,true)~=nil)
    assertFalse(text:find("check_map/one/out",1,true)~=nil)
    assertEq(#PackManager.collectActiveSymbols(),1,"inspection cannot change the filter")
    local ui=makeMockWorldMap()
    local oldShift,oldDebug=shiftDown,mockIsDebug
    shiftDown,mockIsDebug=true,false
    ui:onRightMouseUp(18,119.1)
    assertEq(ui._cmlCoverage,nil,"drawing tools win")
    ui.symbolsUI.currentTool=nil
    ui.width,ui.height=800,600
    ui:onRightMouseUp(18,119.1)
    shiftDown,mockIsDebug=oldShift,oldDebug
    local win=ui._cmlCoverage
    assertTrue(win~=nil and #win.list.items>2,"Shift-right-click opens coverage")
    assertEq(win.wy,mapAPI:uiToWorldY(18,119.1),"window placement must preserve world Y")
    assertEq(win.snapshot.y,win.wy)
    assertTrue(win.rows[3].toggle and not win.expanded)
    win:locate(win.rows[3])
    assertTrue(win.expanded and #win.rows>4 and win.rows[4].anchor.y==win.wy)
    win:locate(win.rows[3])
    assertFalse(win.expanded)
    local clip=clipboardVal
    win:copyReport()
    assertTrue(clipboardVal:find("check_map/one/in",1,true)~=nil)
    clipboardVal=clip
    local center=mapAPI.centerOn
    local cx,cy=mapAPI.getCenterWorldX,mapAPI.getCenterWorldY
    mapAPI.getCenterWorldX,mapAPI.getCenterWorldY=nil,nil
    local located
    mapAPI.centerOn=function(_,x,y) located=x==10180 and y==10191 end
    for _,item in ipairs(win.list.items) do
        if item.item.anchor and item.item.anchor.source=="check_map/one/in" then
            win.list._onFn(win.list._onTarget,item.item)
        end
    end
    assertFalse(located,"selecting a card does not move the camera")
    win.locateBtn.onclick(win)
    assertTrue(located and win.resultStrip,"locate selected anchor")
    win.resultStrip.actions[3].onclick(win)
    assertTrue(win.list.visible and not win.resultStrip)
    local drawCount, before = 0, #mapSymbols
    ui.drawRect=function() drawCount=drawCount+1 end
    win:drawLocator()
    assertEq(drawCount,4,"transient crosshair")
    assertEq(#mapSymbols,before,"locator never creates symbols")
    mapAPI.getCenterWorldX=function() return 14000 end
    mapAPI.getCenterWorldY=function() return 12000 end
    mapAPI.centerOn=function(_,x,y) located=x==10180 and y==10191 end
    win:locate({anchor={x=10180,y=10191}})
    assertTrue(located,"center the target above the folded strip")
    mapAPI.centerOn,mapAPI.getCenterWorldX,mapAPI.getCenterWorldY=center,cx,cy
    local esc=mapClosedByEsc
    mapClosedByEsc=false
    assertTrue(ui:isKeyConsumed(Keyboard.KEY_ESCAPE))
    ui:onKeyPress(Keyboard.KEY_ESCAPE)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertFalse(mapClosedByEsc)
    assertTrue(ui._cmlCoverage==win and not win.resultStrip and win.list.visible,"Esc returns to coverage cards first")
    ui:onKeyPress(Keyboard.KEY_ESCAPE)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertFalse(mapClosedByEsc)
    assertEq(ui._cmlCoverage,nil)
    mapClosedByEsc=esc
    DebugTool.openCoverage(ui,10180,10191)
    ui:close()
    assertEq(ui._cmlCoverage,nil,"no orphaned diagnostic window")
    assertEq(PackExporter.suggestScopeFromCenter(10180,10191).scopeType,"mod")
    assertEq(PackExporter.suggestScopeFromCenter(10754,9926).scopeType,"vanilla","outside footprint despite nearby anchor")
    opts.controls.hideCovered={value=false}
    assertEq(#PackManager.collectActiveSymbols(),2)
    local kept=cov.inspect(10180,10191)
    assertFalse(find(kept,"check_map/one/in").hidden)
    assertEq(find(kept,"check_map/one/in").reason,"Disabled")
    mockActiveMods = originalMods
    opts.controls.hideCovered=old
    getLotDirectories,getMapFoldersForMod,listFilesInModDirectory=nil,nil,nil
    mi.invalidate(true)
end)

runTest("18. B42-style storage rotates independently and refuses unverified history writes", function()
    local original = getModStorage
    Storage.resetBackend()
    local files = {["packs/demo.json"]="v0"}
    local failWrite, drift = false,false
    getModStorage = function()
        return {
            exists = function(_,name) return files[name] ~= nil end,
            reader = function(_,name)
                local raw = files[name]
                if not raw then return nil end
                return {readLine=function() local v=raw;raw=nil;return v end, close=function() end}
            end,
            writer = function(_,name)
                return {write=function(_,raw)
                    if name:find("history/",1,true) then
                        if failWrite then return end
                        if drift then files["packs/demo.json"]="external" end
                    end
                    files[name]=raw
                end,close=function() end}
            end,
        }
    end
    for i=1,4 do
        local ok, err = Storage.writePack("demo.json","v"..i,{allowOverwrite=true,expectedOriginalRaw="v"..(i-1)})
        assertTrue(ok,tostring(err))
    end
    assertEq(Storage.readHistory("demo.json",1),"v3")
    assertEq(Storage.readHistory("demo.json",3),"v1")
    assertEq(Storage.readHistory("../demo.json",1),nil)
    failWrite=true
    assertFalse(Storage.writePack("demo.json","test",{allowOverwrite=true}))
    assertEq(files["packs/demo.json"],"v4")
    failWrite,drift=false,true
    assertFalse(Storage.writePack("demo.json","test",{allowOverwrite=true}))
    assertEq(files["packs/demo.json"],"external")
    getModStorage=original
end)

runTest("19. Local coverage preview, priority, native isolation and session cleanup",function()
    installMemoryBackend()
    memFiles,memStates={},nil
    PackManager.reset()
    Engine.resetSession()
    local mi=require("CML_MapIndex")
    local opts=require("CML_Options")
    local old,mods=opts.controls.hideCovered,mockActiveMods
    opts.controls.hideCovered={value=true}
    mockActiveMods={"Upper"}
    local dirs={"Top","Muldraugh, KY"}
    getLotDirectories=function() return dirs end
    getMapFoldersForMod=function(id) if id=="Upper" then return {"Top"} end return {} end
    listFilesInModDirectory=function() return {"39_38.lotheader","40_39.lotheader"} end
    mi.invalidate(true)
    local data={schemaVersion=1,packId="local_test",name="Test",regions={
        {id="one",name="Region",scope={type="vanilla"},symbols={
            {id="inside",kind="text",text="Lower",x=10480,y=10060},
            {id="edge",kind="text",text="At edge",x=10497,y=10070},
            {id="other",kind="text",text="Neighbour",x=10300,y=10070}}}}}
    assertTrue(PackManager.registerPack(data,"test"))
    assertTrue(PackManager.setPackAndRegionEnabled("local_test",true,"one",true))
    local ui=makeMockWorldMap()
    ui.width,ui.height=800,600
    ui.mapAPI={
        uiToWorldX=function(_,x,y) return x+10000 end,
        uiToWorldY=function(_,x,y) return y+9800 end,
        worldToUIX=function(_,x,y) return x-10000 end,
        worldToUIY=function(_,x,y) return y-9800 end
    }
    local function rect(x,y,r,b)
        ui:onMouseDown(x,y)
        ui._mx,ui._my=r,b
        ui:onMouseMove(r-x,b-y)
        ui:onMouseUp(r,b)
    end
    local previous={active=false,ops={{kind="rect"}},cachedScan={textCount=7}}
    ui._cmlSelectionSession=previous
    local function edit()
        local win=DebugTool.openCoverage(ui,10480,10060)
        assertTrue(win.areaButton.enabled)
        win.areaButton.onclick(win)
        assertEq(ui._cmlCoverage,nil)
        local s=ui._cmlSelectionSession
        assertTrue(s.active and s.area~=nil)
        return s,s.toolbar
    end
    local originalScan=PackExporter.scanSymbols
    PackExporter.scanSymbols=function() error("coverage must not read player notes") end
    local s,tb=edit()
    assertEq(#s.ops,0)
    assertFalse(SelectionTool.applyAreas(ui),"empty new draft")
    assertEq(PackManagerUI.open(ui),nil,"no pack manager over the area toolbar")
    for i,a in ipairs(tb.children) do
        assertTrue(a.x+a.width<=tb.width,"toolbar bounds")
        for k=i+1,#tb.children do
            local b=tb.children[k]
            assertFalse(a.x<b.x+b.width and b.x<a.x+a.width and a.y<b.y+b.height and b.y<a.y+a.height,"area buttons overlap")
        end
    end
    assertEq(SelectionTool.openExportModal(ui),nil)
    assertEq(SelectionTool.openFullMapExportModal(ui),nil)
    assertFalse(SelectionTool.start(ui))
    rect(470,245,490,285)
    assertEq(s.area.preview.show,1)
    assertTrue(mi.hidden(10480,10060,nil),"preview does not mutate active rule")
    tb.hideBtn.onclick(tb)
    tb.penBtn.onclick(tb)
    ui:onMouseDown(450,220)
    ui:onMouseDown(520,220)
    ui:onMouseDown(520,310)
    ui:onMouseDown(450,310)
    assertFalse(SelectionTool.applyAreas(ui),"open pen cannot be applied")
    tb.priorityBtn.onclick(tb)
    assertEq(s.area.priority,"keep","cannot change priority in an open stroke")
    assertTrue(SelectionTool.finalizePenPolygon(ui))
    assertEq(#s.ops,2)
    assertEq(s.area.preview.hide,1)
    assertEq(s.area.preview.show,1,"keep wins even when hide drawn last")
    ui._mx,ui._my=480,260
    ui:render()
    assertEq(s.area.preview.cursor,"keep")
    assertEq(mi.areaSample(s.area.preview.rule,10501,10070),nil,"clip to the edited map")
    assertEq(mi.areaSample(s.area.preview.rule,10470,10045),"keep","inclusive shared boundary")
    tb.priorityBtn.onclick(tb)
    assertEq(s.area.priority,"last")
    assertEq(s.area.preview.show,0,"last hide keeps the currently hidden point hidden")
    assertEq(s.area.preview.hide,1,"the lot gap still changes")
    assertEq(mi.areaSample(s.area.preview.rule,10470,10045),"hide")
    assertFalse(mi.decision(10480,10060,mi.GLOBAL_SCOPE,s.area.preview.rule))
    assertFalse(mi.decision(10480,10060,{"Upper"},s.area.preview.rule))
    assertFalse(mi.hidden(10497,10070,nil),"preview never publishes a draft")
    for i=1,20 do ui:render() end
    local g=s.area.preview.grid
    assertEq(s.area.preview.cursor,"hide")
    assertTrue(#g.dots>0)
    for _,d in ipairs(g.dots) do
        assertFalse(d.keep,"later polygon covers every green point")
        assertTrue(d.x<500,"no tint across grid boundary")
    end
    local visited=g.cursor
    ui:render()
    assertEq(g.cursor,visited,"finished grid cached")
    local prior=ui.mapAPI.uiToWorldX
    ui.mapAPI.uiToWorldX=function(_,x,y) return x+10050 end
    ui:render()
    assertEq(s.area.preview.cursor,"auto")
    assertTrue(s.area.preview.grid~=g and #s.area.preview.grid.dots==0,"pan drops stale dots")
    ui.mapAPI.uiToWorldX=prior
    tb.rectBtn.onclick(tb)
    tb.keepBtn.onclick(tb)
    rect(472,248,485,274)
    assertEq(s.area.preview.show,1,"newer green wins within a newer red")
    assertEq(mi.areaSample(s.area.preview.rule,10471,10060),"hide")
    assertEq(mi.areaSample(s.area.preview.rule,10480,10060),"keep")
    assertTrue(SelectionTool.undo(ui))
    assertEq(s.area.priority,"last")
    assertEq(s.area.preview.show,0)
    tb.clearBtn.onclick(tb)
    assertEq(s.area.priority,"keep")
    assertTrue(SelectionTool.undo(ui))
    assertEq(s.area.priority,"last")
    assertEq(#s.ops,2)
    assertTrue(SelectionTool.undo(ui),"undo priority first")
    assertEq(s.area.priority,"keep")
    assertEq(#s.ops,2)
    assertEq(s.area.preview.show,1)
    ui:render()
    assertTrue(SelectionTool.applyAreas(ui))
    assertEq(ui._cmlSelectionSession,previous,"original export session restored")
    assertEq(previous.cachedScan.textCount,7)
    assertTrue(Engine.isDirty())
    s.ops[1].rect.x1=0
    s.ops[2].points[1].x=999999
    assertFalse(mi.hidden(10480,10060,nil))
    assertTrue(mi.nativeHidden(10480,10060,nil),"native visibility unaffected by keep")
    assertTrue(mi.hidden(10300,10070,nil),"neighbour still hidden")
    assertFalse(mi.hidden(10480,10060,{"Upper"}))
    assertTrue(mi.hidden(10497,10070,nil),"explicit hide in a priority cell lot gap")
    assertFalse(mi.nativeHidden(10497,10070,nil))
    assertFalse(mi.hidden(10497,10070,{"Unknown"}))
    assertFalse(mi.hidden(10497,10070,{"Upper"}))
    assertFalse(mi.hidden(10501,10070,nil),"outside priority area never hidden")
    assertEq(mi.at(10497,10070),nil,"rule cannot manufacture a map owner")
    assertEq(mi.describePoint(10480,10060).reason,"AreaKeep")
    assertEq(mi.describePoint(10497,10070).reason,"AreaHide")
    local active=PackManager.collectActiveSymbols()
    assertEq(#active,1)
    assertEq(active[1].symbol.id,"inside")
    assertEq(PackManager.getPack("local_test").symbolCount,3)
    mi.invalidate(false)
    assertTrue(mi.hidden(10497,10070,nil),"normal reload keeps rules")
    s,tb=edit()
    assertEq(s.ops[1].rect.x1,10470,"private rectangle snapshot")
    assertEq(s.ops[2].points[1].x,10450,"private polygon snapshot")
    tb.clearBtn.onclick(tb)
    assertEq(#s.ops,0)
    assertEq(s.area.preview.show,1)
    assertEq(s.area.preview.hide,1)
    assertTrue(SelectionTool.undo(ui))
    assertEq(#s.ops,2)
    assertTrue(SelectionTool.undo(ui))
    assertEq(#s.ops,1)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(mi.hidden(10497,10070,nil),"cancel does not apply undo")
    s,tb=edit()
    SelectionTool.clear(ui)
    assertTrue(SelectionTool.applyAreas(ui),"restore automatic behavior")
    assertTrue(mi.hidden(10480,10060,nil))
    assertFalse(mi.hidden(10497,10070,nil))
    s,tb=edit()
    rect(470,245,490,285)
    mi.invalidate(false)
    assertFalse(SelectionTool.applyAreas(ui),"stale editor blocked on reload")
    SelectionTool.stop(ui)
    s,tb=edit()
    rect(470,245,490,285)
    assertTrue(PackManager.setPackEnabled("local_test",false))
    assertFalse(SelectionTool.applyAreas(ui),"reject stale preview if a pack changes")
    assertTrue(mi.hidden(10480,10060,nil))
    ui:close()
    assertFalse(SelectionTool.isActive(ui))
    assertTrue(PackManager.setPackEnabled("local_test",true))
    local oldWin=DebugTool.openCoverage(ui,10480,10060)
    mi.invalidate(false)
    oldWin.areaButton.onclick(oldWin)
    assertFalse(SelectionTool.isActive(ui),"stale report refreshes before allowing a new edit")
    oldWin:close()
    local originalVisit = Engine.visitCoverageLabels
    Engine.visitCoverageLabels=function() error("broken provider") end
    s,tb=edit()
    rect(470,245,490,285)
    assertFalse(tb.applyBtn.enabled)
    assertFalse(SelectionTool.applyAreas(ui))
    SelectionTool.stop(ui)
    Engine.visitCoverageLabels=originalVisit
    s,tb=edit()
    rect(470,245,490,285)
    assertTrue(SelectionTool.applyAreas(ui))
    opts.controls.hideCovered.value=false
    assertFalse(SelectionTool.startAreas(ui,10480,10060))
    opts.controls.hideCovered.value=true
    dirs={"Top","Mystery","Muldraugh, KY"}
    mi.invalidate(false)
    assertFalse(SelectionTool.startAreas(ui,10480,10060))
    dirs={"Top","Muldraugh, KY"}
    mi.invalidate(true)
    assertTrue(mi.hidden(10480,10060,nil),"session reset clears overrides")
    PackExporter.scanSymbols=originalScan
    mockActiveMods=mods
    opts.controls.hideCovered=old
    getLotDirectories,getMapFoldersForMod,listFilesInModDirectory=nil,nil,nil
    mi.invalidate(true)
end)

runTest("20. Per-world coverage persistence, isolation and recovery",function()
    local mi=require("CML_MapIndex")
    local opts=require("CML_Options")
    local Areas=require("CML_CoverageAreas")
    local Store=require("CML_CoverageStore")
    local old,mods=opts.controls.hideCovered,mockActiveMods
    local save,ip,port,ms=getCurrentSaveName,getServerIP,getServerPort,getModStorage
    local world="One"
    getCurrentSaveName=function() return "C:\\Test\\Saves\\Sandbox\\"..world end
    mockIsClient=false
    opts.controls.hideCovered={value=true}
    mockActiveMods={"Upper"}
    local dirs={"Top","East","Muldraugh, KY"}
    getLotDirectories=function() return dirs end
    getMapFoldersForMod=function() return {"Top","East"} end
    listFilesInModDirectory=function(id,path)
        if path=="media/maps/Top" then return {"39_38.lotheader","40_39.lotheader"} end
        return {"41_48.lotheader","42_49.lotheader"}
    end
    local files,reads,fail={},0,nil
    local readFault,afterWrite
    Storage.setBackend({
        listPacks=function() return {} end,readStates=function() return {} end,
        readCoverage=function(path)
            reads=reads+1
            if readFault and readFault(path) then return nil,"injected read failure" end
            return files[path]
        end,
        writeCoverage=function(path,text)
            if fail==path then fail=nil; files[path]=text:sub(1,16); return false end
            files[path]=text
            if afterWrite then afterWrite(path) end
            return true
        end
    })
    PackManager.reset()
    Engine.resetSession()
    local ctx=Store.context()
    assertTrue(ctx~=nil,"B42 absolute save directory")
    assertEq(ctx.scope.mode,"Sandbox")
    assertEq(ctx.scope.world,world)
    local path="coverage/"..ctx.file..".json"
    local bak="coverage/"..ctx.file..".bak.json"
    local ui=makeMockWorldMap()
    ui.width,ui.height=800,600
    ui.mapAPI={
        uiToWorldX=function(_,x,y) return x+10000 end,
        uiToWorldY=function(_,x,y) return y+9800 end,
        worldToUIX=function(_,x,y) return x-10000 end,
        worldToUIY=function(_,x,y) return y-9800 end
    }
    local function edit()
        assertTrue(SelectionTool.startAreas(ui,10480,10060))
        return ui._cmlSelectionSession
    end
    local s=edit()
    ui:onMouseDown(470,245)
    ui._mx,ui._my=490,285
    ui:onMouseMove(20,40)
    ui:onMouseUp(490,285)
    assertTrue(s.toolbar.saveBtn.enabled)
    s.toolbar.saveBtn.onclick(s.toolbar)
    assertFalse(SelectionTool.isActive(ui))
    local first=files[path]
    assertTrue(first~=nil,"saved via toolbar")
    assertFalse(mi.hidden(10480,10060,nil))
    assertTrue(mi.nativeHidden(10480,10060,nil))
    local n=reads
    Areas.sync(false)
    assertEq(reads,n,"no disk reads per sync")
    local east=Areas.begin(10550,12380)
    assertTrue(east~=nil,"second directory")
    assertEq(east.target.dir,"East")
    local tri=PackExporter.makePolyOp("add",{{x=10510,y=12350},{x=10610,y=12350},{x=10550,y=12400}})
    local draft={area=east,ops={tri},penVertices={}}
    Areas.refresh(draft)
    assertTrue(Areas.apply(draft,true))
    assertEq(files[bak],first)
    local both=files[path]
    assertEq(Json.decode(both).version,1,"legacy policy stays in legacy format")
    s=edit()
    assertEq(s.area.priority,"keep")
    s.toolbar.hideBtn.onclick(s.toolbar)
    ui:onMouseDown(475,250)
    ui._mx,ui._my=485,270
    ui:onMouseMove(10,20)
    ui:onMouseUp(485,270)
    assertEq(#s.ops,2)
    s.toolbar.priorityBtn.onclick(s.toolbar)
    assertTrue(SelectionTool.applyAreas(ui,true))
    assertEq(files[bak],both)
    local ordered=files[path]
    local doc=Json.decode(ordered)
    assertEq(doc.version,2)
    assertEq(doc.maps[1].priority,"keep")
    assertEq(doc.maps[2].priority,"last")
    Engine.resetSession()
    Areas.sync(false)
    assertEq(mi.describePoint(10480,10060).areaPriority,"last")
    assertTrue(mi.hidden(10480,10060,nil),"newer hide survives restart")
    assertFalse(mi.hidden(10471,10060,nil),"outer keep survives restart")
    assertFalse(mi.hidden(10550,12380,nil),"other directory unchanged")
    s=edit()
    assertEq(s.area.priority,"last")
    s.toolbar.priorityBtn.onclick(s.toolbar)
    assertTrue(SelectionTool.applyAreas(ui))
    assertFalse(mi.hidden(10480,10060,nil),"temporary keep wins")
    assertEq(files[path],ordered)
    s=edit()
    assertEq(s.area.priority,"keep")
    s.toolbar.priorityBtn.onclick(s.toolbar)
    SelectionTool.stop(ui)
    assertFalse(mi.hidden(10480,10060,nil),"cancel does not change applied policy")
    Engine.resetSession()
    Areas.sync(false)
    assertTrue(mi.hidden(10480,10060,nil))
    for _,bad in ipairs({"unknown",false,0,Json.null}) do
        doc.maps[2].priority=bad
        files[path]=Json.encode(doc)
        assertEq(Store.load(ctx).error,"AreaInvalid")
    end
    doc.maps[2].priority=nil
    files[path]=Json.encode(doc)
    assertEq(Store.load(ctx).error,"AreaInvalid","missing explicit v2 priority")
    doc.version=1
    files[path]=Json.encode(doc)
    assertEq(Store.load(ctx).error,"AreaInvalid","v1 must not contain priority")
    files[path]=ordered
    s=edit()
    s.toolbar.priorityBtn.onclick(s.toolbar)
    assertTrue(SelectionTool.undo(ui))
    assertTrue(SelectionTool.undo(ui))
    assertEq(#s.ops,1)
    s.toolbar.priorityBtn.onclick(s.toolbar)
    assertTrue(SelectionTool.applyAreas(ui,true))
    assertEq(files[path],both,"last ordered map converted back to legacy")
    assertEq(files[bak],ordered)
    Engine.resetSession()
    Areas.sync(false)
    assertEq(mi.describePoint(10480,10060).areaSource,"AreaSaved")
    assertFalse(mi.hidden(10480,10060,nil))
    assertFalse(mi.hidden(10550,12380,nil))
    s=edit()
    SelectionTool.clear(ui)
    assertTrue(SelectionTool.applyAreas(ui))
    assertTrue(mi.hidden(10480,10060,nil))
    assertEq(mi.describePoint(10480,10060).areaSource,"AreaReset")
    Areas.sync(true)
    assertTrue(mi.hidden(10480,10060,nil),"reload keeps session override")
    assertEq(files[path],both)
    Engine.resetSession()
    Areas.sync(false)
    assertFalse(mi.hidden(10480,10060,nil))
    dirs={"East","Muldraugh, KY"}
    mi.invalidate(false)
    assertEq(mi.describePoint(10550,12380).paused[1],"Top")
    dirs={"Top","East","Muldraugh, KY"}
    mockActiveMods={"Replacement"}
    mi.invalidate(false)
    assertFalse(Areas.begin(10480,10060).canSave,"changed owner")
    assertTrue(mi.hidden(10480,10060,nil))
    mockActiveMods={"Upper"}
    mi.invalidate(false)
    s=edit()
    world="Two"
    assertFalse(SelectionTool.applyAreas(ui,true),"world changed mid-draft")
    SelectionTool.stop(ui)
    Areas.sync(false)
    assertTrue(mi.hidden(10480,10060,nil))
    local other=Store.context()
    files["coverage/"..other.file..".json"]=both
    assertEq(Store.load(other).error,"AreaInvalid","wrong scope")
    world="One"
    mockIsClient=true
    getServerIP=function() return "localhost" end
    getServerPort=function() return "16261" end
    local server=Store.context()
    getServerPort=function() return "16262" end
    assertTrue(server.file~=ctx.file and Store.context().file~=server.file)
    getServerPort=nil
    assertEq(Store.context(),nil)
    mockIsClient=false
    Areas.sync(false)
    local baseline=Store.load(ctx)
    local target=mi.areaTarget(10480,10060)
    files[path]=first
    local result,err=Store.save(baseline,target,{})
    assertEq(err,"DiskChanged")
    assertEq(files[path],first)
    files[path]=both
    fail=path
    result,err=Store.save(baseline,target,{})
    assertEq(err,"WriteFailed")
    assertEq(files[path],both,"partial write restored")
    assertEq(files[bak],both)
    do
        local function blocked()
            local main,copy=files[path],files[bak]
            local snap=Store.load(ctx)
            assertTrue(snap.error~=nil)
            assertEq(Store.save(snap,target,{}),nil)
            assertEq(files[path],main)
            assertEq(files[bak],copy)
            return snap
        end
        files[path]=nil
        local fallback=blocked()
        assertTrue(fallback.entries.Top and fallback.entries.East,"verified orphan backup is read-only")
        local future=Json.decode(both)
        future.version=3
        local foreign=Json.decode(both)
        foreign.scope.world="Two"
        for _,invalid in ipairs({Json.encode(future),Json.encode(foreign),"{"}) do
            files[path],files[bak]=invalid,both
            assertEq(blocked().entries.Top,nil,"never mask an invalid main with its backup")
            files[path],files[bak]=nil,invalid
            assertEq(blocked().entries.Top,nil,"never route a foreign backup")
            files[path]=both
            assertTrue(blocked().entries.Top~=nil,"valid main stays visible")
        end
        files[bak]=first
        readFault=function(p) return p==bak end
        assertEq(blocked().error,"AreaRead")
        readFault=nil
        local snap=Store.load(ctx)
        files[bak]=ordered
        result,err=Store.save(snap,target,{})
        assertEq(err,"DiskChanged")
        assertEq(files[bak],ordered)
        assertEq(files[path],both)
        snap=Store.load(ctx)
        afterWrite=function(p)
            if p==bak then readFault=function(k) return k==bak end end
        end
        result,err=Store.save(snap,target,{})
        afterWrite,readFault=nil,nil
        assertEq(err,"WriteFailed")
        assertEq(files[path],both,"unverified backup blocks main write")
        files[bak]=ordered
        snap=Store.load(ctx)
        afterWrite=function(p) if p==bak then world="Two" end end
        result,err=Store.save(snap,target,{})
        afterWrite=nil
        assertEq(err,"Stale")
        assertEq(files[path],both,"world switch during rotation blocks main write")
        world="One"
        snap=Store.load(ctx)
        afterWrite=function(p) if p==path then world="Two" end end
        result,err=Store.save(snap,target,{})
        afterWrite=nil
        assertEq(err,"Stale","never publish an old world's verified result")
        assertEq(Store.load(ctx).error,"AreaNoSave")
        world="One"
        files[path]=both
        for _,replacement in ipairs({false,first}) do
            snap=Store.load(ctx)
            afterWrite=function(p)
                if p==path then readFault=function(k) return k==path end end
            end
            result,err=Store.save(snap,target,{})
            afterWrite=nil
            assertEq(err,"Recovery")
            assertEq(Store.load(ctx).error,"AreaRead")
            assertEq(Store.save(snap,target,{}),nil,"cannot retry unverified write")
            if replacement then files[path]=replacement end
            readFault=nil
            assertEq(Store.load(ctx).raw,replacement or both,"restore ours, preserve unrelated bytes")
            assertEq(files[bak],both)
        end
        files[path]=both
        snap=Store.load(ctx)
        afterWrite=function(p)
            if p==path then readFault=function(k) return k==path end end
        end
        result,err=Store.save(snap,target,{})
        afterWrite,readFault=nil,nil
        assertEq(err,"Recovery")
        files[path]=nil
        assertTrue(blocked().entries.East~=nil,"lost main after read failure stays absent")
        files[path]=both
    end
    local bad=Json.decode(both)
    bad.maps[2].extra=true
    files[path]=Json.encode(bad)
    assertEq(Store.load(ctx).error,"AreaInvalid","do not drop unknown fields")
    bad.maps[2].extra=nil
    bad.maps[2].dir=bad.maps[1].dir
    files[path]=Json.encode(bad)
    assertEq(Store.load(ctx).error,"AreaInvalid")
    bad=Json.decode(both)
    bad.maps[1].ops[1].points[2].x=bad.maps[1].ops[1].points[1].x
    bad.maps[1].ops[1].points[2].y=bad.maps[1].ops[1].points[1].y
    files[path]=Json.encode(bad)
    assertEq(Store.load(ctx).error,"AreaInvalid","degenerate polygon")
    files[path]="{"
    Areas.sync(true)
    s=edit()
    assertFalse(s.area.canSave)
    assertEq(mi.describePoint(10480,10060).areaIssue,"AreaInvalid")
    SelectionTool.stop(ui)
    files[path]=both
    Areas.sync(true)
    s=edit()
    SelectionTool.clear(ui)
    assertFalse(SelectionTool.applyAreas(ui,true),"confirm removal")
    assertEq(files[path],both)
    SelectionTool.undo(ui)
    SelectionTool.clear(ui)
    assertFalse(SelectionTool.applyAreas(ui,true),"reset confirmation tied to current draft")
    assertTrue(SelectionTool.applyAreas(ui,true))
    assertTrue(mi.hidden(10480,10060,nil))
    assertFalse(mi.hidden(10550,12380,nil))
    assertEq(Store.load(ctx).entries.Top,nil)
    assertEq(files[bak],both)
    Storage.resetBackend()
    getModStorage=function()
        return {exists=function() return true end,reader=function() return nil end}
    end
    assertEq(Store.load(ctx).error,"AreaRead")
    -- Match B42's reader/writer surface. Publish bytes on close only.
    local disk={}
    getModStorage=function()
        return {
            exists=function(_,p) return disk[p]~=nil end,
            writer=function(_,p)
                local pending
                return {write=function(_,v) pending=v end,close=function() disk[p]=pending end}
            end,
            reader=function(_,p)
                local line=disk[p]
                return {readLine=function() local v=line; line=nil; return v end,close=function() end}
            end
        }
    end
    local unicode=Json.decode('"\\u6797\\u5730"')
    world=unicode
    local named=Store.context()
    assertEq(named.scope.world,unicode)
    assertTrue(Store.save(Store.load(named),target,{tri})~=nil)
    assertTrue(Store.load(Store.context()).entries.Top~=nil)
    assertEq(Storage.coverageFile("../packs/other",false,"bad"),nil)
    getCurrentSaveName,getServerIP,getServerPort,getModStorage=save,ip,port,ms
    getLotDirectories,getMapFoldersForMod,listFilesInModDirectory=nil,nil,nil
    opts.controls.hideCovered,mockActiveMods=old,mods
    mi.invalidate(true)
end)

runTest("21. Whole-map diagnostics: inventory, ownership, zoom, dependencies and navigation",function()
    installMemoryBackend()
    memFiles,memStates={},nil
    PackManager.reset()
    Engine.resetSession()
    local mi=require("CML_MapIndex")
    local diag=require("CML_Diagnostics")
    local opts=require("CML_Options")
    local old,mods,enabled=opts.controls.hideCovered,mockActiveMods,opts.controls.masterSwitch
    opts.controls.hideCovered={value=true}
    opts.controls.masterSwitch={value=true}
    mockActiveMods={"RaccoonCityB42","LowMap","FarMap"}
    local dirs={"City","Low","Far","Muldraugh, KY"}
    getLotDirectories=function() return dirs end
    getMapFoldersForMod=function(id)
        if id=="RaccoonCityB42" then return {"City"} end
        if id=="LowMap" then return {"Low"} end
        return {"Far"}
    end
    listFilesInModDirectory=function(id)
        if id=="FarMap" then return {"41_48.lotheader","42_49.lotheader"} end
        return {"39_38.lotheader","40_39.lotheader"}
    end
    local function label(id,x,text,lo,hi)
        return {kind="text",id=id,x=x,y=10060,text=text or id,minZoom=lo,maxZoom=hi}
    end
    local function icon(id,x,sid)
        return {kind="texture",id=id,x=x,y=10060,symbolId=sid}
    end
    local symbols={
        label("same1",10480,"Same",0,5),label("same2",10480,"Same",6,12),
        label("same3",10480,"Same",7,11),label("next",10480.01,"Same"),
        icon("fuel",10480,"Fuel"),label("letters",10480,"Fuel"),
        icon("one",10482,"UnknownIcon"),icon("two",10483,"UnknownIcon"),
        icon("three",10484,"OtherIcon"),label("edge",19999.9),label("off",20000)
    }
    for i=1,43 do symbols[#symbols+1]=label("outside_"..i,30000+i) end
    local pack={schemaVersion=1,packId="check",name="Check",
        requiredIconMods={{modId="TestIcons",workshopId="123456789",name="Icons",symbolIds={"UnknownIcon"}}},
        regions={
            {id="top",name="City",scope={type="mod",modIds={"RaccoonCityB42"}},symbols=symbols},
            {id="low",name="Lower",scope={type="mod",modIds={"LowMap"}},
                symbols={label("covered",10480,"Same",7,10),icon("hidden",10480,"MissingHidden")}},
            {id="wrong",name="Mismatch",scope={type="mod",modIds={"FarMap"}},symbols={label("one",10480)}},
            {id="off",name="Disabled",scope={type="vanilla"},symbols={icon("unused",10590,"Disabled")}}
        }}
    assertTrue(PackManager.registerPack(pack,"test"))
    for _,id in ipairs({"top","low","wrong"}) do
        assertTrue(PackManager.setPackAndRegionEnabled("check",true,id,true))
    end
    assertTrue(PackManager.setRegionEnabled("check","off",false))
    local revision=PackManager.getStateRevision()
    local ui=makeMockWorldMap()
    ui.width,ui.height=800,600
    local centered
    ui.mapAPI={
        getMinXInSquares=function() return 0 end,getMinYInSquares=function() return 0 end,
        getMaxXInSquares=function() return 19999 end,getMaxYInSquares=function() return 19999 end,
        centerOn=function(_,x,y) centered={x=x,y=y} end
    }
    local scan=PackExporter.scanSymbols
    PackExporter.scanSymbols=function() error("unexpected live symbol scan") end
    local win=DebugTool.openCoverage(ui,10480,10060)
    win.switch.onclick(win)
    local r=win.report
    assertTrue(r~=nil and not r.warnings.Partial)
    assertFalse(win.areaButton:isVisible())
    assertEq(#r.Maps,4)
    assertEq(#r.UnknownMaps,2)
    assertEq(#r.Stacks,2)
    local a=r.Stacks[1].anchor
    assertEq(mi.at(a.x,a.y).dir,"City","stack locator must hit a shared lot")
    assertTrue(win.switch.y>=win.areaButton.y+win.areaButton.height)
    assertTrue(r.Stacks[1].title:find("City > Low > Muldraugh",1,true)~=nil)
    assertTrue(r.Icons[1].title:find("check",1,true)~=nil,"missing icons include the pack ID")
    local headings={}
    for i,v in ipairs(r.summary) do
        if v.group then assertTrue(#r[v.group]>0,"show only nonempty categories") end
        headings[v.title]=true
        local item=win.list.items[i]
        assertEq(item.height,(1+#item.item.lines)*win.fh+14,"row follows wrapped explanation")
    end
    for _,key in ipairs({"NeedsAction","Review","MapData"}) do
        assertTrue(headings[getText("UI_CML_Coverage_"..key)])
    end
    assertEq(#r.Icons,2,"disabled and covered icons skipped")
    assertTrue(r.Icons[2].title:find("123456789",1,true)~=nil)
    assertTrue(r.Icons[2].title:find("x2",1,true)~=nil)
    assertTrue(r.Icons[1].title:find("NoAttribution",1,true)~=nil)
    assertEq(#r.Duplicates,1,"exact content, location, kind and overlapping zoom only")
    assertTrue(r.Duplicates[1].detail:find("same2",1,true)~=nil)
    assertEq(#r.Scopes,2,"top edge outside its terrain, wrong region, covered lower is valid")
    assertTrue(r.Scopes[2].title:find("check/wrong",1,true)~=nil)
    assertEq(#r.Bounds,44,"inclusive last square plus fraction")
    local function click(field,value)
        for _,item in ipairs(win.list.items) do
            if item.item[field]==value then
                win.list._onFn(win.list._onTarget,item.item)
                return
            end
        end
        error("missing diagnostic action "..field)
    end
    for _,category in ipairs({"Stacks","Duplicates"}) do
        click("group",category)
        local target=r[category][1].anchor
        assertTrue(target~=nil)
        click("anchor",target)
        win.locateBtn.onclick(win)
        win.resultStrip.actions[3].onclick(win)
        assertEq(centered.x,target.x)
        assertEq(centered.y,target.y)
        click("home",true)
    end
    click("group","Bounds")
    assertTrue(#win.rows<=42)
    win.list.smoothScrollY,win.list.smoothScrollTargetY=-1200,-1450
    click("page",2)
    assertEq(win.list.smoothScrollTargetY,nil)
    assertEq(win.list.smoothScrollY,nil)
    assertEq(win.page,2)
    assertEq(win.rows[3].anchor,nil)
    local clip=clipboardVal
    win:copyReport()
    assertTrue(clipboardVal:find("check/top/off",1,true)~=nil,"page one included")
    assertTrue(clipboardVal:find("check/top/outside_43",1,true)~=nil)
    assertFalse(clipboardVal:find("UnknownIcon",1,true)~=nil,"category report only")
    click("home",true)
    win:copyReport()
    assertTrue(clipboardVal:find("UnknownIcon",1,true)~=nil)
    assertFalse(clipboardVal:find("MissingHidden",1,true)~=nil)
    clipboardVal=clip
    click("group","Icons")
    click("anchor",r.Icons[2].anchor)
    win.locateBtn.onclick(win)
    win.resultStrip.actions[3].onclick(win)
    assertEq(centered.x,10482)
    win.switch.onclick(win)
    assertTrue(win.areaButton:isVisible())
    assertEq(win.wx,10482)
    assertEq(win.report,nil)
    win:close()
    assertEq(PackManager.getStateRevision(),revision)
    assertEq(#PackManager.getPack("check").regions[1].symbols,#symbols)
    local defs=MapSymbolDefinitions
    MapSymbolDefinitions={getInstance=function() error("registry unavailable") end}
    local fail=diag.inspect({})
    assertTrue(fail.incomplete and fail.summary[1].title==getText("UI_CML_Coverage_DataIncomplete"))
    assertTrue(fail.warnings.NoBounds and fail.warnings.NoDefinitions)
    assertEq(#fail.Icons,0,"unavailable is not missing")
    MapSymbolDefinitions=defs
    dirs={"City","Unknown","Low","Far","Muldraugh, KY"}
    mi.invalidate(false)
    local partial=diag.inspect(ui.mapAPI)
    assertTrue(partial.warnings.IndexIncomplete)
    assertEq(#partial.Stacks,0)
    assertEq(#partial.Scopes,0)
    opts.controls.masterSwitch={value=false}
    local off=diag.inspect(ui.mapAPI)
    assertTrue(off.warnings.MasterOff)
    assertEq(off.checked,0)
    PackExporter.scanSymbols=scan
    opts.controls.hideCovered,mockActiveMods,opts.controls.masterSwitch=old,mods,enabled
    getLotDirectories,getMapFoldersForMod,listFilesInModDirectory=nil,nil,nil
    mi.invalidate(true)
end)

runTest("22. Style editor: precise patches, preview ownership, gestures and save guards",function()
    local Style=require("CML_Style")
    local Tools=require("CML_PackTools")
    local Controls=require("CML_StyleControls")
    assertEq(Style.hex(Style.parseRGB("#22FFaA")),"#22FFAA")
    assertEq(Style.hex(Style.parseRGB("0, 255, 12")),"#00FF0C")
    assertEq(Style.parseRGB("0, 256, 0"),nil)
    assertEq(Style.parseRGB("#FFGG11"),nil)
    assertEq(Style.hex(Style.rgb(0,1,1)),"#FF0000")
    installMemoryBackend()
    memFiles,memStates={},nil
    PackManager.reset()
    Engine.resetSession()
    local opts=require("CML_Options")
    local old=opts.controls.masterSwitch
    opts.controls.masterSwitch={value=true}
    local data={schemaVersion=1,packId="styles",name="Styles",version="1.2.3",extra="keep",
        regions={{id="city",name="City",scope={type="vanilla"},symbols={
            {kind="text",id="a",text="Hello",x=10100.123456789,y=9700,anchorX=0.3123456789,
                r=0.125,g=0.9,b=0.8,minZoom=2,maxZoom=18,rotation=-35.125,unknown=42},
            {kind="texture",id="b",symbolId="House",x=10200,y=9700,r=0.8,g=0.1,b=0.9,a=0.88,minZoom=9,maxZoom=15},
            {kind="texture",id="c",symbolId="Absent",x=11000,y=11000}}},
            {id="other",name="Other",scope={type="vanilla"},symbols={
                {kind="text",id="d",text="Other",x=100.123456789,y=100}}}}}
    local raw=assert(Json.encode(data))
    assertTrue(PackManager.importFromJson(raw))
    local ui=makeMockWorldMap()
    ui.width,ui.height=800,600
    local prevMap=ISWorldMap_instance
    ISWorldMap_instance=ui
    local cx,cy=mapAPI.getCenterWorldX,mapAPI.getCenterWorldY
    mapAPI.getCenterWorldX=function() return 10000 end
    mapAPI.getCenterWorldY=function() return 9000 end
    ui:createChildren()
    local note=makeSym("text",10100,9700,{user=true,tran="Hello"})
    mapSymbols={note}
    local pm=PackManagerUI.open(ui)
    local function open()
        pm:setToolMode(true)
        local e=pm:getSelectedPackEntry()
        pm:onClickRegionRow({packId=e.packId,region=e.pack.regions[1]})
        pm:runTool("Style")
        local w=ui._cmlStyle
        assertTrue(w~=nil,tostring(pm.statusMsg))
        assertFalse(pm:isVisible())
        w:render()
        return w
    end
    local initialMouse=isMouseButtonDown
    isMouseButtonDown=function(i) return i==2 end
    local w=open()
    assertTrue(w.middleHeld,"style editor consumes a held middle press")
    isMouseButtonDown=initialMouse
    do
        local btn=ui._cmlPacksBtn
        local function verifyKeys(visible)
            mapHotkeyHit=false
            assertEq(ui:isKeyConsumed(Keyboard.KEY_C),visible)
            assertEq(ui:onKeyPress(Keyboard.KEY_C),visible)
            ui:onKeyRelease(Keyboard.KEY_C)
            assertEq(mapHotkeyHit,not visible)
            assertEq(ui:isKeyConsumed(Keyboard.KEY_ESCAPE),visible)
            if not visible then
                assertFalse(PackManagerUI.handleEscapeKey(ui))
                assertEq(ui._cmlStyle,w)
            end
        end
        verifyKeys(true)
        w:setVisible(false)
        verifyKeys(false)
        w:setVisible(true)
        ui._cmlPacksBtn={visible=false}
        verifyKeys(false)
        ui._cmlPacksBtn=btn
        verifyKeys(true)
    end
    do
        local oldMouse,oldCenter=isMouseButtonDown,mapAPI.centerOn
        local held,moved=true,0
        isMouseButtonDown=function(i) return held and i==2 end
        mapAPI.centerOn=function() moved=moved+1 end
        w.arm="Box"
        ui._mx,ui._my=800,200
        ui:render()
        assertEq(w.middlePan,nil,"right edge excluded")
        held=false
        ui:render()
        held=true
        ui._mx,ui._my=700,200
        ui:render()
        ui._mx=720
        ui:render()
        ui:onMouseDown(720,200)
        assertEq(w.drag,nil)
        assertEq(moved,1,"style middle pan")
        assertEq(w.arm,"Box")
        held=false
        ui:render()
        assertEq(w.middlePan,nil)
        w.arm=nil
        isMouseButtonDown,mapAPI.centerOn=oldMouse,oldCenter
    end
    local m=w.model
    local file=m.row.entry.sourceId
    local initial=memFiles[file]
    assertTrue(Engine.sync(ui))
    assertTrue(w.live~=nil,"preview a disabled pack on the live map")
    assertFalse(SelectionTool.start(ui))
    assertEq(SelectionTool.openFullMapExportModal(ui),nil)
    assertEq(PackManagerUI.open(ui),nil)
    local sym=mapSymbols[w.live.index+1]
    assertFalse(sym:isUserDefined())
    assertTrue(Engine._tracker:isOwned(symAPI,sym))
    assertFalse(m:commit({text="stolen"}))
    assertFalse(m:commit({scale=0}))
    assertFalse(m:commit({minZoom=19}))
    w:action("Tab","Color")
    w:render()
    local sv
    for _,z in ipairs(w.zones) do if z.key=="sv" then sv=z end end
    assertTrue(sv~=nil)
    w:onMouseDown(sv.x+10,sv.y+10)
    assertTrue(w.gesture~=nil)
    mapWheelZoomed=false
    ui:onMouseWheel(1)
    assertFalse(mapWheelZoomed)
    Controls.move(w,sv.x+80,sv.y+20)
    Controls.move(w,sv.x+110,sv.y+10)
    assertEq(#m.history,0)
    assertTrue(sym._r~=0.125)
    assertEq(note._r,0.1)
    w:onMouseUpOutside()
    assertEq(#m.history,1)
    w:onMouseDown(sv.x+5,sv.y+5)
    assertTrue(w.gesture~=nil and m.pending~=nil)
    ui:onKeyPress(Keyboard.KEY_ESCAPE)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(ui._cmlStyle==w and not w.gesture and not m.pending,"map ESC cancels only the live color preview")
    assertEq(#m.history,1,"previous edit survives")
    assertEq(memFiles[file],initial)
    w:action("Star")
    assertEq(#w.colors.stars,1)
    w:action("Undo")
    assertEq(m:current().r,0.125)
    assertFalse(Style.any(m.changes))
    w:action("Tab","Size")
    w:render()
    w.boxes[1]:setText("1.75")
    assertTrue(w:flush())
    assertEq(m:current().scale,1.75)
    assertEq(m:current().x,10100.123456789)
    w:action("Anchor",8)
    assertEq(m:current().anchorX,1)
    w:action("Move")
    ui:onMouseDown(50,70)
    ui:onMouseUp(60,80)
    assertEq(m:current().x,10600)
    assertEq(m:current().y,9800)
    w:action("Tab","Range")
    w:render()
    w:action("Current","minZoom")
    assertEq(m:current().minZoom,12)
    w.boxes[2]:setText("5")
    assertFalse(w:flush())
    assertEq(m:current().maxZoom,18)
    w.boxes[2]:setText("18")
    w:action("Tab","Sample")
    w:render()
    w:action("Sample")
    w:action("Pick",2)
    w:action("Paste")
    assertEq(m:current().r,0.8)
    assertEq(m:current().text,"Hello")
    assertEq(m:current().x,10600)
    assertEq(m:current().minZoom,12)
    w:action("Default")
    assertEq(m:current().r,0)
    assertEq(m:current().anchorX,1)
    assertTrue(Engine.sync(ui))
    local reused=mapSymbols[w.live.index+1]
    reused._user=true
    local previous=reused._scale
    assertTrue(w:apply({scale=3.0}))
    assertEq(reused._scale,previous,"protected object reused by player")
    w:action("Cancel")
    assertEq(ui._cmlStyle,nil)
    assertEq(memFiles[file],initial)
    assertTrue(Engine.sync(ui))
    assertTrue(note:isUserDefined() and reused:isUserDefined())
    w=open()
    assertEq(#w.colors.stars,1)
    m=w.model
    w:action("Box")
    ui:onMouseDown(12,60)
    ui._mx,ui._my=40,80
    ui:onMouseMove(28,20)
    ui:render()
    ui:onMouseUp(40,80)
    assertEq(#m.selection,2)
    assertTrue(m:mixed("Color") and m:mixed("Range"))
    assertFalse(m:commit({x=10}))
    assertFalse(m:commit({minZoom=16}))
    w:action("Tab","Color")
    w.boxes[2]:setText("45")
    w:action("Save")
    local modal=pm.previewModal
    assertTrue(modal~=nil,tostring(w.status))
    assertEq(modal.preview.diff.changed,2)
    assertEq(memFiles[file],initial)
    local out=Json.decode(modal.rawJson)
    assertEq(out.extra,"keep")
    assertEq(out.version,"1.2.4")
    for i=1,2 do
        local changed=out.regions[1].symbols[i]
        assertEq(changed.a,0.45)
        changed.a=data.regions[1].symbols[i].a
    end
    assertEq(Json.encode(out.regions),Json.encode(data.regions),"alpha-only patch preserves every other field")
    modal:close()
    assertTrue(w:isVisible())
    w:action("Save")
    local getLock=PackManager.getEditingLockStrict
    PackManager.getEditingLockStrict=function() return {packId="styles"},nil,"ok" end
    pm.previewModal:onConfirmImport()
    assertEq(memFiles[file],initial,"lock acquired after preview")
    assertTrue(pm.previewModal~=nil)
    PackManager.getEditingLockStrict=function() return nil,"io","io_error" end
    pm.previewModal:onConfirmImport()
    assertEq(memFiles[file],initial,"lock unavailable")
    PackManager.getEditingLockStrict=getLock
    memFiles[file]=initial.." "
    pm.previewModal:onConfirmImport()
    assertEq(memFiles[file],initial.." ","external change not overwritten")
    memFiles[file]=initial
    pm.previewModal:close()
    w:action("Save")
    pm.previewModal:onConfirmImport()
    assertEq(ui._cmlStyle,nil)
    assertEq(Storage.readHistory(file,1),initial)
    assertEq(PackManager.getPack("styles").regions[1].symbols[1].a,0.45)
    assertFalse(PackManager.isPackEnabled("styles"))
    assertTrue(PackManager.setPackAndRegionEnabled("styles",true,"city",true))
    w=open()
    w:action("Pick",2)
    assertTrue(Engine.sync(ui))
    local icons=0
    for _,s in ipairs(mapSymbols) do if s._symId=="House" then icons=icons+1 end end
    assertEq(icons,1,"preview replaces the enabled item, no duplicate")
    opts.controls.masterSwitch={value=false}
    Engine.sync(ui)
    assertEq(w.live,nil)
    opts.controls.masterSwitch={value=true}
    w:action("Pick",3)
    Engine.sync(ui)
    assertEq(w.live,nil,"missing icon")
    w:action("Tab","Color")
    w.boxes[1]:setText("255,0,255")
    w:action("Save")
    assertTrue(pm.previewModal~=nil)
    pm.previewModal:onConfirmImport()
    assertEq(Json.decode(Storage.palette()).recent[1],"#FF00FF")
    w=open()
    w:fold(true)
    w.arm=true
    ui:onKeyPress(Keyboard.KEY_ESCAPE)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(ui._cmlStyle==w and w.collapsed and not w.arm,"ESC cancels the armed tool first")
    ui:onKeyPress(Keyboard.KEY_ESCAPE)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(ui._cmlStyle==w and not w.collapsed,"ESC expands before closing the editor")
    ui:onKeyPress(Keyboard.KEY_ESCAPE)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertEq(ui._cmlStyle,nil)
    assertTrue(pm:isVisible() and pm.toolMode)
    local oldTM=getTextManager
    getTextManager=function() return {getFontHeight=function() return 28 end,
        MeasureStringX=function(_,font,text) return #text*16 end} end
    w=open()
    assertTrue(w.width+w.x<ui.width and w.height+w.y<=ui.height)
    for _,tab in ipairs({"List","Color","Size","Range","Sample"}) do
        w:action("Tab",tab)
        w:render()
        for _,z in ipairs(w.zones) do
            assertTrue(z.x>=0 and z.y>=0 and z.x+z.w<=w.width and z.y+z.h<=w.height,tab)
            for _,box in ipairs(w.boxes) do
                if box:isVisible() then
                    assertFalse(z.x<box.x+box.width and z.x+z.w>box.x and z.y<box.y+box.height and z.y+z.h>box.y,tab)
                end
            end
        end
    end
    w:action("Tab","Color")
    w.boxes[1]:onOtherKey(Keyboard.KEY_ESCAPE)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertEq(ui._cmlStyle,nil)
    assertTrue(pm:isVisible() and pm.toolMode,"focused ESC consumed once")
    getTextManager=oldTM
    w=open()
    Engine.sync(ui)
    local last=mapSymbols[w.live.index+1]
    ui:close()
    for _,s in ipairs(mapSymbols) do assertTrue(s~=last,"sample cleaned on map close") end
    assertEq(ui._cmlStyle,nil)
    assertEq(ui._cmlPackManagerWin,nil)
    opts.controls.masterSwitch=old
    ISWorldMap_instance=prevMap
    mapAPI.getCenterWorldX,mapAPI.getCenterWorldY=cx,cy
end)

runTest("23. Manage file packs, review map deltas, transfer, dedupe, replace and restore",function()
    local Tools=require("CML_PackTools")
    local Changes=require("CML_PackChanges")
    local Desk=require("CML_PackDesk")
    installMemoryBackend()
    memFiles,memStates={},nil
    PackManager.reset()
    Engine.resetSession()
    local data={schemaVersion=1,packId="desk",name="Desk",version="1.0.1",author="a",
        requiredIconMods={{modId="OldIcons",workshopId="111",symbolIds={"Lost","Gone"}}},
        regions={{id="north",name="Town",scope={type="vanilla"},symbols={
            {kind="text",id="a",text="Food",x=10101,y=9400},
            {kind="texture",id="b",symbolId="Lost",x=10200,y=9700,rotation=33.125,anchorY=0.12345,custom="keep"},
            {kind="texture",id="a_2",symbolId="Gone",x=10150,y=9500},
            {kind="texture",id="c",symbolId="Fuel",x=10120,y=9550}}},
            {id="south",name="Town",scope={type="mod",modIds={"East","West"},workshopId="123"},symbols={
                {kind="text",id="a",text="Food",x=10102,y=9400},
                {kind="texture",id="d",symbolId="Lost",x=10750,y=9600}}}}}
    assertTrue(PackManager.importFromJson(assert(Json.encode(data))))
    local ui=makeMockWorldMap()
    ui.width,ui.height=800,600
    local prevMap=ISWorldMap_instance
    ISWorldMap_instance=ui
    local cx,cy,center=mapAPI.getCenterWorldX,mapAPI.getCenterWorldY,mapAPI.centerOn
    mapAPI.getCenterWorldX=function() return 10000 end
    mapAPI.getCenterWorldY=function() return 9000 end
    local jumps=0
    mapAPI.centerOn=function() jumps=jumps+1 end
    ui:createChildren()
    local pm=PackManagerUI.open(ui)
    pm:setToolMode(true)
    local e=pm:getSelectedPackEntry()
    local file=e.sourceId
    local initial=memFiles[file]
    local function modal()
        assertTrue(pm.previewModal~=nil,tostring(ui._cmlDesk and ui._cmlDesk.status))
        return pm.previewModal
    end
    pm:runTool("Manage")
    local w=ui._cmlDesk
    w:render()
    w.boxes[1]:setText("New name")
    w.boxes[3]:setText("B")
    w.boxes[4]:setText("2.0")
    w:action("submit")
    local m=modal()
    assertEq(m.preview.pack.version,"2.0")
    assertEq(m.preview.pack.author,"B")
    assertEq(#m.preview.diff.meta,3)
    assertEq(m.preview.diff.unchanged,6)
    assertTrue(m.reviewBtn~=nil)
    local count=#mapSymbols
    local pause,priorH,priorW,oldFont=isGamePaused,ui.height,ui.width,require("CML_Packs_UIUtil").getFontHeight
    isGamePaused=function() return true end
    ui.height,ui.width=600,800
    require("CML_Packs_UIUtil").getFontHeight=function() return 34 end
    assertTrue(Desk.review(m))
    local review=ui._cmlDesk
    isGamePaused=pause
    require("CML_Packs_UIUtil").getFontHeight=oldFont
    ui.height,ui.width=priorH,priorW
    assertTrue(review.y>=132 and review.y+review.height<=600 and review.pageSize==2)
    review:render()
    review:action("filter","unchanged")
    review:onMouseWheel(1)
    review:onMouseWheel(1)
    assertEq(review.page,3)
    review:render()
    for _,z in ipairs(review.zones) do assertTrue(z.y+z.h<=review.height) end
    review:action("filter","moved")
    review:render()
    assertTrue(review.checks and #review.rows==0 and m.preview.diff.current=="2.0")
    review:action("filter","unattributed")
    review:render()
    assertEq(#review.rows,m.preview.diff.unattributed)
    review:action("filter","conflict")
    assertEq(#review.rows,0)
    review:action("filter","uncertain")
    assertEq(#review.rows,0)
    review:action("filter","meta")
    review:action("row",review.rows[1])
    review:render()
    review:action("filter","unchanged")
    review:action("row",review.rows[1])
    review:render()
    Desk.overlay(ui)
    assertTrue(review.cache~=nil and jumps==1)
    assertEq(#mapSymbols,count)
    assertEq(PackManagerUI.open(ui),nil)
    assertFalse(SelectionTool.start(ui))
    m:onConfirmImport()
    assertEq(memFiles[file],initial)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(m:isVisible() and not ui._cmlDesk)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(w:isVisible() and ui._cmlDesk==w)
    assertEq(w.boxes[1]:getText(),"New name")
    w:action("tab","new")
    w:render()
    w.boxes[1]:setText("north")
    w.boxes[2]:setText("Another")
    w:action("submit")
    assertEq(pm.previewModal,nil)
    w.boxes[1]:setText("west")
    w.boxes[4]:setText('["ModA","ModB"]')
    w.boxes[5]:setText("333")
    w:action("submit")
    local fresh=modal().preview.pack
    assertEq(fresh.author,"a")
    assertEq(fresh.regions[3].scope.modIds[2],"ModB")
    assertEq(fresh.regions[3].scope.workshopId,"333")
    assertEq(fresh.regions[3].symbolCount,0)
    modal():close()
    w:action("region",2)
    w:render()
    w.boxes[4]:setText("")
    w:action("submit")
    local scope=modal().preview.pack.regions[2].scope
    assertEq(scope.type,"vanilla")
    assertEq(scope.workshopId,"")
    modal():close()
    w:action("tab","duplicates")
    w:render()
    assertEq(#w.pairs,1)
    local beforeJumps=jumps
    w:action("locate",w.pairs[1].a)
    w:action("locate",w.pairs[1].b)
    assertEq(jumps,beforeJumps+2)
    w:action("both")
    assertEq(#w.pairs,0)
    w:close()
    assertEq(memFiles[file],initial)
    pm:runTool("Manage")
    w=ui._cmlDesk
    w:action("tab","duplicates")
    w:action("keep",w.pairs[1].a)
    assertEq(modal().preview.diff.removed,1)
    assertEq(modal().preview.pack.regions[2].symbols[1].id,"d")
    modal():close()
    w:close()
    pm:onClickRegionRow({packId=e.packId,region=e.pack.regions[1]})
    pm:runTool("Style")
    local style=ui._cmlStyle
    style:select({1,2,3,4})
    style:action("Batch")
    w=ui._cmlDesk
    w:render()
    local limit=Schema.LIMITS.MAX_SYMBOLS_PER_PACK
    Schema.LIMITS.MAX_SYMBOLS_PER_PACK=9
    w:action("copy")
    assertEq(pm.previewModal,nil)
    assertEq(memFiles[file],initial)
    Schema.LIMITS.MAX_SYMBOLS_PER_PACK=limit
    w:action("copy")
    assertEq(modal().preview.diff.added,4)
    assertEq(modal().preview.diff.removed,0)
    local dst=modal().preview.pack.regions[2]
    assertEq(dst.symbols[3].id,"a_3")
    assertEq(dst.symbols[5].id,"a_2")
    modal():close()
    w:action("move")
    assertEq(modal().preview.diff.removed,4)
    assertEq(modal().preview.pack.regions[1].symbolCount,0)
    modal():close()
    w:action("tab","replace")
    w:render()
    w.boxes[1]:setText("mystery_custom")
    w:action("replace")
    assertEq(pm.previewModal,nil)
    w.boxes[1]:setText("ems_sniper")
    w:action("replace")
    m=modal()
    assertEq(#m.preview.pack.requiredIconMods,2)
    assertTrue(Changes.checkIcons(m.preview.iconCheck))
    local path=definedIcons.ems_sniper
    definedIcons.ems_sniper="media/ui/unknown.png"
    m:onConfirmImport()
    assertEq(memFiles[file],initial)
    assertTrue(m:isVisible())
    definedIcons.ems_sniper=path
    m:close()
    w.boxes[1]:setText("House")
    w:action("replace")
    m=modal()
    assertTrue(Desk.review(m))
    review=ui._cmlDesk
    review:action("filter","changed")
    review:action("row",review.rows[1])
    assertTrue(review.detail[2]:find("Lost",1,true)~=nil)
    assertTrue(review.detail[3]:find("House",1,true)~=nil)
    review:close()
    assertEq(m.preview.diff.changed,2)
    assertEq(m.preview.diff.unchanged,4)
    assertEq(m.preview.pack.regions[1].symbols[4].symbolId,"Fuel")
    local deps=m.preview.pack.requiredIconMods
    assertEq(#deps[1].symbolIds,1)
    assertEq(deps[1].symbolIds[1],"Lost")
    definedIcons.Lost="installed"
    m:onConfirmImport()
    definedIcons.Lost=nil
    assertEq(memFiles[file],initial)
    assertTrue(m:isVisible())
    m:close()
    w:action("replace")
    modal():onConfirmImport()
    assertEq(ui._cmlDesk,nil)
    assertEq(ui._cmlStyle,nil)
    assertTrue(pm:isVisible())
    assertEq(Storage.readHistory(file,1),initial)
    local saved=Json.decode(memFiles[file])
    assertEq(saved.regions[1].symbols[2].custom,"keep")
    assertEq(saved.regions[1].symbols[2].rotation,33.125)
    assertEq(saved.regions[1].symbols[2].symbolId,"House")
    assertEq(Json.encode(saved.regions[2]),Json.encode(data.regions[2]))
    pm:setToolMode(true)
    pm:runTool(1)
    assertEq(modal().preview.diff.changed,2)
    assertTrue(Desk.review(modal()))
    ui._cmlDesk:close()
    modal():onConfirmImport()
    assertEq(memFiles[file],initial)
    pm:setToolMode(true)
    pm:runTool("Manage")
    ui._cmlDesk.boxes[3]:setText("Another")
    ui._cmlDesk:action("submit")
    assertTrue(Desk.review(modal()))
    ui:close()
    assertEq(ui._cmlDesk,nil)
    assertEq(ui._cmlPackManagerWin,nil)
    assertEq(memFiles[file],initial)
    ISWorldMap_instance=prevMap
    mapAPI.getCenterWorldX,mapAPI.getCenterWorldY,mapAPI.centerOn=cx,cy,center
end)

runTest("24. Loaded unlisted map folders, filters, jump and safe prefill",function()
    local mi=require("CML_MapIndex")
    local maps=require("CML_AuthorMaps")
    local opts=require("CML_Options")
    local prev=opts.get
    opts.get=function(k)
        if k=="discoverMaps" then return false end
        if k=="masterSwitch" or k=="enableModLabels" then return true end
        return prev(k)
    end
    local oldInfo=getModInfoByID
    local oldMap=ISWorldMap_instance
    local oldDirs,oldFolders,oldFiles,oldMapInfo=getLotDirectories,getMapFoldersForMod,listFilesInModDirectory,getMapInfo
    local oldJump=mapAPI.transitionTo
    local prior=mockActiveMods
    mockActiveMods={"NotAMap","\\NewCity","AshenwoodmodNewB42","OtherMap","SpawnOnly","NotLoaded"}
    function getLotDirectories() return {"TownDir","Annex","Park","Ashen","Spawn","Muldraugh, KY"} end
    function getMapFoldersForMod(id)
        if id=="\\NewCity" then return {"TownDir","Annex"} end
        if id=="OtherMap" then return {"Park"} end
        if id=="AshenwoodmodNewB42" then return {"Ashen"} end
        if id=="SpawnOnly" then return {"Spawn"} end
        if id=="NotLoaded" then return {"Unused"} end
    end
    local reads=0
    function listFilesInModDirectory(id,path)
        reads=reads+1
        if id=="SpawnOnly" then return {"map.info","spawnpoints.lua"} end
        local n=38
        if path:find("Annex",1,true) then n=42
        elseif id=="OtherMap" then n=46
        elseif id=="AshenwoodmodNewB42" then n=50 end
        local files={"worldmap-annotations.lua"}
        for x=n,n+2 do for y=38,41 do files[#files+1]=x.."_"..y..".lotheader" end end
        return files
    end
    getModInfoByID=function(id)
        return {getName=function() return "Bundle" end,getWorkshopID=function() return "111222" end}
    end
    getMapInfo=function(dir) return {title=dir.." Place"} end
    Engine.resetSession()
    local ui=makeMockWorldMap()
    ISWorldMap_instance=ui
    local town=makeSym("text",10040,10040,{layerID="text-town",user=false,tran="Original town"})
    town.isVisible=function() return true end
    mapSymbols={town}
    assertTrue(Engine.sync(ui))
    local rows=maps.inspect(ui)
    assertEq(#rows,3,"exclude registered alias, spawn, unloaded and non-map")
    assertEq(rows[1].state,"Todo")
    assertEq(rows[1].dir,"Annex")
    assertEq(rows[2].modId,"OtherMap")
    assertEq(rows[3].state,"Named")
    assertEq(rows[3].name,"Original town")
    assertEq(rows[3].modId,"NewCity")
    local baseline=reads
    local raw
    DebugTool.setDraftStorageBackend({read=function() return raw end,write=function(s) raw=s;return true end})
    local win=DebugTool.openModLabelWorkbench(ui,12,34)
    assertTrue(mi.hasMapData("NewCity") and mi.hasMapData("OtherMap"))
    assertFalse(mi.hasMapData("SpawnOnly"))
    assertFalse(mi.hasMapData("NotLoaded"))
    win:showList("unknown")
    assertEq(#win.labelList.items,3)
    assertFalse(win.removeBtn:isVisible())
    assertTrue(win.filterBtn:isVisible())
    win.filterBtn.onclick(win)
    assertEq(#win.labelList.items,2)
    win.filterBtn.onclick(win)
    assertFalse(win.editBtn.enabled)
    win.filterBtn.onclick(win)
    assertEq(win.labelList.items[1].item.name,"Original town")
    local jump
    mapAPI.transitionTo=function(_,x,y,z) jump=x end
    win:jumpToSelected()
    assertEq(jump,10040)
    win:editSelected()
    assertEq(win.textEnBox:getText(),"Original town")
    assertEq(win.modIdBox:getText(),"NewCity")
    win:showList("unknown")
    win:editSelected()
    local d=win:collectDraftTable()
    assertEq(d.id,"newcity")
    assertEq(d.textEn,"Annex Place")
    assertEq(d.workshopId,"111222")
    assertEq(d.key,"MapLabel_Annex")
    assertEq(tonumber(d.x),rows[1].x)
    assertEq(mi.at(tonumber(d.x),tonumber(d.y)).dir,"Annex")
    assertEq(reads,baseline,"list and filters must not reread lots")
    assertEq(raw,nil)
    local getMods=getActivatedMods
    getActivatedMods=function() error("activation unavailable") end
    local empty,warning=maps.inspect(ui)
    getActivatedMods=getMods
    assertEq(#empty,0)
    assertEq(warning,"Incomplete")
    table.insert(mockActiveMods,"New-City")
    local ambiguous=maps.inspect(ui)
    local flagged=0
    for _,row in ipairs(ambiguous) do
        if row.modId=="NewCity" and row.reason=="Ambiguous" then flagged=flagged+1 end
    end
    assertEq(flagged,2,"colliding normalized IDs cannot be auto-assigned")
    assertFalse(win:checkMapOrigin())
    table.remove(mockActiveMods)
    assertTrue(win:checkMapOrigin())
    mi.invalidate(false)
    win.statusIsError=false
    win:onStyle()
    assertTrue(win.statusIsError,"stale style blocked")
    win.statusIsError=false
    win:onCopyEntry()
    assertTrue(win.statusIsError,"stale clipboard blocked")
    win.statusIsError=false
    win:onSaveDraft()
    assertTrue(win.statusIsError and not raw,"stale form blocked")
    assertTrue(Engine.sync(ui))
    win:showList("unknown")
    win:editSelected()
    win.logicalIdBox:setText("atlanta")
    win:onSaveDraft()
    assertTrue(win.statusIsError and not raw,"logical ID cannot steal another map")
    win.logicalIdBox:setText("newcity")
    win:onSaveDraft()
    assertTrue(raw~=nil,tostring(win.statusMsg))
    local remaining=maps.inspect(ui)
    assertEq(#remaining,1,"same mod directories now catalogued together")
    assertEq(remaining[1].modId,"OtherMap","shared workshop never auto-merges")
    win.tabs.audit.onclick(win)
    assertTrue(win.auditCopy:isVisible() and win.dataBtn:isVisible())
    assertFalse(win.removeBtn:isVisible() or win.editBtn:isVisible() or win.jumpBtn:isVisible())
    win.auditCopy.onclick(win)
    assertEq(clipboardVal,win.auditText)
    assertTrue(clipboardVal:find("3580819781",1,true)~=nil,"shared projects visible")
    win.dataBtn.onclick(win)
    assertTrue(win.loadConfirm)
    assertFalse(win.auditCopy.enabled)
    win.auditRefresh.onclick(win)
    assertFalse(win.loadConfirm)
    local priorLoad=reloadLuaFile
    reloadLuaFile=function() return nil end
    win:reloadBuild()
    win:reloadBuild()
    assertTrue(ui._cmlDraftWindow==win and win.auditCopy.enabled,"failure keeps the current workbench")
    reloadLuaFile=priorLoad
    win:showList("mod")
    assertFalse(win.auditCopy:isVisible() or win.dataBtn:isVisible())
    assertFalse(win.filterBtn:isVisible())
    assertTrue(win.removeBtn:isVisible())
    local saved=raw
    win:showList("audit")
    reloadLuaFile=priorLoad or function(path) return dofile("src/CustomMapLabels/42/"..path) end
    win:reloadBuild()
    win:reloadBuild()
    reloadLuaFile=priorLoad
    local fresh=ui._cmlDraftWindow
    assertTrue(fresh~=nil and fresh~=win and fresh.listScope=="audit","success replaces stale bindings")
    assertFalse(win:isVisible())
    assertEq(raw,saved,"hot reload must not change the draft file")
    assertEq(#maps.inspect(ui),3,"temporary preview cleared")
    fresh:close()
    DebugTool.resetDraftStorageBackend()
    mapAPI.transitionTo=oldJump
    opts.get,ISWorldMap_instance,getModInfoByID=prev,oldMap,oldInfo
    getLotDirectories,getMapFoldersForMod,listFilesInModDirectory,getMapInfo=oldDirs,oldFolders,oldFiles,oldMapInfo
    mockActiveMods=prior
    Engine.resetSession()
end)

runTest("25. Dense preview bounded, export independent, read failures block writes",function()
    installMemoryBackend()
    PackManager.reset()
    Engine.resetSession()
    local ui=makeMockWorldMap()
    local old=ISWorldMap_instance
    ISWorldMap_instance=ui
    mapSymbols={}
    for i=1,2050 do
        local n=2051-i
        mapSymbols[i]=makeSym("text",10000+n,9100,{tran="N"..n})
    end
    assertTrue(SelectionTool.start(ui))
    local s=ui._cmlSelectionSession
    s.ops={assert(PackExporter.makeRectOp("add",9900,9000,13000,9200))}
    s.revision=s.revision+1
    outlineCalls={}
    SelectionTool.render(ui)
    assertTrue(s.cachedScan.pending and s.cachedScan.cursor<=96)
    local modal=SelectionTool.openExportModal(ui)
    assertTrue(modal~=nil)
    assertTrue(modal.scan.complete and modal.scan.truncated)
    assertEq(modal.scan.matchedTotal,2050)
    assertEq(modal.scan.exportedCount,2000)
    assertEq(modal.scan.items[1].text,"N1")
    assertEq(modal.scan.items[2000].text,"N2000")
    modal:close()
    for i=1,30 do SelectionTool.render(ui) end
    assertFalse(s.cachedScan.pending)
    assertTrue(s.cachedScan.dense and #s.cachedScan.items<=160)
    assertEq(s.cachedScan.textCount,2050)
    assertEq(#outlineCalls,0)
    s.ops={assert(PackExporter.makeRectOp("add",10000,9000,10002,9200))}
    s.revision=s.revision+1
    SelectionTool.render(ui)
    assertTrue(s.cachedScan.pending)
    table.remove(mapSymbols,1)
    SelectionTool.render(ui)
    assertTrue(s.cachedScan.cursor<=96,"count change restarts scan")
    for i=1,30 do SelectionTool.render(ui) end
    assertEq(s.cachedScan.matchedTotal,2)
    assertFalse(s.cachedScan.dense)
    assertTrue(#outlineCalls>0)
    SelectionTool.stop(ui)
    assertTrue(s.cachedScan==nil and s.cachedApi==nil)
    local note=mapSymbols[1]
    mapSymbols={note}
    for _,method in ipairs({"getScale","getRed","isApplyZoom","getLayerID","hasCustomColor"}) do
        local oldFn=note[method]
        note[method]=function() error("transient read") end
        local result=PackExporter.scanSymbols(symAPI,nil,{fullMap=true})
        note[method]=oldFn
        assertFalse(result.complete,method)
        assertEq(result.readErrorCount,1)
    end
    local getter=symAPI.getSymbolCount
    local count=0
    symAPI.getSymbolCount=function() count=count+1;return count end
    local changed=PackExporter.scanSymbols(symAPI,nil,{fullMap=true})
    symAPI.getSymbolCount=getter
    assertFalse(changed.complete)
    assertEq(changed.skippedByReason.count_changed,1)
    mapSymbols={}
    ISWorldMap_instance=old
end)

local function installAuthorCombo()
    ISComboBox=makeWidgetBase("ISComboBox")
    local new=ISComboBox.new
    function ISComboBox:new(x,y,w,h,target,callback)
        local box=new(self,x,y,w,h)
        box.options,box.target,box.onChange={},target,callback
        return box
    end
    function ISComboBox:addOption(t) self.options[#self.options+1]=t end
    function ISComboBox:setSelected(i) self.selected=i end
    function ISComboBox:setEnabled(b) self.enabled=b end
    function ISComboBox:hidePopup() self.hidden=true end
end

runTest("26. Template guide, native combo and current map label limits",function()
    Engine.resetSession()
    local oldCombo,oldMap,oldMods=ISComboBox,ISWorldMap_instance,mockActiveMods
    local wm=makeMockWorldMap()
    ISWorldMap_instance=wm
    mockActiveMods={"Atlanta"}
    mapSymbols={}
    installAuthorCombo()
    local oldCore,oldManager,oldText=getCore,getTextManager,getText
    getCore=function() return {getScreenWidth=function() return 800 end,getScreenHeight=function() return 600 end} end
    getTextManager=function() return {getFontHeight=function() return 28 end,
        MeasureStringX=function(_,font,s) return #s*14 end} end
    getText=function(k)
        if k=="UI_CML_Template_Guide" then return "Template guide" end
        if k=="UI_CML_Template_Street" then return "Street" end
        if k=="UI_CML_Template_POI" then return "Landmark" end
        if k=="UI_CML_Template_Building" then return "Building" end
        if k=="UI_CML_Template_Town" then return "Town" end
        return k:match("([^_]+)$")
    end
    local win=DebugTool.openModLabelWorkbench(wm,11556,12987)
    local combo=win.tplCombo
    assertTrue(combo.x+combo.width<=win.scaleBox.x)
    assertTrue(win.guideBtn.y+win.guideBtn.height<=win.textCnBox.y)
    assertTrue(win.guideBtn.y>=combo.y+combo.height or win.guideBtn.x>=win.scaleBox.x+win.scaleBox.width)
    assertEq(combo.options[2],"Landmark")
    assertEq(#combo.options,8)
    assertFalse(win.idsOpen or win.modIdBox.visible)
    assertTrue(win.formScrollPanel.y>win.listBtn.y+win.listBtn.height)
    assertTrue(win.formScrollPanel.y+win.formScrollPanel.height<win.dividerY)
    assertTrue(win.listBtn.x+win.listBtn.width<=win.newBtn.x)
    assertTrue(win.newBtn.x+win.newBtn.width<=win.batchBtn.x)
    assertTrue(win.batchBtn.x+win.batchBtn.width<=win.copyBtn.x)
    local oldStorage=getModStorage
    getModStorage=function() return {list=function() return {} end} end
    win.batchBtn.onclick(win)
    assertEq(win.statusMsg,"BatchEmpty")
    getModStorage=oldStorage
    assertTrue(win.styleBtn.x+win.styleBtn.width<=win.closeBtn.x)
    assertTrue(win.closeBtn.x+win.closeBtn.width<=win.saveBtn.x)
    assertTrue(win.saveBtn.x+win.saveBtn.width<=win.width-16)
    assertTrue(win.yBox.y+win.yBox.height<=win.idToggle.y)
    local oldKey=win.keyBox:getText()
    win.idToggle.onclick(win)
    assertTrue(win.idsOpen and win.keyBox.visible and win.idsY<win.keyBox.y)
    win.formScrollPanel:prerender()
    win.formScrollPanel:render()
    assertTrue(win.formScrollPanel._scrollHeight>=win.keyBox.y+win.keyBox.height)
    win.idToggle.onclick(win)
    assertFalse(win.idsOpen or win.keyBox.visible)
    assertEq(win.keyBox:getText(),oldKey)
    local T=require("CML_AuthorTemplates")
    local before=win:collectDraftTable()
    T.open(win)
    local zoom=mapAPI.getZoomF
    mapAPI.getZoomF=function() return 15.5 end
    local chart=win.guideChart
    win:render()
    local g=win.guideLayout
    assertTrue(g.row>=28 and g.x1>g.x0 and g.finish+64<=win.guideUse.y)
    for i,id in ipairs({1,6,2,3,7,8,4,5,0}) do
        chart:onMouseDown(25,g.start+(i-0.5)*g.row)
        win:render()
        assertEq(win.templatePage,id)
        assertEq(win.guideUse.enabled,id~=0)
        assertEq(win:collectDraftTable().type,before.type)
    end
    win.guideUse.onclick(win)
    assertEq(win.templatePage,0,"reference cannot be applied")
    mapAPI.getZoomF=zoom
    win:handleEscape()
    assertEq(win.templatePage,nil)
    assertEq(win:collectDraftTable().type,before.type)
    assertEq(win:collectDraftTable().scale,before.scale)
    combo.expanded=true
    combo.popup={parentCombo=combo}
    win:handleEscape()
    assertTrue(combo.hidden)
    win.stylePatch={minZoom=7,maxZoom=12,rotation=27}
    combo.selected=2
    combo.onChange(win,combo)
    assertEq(win:collectDraftTable().type,"POI")
    assertEq(win.stylePatch.minZoom,7)
    assertEq(win.stylePatch.maxZoom,12)
    assertEq(win.stylePatch.rotation,27)
    assertEq(tonumber(win:collectDraftTable().scale),0.6)
    win:chooseTemplate(3)
    assertEq(win.stylePatch.maxZoom,12)
    T.open(win)
    win:render()
    chart:onMouseDown(40,g.start+1.5*g.row)
    win.guideUse.onclick(win)
    assertEq(win.templateId,"Forest")
    assertFalse(chart.visible)
    assertTrue(win.stacked and win.formScrollPanel._hasScrollBars and win.safetyLines[1])
    win.keyBox:setText("changed_before_reopening")
    assertTrue(not DebugTool.openModLabelWorkbench(wm,11557,12988) and wm._cmlDraftWindow==win,
        "opening another workbench location protects the current form")
    assertEq(win.keyBox:getText(),"changed_before_reopening")
    win:close()
    local localWin=DebugTool.openModLabelWorkbench(wm,11556,12987,true)
    assertFalse(localWin.batchBtn)
    localWin.tabs.mine.onclick(localWin)
    localWin.myAdd.onclick(localWin)
    local body=localWin.localViewport
    assertTrue(localWin.stacked and not localWin.browsing and body._hasScrollBars,"narrow personal form")
    assertTrue(body.y+body.height<localWin.statusY and localWin.statusY+28<localWin.localSaveBtn.y)
    assertTrue(body._scrollHeight>=localWin.myTemplate.y+localWin.myTemplate.height)
    assertTrue(localWin.xBox.x+localWin.xBox.width<localWin.pickBtn.x)
    body:prerender();body:render();localWin:render()
    localWin:handleEscape()
    assertTrue(localWin.browsing and not body.visible)
    localWin:close()
    getCore,getTextManager,getText=oldCore,oldManager,oldText
    ISComboBox,ISWorldMap_instance,mockActiveMods=oldCombo,oldMap,oldMods
end)

runTest("27. Isolated no-fade sample, actual range, pan, cleanup and fallback",function()
    Engine.resetSession()
    local oldMap,oldMods=ISWorldMap_instance,mockActiveMods
    local wm=makeMockWorldMap()
    ISWorldMap_instance=wm
    mockActiveMods={"Atlanta"}
    mapSymbols={}
    local original={getFont=function() return "Sdf" end,getLineHeight=function() return 48 end,
        getFillStops=function() return 2 end,getFillAlpha=function(_,i) return i*255 end,
        getFillRed=function(_,i) return i*40 end,getFillGreen=function() return 2 end,getFillBlue=function() return 3 end}
    local layers={["text-town"]=original}
    local style={}
    function style:getLayerByName(id) return layers[id] end
    function style:newTextLayer(id)
        assertFalse(layers[id])
        local layer={}
        function layer:setFont(font) self.font=font end
        function layer:setLineHeight(h) self.h=h end
        function layer:addFill(z,r,g,b,a) self.stop=z;self.r=r;self.a=a end
        layers[id]=layer
        return layer
    end
    function style:removeLayerById(id) layers[id]=nil end
    local oldStyle,oldZoom=mapAPI.getStyleAPI,mapAPI.getZoomF
    mapAPI.getStyleAPI=function() return style end
    mapAPI.getZoomF=function() return 15.5 end
    local win=DebugTool.openModLabelWorkbench(wm,11556,12987)
    local initialMouse=isMouseButtonDown
    isMouseButtonDown=function(i) return i==2 end
    win:onStyle()
    local w=wm._cmlAuthorStyle
    assertTrue(w.middleHeld,"author style consumes a held middle press")
    isMouseButtonDown=function() return false end
    wm:render()
    isMouseButtonDown=initialMouse
    local id="cml-author-preview"
    assertTrue(Engine.sync(wm))
    local function sample() return mapSymbols[w.live.index+1] end
    assertEq(sample():getLayerID(),id)
    assertEq(sample():getMaxZoom(),24)
    assertEq(w.model:current().maxZoom,13)
    assertEq(layers[id].a,255)
    assertEq(layers[id].r,40)
    assertEq(layers[id].font,"Sdf")
    assertEq(layers[id].h,48)
    w:action("Tab","Range")
    assertTrue(Engine.sync(wm))
    assertEq(layers[id],nil)
    assertEq(sample():getLayerID(),"text-town")
    assertEq(sample():getMaxZoom(),13)
    w:render()
    assertEq(w.zoomLo,12)
    assertEq(w.zoomHi,18)
    w:action("UseZoom","maxZoom")
    assertEq(w.model:current().maxZoom,15.5)
    assertTrue(Engine.sync(wm))
    assertEq(sample():getLayerID(),id)
    assertEq(sample():getMaxZoom(),15.5)
    local function slide(key,u)
        w:render()
        for _,zone in ipairs(w.zones) do
            if zone.key==key and zone.action=="slide" then
                w:onMouseDown(zone.x+(zone.w-1)*u,zone.y)
                w:onMouseUp()
                return
            end
        end
        error("missing range slider")
    end
    slide("minZoom",0)
    slide("maxZoom",1)
    assertEq(w.model:current().minZoom,12)
    assertEq(w.model:current().maxZoom,18)
    w:action("Tab","Size")
    assertTrue(Engine.sync(wm))
    assertEq(sample():getMaxZoom(),24)
    w:action("Move")
    local mouse,cx,cy,center=isMouseButtonDown,mapAPI.getCenterWorldX,mapAPI.getCenterWorldY,mapAPI.centerOn
    local held,moves=true,0
    isMouseButtonDown=function(i) return held and i==2 end
    mapAPI.getCenterWorldX=function() return 10000 end
    mapAPI.getCenterWorldY=function() return 9000 end
    mapAPI.centerOn=function() moves=moves+1 end
    wm._mx,wm._my=780,300
    wm:render()
    wm._mx=810
    wm:render()
    wm:onMouseDown(810,300)
    wm:onMouseUp(810,300)
    held=false
    wm:render()
    assertEq(moves,1)
    assertTrue(w.placing)
    assertEq(w.model:current().x,11556)
    isMouseButtonDown,mapAPI.getCenterWorldX,mapAPI.getCenterWorldY,mapAPI.centerOn=mouse,cx,cy,center
    w:finish(true)
    assertEq(layers[id],nil)
    assertEq(win.stylePatch.minZoom,12)
    assertEq(win.stylePatch.maxZoom,18)
    local dto=DebugTool.validateDraftInput(win:collectDraftTable())
    assertEq(dto.label.maxZoom,18)
    assertEq(dto.label.layerID,nil)
    assertFalse(DebugTool.formatModEntryJson(dto):find(id,1,true))
    layers[id]={foreign=true}
    win:onStyle()
    assertTrue(Engine.sync(wm))
    w=wm._cmlAuthorStyle
    assertEq(w.constantLayer,nil)
    assertEq(sample():getLayerID(),"text-town")
    w:finish(false)
    assertTrue(layers[id].foreign)
    assertEq(layers["text-town"],original)
    layers[id]=nil
    local raw=win.boundRow.rawLabel
    local oldMax=raw.maxZoom
    raw.maxZoom=24
    win.stylePatch={}
    assertTrue(require("CML_AuthorTemplates").valid("Town",0,raw.maxZoom))
    win:onStyle()
    w=wm._cmlAuthorStyle
    assertTrue(Engine.sync(wm))
    w:action("Tab","Range")
    w:action("ResetRange")
    w:finish(true)
    assertEq(win.stylePatch.maxZoom,13)
    assertEq(raw.maxZoom,24,"range reset should not edit source")
    raw.maxZoom=oldMax
    win:onStyle()
    assertTrue(Engine.sync(wm))
    local preview=mapSymbols[wm._cmlAuthorStyle.live.index+1]
    Engine.resetSession()
    assertEq(wm._cmlAuthorStyle,nil)
    assertEq(wm._cmlDraftWindow,nil)
    assertEq(layers[id],nil)
    for _,sym in ipairs(mapSymbols) do assertTrue(sym~=preview,"sample leaked at reset") end
    mapAPI.getStyleAPI,mapAPI.getZoomF=oldStyle,oldZoom
    ISWorldMap_instance,mockActiveMods=oldMap,oldMods
end)

runTest("27b. Modern live rotation, isolated preview cache, fallback and cancel",function()
    Engine.resetSession()
    local theme=require("CML_Theme")
    local saved=theme.getPreferences()
    assertTrue(theme.setPreferences({uiMode="modern",bigLabelStyle="modern_halo",
        showBilingualSubtitle=true,splitModAndVanilla=true,haloThicknessPreset="standard"}))
    local oldMap,oldMods=ISWorldMap_instance,mockActiveMods
    local wm=makeMockWorldMap()
    ISWorldMap_instance,mockActiveMods=wm,{"Atlanta"}
    local note=makeSym("text",11556,12987,{user=true,tran="Untouched",rot=27})
    local shared=makeSym("text",11556,12987,{shared=true,tran="Untouched",rot=-32})
    mapSymbols={note,shared}
    local id="cml-author-preview"
    local layer={getFont=function() return UIFont.Medium end,getLineHeight=function() return 20 end,
        getFillStops=function() return 1 end,getFillZoom=function() return 0 end,getFillAlpha=function() return 255 end,
        getFillRed=function() return 12 end,getFillGreen=function() return 23 end,getFillBlue=function() return 34 end}
    local layers={["text-town"]=layer}
    local style={}
    function style:getLayerByName(k) return layers[k] end
    function style:newTextLayer(k)
        local function noop() end
        layers[k]=setmetatable({setFont=noop,setLineHeight=noop,addFill=noop},{__index=layer})
        return layers[k]
    end
    function style:removeLayerById(k) layers[k]=nil end
    local metrics,draws,fail=0,{},false
    local api=setmetatable({},{__index=mapAPI})
    local symbols=setmetatable({},{__index=symAPI})
    function symbols:getDisplayScale(k,scale) return scale/4 end
    function symbols:getTextLayoutHeight() return 20 end
    function symbols:getTextLayoutWidth(s) metrics=metrics+1;return #s*10 end
    function api:getSymbolsAPIv2() return symbols end
    function api:getStyleAPI() return style end
    function api:getWorldScale() return .1 end
    function api:getZoomF() return 16 end
    wm.mapAPI=api
    function wm.javaObject:getAPIv3() return api end
    function wm:drawTextZoomed() end
    function wm.javaObject:DrawTextSdfRotated(k,text,x,y,ax,ay,angle,scale,ground,zoom,r,g,b,a)
        if k==id then
            if fail then error("preview-only layer lost") end
            draws[#draws+1]={text=text,angle=angle,ground=ground,r=r,a=a}
        end
    end
    local win=DebugTool.openModLabelWorkbench(wm,11556,12987,true)
    win:showList("mod")
    win.personalEditBtn.onclick(win)
    win.localBoxes.cn:setText("QA Town")
    win.localBoxes.en:setText("QA English")
    win.scaleBox:setText("4")
    win.stylePatch={rotation=0}
    win.groundOverride=false
    win.localStyleBtn.onclick(win)
    local panel=assert(wm._cmlAuthorStyle,win.statusMsg)
    assertTrue(Engine.sync(wm))
    local record=assert(panel.live.preview[1])
    assertTrue(record.layer==id and record.source=="mod" and not record.matchPerspective)
    assertTrue(record.maxZoom==24 and not panel.live.index and layers[id]~=nil)
    assertEq(#record.rows,2,"the sample uses the same optional English subtitle")
    local revision,reads,count=Engine.getSyncRevision(),metrics,#mapSymbols
    local mapOverlay=Engine._activeLabelOverlay
    panel:action("Tab","Size")
    panel:render()
    local slider
    for _,z in ipairs(panel.zones) do if z.key=="rotation" then slider=z end end
    panel:onMouseDown(slider.x+(slider.w-1)*.625,slider.y)
    assertEq(record.angle,90,"drag draws the pending value before mouse-up")
    wm:prerender()
    assertEq(#draws,18,"both lines draw eight halo offsets and one body")
    assertTrue(draws[9].text=="QA Town" and draws[18].text=="QA English")
    assertTrue(draws[9].angle==90 and not draws[9].ground)
    assertTrue(math.abs(draws[9].r-22/255)<.001 and draws[1].r>.95)
    assertTrue(wm._cmlLabelPreviewFrame.visible[1]==record)
    local frame=wm._cmlLabelFrame
    local controls=require("CML_StyleControls")
    for i=1,24 do
        controls.move(panel,slider.x+(slider.w-1)*(.625+i/720),slider.y)
        wm:prerender()
        assertEq(draws[#draws].angle,90+i)
    end
    panel:onMouseUpOutside()
    assertEq(panel.model:current().rotation,114)
    assertEq(Engine.getSyncRevision(),revision,"no map rebuild during drag")
    assertTrue(Engine._activeLabelOverlay==mapOverlay and wm._cmlLabelFrame==frame)
    assertEq(metrics,reads,"no glyph remeasurement during drag")
    assertEq(#mapSymbols,count,"no native preview symbol added")
    panel:action("Undo")
    assertEq(record.angle,0)
    assertTrue(panel.model:commit({rotation=-90,scale=6,anchorX=0,r=.75,g=.5,b=.25,a=.8}))
    panel:changed(true)
    wm:prerender()
    assertTrue(record.angle==270 or record.angle==-90)
    assertTrue(record.anchorX==0 and record.h==30 and record.r==.75 and record.a==.8)
    panel:action("Tab","Range")
    wm:prerender()
    assertTrue(layers[id]==nil and panel.live.preview[1].maxZoom<=13)
    assertEq(#wm._cmlLabelPreviewFrame.visible,0,"respect actual range when requested")
    panel:action("UseZoom","maxZoom")
    wm:prerender()
    assertTrue(layers[id]~=nil and panel.live.preview[1].maxZoom==16)
    assertEq(#wm._cmlLabelPreviewFrame.visible,1,"extended range includes the current zoom")
    panel:action("ResetRange")
    wm:prerender()
    assertTrue(layers[id]==nil and panel.live.preview[1].maxZoom==13)
    panel:action("Tab","Size")
    fail=true
    wm:prerender()
    assertTrue(Engine.isDirty() and not wm._cmlNoGround and not wm._cmlOverlayFailed)
    wm:prerender()
    assertTrue(panel.live.index~=nil and not panel.live.preview and not wm._cmlLabelPreviewFrame)
    local native=mapSymbols[panel.live.index+1]
    assertTrue(native:getRotation()==-90 and not native:isUserDefined())
    panel:finish(false)
    assertTrue(not layers[id] and win.stylePatch.rotation==0 and not wm._cmlAuthorStyle)
    for _,sym in ipairs(mapSymbols) do assertTrue(sym~=native,"no fallback leak") end
    fail=false
    win.localStyleBtn.onclick(win)
    wm:prerender()
    panel=wm._cmlAuthorStyle
    assertTrue(panel.live.preview~=nil,"a new session retries modern rendering")
    local oldPaused,oldManager,oldTM=isGamePaused,UIManager,getTextManager
    local paused,pixels=true,30
    isGamePaused=function() return paused end
    UIManager={isShowPausedMessage=function() return true end}
    function getTextManager()
        return {getFontHeight=function() return pixels end,MeasureStringX=function(_,_,s) return #s*11 end}
    end
    local box=panel.rgbBox
    box:setText("#445566")
    box:focus()
    local function reflow(width,height,fh)
        pixels,wm.width,wm.height=fh,width,height
        panel:prerender()
        panel:render()
        local low,high,half=require("CML_TextLayout").pauseBand(wm,fh)
        local function check(z)
            local x,y=panel.x+z.x,panel.y+z.y
            local w,h=z.w or z.width,z.h or z.height
            assertTrue(x>=0 and y>=0 and x+w<=width and y+h<=height,"style control outside map")
            assertFalse(low and x<width/2+half and x+w>width/2-half and y<high and y+h>low,"pause covers style control")
        end
        for _,z in ipairs(panel.zones) do check(z) end
        check(box)
        assertTrue(panel.h>=fh+6 and panel.height+panel.y<=height)
        assertTrue(box==panel.rgbBox and box.focused and box:getText()=="#445566","preserve uncommitted ink and focus")
        assertTrue(panel.live.preview~=nil)
    end
    reflow(800,600,30)
    reflow(800,600,34)
    paused=false
    reflow(800,600,28)
    assertEq(panel.y,10)
    paused=true
    reflow(1920,1080,28)
    assertEq(panel.y,10,"room to the left of the pause caption")
    isGamePaused,UIManager,getTextManager=oldPaused,oldManager,oldTM
    wm.width,wm.height=1280,720
    panel:finish(false)
    assertTrue(not wm._cmlLabelPreviewFrame and not layers[id])
    win:close()
    local stock=makeSym("text",10754,9926,{user=false,untran="MapLabel_Muldraugh",tran="Muldraugh",
        layerID="text-town",a=0,maxZ=13})
    function stock:hasCustomColor() return self._a>0 end
    function stock:isVisible() return self.visible~=false end
    function stock:setVisible(on) self.visible=on end
    mapSymbols[#mapSymbols+1]=stock
    assertTrue(Engine.sync(wm))
    local oldCombo=ISComboBox
    installAuthorCombo()
    win=DebugTool.openModLabelWorkbench(wm,10754,9926,true)
    win:showList("vanilla")
    win.personalEditBtn.onclick(win)
    win.localStyleBtn.onclick(win)
    wm:prerender()
    panel=assert(wm._cmlAuthorStyle,win.statusMsg)
    record=panel.live.preview[1]
    assertTrue(record.source=="vanilla" and record.inherit and record.alpha==1)
    assertTrue(panel.model:commit({rotation=45,r=.2,a=.4}))
    panel:changed(true)
    wm:prerender()
    assertTrue(record.angle==45 and not record.inherit and record.alpha==.4)
    assertTrue(panel.model:commit({a=0}))
    panel:changed(true)
    wm:prerender()
    assertTrue(record.inherit and not record.explicitInk and record.alpha==1,"native zero alpha restores ink")
    assertTrue(stock:getRotation()==0 and stock:getAlpha()==0,"native original not edited")
    panel:finish(false)
    local mine=require("CML_MyLabels")
    local previousAt,resolves=mine.at,0
    function mine.at(x,y)
        resolves=resolves+1
        if x<11000 then return "Muldraugh, KY","" end
        return "City","CityMod"
    end
    win:showList("mine")
    win.myAdd.onclick(win)
    win.localBoxes.cn:setText("Private")
    win.localStyleBtn.onclick(win)
    wm:prerender()
    panel=assert(wm._cmlAuthorStyle,win.statusMsg)
    record=panel.live.preview[1]
    assertEq(record.source,"vanilla")
    assertTrue(panel.model:commit({x=11556,y=12987}))
    panel:changed(true)
    assertTrue(record.source=="mod" and math.abs(record.r-22/255)<.001)
    local oldCount=resolves
    assertTrue(panel.model:commit({rotation=55}))
    panel:changed(true)
    assertEq(resolves,oldCount,"do not look up maps during slider motion")
    assertTrue(panel.model:commit({a=0}))
    panel:changed(true)
    wm:prerender()
    assertTrue(record.explicitInk and record.a==0 and #wm._cmlLabelPreviewFrame.visible==0,
        "private labels retain their own transparency")
    panel:finish(false)
    win.myChoices={{dir="City",modId="CityMod",title="City"}}
    win.myMap:setSelected(2)
    win.localStyleBtn.onclick(win)
    wm:prerender()
    panel=assert(wm._cmlAuthorStyle)
    assertEq(panel.live.preview[1].source,"mod","manual choice overrides auto lookup")
    panel:finish(false)
    win:close()
    mine.at,ISComboBox=previousAt,oldCombo
    assertTrue(mapSymbols[1]==note and mapSymbols[2]==shared and note:getRotation()==27 and shared:getRotation()==-32)
    Engine.resetSession()
    assertTrue(theme.setPreferences(saved))
    ISWorldMap_instance,mockActiveMods=oldMap,oldMods
end)

runTest("28. Logical source selection, translated diagnostics and outside-map confirmation",function()
    local R=require("CML_Registry")
    local mi=require("CML_MapIndex")
    local oldCombo,oldMap,oldMods=ISComboBox,ISWorldMap_instance,mockActiveMods
    local oldDirs,oldFolders,oldFiles=getLotDirectories,getMapFoldersForMod,listFilesInModDirectory
    local oldText=getTextOrNull
    local a,b="atlanta","atlanta_safe_zone_chinese_survivors_community"
    local first,second=R.mods[R.modsById[a]],R.mods[R.modsById[b]]
    assertEq(first.workshopId,second.workshopId)
    installAuthorCombo()
    mockActiveMods={first.modIds[1],second.modIds[1],"UnrelatedTool"}
    function getLotDirectories() return {"First","Other","Muldraugh, KY"} end
    function getMapFoldersForMod(id)
        if id==first.modIds[1] then return {"First"} end
        if id==second.modIds[1] then return {"Other"} end
        if id=="UnrelatedTool" then return {"Riverside, KY"} end
    end
    function listFilesInModDirectory(id,path)
        if id=="UnrelatedTool" then return {"map.info","spawnpoints.lua","worldmap-annotations.lua"} end
        if path:find("First",1,true) then return {"38_38.lotheader","39_39.lotheader","40_39.lotheader"} end
        return {"41_39.lotheader"}
    end
    getTextOrNull=function(k)
        if k=="UI_CML_MapName_"..a then return "Translated A" end
        if k=="UI_CML_MapName_"..b then return "Translated B" end
        return oldText(k)
    end
    Engine.resetSession()
    local wm=makeMockWorldMap()
    ISWorldMap_instance=wm
    mapSymbols={}
    local raw=nil
    DebugTool.setDraftStorageBackend({read=function()return raw end,write=function(s)raw=s;return true end})
    local hot=Engine.buildNames
    Engine.buildNames={}
    local r=require("CML_Diagnostics").inspect(mapAPI)
    local names=require("CML_MapNames")
    local castle=assert(Json.decode('"\u7470\u62c9\u57ce\u5821"'))
    local previousText=getTextOrNull
    getTextOrNull=function(k)
        if k=="UI_CML_MapName_quella_s_castle" then return castle end
        return previousText(k)
    end
    assertEq(names.directory("Quella's Castle","Quella's Castle",false),castle)
    getTextOrNull=previousText
    getTextOrNull=function(k)
        if k=="UI_CML_MapName_"..b then return "Atlanta<br>Community" end
        return previousText(k)
    end
    local choices=require("CML_PackExporter").getActivatedModMapChoices(mockActiveMods)
    local seenB=false
    for _,v in ipairs(choices) do
        if v.id==b then seenB=true;assertEq(v.displayName,"Atlanta Community") end
    end
    assertTrue(seenB,"export uses the logical source even with a shared Workshop ID")
    getTextOrNull=previousText
    assertEq(names.directory("First",first.modIds[1],true),"First")
    assertEq(names.directory("First",nil,false),"First")
    local coverage=assert(DebugTool.openCoverage(wm,10025,10025))
    assertEq(coverage.areaTarget.dir,"First")
    assertTrue(coverage.areaButton.title:find("Translated A",1,true)~=nil,coverage.areaButton.title)
    local area=assert(require("CML_CoverageAreas").begin(10025,10025))
    assertEq(area.name,"Translated A")
    assertEq(area.target.dir,"First")
    coverage:close()
    Engine.buildNames=hot
    assertTrue(r.Maps[1].title:find("Translated A / First",1,true)~=nil,r.Maps[1].title)
    assertTrue(r.Maps[2].title:find("Translated B / Other",1,true)~=nil)
    local win=DebugTool.openModLabelWorkbench(wm,10025,10025)
    assertEq(win.boundRow.id,a)
    local original=win.boundRow.key
    assertEq(#win.candidates,3)
    assertEq(#win.modRows,2,"map filter excludes translation and spawn folders without terrain")
    local selected=win.selectedCandIdx
    local search=win.modSearch
    win:writeBox(win.textEnBox,"Uncommitted")
    search:setText("UnrelatedTool")
    assertEq(#win.modRows,0)
    assertFalse(win.modCombo.enabled)
    win.modFilter.onclick(win)
    assertEq(#win.modRows,1)
    assertEq(win.candidates[win.modRows[1]].modId,"UnrelatedTool")
    assertEq(win.selectedCandIdx,selected)
    assertEq(win:readBox(win.textEnBox),"Uncommitted")
    assertEq(win.boundRow.key,original)
    win.modFilter.onclick(win)
    search:setText(first.workshopId)
    assertEq(#win.modRows,2,"shared Workshop IDs do not coalesce distinct maps")
    search:setText("")
    win:loadRow(win.boundRow,selected)
    local function choose(box,i)
        box.selected=i
        box.onChange(win,box)
    end
    choose(win.labelCombo,#win.labelCombo.options)
    assertEq(win.boundRow,nil)
    win:writeBox(win.keyBox,"MapLabel_TestSourceChoice")
    win:writeBox(win.textEnBox,"New label")
    win:writeBox(win.xBox,"10600")
    win:onSaveDraft()
    assertTrue(win.confirmOutside~=nil,win.statusMsg)
    assertEq(raw,nil)
    win:writeBox(win.textEnBox,"Changed")
    win:onSaveDraft()
    assertEq(raw,nil,"changed form cancels confirmation")
    win:onSaveDraft()
    assertTrue(raw~=nil,win.statusMsg)
    assertEq(win.boundRow.key,"MapLabel_TestSourceChoice")
    assertEq(#win.labelKeys,#first.labels+1)
    local originalIndex
    for i,k in ipairs(win.labelKeys) do if k==original then originalIndex=i end end
    win:writeBox(win.textEnBox,"Unsaved")
    choose(win.labelCombo,originalIndex)
    assertEq(win.boundRow.key,"MapLabel_TestSourceChoice")
    choose(win.labelCombo,originalIndex)
    assertEq(win.boundRow.key,original)
    win:showList("mod")
    assertEq(#win.sourceCombo.options,3)
    assertTrue(win.labelList.y>=win.sourceCombo.y+win.sourceCombo.height)
    for i=2,3 do
        local id=win.filterIds[i]
        choose(win.sourceCombo,i)
        assertEq(#win.labelList.items,#R.mods[R.modsById[id]].labels)
        for _,it in ipairs(win.labelList.items) do assertEq(it.item.id,id) end
    end
    choose(win.sourceCombo,1)
    assertEq(#win.labelList.items,#first.labels+1+#second.labels)
    win.listSearch:setText("TestSourceChoice")
    local list=win.labelList
    assertEq(#list.items,1)
    assertEq(list.items[1].item.key,"MapLabel_TestSourceChoice")
    local jumps,oldTransition=0,mapAPI.transitionTo
    mapAPI.transitionTo=function(_,x,y) jumps=jumps+1;assertEq(x,10600) end
    list.rowAt=function(_,x,y) return y<30 and 1 or 99 end
    win.setMaxDrawHeight=function(self,h) self.maxH=h end
    local tip=ISButton:new(0,0,8,8,"")
    win.jumpBtn.tooltipUI=tip
    list:onMouseDoubleClick(10,88)
    assertEq(jumps,0,"empty space does not jump")
    list:onMouseDoubleClick(10,12)
    assertEq(jumps,1)
    assertTrue(win.resultStrip and win.resultStrip.actions[3].visible)
    assertFalse(win.jumpBtn.visible)
    assertFalse(tip.visible)
    assertEq(win.boundRow.key,original,"navigation must not rebind the form")
    local ui=win.mapUI
    local oldRect,oldX,oldY=ui.drawRect,mapAPI.worldToUIX,mapAPI.worldToUIY
    local marker=0
    ui.drawRect=function() marker=marker+1 end
    mapAPI.worldToUIX=function() return 50 end
    mapAPI.worldToUIY=function() return 50 end
    win:drawLocator()
    assertEq(marker,4,"label list locator is a transient crosshair")
    local returnY=win.resultStrip.y
    win.resultStrip.actions[3].onclick(win)
    win:drawLocator()
    assertEq(marker,4,"returning to the list removes the locator")
    ui.drawRect,mapAPI.worldToUIX,mapAPI.worldToUIY=oldRect,oldX,oldY
    assertTrue(win.jumpBtn.visible and not win.resultStrip)
    assertEq(win.y,returnY)
    mapAPI.transitionTo=function() return false end
    win:jumpToSelected()
    assertTrue(win.labelList.visible and not win.resultStrip,"failed transition keeps the list open")
    assertEq(win:readBox(win.listSearch),"TestSourceChoice")
    win.listSearch:setText("missing-label-316")
    assertFalse(win.jumpBtn.enabled)
    list:onMouseDoubleClick(10,12)
    assertEq(jumps,1)
    win.listSearch:focus()
    local originalSet=win.listSearch.setText
    win.listSearch.setText=function(box,text) box.title=text end
    win.listSearch:onOtherKey(Keyboard.KEY_ESCAPE)
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    win.listSearch.setText=originalSet
    assertTrue(win.browsing and win.listSearch.focused,"one escape clears only the search")
    assertEq(#list.items,#first.labels+1+#second.labels)
    mapAPI.transitionTo=oldTransition
    win:showList("extra")
    assertFalse(win.sourceCombo.visible)
    local source=require("CML_AuthorSources")
    local rec={scope="mod",id=a,modIds=first.modIds,label={x=10025,y=10025}}
    assertEq(source.check(win,rec),nil)
    rec.modIds=second.modIds
    assertEq(source.check(win,rec),"WrongId")
    win:close()
    DebugTool.resetDraftStorageBackend()
    R.previewMod(first)
    getLotDirectories,getMapFoldersForMod,listFilesInModDirectory=oldDirs,oldFolders,oldFiles
    getTextOrNull=oldText
    ISComboBox,ISWorldMap_instance,mockActiveMods=oldCombo,oldMap,oldMods
    Engine.resetSession()
end)

runTest("28b. Shared label search, Hanzi, pinyin, initials and stable source IDs",function()
    local Search=require("CML_LabelSearch")
    local raccoon=assert(Json.decode('"\\u6d63\\u718a\\u5e02"'))
    local maple=assert(Json.decode('"\\u67ab\\u6728\\u9547"'))
    local rows={
        {textCn=maple,textEn="Maplewood",id="forest",modId="Maple_Mod",x=11050,y=9050},
        {textCn=raccoon,textEn="Raccoon\nCity",id="raccoon",workshopId="11223344"},
        {textCn="HXS",id="exact"},
    }
    local index={}
    local function hits(q) return Search.filter(rows,q,index) end
    assertEq(hits("hxs")[1],rows[3])
    assertEq(hits("hxs")[2],rows[2])
    assertEq(hits("HUAN XIONG SHI")[1],rows[2])
    assertEq(hits("RaccoonCity")[1],rows[2])
    assertEq(hits("11223344")[1],rows[2])
    assertEq(hits("fmz")[1],rows[1])
    assertEq(hits("Maple_Mod")[1],rows[1])
    assertEq(hits("11050, 9050")[1],rows[1])
    assertEq(hits(raccoon)[1],rows[2])
    assertEq(hits(""),rows)
end)

runTest("29. Per-player label visibility, no draft, safe storage and native restore",function()
    local V=require("CML_Visibility")
    local R=require("CML_Registry")
    local oldStorage,oldStyle,oldMap,oldMods,oldCombo=getModStorage,mapAPI.getStyleAPI,ISWorldMap_instance,mockActiveMods,ISComboBox
    local store,files={},{}
    local truncate,unreadable=false,false
    function store:exists(path) return files[path]~=nil end
    function store:reader(path)
        if unreadable then return nil end
        local lines={}
        for line in files[path]:gmatch("[^\n]+") do lines[#lines+1]=line end
        local i=0
        return {readLine=function() i=i+1;return lines[i] end,close=function() end}
    end
    function store:writer(path)
        assertTrue(path:find("^always_visible_") or path:find("^personal_labels_"),"only local preferences")
        return {write=function(_,text) files[path]=truncate and "CML1 2 1" or text end,close=function() end}
    end
    getModStorage=function() return store end
    installAuthorCombo()
    local original={getFont=function() return "Sdf" end,getLineHeight=function() return 48 end,
        getFillStops=function() return 1 end,getFillRed=function() return 23 end,
        getFillGreen=function() return 15 end,getFillBlue=function() return 50 end}
    local layers={["text-town"]=original,["text-water-nofade"]=original}
    local style={}
    function style:getLayerByName(id) return layers[id] end
    function style:newTextLayer(id)
        assertFalse(layers[id])
        layers[id]={setFont=function() end,setLineHeight=function() end,addFill=function() end}
        return layers[id]
    end
    function style:removeLayerById(id) layers[id]=nil end
    mapAPI.getStyleAPI=function() return style end
    Engine.resetSession()
    local wm=makeMockWorldMap()
    ISWorldMap_instance=wm
    mockActiveMods={"TestLocalMod"}
    local a={type="Town",key="MapLabel_LocalOne",x=1200,y=1600,minZoom=8,maxZoom=12}
    local b={type="Town",key="MapLabel_LocalTwo",x=1300,y=1600}
    R.previewMod({id="local_test",modIds=mockActiveMods,labels={a,b}})
    Engine.setDraftTranslation(a.key,"One","One")
    Engine.setDraftTranslation(b.key,"Two","Two")
    local function river(user)
        local sym=makeSym("text",12511,6734,{user=user,layerID="text-water-nofade",untran="MapLabel_SaltRiver",scale=0.666})
        function sym:setLayerID(id) self._layerID=id end
        function sym:setPosition(x,y) self._x=x;self._y=y end
        sym:setMinZoom(4)
        function sym:isVisible() return self._visible~=false end
        function sym:setVisible(v) self._visible=v end
        return sym
    end
    local native,note=river(false),river(true)
    mapSymbols={native,note}
    local function find(x)
        for _,sym in ipairs(mapSymbols) do if sym:getWorldX()==x then return sym end end
        error("missing test label "..x)
    end
    assertTrue(Engine.sync(wm))
    assertEq(find(1200):getMaxZoom(),12)
    a.minZoom,a.maxZoom=12,17
    assertTrue(Engine.sync(wm))
    assertEq(find(1200):getLayerID(),"cml-always-text-town")
    assertEq(find(1200):getMinZoom(),12)
    assertEq(find(1200):getMaxZoom(),17)
    assertEq(find(1300):getLayerID(),"text-town")
    a.minZoom,a.maxZoom=8,12
    assertTrue(Engine.sync(wm))
    assertEq(layers["cml-always-text-town"],nil)
    local coverage=DebugTool.openCoverage(wm,1200,1600)
    coverage.pins.onclick(coverage)
    local win=wm._cmlDraftWindow
    assertTrue(win.preferencesOnly and win.browsing)
    assertFalse(win.editBtn.visible)
    assertFalse(win.removeBtn.visible)
    assertEq(win.saveBtn,nil)
    assertEq(win.tabs.audit,nil)
    assertEq(win.labelList.items[1].item.key,a.key)
    win.pinBtn.onclick(win)
    local id="cml-always-text-town"
    assertEq(find(1200):getLayerID(),id)
    assertEq(find(1200):getMinZoom(),0)
    assertEq(find(1200):getMaxZoom(),24)
    assertEq(find(1300):getLayerID(),"text-town")
    assertEq(a.maxZoom,12)
    assertEq(a.alwaysVisible,nil)
    local copy=layers[id]
    assertTrue(copy~=nil)
    local foreign={otherMod=true}
    layers[id]=foreign
    assertTrue(Engine.sync(wm))
    assertEq(find(1200):getLayerID(),"text-town")
    assertEq(find(1200):getMaxZoom(),12)
    assertEq(layers[id],foreign)
    layers[id]=nil
    assertTrue(Engine.sync(wm))
    copy=layers[id]
    assertTrue(copy~=nil)
    assertTrue(Engine.sync(wm))
    assertEq(layers[id],copy)
    assertEq(#mapSymbols,4)
    truncate=true
    win:togglePin()
    assertEq(win.title,getText("UI_CML_Draft_PinError"))
    V.reset()
    assertTrue(V.get("mod","local_test",a.key))
    assertFalse(V.get("mod","other",a.key))
    assertFalse(V.get("extra","local_test",a.key))
    truncate=false
    unreadable=true
    assertFalse(V.set("mod","local_test",a.key,false))
    unreadable=false
    win:togglePin()
    V.reset()
    assertFalse(V.get("mod","local_test",a.key))
    assertEq(find(1200):getMinZoom(),8)
    assertEq(find(1200):getMaxZoom(),12)
    assertEq(layers[id],nil)
    win:showList("vanilla")
    assertTrue(win.labelList.items[1].item.key~=nil)
    win:togglePin()
    assertEq(native:getLayerID(),"cml-always-text-water-nofade")
    assertEq(native:getMinZoom(),0)
    assertEq(note:getLayerID(),"text-water-nofade")
    assertEq(note:getMinZoom(),4)
    local other,shared=river(false),river(false)
    other:setPosition(12901,6907)
    shared._shared=true
    mapSymbols[#mapSymbols+1]=other
    mapSymbols[#mapSymbols+1]=shared
    win.hideBtn.onclick(win)
    assertFalse(native:isVisible())
    assertTrue(note:isVisible() and shared:isVisible() and other:isVisible())
    assertFalse(win.pinBtn.enabled)
    assertTrue(V.get("vanilla","12511_6734"))
    assertTrue(V.hidden("vanilla","12511_6734"))
    assertFalse(V.hidden("vanilla","12901_6907"))
    assertTrue(Engine.sync(wm))
    assertFalse(native:isVisible())
    local opts=require("CML_Options")
    local rewrite=opts.controls.enableVanillaRewrite
    opts.controls.enableVanillaRewrite={value=false}
    assertTrue(Engine.sync(wm))
    assertTrue(native:isVisible(),"disable takeover restores native visibility")
    opts.controls.enableVanillaRewrite=rewrite
    assertTrue(Engine.sync(wm))
    assertFalse(native:isVisible())
    local setter=native.setVisible
    native.setVisible=function() error("transient visibility failure") end
    win:toggleHidden()
    assertEq(win.title,getText("UI_CML_Draft_PrefSyncFailed"))
    assertFalse(native:isVisible())
    native.setVisible=setter
    assertTrue(Engine.sync(wm))
    assertTrue(native:isVisible())
    assertEq(native:getLayerID(),"cml-always-text-water-nofade")
    win:togglePin()
    assertEq(native:getLayerID(),"text-water-nofade")
    assertEq(native:getMinZoom(),4)
    native:setVisible(false)
    win:toggleHidden()
    win:toggleHidden()
    assertFalse(native:isVisible(),"never restore a symbol hidden by someone else")
    native:setVisible(true)
    local oldExtras,oldIndex,extraOption=R.vanillaGroups,R.vanillaGroupsById,opts.controls.enableVanillaExtra
    R.vanillaGroups={{id="local_test",defaultEnabled=true,labels={
        {key=a.key,type="Town",x=1320,y=1600}}}}
    R.vanillaGroupsById={local_test=1}
    opts.controls.enableVanillaExtra={value=true}
    assertTrue(Engine.sync(wm))
    assertTrue(find(1320)~=nil)
    win:showList("extra")
    win:toggleHidden()
    assertFalse(pcall(find,1320))
    assertTrue(find(1200)~=nil,"same key in mod scope stays visible")
    win:toggleHidden()
    assertTrue(find(1320)~=nil)
    win.personalEditBtn.onclick(win)
    win.xBox:setText("1325")
    win.localSaveBtn.onclick(win)
    assertTrue(win.browsing,win.statusMsg)
    assertTrue(find(1325)~=nil and find(1200)~=nil,"independent sources with the same key")
    win.personalEditBtn.onclick(win)
    win.localResetBtn.onclick(win)
    win.localResetBtn.onclick(win)
    assertEq(find(1320):getWorldX(),1320)
    R.vanillaGroups,R.vanillaGroupsById,opts.controls.enableVanillaExtra=oldExtras,oldIndex,extraOption
    win:showList("mod")
    win:togglePin()
    win:toggleHidden()
    assertFalse(pcall(find,1200))
    assertEq(find(1300):getLayerID(),"text-town")
    assertTrue(V.get("mod","local_test",a.key))
    assertFalse(win.pinBtn.enabled)
    assertTrue(win.labelList.items[1].text:find("HiddenTag")~=nil)
    V.reset()
    assertTrue(V.hidden("mod","local_test",a.key))
    assertFalse(V.hidden("mod","other",a.key))
    assertFalse(V.hidden("extra","local_test",a.key))
    local reason
    Engine.visitCoverageLabels(function(x,y,ids,text,key,why)
        if key==a.key then reason=why end
    end)
    assertEq(reason,"PersonalHidden")
    win:toggleHidden()
    assertEq(find(1200):getLayerID(),id)
    win:toggleHidden()
    win.resetBtn.onclick(win)
    assertTrue(win.confirmResetBtn.visible)
    win:handleEscape()
    assertTrue(wm._cmlDraftWindow==win and not win.confirmResetBtn.visible)
    assertTrue(V.hidden("mod","local_test",a.key))
    win:reviewVisibilityReset()
    assertTrue(V.setHidden("extra","disabled_map","test",true))
    win:confirmVisibilityReset()
    assertEq(win.title,getText("UI_CML_Draft_PinError"))
    assertTrue(V.hidden("extra","disabled_map","test"),"stale reset refused")
    win:reviewVisibilityReset()
    truncate=true
    win:confirmVisibilityReset()
    truncate=false
    assertTrue(V.hidden("mod","local_test",a.key),"failed reset keeps old slot")
    win:reviewVisibilityReset()
    win.confirmResetBtn.onclick(win)
    V.reset()
    assertFalse(V.hidden("extra","disabled_map","test"))
    assertFalse(V.hidden("mod","local_test",a.key))
    assertFalse(V.get("mod","local_test",a.key))
    assertEq(find(1200):getMaxZoom(),12)
    assertTrue(note:isVisible() and shared:isVisible() and other:isVisible())
    do
        local P=require("CML_PersonalLabels")
        local oldZoom=mapAPI.getZoomF
        mapAPI.getZoomF=function() return 10 end
        local function edit()
            assertTrue(win.personalEditBtn.visible and win.personalEditBtn.enabled)
            win.personalEditBtn.onclick(win)
            assertFalse(win.browsing)
            win:render()
        end
        local function save()
            win.localSaveBtn.onclick(win)
            assertTrue(win.browsing,win.statusMsg)
        end
        local function restore()
            win.localResetBtn.onclick(win)
            assertTrue(win.localResetPending)
            win:handleEscape()
            assertFalse(win.browsing)
            win.localResetBtn.onclick(win)
            win.localResetBtn.onclick(win)
            assertTrue(win.browsing,win.statusMsg)
        end
        win:showList("mod")
        edit()
        mapHotkeyHit=false
        wm:onKeyRelease(Keyboard.KEY_C)
        assertFalse(mapHotkeyHit)
        win.localBoxes.cn:onOtherKey(Keyboard.KEY_ESCAPE)
        wm:onKeyRelease(Keyboard.KEY_ESCAPE)
        assertTrue(wm._cmlDraftWindow==win and win.browsing,"single Esc must leave list open")
        edit()
        win.localBoxes.cn:setText("Local Name")
        assertFalse(win.undoPickBtn.enabled)
        win.pickBtn.onclick(win)
        assertTrue(wm._cmlAuthorStyle.pickOnly and not win:isVisible())
        assertTrue(Engine.sync(wm))
        assertTrue(find(1200)~=nil and native:isVisible(),"picking never creates or hides labels")
        wm:render()
        wm:onMouseDown(100,200)
        wm:onMouseUpOutside(100,200)
        wm:onMouseUp(100,200)
        assertFalse(win:isVisible())
        wm:onRightMouseDown(4,4)
        wm:onRightMouseUp(4,4)
        assertTrue(win:isVisible() and not win.browsing)
        assertFalse(win.undoPickBtn.enabled)
        win.pickBtn.onclick(win)
        wm:onMouseDown(10,20)
        wm:onMouseUp(10.09,20.03)
        assertTrue(win:isVisible() and win.undoPickBtn.enabled)
        assertEq(tonumber(win.xBox:getText()),10101)
        assertEq(tonumber(win.yBox:getText()),9200)
        assertEq(win.localBoxes.cn:getText(),"Local Name")
        assertEq(P.get("mod","local_test",a.key),nil,"not saved on pick")
        win.undoPickBtn.onclick(win)
        assertEq(tonumber(win.xBox:getText()),1200)
        assertEq(tonumber(win.yBox:getText()),1600)
        assertFalse(win.undoPickBtn.enabled)
        win.localBoxes.x:setText("1234")
        win.scaleBox:setText("0")
        win.localSaveBtn.onclick(win)
        assertTrue(win.statusIsError)
        assertFalse(win.browsing)
        win.scaleBox:setText("2.75")
        win.localStyleBtn.onclick(win)
        local panel=wm._cmlAuthorStyle
        assertTrue(panel~=nil,win.statusMsg)
        assertTrue(Engine.sync(wm))
        assertFalse(pcall(find,1200))
        assertEq(panel.model:current().text,"Local Name")
        assertTrue(panel.model:commit({rotation=35,r=0.44,minZoom=9}))
        panel:finish(true)
        assertTrue(win:isVisible())
        save()
        assertEq(find(1234):getTranslatedText(),"Local Name")
        assertEq(find(1234):getRotation(),35)
        assertEq(find(1234):getScale(),2.75)
        assertEq(find(1234):getMinZoom(),9)
        assertEq(find(1234):getMaxZoom(),12)
        assertEq(a.x,1200)
        assertEq(a.rotation,nil)
        assertEq(Engine.getDraftDisplayText(a.key),"One")
        assertEq(DebugTool.listMapLabels("mod",1200,1600)[1].x,1200)
        P.reset()
        local patch=P.get("mod","local_test",a.key)
        local oldLang=Translator
        Translator={getLanguage=function() return {name=function()return "EN" end} end}
        assertTrue(Engine.sync(wm))
        assertEq(find(1234):getTranslatedText(),"One","one locale never replaces the other")
        Translator=oldLang
        assertEq(patch.en,nil)
        assertEq(patch.maxZoom,nil)
        assertEq(patch.y,nil)
        assertEq(patch.g,nil)
        a.maxZoom,a.y=11,1620
        assertTrue(Engine.sync(wm))
        assertEq(find(1234):getMaxZoom(),11)
        assertEq(find(1234):getWorldY(),1620)
        a.maxZoom,a.y=12,1600
        win:showList("mod")
        edit()
        win.localBoxes.cn:setText("Never saved")
        truncate=true
        win.localSaveBtn.onclick(win)
        truncate=false
        assertTrue(win.statusIsError and not win.browsing)
        assertTrue(P.reload())
        assertEq(P.get("mod","local_test",a.key).cn,"Local Name")
        unreadable=true
        win.localSaveBtn.onclick(win)
        unreadable=false
        assertFalse(win.browsing)
        local original=files["personal_labels_0.json"]
        files["personal_labels_0.json"]=original:gsub("Local Name","Changed elsewhere")
        win.localSaveBtn.onclick(win)
        assertTrue(win.statusIsError and not win.browsing)
        files["personal_labels_0.json"]=original
        win:handleEscape()
        assertTrue(not win.browsing and win.statusIsError)
        win:handleEscape()
        assertTrue(win.browsing)
        edit()
        restore()
        assertEq(find(1200):getTranslatedText(),"One")
        assertEq(P.get("mod","local_test",a.key),nil)
        win:showList("vanilla")
        for i,it in ipairs(win.labelList.items) do
            if it.item.id=="12511_6734" then win.labelList.selected=i end
        end
        edit()
        win.localBoxes.cn:setText("My River")
        win.xBox:setText("12520")
        win.localStyleBtn.onclick(win)
        assertTrue(wm._cmlAuthorStyle~=nil,win.statusMsg)
        assertTrue(Engine.sync(wm))
        assertFalse(native:isVisible())
        assertTrue(note:isVisible() and shared:isVisible() and other:isVisible())
        wm._cmlAuthorStyle:finish(false)
        assertTrue(native:isVisible())
        save()
        assertTrue(Engine.sync(wm))
        assertEq(native:getTranslatedText(),"My River")
        assertEq(native:getWorldX(),12520)
        assertEq(note:getWorldX(),12511)
        assertEq(shared:getWorldX(),12511)
        assertEq(other:getUntranslatedText(),"MapLabel_SaltRiver")
        edit()
        restore()
        assertEq(native:getWorldX(),12511)
        assertEq(native:getUntranslatedText(),"MapLabel_SaltRiver")
        mapAPI.getZoomF=oldZoom
    end
    win:handleEscape()
    assertEq(wm._cmlDraftWindow,nil)
    getModStorage,mapAPI.getStyleAPI,ISWorldMap_instance,mockActiveMods,ISComboBox=oldStorage,oldStyle,oldMap,oldMods,oldCombo
    Engine.resetSession()
end)

runTest("30. Whole-map default, coverage, source choices and repeated incremental saves",function()
    installMemoryBackend()
    memFiles,memStates={},nil
    PackManager.reset()
    Engine.resetSession()
    local mi=require("CML_MapIndex")
    local opts=require("CML_Options")
    local old,enabled,mods,prev=opts.controls.hideCovered,opts.controls.masterSwitch,mockActiveMods,ISWorldMap_instance
    local dirs,folders,files=getLotDirectories,getMapFoldersForMod,listFilesInModDirectory
    opts.controls.hideCovered={value=true}
    opts.controls.masterSwitch={value=true}
    mockActiveMods={"RaccoonCityB42"}
    getLotDirectories=function() return {"City","Muldraugh, KY"} end
    getMapFoldersForMod=function() return {"City"} end
    listFilesInModDirectory=function()
        local out={}
        for i=38,40 do for j=38,41 do out[#out+1]=i.."_"..j..".lotheader" end end
        return out
    end
    mi.invalidate(true)
    local wm=makeMockWorldMap()
    ISWorldMap_instance=wm
    wm:createChildren()
    mapSymbols={makeSym("text",10180,10191,{tran="Mine"})}
    local other={schemaVersion=1,packId="another",name="Other",author="Friend",regions={
        {id="town",name="Old",scope={type="vanilla"},symbols={
            {id="old",kind="text",x=10180,y=10191,text="Old"}}}}}
    assertTrue(PackManager.importFromJson(assert(Json.encode(other))))
    local function open() return assert(SelectionTool.openFullMapExportModal(wm)) end
    local win=open()
    assertEq(win.sourceMode,"player_only")
    assertEq(win.scopeType,"global")
    assertEq(win:readBoxText(win.packIdBox),"full_map_pack")
    assertEq(win:readBoxText(win.regionIdBox),"full_map")
    assertFalse(win.autoGroupFullMap)
    win:onToggleScope()
    assertEq(win.scopeType,"vanilla")
    win:onToggleScope()
    assertEq(win.scopeType,"mod")
    win:onToggleScope()
    assertEq(win.scopeType,"global")
    win:onToggleAutoGroup(true)
    assertFalse(win.scopeBtn.enabled)
    assertTrue(#win:collectMeta().multiRegions>=1)
    win:onToggleAutoGroup(false)
    assertTrue(win.scopeBtn.enabled)
    assertEq(win:collectMeta().multiRegions,nil)
    win:onCycleSourceMode()
    assertEq(win:collectMeta().author,"Friend")
    win:onCycleSourceMode()
    assertEq(win.scan.items[1].text,"Old")
    win:onCycleSourceMode()
    assertEq(win.scan.items[1].text,"Mine")
    win:writeBoxText(win.authorBox,"Me")
    assertTrue(win:onSaveLocal(),win.statusMsg)
    local raw=assert(Json.decode(memFiles["full_map_pack.json"]))
    local scope=raw.regions[1].scope
    assertEq(scope.type,"global")
    assertEq(#scope.modIds,0)
    assertEq(scope.workshopId,nil)
    assertEq(scope.center.x,10180)
    assertEq(#raw.regions[1].symbols,1)
    scope.modIds={"RaccoonCityB42"}
    assertEq(Schema.validatePack(raw),nil)
    scope.modIds=nil
    scope.workshopId="12345"
    assertEq(Schema.validatePack(raw),nil)
    win:onToggleTargetMode()
    assertEq(win:getSelectedBasePackEntry().packId,"full_map_pack","just-saved target")
    assertEq(win.scopeType,"global")
    win:onToggleTargetMode()
    assertEq(win.scopeType,"global")
    assertEq(win:collectMeta().packId,"full_map_pack_2")
    win:close()
    PackManager.reset()
    assertTrue(PackManager.reload())
    assertTrue(PackManager.setPackAndRegionEnabled("another",true,"town",true))
    assertTrue(PackManager.setPackAndRegionEnabled("full_map_pack",true,"full_map",true))
    local report=require("CML_Coverage").inspect(10180,10191)
    assertTrue(mi.hidden(10180,10191,nil),"vanilla covered")
    local found=false
    for _,label in ipairs(report.labels) do
        if label.name=="Mine" then
            assertFalse(label.hidden)
            assertEq(label.reason,"Global")
            found=true
        end
    end
    assertTrue(found,"global point shown by inspector")
    local active=PackManager.collectActiveSymbols({})
    assertEq(#active,1)
    assertEq(active[1].symbol.text,"Mine")
    assertEq(PackManager.getQuickToggleRegions({})[1].regionId,"full_map")
    mapSymbols={makeSym("text",10180.3,10191,{tran="Revised"}),makeSym("text",12000,7000,{tran="Added"})}
    win=open()
    assertEq(win:readBoxText(win.packIdBox),"full_map_pack_2","no implicit ID collision")
    win:onToggleTargetMode()
    if win:getSelectedBasePackEntry().packId~="full_map_pack" then win:onCycleTargetPack() end
    assertEq(win:collectMeta().author,"Me")
    assertEq(win.scan.replacedCount,0)
    assertEq(win.scan.addedCount,2)
    assertEq(win.scan.keptCount,1)
    win:render()
    assertFalse(win:onSaveLocal())
    assertTrue(win.pendingOverwrite~=nil)
    assertTrue(win:onSaveLocal(),win.statusMsg)
    local updated=PackManager.getPack("full_map_pack")
    assertEq(updated.symbolCount,3)
    assertEq(updated.version,"1.0.1")
    assertEq(updated.regions[1].scope.type,"global")
    assertEq(updated.author,"Me")
    assertEq(PackManager.getPack("another").regions[1].symbols[1].text,"Old")
    win:onCycleTargetPack()
    assertEq(win.scopeType,"vanilla","earlier file remains vanilla")
    assertEq(win:collectMeta().author,"Friend")
    win:close()
    opts.controls.hideCovered,opts.controls.masterSwitch,mockActiveMods,ISWorldMap_instance=old,enabled,mods,prev
    getLotDirectories,getMapFoldersForMod,listFilesInModDirectory=dirs,folders,files
    mi.invalidate(true)
    Engine.resetSession()
end)

runTest("31. Guide without packs, shortcuts, paging, organize form and ESC",function()
    installMemoryBackend()
    memFiles,memStates={},nil
    PackManager.reset()
    Engine.resetSession()
    local prior,prevText,prevTM=ISWorldMap_instance,getText,getTextManager
    local wm=makeMockWorldMap()
    wm.width,wm.height=800,600
    ISWorldMap_instance=wm
    wm:createChildren()
    local pm=assert(PackManagerUI.open(wm))
    local revision=PackManager.getStateRevision()
    getText=function(key,...)
        if key=="UI_CML_Guide_Keys1" then return string.rep("Shift + right-click on empty map space. ",15) end
        return prevText(key,...)
    end
    getTextManager=function()
        return {getFontHeight=function() return 28 end,MeasureStringX=function(_,f,t) return #t*11 end}
    end
    pm.guideBtn.onclick(pm)
    local guide=assert(wm._cmlDesk)
    assertFalse(pm:isVisible())
    assertTrue(pm:isBlockedByModal())
    assertFalse(SelectionTool.start(wm))
    assertEq(guide.topic,1)
    local gx,gy=guide.x,guide.y
    function guide:setCapture(v) self.captured=v end
    guide:onMouseDown(12,6)
    assertTrue(guide.captured)
    guide:onMouseMove(17,12)
    assertEq(guide.x,gx+17)
    assertEq(guide.y,gy+12)
    guide:onMouseMoveOutside(-10000,-10000)
    assertTrue(guide.x+guide.width>=96 and guide.y==0)
    guide:onMouseUpOutside()
    assertFalse(guide.captured)
    guide:setX(gx)
    guide:setY(gy)
    local function press(k,arg)
        guide:render()
        for _,zone in ipairs(guide.zones) do
            if zone.k==k and zone.arg==arg then
                guide:onMouseDown(zone.x+1,zone.y+1)
                guide:onMouseUp(zone.x+1,zone.y+1)
                return
            end
        end
        error("missing guide action "..k)
    end
    assertTrue(#guide.guidePages>1)
    press("turn",1)
    assertEq(guide.page,2)
    guide:onMouseWheel(-1)
    assertEq(guide.page,1)
    for index=1,8 do
        press("topic",index)
        assertEq(guide.topic,index)
        assertEq(guide.page,1)
        for i,page in ipairs(guide.guidePages) do
            assertTrue(#page>0)
            assertTrue(#page*guide.lineH<=guide.height-2*guide.h-38)
            for _,row in ipairs(page) do assertTrue(#row.text*11<=guide.width-guide.left-28) end
            guide:render()
            guide:onMouseWheel(1)
        end
    end
    wm:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(pm:isVisible() and not wm._cmlDesk)
    pm:setToolMode(true)
    pm.outputId:setText("my_unsaved_id")
    pm:runTool("Guide")
    guide=assert(wm._cmlDesk)
    assertEq(guide.topic,3)
    press("back")
    assertTrue(pm.toolMode and pm:isVisible())
    assertEq(pm.outputId:getText(),"my_unsaved_id")
    assertEq(PackManager.getStateRevision(),revision)
    pm:runTool("Guide")
    pm:close()
    assertEq(wm._cmlDesk,nil)
    ISWorldMap_instance,getText,getTextManager=prior,prevText,prevTM
end)

runTest("32. Private drawings vs verified live marks, bounded read-only scan and stale navigation",function()
    installMemoryBackend()
    memFiles,memStates={},nil
    PackManager.reset()
    Engine.resetSession()
    local oldWM,oldCenter,oldMods=ISWorldMap_instance,mapAPI.centerOn,mockActiveMods
    local opts=require("CML_Options")
    local oldMaster=opts.controls.masterSwitch
    opts.controls.masterSwitch={value=true}
    mockActiveMods={}
    local ui=makeMockWorldMap()
    ISWorldMap_instance=ui
    ui:createChildren()
    local lastX,jumps=nil,0
    mapAPI.centerOn=function(_,x) lastX=x; jumps=jumps+1 end
    local function mark(id,x,str,lo,hi)
        return {id=id,kind="text",text=str,x=x,y=9800,minZoom=lo or 0,maxZoom=hi or 24}
    end
    local pack={schemaVersion=1,packId="overlap",name="Check",regions={
        {id="on",name="Active",scope={type="global"},symbols={
            mark("far",10101.2,"Fuel"),mark("near",10100.25,"Fuel"),
            mark("edge",10201.25,"Edge",13,14),mark("zoom",10300,"Zoom",16,17),
            mark("outside",10401.26,"Outside"),mark("shared",10500,"Shared"),
            mark("native",10600,"Native"),mark("crowd",10700,"Crowd"),
            {id="icon",kind="texture",symbolId="House",x=10800,y=9800},
            {id="missing",kind="texture",symbolId="MissingIcon_zzz",x=10800,y=9800}}},
        {id="off",name="Inactive",scope={type="global"},symbols={mark("off",10900,"Off")}}}}
    local raw=assert(Json.encode(pack))
    assertTrue(PackManager.importFromJson(raw))
    assertTrue(PackManager.setPackAndRegionEnabled("overlap",true,"on",true))
    assertTrue(PackManager.setRegionEnabled("overlap","off",false))
    local note=makeSym("text",10100,9800,{tran="Fuel"})
    mapSymbols={
        note,makeSym("text",10200,9800,{tran="Edge",maxZ=13}),
        makeSym("text",10300,9800,{tran="Zoom",maxZ=15}),
        makeSym("text",10400,9800,{tran="Outside"}),
        makeSym("text",10500,9800,{tran="Shared",shared=true}),
        makeSym("text",10600,9800,{tran="Native",user=false}),
        makeSym("texture",10800,9800,{symId="House"}),
        makeSym("texture",10800,9800,{symId="MissingIcon_zzz"}),
        makeSym("text",10900,9800,{tran="Off"}),makeSym("text",10100,9800,{tran="Other"}),
    }
    for i=1,80 do table.insert(mapSymbols,makeSym("text",10700,9800,{tran="Crowd"})) end
    assertTrue(Engine.sync(ui))
    local total,before,clip=#mapSymbols,PackManager.getStateRevision(),clipboardVal
    local pm=assert(PackManagerUI.open(ui))
    pm:setToolMode(true)
    pm.outputId:setText("keep_draft")
    pm:runTool("Overlap")
    local w=assert(ui._cmlDesk)
    local function finish()
        for i=1,50 do
            w:render()
            if w.scan and w.scan.done then return w.scan end
            if w.scanError then error(w.scanError) end
        end
        error("no result")
    end
    w:render()
    assertTrue(w.scan and not w.scan.done and w.scan.offset==64,"split scan across frames")
    local job=finish()
    assertEq(#job.rows,83,"one nearest match per private drawing")
    assertEq(job.missing,0)
    assertEq(job.rows[1].b.uid,"overlap/on/near")
    assertEq(job.rows[2].d,1.25,"radius and touching zoom inclusive")
    assertTrue(job.rows[3].a.icon)
    w:onMouseWheel(1)
    assertEq(w.page,2)
    w:onMouseWheel(-1)
    w:render()
    local function click(k)
        for _,z in ipairs(w.zones) do
            if z.k==k then
                w:onMouseDown(z.x+1,z.y+1)
                w:onMouseUp(z.x+1,z.y+1)
                return
            end
        end
        error("button "..k)
    end
    click("row")
    assertEq(lastX,10100)
    w:render()
    click("pack")
    assertEq(lastX,10100.25)
    local borders=0
    ui.drawRectBorder=function() borders=borders+1 end
    require("CML_PackDesk").overlay(ui)
    assertEq(borders,2)
    w:render()
    note._tran="Edited"
    click("note")
    assertEq(jumps,2,"same-count personal edit must reject stale jump")
    assertEq(w.scanError,"Stale")
    note._tran="Fuel"
    w:action("refresh")
    ISWorldMapSymbolTool.syncMapItem({mapUI=ui})
    w:render()
    assertEq(w.scanError,"Stale")
    w:action("refresh")
    local realAPI=mapAPI.getSymbolsAPIv2
    mapAPI.getSymbolsAPIv2=function() return {getSymbolCount=function() return total end} end
    w:render()
    assertEq(w.scanError,"Stale","API replacement invalidates the list even with identical counts")
    mapAPI.getSymbolsAPIv2=realAPI
    w:action("refresh")
    local nearest=job.rows[1].b.index+1
    local rendered=mapSymbols[nearest]
    local prevScale=rendered._scale
    rendered._scale=prevScale+1
    local reused=finish()
    assertEq(reused.rows[1].b.uid,"overlap/on/far","unverified pooled object excluded")
    assertEq(reused.missing,1)
    rendered._scale=prevScale
    w:action("refresh")
    local reader=symAPI.getSymbolByIndex
    symAPI.getSymbolByIndex=function(self,i) if i==0 then error("unreadable") end return reader(self,i) end
    local partial=finish()
    assertEq(partial.missing,1)
    assertEq(#partial.rows,82)
    symAPI.getSymbolByIndex=reader
    local lockStatus=PackManager.getEditingLockStatus
    PackManager.getEditingLockStatus=function() return "corrupted" end
    w:action("refresh")
    assertEq(w.scanError,"Editing")
    assertEq(w.scan,nil)
    local lockSummary=PackManager.getCurrentEditingLockSummary
    PackManager.getEditingLockStatus=function() return "ok" end
    PackManager.getCurrentEditingLockSummary=function() return {packId="editing"} end
    w:action("refresh")
    assertEq(w.scanError,"Editing")
    PackManager.getCurrentEditingLockSummary=lockSummary
    PackManager.getEditingLockStatus=lockStatus
    w:action("refresh")
    assertTrue(Engine.sync(ui))
    w:render()
    assertEq(w.scanError,"Stale","same count map rebuild")
    assertEq(#mapSymbols,total)
    assertEq(PackManager.getStateRevision(),before)
    assertEq(clipboardVal,clip)
    assertEq(memFiles["overlap.json"],raw)
    assertTrue(note:isUserDefined() and note._tran=="Fuel")
    w:action("refresh")
    assertTrue(PackManager.setPackEnabled("overlap",false))
    w:render()
    assertEq(w.scanError,"Stale")
    assertTrue(Engine.sync(ui))
    w:action("refresh")
    assertEq(#finish().rows,0)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertEq(ui._cmlDesk,nil)
    assertEq(w.scan,nil)
    assertTrue(pm:isVisible() and pm.toolMode)
    assertEq(pm.outputId:getText(),"keep_draft")
    pm:close()
    ISWorldMap_instance,mapAPI.centerOn,mockActiveMods=oldWM,oldCenter,oldMods
    opts.controls.masterSwitch=oldMaster
    Engine.resetSession()
end)

runTest("33. Compact menu, point-free diagnostics, manager help drag and export locks",function()
    installMemoryBackend()
    memFiles,memStates,mapSymbols={},{},{}
    PackManager.reset()
    Engine.resetSession()
    local old,oldTick,oldTM=ISWorldMap_instance,ISTickBox,getTextManager
    ISTickBox=ISPanel:derive("MenuTick")
    function ISTickBox:addOption(text) self.text=text end
    function ISTickBox:setSelected(_,value) self.value=value end
    getTextManager=function() return {getFontHeight=function() return 16 end,
        MeasureStringX=function(_,font,s) return #s*7 end} end
    local ui=makeMockWorldMap()
    ui.symbolsUI.currentTool=nil
    ISWorldMap_instance=ui
    ui:createChildren()
    local btn=ui._cmlPacksBtn
    local function open(id)
        ui:render()
        btn.onclick(ui)
        local menu=assert(ui._cmlMenu)
        local ctl=assert(menu.controls[id])
        assertTrue(ctl.visible and ctl.enabled,id)
        ctl.onclick(menu,ctl)
        assertFalse(ui._cmlMenu,id)
    end
    local Menu=require("CML_MapMenu")
    local function tools()
        local ids={}
        for _,row in ipairs(Menu.entries(ui)) do
            if row.tab==1 and row.id~="Author" then ids[#ids+1]=row.id end
        end
        return table.concat(ids,",")
    end
    assertEq(tools(),"Packs,Canvas,Area,Personal,PickInspect,Diagnostics,Reload")
    local extend,areas=Menu.extend,CustomMapLabels.startCoverageAreas
    Menu.extend,CustomMapLabels.startCoverageAreas=nil,nil
    assertEq(tools(),"Personal,PickInspect,Diagnostics,Reload")
    btn.onclick(ui)
    assertEq(ui._cmlMenu.controls.PickInspect.title,getText("UI_CML_Menu_PickInspectOnly"))
    assertFalse(ui._cmlMenu.quick.PackLayer or ui._cmlMenu.controls.Pins)
    Menu.close(ui)
    open("PickInspect")
    ui:onMouseDown(12,55)
    ui:onMouseUp(12,55)
    local point=assert(ui._cmlCoverage)
    assertFalse(point.areaButton)
    assertEq(point.wx,mapAPI:uiToWorldX(12,55))
    point:close()
    Menu.extend,CustomMapLabels.startCoverageAreas=extend,areas
    open("Packs")
    local manager=assert(ui._cmlPackManagerWin)
    manager.guideBtn.onclick(manager)
    local desk=assert(ui._cmlDesk)
    assertEq(desk.topic,1)
    do
        local initialMouse=isMouseButtonDown
        isMouseButtonDown=function(i) return i==2 end
        desk.middlePan={x=1,y=2}
        desk:hide();assertFalse(desk.middlePan)
        desk:resume();assertTrue(desk.middleHeld,"restored desk must not inherit the old anchor")
        isMouseButtonDown=initialMouse
    end
    desk:render()
    ui:render()
    function desk:setCapture(on) self.captured=on end
    desk:onMouseDown(10,7)
    ui:onMouseMove(2,1)
    desk:onMouseMove(2,1)
    assertTrue(desk.captured and desk.guideDrag and not desk.drag)
    ui:onKeyPress(Keyboard.KEY_ESCAPE)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertFalse(desk.captured or ui._cmlDesk)
    assertTrue(manager:isVisible())
    manager:close()
    open("Personal")
    assertTrue(ui._cmlDraftWindow.preferencesOnly)
    ui._cmlDraftWindow:close()
    local presses=isMouseButtonDown
    isMouseButtonDown=function(i) return i==2 end
    open("PickInspect")
    assertTrue(ui._cmlAuthorStyle.middleHeld,"point picker consumes a held middle press")
    local prevX,prevY,prevCenter=mapAPI.getCenterWorldX,mapAPI.getCenterWorldY,mapAPI.centerOn
    local held=false
    isMouseButtonDown=function(i) return i==2 and held end
    local moved
    mapAPI.getCenterWorldX=function() return 12345 end
    mapAPI.getCenterWorldY=function() return 12345 end
    mapAPI.centerOn=function(_,x,y) moved=x end
    ui:render()
    mapWheelZoomed=false
    ui:onMouseWheel(-1)
    assertTrue(mapWheelZoomed)
    ui:onMouseDown(45,55)
    ui._mx,ui._my=60,65
    ui:onMouseMove(15,10)
    ui:onMouseUp(60,65)
    assertEq(moved,12195)
    assertFalse(ui._cmlCoverage)
    assertTrue(ui._cmlAuthorStyle.pickOnly)
    held=true
    ui:render()
    ui._mx=80
    ui:render()
    held=false
    ui:render()
    assertEq(moved,12145)
    mapAPI.getCenterWorldX,mapAPI.getCenterWorldY,mapAPI.centerOn=prevX,prevY,prevCenter
    isMouseButtonDown=presses
    ui:onMouseDown(19.99,60)
    ui:onMouseUp(19.99,60)
    local report=assert(ui._cmlCoverage)
    assertEq(report.wx,mapAPI:uiToWorldX(19.99,60),"never round 10199.9 across the cell boundary")
    assertEq(report.wy,9600)
    assertFalse(ui._cmlAuthorStyle)
    report.repick.onclick(report)
    assertFalse(report:isVisible())
    ui:onKeyPress(Keyboard.KEY_ESCAPE)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(report:isVisible() and ui._cmlCoverage==report)
    assertEq(report.wy,9600)
    report.repick.onclick(report)
    ui:onMouseDown(56,87)
    ui:onMouseUp(56,87)
    assertTrue(report:isVisible() and ui._cmlCoverage==report)
    assertEq(report.wx,10560)
    assertEq(report.wy,9870)
    report:close()
    open("PickInspect")
    ui:onRightMouseDown(15,77)
    ui:onRightMouseUp(15,77)
    assertFalse(ui._cmlAuthorStyle or ui._cmlCoverage)
    local Coverage=require("CML_Coverage")
    local inspect=Coverage.inspect
    local prepare,prepared=CustomMapLabels.prepareCoverage,0
    CustomMapLabels.prepareCoverage=function(force)
        assertEq(force,false)
        prepared=prepared+1
        return prepare(force)
    end
    Coverage.inspect=function() error("diagnostics must not inspect a point") end
    function ui:isVisible() return true end
    open("Diagnostics")
    local first=assert(ui._cmlTextDiagnostics)
    assertEq(first.diagTab,"text")
    first.diagTabs.full.onclick(first)
    CustomMapLabels.prepareCoverage=prepare
    assertTrue(prepared>0,"synchronize current save without inspecting map center")
    local diag=assert(ui._cmlCoverage)
    assertTrue(diag.report~=nil and not diag.focus and not diag.pins.enabled)
    function ui:isVisible() return true end
    assertTrue(diag.textDiagnostics.visible)
    diag.textDiagnostics.onclick(diag)
    local textWin=assert(ui._cmlTextDiagnostics)
    assertFalse(ui._cmlCoverage)
    assertTrue(ui:isKeyConsumed(Keyboard.KEY_ESCAPE))
    ui:onKeyPress(Keyboard.KEY_ESCAPE)
    assertTrue(ui._cmlTextDiagnostics==textWin)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(textWin.closed and not ui._cmlTextDiagnostics)
    open("Diagnostics")
    local second=assert(ui._cmlTextDiagnostics)
    second.diagTabs.full.onclick(second)
    diag=assert(ui._cmlCoverage)
    diag:drawLocator()
    diag.switch.onclick(diag)
    assertTrue(ui._cmlAuthorStyle.pickOnly and not diag:isVisible())
    ui:onKeyPress(Keyboard.KEY_ESCAPE)
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertTrue(diag:isVisible() and diag.report and not diag.focus)
    mapAPI.centerOn=function() end
    diag:locate({anchor={x=10560.25,y=9870.5}})
    mapAPI.centerOn=prevCenter
    diag:refresh()
    assertTrue(diag.pins.enabled and diag.repick.visible)
    Coverage.inspect=inspect
    diag.switch.onclick(diag)
    assertEq(diag.wx,10560.25)
    assertEq(diag.wy,9870.5)
    assertFalse(diag.report)
    mapAPI.centerOn=function() end
    diag:locate({anchor={x=215.25,y=123.5}})
    mapAPI.centerOn=prevCenter
    diag.areaButton.onclick(diag)
    assertFalse(SelectionTool.isActive(ui),"a moved locator must be inspected before editing")
    assertEq(diag.wx,215.25)
    assertFalse(diag.areaButton.enabled,"no editable map at this point")
    diag:close()
    open("Area")
    assertTrue(SelectionTool.isActive(ui))
    btn.onclick(ui)
    assertFalse(ui._cmlMenu)
    SelectionTool.stop(ui)
    open("Packs")
    manager=assert(ui._cmlPackManagerWin)
    manager.exportFullMapBtn.onclick(manager)
    assertTrue(SelectionTool.isExportModalOpen(ui))
    btn.onclick(ui)
    assertFalse(ui._cmlMenu)
    ui:close()
    assertFalse(ui._cmlDesk or ui._cmlMenu)
    open("PickInspect")
    ui.symbolsUI.currentTool="AddSymbol"
    ui:render()
    assertFalse(ui._cmlAuthorStyle or ui._cmlCoverage,"yield to a newly selected native map tool")
    open("PickInspect")
    ui:close()
    assertFalse(ui._cmlAuthorStyle or ui._cmlCoverage)
    ISWorldMap_instance,ISTickBox,getTextManager=old,oldTick,oldTM
    Engine.resetSession()
end)

runTest("34. Private creations: exact directory, duplicate names, offline recovery and checked writes",function()
    local oldStore,oldCombo,oldMap,oldMods=getModStorage,ISComboBox,ISWorldMap_instance,mockActiveMods
    local dirs,folders,lots=getLotDirectories,getMapFoldersForMod,listFilesInModDirectory
    local Mine=require("CML_MyLabels")
    local Map=require("CML_MapIndex")
    local V=require("CML_Visibility")
    local saved,store={},{}
    local torn=false
    function store:exists(k) return saved[k]~=nil end
    function store:writer(k)
        assertTrue(k:find("^my_labels_") or k:find("^always_visible_"),"no author or pack writes")
        return {write=function(_,s) saved[k]=torn and "{" or s end,close=function() end}
    end
    function store:reader(k)
        local lines={}
        for line in saved[k]:gmatch("[^\n]+") do lines[#lines+1]=line end
        local i=0
        return {readLine=function() i=i+1;return lines[i] end,close=function() end}
    end
    getModStorage=function()return store end
    local owner="TestCity"
    mockActiveMods={owner}
    getLotDirectories=function() return {"City","Village","Muldraugh, KY"} end
    getMapFoldersForMod=function(id) if id==owner then return {"City","Village"} end end
    listFilesInModDirectory=function(_,path)
        if path:find("City",1,true) then return {"38_38.lotheader","39_39.lotheader"} end
        return {"40_38.lotheader","41_39.lotheader"}
    end
    installAuthorCombo()
    Engine.resetSession()
    local ui=makeMockWorldMap()
    ISWorldMap_instance=ui
    local note=makeSym("text",10025,10025,{user=true,tran="Home"})
    mapSymbols={note}
    assertTrue(Engine.sync(ui))
    local win=DebugTool.openModLabelWorkbench(ui,10025,10025,true)
    win.tabs.mine.onclick(win)
    assertTrue(win.myAdd.visible and win.myAdd.enabled)
    assertFalse(win.sourceCombo.visible)
    local function count(x)
        local n=0
        for _,sym in ipairs(mapSymbols) do
            if sym~=note and sym:getTranslatedText()=="Home" and (not x or sym:getWorldX()==x) then
                n=n+1
                assertFalse(sym:isUserDefined())
                assertTrue(Engine.isExportExcluded(symAPI,sym))
            end
        end
        return n
    end
    local function add(x)
        win.myAdd.onclick(win)
        win.localBoxes.en:setText("Home")
        win.xBox:setText(tostring(x))
        win:render()
        assertTrue(win.myTemplate.visible and win.myMap.visible)
        assertTrue(win.myMap.options[1]:find("City",1,true)~=nil,win.myMap.options[1])
        win.localSaveBtn.onclick(win)
        assertTrue(win.browsing,win.statusMsg)
    end
    add(10025)
    assertEq(#Mine.rows(),1)
    assertEq(Mine.rows()[1].dir,"City")
    assertEq(count(10025),1)
    local first=Mine.rows()[1].id
    local stale=Mine.snapshot()
    add(10035)
    assertEq(#Mine.rows(),2)
    assertEq(count(),2)
    assertFalse(Mine.save(first,nil,stale))
    assertEq(#DebugTool.listMapLabels("mod",10025,10025),0)
    win:toggleHidden()
    assertEq(count(10035),0)
    assertEq(count(10025),1)
    win:toggleHidden()
    win.personalEditBtn.onclick(win)
    win.myTemplate:setSelected(2)
    win.myTemplate.onChange(win,win.myTemplate)
    win.xBox:setText("10050")
    win.localStyleBtn.onclick(win)
    local panel=assert(ui._cmlAuthorStyle)
    assertTrue(Engine.sync(ui))
    assertEq(count(),2,"other label + sample only")
    assertTrue(panel.model:commit({rotation=12}))
    panel:finish(true)
    torn=true
    win.localSaveBtn.onclick(win)
    torn=false
    assertTrue(win.statusIsError and not win.browsing)
    assertTrue(Mine.reload())
    assertEq(count(10035),1)
    win.localSaveBtn.onclick(win)
    assertTrue(win.browsing,win.statusMsg)
    assertEq(count(10050),1)
    assertEq(Mine.rows()[1].type,"POI")
    assertEq(Mine.rows()[1].rawLabel.rotation,12)
    assertEq(Mine.rows()[1].rawLabel.minZoom,13.5)
    win:close()
    mockActiveMods={}
    Map.invalidate(false)
    assertTrue(Engine.sync(ui))
    assertEq(count(),0)
    assertTrue(Mine.rows()[1].paused)
    owner="Different"
    mockActiveMods={owner}
    Map.invalidate(false)
    assertTrue(Engine.sync(ui))
    assertEq(count(),0,"same folder, changed mod")
    owner="TestCity"
    mockActiveMods={owner}
    getLotDirectories=function() return {"Village","Muldraugh, KY"} end
    Map.invalidate(false)
    assertTrue(Engine.sync(ui))
    assertEq(count(),0,"same mod, different directory")
    getLotDirectories=function() return {"City","Village","Muldraugh, KY"} end
    win=DebugTool.openModLabelWorkbench(ui,10025,10025,true)
    win:showList("mine")
    local oldEvents=Events
    local onTick=nil
    Events={OnTickEvenPaused={Add=function(fn) onTick=fn end,Remove=function()onTick=nil end}}
    win.myRefresh.onclick(win)
    assertTrue(win.waitingForMaps and not win.myAdd.enabled)
    for i=1,10 do if onTick then onTick() end end
    win:render()
    assertFalse(win.waitingForMaps)
    assertTrue(win.myAdd.enabled)
    Events=oldEvents
    assertTrue(Engine.sync(ui))
    assertEq(count(),2)
    local jump=mapAPI.transitionTo
    local destination
    mapAPI.transitionTo=function(_,x) destination=x end
    win:jumpToSelected()
    assertEq(destination,10050)
    mapAPI.transitionTo=jump
    win.personalEditBtn.onclick(win)
    win.localResetBtn.onclick(win)
    win.localBoxes.cn:setText("Different")
    assertFalse(win.localResetPending)
    win.localResetBtn.onclick(win)
    win:handleEscape()
    assertEq(count(),2)
    win.localResetBtn.onclick(win)
    win.localResetBtn.onclick(win)
    assertEq(count(),1)
    assertEq(Mine.rows()[1].id,first)
    win.myAdd.onclick(win)
    win.localBoxes.cn:setText("Base")
    win.xBox:setText("500")
    for i,v in ipairs(win.myChoices) do
        if v.dir=="Muldraugh, KY" then win.myMap:setSelected(i+1) end
    end
    win.localSaveBtn.onclick(win)
    assertEq(Mine.rows()[1].modId,"")
    assertTrue(mapSymbols[1]==note and note:isUserDefined())
    win.labelList.selected=2
    owner="AnotherCity"
    mockActiveMods={owner}
    Map.invalidate(false)
    win.personalEditBtn.onclick(win)
    assertEq(win.myChoices[win.myMap.selected-1].modId,"TestCity","retain exact inactive binding")
    win.localSaveBtn.onclick(win)
    assertTrue(win.browsing)
    win.myAdd.onclick(win)
    win.localBoxes.en:setText("Changed")
    win:render()
    owner="TestCity"
    mockActiveMods={owner}
    Map.invalidate(false)
    win.localSaveBtn.onclick(win)
    assertTrue(not win.browsing and win.statusIsError,"changed automatic map needs review")
    win:handleEscape()
    assertTrue(not win.browsing and win.statusIsError)
    win:handleEscape()
    local good=saved
    saved={["my_labels_0.json"]="{",["my_labels_1.json"]="{"}
    win.myRefresh.onclick(win)
    assertTrue(Mine.readFailed() and not win.myAdd.enabled and not win.personalEditBtn.enabled)
    assertEq(saved["my_labels_1.json"],"{")
    saved=good
    win.myRefresh.onclick(win)
    assertTrue(not Mine.readFailed() and win.myAdd.enabled)
    assertEq(#Mine.rows(),2)
    win:close()
    getModStorage,ISComboBox,ISWorldMap_instance,mockActiveMods=oldStore,oldCombo,oldMap,oldMods
    getLotDirectories,getMapFoldersForMod,listFilesInModDirectory=dirs,folders,lots
    Engine.resetSession()
    mapSymbols={}
end)

runTest("35. Selection island: adaptive icons, fallback, visibility, registered commands",function()
    local Theme=require("CML_Theme")
    local prefs=Theme.getPreferences()
    local oldTexture,oldDraw,oldTM=getTexture,ISButton.drawTextureScaled,getTextManager
    local requests,icons,missing,measure=0,0,false,0
    getTextManager=function() return {
        getFontHeight=function() return 28 end,
        MeasureStringX=function(_,_,text) measure=measure+1;return #text*15 end} end
    getTexture=function(path)
        requests=requests+1
        if missing or path:find("pencil.png",1,true) then return nil end
        return {isReady=function() return true end}
    end
    ISButton.drawTextureScaled=function(self,tex,x,y,w,h,a,r,g,b)
        assertEq(w,32,"large icon")
        assertEq(r,self.textColor.r,"tint follows role")
        icons=icons+1
    end
    local ui=makeMockWorldMap()
    ui.width,ui.height=800,600
    ui:createChildren()
    assertTrue(Theme.setPreferences({uiMode="modern"}))
    assertTrue(SelectionTool.start(ui))
    local s=ui._cmlSelectionSession
    local tb=s.toolbar
    local function bounds()
        assertEq(tb.x,math.floor((ui.width-tb.width)/2),"centered island")
        assertTrue(tb.x>=12 and tb.y==12 and tb.height<ui.height,"island fits map")
        for i,a in ipairs(tb.buttons) do
            assertTrue(a.x>=0 and a.x+a.width<=tb.width and a.y+a.height<=tb.metrics.statusY)
            assertTrue(a.tooltip and a.tooltip~="","hover help")
            for j=i+1,#tb.buttons do
                local b=tb.buttons[j]
                assertFalse(a.x<b.x+b.width and b.x<a.x+a.width and a.y<b.y+b.height and b.y<a.y+a.height,"overlap")
            end
        end
    end
    bounds()
assertEq(#tb.buttons,CustomMapLabels and CustomMapLabels.openCanvasShare and 13 or 9,"includes source chips, canvas outline, and native import")
    assertTrue(tb.rectBtn.activeTool and tb.rectBtn.title=="","rect icon selected")
    assertEq(tb.penBtn.title,"Pen","missing icon uses text")
    tb.rectBtn:render()
    assertEq(icons,1)
    local before=measure
    for i=1,15 do tb:syncButtons() end
    assertEq(measure,before,"stable layout keeps cached widths")
    tb.penBtn.onclick(tb)
    assertTrue(tb.penBtn.activeTool and not tb.rectBtn.activeTool)
    s.penVertices={{x=1,y=2}}
    tb:setVisible(false)
    tb.exitBtn.onclick(tb)
    assertTrue(s.active and #s.penVertices==1,"hidden click preserves draft")
    ui.width=510
    tb:setVisible(true)
    SelectionTool.render(ui)
    bounds()
    assertTrue(tb.penBtn.activeTool and #s.penVertices==1,"resumed after resize")
    local oldMouse,hovering,pressed=isMouseButtonDown,true,false
    function tb:isMouseOver() return hovering end
    isMouseButtonDown=function(i) return i==0 and pressed end
    local oldMetrics,undoY=tb.metrics,tb.undoBtn.y
    missing=true
    tb.rectBtn:render()
    tb:syncButtons()
    assertTrue(tb.metrics==oldMetrics and tb.undoBtn.y==undoY,"lost icon moved hovered buttons")
    assertTrue(tb.rectBtn.title~="" and #tb.rectBtn.title*15+10<=tb.rectBtn.width,"visible fallback in icon slot")
    hovering,pressed=false,true
    s.mode="rect"
    tb.rectBtn:render();tb:syncButtons()
    assertTrue(tb.metrics==oldMetrics and tb.rectBtn.title~="","lost icon moved pressed buttons")
    pressed=false;s.mode="pen";s.dragOwner="rect";tb:syncButtons()
    assertTrue(tb.metrics==oldMetrics,"lost icon moved buttons during map drag")
    s.dragOwner=nil;tb:syncButtons()
    assertTrue(tb.metrics~=oldMetrics and tb.undoBtn.y>undoY,"idle relayout after icon loss")
    isMouseButtonDown=oldMouse
    assertEq(tb.rectBtn.title,"Rect","vanished icon relayout")
    local count=requests
    assertTrue(Theme.setPreferences({uiMode="classic"}))
    tb:syncButtons()
    tb:prerender()
    for _,b in ipairs(tb.buttons) do b:prerender();b:render() end
    assertEq(requests,count,"classic never requests textures")
    assertEq(tb.penBtn.title,"* Pen","classic active marker")
    bounds()
    SelectionTool.stop(ui)
    local calls=0
    local function action(owner,session) assertEq(owner,ui);calls=calls+1 end
    assertFalse(SelectionTool.registerToolSlot("empty",{mode="selection",key="test"}))
    assertTrue(SelectionTool.registerToolSlot("board",{mode="board",key="test",action=action}))
    assertEq(#SelectionTool.toolSlotsFor("board",ui,{}),1,"independent owner")
    assertTrue(SelectionTool.registerToolSlot("off",{mode="selection",key="test",action=action,available=function() return false end}))
    assertTrue(SelectionTool.registerToolSlot("test",{mode="selection",key="test",action=action,selected=function() return calls>0 end}))
    assertFalse(SelectionTool.registerToolSlot("test",{mode="selection",key="test",action=action}))
    assertTrue(SelectionTool.start(ui))
    tb=ui._cmlSelectionSession.toolbar
    assertEq(#tb.buttons,(CustomMapLabels and CustomMapLabels.openCanvasShare) and 14 or 10,"only registered available commands")
    assertTrue(tb.toolSlots.test~=nil and not tb.toolSlots.off and not tb.toolSlots.board)
    tb.toolSlots.test.onclick(tb)
    tb:syncButtons()
    assertTrue(tb.toolSlots.test.activeTool and calls==1,"slot feedback")
    SelectionTool.stop(ui)
    -- In B42 the six installed icons can all be queued on the first open.
    local pause,clock,mouse=isGamePaused,mockClockMs,isMouseButtonDown
    local assets=require("CML_ThemeAssets")
    local util=require("CML_Packs_UIUtil")
    assets.invalidate()
    local ready,hover,down=false,false,false
    local tex={isReady=function() return ready end,getWidth=function() return 32 end}
    getTexture=function(path)
        requests=requests+1
        if not path:find("pencil.png",1,true) then return tex end
    end
    local height=34
    getTextManager=function() return {
        getFontHeight=function() return height end,
        MeasureStringX=function(_,_,text) measure=measure+1;return #text*15 end} end
    isGamePaused=function() return true end
    isMouseButtonDown=function(i) return i==0 and down end
    ui.width,ui.height=800,600
    assertTrue(Theme.setPreferences({uiMode="modern"}))
    assertTrue(SelectionTool.start(ui))
    s=ui._cmlSelectionSession
    tb=s.toolbar
    function tb:isMouseOver() return hover end
    local function safe()
        tb:syncButtons();tb:render();bounds()
        local top,bottom,half=util.pauseBand(ui,height)
        if top then
            for _,b in ipairs(tb.buttons) do
                local y=tb.y+b.y
                local x=tb.x+b.x
                assertTrue(y>=bottom or y+b.height<=top or x+b.width<=ui.width/2-half
                    or x>=ui.width/2+half,"button covered by pause toast")
            end
            local endY=tb.y+tb.height-tb.metrics.padX
            assertTrue(endY<=top or endY-tb.hintLayout.height>=bottom,"status covered by pause toast")
        end
    end
    safe()
    assertTrue(tb.rectBtn.title~="" and tb.metrics.retryAt~=nil)
    local pending=tb.metrics
    local seen=requests
    mockClockMs=clock+249;ready=true;tb:syncButtons()
    assertTrue(requests==seen and tb.metrics==pending)
    mockClockMs=clock+250;hover=true;tb:syncButtons()
    mockClockMs=clock+500;hover=false;down=true;tb:syncButtons()
    mockClockMs=clock+750;down=false;s.dragOwner="rect";tb:syncButtons()
    assertTrue(requests==seen and tb.metrics==pending,"no movement during interaction")
    s.dragOwner=nil;mockClockMs=clock+1000;safe()
    assertTrue(tb.rectBtn.title=="" and tb.penBtn.title~="" and tb.metrics~=pending,"loaded icons without reopening")
    local stable=tb.metrics
    for i=1,5 do mockClockMs=mockClockMs+4000;tb:syncButtons() end
    assertTrue(tb.metrics.retryAt==nil and tb.metrics==stable,"bounded retries for missing asset")
    seen=requests
    mockClockMs=mockClockMs+5000;tb:syncButtons()
    assertEq(requests,seen,"no requests after retry window")
    ui.height=900;safe()
    assertTrue(tb.metrics~=stable,"height-only resize")
    height=28;ui.height=600;safe()
    isGamePaused=function() return false end
    safe();assertEq(tb.metrics.pauseTop,nil)
    hover=true;ready=false
    tb.rectBtn:render()
    ui.width=720;safe()
    assertTrue(tb.metrics.mapWidth==720 and tb.rectBtn.title=="Rect","real resize takes priority over icon loss")
    SelectionTool.stop(ui)
    isGamePaused,mockClockMs,isMouseButtonDown=pause,clock,mouse
    assets.invalidate()
    getTexture,ISButton.drawTextureScaled,getTextManager=oldTexture,oldDraw,oldTM
    assertTrue(Theme.setPreferences(prefs))
end)

runTest("36. Canvas menu, native tools, event ownership and teardown order",function()
    local oldTick=ISTickBox
    ISTickBox=ISPanel:derive("CanvasMenuTick")
    function ISTickBox:addOption(text) self.text=text end
    function ISTickBox:setSelected(_,value) self.value=value end
    local Runtime=require("CML_CanvasRuntime")
    local old={}
    for k,v in pairs(Runtime) do old[k]=v end
    local ui=makeMockWorldMap()
    local editing,fail=false,true
    local calls,order={},{}
    local function hit(name)
        calls[name]=(calls[name] or 0)+1
        return editing
    end
    Runtime.isEditing=function() return editing end
    Runtime.canUserClose=function(owner) assertEq(owner,ui);return not editing end
    Runtime.open=function(owner)
        assertEq(owner,ui)
        if fail then return false,"UI_CML_Canvas_Unavailable" end
        editing=true
        return true
    end
    Runtime.render=function() hit("render") end
    Runtime.consumesKey=function() return editing end
    Runtime.key=function(_,key,release)
        if not editing then return false end
        if key==Keyboard.KEY_ESCAPE and not release then editing=false end
        return true
    end
    Runtime.down=function(_,x,y,outside) return hit(outside and "downOut" or "down") end
    Runtime.move=function(_,x,y,outside)
        assertEq(x,ui._mx) assertEq(y,ui._my)
        return hit(outside and "moveOut" or "move")
    end
    Runtime.up=function(_,x,y,outside) return hit(outside and "upOut" or "up") end
    Runtime.wheel=function() return hit("wheel") end
    Runtime.right=function() return hit("right") end
    local restore
    Runtime.openShare=function(owner,opts)
        assertEq(owner,ui)
        editing,restore=true,opts.onClose
        return true
    end
    Runtime.copySelection=function(owner,region) assertEq(owner,ui) return region.ok end
    Runtime.close=function(owner,force)
        assertEq(owner,ui) assertTrue(force)
        order[#order+1]="canvas"
        editing=false
        if restore then local fn=restore restore=nil fn() end
    end
    local closeSelection=SelectionTool.closeForWorldMap
    SelectionTool.closeForWorldMap=function(owner)
        order[#order+1]="selection"
        closeSelection(owner)
    end
    local native=ISWorldMapSymbols
    ISWorldMapSymbols={setCurrentTool=function(self,tool) self.currentTool=tool end}
    PacksBootstrap.installHooks()
    PacksBootstrap.installHooks()
    ui.symbolsUI.mapUI=ui
    ui.symbolsUI.setCurrentTool=ISWorldMapSymbols.setCurrentTool
    ui:createChildren()
    ui:prerender()
    assertEq(calls.render,1,"canvas precedes child panels")
    ui:render()
    assertEq(calls.render,1,"browse draws once")
    ui:onMouseMoveOutside(7,9)
    assertEq(calls.moveOut,1) assertFalse(calls.move,"outside is delegated once")
    ui._cmlPacksBtn.onclick(ui)
    local menu=assert(ui._cmlMenu)
    local ctl=assert(menu.controls.Canvas)
    local field={focused=true}
    function field:isFocused() return self.focused end
    function field:unfocus() self.focused=false end
    ui.stashMapUI={visible=true}
    function ui:closeStashMap() self.stashMapUI.visible=false end
    ui.optionsUI={visible=true,doubleBoxes={[4]=field}}
    function ui.optionsUI:isVisible() return self.visible end
    function ui.optionsUI:setVisible(v) self.visible=v end
    ctl.onclick(menu,ctl)
    assertEq(ctl.tooltip,getText("UI_CML_Canvas_Unavailable"))
    assertTrue(ui.symbolsUI.currentTool and ui._cmlMenu)
    assertTrue(ui.stashMapUI.visible and ui.optionsUI.visible and field.focused)
    fail=false
    local pending={modal={}}
    ui.symbolsUI.currentTool=pending
    assertFalse(CustomMapLabels.openCanvas(ui))
    assertFalse(CustomMapLabels.openCanvasShare(ui,{}))
    assertFalse(CustomMapLabels.copySelectionToCanvas(ui,{ok=true}))
    assertEq(ui.symbolsUI.currentTool,pending)
    assertFalse(editing)
    assertTrue(ui.stashMapUI.visible and ui.optionsUI.visible and field.focused)
    pending.modal=nil
    ctl.onclick(menu,ctl)
    assertTrue(CustomMapLabels.isCanvasEditing(ui))
    assertFalse(ui.stashMapUI.visible or ui.optionsUI.visible or field.focused)
    assertFalse(ui._cmlMenu or ui.symbolsUI.currentTool)
    local priorJoypad=Joypad
    Joypad={BButton=1}
    ui.joyfocus={}
    ui.stashMapUI.visible=true
    assertEq(ui:onJoypadDown(1,{}),"stash")
    assertFalse(ui.stashMapUI.visible)
    assertFalse(ui:onJoypadDown(1,{}))
    assertTrue(editing and #order==0)
    local data,extra=ui:onJoypadDown(2,"other",17)
    assertEq(data,"other");assertEq(extra,17);assertEq(ui.joyCalls,3)
    ui.joyfocus=nil
    Joypad=priorJoypad
    ui.symbolsUI:setCurrentTool("AddSymbol")
    assertFalse(ui.symbolsUI.currentTool)
    assertFalse(PackManagerUI.open(ui) or SelectionTool.start(ui))
    assertTrue(CustomMapLabels.authorStyleBusy(ui))
    ui:prerender()
    ui:render()
    assertEq(calls.render,2,"editing draws once per frame")
    assertFalse(ui._cmlPacksBtn.enabled or #ui._cmlQuickPinRects>0)
    mapPanDragged,mapWheelZoomed,mapClosedByEsc=false,false,false
    ui._mx,ui._my=40,60
    ui:onMouseDown(40,60) ui:onMouseMove(1,3) ui:onMouseUp(40,60)
    ui:onMouseDownOutside(-2,4) ui:onMouseMoveOutside(-2,4) ui:onMouseUpOutside(-2,4)
    ui:onRightMouseDown(0,0) ui:onRightMouseUp(0,0) ui:onMouseWheel(-1)
    assertFalse(mapPanDragged or mapWheelZoomed)
    for _,k in ipairs({"down","move","up","downOut","upOut","wheel"}) do assertEq(calls[k],1,k) end
    assertEq(calls.moveOut,2) assertEq(calls.right,2)
    assertTrue(ui:isKeyConsumed(Keyboard.KEY_ESCAPE))
    ui:onKeyPress(Keyboard.KEY_ESCAPE)
    assertTrue(ui:isKeyConsumed(Keyboard.KEY_ESCAPE))
    ui:onKeyRelease(Keyboard.KEY_ESCAPE)
    assertFalse(editing or mapClosedByEsc)
    ui.symbolsUI:setCurrentTool("AddSymbol")
    assertEq(ui.symbolsUI.currentTool,"AddSymbol")
    assertTrue(CustomMapLabels.copySelectionToCanvas(ui,{ok=true}))
    local function restored() order[#order+1]="restore" end
    assertTrue(CustomMapLabels.openCanvasShare(ui,{onClose=restored}))
    ui:setVisible(false)
    assertEq(table.concat(order,","),"canvas,restore,selection")
    ui:setVisible(true)
    order={}
    assertTrue(CustomMapLabels.openCanvasShare(ui,{onClose=restored}))
    ui:close()
    assertEq(table.concat(order,","),"canvas,restore,selection")
    SelectionTool.closeForWorldMap=closeSelection
    ISTickBox=oldTick
    ISWorldMapSymbols=native
    for k,v in pairs(old) do Runtime[k]=v end
end)

runTest("37. Canvas between world map prerender and children, with optional original",function()
    local Runtime=require("CML_CanvasRuntime")
    local saved,installed,draw,pins=ISWorldMap,CustomMapLabels._packsHooksInstalled,Runtime.render,PackManagerUI.renderQuickPins
    for _,withOriginal in ipairs({true,false}) do
        local order={}
        local function mark(k) order[#order+1]=k end
        ISWorldMap={render=function() mark("render") return "post" end}
        if withOriginal then
            function ISWorldMap:prerender(a,b)
                assertEq(a,"arg") assertEq(b,2)
                mark("pre")
                return false,nil,"tail"
            end
        end
        local ui=makeMockWorldMap()
        Runtime.render=function(owner) assertEq(owner,ui) mark("canvas") end
        PackManagerUI.renderQuickPins=function() mark("pins") end
        CustomMapLabels._packsHooksInstalled=false
        assertTrue(PacksBootstrap.installHooks())
        local hook=ISWorldMap.prerender
        assertTrue(PacksBootstrap.installHooks())
        assertEq(ISWorldMap.prerender,hook)
        for frame=1,2 do
            order={}
            local a,b,c=ui:prerender("arg",2)
            if withOriginal then assertEq(a,false) assertEq(b,nil) assertEq(c,"tail")
            else assertEq(a,nil) end
            mark("children")
            assertEq(ui:render(),"post")
            assertEq(table.concat(order,","),(withOriginal and "pre," or "").."canvas,children,render,pins")
        end
    end
    ISWorldMap,CustomMapLabels._packsHooksInstalled,Runtime.render,PackManagerUI.renderQuickPins=saved,installed,draw,pins
end)

Storage.resetBackend()
PackManager.reset()
print("ALL " .. tostring(passed) .. " P3 RUNTIME TESTS PASSED!")
