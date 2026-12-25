-- Regression tests for:
--   1. B42 WorldMapTextureSymbol lacking getLayerID() (zero nil-method calls / zero throws)
--   2. Reversible deduplication of overlapping map_symbols.bin userDefined=true notes & icons
--   3. Reversible hiding of MapIndex-covered pack duplicates (hideCovered=true) while preserving distinct personal notes
--   4. Full restoration on pack disable, hideCovered toggle, vanilla tool edit, and classic theme mode
-- Pure ASCII source code.

if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;"
        .. "src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"
        .. package.path
end

UIFont = { Medium = "Medium", Small = "Small", SdfBold = "SDF" }
getText = function(k) return k end
getTextOrNull = function() return nil end
isClient = function() return false end

local missingMethodHits = {}

local function makeSymbol(kind, opts)
    local s = {
        _kind = kind,
        _x = opts.x or 0,
        _y = opts.y or 0,
        _r = opts.r or 0.1,
        _g = opts.g or 0.2,
        _b = opts.b or 0.3,
        _a = opts.a or 1.0,
        _scale = opts.scale or 1.0,
        _rot = opts.rotation or 0.0,
        _ax = opts.anchorX or 0.5,
        _ay = opts.anchorY or 0.5,
        _mp = opts.matchPerspective == true,
        _az = opts.applyZoom ~= false,
        _minZ = opts.minZoom or 0.0,
        _maxZ = opts.maxZoom or 24.0,
        _user = opts.userDefined == true,
        _shared = opts.shared == true,
        _visible = opts.visible ~= false,
        _hasColor = opts.hasColor ~= false,
        _text = opts.text,
        _untran = opts.untranslated,
        _layer = opts.layerID or "text-note",
        _symbolId = opts.symbolId,
    }
    function s:isText() return self._kind == "text" end
    function s:isTexture() return self._kind == "texture" end
    function s:isUserDefined() return self._user end
    function s:setUserDefined(v) self._user = v == true end
    function s:isShared() return self._shared end
    function s:isVisible() return self._visible end
    function s:setVisible(v) self._visible = v == true end
    function s:getWorldX() return self._x end
    function s:getWorldY() return self._y end
    function s:setPosition(x, y) self._x, self._y = x, y end
    function s:getRed() return self._r end
    function s:getGreen() return self._g end
    function s:getBlue() return self._b end
    function s:getAlpha() return self._a end
    function s:setRGBA(r, g, b, a) self._r, self._g, self._b, self._a = r, g, b, a end
    function s:hasCustomColor() return self._hasColor end
    function s:getScale() return self._scale end
    function s:setScale(v) self._scale = v end
    function s:getRotation() return self._rot end
    function s:setRotation(v) self._rot = v end
    function s:getAnchorX() return self._ax end
    function s:getAnchorY() return self._ay end
    function s:setAnchor(x, y) self._ax, self._ay = x, y end
    function s:isMatchPerspective() return self._mp end
    function s:setMatchPerspective(v) self._mp = v == true end
    function s:isApplyZoom() return self._az end
    function s:setApplyZoom(v) self._az = v == true end
    function s:getMinZoom() return self._minZ end
    function s:setMinZoom(v) self._minZ = v end
    function s:getMaxZoom() return self._maxZ end
    function s:setMaxZoom(v) self._maxZ = v end
    if kind == "text" then
        function s:getTranslatedText() return self._text end
        function s:getUntranslatedText() return self._untran end
        function s:setTranslatedText(v) self._text = v; self._untran = nil end
        function s:setUntranslatedText(v) self._untran = v end
        function s:getLayerID() return self._layer end
        function s:setLayerID(v) self._layer = v end
    else
        -- Real B42 WorldMapTextureSymbol has getSymbolID(), NO getLayerID()!
        function s:getSymbolID() return self._symbolId end
    end
    setmetatable(s, {
        __index = function(_, k)
            if k == "getLayerID" and kind == "texture" then
                missingMethodHits[#missingMethodHits + 1] = "texture." .. tostring(k)
            end
            return nil
        end,
    })
    return s
end

-- Mock MapSymbolDefinitions
MapSymbolDefinitions = {
    getInstance = function()
        return {
            getSymbolById = function(_, id)
                if id == "KnifeFork" or id == "Flower" or id == "Lock" then
                    return { id = id }
                end
                return nil
            end,
        }
    end,
}

-- Mock ModStorage in memory
local storageFiles = {}
getModStorage = function()
    return {
        exists = function(_, p) return storageFiles[p] ~= nil end,
        reader = function(_, p)
            if not storageFiles[p] then return nil end
            local lines = {}
            for line in (storageFiles[p] .. "\n"):gmatch("(.-)\n") do
                lines[#lines + 1] = line
            end
            local idx = 0
            return {
                readLine = function()
                    idx = idx + 1
                    if idx > #lines or (idx == #lines and lines[idx] == "") then return nil end
                    return lines[idx]
                end,
                close = function() return true end,
            }
        end,
        writer = function(_, p)
            local buf = {}
            return {
                write = function(_, s) buf[#buf + 1] = tostring(s); return true end,
                close = function() storageFiles[p] = table.concat(buf); return true end,
            }
        end,
    }
end

-- Mock map lot APIs so MapIndex marks cell (34, 33) / lot (40, 39) covered by RaccoonCity!
getLotDirectories = function() return { "RaccoonCity", "Muldraugh, KY" } end
getActivatedMods = function() return { "RaccoonCityB42" } end
getMapFoldersForMod = function(id)
    if id == "RaccoonCityB42" then return { "RaccoonCity" } end
    return {}
end
listFilesInModDirectory = function(id, dir)
    if id == "RaccoonCityB42" and dir == "media/maps/RaccoonCity" then
        return {
            "38_38.lotheader", "38_39.lotheader", "38_40.lotheader", "38_41.lotheader",
            "39_38.lotheader", "39_39.lotheader", "39_40.lotheader", "39_41.lotheader",
            "40_38.lotheader", "40_39.lotheader", "40_40.lotheader", "40_41.lotheader",
        }
    end
    return {}
end

-- Mock layer & map API
local layer = {
    getFillStops = function() return 1 end,
    getFillZoom = function() return 0 end,
    getFillRed = function() return 40 end,
    getFillGreen = function() return 40 end,
    getFillBlue = function() return 40 end,
    getFillAlpha = function() return 255 end,
}

local symbols = {}
local symAPI = {}
function symAPI:getSymbolCount() return #symbols end
function symAPI:getSymbolByIndex(i) return symbols[i + 1] end
function symAPI:removeSymbolByIndex(i) table.remove(symbols, i + 1) end
function symAPI:addTranslatedText(text, layerID, x, y)
    local s = makeSymbol("text", { x = x, y = y, text = text, layerID = layerID, userDefined = true })
    symbols[#symbols + 1] = s
    return s
end
function symAPI:addUntranslatedText(key, layerID, x, y)
    local s = makeSymbol("text", { x = x, y = y, text = key, untranslated = key, layerID = layerID, userDefined = true })
    symbols[#symbols + 1] = s
    return s
end
function symAPI:addTexture(symbolId, x, y)
    local s = makeSymbol("texture", { x = x, y = y, symbolId = symbolId, userDefined = true })
    symbols[#symbols + 1] = s
    return s
end
function symAPI:getTextLayoutWidth() return 30 end
function symAPI:getTextLayoutHeight() return 10 end
function symAPI:getDisplayScale() return 1 end

local mapAPI = {
    getSymbolsAPIv2 = function() return symAPI end,
    getBoolean = function(_, k) return k == "Symbols" or k == "PlaceNames" end,
    getZoomF = function() return 14 end,
    getWorldScale = function() return 1 end,
    worldToUIX = function(_, x) return x end,
    worldToUIY = function(_, _, y) return y end,
    getStyleAPI = function()
        return {
            getLayerByName = function(_, id)
                if id == "text-note" or id == "text-town" or id == "text-place" then return layer end
                return nil
            end,
        }
    end,
    getTextLayoutWidth = function() return 30 end,
    getTextLayoutHeight = function() return 10 end,
    getDisplayScale = function() return 1 end,
}

local mapUI = {
    mapAPI = mapAPI,
    javaObject = {
        getAPIv3 = function() return mapAPI end,
        DrawTextSdfRotated = function() end,
    },
    width = 1280,
    height = 760,
    symbolsUI = { currentTool = nil },
    prerender = function() end,
    drawTextZoomed = function() end,
}
ISWorldMap_instance = mapUI

local Options = require("CML_Options")
local Theme = require("CML_Theme")
local MapIndex = require("CML_MapIndex")
local MapText = require("CML_MapText")
local Engine = require("CML_Engine")
local PackManager = require("CML_PackManager")
local Bootstrap = require("CML_Packs_Bootstrap")

-- Ensure Options controls support setValue/getValue
local function makeCtrl(val)
    return {
        value = val,
        getValue = function(self) return self.value end,
        setValue = function(self, v) self.value = v end,
    }
end
Options.controls.masterSwitch = makeCtrl(true)
Options.controls.enableModLabels = makeCtrl(false)
Options.controls.enableVanillaRewrite = makeCtrl(false)
Options.controls.enableVanillaExtra = makeCtrl(false)
Options.controls.hideCovered = makeCtrl(true)
Options.controls.discoverMaps = makeCtrl(false)

-- Seed overlapping map_symbols.bin symbols (isUserDefined = true) with 32-bit float rounding drift!
-- 1) Muldraugh outside RaccoonCity: exact match text + texture (drift +0.004)
local saveTxtMuldraugh = makeSymbol("text", { x = 10750.414, y = 9920.603, text = "Warehouse", layerID = "text-note", userDefined = true })
local saveTexMuldraugh = makeSymbol("texture", { x = 10760.123, y = 9930.456, symbolId = "KnifeFork", userDefined = true })
-- 2) Distinct personal note near Muldraugh (must NEVER be hidden)
local savePersonalNearby = makeSymbol("text", { x = 10755.0, y = 9920.6, text = "Warehouse", layerID = "text-note", userDefined = true })
local savePersonalEdited = makeSymbol("text", { x = 10750.41, y = 9920.60, text = "MySafehouse", layerID = "text-note", userDefined = true })
-- 3) Shared multiplayer note at identical coords (must NEVER be hidden)
local saveShared = makeSymbol("text", { x = 10750.41, y = 9920.60, text = "Warehouse", layerID = "text-note", userDefined = true, shared = true })
-- 4) Inside RaccoonCity (lot 40,39 / cell 34,33): exact match covered pack symbols + distinct personal note!
local saveTxtCovered = makeSymbol("text", { x = 10390.014, y = 10087.172, text = "Substation", layerID = "text-note", userDefined = true })
local saveTexCovered = makeSymbol("texture", { x = 10449.043, y = 10070.791, symbolId = "Flower", userDefined = true })
local savePersonalInRC = makeSymbol("text", { x = 10410.0, y = 10100.0, text = "RCBase", layerID = "text-note", userDefined = true })

symbols = {
    saveTxtMuldraugh, saveTexMuldraugh, savePersonalNearby, savePersonalEdited,
    saveShared, saveTxtCovered, saveTexCovered, savePersonalInRC,
}

-- Register a vanilla pack overlapping Muldraugh + RaccoonCity
local okReg, errReg = PackManager.registerPack({
    schemaVersion = 1,
    packId = "muldraugh_test",
    name = { en = "Muldraugh Test", cn = "Muldraugh Test" },
    version = "1.0.0",
    defaultEnabled = true,
    regions = {
        {
            id = "muldraugh",
            name = { en = "Muldraugh", cn = "Muldraugh" },
            defaultEnabled = true,
            scope = { type = "vanilla", modIds = {} },
            symbols = {
                { id = "t1", kind = "text", text = "Warehouse", layerID = "text-note", x = 10750.41, y = 9920.60, scale = 1.0, r = 0.2, g = 0.2, b = 0.2, a = 1.0, hasColor = true },
                { id = "i1", kind = "texture", symbolId = "KnifeFork", x = 10760.12, y = 9930.46, scale = 1.0, r = 0.2, g = 0.2, b = 0.2, a = 1.0 },
                { id = "t2", kind = "text", text = "Substation", layerID = "text-note", x = 10390.01, y = 10087.17, scale = 1.0, r = 0.2, g = 0.2, b = 0.2, a = 1.0, hasColor = true },
                { id = "i2", kind = "texture", symbolId = "Flower", x = 10449.04, y = 10070.79, scale = 1.0, r = 0.2, g = 0.2, b = 0.2, a = 1.0 },
            },
        },
    },
}, "test_api")
assert(okReg, tostring(errReg))

Bootstrap.registerEngineIntegration()
MapIndex.invalidate(true)
assert(MapIndex.ensure(), "MapIndex ready synchronously without OnTickEvenPaused")
assert(MapIndex.hidden(10390.01, 10087.17, nil) == true, "RaccoonCity covers Substation")
assert(MapIndex.hidden(10750.41, 9920.60, nil) == false, "Muldraugh Warehouse is uncovered")

local function countVisibleBy(pred)
    local n = 0
    for _, s in ipairs(symbols) do
        if s:isVisible() and pred(s) then n = n + 1 end
    end
    return n
end

-- === Case 1: Modern mode (modernNotes + modernPackText) ===
Theme.setPreferences({ uiMode = "modern", bigLabelStyle = "modern_halo", modernNotes = true, modernPackText = true })
missingMethodHits = {}
assert(Engine.sync(mapUI) == true, "modern sync succeeded")
assert(#missingMethodHits == 0, "ZERO getLayerID lookups on texture symbols, got " .. tostring(#missingMethodHits))

-- Exact-match save duplicates are lease-hidden, never removed
assert(saveTxtMuldraugh:isVisible() == false, "duplicate save text hidden")
assert(saveTexMuldraugh:isVisible() == false, "duplicate save texture hidden")
-- Distinct personal & shared notes stay visible (or styled once for personal notes)
assert(saveShared:isVisible() == true, "shared note untouched")
-- Covered duplicates inside RaccoonCity are hidden by hideCovered!
assert(saveTxtCovered:isVisible() == false, "covered save text inside RaccoonCity hidden")
assert(saveTexCovered:isVisible() == false, "covered save texture inside RaccoonCity hidden")
-- Exactly 1 visible KnifeFork texture (the pack one), 0 visible Flower textures (covered!)
assert(countVisibleBy(function(s) return s:isTexture() and s:getSymbolID() == "KnifeFork" end) == 1, "single KnifeFork")
assert(countVisibleBy(function(s) return s:isTexture() and s:getSymbolID() == "Flower" end) == 0, "covered Flower hidden")

-- Modern MapText overlays: Warehouse appears ONCE (pack), Substation appears 0 times (covered),
-- distinct personal notes (Warehouse@10755, MySafehouse, RCBase) appear ONCE each = 4 total notes!
local st = MapText.get(mapUI)
assert(st and #st.notes == 4, "expected 4 modern notes (1 pack + 3 distinct personal), got " .. tostring(st and #st.notes))
local warehouseNotes, substationNotes, rcBaseNotes = 0, 0, 0
for _, rec in ipairs(st.notes) do
    local txt = rec.rows and rec.rows[1] and rec.rows[1].text
    if txt == "Warehouse" and math.abs(rec.x - 10750.41) < 0.1 then warehouseNotes = warehouseNotes + 1 end
    if txt == "Substation" then substationNotes = substationNotes + 1 end
    if txt == "RCBase" then rcBaseNotes = rcBaseNotes + 1 end
end
assert(warehouseNotes == 1, "Warehouse rendered ONCE (no double layer)")
assert(substationNotes == 0, "Substation hidden inside RaccoonCity")
assert(rcBaseNotes == 1, "distinct personal note RCBase inside RaccoonCity preserved")

-- === Case 2: Toggle hideCovered OFF -> RaccoonCity pack items show (single layer, deduplicated) ===
Options.controls.hideCovered:setValue(false)
assert(Engine.sync(mapUI) == true)
assert(countVisibleBy(function(s) return s:isTexture() and s:getSymbolID() == "Flower" end) == 1, "Flower visible once when hideCovered=false")
assert(saveTexCovered:isVisible() == false, "duplicate save Flower still hidden while pack renders it")
assert(saveTxtCovered:isVisible() == false, "duplicate save Substation still hidden while pack renders it")
local stOff = MapText.get(mapUI)
local subCountOff = 0
for _, rec in ipairs(stOff.notes) do
    if rec.rows and rec.rows[1] and rec.rows[1].text == "Substation" then subCountOff = subCountOff + 1 end
end
assert(subCountOff == 1, "Substation rendered ONCE when hideCovered=false")
Options.controls.hideCovered:setValue(true)

-- === Case 3: Classic / Vanilla Print mode -> deduplication & covered hiding still work AND tool edit restores ===
Theme.setPreferences({ uiMode = "classic", bigLabelStyle = "vanilla_print", modernNotes = false, modernPackText = false })
assert(Engine.sync(mapUI) == true)
assert(#missingMethodHits == 0, "zero missing method calls in classic mode")
assert(saveTxtMuldraugh:isVisible() == false and saveTexMuldraugh:isVisible() == false, "classic deduplicates save copies")
assert(saveTxtCovered:isVisible() == false and saveTexCovered:isVisible() == false, "classic hides covered save copies")
assert(savePersonalInRC:isVisible() == true and savePersonalNearby:isVisible() == true and savePersonalEdited:isVisible() == true, "classic preserves personal notes")
assert(countVisibleBy(function(s) return s:isText() and s:getTranslatedText() == "Warehouse" and math.abs(s:getWorldX() - 10750.41) < 0.1 and not s:isShared() end) == 1, "single Warehouse in classic mode")

-- Opening a vanilla map editing tool MUST be detected by MapText.check even in classic mode and restore all save copies!
mapUI.symbolsUI.currentTool = { name = "edit" }
assert(MapText.check(mapUI) == true, "classic mode detects vanilla tool activation for duplicate leases")
assert(MapText.pause(mapUI) == true)
assert(saveTxtMuldraugh:isVisible() == true and saveTexMuldraugh:isVisible() == true, "pause restores Muldraugh save copies")
assert(saveTxtCovered:isVisible() == true and saveTexCovered:isVisible() == true, "pause restores RaccoonCity save copies")
assert(Engine.sync(mapUI) == true)
assert(saveTxtMuldraugh:isVisible() == true and saveTexCovered:isVisible() == true, "sync during vanilla tool keeps save copies editable")
mapUI.symbolsUI.currentTool = nil

-- === Case 4: Disabling the pack restores ALL save copies cleanly (zero save mutation) ===
assert(Engine.sync(mapUI) == true)
assert(saveTxtMuldraugh:isVisible() == false and saveTexCovered:isVisible() == false)
assert(PackManager.setPackEnabled("muldraugh_test", false))
assert(Engine.sync(mapUI) == true)
assert(saveTxtMuldraugh:isVisible() == true, "pack off restores saveTxtMuldraugh")
assert(saveTexMuldraugh:isVisible() == true, "pack off restores saveTexMuldraugh")
assert(saveTxtCovered:isVisible() == true, "pack off restores saveTxtCovered")
assert(saveTexCovered:isVisible() == true, "pack off restores saveTexCovered")
assert(#symbols == 8, "all 8 original save symbols intact with zero deletions or leaks")
assert(#missingMethodHits == 0, "final assertion: zero missing method calls")

print("PASS p325 pack deduplication, B42 texture safeCall, and covered duplicate suppression")
