-- Behavioral regression suite for P3.25b.1/2 and P3.26a-e (Lua 5.1 + Kahlua).
-- Pure ASCII source code. Zero io.open dependency.
if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;"
        .. "src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"
        .. package.path
end

UIFont = { Medium = "Medium", Small = "Small", SdfBold = "SDF" }
getText = function(k) return k end
getTextOrNull = function() return nil end
isClient = function() return false end

-- 1. P3.26e: Studio map preview isolates Theme.preview and only drives Big Label display
do
    local Theme = require("CML_Theme")
    assert(Theme.setPreferences({
        uiMode = "modern",
        modernTheme = "obsidian",
        mapFont = "reed",
        notesFont = "native",
        packFont = "slate",
        canvasFont = "slate",
        bigLabelStyle = "modern_clean",
        haloThicknessPreset = "standard",
    }))
    assert(Theme.preview({ mapFont = "ink", bigLabelStyle = "modern_halo" }))
    assert(not Theme.hasStudioMapPreview())
    assert(Theme.getBigLabelDisplayFont() == "reed")
    assert(Theme.getBigLabelDisplayStyle().id == "modern_clean")
    assert(Theme.preview(nil))

    assert(Theme.setStudioMapPreview({
        uiMode = "modern",
        modernTheme = "obsidian",
        mapFont = "ink",
        bigLabelStyle = "modern_halo",
        haloThicknessPreset = "bold",
    }))
    assert(Theme.hasStudioMapPreview())
    assert(Theme.getBigLabelDisplayFont() == "ink")
    assert(Theme.getBigLabelDisplayStyle().id == "modern_halo")
    assert(Theme.getBigLabelDisplayStyle().haloThicknessPreset == "bold")
    -- Committed getters & canvas palette stay completely unaffected
    assert(Theme.getMapFont() == "reed")
    assert(Theme.getBigLabelStyle().id == "modern_clean")
    assert(Theme.getCanvasFont() == "slate")
    assert(Theme.clearStudioMapPreview())
    assert(not Theme.hasStudioMapPreview())
    assert(Theme.getBigLabelDisplayFont() == "reed")
    assert(Theme.getBigLabelDisplayStyle().id == "modern_clean")
end

-- 2. P3.26b + P3.26c + P3.26c.2: Grounded defaults, locked-item eyedropper, deterministic batch fill
do
    local Gestures = require("CML_CanvasGestures")
    local Model = require("CML_CanvasModel")
    local Controller = require("CML_CanvasController")
    local Styles = require("CML_CanvasStyles")
    local Renderer = require("CML_CanvasRenderer")

    for _, tool in ipairs({ "text", "note", "callout", "guideList", "bracketNote", "verticalShop", "number", "icon" }) do
        local st = Gestures.creationStyle(tool, {})
        assert(st.matchPerspective == true, tool .. " must default to matchPerspective=true")
        local explicitFlat = Gestures.creationStyle(tool, { matchPerspective = false })
        assert(explicitFlat.matchPerspective == false, tool .. " must respect explicit flat override")
    end

    -- Legacy external pack JSON omitted matchPerspective keeps false
    local Schema = require("CML_PackSchema")
    local validated, err = Schema.validatePack({
        schemaVersion = 1,
        packId = "legacy_flat_test",
        name = { en = "Legacy", cn = "Legacy" },
        author = "qa",
        version = "1.0.0",
        regions = {
            {
                id = "r1",
                name = { en = "R1", cn = "R1" },
                scope = { type = "vanilla", modIds = {}, center = { x = 100, y = 100 } },
                symbols = {
                    { id = "t1", kind = "text", text = "OldNote", x = 100, y = 100 },
                    { id = "i1", kind = "texture", symbolId = "Apple", x = 110, y = 110 },
                },
            },
        },
    })
    assert(validated, tostring(err))
    assert(validated.regions[1].symbols[1].matchPerspective == false)
    assert(validated.regions[1].symbols[2].matchPerspective == false)

    -- Batch editing: icon ink routing + deterministic fill + fillOpacity + fillState + single Undo
    local doc = assert(Model.new("batch_p326"))
    local ctrl = assert(Controller.new(doc))
    assert(ctrl:create({ id = "ic1", kind = "icon", x = 50, y = 50, symbolId = "Apple", style = { ink = { r = 1, g = 1, b = 1, a = 1 }, matchPerspective = true } }))
    assert(ctrl:create({ id = "rc1", kind = "rect", x1 = 10, y1 = 10, x2 = 40, y2 = 40, style = { color = { r = 1, g = 0, b = 0, a = 1 }, width = 2 } }))
    assert(ctrl:create({ id = "tx1", kind = "text", x = 80, y = 80, text = "LockedRef", style = { ink = { r = 0.2, g = 0.7, b = 0.9, a = 1 }, fontSize = 22, matchPerspective = false } }))
    assert(ctrl:setItemsLocked({ "tx1" }, true))
    assert(ctrl:setSelection({ "ic1", "rc1" }, "ic1"))
    local caps = assert(ctrl:batchCapabilities())
    assert(caps.color and caps.perspective and caps.fill and caps.width and not caps.textStyle)

    assert(ctrl:batchEdit({
        style = {
            color = { r = 0.1, g = 0.8, b = 0.3, a = 1 },
            matchPerspective = false,
            fill = { r = 0.2, g = 0.4, b = 0.6 },
            fillOpacity = 0.5,
            fillState = "on",
            visible = true,
        },
    }))
    local function findItem(id)
        for _, v in ipairs(ctrl.doc.items) do if v.id == id then return v end end
    end
    local ic = findItem("ic1")
    local rc = findItem("rc1")
    assert(math.abs(ic.style.ink.g - 0.8) < 1e-6 and ic.style.matchPerspective == false)
    assert(rc.style.fill and math.abs(rc.style.fill.b - 0.6) < 1e-6 and math.abs(rc.style.fill.a - 0.5) < 1e-6)
    -- Turning fillState off must remove fill regardless of pairs() order
    assert(ctrl:batchEdit({ style = { fill = { r = 1, g = 0, b = 0 }, fillOpacity = 0.8, fillState = "off" } }))
    rc = findItem("rc1")
    assert(rc.style.fill == nil, "fillState=off must clear fill deterministically")
    -- Undo restores previous state in 1 step
    assert(ctrl:undoOnce())
    rc = findItem("rc1")
    assert(rc.style.fill and math.abs(rc.style.fill.a - 0.5) < 1e-6)

    -- Style sample never includes matchPerspective
    local sample = assert(Styles.fromStyle("text", findItem("tx1").style))
    assert(sample.style.matchPerspective == nil, "eyedropper sample must not capture matchPerspective")

    -- Read-only hit test finds visible LOCKED items and returns screen box
    local ui = {
        width = 800, height = 600,
        mapAPI = {
            worldToUIX = function(_, x) return x end,
            worldToUIY = function(_, _, y) return y end,
            getZoomF = function() return 14 end,
            getWorldScale = function() return 1 end,
        },
        drawRect = function() end,
        drawRectBorder = function() end,
        drawTextZoomed = function() end,
    }
    -- Build frame cache via draw, then verify hitTest skips locked while hitTestReadOnly hits locked
    Renderer.draw(ui, ctrl.doc, {})
    assert(Renderer.hitTest(ui, ctrl.doc, 85, 85, 8) == nil, "normal hitTest must skip locked items")
    local hitItem, hitBox = Renderer.hitTestReadOnly(ui, ctrl.doc, 85, 85, 16)
    assert(hitItem and hitItem.id == "tx1", "hitTestReadOnly must hit visible locked items")
    assert(hitBox and hitBox.x1 <= hitBox.x2 and hitBox.y1 <= hitBox.y2)
end

-- 3. P3.25b.1 + P3.26d: Session isolation, origId preservation, per-save disabled-pack historical hiding & export exclusion
do
    local storageFiles = {}
    getModStorage = function()
        return {
            exists = function(_, p) return storageFiles[p] ~= nil end,
            reader = function(_, p)
                if not storageFiles[p] then return nil end
                local lines = {}
                for line in (storageFiles[p] .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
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
            list = function(_, dir)
                local out = {}
                local prefix = (dir or "") .. "/"
                for k in pairs(storageFiles) do
                    if k:sub(1, #prefix) == prefix then
                        out[#out + 1] = k:sub(#prefix + 1)
                    end
                end
                table.sort(out)
                return {
                    size = function() return #out end,
                    get = function(_, i) return out[i + 1] end,
                }
            end,
            delete = function(_, p) storageFiles[p] = nil; return true end,
        }
    end
    MapSymbolDefinitions = {
        getInstance = function()
            return {
                getSymbolById = function(_, id)
                    if id == "Apple" or id == "House" then return { id = id, getTexturePath = function() return "media/ui/Apple.png" end, getWidth = function() return 20 end, getHeight = function() return 20 end } end
                    return nil
                end,
            }
        end,
    }

    local function makeSym(kind, o)
        local s = {
            _kind = kind, _x = o.x or 0, _y = o.y or 0,
            _r = o.r or 0.2, _g = o.g or 0.3, _b = o.b or 0.4, _a = o.a or 1,
            _scale = o.scale or 1, _rot = o.rotation or 0, _ax = 0.5, _ay = 0.5,
            _mp = o.matchPerspective == true, _az = o.applyZoom ~= false,
            _minZ = o.minZoom or 0, _maxZ = o.maxZoom or 24,
            _user = o.userDefined == true, _shared = false, _vis = o.visible ~= false,
            _hc = true, _text = o.text, _layer = o.layerID or "text-note", _sid = o.symbolId,
        }
        function s:isText() return self._kind == "text" end
        function s:isTexture() return self._kind == "texture" end
        function s:isUserDefined() return self._user end
        function s:setUserDefined(v) self._user = v == true end
        function s:isShared() return self._shared end
        function s:isVisible() return self._vis end
        function s:setVisible(v) self._vis = v == true end
        function s:getWorldX() return self._x end
        function s:getWorldY() return self._y end
        function s:setPosition(x, y) self._x, self._y = x, y end
        function s:getRed() return self._r end
        function s:getGreen() return self._g end
        function s:getBlue() return self._b end
        function s:getAlpha() return self._a end
        function s:setRGBA(r, g, b, a) self._r, self._g, self._b, self._a = r, g, b, a end
        function s:hasCustomColor() return self._hc end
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
            function s:getUntranslatedText() return nil end
            function s:setTranslatedText(v) self._text = v end
            function s:getLayerID() return self._layer end
            function s:setLayerID(v) self._layer = v end
        else
            function s:getSymbolID() return self._sid end
        end
        return s
    end

    local symbols = {}
    local symAPI = {}
    function symAPI:getSymbolCount() return #symbols end
    function symAPI:getSymbolByIndex(i) return symbols[i + 1] end
    function symAPI:removeSymbolByIndex(i) table.remove(symbols, i + 1) end
    function symAPI:addTranslatedText(text, layerID, x, y)
        local s = makeSym("text", { x = x, y = y, text = text, layerID = layerID, userDefined = true })
        symbols[#symbols + 1] = s
        return s
    end
    function symAPI:addTexture(sid, x, y)
        local s = makeSym("texture", { x = x, y = y, symbolId = sid, userDefined = true })
        symbols[#symbols + 1] = s
        return s
    end
    local layer = {
        getFillStops = function() return 1 end, getFillZoom = function() return 0 end,
        getFillRed = function() return 40 end, getFillGreen = function() return 40 end,
        getFillBlue = function() return 40 end, getFillAlpha = function() return 255 end,
    }
    local mapAPI = {
        getSymbolsAPIv2 = function() return symAPI end,
        getBoolean = function(_, k) return k == "Symbols" or k == "PlaceNames" end,
        getZoomF = function() return 14 end, getWorldScale = function() return 1 end,
        worldToUIX = function(_, x) return x end, worldToUIY = function(_, _, y) return y end,
        getStyleAPI = function() return { getLayerByName = function() return layer end } end,
    }
    local mapUI = { mapAPI = mapAPI, javaObject = { getAPIv3 = function() return mapAPI end } }

    local Storage = require("CML_Storage")
    local PackManager = require("CML_PackManager")
    local PackEditor = require("CML_PackEditor")
    local Exporter = require("CML_PackExporter")
    local Engine = require("CML_Engine")
    local Bootstrap = require("CML_Packs_Bootstrap")
    Bootstrap.registerEngineIntegration()

    local activeSave = "SaveA"
    PackEditor.setSaveContextProvider(function()
        return { saveName = activeSave, serverKey = "sp", characterKey = "hero" }
    end)

    local Json = require("CML_Json")
    local packJson = Json.encode({
        schemaVersion = 1,
        packId = "p326_hist_pack",
        name = { en = "HistPack", cn = "HistPack" },
        author = "qa",
        version = "1.0.0",
        regions = {
            {
                id = "town_a",
                name = { en = "Town A", cn = "Town A" },
                scope = { type = "vanilla", modIds = Json.array(), center = { x = 10500, y = 9800 } },
                symbols = {
                    { id = "custom_t1", kind = "text", text = "OldShop", x = 10500, y = 9800, scale = 1, r = 0.2, g = 0.3, b = 0.4 },
                    { id = "custom_i1", kind = "texture", symbolId = "Apple", x = 10520, y = 9800, scale = 1, r = 0.2, g = 0.3, b = 0.4 },
                },
            },
        },
    })
    assert(PackManager.importFromJson(packJson))

    -- Test sourceIsCurrent accepts both rawText (from getPacks) and rawSnapshot
    local entry
    for _, item in ipairs(PackManager.getPacks() or {}) do
        if item.packId == "p326_hist_pack" then entry = item; break end
    end
    assert(entry and PackManager.sourceIsCurrent(entry), "sourceIsCurrent must accept getPacks entry with rawText")

    -- Put legacy save-file duplicates into map_symbols.bin mock + 1 distinct personal note
    local legacyText = makeSym("text", { x = 10500, y = 9800, text = "OldShop", layerID = "text-note", userDefined = true })
    local legacyIcon = makeSym("texture", { x = 10520, y = 9800, symbolId = "Apple", userDefined = true })
    local personalNote = makeSym("text", { x = 10540, y = 9800, text = "MyBase", layerID = "text-note", userDefined = true })
    symbols[#symbols + 1] = legacyText
    symbols[#symbols + 1] = legacyIcon
    symbols[#symbols + 1] = personalNote

    -- Disable pack completely: default Option B is OFF -> legacy duplicates remain visible
    assert(PackManager.setPackEnabled("p326_hist_pack", false))
    assert(Engine.sync(mapUI))
    assert(legacyText:isVisible() == true and legacyIcon:isVisible() == true and personalNote:isVisible() == true)
    local cnt0 = Bootstrap.getHistoricalDuplicateStats(mapUI, "p326_hist_pack")
    assert(cnt0 == 2, "disabled pack must still report 2 matched historical copies, got " .. tostring(cnt0))

    -- Enable Option B for SaveA ONLY -> hides legacy duplicates even while pack AND PackLayer are disabled!
    assert(PackManager.setHistoricalDuplicateHidden("p326_hist_pack", true))
    mapUI._cmlHidePackLayer = true
    assert(Engine.sync(mapUI))
    assert(legacyText:isVisible() == false and legacyIcon:isVisible() == false, "Option B must hide historical duplicates even when pack & PackLayer are off")
    assert(personalNote:isVisible() == true, "distinct personal note must stay visible")

    -- Matched count remains 2 while hidden!
    local cnt1 = Bootstrap.getHistoricalDuplicateStats(mapUI, "p326_hist_pack")
    assert(cnt1 == 2, "matched historical count must remain 2 while hidden, got " .. tostring(cnt1))

    -- Marquee export excludes suppressed historical duplicates cleanly without mutating map_symbols.bin
    local scan = Exporter.scanSymbols(symAPI, { assert(Exporter.makeRectOp("add", 10400, 9700, 10600, 9900)) })
    assert(scan.exportedCount == 1 and scan.items[1].text == "MyBase", "export must exclude suppressed historical duplicates")
    assert(scan.skippedByReason.suppressed_duplicate == 2, "export must count 2 skipped suppressed duplicates")

    -- Persistence check across Storage.loadStates reload + SaveA vs SaveB isolation
    local loadedStates = assert(Storage.loadStates())
    assert(loadedStates["p326_hist_pack"].hideHistoricalBySave["SaveA|sp|hero"] == true)
    activeSave = "SaveB"
    assert(not PackManager.isHistoricalDuplicateHidden("p326_hist_pack"), "SaveB must NOT inherit SaveA's hideHistorical toggle")
    assert(Engine.sync(mapUI))
    assert(legacyText:isVisible() == true and legacyIcon:isVisible() == true, "SaveB must restore visibility")
    activeSave = "SaveA"
    assert(PackManager.isHistoricalDuplicateHidden("p326_hist_pack"))
    assert(PackManager.setHistoricalDuplicateHidden("p326_hist_pack", false))
    mapUI._cmlHidePackLayer = false
    assert(Engine.sync(mapUI))
    assert(legacyText:isVisible() == true and legacyIcon:isVisible() == true, "toggling OFF restores legacy duplicates without mutation")

    -- P3.25b.1: PackCanvas session protects newly drawn private note, separates delete+add, preserves origId
    symbols = { personalNote }
    assert(PackManager.setPackEnabled("p326_hist_pack", true))
    assert(Engine.sync(mapUI))
    assert(PackEditor.unlockRegion(mapUI, "p326_hist_pack", "town_a"))
    assert(PackEditor.setCanvasManaged(symAPI, true))

    -- Locate spawned draft text & icon
    local draftRefs = assert(PackEditor.getActiveDraftRefs(symAPI))
    local draftText, draftIcon
    for sym in pairs(draftRefs) do
        if sym:isText() then draftText = sym elseif sym:isTexture() then draftIcon = sym end
    end
    assert(draftText and draftIcon)

    -- Simulate player drawing a brand-new private note inside the amber edit bounds (NOT registered with PackEditor)
    local newPrivate = symAPI:addTranslatedText("PrivateDuringEdit", "text-note", 10505, 9805)
    -- Delete draftIcon and create a NEW PackCanvas icon only 5 tiles away (within 25-tile proximity radius!)
    for i = symAPI:getSymbolCount() - 1, 0, -1 do
        if symAPI:getSymbolByIndex(i) == draftIcon then
            symAPI:removeSymbolByIndex(i)
            break
        end
    end
    PackEditor.unregisterDraftRef(symAPI, draftIcon)
    local replacementIcon = symAPI:addTexture("Apple", 10523, 9802)
    PackEditor.registerDraftRef(symAPI, replacementIcon)

    local diff = assert(PackEditor.computeEditDiff(mapUI))
    assert(diff.ok and diff.complete)
    assert(diff.unchanged == 1, "original text must stay unchanged, got " .. tostring(diff.unchanged))
    assert(diff.deleted == 1, "explicit delete must stay deleted (not collapsed), got " .. tostring(diff.deleted))
    assert(diff.added == 1, "nearby new icon must stay added (not collapsed), got " .. tostring(diff.added))
    assert(diff.modified == 0, "delete+nearby add must NOT collapse into modified, got " .. tostring(diff.modified))
    for _, item in ipairs(diff.items) do
        assert(item.text ~= "PrivateDuringEdit", "newly drawn private note must NEVER be absorbed into pack")
    end

    -- Verify origId preservation on export
    local dto = assert(Exporter.buildPackDto(diff.items, {
        packId = "p326_hist_pack",
        regionId = "town_a",
        scopeType = "vanilla",
    }))
    local foundCustomT1 = false
    for _, s in ipairs(dto.regions[1].symbols) do
        if s.id == "custom_t1" then foundCustomT1 = true end
    end
    assert(foundCustomT1, "saved pack DTO must preserve untouched original symbol id custom_t1")

    -- Discard edit: newly drawn private note MUST survive intact!
    assert(PackEditor.discardAndRelock(mapUI))
    local privateSurvived = false
    for i = 0, symAPI:getSymbolCount() - 1 do
        if symAPI:getSymbolByIndex(i) == newPrivate then privateSurvived = true end
    end
    assert(privateSurvived, "newly drawn private note inside amber box must survive discardEdit")
end

print("P3.25b + P3.26a-e behavioral suite PASSED")
