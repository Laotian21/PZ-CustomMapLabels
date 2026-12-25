-- End-to-end test for P3.25b isolated pack canvas, restricted toolbar,
-- inspector wiring, undo/redo, personal-note isolation, and modal/recovery locks.
if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;" .. package.path
end

UIFont = { Small = "Small", Medium = "Medium" }
Keyboard = { KEY_ESCAPE = 1 }
function getText(key) return key end

local function noop() end
local function widget(x, y, w, h)
    local o = { x = x, y = y, width = w, height = h, visible = true, initialise = noop, instantiate = noop }
    function o:getX() return self.x end
    function o:getY() return self.y end
    function o:getWidth() return self.width end
    function o:getHeight() return self.height end
    function o:getBottom() return self.y + self.height end
    function o:setX(v) self.x = v end
    function o:setY(v) self.y = v end
    function o:setWidth(v) self.width = v end
    function o:setHeight(v) self.height = v end
    function o:setVisible(v) self.visible = v end
    function o:isVisible() return self.visible ~= false end
    function o:bringToTop() end
    return o
end

ISPanel = {}
function ISPanel:new(x, y, w, h)
    local p = widget(x, y, w, h)
    p.children = {}
    p.drawText, p.drawRect, p.drawRectBorder, p.drawLine = noop, noop, noop, noop
    function p:addChild(c) self.children[c] = true end
    function p:removeChild(c) self.children[c] = nil end
    function p:render() end
    function p:prerender() end
    return p
end
function ISPanel:derive()
    local cls = {}
    setmetatable(cls, { __index = ISPanel })
    return cls
end
function ISPanel:render() end
function ISPanel:prerender() end

ISButton = {}
function ISButton:new(x, y, w, h, title, target, fn)
    local b = widget(x, y, w, h)
    b.title = title
    b.enable = true
    b.enabled = true
    function b:setEnable(v) self.enable = v; self.enabled = v end
    function b:setTitle(v) self.title = v end
    function b:click() if fn then fn(target, self) end end
    return b
end

ISTextEntryBox = {}
function ISTextEntryBox:new(text, x, y, w, h)
    local b = widget(x, y, w, h)
    b.value = text
    function b:setText(v) self.value = v end
    function b:getInternalText() return self.value end
    function b:setEditable(v) self.editable = v end
    function b:unfocus() self.focused = false end
    return b
end

local function makeSym(kind, textOrId, x, y, userDefined)
    local s = {
        _kind = kind, _text = kind == "text" and textOrId or nil, _symId = kind == "texture" and textOrId or nil,
        _x = x, _y = y, _r = 1, _g = 0.2, _b = 0.2, _a = 1, _scale = 1, _rot = 0,
        _ax = 0.5, _ay = 0.5, _mp = false, _az = true, _minZ = 0, _maxZ = 24,
        _user = userDefined == true, _shared = false, _layer = "text-note",
    }
    function s:isText() return self._kind == "text" end
    function s:isTexture() return self._kind == "texture" end
    function s:getTranslatedText() return self._text end
    function s:setTranslatedText(v) self._text = v end
    function s:getUntranslatedText() return nil end
    function s:getSymbolID() return self._symId end
    function s:getLayerID() return self._layer end
    function s:getWorldX() return self._x end
    function s:getWorldY() return self._y end
    function s:setPosition(nx, ny) self._x, self._y = nx, ny end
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
    function s:isUserDefined() return self._user end
    function s:setUserDefined(v) self._user = v == true end
    function s:isShared() return self._shared end
    function s:isPrivate() return false end
    return s
end

function isClient() return false end

local symbols = {}
local personalSym = makeSym("text", "My Personal Note", 100, 100, true)
local draftText = makeSym("text", "Warehouse", 200, 200, true)
local draftIcon = makeSym("texture", "Medical", 260, 240, true)
symbols[1] = personalSym
symbols[2] = draftText
symbols[3] = draftIcon

local symAPI = {}
function symAPI:getSymbolCount() return #symbols end
function symAPI:getSymbolByIndex(idx) return symbols[idx + 1] end
function symAPI:removeSymbolByIndex(idx) table.remove(symbols, idx + 1) end
function symAPI:addTranslatedText(text, layer, x, y)
    local s = makeSym("text", text, x, y, true)
    s._layer = layer or "text-note"
    symbols[#symbols + 1] = s
    return s
end
function symAPI:addTexture(symId, x, y)
    local s = makeSym("texture", symId, x, y, true)
    symbols[#symbols + 1] = s
    return s
end

local draftRefs = { [draftText] = true, [draftIcon] = true }
local activeLock = {
    phase = "EDITING",
    needsRecovery = false,
    editBounds = { x1 = 50, y1 = 50, x2 = 400, y2 = 400 },
    baselineSymbols = {},
}
local bannerSyncs = 0
local fakeEditor = {
    getActiveLock = function() return activeLock end,
    getActiveDraftRefs = function(api)
        if api ~= symAPI then return nil end
        local out = {}
        for k, v in pairs(draftRefs) do if v then out[k] = true end end
        return out
    end,
    registerDraftRef = function(api, sym)
        if api == symAPI and sym ~= personalSym then draftRefs[sym] = true; return true end
        return false
    end,
    unregisterDraftRef = function(api, sym)
        if api == symAPI then draftRefs[sym] = nil; return true end
        return false
    end,
    buildSnapshotKey = function(s)
        return tostring(s.kind) .. ":" .. tostring(s.text or s.symbolId) .. ":" .. tostring(s.x) .. ":" .. tostring(s.y)
    end,
    syncBanner = function() bannerSyncs = bannerSyncs + 1 end,
}

local ui = ISPanel:new(0, 0, 1280, 760)
ui.javaObject = {
    getAPIv3 = function()
        return { getSymbolsAPIv2 = function() return symAPI end }
    end,
}
ui.mapAPI = {
    getSymbolsAPI = function() return symAPI end,
    uiToWorldX = function(_, x, y) return x end,
    uiToWorldY = function(_, x, y) return y end,
    worldToUIX = function(_, x, y) return x end,
    worldToUIY = function(_, x, y) return y end,
}
ui._cmlEditBanner = widget(80, 10, 1000, 44)

local PackCanvas = require("CML_PackCanvas")
local Props = require("CML_CanvasProperties")

local st = assert(PackCanvas.open(ui, fakeEditor))
assert(#st.entries == 2, "must own only the 2 draft symbols, never personal note")
for _, e in ipairs(st.entries) do
    assert(e.sym ~= personalSym, "personal note must never enter draft entries")
end
assert(ui._cmlPackCanvasToolbar ~= nil, "restricted toolbar opens with pack canvas")
local bar = ui._cmlPackCanvasToolbar
assert(bar._packButtons.line.enabled == false and bar._packButtons.shape.enabled == false and bar._packButtons.pencil.enabled == false)

-- Clicking personal note must NOT select or consume (pan remains available)
assert(PackCanvas.down(ui, 100, 100, false) == false)
assert(st.selected == nil)

-- Outside clicks (e.g. from child panels) must be ignored completely
assert(PackCanvas.down(ui, 200, 200, true) == false)
assert(st.selected == nil)

-- Select & drag draft text symbol, then undo & redo
assert(PackCanvas.down(ui, 200, 200, false) == true)
assert(st.selected and st.selected.sym == draftText)
assert(PackCanvas.move(ui, 215, 225, false) == true)
assert(PackCanvas.up(ui, 215, 225, false) == true)
assert(draftText:getWorldX() == 215 and draftText:getWorldY() == 225)
assert(#st.entries == 2, "moving symbol must retain ownership")
assert(st:action("undo") == true)
assert(draftText:getWorldX() == 200 and draftText:getWorldY() == 200)
assert(st:action("redo") == true)
assert(draftText:getWorldX() == 215 and draftText:getWorldY() == 225)

-- Open real restricted inspector via action("inspect") and edit text + scale
assert(st:action("inspect") == true)
assert(Props.packIsOpen(ui) == true)
local insp = ui._cmlPackProps
insp.boxes.text:setText("Main Depot")
insp.boxes.scale:setText("1.5")
assert(Props.flushPack(ui) == true)
assert(draftText:getTranslatedText() == "Main Depot" and draftText:getScale() == 1.5)
assert(st:action("undo") == true)
assert(draftText:getTranslatedText() == "Warehouse" and draftText:getScale() == 1)

-- Soft-delete and restore while preserving entry & inspector binding
assert(st:action("delete") == true)
assert(st.selected.deleted == true and draftRefs[draftText] == nil)
assert(st:action("delete") == true)
assert(st.selected.deleted == false and st.selected.sym ~= nil and draftRefs[st.selected.sym] == true)

-- Add new standard text and icon, verify draftRef registration & undo
assert(st:action("text") == true)
assert(PackCanvas.down(ui, 310, 320, false) == true)
assert(#st.entries == 3 and st.selected.snap.kind == "text")
assert(draftRefs[st.selected.sym] == true)
assert(st:action("undo") == true)
assert(#st.entries == 2)

-- Unsupported tools stay blocked with unified reason
assert(st:setTool("line") == false and st.statusKey == "UI_CML_Pack_UnsupportedReason")
assert(st:setTool("shape") == false and st:setTool("pencil") == false)

-- Recovery lock blocks editing immediately
activeLock.phase = "SAVE_CLEANUP_PENDING"
assert(st:canEdit() == false)
assert(st:action("text") == false)
activeLock.phase = "EDITING"
assert(st:canEdit() == true)

-- Modal diff review blocks edits and Escape closes cleanly
ui._cmlPackDiffReview = { dummy = true }
assert(st:canEdit() == false)
assert(PackCanvas.consumesEscape(ui) == true)
ui._cmlPackDiffReview = nil

-- Escape closes inspector first
st.selected = st.entries[1]
assert(st:action("inspect") == true)
assert(Props.packIsOpen(ui) == true)
assert(PackCanvas.key(ui, 1, true) == true)
assert(Props.packIsOpen(ui) == false)

-- Personal note untouched throughout entire lifecycle
assert(symbols[1] == personalSym and personalSym:getTranslatedText() == "My Personal Note")

PackCanvas.close(ui)
assert(ui._cmlPackCanvas == nil and ui._cmlPackCanvasToolbar == nil and ui._cmlPackProps == nil)
print("P3.25b end-to-end PackCanvas + Toolbar + Inspector PASS")
