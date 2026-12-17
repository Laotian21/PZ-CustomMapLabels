-- CustomMapLabels P2 -- In-Game Vector Label Pack Manager UI, Clipboard Import Preview & Map Quick-Toggle Pins
-- Pure ASCII source code. All user-facing Chinese/English labels come from Translate/{CN,EN}/UI.json via getText().

local Options = require("CML_Options")
local PacksOptions = require("CML_Packs_Options")
local PackManager = require("CML_PackManager")
local Engine = require("CML_Engine")
local UIUtil = require("CML_Packs_UIUtil")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local PackManagerUI = CML.PackManagerUI or {}

PackManagerUI.QUICK_PIN_MIN_ZOOM = 8.5
PackManagerUI.QUICK_PIN_EXPAND_ZOOM = 12.0
PackManagerUI.QUICK_PIN_MAX_ZOOM = 17.0

local function tr(key, ...)
    if type(getText) == "function" then
        local ok, val = pcall(getText, key, ...)
        if ok and type(val) == "string" then
            return val
        end
    end
    return key
end

local function isChineseLocale()
    if Translator and type(Translator.getLanguage) == "function" then
        local ok, lang = pcall(function()
            local l = Translator.getLanguage()
            return l and l:name() or ""
        end)
        if ok and type(lang) == "string" then
            local up = lang:upper()
            return up == "CN" or up == "ZH" or up == "CH"
        end
    end
    return false
end

function PackManagerUI.resolveLocalizedName(nameObj)
    if type(nameObj) == "string" then
        return nameObj
    end
    if type(nameObj) ~= "table" then
        return ""
    end
    if isChineseLocale() then
        return nameObj.cn or nameObj.en or ""
    end
    return nameObj.en or nameObj.cn or ""
end

local function safeCopyClipboard(text)
    if Clipboard and type(Clipboard.setClipboard) == "function" and type(text) == "string" then
        local ok = pcall(Clipboard.setClipboard, text)
        return ok == true
    end
    return false
end

local function safeReadClipboard()
    if Clipboard and type(Clipboard.getClipboard) == "function" then
        local ok, text = pcall(Clipboard.getClipboard)
        if ok and type(text) == "string" then
            return text
        end
    end
    return nil
end

local measureTextWidth = UIUtil.measureTextWidth
local getFontHeight = UIUtil.getFontHeight
local calcButtonWidth = UIUtil.calcButtonWidth
local truncateText = UIUtil.truncateText
local wrapTextLines = UIUtil.wrapTextLines
local layoutButtonRows = UIUtil.layoutButtonRows

local function ensureBaseISUI()
    if not ISCollapsableWindow and type(require) == "function" then
        pcall(require, "ISUI/ISCollapsableWindow")
    end
    if not ISScrollingListBox and type(require) == "function" then
        pcall(require, "ISUI/ISScrollingListBox")
    end
    if not ISButton and type(require) == "function" then
        pcall(require, "ISUI/ISButton")
    end
    return ISCollapsableWindow ~= nil and ISScrollingListBox ~= nil and ISButton ~= nil
end

-- =========================================================================
-- 1. Clipboard Import Preview Modal (CML_ImportPreviewWindow)
-- =========================================================================

local ImportPreviewWindow = nil

local function buildImportPreviewClass()
    if ImportPreviewWindow then
        return ImportPreviewWindow
    end
    if not ensureBaseISUI() then
        return nil
    end

    ImportPreviewWindow = ISCollapsableWindow:derive("CML_ImportPreviewWindow")

    function ImportPreviewWindow:createChildren()
        ISCollapsableWindow.createChildren(self)
        local pad = 14
        local fontH = getFontHeight(UIFont and UIFont.Small)
        local btnH = math.max(28, fontH + 10)
        local innerW = self.width - pad * 2
        self.layoutPad = pad

        -- Optional Copy Workshop URL button when missing icon mods carry Workshop IDs
        local firstUrl = nil
        if self.preview.ok and self.preview.missingIconMods then
            for _, modInfo in ipairs(self.preview.missingIconMods) do
                if modInfo.url and modInfo.url ~= "" then
                    firstUrl = modInfo.url
                    break
                end
            end
        end

        -- B2: Make overwrite action unmistakable on the button itself!
        local isOverwrite = (self.preview and self.preview.conflictType == "overwrite_file")
        local confirmTitle = isOverwrite and tr("UI_CML_Import_ConfirmOverwrite") or tr("UI_CML_Import_Confirm")
        local confirmW = math.max(
            calcButtonWidth(tr("UI_CML_Import_Confirm"), 104, 22),
            calcButtonWidth(tr("UI_CML_Import_ConfirmOverwrite"), 104, 22)
        )
        local cancelW = calcButtonWidth(tr("UI_CML_Btn_Cancel"), 84, 22)
        local copyW = firstUrl and calcButtonWidth(tr("UI_CML_Btn_CopyWorkshop"), 120, 22) or 0

        -- I1: Flow-wrap bottom buttons with true unshrunk widths so ISButton:new() never causes overlaps
        local specs = {}
        local idxCopy, idxConfirm, idxCancel
        if firstUrl then
            specs[#specs + 1] = { w = copyW }
            idxCopy = #specs
        end
        specs[#specs + 1] = { w = confirmW }
        idxConfirm = #specs
        specs[#specs + 1] = { w = cancelW, alignRight = true }
        idxCancel = #specs

        local _, btnBlockH = layoutButtonRows(specs, pad, 0, innerW, btnH, 10, 6)
        local yBtnTop = self.height - pad - btnBlockH
        local pos = layoutButtonRows(specs, pad, yBtnTop, innerW, btnH, 10, 6)
        self.btnRowY = yBtnTop

        local cp = pos[idxConfirm]
        self.confirmBtn = ISButton:new(cp.x, cp.y, cp.w, cp.h, confirmTitle, self, self.onConfirmImport)
        self.confirmBtn:initialise()
        self:addChild(self.confirmBtn)

        local xcp = pos[idxCancel]
        self.cancelBtn = ISButton:new(xcp.x, xcp.y, xcp.w, xcp.h, tr("UI_CML_Btn_Cancel"), self, self.close)
        self.cancelBtn:initialise()
        self:addChild(self.cancelBtn)

        local canImport = self.preview.ok
            and (not self.preview.overBudget)
            and (self.preview.conflictType ~= "api_conflict")
        if self.confirmBtn.setEnable then
            self.confirmBtn:setEnable(canImport)
        end

        if firstUrl and idxCopy then
            self.firstWorkshopUrl = firstUrl
            local up = pos[idxCopy]
            self.copyUrlBtn = ISButton:new(up.x, up.y, up.w, up.h, tr("UI_CML_Btn_CopyWorkshop"), self, self.onCopyFirstWorkshopUrl)
            self.copyUrlBtn:initialise()
            self:addChild(self.copyUrlBtn)
        end
    end

    function ImportPreviewWindow:onCopyFirstWorkshopUrl()
        if self.firstWorkshopUrl and safeCopyClipboard(self.firstWorkshopUrl) then
            self.statusMsg = tr("UI_CML_Status_CopiedUrl")
        end
    end

    function ImportPreviewWindow:onConfirmImport()
        if not self.preview or not self.preview.ok then
            return
        end
        local allowOverwrite = (self.preview.conflictType == "overwrite_file")
        local ok, err, _, savedFilename = PackManager.importFromJson(self.rawJson, {
            allowOverwrite = allowOverwrite,
            expectedFilename = allowOverwrite and self.preview.existingFilename or nil,
            expectedOriginalRaw = allowOverwrite and self.preview.existingRawText or nil,
        })
        if ok then
            if self.parentManager then
                self.parentManager:refreshData(self.preview.packId)
                self.parentManager:setStatus(
                    tr("UI_CML_Status_ImportOk", tostring(savedFilename or self.preview.packId)),
                    false
                )
            end
            self:close()
        else
            if self.parentManager then
                self.parentManager:refreshData(self.preview.packId)
            end
            self.statusMsg = tr("UI_CML_Status_ImportFail", tostring(err))
        end
    end

    function ImportPreviewWindow:render()
        ISCollapsableWindow.render(self)
        local pad = self.layoutPad or 14
        local fontS = UIFont and UIFont.Small
        local fontM = UIFont and UIFont.Medium
        local fontH = getFontHeight(fontS)
        local medH = getFontHeight(fontM)
        local lh = fontH + 5
        local innerW = self.width - pad * 2
        local y = self:titleBarHeight() + 12
        local statusTopY = (self.btnRowY or (self.height - 44)) - lh * 2 - 6
        local p = self.preview

        local function drawWrapped(text, r, g, b, font, maxLines, indent)
            local xOff = indent or 0
            local f = font or fontS
            local step = (f == fontM) and (medH + 5) or lh
            local lines = wrapTextLines(f, text, innerW - xOff, maxLines or 2)
            for i = 1, #lines do
                if y + fontH > statusTopY then
                    return
                end
                self:drawText(lines[i], pad + xOff, y, r, g, b, 1, f)
                y = y + step
            end
        end

        if not p or not p.ok then
            drawWrapped(tr("UI_CML_Import_Invalid"), 1, 0.35, 0.35, fontM, 2)
            y = y + 4
            drawWrapped(tostring(p and p.err or "unknown error"), 0.95, 0.75, 0.75, fontS, 3)
            return
        end

        local displayName = PackManagerUI.resolveLocalizedName(p.name)
        local titleLine = truncateText(fontM, displayName .. " (" .. tostring(p.packId) .. ")", innerW)
        self:drawText(titleLine, pad, y, 1, 1, 1, 1, fontM)
        y = y + medH + 6

        -- B2: Draw critical conflict/overwrite/over-budget banners FIRST so they can NEVER be clipped off
        -- under large fonts or long pack/author names!
        local function drawBanner(text, br, bg, bb, trR, trG, trB)
            local lines = wrapTextLines(fontS, text, innerW - 14, 2)
            local boxH = #lines * lh + 8
            if self.drawRect then
                self:drawRect(pad, y, innerW, boxH, 0.28, br, bg, bb)
                self:drawRectBorder(pad, y, innerW, boxH, 0.85, br, bg, bb)
            end
            local ty = y + 4
            for i = 1, #lines do
                self:drawText(lines[i], pad + 7, ty, trR, trG, trB, 1, fontS)
                ty = ty + lh
            end
            y = y + boxH + 6
        end

        if p.conflictType == "overwrite_file" then
            drawBanner(tr("UI_CML_Import_OverwriteWarn", tostring(p.existingFilename)), 0.95, 0.68, 0.15, 1.0, 0.86, 0.35)
        elseif p.conflictType == "api_conflict" then
            drawBanner(tr("UI_CML_Import_ApiConflict"), 0.95, 0.25, 0.25, 1.0, 0.45, 0.45)
        end

        if p.overBudget then
            drawBanner(tr("UI_CML_Import_OverBudget"), 0.95, 0.25, 0.25, 1.0, 0.45, 0.45)
        end

        -- Secondary details fill remaining space cleanly
        local metaLine = tr("UI_CML_Import_Meta", tostring(p.author ~= "" and p.author or "-"), tostring(p.version))
        drawWrapped(metaLine, 0.85, 0.85, 0.85, fontS, 1)

        local countLine = tr("UI_CML_Import_Counts", p.regionCount, p.textCount, p.textureCount, p.symbolCount)
        drawWrapped(countLine, 0.85, 0.95, 0.85, fontS, 1)

        drawWrapped(tr("UI_CML_Import_DefaultOffHint"), 0.7, 0.85, 1.0, fontS, 1)
        y = y + 2

        if p.missingIcons and #p.missingIcons > 0 then
            drawWrapped(tr("UI_CML_MissingIcons_Header", #p.missingIcons), 1.0, 0.75, 0.25, fontS, 1)
            local shown = 0
            for _, modInfo in ipairs(p.missingIconMods or {}) do
                shown = shown + 1
                if shown <= 4 then
                    local label
                    if modInfo.modId ~= "" then
                        label = "- " .. tostring(modInfo.name)
                        if modInfo.workshopId ~= "" then
                            label = label .. " [Workshop: " .. modInfo.workshopId .. "]"
                        end
                        label = label .. " (" .. table.concat(modInfo.symbolIds, ", ") .. ")"
                    else
                        label = "- " .. tr("UI_CML_MissingIcons_UnknownMod") .. ": " .. table.concat(modInfo.symbolIds, ", ")
                    end
                    drawWrapped(label, 1.0, 0.85, 0.55, fontS, 1, 8)
                end
            end
        end

        if self.statusMsg and self.statusMsg ~= "" then
            local sLines = wrapTextLines(fontS, self.statusMsg, innerW, 2)
            local sy = statusTopY + 2
            for i = 1, #sLines do
                self:drawText(sLines[i], pad, sy, 0.95, 0.9, 0.4, 1, fontS)
                sy = sy + lh
            end
        end
    end

    function ImportPreviewWindow:close()
        self:setVisible(false)
        self:removeFromUIManager()
        if self.parentManager and self.parentManager.previewModal == self then
            self.parentManager.previewModal = nil
        end
    end

    function ImportPreviewWindow:new(x, y, width, height, rawJson, preview, parentManager)
        local o = ISCollapsableWindow.new(self, x, y, width, height)
        o.title = tr("UI_CML_Import_Title")
        o.resizable = false
        o.rawJson = rawJson
        o.preview = preview
        o.parentManager = parentManager
        o.statusMsg = ""
        o.backgroundColor = { r = 0.08, g = 0.09, b = 0.11, a = 0.95 }
        o.borderColor = { r = 0.45, g = 0.50, b = 0.58, a = 0.9 }
        return o
    end

    return ImportPreviewWindow
end

-- =========================================================================
-- 2. Main Pack Manager Window (CML_PackManagerWindow)
-- =========================================================================

local PackManagerWindow = nil

local function buildPackManagerClass()
    if PackManagerWindow then
        return PackManagerWindow
    end
    if not ensureBaseISUI() then
        return nil
    end

    PackManagerWindow = ISCollapsableWindow:derive("CML_PackManagerWindow")

    function PackManagerWindow:createChildren()
        ISCollapsableWindow.createChildren(self)

        local pad = 14
        local fontS = UIFont and UIFont.Small
        local fontM = UIFont and UIFont.Medium
        local fontH = getFontHeight(fontS)
        local medH = getFontHeight(fontM)
        local btnH = math.max(28, fontH + 10)
        local topY = self:titleBarHeight() + 10
        local gap = 8

        self.layoutPad = pad
        self.layoutFontH = fontH
        self.layoutMedH = medH

        -- I1: Flow-wrap top toolbar buttons using true unshrunk widths so ISButton:new() never causes overlaps
        local reloadW = calcButtonWidth(tr("UI_CML_Btn_ReloadPacks"), 92, 20)
        local importW = calcButtonWidth(tr("UI_CML_Btn_ImportClipboard"), 100, 20)
        local exportW = calcButtonWidth(tr("UI_CML_Btn_ExportArea"), 92, 20)
        local fullMapW = calcButtonWidth(tr("UI_CML_Btn_ExportFullMap"), 100, 20)
        local pinsW = math.max(
            calcButtonWidth(tr("UI_CML_Btn_QuickPinsOn"), 96, 20),
            calcButtonWidth(tr("UI_CML_Btn_QuickPinsOff"), 96, 20)
        )
        local closeW = calcButtonWidth(tr("UI_CML_Btn_Close"), 68, 20)

        local availTopW = self.width - pad * 2
        local topPos, topBtnBlockH = layoutButtonRows(
            {
                { w = reloadW },
                { w = importW },
                { w = exportW },
                { w = fullMapW },
                { w = pinsW },
                { w = closeW, alignRight = true },
            },
            pad, topY, availTopW, btnH, gap, 6
        )

        self.reloadBtn = ISButton:new(topPos[1].x, topPos[1].y, topPos[1].w, topPos[1].h, tr("UI_CML_Btn_ReloadPacks"), self, self.onReloadPacks)
        self.reloadBtn:initialise()
        self:addChild(self.reloadBtn)

        self.importBtn = ISButton:new(topPos[2].x, topPos[2].y, topPos[2].w, topPos[2].h, tr("UI_CML_Btn_ImportClipboard"), self, self.onImportClipboard)
        self.importBtn:initialise()
        self:addChild(self.importBtn)

        self.exportAreaBtn = ISButton:new(topPos[3].x, topPos[3].y, topPos[3].w, topPos[3].h, tr("UI_CML_Btn_ExportArea"), self, self.onStartExportArea)
        self.exportAreaBtn:initialise()
        self:addChild(self.exportAreaBtn)

        self.exportFullMapBtn = ISButton:new(topPos[4].x, topPos[4].y, topPos[4].w, topPos[4].h, tr("UI_CML_Btn_ExportFullMap"), self, self.onStartExportFullMap)
        self.exportFullMapBtn:initialise()
        self:addChild(self.exportFullMapBtn)

        local pinsInitTitle = PacksOptions.areQuickTogglePinsEnabled() and tr("UI_CML_Btn_QuickPinsOn") or tr("UI_CML_Btn_QuickPinsOff")
        self.quickPinsBtn = ISButton:new(topPos[5].x, topPos[5].y, topPos[5].w, topPos[5].h, pinsInitTitle, self, self.onToggleQuickPins)
        if self.quickPinsBtn.setTooltip then
            self.quickPinsBtn:setTooltip(tr("UI_CML_EnableQuickPins_Tooltip"))
        end
        self.quickPinsBtn:initialise()
        self:addChild(self.quickPinsBtn)

        self.closeBtn = ISButton:new(topPos[6].x, topPos[6].y, topPos[6].w, topPos[6].h, tr("UI_CML_Btn_Close"), self, self.close)
        self.closeBtn:initialise()
        self:addChild(self.closeBtn)

        local bodyY = topY + topBtnBlockH + 10
        local footerH = fontH + 14
        local bodyH = math.max(180, self.height - bodyY - footerH - pad)
        local leftW = math.max(220, math.min(360, math.floor((self.width - pad * 2 - 14) * 0.36)))
        local rightX = pad + leftW + 14
        local rightW = math.max(240, self.width - rightX - pad)

        self.packBadgeColW = math.ceil(math.max(
            measureTextWidth(fontS, "[ON]"),
            measureTextWidth(fontS, "[OFF]"),
            measureTextWidth(fontS, "[EDIT]")
        )) + 14
        self.regionBadgeColW = self.packBadgeColW
        self.regionJumpBtnW = calcButtonWidth(tr("UI_CML_Btn_Jump"), 52, 18)
        self.regionEditBtnW = math.max(
            calcButtonWidth(tr("UI_CML_Btn_EditRegion"), 52, 18),
            calcButtonWidth(tr("UI_CML_Btn_Editing"), 52, 18)
        )
        self.regionJumpHitW = self.regionJumpBtnW + 22

        -- Left: Packs list
        self.packList = ISScrollingListBox:new(pad, bodyY, leftW, bodyH)
        self.packList:initialise()
        self.packList:instantiate()
        self.packList.itemheight = math.max(46, fontH * 2 + 16)
        self.packList.font = fontS
        self.packList.drawBorder = true
        self.packList.doDrawItem = function(listSelf, y, item, alt)
            return self:drawPackListItem(listSelf, y, item, alt)
        end
        self.packList:setOnMouseDownFunction(self, self.onSelectPack)
        self:addChild(self.packList)

        -- Right top actions for selected pack (flow-wrapped so ISButton:new() never overlaps!)
        self.rightX = rightX
        self.rightY = bodyY
        self.rightW = rightW
        self.metaLineY = bodyY + medH + 4
        local actionBtnY = self.metaLineY + fontH + 8

        local toggleW = math.max(
            calcButtonWidth(tr("UI_CML_Btn_EnablePack"), 92, 20),
            calcButtonWidth(tr("UI_CML_Btn_DisablePack"), 92, 20)
        )
        local deleteW = math.max(
            calcButtonWidth(tr("UI_CML_Btn_DeletePack"), 92, 20),
            calcButtonWidth(tr("UI_CML_Btn_ConfirmDelete"), 92, 20)
        )
        local wsW = calcButtonWidth(tr("UI_CML_Btn_CopyWorkshop"), 92, 20)
        local actPos, actBtnBlockH = layoutButtonRows(
            {
                { w = toggleW },
                { w = deleteW },
                { w = wsW, alignRight = true },
            },
            rightX, actionBtnY, rightW, btnH, gap, 6
        )

        self.togglePackBtn = ISButton:new(actPos[1].x, actPos[1].y, actPos[1].w, actPos[1].h, tr("UI_CML_Btn_EnablePack"), self, self.onToggleSelectedPack)
        self.togglePackBtn:initialise()
        self:addChild(self.togglePackBtn)

        self.deletePackBtn = ISButton:new(actPos[2].x, actPos[2].y, actPos[2].w, actPos[2].h, tr("UI_CML_Btn_DeletePack"), self, self.onDeleteSelectedPack)
        self.deletePackBtn:initialise()
        self:addChild(self.deletePackBtn)

        self.copyWorkshopBtn = ISButton:new(actPos[3].x, actPos[3].y, actPos[3].w, actPos[3].h, tr("UI_CML_Btn_CopyWorkshop"), self, self.onCopySelectedWorkshop)
        self.copyWorkshopBtn:initialise()
        self:addChild(self.copyWorkshopBtn)

        -- Right middle: Regions list + Missing icons panel strictly bounded within (bodyY + bodyH)
        local regListY = actionBtnY + actBtnBlockH + 8
        local lh = fontH + 4
        local bodyBottomY = bodyY + bodyH
        local remH = math.max(48, bodyBottomY - regListY)
        local idealMissingH = math.max(70, math.min(lh * 4 + 14, math.floor(bodyH * 0.32)))
        local missingBoxH = idealMissingH
        local regListH = remH - missingBoxH - 8
        if regListH < 64 then
            missingBoxH = math.max(lh + 12, math.min(idealMissingH, math.floor(remH * 0.36)))
            regListH = math.max(24, remH - missingBoxH - 8)
            missingBoxH = math.max(0, remH - regListH - 8)
        end
        self.missingBoxY = regListY + regListH + 8
        self.missingBoxH = missingBoxH

        self.regionList = ISScrollingListBox:new(rightX, regListY, rightW, regListH)
        self.regionList:initialise()
        self.regionList:instantiate()
        self.regionList.itemheight = math.max(32, fontH + 12)
        self.regionList.font = fontS
        self.regionList.drawBorder = true
        self.regionList.doDrawItem = function(listSelf, y, item, alt)
            return self:drawRegionListItem(listSelf, y, item, alt)
        end
        self.regionList:setOnMouseDownFunction(self, self.onClickRegionRow)
        self:addChild(self.regionList)

        self:syncQuickPinsButton()
        self:refreshData(nil)
    end

    function PackManagerWindow:syncQuickPinsButton()
        if not self.quickPinsBtn or not self.quickPinsBtn.setTitle then
            return
        end
        local on = PacksOptions.areQuickTogglePinsEnabled()
        self.quickPinsBtn:setTitle(on and tr("UI_CML_Btn_QuickPinsOn") or tr("UI_CML_Btn_QuickPinsOff"))
    end

    function PackManagerWindow:onToggleQuickPins()
        if self:isBlockedByModal() then
            return
        end
        local nextVal = not PacksOptions.areQuickTogglePinsEnabled()
        if type(PacksOptions.setQuickTogglePinsEnabled) == "function" then
            local ok, err = PacksOptions.setQuickTogglePinsEnabled(nextVal)
            if not ok then
                self:syncQuickPinsButton()
                self:setStatus(tostring(err or "failed to toggle quick pins"), true)
                return
            end
        end
        self:syncQuickPinsButton()
        self:setStatus(nextVal and tr("UI_CML_Status_QuickPinsOn") or tr("UI_CML_Status_QuickPinsOff"), false)
    end

    function PackManagerWindow:setStatus(msg, isError)
        self.statusMsg = msg or ""
        self.statusIsError = isError == true
    end

    function PackManagerWindow:getSelectedPackEntry()
        if not self.selectedPackId then
            return nil
        end
        for _, entry in ipairs(self.packsCache or {}) do
            if entry.packId == self.selectedPackId then
                return entry
            end
        end
        return nil
    end

    function PackManagerWindow:refreshData(keepPackId)
        self.confirmDeletePackId = nil
        self.packsCache = PackManager.getPacks()
        self.missingByPack = Engine.getMissingIcons()
        self.diagnosticsCache = PackManager.getDiagnostics()

        local desiredId = keepPackId or self.selectedPackId
        self.packList:clear()
        local selectedIdx = nil

        for idx, entry in ipairs(self.packsCache) do
            local label = PackManagerUI.resolveLocalizedName(entry.pack.name)
            self.packList:addItem(label, entry)
            if entry.packId == desiredId then
                selectedIdx = idx
            end
        end

        if selectedIdx then
            self.packList.selected = selectedIdx
            self.selectedPackId = desiredId
        elseif #self.packsCache > 0 then
            self.packList.selected = 1
            self.selectedPackId = self.packsCache[1].packId
        else
            self.selectedPackId = nil
        end

        self:refreshSelectedPackDetails()
    end

    function PackManagerWindow:refreshSelectedPackDetails()
        self.regionList:clear()
        self.selectedMissingIds = {}
        self.selectedMissingMods = {}
        self.selectedWorkshopUrl = nil

        local entry = self:getSelectedPackEntry()
        if not entry then
            if self.togglePackBtn.setEnable then self.togglePackBtn:setEnable(false) end
            if self.deletePackBtn.setEnable then self.deletePackBtn:setEnable(false) end
            if self.copyWorkshopBtn.setVisible then self.copyWorkshopBtn:setVisible(false) end
            return
        end

        if self.togglePackBtn.setEnable then self.togglePackBtn:setEnable(true) end
        local enabled = PackManager.isPackEnabled(entry.packId)
        self.togglePackBtn:setTitle(enabled and tr("UI_CML_Btn_DisablePack") or tr("UI_CML_Btn_EnablePack"))

        local canDelete = (entry.source == "file") and (not PackManager.isPackEditing(entry.packId))
        if self.deletePackBtn.setEnable then self.deletePackBtn:setEnable(canDelete) end
        if self.confirmDeletePackId == entry.packId then
            self.deletePackBtn:setTitle(tr("UI_CML_Btn_ConfirmDelete"))
        else
            self.deletePackBtn:setTitle(tr("UI_CML_Btn_DeletePack"))
        end

        -- Populate regions
        for _, reg in ipairs(entry.pack.regions or {}) do
            local rName = PackManagerUI.resolveLocalizedName(reg.name)
            self.regionList:addItem(rName, {
                packId = entry.packId,
                region = reg,
            })
        end

        -- Resolve missing icons (from Engine or direct MapSymbolDefinitions scan for disabled packs)
        local missingIds = self.missingByPack and self.missingByPack[entry.packId] or nil
        if not missingIds then
            local mSet = {}
            missingIds = {}
            for _, reg in ipairs(entry.pack.regions or {}) do
                for _, sym in ipairs(reg.symbols or {}) do
                    if sym.kind == "texture" and not Engine.isTextureSymbolDefined(sym.symbolId) and not mSet[sym.symbolId] then
                        mSet[sym.symbolId] = true
                        missingIds[#missingIds + 1] = sym.symbolId
                    end
                end
            end
            table.sort(missingIds)
        end

        self.selectedMissingIds = missingIds
        self.selectedMissingMods = PackManager.resolveMissingIconMods(entry.pack, missingIds)
        for _, modInfo in ipairs(self.selectedMissingMods) do
            if modInfo.url and modInfo.url ~= "" then
                self.selectedWorkshopUrl = modInfo.url
                break
            end
        end
        if self.copyWorkshopBtn.setVisible then
            self.copyWorkshopBtn:setVisible(self.selectedWorkshopUrl ~= nil)
        end
    end

    function PackManagerWindow:drawPackListItem(listSelf, y, item, alt)
        local entry = item.item
        local h = listSelf.itemheight
        local fontS = UIFont and UIFont.Small
        local fontH = self.layoutFontH or getFontHeight(fontS)
        local listW = listSelf:getWidth()
        if listSelf.selected == item.index then
            listSelf:drawRect(0, y, listW, h, 0.35, 0.3, 0.55, 0.85)
        elseif alt then
            listSelf:drawRect(0, y, listW, h, 0.12, 1, 1, 1)
        end
        listSelf:drawRectBorder(0, y, listW, h, 0.25, 0.5, 0.5, 0.5)

        local enabled = PackManager.isPackEnabled(entry.packId)
        local badge = enabled and "[ON]" or "[OFF]"
        local br, bg, bb = enabled and 0.35 or 0.6, enabled and 0.95 or 0.6, enabled and 0.45 or 0.6
        local textX = self.packBadgeColW or 54
        local line1Y = y + 5
        local line2Y = y + 5 + fontH + 3
        local maxTextW = math.max(60, listW - textX - 20)

        listSelf:drawText(badge, 6, line1Y, br, bg, bb, 1, fontS)

        local title = truncateText(fontS, PackManagerUI.resolveLocalizedName(entry.pack.name), maxTextW)
        listSelf:drawText(title, textX, line1Y, 1, 1, 1, 1, fontS)

        local srcTag = (entry.source == "file") and tr("UI_CML_Tag_File") or tr("UI_CML_Tag_API")
        local subLine = srcTag .. " | " .. tostring(entry.pack.symbolCount) .. " " .. tr("UI_CML_Unit_Symbols")
        local hasMiss = self.missingByPack and self.missingByPack[entry.packId] and #self.missingByPack[entry.packId] > 0
        if hasMiss then
            subLine = subLine .. " | [!]"
        end
        subLine = truncateText(fontS, subLine, maxTextW)
        listSelf:drawText(subLine, textX, line2Y, hasMiss and 1.0 or 0.72, hasMiss and 0.78 or 0.72, hasMiss and 0.3 or 0.72, 1, fontS)
        return y + h
    end

    function PackManagerWindow:drawRegionListItem(listSelf, y, item, alt)
        local data = item.item
        local reg = data.region
        local h = listSelf.itemheight
        local fontS = UIFont and UIFont.Small
        local fontH = self.layoutFontH or getFontHeight(fontS)
        local listW = listSelf:getWidth()
        local textY = y + math.max(2, math.floor((h - fontH) / 2))
        if alt then
            listSelf:drawRect(0, y, listW, h, 0.1, 1, 1, 1)
        end
        listSelf:drawRectBorder(0, y, listW, h, 0.2, 0.45, 0.45, 0.45)

        local pOn = PackManager.isPackEnabled(data.packId)
        local rOn = PackManager.isRegionEnabled(data.packId, reg.id)
        local isEditing = PackManager.isRegionEditing(data.packId, reg.id)
        local active = pOn and rOn
        local badge = isEditing and "[EDIT]" or (rOn and (pOn and "[ON]" or "[on]") or "[OFF]")
        local br = isEditing and 1.0 or (active and 0.35 or (rOn and 0.9 or 0.6))
        local bg = isEditing and 0.80 or (active and 0.95 or (rOn and 0.8 or 0.6))
        local bb = isEditing and 0.28 or (active and 0.45 or (rOn and 0.35 or 0.6))
        local textX = self.regionBadgeColW or 58
        listSelf:drawText(badge, 8, textY, br, bg, bb, 1, fontS)

        local hasJump = (reg.scope and reg.scope.center ~= nil)
        local jumpW = self.regionJumpBtnW or 58
        local editW = self.regionEditBtnW or 58
        local btnGap = 6
        local rightPad = 18
        local rightReserve = rightPad + editW + 10 + (hasJump and (jumpW + btnGap) or 0)
        local maxNameW = math.max(60, listW - textX - rightReserve)

        local rName = PackManagerUI.resolveLocalizedName(reg.name)
        local scopeTag = (reg.scope and reg.scope.type == "mod") and tr("UI_CML_Tag_Mod") or tr("UI_CML_Tag_Vanilla")
        local fullRowText = truncateText(fontS, rName .. " (" .. tostring(reg.symbolCount) .. ", " .. scopeTag .. ")", maxNameW)
        listSelf:drawText(fullRowText, textX, textY, 1, 1, 1, 1, fontS)

        local jx = listW - jumpW - rightPad
        local ex = hasJump and (jx - btnGap - editW) or (listW - editW - rightPad)

        -- Inline Edit / Unlock button per region row (P3.5b)
        local editTxt = isEditing and tr("UI_CML_Btn_Editing") or tr("UI_CML_Btn_EditRegion")
        local eTxtW = measureTextWidth(fontS, editTxt)
        local eTxtX = ex + math.max(4, math.floor((editW - eTxtW) / 2))
        if isEditing then
            listSelf:drawRect(ex, y + 4, editW, h - 8, 0.78, 0.58, 0.38, 0.10)
            listSelf:drawRectBorder(ex, y + 4, editW, h - 8, 0.95, 1.0, 0.80, 0.30)
        else
            listSelf:drawRect(ex, y + 4, editW, h - 8, 0.58, 0.36, 0.28, 0.14)
            listSelf:drawRectBorder(ex, y + 4, editW, h - 8, 0.8, 0.86, 0.68, 0.32)
        end
        listSelf:drawText(editTxt, eTxtX, textY, 1.0, 0.96, 0.85, 1, fontS)

        if hasJump then
            local jumpTxt = tr("UI_CML_Btn_Jump")
            local jTxtW = measureTextWidth(fontS, jumpTxt)
            local jTxtX = jx + math.max(4, math.floor((jumpW - jTxtW) / 2))
            listSelf:drawRect(jx, y + 4, jumpW, h - 8, 0.6, 0.2, 0.35, 0.55)
            listSelf:drawRectBorder(jx, y + 4, jumpW, h - 8, 0.8, 0.5, 0.75, 1.0)
            listSelf:drawText(jumpTxt, jTxtX, textY, 0.95, 0.98, 1.0, 1, fontS)
        end
        return y + h
    end

    function PackManagerWindow:isBlockedByModal()
        return self.previewModal ~= nil and self.previewModal:isVisible()
    end

    function PackManagerWindow:onSelectPack(entry)
        if self:isBlockedByModal() or not entry then
            return
        end
        self.selectedPackId = entry.packId
        self.confirmDeletePackId = nil
        self:refreshSelectedPackDetails()
    end

    function PackManagerWindow:onToggleSelectedPack()
        if self:isBlockedByModal() then
            return
        end
        local entry = self:getSelectedPackEntry()
        if not entry then
            return
        end
        local nextVal = not PackManager.isPackEnabled(entry.packId)
        local ok, err = PackManager.setPackEnabled(entry.packId, nextVal)
        if ok then
            Engine.sync(self.worldMap)
            self:refreshData(entry.packId)
            self:setStatus(nextVal and tr("UI_CML_Status_PackEnabled") or tr("UI_CML_Status_PackDisabled"), false)
        else
            self:setStatus(tostring(err), true)
        end
    end

    function PackManagerWindow:onClickRegionRow(data)
        if self:isBlockedByModal() or not data or not data.region then
            return
        end
        local reg = data.region
        local listW = self.regionList:getWidth()
        local mx = self.regionList.getMouseX and self.regionList:getMouseX() or 0
        local hasJump = (reg.scope and reg.scope.center ~= nil)
        local jumpW = self.regionJumpBtnW or 58
        local editW = self.regionEditBtnW or 58
        local rightPad = 18
        local btnGap = 6
        local jx = listW - jumpW - rightPad
        local ex = hasJump and (jx - btnGap - editW) or (listW - editW - rightPad)

        if hasJump and mx >= jx - 2 then
            self:jumpToWorldPos(reg.scope.center.x, reg.scope.center.y)
            return
        end

        if mx >= ex - 2 and mx <= (ex + editW + 2) then
            if PackManager.isRegionEditing(data.packId, reg.id) then
                if reg.scope and reg.scope.center then
                    self:jumpToWorldPos(reg.scope.center.x, reg.scope.center.y)
                end
                if CML.PackEditor then
                    CML.PackEditor.syncBanner(self.worldMap)
                end
                self:close()
                return
            end
            if CML.PackEditor and type(CML.PackEditor.unlockRegion) == "function" then
                local ok, err = CML.PackEditor.unlockRegion(self.worldMap, data.packId, reg.id)
                if not ok then
                    self:setStatus(tostring(err), true)
                end
            end
            return
        end

        if PackManager.isRegionEditing(data.packId, reg.id) then
            self:setStatus(tr("UI_CML_Edit_StatusRowLocked"), false)
            return
        end

        local curOn = PackManager.isRegionEnabled(data.packId, reg.id)
        local nextOn = not curOn
        local ok, err
        if nextOn and not PackManager.isPackEnabled(data.packId) then
            -- I2: Single atomic state write enabling BOTH pack and region together
            ok, err = PackManager.setPackAndRegionEnabled(data.packId, true, reg.id, true)
        else
            ok, err = PackManager.setRegionEnabled(data.packId, reg.id, nextOn)
        end
        if ok then
            Engine.sync(self.worldMap)
            self:refreshData(data.packId)
        else
            self:setStatus(tostring(err), true)
        end
    end

    function PackManagerWindow:jumpToWorldPos(wx, wy)
        if not self.worldMap or not self.worldMap.mapAPI then
            return false
        end
        local mapAPI = self.worldMap.mapAPI
        if type(mapAPI.transitionTo) == "function" then
            local ok = pcall(function() mapAPI:transitionTo(wx, wy, 13.5) end)
            if ok then
                self:setStatus(tr("UI_CML_Status_Jumped"), false)
                return true
            end
        end
        return false
    end

    function PackManagerWindow:onReloadPacks()
        if self:isBlockedByModal() then
            return
        end
        local _, reloadOk, reloadErr = Engine.reloadAll(self.worldMap)
        self:refreshData(self.selectedPackId)
        if reloadOk then
            self:setStatus(tr("UI_CML_Status_ReloadOk", #self.packsCache), false)
        else
            self:setStatus(tr("UI_CML_Status_ReloadWarn", tostring(reloadErr)), true)
        end
    end

    function PackManagerWindow:onImportClipboard()
        if self:isBlockedByModal() then
            return
        end
        local rawText = safeReadClipboard()
        local preview = PackManager.previewJsonImport(rawText)
        if not preview.ok then
            self:setStatus(tr("UI_CML_Status_ClipboardInvalid", tostring(preview.err)), true)
            return
        end
        local ModalCls = buildImportPreviewClass()
        if not ModalCls then
            return
        end
        if self.previewModal then
            self.previewModal:close()
        end
        -- Dynamically size modal width & height based on font metrics, buttons, warnings, and missing icon rows
        local fontS = UIFont and UIFont.Small
        local fontH = getFontHeight(fontS)
        local medH = getFontHeight(UIFont and UIFont.Medium)
        local lh = fontH + 5
        local extraLines = 0
        if preview.conflictType ~= "none" then extraLines = extraLines + 2 end
        if preview.overBudget then extraLines = extraLines + 2 end
        if preview.missingIcons and #preview.missingIcons > 0 then
            extraLines = extraLines + 2 + math.min(4, #(preview.missingIconMods or {})) * 2
        end
        local sw = (getCore and getCore():getScreenWidth()) or (self.worldMap and self.worldMap.width) or 1280
        local sh = (getCore and getCore():getScreenHeight()) or (self.worldMap and self.worldMap.height) or 720
        local btnRowNeedW = calcButtonWidth(tr("UI_CML_Btn_CopyWorkshop"), 120, 22)
            + math.max(
                calcButtonWidth(tr("UI_CML_Import_Confirm"), 104, 22),
                calcButtonWidth(tr("UI_CML_Import_ConfirmOverwrite"), 104, 22)
            )
            + calcButtonWidth(tr("UI_CML_Btn_Cancel"), 84, 22)
            + 56
        local mw = math.min(sw - 60, math.max(580, btnRowNeedW))
        local baseH = math.max(24, fontH + 8) + medH + lh * 6 + math.max(28, fontH + 10) + 64
        local mh = math.min(sh - 60, math.max(340, baseH + extraLines * lh))
        local mx = math.max(16, math.min(sw - mw - 16, self.x + math.floor((self.width - mw) / 2)))
        local my = math.max(16, math.min(sh - mh - 16, self.y + math.floor((self.height - mh) / 2)))
        local modal = ModalCls:new(mx, my, mw, mh, rawText, preview, self)
        modal:initialise()
        modal:addToUIManager()
        if modal.bringToTop then
            modal:bringToTop()
        end
        self.previewModal = modal
    end

    function PackManagerWindow:onDeleteSelectedPack()
        if self:isBlockedByModal() then
            return
        end
        local entry = self:getSelectedPackEntry()
        if not entry or entry.source ~= "file" then
            return
        end
        if self.confirmDeletePackId ~= entry.packId then
            self.confirmDeletePackId = entry.packId
            self.deletePackBtn:setTitle(tr("UI_CML_Btn_ConfirmDelete"))
            self:setStatus(tr("UI_CML_Status_ConfirmDeleteHint"), false)
            return
        end
        local ok, err = PackManager.deleteFilePack(entry.packId)
        self.confirmDeletePackId = nil
        if ok then
            Engine.sync(self.worldMap)
            self:refreshData(nil)
            self:setStatus(tr("UI_CML_Status_Deleted"), false)
        else
            -- Refresh UI in case file changed externally (B3)
            self:refreshData(entry.packId)
            self:setStatus(tostring(err), true)
        end
    end

    function PackManagerWindow:onCopySelectedWorkshop()
        if self:isBlockedByModal() then
            return
        end
        if self.selectedWorkshopUrl and safeCopyClipboard(self.selectedWorkshopUrl) then
            self:setStatus(tr("UI_CML_Status_CopiedUrl"), false)
        end
    end

    function PackManagerWindow:onStartExportArea()
        if self:isBlockedByModal() then
            return
        end
        if CML.PackEditor and CML.PackEditor.isEditing() then
            self:setStatus(tr("UI_CML_Edit_ErrAlreadyEditing"), true)
            return
        end
        if type(CML.startAreaExport) == "function" then
            CML.startAreaExport(self.worldMap)
        end
    end

    function PackManagerWindow:onStartExportFullMap()
        if self:isBlockedByModal() then
            return
        end
        if CML.PackEditor and CML.PackEditor.isEditing() then
            self:setStatus(tr("UI_CML_Edit_ErrAlreadyEditing"), true)
            return
        end
        if type(CML.openFullMapExport) == "function" then
            CML.openFullMapExport(self.worldMap)
        end
    end

    function PackManagerWindow:render()
        ISCollapsableWindow.render(self)

        local entry = self:getSelectedPackEntry()
        local pad = self.layoutPad or 14
        local fontS = UIFont and UIFont.Small
        local fontM = UIFont and UIFont.Medium
        local fontH = self.layoutFontH or getFontHeight(fontS)
        local rx, ry, rw = self.rightX, self.rightY, self.rightW
        local lh = fontH + 4

        if entry then
            local title = truncateText(fontM, PackManagerUI.resolveLocalizedName(entry.pack.name), rw)
            self:drawText(title, rx, ry, 1, 1, 1, 1, fontM)
            local authorStr = (entry.pack.author and entry.pack.author ~= "") and entry.pack.author or "-"
            local meta = truncateText(fontS, "ID: " .. entry.packId .. " | v" .. tostring(entry.pack.version) .. " | " .. authorStr, rw)
            self:drawText(meta, rx, self.metaLineY or (ry + 24), 0.8, 0.8, 0.8, 1, fontS)
        else
            local hintLines = wrapTextLines(fontS, tr("UI_CML_Packs_EmptyHint"), rw, 3)
            local hy = ry + 6
            for i = 1, #hintLines do
                self:drawText(hintLines[i], rx, hy, 0.78, 0.78, 0.78, 1, fontS)
                hy = hy + lh
            end
        end

        -- Missing icons panel
        local my = self.missingBoxY
        local mh = self.missingBoxH
        self:drawRect(rx, my, rw, mh, 0.55, 0.06, 0.07, 0.09)
        self:drawRectBorder(rx, my, rw, mh, 0.65, 0.45, 0.48, 0.54)

        local boxInnerW = math.max(80, rw - 16)
        if self.selectedMissingIds and #self.selectedMissingIds > 0 then
            local hdr = truncateText(fontS, tr("UI_CML_MissingIcons_Header", #self.selectedMissingIds), boxInnerW)
            self:drawText(hdr, rx + 8, my + 6, 1.0, 0.78, 0.25, 1, fontS)
            local ly = my + 6 + lh
            for idx, modInfo in ipairs(self.selectedMissingMods or {}) do
                if idx <= 3 and ly + fontH <= my + mh - 4 then
                    local line
                    if modInfo.modId ~= "" then
                        line = tostring(modInfo.name)
                        if modInfo.workshopId ~= "" then
                            line = line .. " (Workshop: " .. modInfo.workshopId .. ")"
                        end
                        line = line .. ": " .. table.concat(modInfo.symbolIds, ", ")
                    else
                        line = tr("UI_CML_MissingIcons_UnknownMod") .. ": " .. table.concat(modInfo.symbolIds, ", ")
                    end
                    self:drawText(truncateText(fontS, line, boxInnerW), rx + 8, ly, 1.0, 0.88, 0.6, 1, fontS)
                    ly = ly + lh
                end
            end
        elseif entry then
            local okMsg = truncateText(fontS, tr("UI_CML_MissingIcons_None"), boxInnerW)
            self:drawText(okMsg, rx + 8, my + 8, 0.55, 0.88, 0.6, 1, fontS)
        end

        -- Footer status & diagnostics
        local fy = self.height - fontH - 10
        local diagCount = self.diagnosticsCache and #self.diagnosticsCache or 0
        local statusTxt = self.statusMsg or ""
        if statusTxt == "" and diagCount > 0 then
            statusTxt = tr("UI_CML_Status_DiagCount", diagCount, tostring(self.diagnosticsCache[1].message))
        end
        if statusTxt ~= "" then
            local sr = self.statusIsError and 1.0 or 0.75
            local sg = self.statusIsError and 0.4 or 0.92
            local sb = self.statusIsError and 0.4 or 0.75
            local safeStatus = truncateText(fontS, statusTxt, self.width - pad * 2)
            self:drawText(safeStatus, pad, fy, sr, sg, sb, 1, fontS)
        end
    end

    function PackManagerWindow:close()
        if self.previewModal then
            self.previewModal:close()
        end
        self:setVisible(false)
        self:removeFromUIManager()
        if self.worldMap and self.worldMap._cmlPackManagerWin == self then
            self.worldMap._cmlPackManagerWin = nil
        end
    end

    function PackManagerWindow:new(x, y, width, height, worldMap)
        local o = ISCollapsableWindow.new(self, x, y, width, height)
        o.title = tr("UI_CML_Packs_Title")
        o.resizable = false
        o.worldMap = worldMap
        o.statusMsg = ""
        o.statusIsError = false
        o.packsCache = {}
        o.missingByPack = {}
        o.diagnosticsCache = {}
        o.backgroundColor = { r = 0.08, g = 0.09, b = 0.11, a = 0.95 }
        o.borderColor = { r = 0.45, g = 0.50, b = 0.58, a = 0.9 }
        return o
    end

    return PackManagerWindow
end

-- =========================================================================
-- 3. World Map Button & On-Map Town Quick-Toggle Pins
-- =========================================================================

function PackManagerUI.open(worldMap)
    local targetMap = worldMap or ISWorldMap_instance
    -- I2: Never allow opening PackManagerWindow while ExportPackWindow modal is open!
    if CML.SelectionTool and CML.SelectionTool.isExportModalOpen(targetMap) then
        return nil
    end
    if targetMap and targetMap._cmlPackManagerWin then
        if targetMap._cmlPackManagerWin:isVisible() then
            targetMap._cmlPackManagerWin:close()
            return nil
        end
    end

    local WinCls = buildPackManagerClass()
    if not WinCls then
        return nil
    end

    local sw = (getCore and getCore():getScreenWidth()) or (targetMap and targetMap.width) or 1280
    local sh = (getCore and getCore():getScreenHeight()) or (targetMap and targetMap.height) or 720
    local fontH = getFontHeight(UIFont and UIFont.Small)
    local topNeedW = calcButtonWidth(tr("UI_CML_Btn_ReloadPacks"), 92, 20)
        + calcButtonWidth(tr("UI_CML_Btn_ImportClipboard"), 100, 20)
        + calcButtonWidth(tr("UI_CML_Btn_ExportArea"), 92, 20)
        + calcButtonWidth(tr("UI_CML_Btn_ExportFullMap"), 100, 20)
        + math.max(
            calcButtonWidth(tr("UI_CML_Btn_QuickPinsOn"), 96, 20),
            calcButtonWidth(tr("UI_CML_Btn_QuickPinsOff"), 96, 20)
        )
        + calcButtonWidth(tr("UI_CML_Btn_Close"), 68, 20)
        + 80
    local w = math.min(sw - 40, math.max(760, topNeedW))
    local h = math.min(sh - 40, math.max(500, fontH * 19 + 160))
    local x = math.max(12, math.floor((sw - w) / 2))
    local y = math.max(12, math.floor((sh - h) / 2))

    local win = WinCls:new(x, y, w, h, targetMap)
    win:initialise()
    win:addToUIManager()
    if win.bringToTop then
        win:bringToTop()
    end
    if targetMap then
        targetMap._cmlPackManagerWin = win
    end
    return win
end

function PackManagerUI.closeForWorldMap(worldMap)
    if worldMap and worldMap._cmlPackManagerWin then
        worldMap._cmlPackManagerWin:close()
    end
end

function PackManagerUI.attachToWorldMap(mapUI)
    if not mapUI or mapUI._cmlPacksBtn or not ISButton then
        return false
    end
    if not mapUI.buttonPanel then
        return false
    end
    local btnH = mapUI.buttonPanel.height or 48
    local btnW = math.max(btnH, calcButtonWidth("CML", 54, 22))
    local btnX = (mapUI.buttonPanel.x or (mapUI.width - 260)) - 10 - btnW
    local btnY = mapUI.buttonPanel.y or (mapUI.height - 10 - btnH)

    local btn = ISButton:new(btnX, btnY, btnW, btnH, "CML", mapUI, function(target)
        PackManagerUI.open(target)
    end)
    btn.anchorLeft = false
    btn.anchorRight = true
    btn.anchorTop = false
    btn.anchorBottom = true
    if btn.setTooltip then
        btn:setTooltip(tr("UI_CML_Packs_Title"))
    end
    btn:initialise()
    mapUI:addChild(btn)
    mapUI._cmlPacksBtn = btn
    return true
end

function PackManagerUI.syncButtonPosition(mapUI)
    if not mapUI or not mapUI._cmlPacksBtn or not mapUI.buttonPanel then
        return
    end
    local btn = mapUI._cmlPacksBtn
    local desiredX = mapUI.buttonPanel.x - 10 - btn.width
    local desiredY = mapUI.buttonPanel.y
    if btn.x ~= desiredX and btn.setX then
        btn:setX(desiredX)
    end
    if btn.y ~= desiredY and btn.setY then
        btn:setY(desiredY)
    end
    if btn.setEnable then
        local locked = CML.SelectionTool and CML.SelectionTool.isExportModalOpen(mapUI)
        btn:setEnable(not locked)
    end
end

function PackManagerUI.isPreviewModalOpen(mapUI)
    if not mapUI or not mapUI._cmlPackManagerWin then
        return false
    end
    local pm = mapUI._cmlPackManagerWin.previewModal
    return pm ~= nil and pm:isVisible()
end

function PackManagerUI.hasOpenWindow(mapUI)
    if not mapUI or not mapUI._cmlPackManagerWin then
        return false
    end
    local win = mapUI._cmlPackManagerWin
    if win.previewModal and win.previewModal:isVisible() then
        return true
    end
    return win:isVisible() == true
end

-- ESC priority: close preview modal -> close pack manager window -> let world map handle ESC (I3)
function PackManagerUI.handleEscapeKey(mapUI)
    if not mapUI or not mapUI._cmlPackManagerWin then
        return false
    end
    local win = mapUI._cmlPackManagerWin
    if win.previewModal and win.previewModal:isVisible() then
        win.previewModal:close()
        return true
    end
    if win:isVisible() then
        win:close()
        return true
    end
    return false
end

local function isUiOverlayBlockingMap(mapUI)
    if CML.SelectionTool and (CML.SelectionTool.isActive(mapUI) or CML.SelectionTool.isExportModalOpen(mapUI)) then
        return true
    end
    if PackManagerUI.isPreviewModalOpen(mapUI) then
        return true
    end
    if mapUI._cmlPackManagerWin and mapUI._cmlPackManagerWin:isVisible() then
        if mapUI._cmlPackManagerWin.isMouseOver and mapUI._cmlPackManagerWin:isMouseOver() then
            return true
        end
    end
    if mapUI.symbolsUI and mapUI.symbolsUI.currentTool then
        return true
    end
    return false
end

-- Cached quick-pin metadata (invalidates on PackManager stateRevision, locale, or runtime font size change) (I4, N2)
local quickPinCache = {
    revision = -1,
    isCn = nil,
    fontH = -1,
    items = {},
    pillH = 24,
    dotSize = 8,
}

local function getCachedQuickPins()
    local rev = PackManager.getStateRevision()
    local cn = isChineseLocale()
    local fontS = UIFont and UIFont.Small
    local curFontH = getFontHeight(fontS)
    if quickPinCache.revision == rev and quickPinCache.isCn == cn and quickPinCache.fontH == curFontH then
        return quickPinCache.items, quickPinCache.pillH, quickPinCache.dotSize
    end

    local activatedIndex = Engine.buildActivatedModsIndex()
    local regions = PackManager.getQuickToggleRegions(activatedIndex)
    local pillH = math.max(22, curFontH + 6)
    local dotSize = math.max(7, math.min(10, math.floor(curFontH * 0.45)))
    local cached = {}

    for _, item in ipairs(regions) do
        if not item.editing then
            local rName = PackManagerUI.resolveLocalizedName(item.regionName)
            local textW = math.ceil(measureTextWidth(fontS, rName))
            local pillW = 8 + dotSize + 6 + textW + 9
            cached[#cached + 1] = {
                packId = item.packId,
                regionId = item.regionId,
                center = item.center,
                active = item.active,
                label = rName,
                pillW = pillW,
            }
        end
    end

    quickPinCache.revision = rev
    quickPinCache.isCn = cn
    quickPinCache.fontH = curFontH
    quickPinCache.items = cached
    quickPinCache.pillH = pillH
    quickPinCache.dotSize = dotSize
    return cached, pillH, dotSize
end

function PackManagerUI.invalidateQuickPinCache()
    quickPinCache.revision = -1
end

local function clearQuickPinHoverState(mapUI)
    if not mapUI then
        return
    end
    mapUI._cmlExpandedPinKey = nil
    mapUI._cmlExpandedPinRect = nil
    mapUI._cmlExpandedPinAnchor = nil
end

local function drawPaperPinPill(mapUI, x1, y1, pillW, pillH, dotSize, label, active, hovered)
    local fontS = UIFont and UIFont.Small
    local fontH = getFontHeight(fontS)
    if active then
        -- Soft sage parchment tint that blends cleanly with PZ paper map
        mapUI:drawRect(x1, y1, pillW, pillH, hovered and 0.94 or 0.82, 0.82, 0.90, 0.80)
        mapUI:drawRectBorder(x1, y1, pillW, pillH, hovered and 0.98 or 0.85, 0.22, 0.54, 0.30)
        local dotY = y1 + math.floor((pillH - dotSize) / 2)
        mapUI:drawRect(x1 + 7, dotY, dotSize, dotSize, 0.96, 0.18, 0.60, 0.30)
        mapUI:drawRectBorder(x1 + 7, dotY, dotSize, dotSize, 0.9, 0.10, 0.34, 0.16)
        local textY = y1 + math.max(1, math.floor((pillH - fontH) / 2))
        mapUI:drawText(label, x1 + 7 + dotSize + 6, textY, 0.10, 0.24, 0.14, 1, fontS)
    else
        -- Warm muted parchment chip; low contrast when idle, crisp when hovered
        mapUI:drawRect(x1, y1, pillW, pillH, hovered and 0.92 or 0.72, 0.90, 0.87, 0.79)
        mapUI:drawRectBorder(x1, y1, pillW, pillH, hovered and 0.95 or 0.72, 0.44, 0.40, 0.33)
        local dotY = y1 + math.floor((pillH - dotSize) / 2)
        mapUI:drawRect(x1 + 7, dotY, dotSize, dotSize, 0.45, 0.75, 0.71, 0.63)
        mapUI:drawRectBorder(x1 + 7, dotY, dotSize, dotSize, 0.85, 0.40, 0.36, 0.29)
        local textY = y1 + math.max(1, math.floor((pillH - fontH) / 2))
        mapUI:drawText(label, x1 + 7 + dotSize + 6, textY, 0.20, 0.18, 0.15, hovered and 1.0 or 0.88, fontS)
    end
end

local function drawCompactPinDot(mapUI, sx, sy, active)
    local sz = 11
    local half = math.floor(sz / 2)
    local x1 = math.floor(sx - half)
    local y1 = math.floor(sy - half)
    if active then
        mapUI:drawRect(x1, y1, sz, sz, 0.86, 0.24, 0.64, 0.34)
        mapUI:drawRectBorder(x1, y1, sz, sz, 0.92, 0.10, 0.30, 0.14)
        mapUI:drawRect(x1 + 4, y1 + 4, 3, 3, 0.95, 0.92, 0.97, 0.90)
    else
        mapUI:drawRect(x1, y1, sz, sz, 0.76, 0.86, 0.82, 0.73)
        mapUI:drawRectBorder(x1, y1, sz, sz, 0.86, 0.38, 0.34, 0.28)
        mapUI:drawRect(x1 + 4, y1 + 4, 3, 3, 0.75, 0.46, 0.42, 0.34)
    end
end

function PackManagerUI.renderQuickPins(mapUI)
    if not mapUI then
        return
    end
    PackManagerUI.syncButtonPosition(mapUI)
    mapUI._cmlQuickPinRects = {}
    mapUI._cmlMouseOverPin = nil

    if Options.get("masterSwitch") ~= true or not PacksOptions.areQuickTogglePinsEnabled() then
        clearQuickPinHoverState(mapUI)
        return
    end
    if CML.SelectionTool and (CML.SelectionTool.isActive(mapUI) or CML.SelectionTool.isExportModalOpen(mapUI)) then
        clearQuickPinHoverState(mapUI)
        return
    end
    local mapAPI = mapUI.mapAPI
    if not mapAPI or type(mapAPI.worldToUIX) ~= "function" or type(mapAPI.worldToUIY) ~= "function" then
        clearQuickPinHoverState(mapUI)
        return
    end

    local zoom = (type(mapAPI.getZoomF) == "function") and mapAPI:getZoomF() or 12.0
    if zoom < PackManagerUI.QUICK_PIN_MIN_ZOOM or zoom > PackManagerUI.QUICK_PIN_MAX_ZOOM then
        clearQuickPinHoverState(mapUI)
        return
    end

    local pins, pillH, dotSize = getCachedQuickPins()
    if #pins == 0 then
        clearQuickPinHoverState(mapUI)
        return
    end

    local mx = mapUI.getMouseX and mapUI:getMouseX() or -9999
    local my = mapUI.getMouseY and mapUI:getMouseY() or -9999
    local blocked = isUiOverlayBlockingMap(mapUI)
    local expandedByZoom = (zoom >= PackManagerUI.QUICK_PIN_EXPAND_ZOOM)
    local viewW = mapUI.width or 1920
    local viewH = mapUI.height or 1080
    local prevExpKey = mapUI._cmlExpandedPinKey
    local prevExpRect = mapUI._cmlExpandedPinRect
    local prevExpAnchor = mapUI._cmlExpandedPinAnchor

    -- Pass 1: Cache stable mouse-independent base layout keyed by data revision + font + projection!
    local ox = mapAPI:worldToUIX(0, 0)
    local oy = mapAPI:worldToUIY(0, 0)
    local o2x = mapAPI:worldToUIX(1000, 1000)
    local o2y = mapAPI:worldToUIY(1000, 1000)
    local cache = mapUI._cmlQuickPinLayoutCache
    local cacheValid = cache ~= nil
        and cache.rev == quickPinCache.revision
        and cache.isCn == quickPinCache.isCn
        and cache.fontH == quickPinCache.fontH
        and cache.expandedByZoom == expandedByZoom
        and cache.viewW == viewW
        and cache.viewH == viewH
        and cache.ox == ox and cache.oy == oy
        and cache.o2x == o2x and cache.o2y == o2y

    local placed
    if cacheValid then
        placed = cache.placed
    else
        placed = {}
        local maxSteps = math.max(24, #pins * 2 + 4)
        local hitSz = 18

        for _, item in ipairs(pins) do
            local sx = mapAPI:worldToUIX(item.center.x, item.center.y)
            local sy = mapAPI:worldToUIY(item.center.x, item.center.y)
            if type(sx) == "number" and type(sy) == "number"
                and sx >= -100 and sx <= viewW + 100
                and sy >= -40 and sy <= viewH + 40
            then
                local w = expandedByZoom and item.pillW or hitSz
                local h = expandedByZoom and pillH or hitSz
                local padX = expandedByZoom and 4 or 2
                local padY = expandedByZoom and 3 or 2
                local baseX1 = math.max(8, math.min(viewW - w - 8, math.floor(sx - w / 2)))
                local baseY1 = math.max(12, math.min(viewH - h - 24, math.floor(sy - h / 2)))
                local x1 = baseX1
                local y1 = baseY1
                local colDir = (baseX1 + w + padX + w + 8 > viewW) and -1 or 1

                local guard = 0
                local shifted = true
                while shifted and guard < maxSteps do
                    shifted = false
                    guard = guard + 1
                    for i = 1, #placed do
                        local prev = placed[i]
                        local overlapX = (x1 < prev.x2 + padX) and (x1 + w + padX > prev.x1)
                        local overlapY = (y1 < prev.y2 + padY) and (y1 + h + padY > prev.y1)
                        if overlapX and overlapY then
                            local nextY = prev.y2 + padY + 1
                            if nextY + h <= viewH - 24 then
                                y1 = nextY
                            else
                                y1 = 12
                                if colDir > 0 then
                                    local nextX = prev.x2 + padX + 2
                                    if nextX + w <= viewW - 8 then
                                        x1 = nextX
                                    else
                                        colDir = -1
                                        x1 = math.max(8, baseX1 - w - padX - 2)
                                    end
                                else
                                    x1 = math.max(8, prev.x1 - w - padX - 2)
                                end
                            end
                            shifted = true
                            break
                        end
                    end
                end

                local cx = x1 + math.floor(w / 2)
                local cy = y1 + math.floor(h / 2)
                placed[#placed + 1] = {
                    item = item,
                    key = tostring(item.packId) .. ":" .. tostring(item.regionId),
                    compact = not expandedByZoom,
                    x1 = x1,
                    y1 = y1,
                    x2 = x1 + w,
                    y2 = y1 + h,
                    cx = cx,
                    cy = cy,
                }
            end
        end

        mapUI._cmlQuickPinLayoutCache = {
            rev = quickPinCache.revision,
            isCn = quickPinCache.isCn,
            fontH = quickPinCache.fontH,
            expandedByZoom = expandedByZoom,
            viewW = viewW,
            viewH = viewH,
            ox = ox, oy = oy,
            o2x = o2x, o2y = o2y,
            placed = placed,
        }
    end

    -- Pass 2 (I3): Independent hover resolution (sticky hover invalidated immediately if map panned/zoomed!)
    local hoveredIdx = nil
    if not blocked then
        for i = #placed, 1, -1 do
            local p = placed[i]
            if mx >= p.x1 and my >= p.y1 and mx < p.x2 and my < p.y2 then
                hoveredIdx = i
                break
            end
        end
        if not hoveredIdx and not expandedByZoom and prevExpKey and prevExpRect and prevExpAnchor then
            for i = 1, #placed do
                local p = placed[i]
                if p.key == prevExpKey then
                    local dx = math.abs(p.cx - prevExpAnchor.x)
                    local dy = math.abs(p.cy - prevExpAnchor.y)
                    if dx <= 4 and dy <= 4
                        and mx >= prevExpRect.x1 and my >= prevExpRect.y1
                        and mx < prevExpRect.x2 and my < prevExpRect.y2
                    then
                        hoveredIdx = i
                    end
                    break
                end
            end
        end
    end

    -- Draw all non-hovered pins at their immutable Pass-1 positions first
    for i = 1, #placed do
        if i ~= hoveredIdx then
            local p = placed[i]
            if p.compact then
                drawCompactPinDot(mapUI, p.cx, p.cy, p.item.active)
            else
                drawPaperPinPill(mapUI, p.x1, p.y1, p.item.pillW, pillH, dotSize, p.item.label, p.item.active, false)
            end
            mapUI._cmlQuickPinRects[#mapUI._cmlQuickPinRects + 1] = {
                x1 = p.x1,
                y1 = p.y1,
                x2 = p.x2,
                y2 = p.y2,
                packId = p.item.packId,
                regionId = p.item.regionId,
                compact = p.compact,
            }
        end
    end

    -- Draw the single hovered pin last (on top) as an independent overlay without altering any neighbor
    if hoveredIdx then
        local p = placed[hoveredIdx]
        local px1, py1
        if p.compact then
            px1 = math.max(8, math.min(viewW - p.item.pillW - 8, math.floor(p.cx - p.item.pillW / 2)))
            py1 = math.max(8, math.min(viewH - pillH - 8, math.floor(p.cy - pillH / 2)))
            mapUI._cmlExpandedPinKey = p.key
            mapUI._cmlExpandedPinRect = { x1 = px1, y1 = py1, x2 = px1 + p.item.pillW, y2 = py1 + pillH }
            mapUI._cmlExpandedPinAnchor = { x = p.cx, y = p.cy }
        else
            px1 = p.x1
            py1 = p.y1
            clearQuickPinHoverState(mapUI)
        end
        local topRect = {
            x1 = px1,
            y1 = py1,
            x2 = px1 + p.item.pillW,
            y2 = py1 + pillH,
            packId = p.item.packId,
            regionId = p.item.regionId,
            compact = p.compact,
        }
        mapUI._cmlQuickPinRects[#mapUI._cmlQuickPinRects + 1] = topRect
        mapUI._cmlMouseOverPin = topRect
        drawPaperPinPill(mapUI, px1, py1, p.item.pillW, pillH, dotSize, p.item.label, p.item.active, true)
    else
        clearQuickPinHoverState(mapUI)
    end
end

function PackManagerUI.onWorldMapMouseDown(mapUI, x, y)
    if not mapUI then
        return false
    end
    -- I3: True modal lock while ImportPreviewWindow is open -> prevent map dragging behind modal!
    if PackManagerUI.isPreviewModalOpen(mapUI) then
        if mapUI._cmlPackManagerWin and mapUI._cmlPackManagerWin.previewModal and mapUI._cmlPackManagerWin.previewModal.bringToTop then
            mapUI._cmlPackManagerWin.previewModal:bringToTop()
        end
        return true
    end
    if not mapUI._cmlQuickPinRects or #mapUI._cmlQuickPinRects == 0 then
        return false
    end
    if isUiOverlayBlockingMap(mapUI) then
        return false
    end
    for i = #mapUI._cmlQuickPinRects, 1, -1 do
        local pin = mapUI._cmlQuickPinRects[i]
        if x >= pin.x1 and y >= pin.y1 and x < pin.x2 and y < pin.y2 then
            local ok = PackManager.toggleRegionQuick(pin.packId, pin.regionId)
            if ok then
                Engine.sync(mapUI)
                if mapUI._cmlPackManagerWin and mapUI._cmlPackManagerWin:isVisible() then
                    mapUI._cmlPackManagerWin:refreshData(pin.packId)
                end
            end
            return true
        end
    end
    return false
end

CML.PackManagerUI = PackManagerUI
CML.openPackManager = PackManagerUI.open

return PackManagerUI
