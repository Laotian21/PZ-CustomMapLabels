-- Export form and canvas-share handoff. The selection controller owns the
-- active session. Bind once per controller so the ISUI class stays lazy.
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Frame=require("CML_DialogFrame")
local Exporter = require("CML_PackExporter")
local ConflictUI = require("CML_ConflictUI")
local Mixed = require("CML_MixedExport")
local ExportSources=require("CML_ExportSources")
local Json = require("CML_Json")
local PackManager = require("CML_PackManager")
local Storage = require("CML_Storage")
local Schema = require("CML_PackSchema")
local Engine = require("CML_Engine")
local UIUtil = require("CML_Packs_UIUtil")
local Pan = require("CML_MapPan")
local singleLine = require("CML_Registry").singleLine
local getFontHeight = UIUtil.getFontHeight
local measureTextWidth = UIUtil.measureTextWidth
local calcButtonWidth = UIUtil.calcButtonWidth
local truncateText = UIUtil.truncateText
local wrapTextLines = UIUtil.wrapTextLines
local layoutButtonRows = UIUtil.layoutButtonRows

local Form = {}

function Form.bind(context)
    local CML, tr, nowMs = context.cml, context.tr, context.nowMs
    local getSession, canvasBusy = context.getSession, context.canvasBusy
    local snapshotOps, clearDragState = context.snapshotOps, context.clearDragState

    local function buildError(why)
        if type(why)=="string" and why:sub(1,7)=="UI_CML_" then return tr(why) end
        return tr("UI_CML_Export_ErrBuild", tostring(why))
    end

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
        { key = "postStrategy", textKey = "UI_CML_Export_Post_Title" },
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
            o.postStrategy = "handoff"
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
            addLabel("postStrategy")
            self.rowY.postStrategy = y
            self.postStrategyBtn = ISButton:new(fieldX,y,fieldW,rowH,"",self,self.onCyclePostStrategy)
            self.postStrategyBtn:initialise();UIUtil.paint(self.postStrategyBtn,"flat");formParent:addChild(self.postStrategyBtn)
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

        function ExportPackWindow:onCyclePostStrategy()
            local order={"handoff","hide","copy"};local next=1
            for i,v in ipairs(order) do if v==self.postStrategy then next=i%#order+1;break end end
            self.postStrategy=order[next]
            local Sources=require("CML_ExportSources")
            Sources.setPostStrategy(self.session,self.postStrategy)
            self:syncToggleTitles();self:invalidateOverwriteConfirm()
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
            if self.postStrategyBtn then
                local Sources=require("CML_ExportSources")
                local labels=Sources.strategyLabels()
                self.postStrategyBtn:setTitle(tr("UI_CML_Export_Post_Title")..": "..tr(labels[self.postStrategy or "handoff"]))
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
            if self.selectionReview then return self:openSelectionReview(true) end
            return self:openSources(true)
        end

        function ExportPackWindow:openSelectionReview(fromForm)
            if self.fullMapMode or self.session.exportModal~=self or not self:isVisible() then return false end
            local state=ExportSources.get(self.session)
            if not fromForm then
                local _,_,i,j=ExportSources.region(state,self.existingPacks)
                self.selectedBasePackIdx,self.selectedBaseRegionIdx=i,j
                self.sourceMode=state.pack and #self.existingPacks>0 and (state.native and "merge_pack" or "pack_only") or "player_only"
                self:recomputeEffectiveExport()
            end
            self.selectionReview=true
            self:syncToggleTitles()
            return self:openSources(false,state)
        end

        function ExportPackWindow:openSources(combined,choices)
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
            if choices then
                ExportSources.sync(choices,selected,reg,ops)
                choices.counts.native=#native
                choices.pending=false
                sources.choices=choices
                sources.morePacks=#self.existingPacks>1
                sources.moreRegions=regions and #regions>1
                sources.native,sources.pack=choices.native,choices.pack and reg~=nil
                sources.nativeInvalid=not ps or not ps.ok or not ps.complete or ps.truncated
                function sources.pick(regionOnly)
                    if self.session.exportModal~=self or self.session.sharing or not reg then return end
                    choices.pack=true
                    self.sourceMode=choices.native and "merge_pack" or "pack_only"
                    if regionOnly then self:onCycleTargetRegion() else self:onCycleTargetPack() end
                    self:openSelectionReview(true)
                end
            end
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
            local raw,err
            if not choices then raw,err=sources.build(sources.native,sources.pack) end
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
                if choices and (self.session.exportSources~=choices or not self.session.active
                    or Json.encode({ops=snapshotOps(self.session.ops)})~=scope
                    or Json.encode({ops=self.frozenOps})~=scope) then return false end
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
                    local ExportSources=require("CML_ExportSources")
                    local postItems=self.scan and self.scan.items or {}
                    local symAPI=Engine._resolveMapSymbolsAPI(self.mapUI)
                    local strategy=self.postStrategy or ExportSources.get(self.session).postStrategy
                    local deferredHandoff=false
                    if strategy=="handoff" and not PackManager.isPackEnabled(frozen.packId) then
                        deferredHandoff=true
                    elseif strategy~="copy" then
                        local postOk,postErr=ExportSources.postExport(self.session,postItems,{copyOnly=false,verified=true,packSaved=true,
                            mapUI=self.mapUI,symAPI=symAPI,packId=frozen.packId,saveHash=nil,targetKind="pack",targetId=frozen.packId})
                        if not postOk then
                            self.statusMsg=tr("UI_CML_Status_ImportFail",tostring(postErr));self.statusIsError=true;return false
                        end
                    end
                    Engine.sync(self.mapUI)
                    if self.mapUI and self.mapUI._cmlPackManagerWin then
                        self.mapUI._cmlPackManagerWin:refreshData(frozen.packId)
                    end
                    -- B1 + B2 + I1: Reload base packs & bind to the ACTUALLY saved packId + regionId!
                    self:refreshExistingPacksAfterSave(frozen.packId, frozen.regionId)
                    self.statusMsg = deferredHandoff
                        and tr("UI_CML_Export_SavedHandoffPending", tostring(savedFname or frozen.packId))
                        or tr("UI_CML_Export_SavedOk", tostring(savedFname or frozen.packId))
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
                local ExportSources=require("CML_ExportSources")
                local postItems=self.scan and self.scan.items or {}
                local symAPI=Engine._resolveMapSymbolsAPI(self.mapUI)
                local strategy=self.postStrategy or ExportSources.get(self.session).postStrategy
                local deferredHandoff=false
                if strategy=="handoff" and not PackManager.isPackEnabled(preview.packId) then
                    deferredHandoff=true
                elseif strategy~="copy" then
                    local postOk,postErr=ExportSources.postExport(self.session,postItems,{copyOnly=false,verified=true,packSaved=true,
                        mapUI=self.mapUI,symAPI=symAPI,packId=preview.packId,saveHash=nil,targetKind="pack",targetId=preview.packId})
                    if not postOk then
                        self.statusMsg=tr("UI_CML_Status_ImportFail",tostring(postErr));self.statusIsError=true;return false
                    end
                    Engine.sync(self.mapUI)
                end
                if self.mapUI and self.mapUI._cmlPackManagerWin then
                    self.mapUI._cmlPackManagerWin:refreshData(preview.packId)
                end
                self:refreshExistingPacksAfterSave(preview.packId, trimmedRegId)
                self.statusMsg = deferredHandoff
                    and tr("UI_CML_Export_SavedHandoffPending", tostring(savedFname or preview.packId))
                    or tr("UI_CML_Export_SavedOk", tostring(savedFname or preview.packId))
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

    return {
        buildClass = buildExportModalClass,
        metrics = computeExportModalMetrics,
        shareCanvas = shareCanvas,
    }
end

return Form
