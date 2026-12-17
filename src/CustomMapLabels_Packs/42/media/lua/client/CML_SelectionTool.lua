-- CustomMapLabels_Packs P3b + P3c -- Interactive Area Selection Overlay, Toolbar & Export Pack Modal
-- Features:
--   * Explicit gesture lifecycle (rect / pen / pan + Space temp-pan + locked Shift/Alt modifiers at MouseDown)
--   * Isometric-safe world-space shape rendering via ISUIElement:drawLine + live symbol:renderOutline
--   * Pure-Lua snapshot cache (NEVER retains Java WorldMapBaseSymbolV2 across frames; verifies fingerprint on render)
--   * Export modal with ISTextEntryBox onOtherKey ESC handling, auto-detected scope/town/mod attribution,
--     pure Clipboard JSON export (independent of local disk), and frozen-snapshot local overwrite confirmation
-- Pure ASCII source code. All user-facing Chinese/English labels come from Translate/{CN,EN}/UI.json via getText().

local Exporter = require("CML_PackExporter")
local PackManager = require("CML_PackManager")
local Engine = require("CML_Engine")
local SymbolTracker = require("CML_SymbolTracker")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local SelectionTool = CML.SelectionTool or {}

SelectionTool.CLOSE_VERTEX_RADIUS_PX = 14
SelectionTool.MIN_DRAG_PX = 4
SelectionTool.SCAN_THROTTLE_MS = 120
SelectionTool.ESC_DEBOUNCE_MS = 120

local function tr(key, ...)
    if type(getText) == "function" then
        local ok, val = pcall(getText, key, ...)
        if ok and type(val) == "string" then
            return val
        end
    end
    return key
end

local function nowMs()
    if type(getTimestampMs) == "function" then
        local ok, ms = pcall(getTimestampMs)
        if ok and type(ms) == "number" then
            return ms
        end
    end
    return math.floor((os.clock and os.clock() or 0) * 1000)
end

local function getFontHeight(font)
    if TextManager and TextManager.getFontHeight then
        local ok, h = pcall(function() return TextManager.getFontHeight(font) end)
        if ok and type(h) == "number" and h > 0 then
            return h
        end
    end
    return 18
end

local function safeCopyClipboard(text)
    if Clipboard and type(Clipboard.setClipboard) == "function" then
        local ok = pcall(Clipboard.setClipboard, tostring(text or ""))
        if ok then
            return true
        end
    end
    return false
end

local function isSpaceHeld()
    if type(isKeyDown) == "function" and Keyboard and Keyboard.KEY_SPACE then
        local ok, down = pcall(isKeyDown, Keyboard.KEY_SPACE)
        if ok and down == true then
            return true
        end
    end
    return false
end

local function readModifierMode()
    local alt = type(isAltKeyDown) == "function" and isAltKeyDown() == true
    if alt then
        return "sub"
    end
    local shift = type(isShiftKeyDown) == "function" and isShiftKeyDown() == true
    if shift then
        return "add"
    end
    return "replace"
end

local function getSession(mapUI)
    return mapUI and mapUI._cmlSelectionSession or nil
end

local function ensureSession(mapUI)
    if not mapUI then
        return nil
    end
    if not mapUI._cmlSelectionSession then
        mapUI._cmlSelectionSession = {
            active = false,
            mode = "rect",        -- "rect" | "pen" | "pan"
            dragOwner = nil,      -- nil | "rect" | "pan"
            dragMod = "replace",  -- "replace" | "add" | "sub"
            dragStartUiX = 0,
            dragStartUiY = 0,
            dragStartWorld = nil,
            dragCurWorld = nil,
            penVertices = {},
            penMod = "replace",
            rightDownConsumed = false,
            ops = {},
            revision = 1,
            cachedScan = nil,
            cachedRev = -1,
            cachedSymCount = -1,
            cachedScanMs = 0,
            statusMsg = "",
            statusIsError = false,
            toolbar = nil,
            exportModal = nil,
            lastEscCloseMs = -10000,
        }
    end
    return mapUI._cmlSelectionSession
end

function SelectionTool.isActive(mapUI)
    local s = getSession(mapUI)
    return s ~= nil and s.active == true
end

function SelectionTool.isExportModalOpen(mapUI)
    local s = getSession(mapUI)
    return s ~= nil and s.exportModal ~= nil and s.exportModal:isVisible() == true
end

function SelectionTool.hasActivePenDraft(mapUI)
    local s = getSession(mapUI)
    return s ~= nil and s.active == true and s.penVertices ~= nil and #s.penVertices > 0
end

function SelectionTool.shouldBlockMapRightClick(mapUI)
    return SelectionTool.isExportModalOpen(mapUI) or SelectionTool.isActive(mapUI)
end

local function setSessionStatus(session, msg, isErr)
    session.statusMsg = msg or ""
    session.statusIsError = isErr == true
end

local function invalidateScanCache(session)
    session.revision = session.revision + 1
    session.cachedRev = -1
end

local function clearDragState(session)
    session.dragOwner = nil
    session.dragStartWorld = nil
    session.dragCurWorld = nil
    session.rightDownConsumed = false
end

local function commitOp(session, modMode, op)
    if not op then
        return false
    end
    if modMode == "replace" then
        session.ops = { op }
    else
        if #session.ops >= Exporter.MAX_OPS then
            setSessionStatus(session, tr("UI_CML_Export_MaxOps", Exporter.MAX_OPS), true)
            return false
        end
        session.ops[#session.ops + 1] = op
    end
    invalidateScanCache(session)
    setSessionStatus(session, "", false)
    return true
end

local function getLiveSymCount(mapUI)
    local symAPI = Engine._resolveMapSymbolsAPI(mapUI)
    if not symAPI then
        return nil, -1
    end
    local ok, cnt = pcall(function() return symAPI:getSymbolCount() end)
    return symAPI, (ok and type(cnt) == "number") and cnt or -1
end

local function refreshScanIfNeeded(mapUI, session, force)
    local symAPI, cnt = getLiveSymCount(mapUI)
    if not symAPI then
        return nil
    end
    local t = nowMs()
    local need = force
        or session.cachedScan == nil
        or session.cachedRev ~= session.revision
        or session.cachedSymCount ~= cnt
    if not need then
        return session.cachedScan
    end
    if not force and session.dragOwner == "rect" and (t - (session.cachedScanMs or 0)) < SelectionTool.SCAN_THROTTLE_MS then
        return session.cachedScan
    end
    local scan = Exporter.scanSymbols(symAPI, session.ops, { includeShared = false })
    session.cachedScan = scan
    session.cachedRev = session.revision
    session.cachedSymCount = cnt
    session.cachedScanMs = t
    return scan
end

local function syncToolbarState(mapUI)
    local s = getSession(mapUI)
    if not s or not s.toolbar then
        return
    end
    local tb = s.toolbar
    if tb.syncButtons then
        tb:syncButtons()
    end
end

-- =========================================================================
-- 1. Export Pack Modal Window (P3c: ISTextEntryBox + Pure Copy + Safe Save)
-- =========================================================================

local ExportPackWindow = nil

local function buildExportModalClass()
    if ExportPackWindow then
        return ExportPackWindow
    end
    if not ISCollapsableWindow or not ISButton or not ISTextEntryBox then
        return nil
    end

    ExportPackWindow = ISCollapsableWindow:derive("CML_ExportPackWindow")

    function ExportPackWindow:new(x, y, width, height, mapUI, session, initialScan)
        local o = ISCollapsableWindow:new(x, y, width, height)
        setmetatable(o, self)
        self.__index = self
        o.mapUI = mapUI
        o.session = session
        o.scan = initialScan
        o.includeShared = false
        o.applyRecommendedMinZoom = (initialScan and initialScan.exportedCount >= Exporter.DENSE_SYMBOL_THRESHOLD) or false
        o.activatedModChoices = Exporter.getActivatedModMapChoices(Engine.buildActivatedModsIndex())
        o.selectedModIdx = 1
        o.suggestion = Exporter.suggestScopeFromCenter(
            initialScan and initialScan.center and initialScan.center.x or 10680,
            initialScan and initialScan.center and initialScan.center.y or 9850,
            Engine.buildActivatedModsIndex()
        )
        o.scopeType = o.suggestion.scopeType or "vanilla"
        if o.scopeType == "mod" and #o.activatedModChoices > 0 then
            for i, ch in ipairs(o.activatedModChoices) do
                if ch.id == o.suggestion.regionId then
                    o.selectedModIdx = i
                    break
                end
            end
        end
        o.iconAnalysis = Exporter.analyzeCustomIcons(initialScan and initialScan.items or {})
        o.pendingOverwrite = nil -- Frozen { rawJson, expectedFilename, expectedOriginalRaw, formSig } (I5)
        o.statusMsg = ""
        o.statusIsError = false
        o.textBoxes = {}
        o.title = tr("UI_CML_Export_ModalTitle")
        o.resizable = false
        o.moveWithMouse = true
        return o
    end

    function ExportPackWindow:unfocusAllTextBoxes()
        for _, box in ipairs(self.textBoxes or {}) do
            if box and type(box.unfocus) == "function" then
                pcall(function() box:unfocus() end)
            end
        end
    end

    function ExportPackWindow:invalidateOverwriteConfirm()
        if self.pendingOverwrite then
            self.pendingOverwrite = nil
            if self.saveLocalBtn and self.saveLocalBtn.setTitle then
                self.saveLocalBtn:setTitle(tr("UI_CML_Export_Btn_SaveLocal"))
            end
        end
    end

    function ExportPackWindow:readBoxText(box)
        if not box then return "" end
        if type(box.getInternalText) == "function" then
            return tostring(box:getInternalText() or "")
        end
        if type(box.getText) == "function" then
            return tostring(box:getText() or "")
        end
        return tostring(box.title or "")
    end

    function ExportPackWindow:collectMeta()
        local modIds = {}
        local workshopId = ""
        if self.scopeType == "mod" then
            local choice = self.activatedModChoices[self.selectedModIdx]
            if choice then
                for i = 1, #(choice.modIds or {}) do
                    modIds[i] = choice.modIds[i]
                end
                workshopId = choice.workshopId or ""
            else
                for i = 1, #(self.suggestion.modIds or {}) do
                    modIds[i] = self.suggestion.modIds[i]
                end
                workshopId = self.suggestion.workshopId or ""
            end
        end

        return {
            packId = self:readBoxText(self.packIdBox),
            packNameCn = self:readBoxText(self.packNameCnBox),
            packNameEn = self:readBoxText(self.packNameEnBox),
            regionId = self:readBoxText(self.regionIdBox),
            regionNameCn = self:readBoxText(self.regionNameCnBox),
            regionNameEn = self:readBoxText(self.regionNameEnBox),
            author = self:readBoxText(self.authorBox),
            version = "1.0.0",
            scopeType = self.scopeType,
            modIds = modIds,
            workshopId = workshopId,
            center = self.scan and self.scan.center or self.suggestion.center,
            requiredIconMods = self.iconAnalysis and self.iconAnalysis.requiredIconMods or {},
            applyRecommendedMinZoom = self.applyRecommendedMinZoom,
        }
    end

    function ExportPackWindow:computeFormSignature()
        local m = self:collectMeta()
        return table.concat({
            tostring(m.packId),
            tostring(m.packNameCn),
            tostring(m.packNameEn),
            tostring(m.regionId),
            tostring(m.regionNameCn),
            tostring(m.regionNameEn),
            tostring(m.author),
            tostring(m.scopeType),
            table.concat(m.modIds or {}, ","),
            tostring(self.includeShared),
            tostring(self.applyRecommendedMinZoom),
            tostring(self.scan and self.scan.exportedCount or 0),
        }, "|")
    end

    function ExportPackWindow:attachEntryBox(x, y, w, h, initialVal)
        local box = ISTextEntryBox:new(tostring(initialVal or ""), x, y, w, h)
        box:initialise()
        if box.instantiate then
            box:instantiate()
        end
        local modal = self
        -- B2: Focused ISTextEntryBox sends ESC to onOtherKey(1), NOT ISWorldMap:onKeyRelease!
        box.onOtherKey = function(entrySelf, key)
            local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
            if key == escCode then
                if entrySelf.unfocus then
                    pcall(function() entrySelf:unfocus() end)
                end
                if modal.session then
                    modal.session.lastEscCloseMs = nowMs()
                end
                modal:close()
                return
            end
        end
        box.onTextChange = function()
            modal:invalidateOverwriteConfirm()
        end
        self:addChild(box)
        self.textBoxes[#self.textBoxes + 1] = box
        return box
    end

    function ExportPackWindow:createChildren()
        ISCollapsableWindow.createChildren(self)

        local pad = 14
        local y = self:titleBarHeight() + 14
        local labelW = 145
        local fieldX = pad + labelW
        local fieldW = self.width - fieldX - pad
        local rowH = 24
        local gap = 30
        local sug = self.suggestion

        self.rowY = {}
        local function addRow(keyName, initialVal)
            self.rowY[keyName] = y
            local box = self:attachEntryBox(fieldX, y, fieldW, rowH, initialVal)
            y = y + gap
            return box
        end

        self.packIdBox = addRow("packId", sug.packId)
        self.packNameCnBox = addRow("packNameCn", sug.packNameCn)
        self.packNameEnBox = addRow("packNameEn", sug.packNameEn)
        self.regionIdBox = addRow("regionId", sug.regionId)
        self.regionNameCnBox = addRow("regionNameCn", sug.regionNameCn)
        self.regionNameEnBox = addRow("regionNameEn", sug.regionNameEn)
        self.authorBox = addRow("author", "")

        -- Scope toggle + Mod cycle button
        self.scopeRowY = y
        self.scopeBtn = ISButton:new(fieldX, y, 140, 24, "", self, self.onToggleScope)
        self.scopeBtn:initialise()
        self:addChild(self.scopeBtn)

        self.modCycleBtn = ISButton:new(fieldX + 148, y, fieldW - 148, 24, "", self, self.onCycleModMap)
        self.modCycleBtn:initialise()
        self:addChild(self.modCycleBtn)
        y = y + 32

        -- Option toggles: Include Shared (default OFF, I3) + Recommended minZoom
        local halfW = math.floor((self.width - pad * 2 - 10) / 2)
        self.sharedBtn = ISButton:new(pad, y, halfW, 24, "", self, self.onToggleIncludeShared)
        self.sharedBtn:initialise()
        self:addChild(self.sharedBtn)

        self.minZoomBtn = ISButton:new(pad + halfW + 10, y, halfW, 24, "", self, self.onToggleMinZoom)
        self.minZoomBtn:initialise()
        self:addChild(self.minZoomBtn)
        y = y + 34

        self.summaryY = y

        -- Bottom action buttons
        local btnH = 28
        local yBtn = self.height - btnH - 12

        self.copyJsonBtn = ISButton:new(pad, yBtn, 160, btnH, tr("UI_CML_Export_Btn_CopyJson"), self, self.onCopyJson)
        self.copyJsonBtn:initialise()
        self:addChild(self.copyJsonBtn)

        self.saveLocalBtn = ISButton:new(pad + 170, yBtn, 180, btnH, tr("UI_CML_Export_Btn_SaveLocal"), self, self.onSaveLocal)
        self.saveLocalBtn:initialise()
        self:addChild(self.saveLocalBtn)

        self.cancelBtn = ISButton:new(self.width - pad - 100, yBtn, 100, btnH, tr("UI_CML_Btn_Cancel"), self, self.close)
        self.cancelBtn:initialise()
        self:addChild(self.cancelBtn)

        self:syncToggleTitles()
    end

    function ExportPackWindow:syncToggleTitles()
        if self.scopeBtn then
            local scopeLabel = (self.scopeType == "mod") and tr("UI_CML_Export_ScopeMod") or tr("UI_CML_Export_ScopeVanilla")
            self.scopeBtn:setTitle(scopeLabel)
        end
        if self.modCycleBtn then
            if self.scopeType == "mod" then
                local ch = self.activatedModChoices[self.selectedModIdx]
                if ch then
                    self.modCycleBtn:setTitle(tostring(ch.displayName) .. " (" .. tostring(ch.id) .. ")")
                    self.modCycleBtn:setEnable(true)
                else
                    self.modCycleBtn:setTitle(tr("UI_CML_Export_NoActiveModMaps"))
                    self.modCycleBtn:setEnable(false)
                end
            else
                self.modCycleBtn:setTitle("-")
                self.modCycleBtn:setEnable(false)
            end
        end
        if self.sharedBtn then
            local mark = self.includeShared and "[x] " or "[ ] "
            self.sharedBtn:setTitle(mark .. tr("UI_CML_Export_OptShared"))
        end
        if self.minZoomBtn then
            local mark = self.applyRecommendedMinZoom and "[x] " or "[ ] "
            self.minZoomBtn:setTitle(mark .. tr("UI_CML_Export_OptMinZoom"))
        end
        local canExport = self.scan ~= nil
            and self.scan.ok == true
            and self.scan.complete == true
            and self.scan.exportedCount > 0
        if self.copyJsonBtn then self.copyJsonBtn:setEnable(canExport) end
        if self.saveLocalBtn then self.saveLocalBtn:setEnable(canExport) end
    end

    function ExportPackWindow:onToggleScope()
        if self.scopeType == "vanilla" then
            if #self.activatedModChoices == 0 then
                self.statusMsg = tr("UI_CML_Export_NoActiveModMaps")
                self.statusIsError = true
                return
            end
            self.scopeType = "mod"
        else
            self.scopeType = "vanilla"
        end
        self:invalidateOverwriteConfirm()
        self:syncToggleTitles()
    end

    function ExportPackWindow:onCycleModMap()
        if #self.activatedModChoices == 0 then
            return
        end
        self.selectedModIdx = (self.selectedModIdx % #self.activatedModChoices) + 1
        self:invalidateOverwriteConfirm()
        self:syncToggleTitles()
    end

    function ExportPackWindow:onToggleIncludeShared()
        local nextShared = not self.includeShared
        self.includeShared = nextShared
        self:invalidateOverwriteConfirm()

        -- P3.2 B2: Clear snapshot & disable Copy/Save FIRST before ANY fallible call,
        -- then wrap rescan + icon analysis in pcall so even an uncaught exception NEVER leaves stale shared data!
        self.scan = {
            ok = false,
            complete = false,
            err = "rescanning",
            items = {},
            textCount = 0,
            textureCount = 0,
            matchedTotal = 0,
            exportedCount = 0,
            readErrorCount = 1,
            customIcons = {},
            center = self.suggestion and self.suggestion.center or { x = 10680, y = 9850 },
        }
        self.iconAnalysis = { customIcons = {}, requiredIconMods = {}, unattributedIcons = {} }
        self:syncToggleTitles()

        local okRun, nextScan, nextIcons = pcall(function()
            local symAPI = Engine._resolveMapSymbolsAPI(self.mapUI)
            if not symAPI or not self.session then
                return nil, nil
            end
            local sc = Exporter.scanSymbols(symAPI, self.session.ops, { includeShared = nextShared })
            if not sc or not sc.ok or not sc.complete then
                return sc, nil
            end
            local icons = Exporter.analyzeCustomIcons(sc.items)
            return sc, icons
        end)

        if not okRun then
            self.scan.err = tostring(nextScan)
            self.statusMsg = tr("UI_CML_Export_ErrScanFailed", tostring(nextScan))
            self.statusIsError = true
            self:syncToggleTitles()
            return false
        end

        if not nextScan then
            self.scan.err = "symbols API unavailable"
            self.statusMsg = tr("UI_CML_Export_ErrScanFailed", "symbols API unavailable")
            self.statusIsError = true
            self:syncToggleTitles()
            return false
        end

        if not nextScan.ok or not nextScan.complete then
            self.scan.err = nextScan.err or "incomplete scan"
            self.scan.matchedTotal = nextScan.matchedTotal or 0
            self.scan.readErrorCount = nextScan.readErrorCount or 1
            self.scan.center = nextScan.center or self.scan.center
            self.statusMsg = tr("UI_CML_Export_ErrIncomplete", tostring(nextScan.readErrorCount or 1))
            self.statusIsError = true
            self:syncToggleTitles()
            return false
        end

        self.scan = nextScan
        self.iconAnalysis = nextIcons or { customIcons = {}, requiredIconMods = {}, unattributedIcons = {} }
        self.statusMsg = ""
        self.statusIsError = false
        self:syncToggleTitles()
        return true
    end

    function ExportPackWindow:onToggleMinZoom()
        self.applyRecommendedMinZoom = not self.applyRecommendedMinZoom
        self:invalidateOverwriteConfirm()
        self:syncToggleTitles()
    end

    -- Pure JSON export -> Clipboard (I4: never blocked by local storage/budget/conflict; B1/B2: requires complete scan!)
    function ExportPackWindow:onCopyJson()
        self:unfocusAllTextBoxes()
        if not self.scan or not self.scan.ok or not self.scan.complete then
            self.statusMsg = tr("UI_CML_Export_ErrIncomplete", tostring(self.scan and self.scan.readErrorCount or 1))
            self.statusIsError = true
            return false
        end
        local meta = self:collectMeta()
        local jsonStr, err = Exporter.exportToJson(self.scan.items, meta)
        if not jsonStr then
            self.statusMsg = tr("UI_CML_Export_ErrBuild", tostring(err))
            self.statusIsError = true
            return false
        end
        if safeCopyClipboard(jsonStr) then
            self.statusMsg = tr("UI_CML_Export_CopiedOk", self.scan.exportedCount, #jsonStr)
            self.statusIsError = false
            return true
        end
        self.statusMsg = tr("UI_CML_Export_ClipboardFail")
        self.statusIsError = true
        return false
    end

    -- Local Save -> Pure JSON -> previewJsonImport -> Frozen Overwrite Confirm (I4, I5, B1, B2)
    function ExportPackWindow:onSaveLocal()
        self:unfocusAllTextBoxes()
        if not self.scan or not self.scan.ok or not self.scan.complete then
            self:invalidateOverwriteConfirm()
            self.statusMsg = tr("UI_CML_Export_ErrIncomplete", tostring(self.scan and self.scan.readErrorCount or 1))
            self.statusIsError = true
            return false
        end
        local formSig = self:computeFormSignature()

        -- Second click on confirmed overwrite: reuse FROZEN rawJson + expectedFilename + expectedOriginalRaw!
        if self.pendingOverwrite and self.pendingOverwrite.formSig == formSig then
            local frozen = self.pendingOverwrite
            self:invalidateOverwriteConfirm()
            local ok, err, _, savedFname = PackManager.importFromJson(frozen.rawJson, {
                allowOverwrite = true,
                expectedFilename = frozen.expectedFilename,
                expectedOriginalRaw = frozen.expectedOriginalRaw,
            })
            if ok then
                Engine.sync(self.mapUI)
                if self.mapUI and self.mapUI._cmlPackManagerWin then
                    self.mapUI._cmlPackManagerWin:refreshData(frozen.packId)
                end
                self.statusMsg = tr("UI_CML_Export_SavedOk", tostring(savedFname or frozen.packId))
                self.statusIsError = false
                return true
            end
            self.statusMsg = tr("UI_CML_Status_ImportFail", tostring(err))
            self.statusIsError = true
            return false
        end

        self:invalidateOverwriteConfirm()
        local meta = self:collectMeta()
        local jsonStr, buildErr = Exporter.exportToJson(self.scan and self.scan.items or {}, meta)
        if not jsonStr then
            self.statusMsg = tr("UI_CML_Export_ErrBuild", tostring(buildErr))
            self.statusIsError = true
            return false
        end

        local preview = PackManager.previewJsonImport(jsonStr)
        if not preview.ok then
            self.statusMsg = tr("UI_CML_Status_ImportFail", tostring(preview.err))
            self.statusIsError = true
            return false
        end
        if preview.conflictType == "api_conflict" then
            self.statusMsg = tr("UI_CML_Import_ApiConflict")
            self.statusIsError = true
            return false
        end
        if preview.overBudget then
            self.statusMsg = tr("UI_CML_Import_OverBudget")
            self.statusIsError = true
            return false
        end

        if preview.conflictType == "overwrite_file" then
            self.pendingOverwrite = {
                rawJson = jsonStr,
                packId = preview.packId,
                expectedFilename = preview.existingFilename,
                expectedOriginalRaw = preview.existingRawText,
                formSig = formSig,
            }
            if self.saveLocalBtn and self.saveLocalBtn.setTitle then
                self.saveLocalBtn:setTitle(tr("UI_CML_Export_Btn_ConfirmOverwrite"))
            end
            local isEnabled = PackManager.isPackEnabled(preview.packId)
            if isEnabled then
                self.statusMsg = tr("UI_CML_Export_OverwriteEnabledWarn", tostring(preview.existingFilename))
            else
                self.statusMsg = tr("UI_CML_Export_OverwriteConfirmHint", tostring(preview.existingFilename))
            end
            self.statusIsError = false
            return false
        end

        local ok, err, _, savedFname = PackManager.importFromJson(jsonStr, { allowOverwrite = false })
        if ok then
            if self.mapUI and self.mapUI._cmlPackManagerWin then
                self.mapUI._cmlPackManagerWin:refreshData(preview.packId)
            end
            self.statusMsg = tr("UI_CML_Export_SavedOk", tostring(savedFname or preview.packId))
            self.statusIsError = false
            return true
        end
        self.statusMsg = tr("UI_CML_Status_ImportFail", tostring(err))
        self.statusIsError = true
        return false
    end

    function ExportPackWindow:render()
        ISCollapsableWindow.render(self)
        local pad = 14
        local lh = getFontHeight(UIFont.Small) + 4

        local labels = {
            { key = "packId", text = tr("UI_CML_Export_Field_PackId") },
            { key = "packNameCn", text = tr("UI_CML_Export_Field_PackNameCn") },
            { key = "packNameEn", text = tr("UI_CML_Export_Field_PackNameEn") },
            { key = "regionId", text = tr("UI_CML_Export_Field_RegionId") },
            { key = "regionNameCn", text = tr("UI_CML_Export_Field_RegionNameCn") },
            { key = "regionNameEn", text = tr("UI_CML_Export_Field_RegionNameEn") },
            { key = "author", text = tr("UI_CML_Export_Field_Author") },
        }
        for _, row in ipairs(labels) do
            local ry = self.rowY and self.rowY[row.key]
            if ry then
                self:drawText(row.text, pad, ry + 3, 0.9, 0.9, 0.9, 1, UIFont.Small)
            end
        end
        if self.scopeRowY then
            self:drawText(tr("UI_CML_Export_Field_Scope"), pad, self.scopeRowY + 3, 0.9, 0.9, 0.9, 1, UIFont.Small)
        end

        local y = self.summaryY or 310
        local sc = self.scan
        if sc then
            local line1 = tr("UI_CML_Export_SummaryCounts", sc.textCount, sc.textureCount, sc.exportedCount)
            self:drawText(line1, pad, y, 0.78, 0.96, 0.82, 1, UIFont.Small)
            y = y + lh
            if not sc.ok or not sc.complete then
                self:drawText(
                    tr("UI_CML_Export_ErrIncomplete", tostring(sc.readErrorCount or 1)),
                    pad, y, 1.0, 0.4, 0.4, 1, UIFont.Small
                )
                y = y + lh
            end
            if sc.truncated then
                self:drawText(
                    tr("UI_CML_Export_TruncatedWarn", sc.matchedTotal, sc.exportedCount),
                    pad, y, 1.0, 0.78, 0.25, 1, UIFont.Small
                )
                y = y + lh
            end
            local customCount = self.iconAnalysis and #(self.iconAnalysis.customIcons or {}) or 0
            if customCount > 0 then
                local attrCount = #(self.iconAnalysis.requiredIconMods or {})
                local unattrCount = #(self.iconAnalysis.unattributedIcons or {})
                self:drawText(
                    tr("UI_CML_Export_CustomIconsInfo", customCount, attrCount, unattrCount),
                    pad, y, 1.0, 0.85, 0.45, 1, UIFont.Small
                )
                y = y + lh
            end
        end

        if self.statusMsg and self.statusMsg ~= "" then
            local r, g, b = 0.75, 0.95, 0.78
            if self.statusIsError then
                r, g, b = 1.0, 0.42, 0.42
            end
            self:drawText(self.statusMsg, pad, self.height - 62, r, g, b, 1, UIFont.Small)
        end
    end

    function ExportPackWindow:close()
        self:unfocusAllTextBoxes()
        if self.session and self.session.exportModal == self then
            self.session.exportModal = nil
        end
        self:setVisible(false)
        if self.removeFromUIManager then
            self:removeFromUIManager()
        end
    end

    return ExportPackWindow
end

-- =========================================================================
-- 2. Floating Top Selection Toolbar (Rect / Pen / Pan / Close / Undo / Clear / Export / Exit)
-- =========================================================================

local SelectionToolbar = nil

local function buildToolbarClass()
    if SelectionToolbar then
        return SelectionToolbar
    end
    if not ISPanel or not ISButton then
        return nil
    end

    SelectionToolbar = ISPanel:derive("CML_SelectionToolbar")

    function SelectionToolbar:new(x, y, width, height, mapUI, session)
        local o = ISPanel:new(x, y, width, height)
        setmetatable(o, self)
        self.__index = self
        o.mapUI = mapUI
        o.session = session
        o.backgroundColor = { r = 0.08, g = 0.1, b = 0.12, a = 0.9 }
        o.borderColor = { r = 0.35, g = 0.75, b = 0.85, a = 0.9 }
        return o
    end

    function SelectionToolbar:createChildren()
        ISPanel.createChildren(self)
        local x = 8
        local y = 6
        local h = 24
        local function addBtn(w, title, fn)
            local b = ISButton:new(x, y, w, h, title, self, fn)
            b:initialise()
            self:addChild(b)
            x = x + w + 5
            return b
        end

        self.rectBtn = addBtn(72, tr("UI_CML_Sel_ModeRect"), function(t) SelectionTool.setMode(t.mapUI, "rect") end)
        self.penBtn = addBtn(72, tr("UI_CML_Sel_ModePen"), function(t) SelectionTool.setMode(t.mapUI, "pen") end)
        self.panBtn = addBtn(72, tr("UI_CML_Sel_ModePan"), function(t) SelectionTool.setMode(t.mapUI, "pan") end)
        self.closePolyBtn = addBtn(78, tr("UI_CML_Sel_ClosePoly"), function(t) SelectionTool.finalizePenPolygon(t.mapUI) end)
        self.undoBtn = addBtn(62, tr("UI_CML_Sel_Undo"), function(t) SelectionTool.undo(t.mapUI) end)
        self.clearBtn = addBtn(62, tr("UI_CML_Sel_Clear"), function(t) SelectionTool.clear(t.mapUI) end)
        self.exportBtn = addBtn(86, tr("UI_CML_Sel_Export"), function(t) SelectionTool.openExportModal(t.mapUI) end)
        self.exitBtn = addBtn(62, tr("UI_CML_Sel_Exit"), function(t) SelectionTool.stop(t.mapUI) end)

        self:syncButtons()
    end

    function SelectionToolbar:syncButtons()
        local s = self.session
        if not s then return end
        local function mark(active, key)
            return (active and "* " or "") .. tr(key)
        end
        if self.rectBtn then self.rectBtn:setTitle(mark(s.mode == "rect", "UI_CML_Sel_ModeRect")) end
        if self.penBtn then self.penBtn:setTitle(mark(s.mode == "pen", "UI_CML_Sel_ModePen")) end
        if self.panBtn then self.panBtn:setTitle(mark(s.mode == "pan", "UI_CML_Sel_ModePan")) end
        if self.closePolyBtn then self.closePolyBtn:setEnable(#(s.penVertices or {}) >= 3) end
        if self.undoBtn then self.undoBtn:setEnable(#(s.penVertices or {}) > 0 or #(s.ops or {}) > 0) end
        if self.clearBtn then self.clearBtn:setEnable(#(s.penVertices or {}) > 0 or #(s.ops or {}) > 0) end
        -- I2: Allow opening Export Modal whenever a valid selection area exists (#ops > 0),
        -- even if default non-shared scan matched 0 symbols (e.g. player only drew shared notes!).
        if self.exportBtn then self.exportBtn:setEnable(#(s.ops or {}) > 0) end
    end

    function SelectionToolbar:render()
        ISPanel.render(self)
        local s = self.session
        if not s then return end
        local scan = s.cachedScan
        local tCnt = scan and scan.textCount or 0
        local iCnt = scan and scan.textureCount or 0
        local cCnt = scan and #(scan.customIcons or {}) or 0
        local hint
        if s.statusMsg and s.statusMsg ~= "" then
            hint = s.statusMsg
        else
            hint = tr("UI_CML_Sel_StatusBar", tCnt, iCnt, cCnt)
        end
        local r, g, b = 0.85, 0.92, 0.96
        if s.statusIsError then
            r, g, b = 1.0, 0.45, 0.45
        end
        self:drawText(hint, 10, 34, r, g, b, 1, UIFont.Small)
    end

    return SelectionToolbar
end

-- =========================================================================
-- 3. Public Selection Mode Controls
-- =========================================================================

function SelectionTool.setMode(mapUI, mode)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    if mode ~= "rect" and mode ~= "pen" and mode ~= "pan" then
        return false
    end
    clearDragState(s)
    if mode ~= "pen" then
        s.penVertices = {}
    end
    s.mode = mode
    setSessionStatus(s, "", false)
    syncToolbarState(mapUI)
    return true
end

function SelectionTool.start(mapUI)
    mapUI = mapUI or ISWorldMap_instance
    if not mapUI then
        return false
    end
    -- Cleanly deactivate any active vanilla symbol drawing tool so tools never fight (I2)
    if mapUI.symbolsUI and mapUI.symbolsUI.currentTool then
        if type(mapUI.symbolsUI.setCurrentTool) == "function" then
            pcall(function() mapUI.symbolsUI:setCurrentTool(nil) end)
        else
            mapUI.symbolsUI.currentTool = nil
        end
    end
    -- Hide PackManagerWindow so map canvas is unobstructed
    if mapUI._cmlPackManagerWin and mapUI._cmlPackManagerWin:isVisible() then
        mapUI._cmlPackManagerWin:close()
    end
    -- Clear any stale quick-pin click rects immediately (I2)
    mapUI._cmlQuickPinRects = {}
    mapUI._cmlMouseOverPin = nil

    local s = ensureSession(mapUI)
    s.active = true
    s.mode = "rect"
    clearDragState(s)
    s.penVertices = {}
    setSessionStatus(s, "", false)

    local TbCls = buildToolbarClass()
    if TbCls and not s.toolbar then
        local w = 610
        local h = 56
        local x = math.max(12, math.floor(((mapUI.width or 1280) - w) / 2))
        local y = 12
        local tb = TbCls:new(x, y, w, h, mapUI, s)
        tb:initialise()
        mapUI:addChild(tb)
        s.toolbar = tb
    elseif s.toolbar and s.toolbar.setVisible then
        s.toolbar:setVisible(true)
    end

    refreshScanIfNeeded(mapUI, s, true)
    syncToolbarState(mapUI)
    return true
end

function SelectionTool.stop(mapUI)
    local s = getSession(mapUI)
    if not s then
        return false
    end
    if s.exportModal then
        s.exportModal:close()
    end
    clearDragState(s)
    s.penVertices = {}
    s.active = false
    if s.toolbar then
        s.toolbar:setVisible(false)
        if mapUI and mapUI.removeChild then
            pcall(function() mapUI:removeChild(s.toolbar) end)
        end
        s.toolbar = nil
    end
    return true
end

function SelectionTool.undo(mapUI)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    if #s.penVertices > 0 then
        s.penVertices[#s.penVertices] = nil
        syncToolbarState(mapUI)
        return true
    end
    if #s.ops > 0 then
        s.ops[#s.ops] = nil
        invalidateScanCache(s)
        refreshScanIfNeeded(mapUI, s, true)
        syncToolbarState(mapUI)
        return true
    end
    return false
end

function SelectionTool.clear(mapUI)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    clearDragState(s)
    s.penVertices = {}
    s.ops = {}
    invalidateScanCache(s)
    refreshScanIfNeeded(mapUI, s, true)
    setSessionStatus(s, "", false)
    syncToolbarState(mapUI)
    return true
end

function SelectionTool.finalizePenPolygon(mapUI, overrideMod)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false, "selection mode not active"
    end
    if #s.penVertices < 3 then
        setSessionStatus(s, tr("UI_CML_Sel_ErrPolyMin"), true)
        return false, "need at least 3 vertices"
    end
    local modMode = overrideMod or s.penMod or "replace"
    local opMode = (modMode == "sub") and "sub" or "add"
    local op, err = Exporter.makePolyOp(opMode, s.penVertices)
    if not op then
        setSessionStatus(s, tr("UI_CML_Sel_ErrPolyInvalid", tostring(err)), true)
        return false, err
    end
    s.penVertices = {}
    local ok = commitOp(s, modMode, op)
    refreshScanIfNeeded(mapUI, s, true)
    syncToolbarState(mapUI)
    return ok, nil
end

function SelectionTool.openExportModal(mapUI)
    local s = getSession(mapUI)
    if not s or not s.active then
        return nil
    end
    if #(s.ops or {}) == 0 then
        setSessionStatus(s, tr("UI_CML_Export_ErrEmpty"), true)
        return nil
    end
    -- B4 & I2: Always re-scan fresh right before opening Export Modal (allow opening even with 0 non-shared matches
    -- so users who only drew shared notes can toggle "Include My Shared Notes" inside the modal!).
    local freshScan = refreshScanIfNeeded(mapUI, s, true)
    if not freshScan then
        setSessionStatus(s, tr("UI_CML_Export_ErrScanFailed", "symbols API unavailable"), true)
        return nil
    end
    local ModalCls = buildExportModalClass()
    if not ModalCls then
        return nil
    end
    if s.exportModal then
        s.exportModal:close()
    end
    local sw = (getCore and getCore():getScreenWidth()) or (mapUI.width or 1280)
    local sh = (getCore and getCore():getScreenHeight()) or (mapUI.height or 720)
    local mw = math.min(580, sw - 60)
    local mh = math.min(460, sh - 60)
    local mx = math.floor((sw - mw) / 2)
    local my = math.floor((sh - mh) / 2)
    local modal = ModalCls:new(mx, my, mw, mh, mapUI, s, freshScan)
    modal:initialise()
    modal:addToUIManager()
    if modal.bringToTop then
        modal:bringToTop()
    end
    s.exportModal = modal
    return modal
end

-- =========================================================================
-- 4. Overlay Drawing & Live Symbol Outline Rendering (Isometric-Safe)
-- =========================================================================

local function drawWorldLine(mapUI, mapAPI, wx1, wy1, wx2, wy2, a, r, g, b)
    local sx1 = mapAPI:worldToUIX(wx1, wy1)
    local sy1 = mapAPI:worldToUIY(wx1, wy1)
    local sx2 = mapAPI:worldToUIX(wx2, wy2)
    local sy2 = mapAPI:worldToUIY(wx2, wy2)
    if type(sx1) ~= "number" or type(sy1) ~= "number" or type(sx2) ~= "number" or type(sy2) ~= "number" then
        return
    end
    if type(mapUI.drawLine) == "function" then
        mapUI:drawLine(nil, sx1, sy1, sx2, sy2, 2.0, a, r, g, b)
    elseif type(mapUI.drawLine2) == "function" then
        mapUI:drawLine2(sx1, sy1, sx2, sy2, a, r, g, b)
    end
end

local function drawWorldRect(mapUI, mapAPI, x1, y1, x2, y2, a, r, g, b)
    drawWorldLine(mapUI, mapAPI, x1, y1, x2, y1, a, r, g, b)
    drawWorldLine(mapUI, mapAPI, x2, y1, x2, y2, a, r, g, b)
    drawWorldLine(mapUI, mapAPI, x2, y2, x1, y2, a, r, g, b)
    drawWorldLine(mapUI, mapAPI, x1, y2, x1, y1, a, r, g, b)
end

local function drawWorldPoly(mapUI, mapAPI, pts, a, r, g, b)
    local n = #pts
    if n < 2 then return end
    for i = 1, n do
        local p1 = pts[i]
        local p2 = pts[(i % n) + 1]
        drawWorldLine(mapUI, mapAPI, p1.x, p1.y, p2.x, p2.y, a, r, g, b)
    end
end

function SelectionTool.render(mapUI)
    local s = getSession(mapUI)
    if not s or not s.active then
        return
    end
    local mapAPI = mapUI.mapAPI
    if not mapAPI or type(mapAPI.worldToUIX) ~= "function" or type(mapAPI.worldToUIY) ~= "function" then
        return
    end

    -- Keep toolbar horizontally centered if map resized
    if s.toolbar and s.toolbar.setX then
        local desiredX = math.max(12, math.floor(((mapUI.width or 1280) - s.toolbar.width) / 2))
        if s.toolbar.x ~= desiredX then
            s.toolbar:setX(desiredX)
        end
    end

    -- 1. Render committed selection shapes
    for i = 1, #s.ops do
        local op = s.ops[i]
        local r, g, b = 0.25, 0.92, 0.72
        if op.mode == "sub" then
            r, g, b = 1.0, 0.35, 0.35
        end
        if op.kind == "rect" then
            drawWorldRect(mapUI, mapAPI, op.rect.x1, op.rect.y1, op.rect.x2, op.rect.y2, 0.95, r, g, b)
        elseif op.kind == "poly" then
            drawWorldPoly(mapUI, mapAPI, op.points, 0.95, r, g, b)
        end
    end

    -- 2. Render live rubber-band rectangle drag
    if s.dragOwner == "rect" and s.dragStartWorld and s.dragCurWorld then
        local r, g, b = 0.35, 0.85, 1.0
        if s.dragMod == "sub" then
            r, g, b = 1.0, 0.45, 0.35
        end
        drawWorldRect(
            mapUI, mapAPI,
            s.dragStartWorld.x, s.dragStartWorld.y,
            s.dragCurWorld.x, s.dragCurWorld.y,
            0.95, r, g, b
        )
    end

    -- 3. Render in-progress Pen polygon draft + start-vertex snap marker
    if #s.penVertices > 0 then
        local r, g, b = 0.95, 0.85, 0.25
        if s.penMod == "sub" then
            r, g, b = 1.0, 0.4, 0.35
        end
        for i = 1, #s.penVertices - 1 do
            local p1 = s.penVertices[i]
            local p2 = s.penVertices[i + 1]
            drawWorldLine(mapUI, mapAPI, p1.x, p1.y, p2.x, p2.y, 0.95, r, g, b)
        end
        if not SelectionTool.isExportModalOpen(mapUI) and type(mapAPI.uiToWorldX) == "function" then
            local mx = mapUI.getMouseX and mapUI:getMouseX() or -9999
            local my = mapUI.getMouseY and mapUI:getMouseY() or -9999
            local curWx = mapAPI:uiToWorldX(mx, my)
            local curWy = mapAPI:uiToWorldY(mx, my)
            local lastP = s.penVertices[#s.penVertices]
            if curWx and curWy and lastP then
                drawWorldLine(mapUI, mapAPI, lastP.x, lastP.y, curWx, curWy, 0.75, r, g, b)
            end
        end
        -- Draw vertex markers (highlight start vertex larger when >= 3 vertices to hint click-to-close)
        for i = 1, #s.penVertices do
            local p = s.penVertices[i]
            local sx = mapAPI:worldToUIX(p.x, p.y)
            local sy = mapAPI:worldToUIY(p.x, p.y)
            if type(sx) == "number" and type(sy) == "number" and mapUI.drawRect then
                local sz = (i == 1 and #s.penVertices >= 3) and 8 or 5
                local half = math.floor(sz / 2)
                mapUI:drawRect(sx - half, sy - half, sz, sz, 0.95, r, g, b)
            end
        end
    end

    -- 4. Highlight matched symbols via viewport culling + live index & fingerprint verification (B4, Nit 2)
    local scan = refreshScanIfNeeded(mapUI, s, false)
    if scan and #scan.items > 0 then
        local symAPI, symCount = getLiveSymCount(mapUI)
        if symAPI then
            local viewW = mapUI.width or 1920
            local viewH = mapUI.height or 1080
            local margin = 120
            local stale = false
            for i = 1, #scan.items do
                local item = scan.items[i]
                local sx = mapAPI:worldToUIX(item.x, item.y)
                local sy = mapAPI:worldToUIY(item.x, item.y)
                local onScreen = type(sx) == "number" and type(sy) == "number"
                    and sx >= -margin and sx <= (viewW + margin)
                    and sy >= -margin and sy <= (viewH + margin)
                if onScreen then
                    if item.index >= 0 and item.index < symCount then
                        local okS, sym = pcall(function() return symAPI:getSymbolByIndex(item.index) end)
                        if okS and sym then
                            local fp, okFp = SymbolTracker.buildFingerprint(sym)
                            if okFp and item.fp and fp == item.fp then
                                if type(sym.renderOutline) == "function" then
                                    pcall(function() sym:renderOutline(0.2, 0.95, 0.55, 1.0, 2.0) end)
                                end
                            else
                                stale = true
                            end
                        else
                            stale = true
                        end
                    else
                        stale = true
                    end
                end
            end
            if stale then
                invalidateScanCache(s)
            end
        end
    end
    syncToolbarState(mapUI)
end

-- =========================================================================
-- 5. ISWorldMap Event Handlers (Mouse / Wheel / Keys / Close)
-- =========================================================================

local function isPointOverToolbar(session, x, y)
    local tb = session and session.toolbar
    if not tb or not tb:isVisible() then
        return false
    end
    return x >= tb.x and y >= tb.y and x < (tb.x + tb.width) and y < (tb.y + tb.height)
end

function SelectionTool.onWorldMapMouseDown(mapUI, x, y)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    -- Modal lock while ExportPackWindow is open (I2)
    if SelectionTool.isExportModalOpen(mapUI) then
        if s.exportModal.bringToTop then
            s.exportModal:bringToTop()
        end
        return true
    end
    if isPointOverToolbar(s, x, y) then
        return false
    end

    -- Pan mode OR Space held -> pass through to ISWorldMap native drag & lock dragOwner="pan"!
    if s.mode == "pan" or isSpaceHeld() then
        s.dragOwner = "pan"
        return false
    end

    local mapAPI = mapUI.mapAPI
    if not mapAPI or type(mapAPI.uiToWorldX) ~= "function" then
        return true
    end
    local wx = mapAPI:uiToWorldX(x, y)
    local wy = mapAPI:uiToWorldY(x, y)
    local modMode = readModifierMode()

    if s.mode == "rect" then
        s.dragOwner = "rect"
        s.dragMod = modMode
        s.dragStartUiX = x
        s.dragStartUiY = y
        s.dragStartWorld = { x = wx, y = wy }
        s.dragCurWorld = { x = wx, y = wy }
        return true
    elseif s.mode == "pen" then
        if #s.penVertices == 0 then
            s.penMod = modMode
        elseif #s.penVertices >= 3 and type(mapAPI.worldToUIX) == "function" then
            local fx = mapAPI:worldToUIX(s.penVertices[1].x, s.penVertices[1].y)
            local fy = mapAPI:worldToUIY(s.penVertices[1].x, s.penVertices[1].y)
            if type(fx) == "number" and type(fy) == "number" then
                local dx = x - fx
                local dy = y - fy
                if (dx * dx + dy * dy) <= (SelectionTool.CLOSE_VERTEX_RADIUS_PX * SelectionTool.CLOSE_VERTEX_RADIUS_PX) then
                    SelectionTool.finalizePenPolygon(mapUI)
                    return true
                end
            end
        end
        if #s.penVertices >= Exporter.MAX_POLY_VERTICES then
            setSessionStatus(s, tr("UI_CML_Sel_ErrPolyMax", Exporter.MAX_POLY_VERTICES), true)
            return true
        end
        s.penVertices[#s.penVertices + 1] = { x = wx, y = wy }
        setSessionStatus(s, "", false)
        syncToolbarState(mapUI)
        return true
    end
    return false
end

function SelectionTool.onWorldMapMouseMove(mapUI)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    if SelectionTool.isExportModalOpen(mapUI) then
        return true
    end
    if s.dragOwner == "pan" then
        return false -- Let ISWorldMap native drag continue even if Space is released mid-drag!
    end
    if s.dragOwner == "rect" and mapUI.mapAPI and type(mapUI.mapAPI.uiToWorldX) == "function" then
        -- I1: Always use getMouseX()/getMouseY(), NEVER dx/dy!
        local mx = mapUI.getMouseX and mapUI:getMouseX() or 0
        local my = mapUI.getMouseY and mapUI:getMouseY() or 0
        s.dragCurWorld = {
            x = mapUI.mapAPI:uiToWorldX(mx, my),
            y = mapUI.mapAPI:uiToWorldY(mx, my),
        }
        return true
    end
    return false
end

function SelectionTool.onWorldMapMouseUp(mapUI, x, y, isOutside)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    if SelectionTool.isExportModalOpen(mapUI) then
        clearDragState(s)
        return true
    end
    if s.dragOwner == "pan" then
        s.dragOwner = nil
        return false
    end
    if s.dragOwner == "rect" then
        local startW = s.dragStartWorld
        local endW = s.dragCurWorld
        local modMode = s.dragMod
        local sx, sy = s.dragStartUiX, s.dragStartUiY
        clearDragState(s)

        if not isOutside and mapUI.mapAPI and type(mapUI.mapAPI.uiToWorldX) == "function" then
            if type(x) == "number" and type(y) == "number" then
                endW = {
                    x = mapUI.mapAPI:uiToWorldX(x, y),
                    y = mapUI.mapAPI:uiToWorldY(x, y),
                }
            end
        end

        local curUiX = (not isOutside and type(x) == "number") and x or (mapUI.getMouseX and mapUI:getMouseX() or sx)
        local curUiY = (not isOutside and type(y) == "number") and y or (mapUI.getMouseY and mapUI:getMouseY() or sy)
        local movedEnough = math.abs(curUiX - sx) >= SelectionTool.MIN_DRAG_PX
            or math.abs(curUiY - sy) >= SelectionTool.MIN_DRAG_PX

        if movedEnough and startW and endW then
            local opMode = (modMode == "sub") and "sub" or "add"
            local op = Exporter.makeRectOp(opMode, startW.x, startW.y, endW.x, endW.y)
            if op then
                commitOp(s, modMode, op)
                refreshScanIfNeeded(mapUI, s, true)
                syncToolbarState(mapUI)
            end
        end
        return true
    end
    return false
end

function SelectionTool.onWorldMapMouseWheel(mapUI)
    -- Block map zoom wheel while ExportPackWindow modal is open (I2)
    return SelectionTool.isExportModalOpen(mapUI)
end

function SelectionTool.onWorldMapRightMouseDown(mapUI)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    if SelectionTool.isExportModalOpen(mapUI) then
        s.rightDownConsumed = true
        return true
    end
    -- B3: Consume RightMouseDown/Up as a matched pair while Selection Mode is active!
    s.rightDownConsumed = true
    return true
end

function SelectionTool.onWorldMapRightMouseUp(mapUI)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    local wasConsumed = s.rightDownConsumed
    s.rightDownConsumed = false
    if SelectionTool.isExportModalOpen(mapUI) then
        return true
    end
    if s.mode == "pen" and #s.penVertices > 0 then
        SelectionTool.undo(mapUI)
        return true
    end
    return wasConsumed or true
end

local function isBoundMapToggleKey(key)
    if type(getCore) ~= "function" or not KeybindId then
        return false
    end
    local okCore, core = pcall(getCore)
    if not okCore or not core or type(core.isKey) ~= "function" then
        return false
    end
    if KeybindId.MAP then
        local okM, hitM = pcall(function() return core:isKey(KeybindId.MAP, key) end)
        if okM and hitM == true then
            return true
        end
    end
    if KeybindId.TOGGLE_UI then
        local okU, hitU = pcall(function() return core:isKey(KeybindId.TOGGLE_UI, key) end)
        if okU and hitU == true then
            return true
        end
    end
    return false
end

function SelectionTool.isKeyConsumed(mapUI, key)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
    local spaceCode = (Keyboard and Keyboard.KEY_SPACE) or 57
    local retCode = (Keyboard and Keyboard.KEY_RETURN) or 28
    local backCode = (Keyboard and Keyboard.KEY_BACK) or 14
    local cCode = (Keyboard and Keyboard.KEY_C) or 46
    local sCode = (Keyboard and Keyboard.KEY_S) or 31

    if SelectionTool.isExportModalOpen(mapUI) then
        -- I4: Also consume actual bound Map / Toggle UI keys (e.g. M) so pressing M never closes map & loses form!
        return key == escCode or key == cCode or key == sCode or key == spaceCode or isBoundMapToggleKey(key)
    end
    return key == escCode or key == spaceCode or key == retCode or key == backCode
end

-- Returns true if keyPress should be blocked from reaching ISWorldMap (does NOT close on press!)
function SelectionTool.onKeyPress(mapUI, key)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
    local retCode = (Keyboard and Keyboard.KEY_RETURN) or 28
    local backCode = (Keyboard and Keyboard.KEY_BACK) or 14
    local spaceCode = (Keyboard and Keyboard.KEY_SPACE) or 57
    if SelectionTool.isExportModalOpen(mapUI) then
        return true
    end
    if key == escCode or key == retCode or key == backCode or key == spaceCode then
        return true
    end
    return false
end

-- Handles one-layer ESC & Pen shortcuts cleanly on onKeyRelease (B2: debounced against textbox onOtherKey ESC!)
function SelectionTool.onKeyRelease(mapUI, key)
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
    local retCode = (Keyboard and Keyboard.KEY_RETURN) or 28
    local backCode = (Keyboard and Keyboard.KEY_BACK) or 14

    if SelectionTool.isExportModalOpen(mapUI) then
        if key == escCode then
            s.lastEscCloseMs = nowMs()
            s.exportModal:close()
        end
        return true -- Block ALL map hotkeys (C/S/ESC) while ExportPackWindow is open!
    end

    -- B2: If ExportPackWindow was JUST closed by ISTextEntryBox:onOtherKey(ESC) in the same tap, consume without closing next layer!
    if key == escCode and (nowMs() - (s.lastEscCloseMs or -10000)) <= SelectionTool.ESC_DEBOUNCE_MS then
        return true
    end

    if key == escCode then
        if #s.penVertices > 0 then
            s.penVertices = {}
            setSessionStatus(s, "", false)
            syncToolbarState(mapUI)
            return true
        end
        SelectionTool.stop(mapUI)
        return true
    end

    if s.mode == "pen" and key == retCode and #s.penVertices >= 3 then
        SelectionTool.finalizePenPolygon(mapUI)
        return true
    end
    if s.mode == "pen" and key == backCode and #s.penVertices > 0 then
        SelectionTool.undo(mapUI)
        return true
    end
    return false
end

function SelectionTool.closeForWorldMap(mapUI)
    SelectionTool.stop(mapUI)
    if mapUI then
        mapUI._cmlSelectionSession = nil
    end
end

CML.SelectionTool = SelectionTool
CML.startAreaExport = SelectionTool.start
CML.shouldBlockMapRightClick = SelectionTool.shouldBlockMapRightClick

return SelectionTool
