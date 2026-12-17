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
local UIUtil = require("CML_Packs_UIUtil")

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

local getFontHeight = UIUtil.getFontHeight
local measureTextWidth = UIUtil.measureTextWidth
local calcButtonWidth = UIUtil.calcButtonWidth
local truncateText = UIUtil.truncateText
local wrapTextLines = UIUtil.wrapTextLines
local layoutButtonRows = UIUtil.layoutButtonRows

local function ensureOptionalISUI()
    if type(require) == "function" then
        if not ISTickBox then
            pcall(require, "ISUI/ISTickBox")
        end
        if not ISComboBox then
            pcall(require, "ISUI/ISComboBox")
        end
    end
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

local EXPORT_LABEL_KEYS = {
    { key = "packId", textKey = "UI_CML_Export_Field_PackId" },
    { key = "packNameCn", textKey = "UI_CML_Export_Field_PackNameCn" },
    { key = "packNameEn", textKey = "UI_CML_Export_Field_PackNameEn" },
    { key = "regionId", textKey = "UI_CML_Export_Field_RegionId" },
    { key = "regionNameCn", textKey = "UI_CML_Export_Field_RegionNameCn" },
    { key = "regionNameEn", textKey = "UI_CML_Export_Field_RegionNameEn" },
    { key = "author", textKey = "UI_CML_Export_Field_Author" },
    { key = "scope", textKey = "UI_CML_Export_Field_Scope" },
}

local function computeExportModalMetrics(sw, sh)
    ensureOptionalISUI()
    local font = UIFont and UIFont.Small
    local fontH = getFontHeight(font)
    local pad = 16
    local rowH = math.max(26, fontH + 10)
    local rowGap = rowH + 8
    local btnH = math.max(28, fontH + 10)
    local lh = fontH + 5

    local maxLabelW = 0
    for i = 1, #EXPORT_LABEL_KEYS do
        local w = measureTextWidth(font, tr(EXPORT_LABEL_KEYS[i].textKey))
        if w > maxLabelW then
            maxLabelW = w
        end
    end
    local labelW = math.ceil(maxLabelW) + 18

    local scopeBtnW = math.max(
        calcButtonWidth(tr("UI_CML_Export_ScopeVanilla"), 96, 28),
        calcButtonWidth(tr("UI_CML_Export_ScopeMod"), 96, 28)
    )
    local minFieldW = math.max(300, scopeBtnW + 10 + 220)

    local optMaxTextW = math.max(
        measureTextWidth(font, tr("UI_CML_Export_OptShared")),
        measureTextWidth(font, tr("UI_CML_Export_OptMinZoom"))
    )
    local optMinW = math.ceil(optMaxTextW) + math.max(18, fontH) + 42

    local copyBtnW = calcButtonWidth(tr("UI_CML_Export_Btn_CopyJson"), 120, 22)
    local saveBtnW = math.max(
        calcButtonWidth(tr("UI_CML_Export_Btn_SaveLocal"), 120, 22),
        calcButtonWidth(tr("UI_CML_Export_Btn_ConfirmOverwrite"), 120, 22)
    )
    local cancelBtnW = calcButtonWidth(tr("UI_CML_Btn_Cancel"), 84, 22)
    local btnRowMinW = copyBtnW + saveBtnW + cancelBtnW + 28

    local desiredW = math.max(labelW + minFieldW + pad * 2, optMinW + pad * 2, btnRowMinW + pad * 2)
    local mw = math.min(math.max(460, sw - 40), desiredW)
    local innerW = mw - pad * 2

    -- Flow-wrap bottom action buttons so they NEVER shrink below ISButton:new() minimum text width (I1)
    local _, btnBlockH = layoutButtonRows(
        { { w = copyBtnW }, { w = saveBtnW }, { w = cancelBtnW, alignRight = true } },
        pad, 0, innerW, btnH, 10, 6
    )

    local useTickBox = (ISTickBox ~= nil and type(ISTickBox.new) == "function" and type(ISTickBox.addOption) == "function")
    local tickBoxSize = math.max(16, fontH)
    local tickItemH = math.max(tickBoxSize, fontH)
    local optBlockH = useTickBox and (tickItemH * 2 + 16) or (rowH * 2 + 10)

    local estTitleH = math.max(24, fontH + 8)
    local formContentH = 10 + 8 * rowGap + 4 + optBlockH + 8
    local summaryBlockH = lh * 3 + 8
    local statusBlockH = lh * 2 + 6
    local footerBlockH = 10 + summaryBlockH + statusBlockH + btnBlockH + pad
    local desiredH = estTitleH + 8 + formContentH + 6 + footerBlockH
    local mh = math.min(math.max(360, sh - 40), desiredH)

    return {
        mw = mw,
        mh = mh,
        pad = pad,
        fontH = fontH,
        lh = lh,
        rowH = rowH,
        rowGap = rowGap,
        btnH = btnH,
        btnBlockH = btnBlockH,
        summaryBlockH = summaryBlockH,
        statusBlockH = statusBlockH,
        footerBlockH = footerBlockH,
        formContentH = formContentH,
        labelW = labelW,
        scopeBtnW = scopeBtnW,
        copyBtnW = copyBtnW,
        saveBtnW = saveBtnW,
        cancelBtnW = cancelBtnW,
        tickBoxSize = tickBoxSize,
        optBlockH = optBlockH,
    }
end

local function buildExportModalClass()
    if ExportPackWindow then
        return ExportPackWindow
    end
    ensureOptionalISUI()
    if not ISCollapsableWindow or not ISButton or not ISTextEntryBox then
        return nil
    end

    ExportPackWindow = ISCollapsableWindow:derive("CML_ExportPackWindow")

    function ExportPackWindow:new(x, y, width, height, mapUI, session, initialScan, metrics)
        local o = ISCollapsableWindow:new(x, y, width, height)
        setmetatable(o, self)
        self.__index = self
        o.mapUI = mapUI
        o.session = session
        o.scan = initialScan
        o.metrics = metrics or computeExportModalMetrics(width + 40, height + 40)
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
        o.backgroundColor = { r = 0.08, g = 0.09, b = 0.11, a = 0.95 }
        o.borderColor = { r = 0.45, g = 0.50, b = 0.58, a = 0.9 }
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

    function ExportPackWindow:closeOwnedComboPopup()
        local combo = self.modCombo
        if not combo or not combo.expanded then
            return false
        end
        -- I4: ISComboBox.SharedPopup is global; ONLY hidePopup() if this combo owns it!
        local ownsPopup = (combo.popup == nil) or (combo.popup.parentCombo == combo)
        combo.expanded = false
        if ownsPopup and type(combo.hidePopup) == "function" then
            pcall(function() combo:hidePopup() end)
        end
        return ownsPopup
    end

    function ExportPackWindow:handleEscape()
        if self:closeOwnedComboPopup() then
            return true
        end
        if self.session then
            self.session.lastEscCloseMs = nowMs()
        end
        self:close()
        return true
    end

    function ExportPackWindow:attachEntryBox(parent, x, y, w, h, initialVal)
        local box = ISTextEntryBox:new(tostring(initialVal or ""), x, y, w, h)
        box:initialise()
        if box.instantiate then
            box:instantiate()
        end
        local modal = self
        -- B2 + I4: Focused ISTextEntryBox sends ESC to onOtherKey(1); share unified layered ESC handler!
        box.onOtherKey = function(entrySelf, key)
            local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
            if key == escCode then
                if entrySelf.unfocus then
                    pcall(function() entrySelf:unfocus() end)
                end
                modal:handleEscape()
                return
            end
        end
        box.onTextChange = function()
            modal:invalidateOverwriteConfirm()
        end
        parent:addChild(box)
        self.textBoxes[#self.textBoxes + 1] = box
        return box
    end

    function ExportPackWindow:createChildren()
        ISCollapsableWindow.createChildren(self)
        ensureOptionalISUI()

        local m = self.metrics or computeExportModalMetrics(self.width + 40, self.height + 40)
        local pad = m.pad
        local innerW = self.width - pad * 2
        local btnH = m.btnH

        -- I1: Flow-wrap bottom action buttons using true unshrunk widths so ISButton:new() never overlaps!
        local btnSpecs = {
            { w = m.copyBtnW },
            { w = m.saveBtnW },
            { w = m.cancelBtnW, alignRight = true },
        }
        local _, btnBlockH = layoutButtonRows(btnSpecs, pad, 0, innerW, btnH, 10, 6)
        local btnTopY = self.height - pad - btnBlockH
        local btnPos = layoutButtonRows(btnSpecs, pad, btnTopY, innerW, btnH, 10, 6)

        -- I2: Reserve a fixed non-overlapping footer for mandatory warnings + summary + status + buttons!
        local lh = m.lh
        local statusBlockH = lh * 2 + 4
        local summaryBlockH = lh * 3 + 6
        local footerTopY = btnTopY - statusBlockH - summaryBlockH - 12
        local formTopY = self:titleBarHeight() + 8
        local formViewH = math.max(96, footerTopY - formTopY - 4)
        local needsScroll = (m.formContentH > formViewH)
        local scrollReserveW = needsScroll and 16 or 0

        self.layoutPad = pad
        self.layoutRowH = m.rowH
        self.dividerY = footerTopY
        self.summaryY = footerTopY + 6
        self.statusTopY = btnTopY - statusBlockH - 4
        self.btnRowY = btnTopY

        -- Scrollable form container prevents form controls from EVER colliding with footer on short viewports (I2)
        local formParent = self
        local y = formTopY + 6
        if ISPanel and type(ISPanel.new) == "function" then
            local fp = ISPanel:new(0, formTopY, self.width, formViewH)
            fp:initialise()
            if fp.instantiate then
                fp:instantiate()
            end
            fp.background = false
            fp.borderColor = { r = 0, g = 0, b = 0, a = 0 }
            fp.modalOwner = self
            local modal = self
            fp.prerender = function(pSelf)
                ISPanel.prerender(pSelf)
                if type(pSelf.setStencilRect) == "function" then
                    pSelf:setStencilRect(0, 0, pSelf.width, pSelf.height)
                end
                local font = UIFont and UIFont.Small
                local fontH = getFontHeight(font)
                local rowH = modal.layoutRowH or math.max(26, fontH + 10)
                local labelOffsetY = math.max(0, math.floor((rowH - fontH) / 2))
                local labelMaxW = math.max(60, (modal.layoutLabelW or 145) - 10)
                for i = 1, #EXPORT_LABEL_KEYS do
                    local item = EXPORT_LABEL_KEYS[i]
                    local ry = (item.key == "scope") and modal.scopeRowY or (modal.rowY and modal.rowY[item.key])
                    if ry then
                        local txt = truncateText(font, tr(item.textKey), labelMaxW)
                        pSelf:drawText(txt, pad, ry + labelOffsetY, 0.92, 0.93, 0.96, 1, font)
                    end
                end
            end
            fp.render = function(pSelf)
                ISPanel.render(pSelf)
                if type(pSelf.clearStencilRect) == "function" then
                    pSelf:clearStencilRect()
                end
            end
            fp.onMouseWheel = function(pSelf, del)
                if modal.closeOwnedComboPopup then
                    modal:closeOwnedComboPopup()
                end
                if type(pSelf.getYScroll) == "function" and type(pSelf.setYScroll) == "function" then
                    pSelf:setYScroll(pSelf:getYScroll() - del * 36)
                end
                return true
            end
            self:addChild(fp)
            self.formScrollPanel = fp
            formParent = fp
            y = 6
        end

        local contentW = self.width - pad * 2 - scrollReserveW
        local labelW = math.min(m.labelW, math.floor(contentW * 0.46))
        local fieldX = pad + labelW
        local fieldW = math.max(150, contentW - labelW)
        local rowH = m.rowH
        local gap = m.rowGap
        local sug = self.suggestion

        self.layoutLabelW = labelW
        self.rowY = {}
        local function addRow(keyName, initialVal)
            self.rowY[keyName] = y
            local box = self:attachEntryBox(formParent, fieldX, y, fieldW, rowH, initialVal)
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

        -- Scope toggle + Native ISComboBox (wraps onto 2nd row if fieldW too tight for unshrunk scopeBtn!)
        self.scopeRowY = y
        local scopeW = m.scopeBtnW
        local modCtrlX = fieldX + scopeW + 8
        local modCtrlW = fieldW - scopeW - 8
        local modCtrlY = y
        if modCtrlW < 120 then
            modCtrlX = fieldX
            modCtrlW = fieldW
            modCtrlY = y + rowH + 6
        end

        self.scopeBtn = ISButton:new(fieldX, y, scopeW, rowH, "", self, self.onToggleScope)
        self.scopeBtn:initialise()
        formParent:addChild(self.scopeBtn)

        if ISComboBox and type(ISComboBox.new) == "function" then
            local combo = ISComboBox:new(modCtrlX, modCtrlY, modCtrlW, rowH, self, self.onModComboChanged)
            combo:initialise()
            if #self.activatedModChoices > 0 then
                for i, ch in ipairs(self.activatedModChoices) do
                    local optLabel = tostring(ch.displayName) .. " (" .. tostring(ch.id) .. ")"
                    if type(combo.addOptionWithData) == "function" then
                        combo:addOptionWithData(optLabel, i)
                    elseif type(combo.addOption) == "function" then
                        combo:addOption(optLabel)
                    end
                end
                if type(combo.setSelected) == "function" then
                    combo:setSelected(self.selectedModIdx)
                end
            else
                if type(combo.addOption) == "function" then
                    combo:addOption(tr("UI_CML_Export_NoActiveModMaps"))
                end
            end
            formParent:addChild(combo)
            self.modCombo = combo
        else
            self.modCycleBtn = ISButton:new(modCtrlX, modCtrlY, modCtrlW, rowH, "", self, self.onCycleModMap)
            self.modCycleBtn:initialise()
            formParent:addChild(self.modCycleBtn)
        end
        y = modCtrlY + gap + 4

        -- Option toggles: Native 2-row ISTickBox (fallback to 2 stacked full-width buttons)
        if ISTickBox and type(ISTickBox.new) == "function" and type(ISTickBox.addOption) == "function" then
            local tb = ISTickBox:new(pad, y, contentW, m.tickBoxSize, "", self, self.onOptionTickChanged)
            tb:initialise()
            tb.background = false
            tb.borderColor = { r = 0.72, g = 0.76, b = 0.82, a = 0.85 }
            tb.choicesColor = { r = 0.92, g = 0.93, b = 0.95, a = 1.0 }
            tb:addOption(tr("UI_CML_Export_OptShared"), "shared")
            tb:addOption(tr("UI_CML_Export_OptMinZoom"), "minZoom")
            tb:setSelected(1, self.includeShared == true)
            tb:setSelected(2, self.applyRecommendedMinZoom == true)
            formParent:addChild(tb)
            self.optionTickBox = tb
            local tbH = (tb.getHeight and tb:getHeight()) or tb.height or m.optBlockH
            y = y + tbH + 10
        else
            self.sharedBtn = ISButton:new(pad, y, contentW, rowH, "", self, self.onToggleIncludeShared)
            self.sharedBtn:initialise()
            formParent:addChild(self.sharedBtn)
            y = y + rowH + 6

            self.minZoomBtn = ISButton:new(pad, y, contentW, rowH, "", self, self.onToggleMinZoom)
            self.minZoomBtn:initialise()
            formParent:addChild(self.minZoomBtn)
            y = y + rowH + 10
        end

        if self.formScrollPanel then
            self.formContentActualH = y
            if y > formViewH then
                if type(self.formScrollPanel.addScrollBars) == "function" then
                    pcall(function() self.formScrollPanel:addScrollBars() end)
                end
                if type(self.formScrollPanel.setScrollChildren) == "function" then
                    pcall(function() self.formScrollPanel:setScrollChildren(true) end)
                end
                if type(self.formScrollPanel.setScrollHeight) == "function" then
                    pcall(function() self.formScrollPanel:setScrollHeight(y) end)
                end
            end
        end

        -- Bottom action buttons placed by flow-wrap layout
        self.copyJsonBtn = ISButton:new(btnPos[1].x, btnPos[1].y, btnPos[1].w, btnPos[1].h, tr("UI_CML_Export_Btn_CopyJson"), self, self.onCopyJson)
        self.copyJsonBtn:initialise()
        self:addChild(self.copyJsonBtn)

        self.saveLocalBtn = ISButton:new(btnPos[2].x, btnPos[2].y, btnPos[2].w, btnPos[2].h, tr("UI_CML_Export_Btn_SaveLocal"), self, self.onSaveLocal)
        self.saveLocalBtn:initialise()
        self:addChild(self.saveLocalBtn)

        self.cancelBtn = ISButton:new(btnPos[3].x, btnPos[3].y, btnPos[3].w, btnPos[3].h, tr("UI_CML_Btn_Cancel"), self, self.close)
        self.cancelBtn:initialise()
        self:addChild(self.cancelBtn)

        self:syncToggleTitles()
    end

    function ExportPackWindow:syncToggleTitles()
        if self.scopeBtn then
            local scopeLabel = (self.scopeType == "mod") and tr("UI_CML_Export_ScopeMod") or tr("UI_CML_Export_ScopeVanilla")
            self.scopeBtn:setTitle(scopeLabel)
        end
        if self.modCombo then
            local enabled = (self.scopeType == "mod" and #self.activatedModChoices > 0)
            if type(self.modCombo.setEnabled) == "function" then
                self.modCombo:setEnabled(enabled)
            else
                self.modCombo.disabled = not enabled
            end
            if enabled and type(self.modCombo.setSelected) == "function" then
                self.modCombo:setSelected(self.selectedModIdx)
            elseif not enabled then
                self:closeOwnedComboPopup()
            end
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
        if self.optionTickBox and type(self.optionTickBox.setSelected) == "function" then
            self.optionTickBox:setSelected(1, self.includeShared == true)
            self.optionTickBox:setSelected(2, self.applyRecommendedMinZoom == true)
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

    function ExportPackWindow:onModComboChanged(combo)
        if not combo or #self.activatedModChoices == 0 then
            return
        end
        local idx = (type(combo.getSelected) == "function" and combo:getSelected()) or combo.selected or 1
        if idx >= 1 and idx <= #self.activatedModChoices then
            self.selectedModIdx = idx
            self:invalidateOverwriteConfirm()
            self:syncToggleTitles()
        end
    end

    function ExportPackWindow:onOptionTickChanged(index, selected)
        if index == 1 then
            self:onToggleIncludeShared(selected == true)
        elseif index == 2 then
            self:onToggleMinZoom(selected == true)
        end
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

    function ExportPackWindow:onToggleIncludeShared(explicitVal)
        local nextShared
        if type(explicitVal) == "boolean" then
            nextShared = explicitVal
        else
            nextShared = not self.includeShared
        end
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

    function ExportPackWindow:onToggleMinZoom(explicitVal)
        if type(explicitVal) == "boolean" then
            self.applyRecommendedMinZoom = explicitVal
        else
            self.applyRecommendedMinZoom = not self.applyRecommendedMinZoom
        end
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
        local pad = self.layoutPad or 16
        local font = UIFont and UIFont.Small
        local fontH = getFontHeight(font)
        local lh = fontH + 5
        local innerW = self.width - pad * 2

        -- Fallback label rendering when formScrollPanel is unavailable (minimal mock)
        if not self.formScrollPanel then
            local rowH = self.layoutRowH or math.max(26, fontH + 10)
            local labelOffsetY = math.max(0, math.floor((rowH - fontH) / 2))
            local labelMaxW = math.max(60, (self.layoutLabelW or 145) - 10)
            for i = 1, #EXPORT_LABEL_KEYS do
                local item = EXPORT_LABEL_KEYS[i]
                local ry = (item.key == "scope") and self.scopeRowY or (self.rowY and self.rowY[item.key])
                if ry then
                    local txt = truncateText(font, tr(item.textKey), labelMaxW)
                    self:drawText(txt, pad, ry + labelOffsetY, 0.92, 0.93, 0.96, 1, font)
                end
            end
        end

        if self.dividerY and self.drawRect then
            self:drawRect(pad, self.dividerY, innerW, 1, 0.45, 0.55, 0.62, 0.72)
        end

        local statusTopY = self.statusTopY or ((self.btnRowY or (self.height - 44)) - lh * 2 - 6)
        local y = self.summaryY or ((self.dividerY or 300) + 6)
        local function drawLine(text, r, g, b, maxLines)
            local lines = wrapTextLines(font, text, innerW, maxLines or 1)
            for li = 1, #lines do
                if y + fontH > statusTopY then
                    return
                end
                self:drawText(lines[li], pad, y, r, g, b, 1, font)
                y = y + lh
            end
        end

        -- I2: Prioritize critical warnings (incomplete scan / 2000-symbol truncation) FIRST so they can NEVER be clipped!
        local sc = self.scan
        if sc then
            if not sc.ok or not sc.complete then
                drawLine(tr("UI_CML_Export_ErrIncomplete", tostring(sc.readErrorCount or 1)), 1.0, 0.42, 0.42, 2)
            end
            if sc.truncated then
                drawLine(tr("UI_CML_Export_TruncatedWarn", sc.matchedTotal, sc.exportedCount), 1.0, 0.78, 0.25, 2)
            end
            drawLine(tr("UI_CML_Export_SummaryCounts", sc.textCount, sc.textureCount, sc.exportedCount), 0.78, 0.96, 0.82, 1)
            local customCount = self.iconAnalysis and #(self.iconAnalysis.customIcons or {}) or 0
            if customCount > 0 then
                local attrCount = #(self.iconAnalysis.requiredIconMods or {})
                local unattrCount = #(self.iconAnalysis.unattributedIcons or {})
                drawLine(tr("UI_CML_Export_CustomIconsInfo", customCount, attrCount, unattrCount), 1.0, 0.85, 0.45, 1)
            end
        end

        if self.statusMsg and self.statusMsg ~= "" then
            local r, g, b = 0.75, 0.95, 0.78
            if self.statusIsError then
                r, g, b = 1.0, 0.45, 0.45
            end
            local sLines = wrapTextLines(font, self.statusMsg, innerW, 2)
            local sy = statusTopY + 2
            for li = 1, #sLines do
                self:drawText(sLines[li], pad, sy, r, g, b, 1, font)
                sy = sy + lh
            end
        end
    end

    function ExportPackWindow:close()
        self:unfocusAllTextBoxes()
        self:closeOwnedComboPopup()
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

local TOOLBAR_BTN_DEFS = {
    { field = "rectBtn", key = "UI_CML_Sel_ModeRect", activePrefix = true, minW = 62 },
    { field = "penBtn", key = "UI_CML_Sel_ModePen", activePrefix = true, minW = 62 },
    { field = "panBtn", key = "UI_CML_Sel_ModePan", activePrefix = true, minW = 62 },
    { field = "closePolyBtn", key = "UI_CML_Sel_ClosePoly", activePrefix = false, minW = 64 },
    { field = "undoBtn", key = "UI_CML_Sel_Undo", activePrefix = false, minW = 54 },
    { field = "clearBtn", key = "UI_CML_Sel_Clear", activePrefix = false, minW = 54 },
    { field = "exportBtn", key = "UI_CML_Sel_Export", activePrefix = false, minW = 74 },
    { field = "exitBtn", key = "UI_CML_Sel_Exit", activePrefix = false, minW = 54 },
}

local function computeToolbarMetrics(mapWidth)
    local font = UIFont and UIFont.Small
    local fontH = getFontHeight(font)
    local padX = 10
    local padY = 8
    local btnGapX = 6
    local btnGapY = 6
    local btnH = math.max(26, fontH + 10)
    local specs = {}
    local singleRowNeedW = 0
    for i = 1, #TOOLBAR_BTN_DEFS do
        local def = TOOLBAR_BTN_DEFS[i]
        local sample = (def.activePrefix and "* " or "") .. tr(def.key)
        local w = calcButtonWidth(sample, def.minW, 18)
        specs[i] = { w = w }
        singleRowNeedW = singleRowNeedW + w + ((i > 1) and btnGapX or 0)
    end

    local maxAllowedW = math.max(360, (mapWidth or 1280) - 24)
    local rawTotalW = padX * 2 + singleRowNeedW
    local totalW = math.min(maxAllowedW, rawTotalW)
    local availW = totalW - padX * 2

    -- I1: Flow-wrap toolbar buttons onto multiple rows instead of shrinking below ISButton minimum width!
    local placements, btnBlockH = layoutButtonRows(specs, padX, padY, availW, btnH, btnGapX, btnGapY)
    -- Tighten totalW to actual max row right edge if wrapped
    local maxRight = 0
    for i = 1, #placements do
        local r = placements[i].x + placements[i].w
        if r > maxRight then
            maxRight = r
        end
    end
    totalW = math.min(maxAllowedW, math.max(math.min(maxAllowedW, 420), maxRight + padX))

    local statusY = padY + btnBlockH + 7
    local totalH = statusY + fontH + padY
    return {
        w = totalW,
        h = totalH,
        padX = padX,
        padY = padY,
        btnH = btnH,
        statusY = statusY,
        placements = placements,
    }
end

local function buildToolbarClass()
    if SelectionToolbar then
        return SelectionToolbar
    end
    if not ISPanel or not ISButton then
        return nil
    end

    SelectionToolbar = ISPanel:derive("CML_SelectionToolbar")

    function SelectionToolbar:new(x, y, width, height, mapUI, session, metrics)
        local o = ISPanel:new(x, y, width, height)
        setmetatable(o, self)
        self.__index = self
        o.mapUI = mapUI
        o.session = session
        o.metrics = metrics or computeToolbarMetrics(mapUI and mapUI.width or 1280)
        o.backgroundColor = { r = 0.08, g = 0.1, b = 0.13, a = 0.94 }
        o.borderColor = { r = 0.38, g = 0.75, b = 0.86, a = 0.92 }
        return o
    end

    function SelectionToolbar:createChildren()
        ISPanel.createChildren(self)
        local m = self.metrics or computeToolbarMetrics(self.mapUI and self.mapUI.width or 1280)
        local function addBtn(idx, title, fn)
            local p = m.placements[idx] or { x = 10, y = 8, w = 68, h = m.btnH }
            local b = ISButton:new(p.x, p.y, p.w, p.h, title, self, fn)
            b:initialise()
            self:addChild(b)
            return b
        end

        self.rectBtn = addBtn(1, tr("UI_CML_Sel_ModeRect"), function(t) SelectionTool.setMode(t.mapUI, "rect") end)
        self.penBtn = addBtn(2, tr("UI_CML_Sel_ModePen"), function(t) SelectionTool.setMode(t.mapUI, "pen") end)
        self.panBtn = addBtn(3, tr("UI_CML_Sel_ModePan"), function(t) SelectionTool.setMode(t.mapUI, "pan") end)
        self.closePolyBtn = addBtn(4, tr("UI_CML_Sel_ClosePoly"), function(t) SelectionTool.finalizePenPolygon(t.mapUI) end)
        self.undoBtn = addBtn(5, tr("UI_CML_Sel_Undo"), function(t) SelectionTool.undo(t.mapUI) end)
        self.clearBtn = addBtn(6, tr("UI_CML_Sel_Clear"), function(t) SelectionTool.clear(t.mapUI) end)
        self.exportBtn = addBtn(7, tr("UI_CML_Sel_Export"), function(t) SelectionTool.openExportModal(t.mapUI) end)
        self.exitBtn = addBtn(8, tr("UI_CML_Sel_Exit"), function(t) SelectionTool.stop(t.mapUI) end)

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
        local r, g, b = 0.88, 0.93, 0.97
        if s.statusIsError then
            r, g, b = 1.0, 0.45, 0.45
        end
        local font = UIFont and UIFont.Small
        local padX = (self.metrics and self.metrics.padX) or 10
        local statusY = (self.metrics and self.metrics.statusY) or 36
        local safeText = truncateText(font, hint, self.width - padX * 2)
        self:drawText(safeText, padX, statusY, r, g, b, 1, font)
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
    -- Clear any stale quick-pin click rects & hover state immediately (I2, I3)
    mapUI._cmlQuickPinRects = {}
    mapUI._cmlMouseOverPin = nil
    mapUI._cmlExpandedPinKey = nil
    mapUI._cmlExpandedPinRect = nil
    mapUI._cmlExpandedPinAnchor = nil

    local s = ensureSession(mapUI)
    s.active = true
    s.mode = "rect"
    clearDragState(s)
    s.penVertices = {}
    setSessionStatus(s, "", false)

    local TbCls = buildToolbarClass()
    if TbCls and not s.toolbar then
        local metrics = computeToolbarMetrics(mapUI.width or 1280)
        local x = math.max(12, math.floor(((mapUI.width or 1280) - metrics.w) / 2))
        local y = 12
        local tb = TbCls:new(x, y, metrics.w, metrics.h, mapUI, s, metrics)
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
    local metrics = computeExportModalMetrics(sw, sh)
    local mw = metrics.mw
    local mh = metrics.mh
    local mx = math.max(12, math.floor((sw - mw) / 2))
    local my = math.max(12, math.floor((sh - mh) / 2))
    local modal = ModalCls:new(mx, my, mw, mh, mapUI, s, freshScan, metrics)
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
            s.exportModal:handleEscape()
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
