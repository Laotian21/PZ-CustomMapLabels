local uiText=require("CML_GlyphFallback").translate
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Frame=require("CML_DialogFrame")
local Visibility = require("CML_MapVisibility")
-- CustomMapLabels_Packs P3b + P3c -- Interactive Area Selection Overlay, Toolbar & Export Pack Modal
-- Features:
--   * Explicit gesture lifecycle (rect / pen / pan + Space temp-pan + locked Shift/Alt modifiers at MouseDown)
--   * Isometric-safe world-space shape rendering via ISUIElement:drawLine + live symbol:renderOutline
--   * Pure-Lua snapshot cache (NEVER retains Java WorldMapBaseSymbolV2 across frames; verifies fingerprint on render)
--   * Export modal with ISTextEntryBox onOtherKey ESC handling, auto-detected scope/town/mod attribution,
--     pure Clipboard JSON export (independent of local disk), and frozen-snapshot local overwrite confirmation
-- Pure ASCII source code. All user-facing Chinese/English labels come from Translate/{CN,EN}/UI.json via getText().

local Exporter = require("CML_PackExporter")
local ConflictUI = require("CML_ConflictUI")
local Mixed = require("CML_MixedExport")
local Json = require("CML_Json")
local PackManager = require("CML_PackManager")
local Storage = require("CML_Storage")
local Schema = require("CML_PackSchema")
local Engine = require("CML_Engine")
local SymbolTracker = require("CML_SymbolTracker")
local UIUtil = require("CML_Packs_UIUtil")
local Pan = require("CML_MapPan")
local Areas = require("CML_CoverageAreas")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local SelectionTool = CML.SelectionTool or {}

SelectionTool.CLOSE_VERTEX_RADIUS_PX = 14
SelectionTool.MIN_DRAG_PX = 4
SelectionTool.SCAN_THROTTLE_MS = 120
SelectionTool.ESC_DEBOUNCE_MS = 120

local function tr(key, ...)
    if type(getText) == "function" then
        local ok, val = pcall((key=="UI_CML_Export_FullMapName" or key=="UI_CML_Export_OtherAreas") and getText or uiText, key, ...)
        if ok and type(val) == "string" then
            return val
        end
    end
    return key
end

local function buildError(why)
    if type(why)=="string" and why:sub(1,7)=="UI_CML_" then return tr(why) end
    return tr("UI_CML_Export_ErrBuild", tostring(why))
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

local singleLine = require("CML_Registry").singleLine
local getFontHeight = UIUtil.getFontHeight
local measureTextWidth = UIUtil.measureTextWidth
local calcButtonWidth = UIUtil.calcButtonWidth
local truncateText = UIUtil.truncateText
local wrapTextLines = UIUtil.wrapTextLines
local layoutButtonRows = UIUtil.layoutButtonRows

-- Native combo rows have a fixed line height. Keep display formatting
-- separate from selection identity and from the exported map annotations.
local function mapCaption(ch, width)
    local title = singleLine(ch.displayName or ch.id)
    local id = singleLine(ch.id)
    local full = title == id and id or (title .. " (" .. id .. ")")
    local shown = truncateText(UIFont.Small, full, width)
    return shown, shown ~= full and full or nil
end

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

function SelectionTool.isEditingAreas(mapUI)
    local s=getSession(mapUI)
    return s~=nil and s.active==true and s.area~=nil
end

function SelectionTool.isExportModalOpen(mapUI)
    local s = getSession(mapUI)
    if not s then return false end
    local modal=s.exportModal
    return s.sharing==true or (modal~=nil and
        (ConflictUI.isOpen(modal) or ConflictUI.isLocating(modal) or modal:isVisible()==true))
end

function SelectionTool.hasReview(mapUI)
    local s=getSession(mapUI)
    local modal=s and s.exportModal
    return modal~=nil and (ConflictUI.isOpen(modal) or ConflictUI.isLocating(modal))
end

local function canvasBusy(ui)
    return CML.isCanvasEditing and CML.isCanvasEditing(ui)
end

-- Rebuild bounds as well as vertices. The live selection, v1 snapshot and
-- canvas dialog must never share mutable geometry.
local function snapshotOps(ops,addOnly)
    if type(ops)~="table" or #ops==0 or #ops>Exporter.MAX_OPS then return nil end
    for k in pairs(ops) do
        if type(k)~="number" or k<1 or k>#ops or k~=math.floor(k) then return nil end
    end
    local copy={}
    for i=1,#ops do
        local op=ops[i]
        if type(op)~="table" or (addOnly and op.mode~="add") then return nil end
        if op.kind=="rect" and type(op.rect)=="table" then
            local r=op.rect
            if r.x1==r.x2 or r.y1==r.y2 then return nil end
            copy[i]=Exporter.makeRectOp(op.mode,r.x1,r.y1,r.x2,r.y2)
        elseif op.kind=="poly" then copy[i]=Exporter.makePolyOp(op.mode,op.points) end
        if not copy[i] then return nil end
    end
    return copy
end

function SelectionTool.hasActivePenDraft(mapUI)
    local s = getSession(mapUI)
    return s ~= nil and s.active == true and s.penVertices ~= nil and #s.penVertices > 0
end

function SelectionTool.shouldBlockMapRightClick(mapUI)
    return (mapUI and (mapUI._cmlStyle~=nil or mapUI._cmlDesk~=nil)) or SelectionTool.isExportModalOpen(mapUI) or SelectionTool.isActive(mapUI)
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
    session.middlePan = nil
    session.dragOwner = nil
    session.dragStartWorld = nil
    session.dragCurWorld = nil
    session.rightDownConsumed = false
end

-- Visibility is independent of ownership. Preserve the area transaction,
-- committed geometry, pen draft and modal. Drop only an in-flight gesture.
local function suspended(mapUI)
    local s=getSession(mapUI)
    if not s or not s.active or not (Visibility.paused(mapUI) or Visibility.hidden(s.toolbar)) then
        return false
    end
    clearDragState(s)
    Pan.reset(s)
    return not SelectionTool.isExportModalOpen(mapUI)
end

local function commitOp(session, modMode, op)
    if not op then
        return false
    end
    if session.area and op.kind=="rect" and (op.rect.x1==op.rect.x2 or op.rect.y1==op.rect.y2) then
        setSessionStatus(session,tr("UI_CML_Area_Empty"),true)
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

local function refreshScanIfNeeded(mapUI, session, force,freeze)
    if session.area then
        if force then Areas.refresh(session) end
        return nil
    end
    local symAPI, cnt = getLiveSymCount(mapUI)
    if not symAPI then
        return nil
    end
    local t = nowMs()
    local need = force
        or session.cachedScan == nil
        or session.cachedRev ~= session.revision
        or session.cachedSymCount ~= cnt
        or session.cachedApi ~= symAPI
    if freeze then
        return Exporter.scanSymbols(symAPI,session.ops,{includeShared=false,skipFingerprint=true})
    end
    if not need then
        if session.cachedScan.pending then
            Exporter.previewStep(symAPI,session.ops,cnt,session.cachedScan,nowMs)
        end
        return session.cachedScan
    end
    if not force and session.dragOwner == "rect" and (t - (session.cachedScanMs or 0)) < SelectionTool.SCAN_THROTTLE_MS then
        return session.cachedScan
    end
    local scan
    if cnt>48 and #session.ops>0 then
        scan=Exporter.previewStep(symAPI,session.ops,cnt,nil,nowMs)
    else
        scan=Exporter.scanSymbols(symAPI,session.ops,{includeShared=false})
        scan.dense=scan.matchedTotal>Exporter.OUTLINE_LIMIT
    end
    session.cachedScan = scan
    session.cachedRev = session.revision
    session.cachedSymCount = cnt
    session.cachedApi = symAPI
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
    { key = "target", textKey = "UI_CML_Export_Field_Target" },
    { key = "source", textKey = "UI_CML_Export_Field_Source" },
    { key = "packId", textKey = "UI_CML_Export_Field_PackId" },
    { key = "packNameCn", textKey = "UI_CML_Export_Field_PackNameCn" },
    { key = "packNameEn", textKey = "UI_CML_Export_Field_PackNameEn" },
    { key = "regionId", textKey = "UI_CML_Export_Field_RegionId" },
    { key = "regionNameCn", textKey = "UI_CML_Export_Field_RegionNameCn" },
    { key = "regionNameEn", textKey = "UI_CML_Export_Field_RegionNameEn" },
    { key = "author", textKey = "UI_CML_Export_Field_Author" },
    { key = "scope", textKey = "UI_CML_Export_Field_Scope" },
    { key = "extraIconWid", textKey = "UI_CML_Export_Field_ExtraIconWid" },
}

local function computeExportModalMetrics(sw, sh, fullMapMode)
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
        calcButtonWidth(tr("UI_CML_Export_ScopeGlobal"), 96, 28),
        calcButtonWidth(tr("UI_CML_Export_ScopeGrouped"), 96, 28),
        calcButtonWidth(tr("UI_CML_Export_ScopeMod"), 96, 28)
    )
    local targetBtnW = math.max(
        calcButtonWidth(tr("UI_CML_Export_TargetNew"), 96, 28),
        calcButtonWidth(tr("UI_CML_Export_TargetUpdate"), 96, 28)
    )
    local minFieldW = math.max(320, math.max(scopeBtnW, targetBtnW) + 10 + 230)

    local optMaxTextW = math.max(
        measureTextWidth(font, tr("UI_CML_Export_OptShared")),
        measureTextWidth(font, tr("UI_CML_Export_OptMinZoom")),
        fullMapMode and measureTextWidth(font, tr("UI_CML_Export_OptAutoGroup")) or 0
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

    local optCount = fullMapMode and 3 or 2
    local useTickBox = (ISTickBox ~= nil and type(ISTickBox.new) == "function" and type(ISTickBox.addOption) == "function")
    local tickBoxSize = math.max(16, fontH)
    local tickItemH = math.max(tickBoxSize, fontH)
    local optBlockH = useTickBox and (tickItemH * optCount + (optCount - 1) * 10 + 10) or (rowH * optCount + (optCount - 1) * 6 + 6)

    local estTitleH = Theme.isClassic() and math.max(24, fontH + 8) or math.max(32, fontH + 12)
    local formContentH = 10 + #EXPORT_LABEL_KEYS * (rowGap + fontH + 5) + 4 + optBlockH + 10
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
        targetBtnW = targetBtnW,
        copyBtnW = copyBtnW,
        saveBtnW = saveBtnW,
        cancelBtnW = cancelBtnW,
        tickBoxSize = tickBoxSize,
        optBlockH = optBlockH,
    }
end

-- B1: Bind pack + normalized rawText atomically from the EXACT SAME PackManager entry
-- (never reads a potentially newer disk file into an older in-memory pack!).
local function loadExistingPacksWithSnapshots()
    local packs = PackManager.getPacks() or {}
    local out = {}
    for i = 1, #packs do
        local ent = packs[i]
        local fname = (type(ent.sourceId) == "string" and ent.sourceId ~= "") and ent.sourceId or ent.filename
        local rawSnap = (ent.source == "file" and type(ent.rawText) == "string") and ent.rawText or nil
        local rawOk = (ent.source ~= "file") or (rawSnap ~= nil)
        out[#out + 1] = {
            packId = ent.packId,
            source = ent.source,
            sourceId = ent.sourceId,
            filename = fname,
            pack = ent.pack,
            generation = ent.generation,
            rawSnapshot = rawSnap,
            rawSnapshotOk = rawOk,
        }
    end
    return out
end

-- Suggest an unused ID. Explicit IDs still use the normal overwrite checks.
local function unusedPackId(root,entries)
    local used={}
    for _,entry in ipairs(entries) do used[entry.packId:lower()]=true end
    local id,suffix=root,1
    while used[id:lower()] do
        suffix=suffix+1
        id=root.."_"..tostring(suffix)
    end
    return id
end

local function shareCanvas(ui,s,modal,ops,packJson,validatePack,sources)
    if s.sharing or not CML.openCanvasShare or canvasBusy(ui) then return false end
    local region
    if ops then
        local frozen=snapshotOps(ops)
        if not frozen then return false,"UI_CML_CanvasShareUI_InvalidRegion" end
        region={ops=frozen}
    end
    if modal then
        modal:unfocusAllTextBoxes()
        modal:closeOwnedComboPopup()
        modal:invalidateOverwriteConfirm()
        modal:setVisible(false)
    end
    local finished=false
    local function restore()
        if finished then return end
        finished=true
        s.sharing=nil
        if getSession(ui)~=s then return end
        s.lastEscCloseMs=nowMs()
        if modal and s.exportModal==modal then
            modal.fieldEscapeAt=s.lastEscCloseMs
            modal:setVisible(true)
            if modal.bringToTop then modal:bringToTop() end
        end
    end
    local called,ok,err=pcall(CML.openCanvasShare,ui,{region=region,packJson=packJson,includePack=packJson~=nil,validatePack=validatePack,sources=sources,onClose=restore})
    if not called then restore() return false,"UI_CML_CanvasShareUI_Unavailable" end
    if not ok then restore() return false,err end
    if not finished then s.sharing=true end
    return true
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

    function ExportPackWindow:new(x, y, width, height, mapUI, session, initialScan, metrics, opts)
        opts = opts or {}
        local o = ISCollapsableWindow:new(x, y, width, height)
        setmetatable(o, self)
        self.__index = self
        o.mapUI = mapUI
        o.session = session
        o.fullMapMode = opts.fullMap == true
        if not o.fullMapMode then o.frozenOps=snapshotOps(session.ops) end
        o.playerScan = initialScan
        o.scan = initialScan
        o.metrics = metrics or computeExportModalMetrics(width + 40, height + 40, o.fullMapMode)
        o.includeShared = false
        o.applyRecommendedMinZoom = (initialScan and initialScan.exportedCount >= Exporter.DENSE_SYMBOL_THRESHOLD) or false
        o.autoGroupFullMap = false
        o.existingPacks = loadExistingPacksWithSnapshots()
        o.targetMode = "new" -- "new" | "update"
        o.selectedBasePackIdx = 1
        o.selectedBaseRegionIdx = 1
        o.sourceMode = "player_only" -- "player_only" | "merge_pack" | "pack_only"
        o.exportVersion = "1.0.0"
        o.scopeModifiedByUser = false
        o.fallbackScopeModIds = nil
        o.fallbackScopeWorkshopId = ""
        o.multiRegions = nil
        local active=Engine.buildActivatedModsIndex()
        o.activatedModChoices = Exporter.getActivatedModMapChoices(active)
        o.selectedModIdx = 1
        local center=initialScan and initialScan.center
        if o.fullMapMode then
            o.suggestion=Exporter.suggestFullMap(center,tr("UI_CML_Export_FullMapName"))
            o.suggestion.packId=unusedPackId(o.suggestion.packId,o.existingPacks)
        else
            o.suggestion=Exporter.suggestScopeFromCenter(
                center and center.x or 10680,center and center.y or 9850,active)
        end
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
        o.lastUnattributedKey = table.concat((o.iconAnalysis and o.iconAnalysis.unattributedIcons) or {}, ",")
        o.pendingOverwrite = nil -- Frozen { rawJson, expectedFilename, expectedOriginalRaw, formSig } (I5)
        o.statusMsg = ""
        o.statusIsError = false
        o.textBoxes = {}
        o.title = o.fullMapMode and tr("UI_CML_Export_FullMapModalTitle") or tr("UI_CML_Export_ModalTitle")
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
                UIUtil.paint(self.saveLocalBtn,"primary")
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

    function ExportPackWindow:writeBoxText(box, text)
        if not box then return end
        local val = tostring(text or "")
        if type(box.setText) == "function" then
            pcall(function() box:setText(val) end)
        else
            box.title = val
        end
    end

    function ExportPackWindow:getSelectedBasePackEntry()
        if (self.targetMode == "new" and self.sourceMode == "player_only") or #(self.existingPacks or {}) == 0 then
            return nil
        end
        return self.existingPacks[self.selectedBasePackIdx]
    end

    function ExportPackWindow:getSelectedBaseRegion()
        local entry = self:getSelectedBasePackEntry()
        if not entry or not entry.pack or not entry.pack.regions or #entry.pack.regions == 0 then
            return nil
        end
        local idx = self.selectedBaseRegionIdx or 1
        if idx < 1 or idx > #entry.pack.regions then
            idx = 1
        end
        return entry.pack.regions[idx]
    end

    function ExportPackWindow:applySelectedBasePackToForm()
        local entry = self:getSelectedBasePackEntry()
        if not entry or not entry.pack then
            local sug = self.suggestion
            self.exportVersion = "1.0.0"
            self.scopeModifiedByUser = false
            self.fallbackScopeModIds = nil
            self.fallbackScopeWorkshopId = ""
            self:writeBoxText(self.packIdBox, sug.packId)
            self:writeBoxText(self.packNameCnBox, sug.packNameCn)
            self:writeBoxText(self.packNameEnBox, sug.packNameEn)
            self:writeBoxText(self.regionIdBox, sug.regionId)
            self:writeBoxText(self.regionNameCnBox, sug.regionNameCn)
            self:writeBoxText(self.regionNameEnBox, sug.regionNameEn)
            self:writeBoxText(self.authorBox, "")
            self.scopeType = sug.scopeType or "vanilla"
            self.selectedModIdx = (#(self.activatedModChoices or {}) > 0) and 1 or nil
            if self.scopeType == "mod" and self.selectedModIdx then
                for i, ch in ipairs(self.activatedModChoices) do
                    if ch.id == sug.regionId then
                        self.selectedModIdx = i
                        break
                    end
                end
            end
            return
        end

        local pk = entry.pack
        local isApi = (entry.source == "api")
        local nextPackId = isApi and (tostring(pk.packId) .. "_local") or tostring(pk.packId)
        local pEn = (type(pk.name) == "table" and pk.name.en) or tostring(pk.name or pk.packId)
        local pCn = (type(pk.name) == "table" and pk.name.cn) or pEn
        self.exportVersion = Exporter.bumpPatchVersion(pk.version)
        self:writeBoxText(self.packIdBox, nextPackId)
        self:writeBoxText(self.packNameCnBox, pCn)
        self:writeBoxText(self.packNameEnBox, pEn)
        self:writeBoxText(self.authorBox, pk.author or "")

        if isApi then
            self.statusMsg = tr("UI_CML_Export_ApiBaseHint")
            self.statusIsError = false
        end

        local reg = self:getSelectedBaseRegion()
        if reg then
            local rEn = (type(reg.name) == "table" and reg.name.en) or tostring(reg.name or reg.id)
            local rCn = (type(reg.name) == "table" and reg.name.cn) or rEn
            self:writeBoxText(self.regionIdBox, reg.id)
            self:writeBoxText(self.regionNameCnBox, rCn)
            self:writeBoxText(self.regionNameEnBox, rEn)

            -- B3: Preserve complete original modIds & workshopId unless user explicitly changes scope/mod!
            self.scopeModifiedByUser = false
            if reg.scope and reg.scope.type == "mod" then
                self.scopeType = "mod"
                self.fallbackScopeModIds = {}
                for i = 1, #(reg.scope.modIds or {}) do
                    self.fallbackScopeModIds[i] = reg.scope.modIds[i]
                end
                self.fallbackScopeWorkshopId = reg.scope.workshopId or ""
                -- Explicitly clear selectedModIdx when no active mod matches (NEVER leave stale idx=1!)
                local matchedIdx = nil
                for i, ch in ipairs(self.activatedModChoices or {}) do
                    if ch.id == reg.id then
                        matchedIdx = i
                        break
                    end
                    for _, cm in ipairs(ch.modIds or {}) do
                        for _, rm in ipairs(reg.scope.modIds or {}) do
                            if cm == rm then
                                matchedIdx = i
                                break
                            end
                        end
                        if matchedIdx then break end
                    end
                    if matchedIdx then break end
                end
                self.selectedModIdx = matchedIdx
            else
                self.scopeType = (reg.scope and reg.scope.type) or "vanilla"
                self.fallbackScopeModIds = nil
                self.fallbackScopeWorkshopId = ""
            end
        end
    end

    -- B1 + B2 + I1: Refresh existingPacks + snapshots after saving, preferring the ACTUALLY saved packId & regionId
    -- so consecutive updates (including API->_local clones & renamed regions) always build on the just-saved pack!
    function ExportPackWindow:refreshExistingPacksAfterSave(savedPackId, savedRegionId)
        local prevEntry = self:getSelectedBasePackEntry()
        if self.targetMode == "new" and prevEntry then
            -- A newly saved output must never become its own source.
            savedPackId, savedRegionId = nil, nil
        end
        local prevRegion = self:getSelectedBaseRegion()
        local desiredPackId = (type(savedPackId) == "string" and savedPackId ~= "") and savedPackId
            or (prevEntry and prevEntry.packId) or nil
        local desiredRegId = (type(savedRegionId) == "string" and savedRegionId ~= "") and savedRegionId
            or (prevRegion and prevRegion.id) or nil

        self.existingPacks = loadExistingPacksWithSnapshots()
        if self.fullMapMode then
            local root=Exporter.suggestFullMap().packId
            self.suggestion.packId=unusedPackId(root,self.existingPacks)
        end
        if self.targetPackCombo and type(self.targetPackCombo.clear) == "function" then
            self.targetPackCombo:clear()
            if #self.existingPacks > 0 then
                for i, ent in ipairs(self.existingPacks) do
                    local pName = (type(ent.pack.name) == "table" and (ent.pack.name.cn or ent.pack.name.en)) or tostring(ent.packId)
                    local optLabel = tostring(pName) .. " (" .. tostring(ent.packId) .. ")"
                    if type(self.targetPackCombo.addOptionWithData) == "function" then
                        self.targetPackCombo:addOptionWithData(optLabel, i)
                    elseif type(self.targetPackCombo.addOption) == "function" then
                        self.targetPackCombo:addOption(optLabel)
                    end
                end
            elseif type(self.targetPackCombo.addOption) == "function" then
                self.targetPackCombo:addOption(tr("UI_CML_Export_NoExistingPacks"))
            end
        end

        if desiredPackId and #self.existingPacks > 0 then
            local foundIdx = nil
            if desiredPackId then
                for i, ent in ipairs(self.existingPacks) do
                    if ent.packId == desiredPackId then
                        foundIdx = i
                        break
                    end
                end
            end
            self.selectedBasePackIdx = foundIdx or 1
            local newEnt = self.existingPacks[self.selectedBasePackIdx]
            local foundRegIdx = 1
            if desiredRegId and newEnt and newEnt.pack and newEnt.pack.regions then
                for rIdx, r in ipairs(newEnt.pack.regions) do
                    if r.id == desiredRegId then
                        foundRegIdx = rIdx
                        break
                    end
                end
            end
            self.selectedBaseRegionIdx = foundRegIdx
            if self.targetMode == "update" then self:applySelectedBasePackToForm() end
        end

        self:recomputeEffectiveExport()
        self:syncToggleTitles()
    end

    -- I3: Filter out icons already attributed in basePack.requiredIconMods and bind extraIconWidBox strictly
    -- to the current sorted unattributedIcons set (auto-clearing stale manual Workshop ID whenever the set changes!).
    local function analyzeIcons(items, baseEntry)
        local analysis = Exporter.analyzeCustomIcons(items or {})
        if baseEntry and baseEntry.pack and type(baseEntry.pack.requiredIconMods) == "table" then
            local coveredByBase = {}
            for _, rm in ipairs(baseEntry.pack.requiredIconMods) do
                for _, sid in ipairs(rm.symbolIds or {}) do
                    coveredByBase[sid] = true
                end
            end
            local filteredUnattr = {}
            for _, sid in ipairs(analysis.unattributedIcons or {}) do
                if not coveredByBase[sid] then
                    filteredUnattr[#filteredUnattr + 1] = sid
                end
            end
            analysis.unattributedIcons = filteredUnattr
        end
        return analysis
    end

    function ExportPackWindow:updateIconAnalysis(items, baseEntry)
        local analysis=analyzeIcons(items,baseEntry)
        self.iconAnalysis = analysis
        local nextKey = table.concat(analysis.unattributedIcons or {}, ",")
        if nextKey ~= self.lastUnattributedKey then
            self.lastUnattributedKey = nextKey
            if self.extraIconWidBox then
                self:writeBoxText(self.extraIconWidBox, "")
            end
        end
    end

    -- When creating from a source, suggest its author without locking the field
    -- or replacing a manual edit. Remember the original player-only credit.
    function ExportPackWindow:syncSourceAuthor(entry)
        if self.targetMode ~= "new" or not self.authorBox then return end
        local id=entry and entry.packId
        if self.authorSourceId==id then return end
        local text=self:readBoxText(self.authorBox)
        if not self.authorSourceId then self.playerAuthor=text end
        if not entry then
            self:writeBoxText(self.authorBox,self.playerAuthor or "")
        elseif not self.authorSourceId or text==self.sourceAuthor then
            self.sourceAuthor=entry.pack.author or ""
            self:writeBoxText(self.authorBox,self.sourceAuthor)
        end
        self.authorSourceId=id
    end

    function ExportPackWindow:recomputeEffectiveExport()
        local baseEntry = self:getSelectedBasePackEntry()
        local baseReg = self:getSelectedBaseRegion()
        local useUpdate = (self.targetMode == "update" and baseEntry ~= nil)
        local srcMode = self.sourceMode
        self:syncSourceAuthor(baseEntry)
        ConflictUI.prepare(self,baseEntry,baseReg)

        self.multiRegions = nil

        -- Compute remaining unmodified regions' total symbol count for B2 full-pack budget enforcement
        local otherRegionsSymbols = 0
        if useUpdate and baseEntry and baseEntry.pack and baseEntry.pack.regions then
            local targetRid = baseReg and baseReg.id or nil
            for _, r in ipairs(baseEntry.pack.regions) do
                if r.id ~= targetRid then
                    otherRegionsSymbols = otherRegionsSymbols + #(r.symbols or {})
                end
            end
        end
        local regionBudget = math.max(0, Schema.LIMITS.MAX_SYMBOLS_PER_PACK - otherRegionsSymbols)

        if srcMode ~= "player_only" and not baseReg then
            self.scan = nil
            self:updateIconAnalysis({}, nil)
            return
        end
        local clip = not useUpdate and not self.fullMapMode
        if srcMode == "pack_only" and baseReg then
            local merged = Exporter.mergeSymbols(baseReg.symbols or {}, {}, {
                clipBase = clip,
                ops = clip and (self.frozenOps or self.session.ops) or nil,
                maxSymbols = regionBudget,
                allowTruncate = false,
            })
            merged.incrementalBlocked = merged.overLimit == true
            self.scan = merged
            self:updateIconAnalysis(merged.items, baseEntry)
            return
        end

        local ps = self.playerScan
        if not ps or not ps.ok or not ps.complete then
            self.scan = ps or {
                ok = false, complete = false, err = "incomplete scan",
                items = {}, textCount = 0, textureCount = 0,
                matchedTotal = 0, exportedCount = 0, readErrorCount = 1,
                customIcons = {}, center = self.suggestion and self.suggestion.center or { x = 10680, y = 9850 },
            }
            self:updateIconAnalysis({}, nil)
            return
        end

        if srcMode == "merge_pack" and baseReg then
            local mergeOpts = {
                clipBase = clip,
                maxSymbols = regionBudget,
                allowTruncate = false, -- B2: NEVER silently drop existing base symbols when incremental merge exceeds 2000!
            }
            if not self.fullMapMode and self.session and #(self.frozenOps or self.session.ops or {}) > 0 then
                mergeOpts.ops = self.frozenOps or self.session.ops
            end
            if useUpdate then
                mergeOpts.decisionsByPlayer = ConflictUI.getDecisions(self)
            end
            local merged = Exporter.mergeSymbols(baseReg.symbols or {}, ps.items, mergeOpts)
            -- B2: Preserve upstream playerScan.truncated & block incremental overwrite whenever truncated or over pack cap!
            if ps.truncated then
                merged.truncated = true
                merged.upstreamTruncated = true
            end
            if merged.overLimit or merged.truncated then
                merged.incrementalBlocked = true
            end
            ConflictUI.refresh(self,merged)
            self.scan = merged
            self:updateIconAnalysis(merged.items, baseEntry)
            return
        end

        if useUpdate then
            local overPackCap = (ps.exportedCount + otherRegionsSymbols) > Schema.LIMITS.MAX_SYMBOLS_PER_PACK
            local copy = {}
            for k, v in pairs(ps) do copy[k] = v end
            if overPackCap then
                copy.overLimit = true
                copy.truncated = true
            end
            if overPackCap or ps.truncated then
                copy.incrementalBlocked = true
            end
            self.scan = copy
            self:updateIconAnalysis(ps.items or {}, baseEntry)
            return
        end

        self.scan = ps
        if self.fullMapMode and self.autoGroupFullMap and #(ps.items or {}) > 0 then
            self.multiRegions = Exporter.groupItemsByKnownRegions(
                ps.items,
                Engine.buildActivatedModsIndex(),
                {
                    otherAreasNameCn = tr("UI_CML_Export_OtherAreas"),
                }
            )
        end
        self:updateIconAnalysis(ps.items or {}, nil)
    end

    function ExportPackWindow:collectMeta(share)
        local modIds = {}
        local workshopId = ""
        if self.scopeType == "mod" then
            -- B3: Preserve complete original base modIds & workshopId unless user explicitly changed scope/mod!
            if (not self.scopeModifiedByUser) and self.fallbackScopeModIds and #self.fallbackScopeModIds > 0 then
                for i = 1, #self.fallbackScopeModIds do
                    modIds[i] = self.fallbackScopeModIds[i]
                end
                workshopId = self.fallbackScopeWorkshopId or ""
            elseif self.selectedModIdx and self.activatedModChoices[self.selectedModIdx] then
                local choice = self.activatedModChoices[self.selectedModIdx]
                for i = 1, #(choice.modIds or {}) do
                    modIds[i] = choice.modIds[i]
                end
                workshopId = choice.workshopId or ""
            elseif self.fallbackScopeModIds and #self.fallbackScopeModIds > 0 then
                for i = 1, #self.fallbackScopeModIds do
                    modIds[i] = self.fallbackScopeModIds[i]
                end
                workshopId = self.fallbackScopeWorkshopId or ""
            else
                for i = 1, #(self.suggestion.modIds or {}) do
                    modIds[i] = self.suggestion.modIds[i]
                end
                workshopId = self.suggestion.workshopId or ""
            end
        end

        local reqMods = {}
        local origin = self:getSelectedBasePackEntry()
        if share then origin=share.origin end
        if (share or self.targetMode == "new") and origin then
            for _, rm in ipairs(origin.pack.requiredIconMods or {}) do reqMods[#reqMods + 1] = rm end
        end
        local analysis=share and share.analysis or self.iconAnalysis
        for _, rm in ipairs((analysis and analysis.requiredIconMods) or {}) do
            reqMods[#reqMods + 1] = rm
        end
        local unattr = (analysis and analysis.unattributedIcons) or {}
        local extraWid = self:readBoxText(self.extraIconWidBox):gsub("^%s+", ""):gsub("%s+$", "")
        if share and table.concat(unattr,",")~=self.lastUnattributedKey then extraWid="" end
        local extraWidErr = nil
        if #unattr > 0 and extraWid ~= "" then
            if extraWid:find("^[0-9]+$") then
                local copyIds = {}
                for i = 1, #unattr do copyIds[i] = unattr[i] end
                reqMods[#reqMods + 1] = {
                    modId = "Workshop_" .. extraWid,
                    name = "Workshop Mod " .. extraWid,
                    workshopId = extraWid,
                    symbolIds = copyIds,
                }
            else
                extraWidErr = tr("UI_CML_Export_ErrExtraIconWid")
            end
        end

        local baseEntry = self:getSelectedBasePackEntry()
        local baseReg = self:getSelectedBaseRegion()
        local meta = {
            packId = self:readBoxText(self.packIdBox),
            packNameCn = self:readBoxText(self.packNameCnBox),
            packNameEn = self:readBoxText(self.packNameEnBox),
            regionId = self:readBoxText(self.regionIdBox),
            regionNameCn = self:readBoxText(self.regionNameCnBox),
            regionNameEn = self:readBoxText(self.regionNameEnBox),
            author = self:readBoxText(self.authorBox),
            version = self.exportVersion or "1.0.0",
            scopeType = self.scopeType,
            modIds = modIds,
            workshopId = workshopId,
            center = self.scan and self.scan.center or self.suggestion.center,
            requiredIconMods = reqMods,
            applyRecommendedMinZoom = self.applyRecommendedMinZoom,
            _extraIconWidErr = extraWidErr,
        }

        if self.targetMode == "update" and baseEntry and baseEntry.pack then
            meta.basePack = baseEntry.pack
            meta.targetRegionId = baseReg and baseReg.id or meta.regionId
        elseif self.fullMapMode and self.autoGroupFullMap and self.multiRegions and #self.multiRegions > 0 then
            meta.multiRegions = self.multiRegions
        end

        return meta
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
            tostring(m.version),
            tostring(m.scopeType),
            table.concat(m.modIds or {}, ","),
            tostring(self.targetMode),
            tostring(self.selectedBasePackIdx),
            tostring(self.selectedBaseRegionIdx),
            tostring(self.sourceMode),
            tostring(self.autoGroupFullMap),
            tostring(self.includeShared),
            tostring(self.applyRecommendedMinZoom),
            tostring(self:readBoxText(self.extraIconWidBox)),
            tostring(self.scan and self.scan.exportedCount or 0),
            tostring(ConflictUI.revision(self)),
        }, "|")
    end

    local function closeSingleOwnedCombo(combo)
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

    function ExportPackWindow:closeOwnedComboPopup()
        local closed = false
        if closeSingleOwnedCombo(self.modCombo) then closed = true end
        if closeSingleOwnedCombo(self.targetPackCombo) then closed = true end
        if closeSingleOwnedCombo(self.targetRegionCombo) then closed = true end
        return closed
    end

    function ExportPackWindow:handleEscape()
        if ConflictUI.handleEscape(self) then return true end
        for _,box in ipairs(self.textBoxes or {}) do
            if box.isFocused and box:isFocused() then box:unfocus(); return true end
        end
        if self.pendingOverwrite then
            self:invalidateOverwriteConfirm()
            self.statusMsg=""
            return true
        end
        if self:closeOwnedComboPopup() then
            return true
        end
        if self.session then
            self.session.lastEscCloseMs = nowMs()
        end
        self:close()
        return true
    end

    function ExportPackWindow:onOpenConflictReview()
        if self.targetMode~="update" or self.sourceMode~="merge_pack" then return false end
        if self.session and (self.session.sharing or self.session.exportModal~=self) then return false end
        self:unfocusAllTextBoxes()
        self:closeOwnedComboPopup()
        self.fieldEscapeAt=nil
        if self.session then
            clearDragState(self.session)
            Pan.reset(self.session)
        end
        return ConflictUI.open(self)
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
                -- The text field consumes this tap. A release may also reach the map.
                modal.fieldEscapeAt=nowMs()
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
        Controls.window(self,{key=self.fullMapMode and "fullExport" or "areaExport",session=self.mapUI,
            onClose=function(owner) owner:handleEscape() end})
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
        local scrollReserveW = 18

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
            Controls.bindList(self,fp)
            local modal = self
            fp.prerender = function(pSelf)
                ISPanel.prerender(pSelf)
                modal:syncFormRows(pSelf)
                if type(pSelf.setStencilRect) == "function" then
                    pSelf:setStencilRect(0, 0, pSelf.width, pSelf.height)
                end
                modal:drawFormLabels(pSelf)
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
                    pSelf:setYScroll(pSelf:getYScroll() - del * m.rowGap)
                end
                return true
            end
            self:addChild(fp)
            self.formScrollPanel = fp
            formParent = fp
            y = 6
        end

        local contentW = self.width - pad * 2 - scrollReserveW
        local fieldX,fieldW=pad,contentW
        local rowH,gap,sug=m.rowH,m.rowGap,self.suggestion
        if CML.openCanvasShare then
            local half=math.floor((fieldW-8)/2)
            local function action(x,key,fn)
                local title=tr(key)
                local b=ISButton:new(x,y,half,rowH,truncateText(UIFont.Small,title,half-14),self,fn)
                b:initialise()
                if b.setTooltip then b:setTooltip(title) end
                UIUtil.paint(b,"selected")
                formParent:addChild(b)
                return b
            end
            self.canvasBtn=action(pad,"UI_CML_Sel_Canvas",self.onShareCanvas)
            self.combinedBtn=action(pad+half+8,"UI_CML_Sel_Combined",self.onShareCombined)
            y=y+gap
        end
        self.layoutLabelW=0
        self.rowY,self.formLabels={},{}
        local labelKeys={}
        for _,item in ipairs(EXPORT_LABEL_KEYS) do labelKeys[item.key]=item.textKey end
        local function addLabel(key)
            local lines=wrapTextLines(UIFont.Small,tr(labelKeys[key]),fieldW,32)
            self.formLabels[#self.formLabels+1]={y=y,lines=lines,key=key}
            y=y+#lines*(m.fontH+3)+2
        end

        -- P3.5a Row 1: Update Target (New Pack vs Update Existing Pack + pack selector)
        addLabel("target")
        self.targetRowY = y
        local targetW = math.min(fieldW,m.targetBtnW or m.scopeBtnW)
        local tpX = fieldX + targetW + 8
        local tpW = fieldW - targetW - 8
        local tpY = y
        if tpW < 120 then
            tpX = fieldX
            tpW = fieldW
            tpY = y + rowH + 6
        end

        self.targetModeBtn = ISButton:new(fieldX, y, targetW, rowH, "", self, self.onToggleTargetMode)
        self.targetModeBtn:initialise()
        formParent:addChild(self.targetModeBtn)

        if ISComboBox and type(ISComboBox.new) == "function" then
            local pCombo = ISComboBox:new(tpX, tpY, tpW, rowH, self, self.onTargetPackComboChanged)
            pCombo:initialise()
            if #(self.existingPacks or {}) > 0 then
                for i, ent in ipairs(self.existingPacks) do
                    local pName = (type(ent.pack.name) == "table" and (ent.pack.name.cn or ent.pack.name.en)) or tostring(ent.packId)
                    local optLabel = tostring(pName) .. " (" .. tostring(ent.packId) .. ")"
                    if type(pCombo.addOptionWithData) == "function" then
                        pCombo:addOptionWithData(optLabel, i)
                    elseif type(pCombo.addOption) == "function" then
                        pCombo:addOption(optLabel)
                    end
                end
                if type(pCombo.setSelected) == "function" then
                    pCombo:setSelected(self.selectedBasePackIdx)
                end
            else
                if type(pCombo.addOption) == "function" then
                    pCombo:addOption(tr("UI_CML_Export_NoExistingPacks"))
                end
            end
            formParent:addChild(pCombo)
            self.targetPackCombo = pCombo
        else
            self.targetPackBtn = ISButton:new(tpX, tpY, tpW, rowH, "", self, self.onCycleTargetPack)
            self.targetPackBtn:initialise()
            formParent:addChild(self.targetPackBtn)
        end
        y = tpY + gap

        -- P3.5a Row 2: Export Symbol Source + Region cycle (respects vanilla ISButton min-width, wraps if needed!)
        addLabel("source")
        self.sourceRowY = y
        local srcMaxW = math.max(
            calcButtonWidth(tr("UI_CML_Export_SourcePlayerOnly"), 120, 18),
            calcButtonWidth(tr("UI_CML_Export_SourceMergePack"), 120, 18),
            calcButtonWidth(tr("UI_CML_Export_SourcePackOnly"), 120, 18)
        )
        local regBtnW = math.max(104, math.floor(fieldW * 0.32))
        local srcBtnW, regBtnX, regBtnY
        if srcMaxW + 8 + regBtnW <= fieldW then
            srcBtnW = fieldW - regBtnW - 8
            regBtnX = fieldX + srcBtnW + 8
            regBtnY = y
        else
            srcBtnW = fieldW
            regBtnX = fieldX
            regBtnW = fieldW
            regBtnY = y + rowH + 6
        end
        self.sourceModeBtn = ISButton:new(fieldX, y, srcBtnW, rowH, "", self, self.onCycleSourceMode)
        self.sourceModeBtn:initialise()
        formParent:addChild(self.sourceModeBtn)

        self.targetRegionBtn = ISButton:new(regBtnX, regBtnY, regBtnW, rowH, "", self, self.onCycleTargetRegion)
        self.targetRegionBtn:initialise()
        formParent:addChild(self.targetRegionBtn)
        y = regBtnY + gap
        self.conflictReviewBtn = ISButton:new(fieldX,y,fieldW,rowH,tr("UI_CML_Conflict_Review",0),self,self.onOpenConflictReview)
        self.conflictReviewBtn:initialise()
        UIUtil.paint(self.conflictReviewBtn,"flat")
        formParent:addChild(self.conflictReviewBtn)
        y = y + gap

        local function addRow(keyName, initialVal)
            addLabel(keyName)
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
        addLabel("scope")
        self.scopeRowY = y
        local scopeW = math.min(fieldW,m.scopeBtnW)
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
                    local optLabel, hint = mapCaption(ch, modCtrlW - 40)
                    if type(combo.addOptionWithData) == "function" then
                        combo:addOptionWithData(optLabel, i, hint)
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
        y = modCtrlY + gap

        -- Optional manual Workshop ID fallback for unattributed custom icons
        addLabel("extraIconWid")
        self.rowY["extraIconWid"] = y
        self.extraIconWidBox = self:attachEntryBox(formParent, fieldX, y, fieldW, rowH, "")
        y = y + gap + 4

        -- Option toggles: Native 2/3-row ISTickBox (fallback to stacked full-width buttons)
        if ISTickBox and type(ISTickBox.new) == "function" and type(ISTickBox.addOption) == "function" then
            local tb = ISTickBox:new(pad, y, contentW, m.tickBoxSize, "", self, self.onOptionTickChanged)
            tb:initialise()
            tb.background = false
            tb.borderColor = { r = 0.72, g = 0.76, b = 0.82, a = 0.85 }
            tb.choicesColor=Theme.copy(Theme.current().colors.fgPrimary)
            tb:addOption(tr("UI_CML_Export_OptShared"), "shared")
            tb:addOption(tr("UI_CML_Export_OptMinZoom"), "minZoom")
            tb:setSelected(1, self.includeShared == true)
            tb:setSelected(2, self.applyRecommendedMinZoom == true)
            if self.fullMapMode then
                tb:addOption(tr("UI_CML_Export_OptAutoGroup"), "autoGroup")
                tb:setSelected(3, self.autoGroupFullMap == true)
            end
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
            y = y + rowH + 6

            if self.fullMapMode then
                self.autoGroupBtn = ISButton:new(pad, y, contentW, rowH, "", self, self.onToggleAutoGroup)
                self.autoGroupBtn:initialise()
                formParent:addChild(self.autoGroupBtn)
                y = y + rowH + 10
            else
                y = y + 4
            end
        end

        if self.formScrollPanel then
            self.formContentActualH = y
            -- Only track form fields. Native scroll bars are added afterwards.
            self.formFields = {}
            for _,child in pairs(self.formScrollPanel.children or {}) do
                if type(child)=="table" and child.setVisible and child.height and child.y and child.scrollWithParent~=false then
                    self.formFields[#self.formFields+1]=child
                end
            end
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

        for _,key in ipairs({"targetModeBtn","targetPackBtn","sourceModeBtn","targetRegionBtn","scopeBtn",
            "modCycleBtn","sharedBtn","minZoomBtn","autoGroupBtn"}) do
            if self[key] then UIUtil.paint(self[key],"flat") end
        end
        -- Bottom action buttons placed by flow-wrap layout
        self.copyJsonBtn = ISButton:new(btnPos[1].x, btnPos[1].y, btnPos[1].w, btnPos[1].h, tr("UI_CML_Export_Btn_CopyJson"), self, self.onCopyJson)
        self.copyJsonBtn:initialise()
        UIUtil.paint(self.copyJsonBtn,"selected")
        self:addChild(self.copyJsonBtn)

        self.saveLocalBtn = ISButton:new(btnPos[2].x, btnPos[2].y, btnPos[2].w, btnPos[2].h, tr("UI_CML_Export_Btn_SaveLocal"), self, self.onSaveLocal)
        self.saveLocalBtn:initialise()
        UIUtil.paint(self.saveLocalBtn,"primary")
        self:addChild(self.saveLocalBtn)

        self.cancelBtn = ISButton:new(btnPos[3].x, btnPos[3].y, btnPos[3].w, btnPos[3].h, tr("UI_CML_Btn_Cancel"), self,
            function(owner) Frame.requestClose(owner,"cancel") end)
        self.cancelBtn:initialise()
        UIUtil.paint(self.cancelBtn,"")
        self:addChild(self.cancelBtn)

        self:syncToggleTitles()
    end

    function ExportPackWindow:syncToggleTitles()
        local hasPacks = #(self.existingPacks or {}) > 0
        local isUpdate = (self.targetMode == "update" and hasPacks)

        if self.targetModeBtn then
            self.targetModeBtn:setTitle(isUpdate and tr("UI_CML_Export_TargetUpdate") or tr("UI_CML_Export_TargetNew"))
            self.targetModeBtn:setEnable(hasPacks or isUpdate)
        end
        local usesPack = hasPacks and (isUpdate or self.sourceMode ~= "player_only")
        if self.targetPackCombo then
            if type(self.targetPackCombo.setEnabled) == "function" then
                self.targetPackCombo:setEnabled(usesPack)
            else
                self.targetPackCombo.disabled = not usesPack
            end
            if usesPack and type(self.targetPackCombo.setSelected) == "function" then
                self.targetPackCombo:setSelected(self.selectedBasePackIdx)
            elseif not usesPack then
                closeSingleOwnedCombo(self.targetPackCombo)
                self.targetPackCombo.noSelectionText = tr(hasPacks and "UI_CML_Export_ChooseSource" or "UI_CML_Export_NoExistingPacks")
                if self.targetPackCombo.setSelected then self.targetPackCombo:setSelected(0) end
            end
        end
        if self.targetPackBtn then
            if usesPack then
                local ent = self:getSelectedBasePackEntry()
                self.targetPackBtn:setTitle(truncateText(UIFont and UIFont.Small, ent and tostring(ent.packId) or "-", math.max(40,(self.targetPackBtn.width or 100)-18)))
                self.targetPackBtn:setEnable(true)
            else
                self.targetPackBtn:setTitle(hasPacks and "-" or tr("UI_CML_Export_NoExistingPacks"))
                self.targetPackBtn:setEnable(false)
            end
        end
        if self.sourceModeBtn then
            local srcKey = "UI_CML_Export_SourcePlayerOnly"
            if usesPack then
                if self.sourceMode == "merge_pack" then
                    srcKey = "UI_CML_Export_SourceMergePack"
                elseif self.sourceMode == "pack_only" then
                    srcKey = "UI_CML_Export_SourcePackOnly"
                end
            end
            self.sourceModeBtn:setTitle(tr(srcKey))
            self.sourceModeBtn:setEnable(hasPacks)
            if self.sourceModeBtn.setTooltip then
                self.sourceModeBtn:setTooltip(tr(hasPacks and "UI_CML_Export_SourceHelp" or "UI_CML_Export_NoExistingPacks"))
            end
        end
        if self.targetRegionBtn then
            local reg = self:getSelectedBaseRegion()
            if usesPack and reg then
                local ent = self:getSelectedBasePackEntry()
                local totalRegs = ent and ent.pack and #(ent.pack.regions or {}) or 1
                local rawLabel = tostring(reg.id) .. " (" .. tostring(self.selectedBaseRegionIdx) .. "/" .. tostring(totalRegs) .. ")"
                local maxW = math.max(48, (self.targetRegionBtn.width or 100) - 16)
                -- N2: Truncate long region IDs to fit button width and show full label via tooltip!
                self.targetRegionBtn:setTitle(truncateText(UIFont and UIFont.Small, rawLabel, maxW))
                if self.targetRegionBtn.setTooltip then
                    self.targetRegionBtn:setTooltip(rawLabel)
                end
                self.targetRegionBtn:setEnable(totalRegs > 1)
            else
                self.targetRegionBtn:setTitle("-")
                if self.targetRegionBtn.setTooltip then
                    self.targetRegionBtn:setTooltip(nil)
                end
                self.targetRegionBtn:setEnable(false)
            end
        end
        ConflictUI.syncButton(self)

        local grouped=self.autoGroupFullMap and not usesPack
        local modScope=not grouped and self.scopeType=="mod"
        if self.scopeBtn then
            local caption=grouped and "ScopeGrouped" or (modScope and "ScopeMod")
                or (self.scopeType=="global" and "ScopeGlobal") or "ScopeVanilla"
            self.scopeBtn:setTitle(tr("UI_CML_Export_"..caption))
            self.scopeBtn:setEnable(not grouped)
            if self.scopeBtn.setTooltip then
                self.scopeBtn:setTooltip(tr("UI_CML_Export_"..caption.."Help"))
            end
        end
        if self.modCombo then
            local enabled = modScope and #self.activatedModChoices > 0
            if type(self.modCombo.setEnabled) == "function" then
                self.modCombo:setEnabled(enabled)
            else
                self.modCombo.disabled = not enabled
            end
            if not modScope then
                self.modCombo.noSelectionText="-"
                if self.modCombo.setSelected then self.modCombo:setSelected(0)
                else self.modCombo.selected=0 end
            elseif self.selectedModIdx and enabled then
                self.modCombo.noSelectionText=""
                if self.modCombo.setSelected then self.modCombo:setSelected(self.selectedModIdx)
                else self.modCombo.selected=self.selectedModIdx end
            else
                local alias=self.fallbackScopeModIds and self.fallbackScopeModIds[1]
                self.modCombo.noSelectionText=truncateText(UIFont.Small,singleLine(alias or tr("UI_CML_Export_NoActiveModMaps")),self.modCombo.width-40)
                if self.modCombo.setSelected then self.modCombo:setSelected(0)
                else self.modCombo.selected=0 end
            end
            if not enabled then
                closeSingleOwnedCombo(self.modCombo)
            end
        end
        if self.modCycleBtn then
            if modScope then
                local ch = self.selectedModIdx and self.activatedModChoices[self.selectedModIdx] or nil
                if (not self.scopeModifiedByUser) and self.fallbackScopeModIds and #self.fallbackScopeModIds > 0 and not ch then
                    self.modCycleBtn:setTitle(tostring(self.fallbackScopeModIds[1]))
                    self.modCycleBtn:setEnable(#self.activatedModChoices > 0)
                elseif ch then
                    local title, hint = mapCaption(ch, self.modCycleBtn.width - 16)
                    self.modCycleBtn:setTitle(title)
                    if self.modCycleBtn.setTooltip then self.modCycleBtn:setTooltip(hint) end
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
            if self.fullMapMode and self.optionTickBox.options and #self.optionTickBox.options >= 3 then
                self.optionTickBox:setSelected(3, self.autoGroupFullMap == true and not isUpdate)
                if self.optionTickBox.disableOption then
                    self.optionTickBox:disableOption(tr("UI_CML_Export_OptAutoGroup"),usesPack)
                end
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
        if self.autoGroupBtn then
            local mark = (self.autoGroupFullMap and not isUpdate) and "[x] " or "[ ] "
            self.autoGroupBtn:setTitle(mark .. tr("UI_CML_Export_OptAutoGroup"))
            self.autoGroupBtn:setEnable(not usesPack)
        end
        local canExport = self.scan ~= nil
            and self.scan.ok == true
            and self.scan.complete == true
            and self.scan.exportedCount > 0
            and not self.scan.truncated and self.scan.incrementalBlocked ~= true
        if self.extraIconWidBox and type(self.extraIconWidBox.setEditable) == "function" then
            local hasUnattr = self.iconAnalysis and #(self.iconAnalysis.unattributedIcons or {}) > 0
            pcall(function() self.extraIconWidBox:setEditable(hasUnattr == true) end)
        end
        if self.copyJsonBtn then self.copyJsonBtn:setEnable(canExport) end
        -- A guide can contain only a board. Let the picker select layers even
        -- when this area has no standard symbols; do not enable v1-only saves.
        if self.combinedBtn then self.combinedBtn:setEnable(canExport or (self.scan and self.scan.ok and self.scan.complete
            and not self.scan.truncated and not self.scan.incrementalBlocked and self.scan.exportedCount==0 and self.sourceMode=="player_only") or false) end
        if self.saveLocalBtn then self.saveLocalBtn:setEnable(canExport) end
    end

    function ExportPackWindow:onToggleTargetMode()
        if self.targetMode == "new" then
            if #(self.existingPacks or {}) == 0 then
                return
            end
            self.targetMode = "update"
            self.sourceMode = "merge_pack"
            self.selectedBaseRegionIdx = 1
            self.autoGroupFullMap = false
        else
            self.targetMode = "new"
            self.sourceMode = "player_only"
        end
        self:invalidateOverwriteConfirm()
        self.authorSourceId=nil
        self:applySelectedBasePackToForm()
        self:recomputeEffectiveExport()
        self:syncToggleTitles()
    end

    function ExportPackWindow:onTargetPackComboChanged(combo)
        if not combo or #(self.existingPacks or {}) == 0 then
            return
        end
        local idx = (type(combo.getSelected) == "function" and combo:getSelected()) or combo.selected or 1
        if idx >= 1 and idx <= #self.existingPacks then
            self.selectedBasePackIdx = idx
            self.selectedBaseRegionIdx = 1
            self:invalidateOverwriteConfirm()
            if self.targetMode == "update" then self:applySelectedBasePackToForm() end
            self:recomputeEffectiveExport()
            self:syncToggleTitles()
        end
    end

    function ExportPackWindow:onCycleTargetPack()
        if #(self.existingPacks or {}) == 0 then
            return
        end
        self.selectedBasePackIdx = (self.selectedBasePackIdx % #self.existingPacks) + 1
        self.selectedBaseRegionIdx = 1
        self:invalidateOverwriteConfirm()
        if self.targetMode == "update" then self:applySelectedBasePackToForm() end
        self:recomputeEffectiveExport()
        self:syncToggleTitles()
    end

    function ExportPackWindow:onCycleTargetRegion()
        local ent = self:getSelectedBasePackEntry()
        if not ent or not ent.pack or #(ent.pack.regions or {}) <= 1 then
            return
        end
        self.selectedBaseRegionIdx = (self.selectedBaseRegionIdx % #ent.pack.regions) + 1
        self:invalidateOverwriteConfirm()
        if self.targetMode == "update" then self:applySelectedBasePackToForm() end
        self:recomputeEffectiveExport()
        self:syncToggleTitles()
    end

    function ExportPackWindow:onCycleSourceMode()
        if #(self.existingPacks or {}) == 0 then return end
        self.autoGroupFullMap = false
        if self.sourceMode == "player_only" then
            self.sourceMode = "merge_pack"
        elseif self.sourceMode == "merge_pack" then
            self.sourceMode = "pack_only"
        else
            self.sourceMode = "player_only"
        end
        self:invalidateOverwriteConfirm()
        self:recomputeEffectiveExport()
        self:syncToggleTitles()
    end

    function ExportPackWindow:onToggleAutoGroup(explicitVal)
        if not self.fullMapMode or self.targetMode == "update" or self.sourceMode ~= "player_only" then
            self.autoGroupFullMap = false
        elseif type(explicitVal) == "boolean" then
            self.autoGroupFullMap = explicitVal
        else
            self.autoGroupFullMap = not self.autoGroupFullMap
        end
        self:invalidateOverwriteConfirm()
        self:recomputeEffectiveExport()
        self:syncToggleTitles()
    end

    function ExportPackWindow:onModComboChanged(combo)
        if self.autoGroupFullMap or self.scopeType~="mod" then return end
        if not combo or #self.activatedModChoices == 0 then
            return
        end
        local idx = (type(combo.getSelected) == "function" and combo:getSelected()) or combo.selected or 1
        if idx >= 1 and idx <= #self.activatedModChoices then
            self.selectedModIdx = idx
            self.scopeModifiedByUser = true
            self:invalidateOverwriteConfirm()
            self:syncToggleTitles()
        end
    end

    function ExportPackWindow:onOptionTickChanged(index, selected)
        if index == 1 then
            self:onToggleIncludeShared(selected == true)
        elseif index == 2 then
            self:onToggleMinZoom(selected == true)
        elseif index == 3 and self.fullMapMode then
            self:onToggleAutoGroup(selected == true)
        end
    end

    function ExportPackWindow:onToggleScope()
        if self.autoGroupFullMap then return end
        -- Selection exports keep the original two choices unless updating
        -- a global region, whose scope must remain reachable after cycling.
        local base=self.targetMode=="update" and self:getSelectedBaseRegion()
        local global=self.fullMapMode or (base and base.scope.type=="global")
        local hasMods=#self.activatedModChoices>0 or (self.fallbackScopeModIds and #self.fallbackScopeModIds>0)
        if self.scopeType=="global" then
            self.scopeType="vanilla"
        elseif self.scopeType=="vanilla" and hasMods then
            self.scopeType="mod"
            if not self.selectedModIdx and #self.activatedModChoices>0 then self.selectedModIdx=1 end
        elseif global then
            self.scopeType="global"
        elseif self.scopeType=="mod" then
            self.scopeType="vanilla"
        else
            self.statusMsg=tr("UI_CML_Export_NoActiveModMaps")
            self.statusIsError=true
            return
        end
        self.scopeModifiedByUser = true
        self:invalidateOverwriteConfirm()
        self:syncToggleTitles()
    end

    function ExportPackWindow:onCycleModMap()
        if self.autoGroupFullMap or self.scopeType~="mod" then return end
        if #self.activatedModChoices == 0 then
            return
        end
        local cur = self.selectedModIdx or 0
        self.selectedModIdx = (cur % #self.activatedModChoices) + 1
        self.scopeModifiedByUser = true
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
        local emptyRescan = {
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
        self.playerScan = emptyRescan
        self.scan = emptyRescan
        self.iconAnalysis = { customIcons = {}, requiredIconMods = {}, unattributedIcons = {} }
        self:syncToggleTitles()

        local okRun, nextScan = pcall(function()
            local symAPI = Engine._resolveMapSymbolsAPI(self.mapUI)
            if not symAPI then
                return nil
            end
            local scanOps
            if not self.fullMapMode and self.session then scanOps=self.frozenOps or self.session.ops end
            if not self.fullMapMode and not scanOps then
                return nil
            end
            return Exporter.scanSymbols(symAPI, scanOps, {
                fullMap = self.fullMapMode,
                skipFingerprint = true, -- no outline renderer consumes the frozen dialog data
                includeShared = nextShared,
            })
        end)

        if not okRun then
            self.playerScan.err = tostring(nextScan)
            self:recomputeEffectiveExport()
            self.statusMsg = tr("UI_CML_Export_ErrScanFailed", tostring(nextScan))
            self.statusIsError = true
            self:syncToggleTitles()
            return false
        end

        if not nextScan then
            self.playerScan.err = "symbols API unavailable"
            self:recomputeEffectiveExport()
            self.statusMsg = tr("UI_CML_Export_ErrScanFailed", "symbols API unavailable")
            self.statusIsError = true
            self:syncToggleTitles()
            return false
        end

        if not nextScan.ok or not nextScan.complete then
            self.playerScan.err = nextScan.err or "incomplete scan"
            self.playerScan.matchedTotal = nextScan.matchedTotal or 0
            self.playerScan.readErrorCount = nextScan.readErrorCount or 1
            self.playerScan.center = nextScan.center or self.playerScan.center
            self:recomputeEffectiveExport()
            self.statusMsg = tr("UI_CML_Export_ErrIncomplete", tostring(nextScan.readErrorCount or 1))
            self.statusIsError = true
            self:syncToggleTitles()
            return false
        end

        self.playerScan = nextScan
        self:recomputeEffectiveExport()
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

    -- Pure JSON export -> Clipboard (I4: never blocked by local storage/budget/conflict; B1/B2: requires complete & non-blocked scan!)
    function ExportPackWindow:checkNewSource()
        if self.targetMode ~= "new" or self.sourceMode == "player_only" then return true end
        local origin = self:getSelectedBasePackEntry()
        local id = self:readBoxText(self.packIdBox):gsub("^%s+", ""):gsub("%s+$", "")
        local same = origin and id:lower() == origin.packId:lower()
        if same or not PackManager.sourceIsCurrent(origin) then
            self:invalidateOverwriteConfirm()
            self.statusIsError = true
            self.statusMsg = tr(same and "UI_CML_Export_SameSource" or "UI_CML_Export_ErrBasePackStale")
            return false
        end
        return true
    end

    -- Compare ordered snapshots, ignoring Java identities and API indices. Recheck at
    -- each output boundary, including the second click of a frozen overwrite.
    local function sameNative(api, ops, full, shared, items)
        if not api or not items then return false end
        local live=Exporter.scanSymbols(api,ops,{fullMap=full,includeShared=shared,skipFingerprint=true})
        if not live or not live.ok or not live.complete or live.truncated or #live.items~=#items then return false end
        for i,item in ipairs(live.items) do
            for k,v in pairs(items[i]) do if k~="index" and k~="fp" and item[k]~=v then return false end end
            for k,v in pairs(item) do if k~="index" and k~="fp" and items[i][k]~=v then return false end end
        end
        return true,live
    end

    function ExportPackWindow:checkNativeSource()
        if self.sourceMode=="pack_only" then return true end
        local ps=self.playerScan
        local client=Exporter.clientMode()
        if ps and client~=nil and ps.clientMode==client then
            local api=Engine._resolveMapSymbolsAPI(self.mapUI)
            if sameNative(api,self.frozenOps,self.fullMapMode,self.includeShared,ps.items) then return true end
        end
        self:invalidateOverwriteConfirm()
        self.statusMsg=tr("UI_CML_Area_Stale")
        self.statusIsError=true
        return false
    end

    function ExportPackWindow:buildJsonForCopy()
        self:unfocusAllTextBoxes()
        if self.targetMode=="update" and not PackManager.sourceIsCurrent(self:getSelectedBasePackEntry()) then
            self:invalidateOverwriteConfirm()
            self.statusMsg=tr("UI_CML_Export_ErrBasePackStale")
            self.statusIsError=true
            return false
        end
        if not self:checkNewSource() or not self:checkNativeSource() then return false end
        if not self.scan or not self.scan.ok or not self.scan.complete then
            self.statusMsg = tr("UI_CML_Export_ErrIncomplete", tostring(self.scan and self.scan.readErrorCount or 1))
            self.statusIsError = true
            return false
        end
        if self.scan.incrementalBlocked or self.scan.truncated then
            self.statusMsg = tr("UI_CML_Export_ErrIncrementalOverLimit")
            self.statusIsError = true
            return false
        end
        local meta = self:collectMeta()
        if meta._extraIconWidErr then
            self.statusMsg = meta._extraIconWidErr
            self.statusIsError = true
            return false
        end
        local jsonStr, err = Mixed.standard(self.scan.items, meta, self:getSelectedBasePackEntry())
        if not jsonStr then
            self.statusMsg = buildError(err)
            self.statusIsError = true
            return false
        end
        return jsonStr
    end

    function ExportPackWindow:onCopyJson()
        local jsonStr=self:buildJsonForCopy()
        if not jsonStr then return false end
        if safeCopyClipboard(jsonStr) then
            self.statusMsg = tr("UI_CML_Export_CopiedOk", self.scan.exportedCount, #jsonStr)
            self.statusIsError = false
            return true
        end
        self.statusMsg = tr("UI_CML_Export_ClipboardFail")
        self.statusIsError = true
        return false
    end

    function ExportPackWindow:shareSnapshot(packJson,validatePack,sources)
        if self.session.exportModal~=self or not self:isVisible() then return false end
        if not self.fullMapMode and not self.frozenOps then
            self.statusMsg=tr("UI_CML_CanvasShareUI_InvalidRegion")
            self.statusIsError=true
            return false
        end
        local ok,err=shareCanvas(self.mapUI,self.session,self,self.frozenOps,packJson,validatePack,sources)
        if not ok then
            self.statusMsg=tr(err or "UI_CML_CanvasShareUI_Unavailable")
            self.statusIsError=true
        end
        return ok
    end

    function ExportPackWindow:onShareCanvas()
        return self:openSources(false)
    end

    function ExportPackWindow:onShareCombined()
        return self:openSources(true)
    end

    function ExportPackWindow:openSources(combined)
        if self.session.exportModal~=self or not self:isVisible() then return false end
        local boardGuide=combined and self.scan and self.scan.exportedCount==0 and self.sourceMode=="player_only"
        if combined and not self.scan then return false end
        if combined and (not self.scan.ok or not self.scan.complete or self.scan.truncated or self.scan.incrementalBlocked) then
            self.statusMsg=tr("UI_CML_Export_ErrIncrementalOverLimit")
            self.statusIsError=true
            return false
        end
        self:unfocusAllTextBoxes()
        local base=self:getSelectedBasePackEntry()
        local selected=base or (self.existingPacks or {})[self.selectedBasePackIdx]
        local regions=selected and selected.pack.regions
        local reg=regions and (regions[self.selectedBaseRegionIdx] or regions[1])
        local origin=reg and {packId=selected.packId,source=selected.source,sourceId=selected.sourceId,
            generation=selected.generation,rawSnapshot=selected.rawSnapshot}
        local full,shared=self.fullMapMode,self.includeShared
        local ops=self.frozenOps and snapshotOps(self.frozenOps)
        local scope=Json.encode(ops and {ops=ops} or {})
        local form=self:computeFormSignature()
        local ps=self.playerScan
        local native={}
        if ps and ps.ok and ps.complete and not ps.truncated then
            for i,item in ipairs(ps.items) do
                local copy={}
                for k,v in pairs(item) do if k~="index" then copy[k]=v end end
                native[i]=copy
            end
        end
        local sources={nativeCount=#native,includeShared=shared==true,
            sharedExcluded=ps and ps.skippedByReason and ((ps.skippedByReason.shared_excluded or 0)
                +(ps.skippedByReason.foreign_shared_excluded or 0)) or 0,
            packLabel=reg and (selected.packId.." / "..reg.id),
            native=combined and self.sourceMode~="pack_only" and #native>0,pack=combined and self.sourceMode~="player_only"}
        -- This share contains only a subset, never an incremental replacement.
        -- Give it a distinct ID when the local update points at a known pack.
        if self.targetMode=="update" then
            local id=self:readBoxText(self.packIdBox):match("^%s*(.-)%s*$")
            for _,entry in ipairs(self.existingPacks or {}) do
                if entry.packId:lower()==id:lower() then
                    sources.shareId=unusedPackId(id:sub(1,Schema.LIMITS.MAX_ID_LENGTH-13).."_share",self.existingPacks)
                    break
                end
            end
        end
        local cache={}
        -- Share only the selected region. Updating a local pack preserves unrelated
        -- regions and out-of-scope points, which must never enter this envelope.
        function sources.build(player,pack)
            if not player and not pack then return nil end
            local key=player and (pack and "both" or "native") or "pack"
            if cache[key] then return cache[key] end
            if (player and #native==0) or (pack and not reg) then return nil end
            local items,center=native,ps and ps.center
            if pack then
                if self.targetMode=="new" and self:readBoxText(self.packIdBox):match("^%s*(.-)%s*$"):lower()==selected.packId:lower() then
                    return nil,tr("UI_CML_Export_SameSource")
                end
                local merged=Exporter.mergeSymbols(reg.symbols or {},player and native or {},
                    {clipBase=not full,ops=ops,allowTruncate=false})
                if merged.overLimit or merged.truncated then return nil,tr("UI_CML_Export_ErrIncrementalOverLimit") end
                if merged.baseCount==0 then return nil,tr("UI_CML_Export_ErrEmpty") end
                items,center=merged.items,merged.center
            end
            local entry=pack and selected or nil
            local meta=self:collectMeta({origin=entry,analysis=analyzeIcons(items,entry)})
            if meta._extraIconWidErr then return nil,meta._extraIconWidErr end
            meta.basePack,meta.targetRegionId,meta.multiRegions,meta.center=nil,nil,nil,center
            if sources.shareId then meta.packId=sources.shareId end
            if not pack and base and meta.author==(base.pack.author or "") then
                meta.author=self.playerAuthor or ""
            elseif pack and not base and meta.author=="" then
                meta.author=selected.pack.author or ""
            end
            if full and not pack and self.autoGroupFullMap then
                meta.multiRegions=Exporter.groupItemsByKnownRegions(native,Engine.buildActivatedModsIndex(),
                    {otherAreasNameCn=tr("UI_CML_Export_OtherAreas")})
            end
            local raw,err=Exporter.exportToJson(items,meta)
            if not raw then return nil,buildError(err) end
            cache[key]=raw
            return raw
        end
        local function validatePack(text,region,player,pack)
            if player==nil then player,pack=sources.native,sources.pack end
            if self.includeShared~=shared or self.session.exportModal~=self or not self.session.sharing or not text or text~=sources.build(player,pack)
                or not scope or Json.encode(region or {})~=scope or self:computeFormSignature()~=form
                or self:getSelectedBasePackEntry()~=base then return false end
            if pack and (not origin or not PackManager.sourceIsCurrent(origin)) then return false end
            if not player then return true end
            local api=Engine._resolveMapSymbolsAPI(self.mapUI)
            return ps and ps.clientMode~=nil and ps.clientMode==Exporter.clientMode()
                and sameNative(api,ops,full,shared,native)
        end
        local raw,err=sources.build(sources.native,sources.pack)
        if combined and not boardGuide and (not raw or (sources.pack and not PackManager.sourceIsCurrent(origin))) then
            self.statusMsg=err or tr(raw and "UI_CML_Export_ErrBasePackStale" or "UI_CML_Export_ErrEmpty")
            self.statusIsError=true
            return false
        end
        -- Rebuild from the live selection on the final click. Never infer that
        -- two marks belong together from rounded coordinates or text alone.
        local ctx={entry=selected,region=reg,ops=ops,full=full,update=self.targetMode=="update",initialGuide=boardGuide,
            shareId=sources.shareId,grouped=full and self.autoGroupFullMap,
            decisions=base and self.sourceMode=="merge_pack" and ConflictUI.getDecisions(self) or nil}
        function ctx.valid(w)
            if w.map~=self.mapUI or self.session.exportModal~=self or getSession(self.mapUI)~=self.session
                or self.includeShared~=shared or self:computeFormSignature()~=form
                or self:getSelectedBasePackEntry()~=base or not scope or Json.encode(w.opts.region or {})~=scope then return false end
            return not (w.native or w.regionPack) or ((not not w.full)==(not not full))
        end
        function ctx.scan()
            if not ps or not ps.ok or not ps.complete or ps.truncated or ps.clientMode==nil
                or ps.clientMode~=Exporter.clientMode() then return end
            local ok,live=sameNative(Engine._resolveMapSymbolsAPI(self.mapUI),ops,full,shared,native)
            if ok then return live end
        end
        function ctx.group(items)
            return Exporter.groupItemsByKnownRegions(items,Engine.buildActivatedModsIndex(),
                {otherAreasNameCn=tr("UI_CML_Export_OtherAreas")})
        end
        function ctx.meta(items,pack,updating)
            local entry=pack and selected or nil
            local meta=self:collectMeta({origin=entry,analysis=analyzeIcons(items,entry)})
            if not pack and base and meta.author==(base.pack.author or "") then
                meta.author=self.playerAuthor or ""
            elseif pack and not base and meta.author=="" then meta.author=selected.pack.author or "" end
            if not updating then meta.basePack,meta.targetRegionId=nil,nil end
            return meta
        end
        function ctx.saved(result)
            if getSession(self.mapUI)~=self.session or self.session.exportModal~=self then return end
            Engine.markDirty()
            Engine.sync(self.mapUI)
            local manager=self.mapUI._cmlPackManagerWin
            if manager then manager:refreshData(result.packId) end
            self:refreshExistingPacksAfterSave(result.packId,result.regionId)
            self.statusMsg=tr("UI_CML_Export_SavedOk",result.packId)
            self.statusIsError=false
        end
        sources.mixed=ctx
        return self:shareSnapshot(raw,validatePack,sources)
    end

    -- Local Save -> Pure JSON -> previewJsonImport -> Frozen Overwrite Confirm + B1/B2 base-pack freshness & overlimit guards
    function ExportPackWindow:onSaveLocal()
        self:unfocusAllTextBoxes()
        if not self:checkNewSource() or not self:checkNativeSource() then return false end
        if not self.scan or not self.scan.ok or not self.scan.complete then
            self:invalidateOverwriteConfirm()
            self.statusMsg = tr("UI_CML_Export_ErrIncomplete", tostring(self.scan and self.scan.readErrorCount or 1))
            self.statusIsError = true
            return false
        end
        if self.scan.incrementalBlocked or self.scan.truncated then
            self:invalidateOverwriteConfirm()
            self.statusMsg = tr("UI_CML_Export_ErrIncrementalOverLimit")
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
                -- B1 + B2 + I1: Reload base packs & bind to the ACTUALLY saved packId + regionId!
                self:refreshExistingPacksAfterSave(frozen.packId, frozen.regionId)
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
        if meta._extraIconWidErr then
            self.statusMsg = meta._extraIconWidErr
            self.statusIsError = true
            return false
        end
        local jsonStr, buildErr = Mixed.standard(self.scan and self.scan.items or {}, meta, self:getSelectedBasePackEntry())
        if not jsonStr then
            self.statusMsg = buildError(buildErr)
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

        -- B1 + I2: For incremental update overwriting a file base pack, normalize live disk newlines identically to
        -- PackManager.reload() and verify BOTH live disk AND PackManager cache match the atomic base snapshot!
        local baseEntry = self:getSelectedBasePackEntry()
        if self.targetMode == "update" and baseEntry and baseEntry.source == "file" and preview.packId == baseEntry.packId then
            local okDisk, liveDiskRaw = pcall(Storage.readPack, baseEntry.filename)
            local normDisk = (okDisk and type(liveDiskRaw) == "string") and Storage.normalizeNewlines(liveDiskRaw) or nil
            local diskMatches = (normDisk ~= nil and normDisk == baseEntry.rawSnapshot)
            local memMatches = (preview.existingRawText == baseEntry.rawSnapshot)
            if (not baseEntry.rawSnapshotOk) or (not diskMatches) or (not memMatches) then
                self.statusMsg = tr("UI_CML_Export_ErrBasePackStale")
                self.statusIsError = true
                return false
            end
        end

        local trimmedRegId = tostring(meta.regionId or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if preview.conflictType == "overwrite_file" then
            self.pendingOverwrite = {
                rawJson = jsonStr,
                packId = preview.packId,
                regionId = trimmedRegId,
                expectedFilename = preview.existingFilename,
                expectedOriginalRaw = preview.existingRawText,
                formSig = formSig,
            }
            if self.saveLocalBtn and self.saveLocalBtn.setTitle then
                self.saveLocalBtn:setTitle(tr("UI_CML_Export_Btn_ConfirmOverwrite"))
                UIUtil.paint(self.saveLocalBtn,"danger")
            end
            local isEnabled = PackManager.isPackEnabled(preview.packId)
            if (preview.previousCanvasCount or 0)>0 then
                self.statusMsg=tr("UI_CML_Mix_OverwriteArt",tostring(preview.previousCanvasCount),tostring(preview.canvasCount or 0))
            elseif isEnabled then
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
            self:refreshExistingPacksAfterSave(preview.packId, trimmedRegId)
            self.statusMsg = tr("UI_CML_Export_SavedOk", tostring(savedFname or preview.packId))
            self.statusIsError = false
            return true
        end
        self.statusMsg = tr("UI_CML_Status_ImportFail", tostring(err))
        self.statusIsError = true
        return false
    end

    function ExportPackWindow:syncFormRows(panel)
        local scroll=panel.getYScroll and panel:getYScroll() or 0
        if self.formScrollY==scroll and self.formViewHeight==panel.height then return end
        if self.formScrollY~=nil then self:closeOwnedComboPopup() end
        self.formScrollY,self.formViewHeight=scroll,panel.height
        for _,field in ipairs(self.formFields or {}) do
            local show=field.height>panel.height or Controls.rowVisible(panel,field.y,field.height)
            if show and field._cmlClipped then
                field._cmlClipped=nil
                field:setVisible(true)
            elseif not show and not field._cmlClipped and (not field.isVisible or field:isVisible()) then
                if field.isFocused and field.unfocus and field:isFocused() then field:unfocus() end
                field._cmlClipped=true
                field:setVisible(false)
            end
        end
    end

    function ExportPackWindow:drawFormLabels(panel)
        local color=Theme.current().colors.fgSecondary
        local step=getFontHeight(UIFont.Small)+3
        for _,row in ipairs(self.formLabels) do
            for n,label in ipairs(row.lines) do
                local top=row.y+(n-1)*step
                if Controls.rowVisible(panel,top,step-3) then
                    panel:drawText(label,self.layoutPad,top,color.r,color.g,color.b,1,UIFont.Small)
                end
            end
        end
    end

    function ExportPackWindow:render()
        -- Always finish the native window's stencil before the next UI layer.
        ISCollapsableWindow.render(self)
        if self.isCollapsed or ConflictUI.isOpen(self) then return end
        local pad = self.layoutPad or 16
        local font = UIFont and UIFont.Small
        local fontH = getFontHeight(font)
        local lh = fontH + 5
        local innerW = self.width - pad * 2

        if not self.formScrollPanel then self:drawFormLabels(self) end

        if self.dividerY and self.drawRect then
            self:drawRect(pad, self.dividerY, innerW, 1, 0.45, 0.55, 0.62, 0.72)
        end

        local statusTopY = self.statusTopY or ((self.btnRowY or (self.height - 44)) - lh * 2 - 6)
        local y = self.summaryY or ((self.dividerY or 300) + 6)
        local function drawLine(text, r, g, b, maxLines)
            if Theme.current().mode=="light" then
                local c=Theme.current().colors
                local ink=r==1 and (g<.6 and c.danger or c.warning) or c.fgPrimary
                r,g,b=ink.r,ink.g,ink.b
            end
            local lines = wrapTextLines(font, text, innerW, maxLines or 1)
            for li = 1, #lines do
                if y + fontH > statusTopY then
                    return
                end
                self:drawText(lines[li], pad, y, r, g, b, 1, font)
                y = y + lh
            end
        end

        -- I2: Prioritize critical warnings (incomplete scan / 2000-symbol truncation / incremental block) FIRST so they can NEVER be clipped!
        local sc = self.scan
        if sc then
            if not sc.ok or not sc.complete then
                drawLine(tr("UI_CML_Export_ErrIncomplete", tostring(sc.readErrorCount or 1)), 1.0, 0.42, 0.42, 2)
            elseif sc.incrementalBlocked then
                drawLine(tr("UI_CML_Export_ErrIncrementalOverLimit"), 1.0, 0.42, 0.42, 2)
            end
            if sc.truncated and not sc.incrementalBlocked then
                drawLine(tr("UI_CML_Export_TruncatedWarn", sc.matchedTotal, sc.exportedCount), 1.0, 0.78, 0.25, 2)
            end
            local customCount = self.iconAnalysis and #(self.iconAnalysis.customIcons or {}) or 0
            local targetHint=false
            if self.targetMode=="update" and sc.complete and not sc.truncated and not sc.incrementalBlocked then
                local target=self:getSelectedBaseRegion()
                if target and self.sourceMode=="player_only" then
                    targetHint=true
                    drawLine(tr("UI_CML_Export_ReplaceRegion",target.id),1,0.78,0.25,1)
                elseif target and self.fullMapMode and self.sourceMode=="merge_pack" then
                    targetHint=true
                    drawLine(tr("UI_CML_Export_GlobalTarget",target.id),1,0.83,0.42,1)
                end
            end
            if self.sourceMode == "merge_pack" and sc.baseCount ~= nil then
                drawLine(
                    tr("UI_CML_Export_MergeSummary", sc.baseCount, sc.addedCount or 0, sc.replacedCount or 0, sc.exportedCount),
                    0.78, 0.96, 0.82, 1
                )
            else
                drawLine(tr("UI_CML_Export_SummaryCounts", sc.textCount, sc.textureCount, sc.exportedCount), 0.78, 0.96, 0.82, 1)
            end
            if self.targetMode == "update" then
                local ent = self:getSelectedBasePackEntry()
                local otherCnt = ent and ent.pack and math.max(0, #(ent.pack.regions or {}) - 1) or 0
                -- Keep a line for unknown icon IDs in the three-line footer.
                if otherCnt > 0 and not (targetHint and customCount>0) then
                    drawLine(tr("UI_CML_Export_KeepRegionsHint", otherCnt, tostring(self.exportVersion or "1.0.1")), 0.72, 0.88, 1.0, 1)
                end
            elseif self.multiRegions and #self.multiRegions > 0 then
                drawLine(tr("UI_CML_Export_AutoGroupSummary", #self.multiRegions), 0.72, 0.88, 1.0, 1)
            end
            if customCount > 0 then
                local attrCount = #(self.iconAnalysis.requiredIconMods or {})
                local unattrList = self.iconAnalysis.unattributedIcons or {}
                local unattrCount = #unattrList
                local infoLine = tr("UI_CML_Export_CustomIconsInfo", customCount, attrCount, unattrCount)
                if unattrCount > 0 then
                    local samples = {}
                    for si = 1, math.min(3, unattrCount) do
                        samples[si] = unattrList[si]
                    end
                    infoLine = infoLine .. " [" .. table.concat(samples, ", ") .. (unattrCount > 3 and "..." or "") .. "]"
                end
                drawLine(infoLine, 1.0, 0.85, 0.45, 1)
            end
        end

        if self.statusMsg and self.statusMsg ~= "" then
            local ink=self.statusIsError and Theme.current().colors.danger or Theme.current().colors.success
            local r,g,b=ink.r,ink.g,ink.b
            UIUtil.footer(self,self.statusMsg,pad,statusTopY+2,innerW,lh*2,2,r,g,b)
        end
    end

    function ExportPackWindow:close()
        if self._cmlDisposed then return end
        self._cmlDisposed=true
        Frame.dispose(self,"close")
        self:unfocusAllTextBoxes()
        ConflictUI.dispose(self)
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

local Assets=require("CML_ThemeAssets")
local slots={}
-- Register before starting a session. Commands own their mode and gestures.
-- Each slot is scoped to selection or coverage; unavailable commands take no space.
function SelectionTool.registerToolSlot(id,def)
    if type(id)~="string" or id=="" or type(def)~="table" or type(def.action)~="function"
        or type(def.key)~="string" or def.key=="" or type(def.mode)~="string" or def.mode==""
        or (def.available~=nil and type(def.available)~="function")
        or (def.selected~=nil and type(def.selected)~="function") then return false end
    for _,entry in ipairs(slots) do if entry.id==id then return false end end
    slots[#slots+1]={id=id,def=def}
    return true
end
-- Other owners (e.g. a future drawing board) can query their own tools without
-- opening a selection, touching native symbols or starting a scan.
function SelectionTool.toolSlotsFor(mode,mapUI,session)
    local list={}
    for _,entry in ipairs(slots) do
        local d=entry.def
        if d.mode==mode and (not d.available or d.available(mapUI,session)) then list[#list+1]=entry end
    end
    return list
end
SelectionTool.registerToolSlot("canvasOutline",{
    mode="selection",key="UI_CML_Sel_CopyOutline",
    available=function() return type(CML.copySelectionToCanvas)=="function" end,
    action=function(ui,s)
        if #s.penVertices>0 or s.dragOwner or s.middlePan or SelectionTool.isExportModalOpen(ui) then return end
        local ops=snapshotOps(s.ops)
        if not ops then setSessionStatus(s,tr("UI_CML_CanvasShareUI_InvalidRegion"),true) return end
        SelectionTool.stop(ui)
        local ok,err=CML.copySelectionToCanvas(ui,{ops=ops})
        if not ok and SelectionTool.start(ui) then
            setSessionStatus(s,tr(err or "UI_CML_CanvasShareUI_Unavailable"),true)
        end
    end,
})
local function toolbarDefs(mapUI,s)
    local defs={
        {key="UI_CML_Sel_ModeRect",icon="rect",help="UI_CML_Sel_HelpRect",mode="rect"},
        {key="UI_CML_Sel_ModePen",icon="pencil",help="UI_CML_Sel_HelpPen",mode="pen"},
        {key="UI_CML_Sel_ModePan",help="UI_CML_Sel_HelpPan",mode="pan"},
        {key="UI_CML_Sel_ClosePoly",icon="check",help="UI_CML_Sel_HelpClose"},
        {key="UI_CML_Sel_Undo",icon="undo",help="UI_CML_Sel_HelpUndo"},
    }
    if s.area then
        defs[6]={key="UI_CML_Area_Reset",icon="refresh",role="danger"}
        defs[7]={key="UI_CML_Area_Keep",brush="add"}
        defs[8]={key="UI_CML_Area_Hide",brush="sub"}
        defs[9]={key="UI_CML_Coverage_KeepWins",alt="UI_CML_Coverage_LastWins",help="UI_CML_Area_PriorityHelp"}
        defs[10]={key="UI_CML_Area_Apply"}
        defs[11]={key="UI_CML_Area_Save",alt="UI_CML_Area_ConfirmReset",role="primary"}
        defs[12]={key="UI_CML_Area_Cancel",icon="close"}
    else
        defs[6]={key="UI_CML_Sel_Clear",icon="trash",help="UI_CML_Sel_HelpClear",role="danger"}
        defs[7]={key="UI_CML_Sel_Export",help="UI_CML_Sel_HelpExport",role="primary"}
        defs[8]={key="UI_CML_Sel_Exit",icon="close",help="UI_CML_Sel_HelpExit"}
    end
    local mode=s.area and "coverage" or "selection"
    for _,entry in ipairs(SelectionTool.toolSlotsFor(mode,mapUI,s)) do
        local d=entry.def
        defs[#defs+1]={key=d.key,help=d.help,icon=d.icon,slot=entry}
    end
    return defs
end
-- B42 loads the PNGs asynchronously. Only retry missing slots, and never
-- move the controls under a pointer or while a gesture owns the map.
local function busyToolbar(bar)
    local s=bar.session
    return s.dragOwner or s.middlePan or s.exportModal or (bar.isMouseOver and bar:isMouseOver())
        or (isMouseButtonDown and isMouseButtonDown(0))
end
local function iconsArrived(bar,m)
    if not m.retryAt then return false end
    local now=nowMs()
    if now<m.retryAt then return false end
    if busyToolbar(bar) then
        m.retryAt=now+250
        return false
    end
    m.attempt=m.attempt+1
    m.retryAt=m.attempt<4 and now+250*2^m.attempt or nil
    for i,d in ipairs(m.defs) do
        if d.icon and not m.icons[i] and not d.failed and Assets.iconReady(d.icon,m.size) then return true end
    end
    return false
end
local function hintY(m,height)
    if m.pauseTop and m.statusY<m.pauseBottom and m.statusY+height>m.pauseTop then return m.pauseBottom end
    return m.statusY
end
-- Split a row across the two clear spans when it fits. Do not shrink a
-- translated button just to keep it beside the native pause message.
local function splitPauseRow(positions,first,edge,width,half,pad)
    local left=math.floor(width/2)-half
    local y,cut=positions[first].y,first
    while positions[cut] and positions[cut].y==y and positions[cut].x+positions[cut].w<=left do
        cut=cut+1
    end
    if not positions[cut] or positions[cut].y~=y then return true end
    local dx=width-left-positions[cut].x
    if edge+dx>width-pad then return false end
    while positions[cut] and positions[cut].y==y do
        positions[cut].x=positions[cut].x+dx
        cut=cut+1
    end
    return true
end
local function computeToolbarMetrics(mapUI,defs)
    local mapWidth=mapUI.width or 1280
    local fontH=getFontHeight(UIFont.Small)
    local btnH=math.max(32,fontH+12,Theme.density().controlHeight)
    local pad,gap=8,4
    local maxW=math.max(40,mapWidth-24)
    local inner=math.max(1,maxW-2*pad)
    local specs,icons,pending={},{},false
    local size=fontH>=26 and 32 or 24
    for i,d in ipairs(defs) do
        icons[i]=not d.failed and Assets.iconReady(d.icon,size)
        if d.icon and not d.failed and not icons[i] then pending=true end
        local prefix=(d.mode or d.brush or d.slot) and "* " or ""
        local w=icons[i] and btnH or calcButtonWidth(prefix..tr(d.key),btnH,18)
        if d.alt then w=math.max(w,calcButtonWidth(tr(d.alt),btnH,18)) end
        specs[i]={w=math.min(w,inner)}
    end
    local positions,height=layoutButtonRows(specs,pad,pad,inner,btnH,gap,gap)
    local edges,w={},math.min(420,maxW)
    for _,pos in ipairs(positions) do
        edges[pos.y]=pos.x+pos.w
        w=math.max(w,edges[pos.y]+pad)
    end
    local top,bottom,half=UIUtil.pauseBand(mapUI,fontH)
    if top then top,bottom=top-12,bottom-12 end
    local shift,last=0,nil
    for i,pos in ipairs(positions) do
        if top and last~=pos.y and pos.y+shift<bottom and pos.y+shift+btnH>top then
            if splitPauseRow(positions,i,edges[pos.y],maxW,half+pad,pad) then
                w,edges[pos.y]=maxW,maxW-pad
            else
                shift=bottom-pos.y
            end
        end
        last=pos.y
        pos.offset=edges[pos.y]
        pos.y=pos.y+shift
    end
    for _,pos in ipairs(positions) do pos.x=pos.x+math.floor((w-pad-pos.offset)/2) end
    local m={mapWidth=mapWidth,mapHeight=mapUI.height,revision=Theme.revision(),fontH=fontH,w=w,
        padX=pad,statusY=pad+height+shift+6,placements=positions,icons=icons,size=size,defs=defs,
        pauseTop=top,pauseBottom=bottom}
    m.h=hintY(m,fontH+3)+fontH+3+pad
    if pending and not Theme.isClassic() and getTexture then m.retryAt,m.attempt=nowMs()+250,0 end
    return m
end
local function setBounds(widget,x,y,w,h)
    widget:setX(x)
    widget:setY(y)
    if widget.setWidth then widget:setWidth(w) else widget.width=w end
    if widget.setHeight then widget:setHeight(h) else widget.height=h end
end
local function drawToolButton(b)
    local bar=b.target
    local m=bar.metrics
    if m.icons[b.slotIndex] then
        local size=m.size
        local c=b.textColor
        if b.enable==false or b.enabled==false then c={r=c.r,g=c.g,b=c.b,a=.4} end
        if not Assets.drawIcon(b,b.toolDef.icon,math.floor((b.width-size)/2),math.floor((b.height-size)/2),size,c) then
            b.toolDef.failed=true
            m.icons[b.slotIndex]=false
            bar.needsLayout=true
            -- Keep the old hit box until idle, even if an ellipsis cannot fit.
            local title=tr(b.toolDef.key)
            local short=truncateText(UIFont.Small,title,b.width-10)
            if short=="" or short=="..." then
                local first=UIUtil.splitChars(title)[1]
                if first and UIUtil.measureTextWidth(UIFont.Small,first)<=b.width-10 then short=first
                elseif UIUtil.measureTextWidth(UIFont.Small,"?")<=b.width-10 then short="?" end
            end
            b.lossTitle=short
            b:setTitle(short)
        end
    end
    b.nativeRender(b)
    if b.activeTool and not Theme.isClassic() then
        local accent=Theme.current().colors.accent
        b:drawRect(6,b.height-4,b.width-12,2,1,accent.r,accent.g,accent.b)
    end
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
        o.metrics = metrics
        o.buttons={}
        o.toolSlots={}
        Controls.window(o)
        o.backgroundColor=Theme.copy(Theme.data.presets.classic_vanilla.colors.content2)
        o.borderColor=Theme.copy(Theme.data.presets.classic_vanilla.colors.borderStrong)
        return o
    end

    function SelectionToolbar:createChildren()
        ISPanel.createChildren(self)
        local m = self.metrics
        local function addBtn(idx,fn)
            local p,d=m.placements[idx],m.defs[idx]
            local title=tr(d.key)
            local function run(t)
                if not t.session.active or t.session.toolbar~=t or suspended(t.mapUI)
                    or SelectionTool.isExportModalOpen(t.mapUI) then return end
                fn(t)
            end
            local b = ISButton:new(p.x, p.y, p.w, p.h, "", self, run)
            b.slotIndex,b.toolDef=idx,d
            self.buttons[idx]=b
            b.nativeRender,b.render=b.render,drawToolButton
            if b.setTooltip then b:setTooltip(d.help and (title.." - "..tr(d.help)) or title) end
            b:initialise()
            self:addChild(b)
            return b
        end

        self.rectBtn = addBtn(1,function(t) SelectionTool.setMode(t.mapUI, "rect") end)
        self.penBtn = addBtn(2,function(t) SelectionTool.setMode(t.mapUI, "pen") end)
        self.panBtn = addBtn(3,function(t) SelectionTool.setMode(t.mapUI, "pan") end)
        self.closePolyBtn = addBtn(4,function(t) SelectionTool.finalizePenPolygon(t.mapUI) end)
        self.undoBtn = addBtn(5,function(t) SelectionTool.undo(t.mapUI) end)
        if self.session.area then
            self.clearBtn = addBtn(6,function(t) SelectionTool.clear(t.mapUI) end)
            self.keepBtn = addBtn(7,function(t) t:setBrush("add") end)
            self.hideBtn = addBtn(8,function(t) t:setBrush("sub") end)
            self.priorityBtn=addBtn(9,function(t)
                if Areas.togglePriority(t.session) then
                    setSessionStatus(t.session,"",false)
                    t:syncButtons()
                end
            end)
            self.applyBtn = addBtn(10,function(t) SelectionTool.applyAreas(t.mapUI) end)
            self.saveBtn = addBtn(11,function(t) SelectionTool.applyAreas(t.mapUI,true) end)
            if not self.session.area.canSave and self.saveBtn.setTooltip then
                self.saveBtn:setTooltip(tr("UI_CML_Coverage_" .. (self.session.area.snapshot.error or "AreaReview")))
            end
            self.exitBtn = addBtn(12,function(t) SelectionTool.stop(t.mapUI) end)
        else
            self.clearBtn = addBtn(6,function(t) SelectionTool.clear(t.mapUI) end)
            self.exportBtn = addBtn(7,function(t) SelectionTool.openExportModal(t.mapUI) end)
            self.exitBtn = addBtn(8,function(t) SelectionTool.stop(t.mapUI) end)
        end

        for i,d in ipairs(m.defs) do
            local slot=d.slot
            if slot then
                self.toolSlots[slot.id]=addBtn(i,function(t)
                    if not t.session.dragOwner and not t.session.middlePan then slot.def.action(t.mapUI,t.session) end
                end)
            end
        end
        self:syncButtons()
    end

    function SelectionToolbar:setBrush(mode)
        local s=self.session
        if s.dragOwner or #s.penVertices>0 then return end
        s.area.brush=mode
        setSessionStatus(s,"",false)
        self:syncButtons()
    end

    function SelectionToolbar:syncButtons()
        local s = self.session
        if not s then return end
        local m=self.metrics
        local width=self.mapUI.width or 1280
        if m.mapWidth~=width or m.mapHeight~=self.mapUI.height
            or m.fontH~=getFontHeight(UIFont.Small) or m.revision~=Theme.revision()
            or (m.pauseTop~=nil)~=UIUtil.pauseVisible()
            or (self.needsLayout and not busyToolbar(self)) or iconsArrived(self,m) then
            m=computeToolbarMetrics(self.mapUI,m.defs)
            self.metrics,self.needsLayout=m,nil
            setBounds(self,math.floor((width-m.w)/2),12,m.w,m.h)
            for i,b in ipairs(self.buttons) do
                local pos=m.placements[i]
                setBounds(b,pos.x,pos.y,pos.w,pos.h)
                b.toolKey,b.lossTitle=nil,nil
            end
        end
        for i,b in ipairs(self.buttons) do
            local d=b.toolDef
            local active=(d.mode and s.mode==d.mode) or (d.brush and s.area.brush==d.brush)
                or (d.slot and d.slot.def.selected and d.slot.def.selected(self.mapUI,s)) or false
            local key=d.key
            if b==self.priorityBtn and s.area.priority=="last" then key=d.alt end
            if b==self.saveBtn and s.area.confirmReset then key=d.alt end
            if b.activeTool~=active or b.toolKey~=key then
                b.activeTool,b.toolKey=active,key
                UIUtil.paint(b,active and "selected" or d.role or "light")
                local title=(active and Theme.isClassic() and "* " or "")..tr(key)
                b:setTitle(b.lossTitle or (m.icons[i] and "" or truncateText(UIFont.Small,title,b.width-10)))
                if b==self.saveBtn and s.area.canSave and b.setTooltip then b:setTooltip(tr(key)) end
                if b==self.priorityBtn and b.setTooltip then b:setTooltip(tr(key).." - "..tr(d.help)) end
            end
        end
        if self.closePolyBtn then self.closePolyBtn:setEnable(#(s.penVertices or {}) >= 3) end
        if s.area then
            local free=#s.penVertices==0 and not s.dragOwner
            self.keepBtn:setEnable(free)
            self.hideBtn:setEnable(free)
            self.priorityBtn:setEnable(free)
            local ready=free and s.area.preview~=nil and (#s.ops>0 or s.area.initialCount>0 or s.area.target.saved)
            self.applyBtn:setEnable(ready)
            self.saveBtn:setEnable(ready and s.area.canSave)
        end
        if self.undoBtn then self.undoBtn:setEnable(#s.penVertices>0 or #s.ops>0 or (s.area~=nil and #s.area.history>0)) end
        if self.clearBtn then self.clearBtn:setEnable(#(s.penVertices or {})>0 or #(s.ops or {})>0
            or (s.area~=nil and s.area.priority=="last")) end
        -- I2: Allow opening Export Modal whenever a valid selection area exists (#ops > 0),
        -- even if default non-shared scan matched 0 symbols (e.g. player only drew shared notes!).
        if self.exportBtn then self.exportBtn:setEnable(#(s.ops or {}) > 0) end
        if self.toolSlots.canvasOutline then
            self.toolSlots.canvasOutline:setEnable(#s.ops>0 and #s.penVertices==0 and not s.dragOwner and not s.middlePan)
        end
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
        if s.area and s.area.error then
            hint = tr(s.area.error)
        elseif s.area and s.area.confirmReset then
            hint = tr("UI_CML_Area_ResetWarning") .. "  /  " .. (s.area.name or s.area.target.dir)
        elseif s.statusMsg and s.statusMsg ~= "" then
            hint = s.statusMsg
        elseif s.area then
            local p=s.area.preview
            hint=tr("UI_CML_Area_Preview",p and p.show or 0,p and p.hide or 0,#s.ops) .. "  /  " .. (s.area.name or s.area.target.dir)
            if p and p.cursor then hint=hint.."  /  "..tr("UI_CML_Area_Cursor_"..p.cursor) end
        else
            hint = tr("UI_CML_Sel_StatusBar", tCnt, iCnt, cCnt)
            if scan and scan.pending then
                hint=tr("UI_CML_Sel_Scanning",scan.cursor,scan.total,scan.matchedTotal)
            elseif scan and scan.readErrorCount>0 then
                hint=tr("UI_CML_Sel_Unreadable",scan.readErrorCount)
            elseif scan and scan.dense then
                hint=tr("UI_CML_Sel_Dense",tCnt,iCnt,cCnt)
            end
        end
        local colors=Theme.current().colors
        local c=(s.statusIsError or (s.area and s.area.error)) and colors.danger or colors.fgPrimary
        local r,g,b=c.r,c.g,c.b
        local padX = (self.metrics and self.metrics.padX) or 10
        local lines = UIUtil.hudLines(self,"hintLayout",hint,self.width-padX*2)
        local statusY = hintY(self.metrics,lines.height)
        UIUtil.fitHud(self,statusY+lines.height+padX)
        UIUtil.drawLines(self,lines,padX,statusY,r,g,b)
    end

    return SelectionToolbar
end

-- =========================================================================
-- 3. Public Selection Mode Controls
-- =========================================================================

function SelectionTool.setMode(mapUI, mode)
    local s = getSession(mapUI)
    if not s or not s.active or SelectionTool.isExportModalOpen(mapUI) then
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

function SelectionTool.startAreas(mapUI,x,y)
    if not mapUI or canvasBusy(mapUI) or SelectionTool.isActive(mapUI) or SelectionTool.isExportModalOpen(mapUI)
        or not buildToolbarClass() then return false end
    local area=Areas.begin(x,y)
    if not area then return false end
    return SelectionTool.start(mapUI,area)
end

function SelectionTool.applyAreas(mapUI,persist)
    local s=getSession(mapUI)
    if not s or not s.active or not s.area or not s.area.preview or #s.penVertices>0 or s.dragOwner
        or (#s.ops==0 and s.area.initialCount==0 and not s.area.target.saved) then
        return false
    end
    if persist and s.area.target.saved and #s.ops==0 and s.area.confirmReset~=s.area.preview then
        s.area.confirmReset=s.area.preview
        s.area.error=nil
        syncToolbarState(mapUI)
        return false
    end
    s.area.confirmReset=nil
    local ok,err
    if not (CML.PackEditor and CML.PackEditor.isEditing()) then ok,err=Areas.apply(s,persist) end
    if not ok then
        s.area.error="UI_CML_Area_" .. (err or "Stale")
        if not err or err=="Stale" then s.area.preview=nil end
        syncToolbarState(mapUI)
        return false
    end
    SelectionTool.stop(mapUI)
    return true
end

function SelectionTool.start(mapUI,area,initialOps)
    mapUI = mapUI or ISWorldMap_instance
    if not mapUI or canvasBusy(mapUI) or mapUI._cmlAuthorStyle or mapUI._cmlDesk or mapUI._cmlStyle then
        return false
    end
    if CML.PackEditor and CML.PackEditor.isEditing() then
        return false
    end
    if SelectionTool.isActive(mapUI) or SelectionTool.isExportModalOpen(mapUI) then return false end
    if mapUI._cmlTextDiagnostics then mapUI._cmlTextDiagnostics:close() end
    if mapUI._cmlCoverage then mapUI._cmlCoverage:close() end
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

    -- Area rules never reuse the export selection or its cached player scan.
    local previous=getSession(mapUI)
    if area then mapUI._cmlSelectionSession=nil end
    local s = ensureSession(mapUI)
    if area then
        s.area=area
        area.previous=previous
        area.initialCount=#area.initial
        s.ops=area.initial
        area.initial=nil
    elseif initialOps then
        s.ops=initialOps
        invalidateScanCache(s)
    end
    s.active = true
    s.mode = "rect"
    clearDragState(s)
    Pan.reset(s)
    s.penVertices = {}
    setSessionStatus(s, "", false)

    local TbCls = buildToolbarClass()
    if TbCls and not s.toolbar then
        local metrics = computeToolbarMetrics(mapUI,toolbarDefs(mapUI,s))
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

function SelectionTool.startWithRegion(mapUI,region)
    local ops=snapshotOps(type(region)=="table" and region.ops,true)
    if not ops then return false,"UI_CML_CanvasShareUI_InvalidRegion" end
    if not SelectionTool.start(mapUI,nil,ops) then return false,"UI_CML_CanvasShareUI_Unavailable" end
    return true
end

function SelectionTool.stop(mapUI)
    local s = getSession(mapUI)
    if not s then
        return false
    end
    s.escapeTarget = nil
    if s.exportModal then
        s.exportModal:close()
    end
    clearDragState(s)
    s.penVertices = {}
    s.active = false
    s.cachedScan,s.cachedApi=nil,nil
    if s.toolbar then
        s.toolbar:setVisible(false)
        if mapUI and mapUI.removeChild then
            pcall(function() mapUI:removeChild(s.toolbar) end)
        end
        s.toolbar = nil
    end
    if s.area then mapUI._cmlSelectionSession=s.area.previous end
    return true
end

function SelectionTool.undo(mapUI)
    local s = getSession(mapUI)
    if not s or not s.active or SelectionTool.isExportModalOpen(mapUI) then
        return false
    end
    if #s.penVertices > 0 then
        s.penVertices[#s.penVertices] = nil
        syncToolbarState(mapUI)
        return true
    end
    if s.area or #s.ops > 0 then
        if s.area then
            if not Areas.undo(s) then return false end
            setSessionStatus(s,"",false)
        else
            s.ops[#s.ops] = nil
        end
        invalidateScanCache(s)
        refreshScanIfNeeded(mapUI, s, true)
        syncToolbarState(mapUI)
        return true
    end
    return false
end

function SelectionTool.clear(mapUI)
    local s = getSession(mapUI)
    if not s or not s.active or SelectionTool.isExportModalOpen(mapUI) then
        return false
    end
    clearDragState(s)
    s.penVertices = {}
    if s.area then Areas.reset(s) else s.ops = {} end
    invalidateScanCache(s)
    refreshScanIfNeeded(mapUI, s, true)
    setSessionStatus(s, "", false)
    syncToolbarState(mapUI)
    return true
end

function SelectionTool.finalizePenPolygon(mapUI, overrideMod)
    local s = getSession(mapUI)
    if not s or not s.active or SelectionTool.isExportModalOpen(mapUI) then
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
    if not s or not s.active or s.area or SelectionTool.isExportModalOpen(mapUI) or canvasBusy(mapUI) then
        return nil
    end
    if #(s.ops or {}) == 0 then
        setSessionStatus(s, tr("UI_CML_Export_ErrEmpty"), true)
        return nil
    end
    -- B4 & I2: Always re-scan fresh right before opening Export Modal (allow opening even with 0 non-shared matches
    -- so users who only drew shared notes can toggle "Include My Shared Notes" inside the modal!).
    local freshScan = refreshScanIfNeeded(mapUI, s, true,true)
    if not freshScan then
        if CML.openCanvasShare and not s.exportModal then
            local ok,err=shareCanvas(mapUI,s,nil,s.ops)
            if ok then return true end
            setSessionStatus(s,tr(err or "UI_CML_CanvasShareUI_Unavailable"),true)
            return nil
        end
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
    local metrics = computeExportModalMetrics(sw, sh, false)
    local mw = metrics.mw
    local mh = metrics.mh
    local mx = math.max(12, math.floor((sw - mw) / 2))
    local my = math.max(12, math.floor((sh - mh) / 2))
    local modal = ModalCls:new(mx, my, mw, mh, mapUI, s, freshScan, metrics, { fullMap = false })
    modal:initialise()
    modal:addToUIManager()
    if modal.bringToTop then
        modal:bringToTop()
    end
    s.exportModal = modal
    return modal
end

-- P3.5a: Opens Export Pack Modal directly for ALL player-drawn symbols on the whole map (no area selection needed!)
function SelectionTool.openFullMapExportModal(mapUI)
    mapUI = mapUI or ISWorldMap_instance
    if not mapUI or canvasBusy(mapUI) or mapUI._cmlAuthorStyle or mapUI._cmlDesk or mapUI._cmlStyle
        or SelectionTool.isActive(mapUI) or SelectionTool.isExportModalOpen(mapUI) then
        return nil
    end
    if CML.PackEditor and CML.PackEditor.isEditing() then
        return nil
    end
    if mapUI._cmlTextDiagnostics then mapUI._cmlTextDiagnostics:close() end
    if mapUI._cmlCoverage then mapUI._cmlCoverage:close() end
    -- Deactivate vanilla drawing tool & close PackManagerWindow cleanly
    if mapUI.symbolsUI and mapUI.symbolsUI.currentTool then
        if type(mapUI.symbolsUI.setCurrentTool) == "function" then
            pcall(function() mapUI.symbolsUI:setCurrentTool(nil) end)
        else
            mapUI.symbolsUI.currentTool = nil
        end
    end
    if mapUI._cmlPackManagerWin and mapUI._cmlPackManagerWin:isVisible() then
        mapUI._cmlPackManagerWin:close()
    end
    mapUI._cmlQuickPinRects = {}
    mapUI._cmlMouseOverPin = nil
    mapUI._cmlExpandedPinKey = nil
    mapUI._cmlExpandedPinRect = nil
    mapUI._cmlExpandedPinAnchor = nil

    local symAPI = Engine._resolveMapSymbolsAPI(mapUI)
    if not symAPI then
        if CML.openCanvasShare and shareCanvas(mapUI,ensureSession(mapUI),nil,nil) then return true end
        return nil
    end
    local freshScan = Exporter.scanSymbols(symAPI, nil, { fullMap = true, includeShared = false, skipFingerprint = true })
    if not freshScan then
        return nil
    end
    local ModalCls = buildExportModalClass()
    if not ModalCls then
        return nil
    end

    local s = ensureSession(mapUI)
    if s.exportModal then
        s.exportModal:close()
    end

    local sw = (getCore and getCore():getScreenWidth()) or (mapUI.width or 1280)
    local sh = (getCore and getCore():getScreenHeight()) or (mapUI.height or 720)
    local metrics = computeExportModalMetrics(sw, sh, true)
    local mw = metrics.mw
    local mh = metrics.mh
    local mx = math.max(12, math.floor((sw - mw) / 2))
    local my = math.max(12, math.floor((sh - mh) / 2))
    local modal = ModalCls:new(mx, my, mw, mh, mapUI, s, freshScan, metrics, { fullMap = true })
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

local function isPointOverToolbar(session, x, y)
    local tb = session and session.toolbar
    if not tb or not tb:isVisible() then
        return false
    end
    return x >= tb.x and y >= tb.y and x < (tb.x + tb.width) and y < (tb.y + tb.height)
end

function SelectionTool.render(mapUI)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    if not s or not s.active then
        return
    end
    local mapAPI = mapUI.mapAPI
    if not mapAPI or type(mapAPI.worldToUIX) ~= "function" or type(mapAPI.worldToUIY) ~= "function" then
        return
    end

    Pan.update(mapUI,s,s.dragOwner or SelectionTool.isExportModalOpen(mapUI),isPointOverToolbar)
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

    if s.area then
        Areas.render(mapUI,mapAPI,s)
        return
    end

    -- 4. Highlight matched symbols via viewport culling + live index & fingerprint verification (B4, Nit 2)
    local scan = refreshScanIfNeeded(mapUI, s, false)
    if scan and #scan.items > 0 and not SelectionTool.isExportModalOpen(mapUI) then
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
                if onScreen and scan.dense then
                    if mapUI.drawRect then mapUI:drawRect(sx-2,sy-2,4,4,0.88,0.2,0.95,0.55) end
                elseif onScreen then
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

function SelectionTool.onWorldMapMouseDown(mapUI, x, y)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    -- Modal lock while ExportPackWindow is open (works in BOTH area-selection and standalone full-map export!)
    if SelectionTool.isExportModalOpen(mapUI) then
        local target=not s.sharing and s.exportModal and ConflictUI.frontTarget(s.exportModal)
        if target and target.bringToTop then target:bringToTop() end
        return true
    end
    if not s or not s.active then
        return false
    end
    if s.middlePan then return true end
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
    local modMode = s.area and s.area.brush or readModifierMode()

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
    if suspended(mapUI) then return false end
    if SelectionTool.isExportModalOpen(mapUI) then
        return true
    end
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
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
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    if SelectionTool.isExportModalOpen(mapUI) then
        if s then clearDragState(s) end
        return true
    end
    if not s or not s.active then
        return false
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
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    return SelectionTool.isExportModalOpen(mapUI) or (s ~= nil and s.middlePan ~= nil)
end

function SelectionTool.onWorldMapRightMouseDown(mapUI)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    if SelectionTool.isExportModalOpen(mapUI) then
        if s then s.rightDownConsumed = true end
        return true
    end
    if not s or not s.active then
        return false
    end
    -- B3: Consume RightMouseDown/Up as a matched pair while Selection Mode is active!
    s.rightDownConsumed = true
    return true
end

function SelectionTool.onWorldMapRightMouseUp(mapUI)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    if SelectionTool.isExportModalOpen(mapUI) then
        if s then s.rightDownConsumed = false end
        return true
    end
    if not s or not s.active then
        return false
    end
    local wasConsumed = s.rightDownConsumed
    s.rightDownConsumed = false
    if s.middlePan then return true end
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
    if suspended(mapUI) then return false end
    local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
    local spaceCode = (Keyboard and Keyboard.KEY_SPACE) or 57
    local retCode = (Keyboard and Keyboard.KEY_RETURN) or 28
    local backCode = (Keyboard and Keyboard.KEY_BACK) or 14
    local cCode = (Keyboard and Keyboard.KEY_C) or 46
    local sCode = (Keyboard and Keyboard.KEY_S) or 31

    if SelectionTool.isExportModalOpen(mapUI) then
        if SelectionTool.hasReview(mapUI) then return true end
        -- I4: Also consume actual bound Map / Toggle UI keys (e.g. M) so pressing M never closes map & loses form!
        return key == escCode or key == cCode or key == sCode or key == spaceCode or isBoundMapToggleKey(key)
    end
    local s = getSession(mapUI)
    if not s then
        return false
    end
    -- Consume debounced ESC even for standalone full-map export modal so same-tap ESC never closes ISWorldMap!
    if key == escCode and (nowMs() - (s.lastEscCloseMs or -10000)) <= SelectionTool.ESC_DEBOUNCE_MS then
        return true
    end
    if not s.active then
        return false
    end
    return key == escCode or key == spaceCode or key == retCode or key == backCode
end

-- Returns true if keyPress should be blocked from reaching ISWorldMap (does NOT close on press!)
function SelectionTool.onKeyPress(mapUI, key)
    if suspended(mapUI) then return false end
    if SelectionTool.isExportModalOpen(mapUI) then
        local s=getSession(mapUI)
        if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) and not s.sharing and not s.escapeTarget then
            s.escapeTarget=ConflictUI.frontTarget(s.exportModal)
        end
        return true
    end
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
    local retCode = (Keyboard and Keyboard.KEY_RETURN) or 28
    local backCode = (Keyboard and Keyboard.KEY_BACK) or 14
    local spaceCode = (Keyboard and Keyboard.KEY_SPACE) or 57
    if key == escCode or key == retCode or key == backCode or key == spaceCode then
        return true
    end
    return false
end

-- Handles one-layer ESC & Pen shortcuts cleanly on onKeyRelease (B2: debounced against textbox onOtherKey ESC!)
function SelectionTool.onKeyRelease(mapUI, key)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    if not s then
        return false
    end
    local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
    if key==escCode then
        local target=s.escapeTarget
        s.escapeTarget=nil
        -- A button may have dismissed this layer between press and release.
        if target and (not s.exportModal or target~=ConflictUI.frontTarget(s.exportModal)) then return true end
    end
    if s.sharing then return true end
    local retCode = (Keyboard and Keyboard.KEY_RETURN) or 28
    local backCode = (Keyboard and Keyboard.KEY_BACK) or 14

    if SelectionTool.isExportModalOpen(mapUI) then
        if key == escCode then
            local modal=s.exportModal
            local at=modal.fieldEscapeAt
            modal.fieldEscapeAt=nil
            if not at or nowMs()-at>SelectionTool.ESC_DEBOUNCE_MS then modal:handleEscape() end
        end
        return true -- Block ALL map hotkeys (C/S/ESC) while ExportPackWindow is open!
    end

    -- B2: If ExportPackWindow was JUST closed by ISTextEntryBox:onOtherKey(ESC) in the same tap, consume without closing next layer!
    if key == escCode and (nowMs() - (s.lastEscCloseMs or -10000)) <= SelectionTool.ESC_DEBOUNCE_MS then
        return true
    end

    if not s.active then
        return false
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
CML.startCoverageAreas = SelectionTool.startAreas
CML.openFullMapExport = SelectionTool.openFullMapExportModal
CML.shouldBlockMapRightClick = SelectionTool.shouldBlockMapRightClick

return SelectionTool
