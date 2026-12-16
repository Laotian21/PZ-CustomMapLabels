-- CustomMapLabels P2 -- In-Game Vector Label Pack Manager UI, Clipboard Import Preview & Map Quick-Toggle Pins
-- Pure ASCII source code. All user-facing Chinese/English labels come from Translate/{CN,EN}/UI.json via getText().

local Options = require("CML_Options")
local PackManager = require("CML_PackManager")
local Engine = require("CML_Engine")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local PackManagerUI = CML.PackManagerUI or {}

PackManagerUI.QUICK_PIN_MIN_ZOOM = 8.0
PackManagerUI.QUICK_PIN_MAX_ZOOM = 16.5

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
        pcall(Clipboard.setClipboard, text)
        return true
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

local function measureTextWidth(font, text)
    if getTextManager then
        local ok, w = pcall(function()
            return getTextManager():MeasureStringX(font or UIFont.Small, text or "")
        end)
        if ok and type(w) == "number" then
            return w
        end
    end
    return #(text or "") * 7
end

local function getFontHeight(font)
    if getTextManager then
        local ok, h = pcall(function()
            return getTextManager():getFontHeight(font or UIFont.Small)
        end)
        if ok and type(h) == "number" then
            return h
        end
    end
    return 16
end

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
        local pad = 12
        local btnH = 26
        local btnW = 135
        local yBtn = self.height - pad - btnH

        self.confirmBtn = ISButton:new(
            self.width - pad - btnW * 2 - 10,
            yBtn,
            btnW,
            btnH,
            tr("UI_CML_Import_Confirm"),
            self,
            self.onConfirmImport
        )
        self.confirmBtn:initialise()
        self:addChild(self.confirmBtn)

        self.cancelBtn = ISButton:new(
            self.width - pad - btnW,
            yBtn,
            btnW,
            btnH,
            tr("UI_CML_Btn_Cancel"),
            self,
            self.close
        )
        self.cancelBtn:initialise()
        self:addChild(self.cancelBtn)

        local canImport = self.preview.ok
            and (not self.preview.overBudget)
            and (self.preview.conflictType ~= "api_conflict")
        if self.confirmBtn.setEnable then
            self.confirmBtn:setEnable(canImport)
        end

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
        if firstUrl then
            self.firstWorkshopUrl = firstUrl
            self.copyUrlBtn = ISButton:new(
                pad,
                yBtn,
                165,
                btnH,
                tr("UI_CML_Btn_CopyWorkshop"),
                self,
                self.onCopyFirstWorkshopUrl
            )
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
            self.statusMsg = tr("UI_CML_Status_ImportFail", tostring(err))
        end
    end

    function ImportPreviewWindow:render()
        ISCollapsableWindow.render(self)
        local pad = 14
        local y = self:titleBarHeight() + 10
        local lh = getFontHeight(UIFont.Small) + 4
        local p = self.preview

        if not p or not p.ok then
            self:drawText(tr("UI_CML_Import_Invalid"), pad, y, 1, 0.35, 0.35, 1, UIFont.Medium)
            y = y + lh + 6
            self:drawText(tostring(p and p.err or "unknown error"), pad, y, 0.95, 0.75, 0.75, 1, UIFont.Small)
            return
        end

        local displayName = PackManagerUI.resolveLocalizedName(p.name)
        self:drawText(displayName .. " (" .. tostring(p.packId) .. ")", pad, y, 1, 1, 1, 1, UIFont.Medium)
        y = y + lh + 4

        local metaLine = tr("UI_CML_Import_Meta", tostring(p.author ~= "" and p.author or "-"), tostring(p.version))
        self:drawText(metaLine, pad, y, 0.85, 0.85, 0.85, 1, UIFont.Small)
        y = y + lh

        local countLine = tr("UI_CML_Import_Counts", p.regionCount, p.textCount, p.textureCount, p.symbolCount)
        self:drawText(countLine, pad, y, 0.85, 0.95, 0.85, 1, UIFont.Small)
        y = y + lh + 4

        self:drawText(tr("UI_CML_Import_DefaultOffHint"), pad, y, 0.7, 0.85, 1.0, 1, UIFont.Small)
        y = y + lh + 4

        if p.conflictType == "overwrite_file" then
            self:drawText(tr("UI_CML_Import_OverwriteWarn", tostring(p.existingFilename)), pad, y, 1.0, 0.8, 0.25, 1, UIFont.Small)
            y = y + lh + 2
        elseif p.conflictType == "api_conflict" then
            self:drawText(tr("UI_CML_Import_ApiConflict"), pad, y, 1.0, 0.35, 0.35, 1, UIFont.Small)
            y = y + lh + 2
        end

        if p.overBudget then
            self:drawText(tr("UI_CML_Import_OverBudget"), pad, y, 1.0, 0.35, 0.35, 1, UIFont.Small)
            y = y + lh + 2
        end

        if p.missingIcons and #p.missingIcons > 0 then
            self:drawText(tr("UI_CML_MissingIcons_Header", #p.missingIcons), pad, y, 1.0, 0.75, 0.25, 1, UIFont.Small)
            y = y + lh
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
                    self:drawText(label, pad + 8, y, 1.0, 0.85, 0.55, 1, UIFont.Small)
                    y = y + lh
                end
            end
        end

        if self.statusMsg and self.statusMsg ~= "" then
            self:drawText(self.statusMsg, pad, self.height - 62, 0.95, 0.9, 0.4, 1, UIFont.Small)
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

        local pad = 12
        local topY = self:titleBarHeight() + 8
        local btnH = 26

        -- Toolbar
        self.reloadBtn = ISButton:new(pad, topY, 130, btnH, tr("UI_CML_Btn_ReloadPacks"), self, self.onReloadPacks)
        self.reloadBtn:initialise()
        self:addChild(self.reloadBtn)

        self.importBtn = ISButton:new(pad + 138, topY, 155, btnH, tr("UI_CML_Btn_ImportClipboard"), self, self.onImportClipboard)
        self.importBtn:initialise()
        self:addChild(self.importBtn)

        self.closeBtn = ISButton:new(self.width - pad - 90, topY, 90, btnH, tr("UI_CML_Btn_Close"), self, self.close)
        self.closeBtn:initialise()
        self:addChild(self.closeBtn)

        local bodyY = topY + btnH + 10
        local footerH = 30
        local bodyH = self.height - bodyY - footerH - pad
        local leftW = 270
        local rightX = pad + leftW + 12
        local rightW = self.width - rightX - pad

        -- Left: Packs list
        self.packList = ISScrollingListBox:new(pad, bodyY, leftW, bodyH)
        self.packList:initialise()
        self.packList:instantiate()
        self.packList.itemheight = 38
        self.packList.font = UIFont.Small
        self.packList.drawBorder = true
        self.packList.doDrawItem = function(listSelf, y, item, alt)
            return self:drawPackListItem(listSelf, y, item, alt)
        end
        self.packList:setOnMouseDownFunction(self, self.onSelectPack)
        self:addChild(self.packList)

        -- Right top actions for selected pack
        self.rightX = rightX
        self.rightY = bodyY
        self.rightW = rightW

        self.togglePackBtn = ISButton:new(rightX, bodyY + 52, 150, btnH, tr("UI_CML_Btn_EnablePack"), self, self.onToggleSelectedPack)
        self.togglePackBtn:initialise()
        self:addChild(self.togglePackBtn)

        self.deletePackBtn = ISButton:new(rightX + 158, bodyY + 52, 130, btnH, tr("UI_CML_Btn_DeletePack"), self, self.onDeleteSelectedPack)
        self.deletePackBtn:initialise()
        self:addChild(self.deletePackBtn)

        self.copyWorkshopBtn = ISButton:new(rightX + rightW - 140, bodyY + 52, 140, btnH, tr("UI_CML_Btn_CopyWorkshop"), self, self.onCopySelectedWorkshop)
        self.copyWorkshopBtn:initialise()
        self:addChild(self.copyWorkshopBtn)

        -- Right middle: Regions list
        local regListY = bodyY + 88
        local missingBoxH = 82
        local regListH = bodyH - 88 - missingBoxH - 8
        self.missingBoxY = regListY + regListH + 8
        self.missingBoxH = missingBoxH

        self.regionList = ISScrollingListBox:new(rightX, regListY, rightW, regListH)
        self.regionList:initialise()
        self.regionList:instantiate()
        self.regionList.itemheight = 30
        self.regionList.font = UIFont.Small
        self.regionList.drawBorder = true
        self.regionList.doDrawItem = function(listSelf, y, item, alt)
            return self:drawRegionListItem(listSelf, y, item, alt)
        end
        self.regionList:setOnMouseDownFunction(self, self.onClickRegionRow)
        self:addChild(self.regionList)

        self:refreshData(nil)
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

        local canDelete = (entry.source == "file")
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
        if listSelf.selected == item.index then
            listSelf:drawRect(0, y, listSelf:getWidth(), h, 0.35, 0.3, 0.55, 0.85)
        elseif alt then
            listSelf:drawRect(0, y, listSelf:getWidth(), h, 0.12, 1, 1, 1)
        end
        listSelf:drawRectBorder(0, y, listSelf:getWidth(), h, 0.25, 0.5, 0.5, 0.5)

        local enabled = PackManager.isPackEnabled(entry.packId)
        local badge = enabled and "[ON]" or "[OFF]"
        local br, bg, bb = enabled and 0.35 or 0.6, enabled and 0.95 or 0.6, enabled and 0.45 or 0.6
        listSelf:drawText(badge, 6, y + 4, br, bg, bb, 1, UIFont.Small)

        local title = PackManagerUI.resolveLocalizedName(entry.pack.name)
        listSelf:drawText(title, 48, y + 4, 1, 1, 1, 1, UIFont.Small)

        local srcTag = (entry.source == "file") and tr("UI_CML_Tag_File") or tr("UI_CML_Tag_API")
        local subLine = srcTag .. " | " .. tostring(entry.pack.symbolCount) .. " " .. tr("UI_CML_Unit_Symbols")
        local hasMiss = self.missingByPack and self.missingByPack[entry.packId] and #self.missingByPack[entry.packId] > 0
        if hasMiss then
            subLine = subLine .. " | [!]"
        end
        listSelf:drawText(subLine, 48, y + 20, hasMiss and 1.0 or 0.72, hasMiss and 0.78 or 0.72, hasMiss and 0.3 or 0.72, 1, UIFont.Small)
        return y + h
    end

    function PackManagerWindow:drawRegionListItem(listSelf, y, item, alt)
        local data = item.item
        local reg = data.region
        local h = listSelf.itemheight
        if alt then
            listSelf:drawRect(0, y, listSelf:getWidth(), h, 0.1, 1, 1, 1)
        end
        listSelf:drawRectBorder(0, y, listSelf:getWidth(), h, 0.2, 0.45, 0.45, 0.45)

        local pOn = PackManager.isPackEnabled(data.packId)
        local rOn = PackManager.isRegionEnabled(data.packId, reg.id)
        local active = pOn and rOn
        local badge = rOn and (pOn and "[ON]" or "[on]") or "[OFF]"
        local br = active and 0.35 or (rOn and 0.9 or 0.6)
        local bg = active and 0.95 or (rOn and 0.8 or 0.6)
        local bb = active and 0.45 or (rOn and 0.35 or 0.6)
        listSelf:drawText(badge, 8, y + 6, br, bg, bb, 1, UIFont.Small)

        local rName = PackManagerUI.resolveLocalizedName(reg.name)
        local scopeTag = (reg.scope and reg.scope.type == "mod") and tr("UI_CML_Tag_Mod") or tr("UI_CML_Tag_Vanilla")
        listSelf:drawText(rName .. " (" .. tostring(reg.symbolCount) .. ", " .. scopeTag .. ")", 50, y + 6, 1, 1, 1, 1, UIFont.Small)

        if reg.scope and reg.scope.center then
            local jumpW = 58
            local jx = listSelf:getWidth() - jumpW - 18
            listSelf:drawRect(jx, y + 4, jumpW, h - 8, 0.6, 0.2, 0.35, 0.55)
            listSelf:drawRectBorder(jx, y + 4, jumpW, h - 8, 0.8, 0.5, 0.75, 1.0)
            listSelf:drawText(tr("UI_CML_Btn_Jump"), jx + 8, y + 6, 0.95, 0.98, 1.0, 1, UIFont.Small)
        end
        return y + h
    end

    function PackManagerWindow:onSelectPack(entry)
        if not entry then
            return
        end
        self.selectedPackId = entry.packId
        self.confirmDeletePackId = nil
        self:refreshSelectedPackDetails()
    end

    function PackManagerWindow:onToggleSelectedPack()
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
        if not data or not data.region then
            return
        end
        local reg = data.region
        -- Check if user clicked the right-hand [Jump] pill
        local mx = self.regionList.getMouseX and self.regionList:getMouseX() or 0
        local jumpThreshold = self.regionList:getWidth() - 78
        if reg.scope and reg.scope.center and mx >= jumpThreshold then
            self:jumpToWorldPos(reg.scope.center.x, reg.scope.center.y)
            return
        end

        local curOn = PackManager.isRegionEnabled(data.packId, reg.id)
        local nextOn = not curOn
        if nextOn and not PackManager.isPackEnabled(data.packId) then
            local okP, errP = PackManager.setPackEnabled(data.packId, true)
            if not okP then
                self:setStatus(tostring(errP), true)
                return
            end
        end
        local ok, err = PackManager.setRegionEnabled(data.packId, reg.id, nextOn)
        if ok then
            Engine.sync(self.worldMap)
            self:refreshData(data.packId)
        else
            self:setStatus(tostring(err), true)
        end
    end

    function PackManagerWindow:jumpToWorldPos(wx, wy)
        if not self.worldMap or not self.worldMap.mapAPI then
            return
        end
        local mapAPI = self.worldMap.mapAPI
        if type(mapAPI.transitionTo) == "function" then
            pcall(function() mapAPI:transitionTo(wx, wy, 13.5) end)
            self:setStatus(tr("UI_CML_Status_Jumped"), false)
        end
    end

    function PackManagerWindow:onReloadPacks()
        local _, reloadOk, reloadErr = Engine.reloadAll(self.worldMap)
        self:refreshData(self.selectedPackId)
        if reloadOk then
            self:setStatus(tr("UI_CML_Status_ReloadOk", #self.packsCache), false)
        else
            self:setStatus(tr("UI_CML_Status_ReloadWarn", tostring(reloadErr)), true)
        end
    end

    function PackManagerWindow:onImportClipboard()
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
        local mw, mh = 540, 310
        local mx = self.x + math.floor((self.width - mw) / 2)
        local my = self.y + math.floor((self.height - mh) / 2)
        local modal = ModalCls:new(mx, my, mw, mh, rawText, preview, self)
        modal:initialise()
        modal:addToUIManager()
        if modal.bringToTop then
            modal:bringToTop()
        end
        self.previewModal = modal
    end

    function PackManagerWindow:onDeleteSelectedPack()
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
            self:setStatus(tostring(err), true)
        end
    end

    function PackManagerWindow:onCopySelectedWorkshop()
        if self.selectedWorkshopUrl and safeCopyClipboard(self.selectedWorkshopUrl) then
            self:setStatus(tr("UI_CML_Status_CopiedUrl"), false)
        end
    end

    function PackManagerWindow:render()
        ISCollapsableWindow.render(self)

        local entry = self:getSelectedPackEntry()
        local rx, ry, rw = self.rightX, self.rightY, self.rightW
        local lh = getFontHeight(UIFont.Small) + 2

        if entry then
            local title = PackManagerUI.resolveLocalizedName(entry.pack.name)
            self:drawText(title, rx, ry, 1, 1, 1, 1, UIFont.Medium)
            local authorStr = (entry.pack.author and entry.pack.author ~= "") and entry.pack.author or "-"
            local meta = "ID: " .. entry.packId .. " | v" .. tostring(entry.pack.version) .. " | " .. authorStr
            self:drawText(meta, rx, ry + 24, 0.8, 0.8, 0.8, 1, UIFont.Small)
        else
            self:drawText(tr("UI_CML_Packs_EmptyHint"), rx, ry + 10, 0.78, 0.78, 0.78, 1, UIFont.Small)
        end

        -- Missing icons panel
        local my = self.missingBoxY
        local mh = self.missingBoxH
        self:drawRect(rx, my, rw, mh, 0.45, 0.08, 0.08, 0.08)
        self:drawRectBorder(rx, my, rw, mh, 0.6, 0.45, 0.45, 0.45)

        if self.selectedMissingIds and #self.selectedMissingIds > 0 then
            self:drawText(tr("UI_CML_MissingIcons_Header", #self.selectedMissingIds), rx + 8, my + 5, 1.0, 0.78, 0.25, 1, UIFont.Small)
            local ly = my + 5 + lh
            for idx, modInfo in ipairs(self.selectedMissingMods or {}) do
                if idx <= 3 then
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
                    self:drawText(line, rx + 8, ly, 1.0, 0.88, 0.6, 1, UIFont.Small)
                    ly = ly + lh
                end
            end
        elseif entry then
            self:drawText(tr("UI_CML_MissingIcons_None"), rx + 8, my + 8, 0.55, 0.88, 0.6, 1, UIFont.Small)
        end

        -- Footer status & diagnostics
        local fy = self.height - 26
        local diagCount = self.diagnosticsCache and #self.diagnosticsCache or 0
        local statusTxt = self.statusMsg or ""
        if statusTxt == "" and diagCount > 0 then
            statusTxt = tr("UI_CML_Status_DiagCount", diagCount, tostring(self.diagnosticsCache[1].message))
        end
        if statusTxt ~= "" then
            local sr = self.statusIsError and 1.0 or 0.75
            local sg = self.statusIsError and 0.4 or 0.92
            local sb = self.statusIsError and 0.4 or 0.75
            self:drawText(statusTxt, 14, fy, sr, sg, sb, 1, UIFont.Small)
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
        return o
    end

    return PackManagerWindow
end

-- =========================================================================
-- 3. World Map Button & On-Map Town Quick-Toggle Pins
-- =========================================================================

function PackManagerUI.open(worldMap)
    local targetMap = worldMap or ISWorldMap_instance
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
    local w = math.min(760, math.max(600, sw - 120))
    local h = math.min(500, math.max(380, sh - 120))
    local x = math.floor((sw - w) / 2)
    local y = math.floor((sh - h) / 2)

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
    local btnW = math.max(btnH, 54)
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
end

local function isUiOverlayBlockingMap(mapUI)
    if mapUI._cmlPackManagerWin and mapUI._cmlPackManagerWin:isVisible() then
        if mapUI._cmlPackManagerWin.isMouseOver and mapUI._cmlPackManagerWin:isMouseOver() then
            return true
        end
        if mapUI._cmlPackManagerWin.previewModal and mapUI._cmlPackManagerWin.previewModal:isVisible() then
            return true
        end
    end
    if mapUI.symbolsUI and mapUI.symbolsUI.currentTool then
        return true
    end
    return false
end

function PackManagerUI.renderQuickPins(mapUI)
    if not mapUI then
        return
    end
    PackManagerUI.syncButtonPosition(mapUI)
    mapUI._cmlQuickPinRects = {}
    mapUI._cmlMouseOverPin = nil

    if Options.get("masterSwitch") ~= true or not Options.areQuickTogglePinsEnabled() then
        return
    end
    local mapAPI = mapUI.mapAPI
    if not mapAPI or type(mapAPI.worldToUIX) ~= "function" or type(mapAPI.worldToUIY) ~= "function" then
        return
    end

    local zoom = (type(mapAPI.getZoomF) == "function") and mapAPI:getZoomF() or 12.0
    if zoom < PackManagerUI.QUICK_PIN_MIN_ZOOM or zoom > PackManagerUI.QUICK_PIN_MAX_ZOOM then
        return
    end

    local activatedIndex = Engine.buildActivatedModsIndex()
    local regions = PackManager.getQuickToggleRegions(activatedIndex)
    if #regions == 0 then
        return
    end

    local mx = mapUI.getMouseX and mapUI:getMouseX() or -9999
    local my = mapUI.getMouseY and mapUI:getMouseY() or -9999
    local blocked = isUiOverlayBlockingMap(mapUI)
    local fontH = getFontHeight(UIFont.Small)
    local pillH = fontH + 8

    for _, item in ipairs(regions) do
        local sx = mapAPI:worldToUIX(item.center.x, item.center.y)
        local sy = mapAPI:worldToUIY(item.center.x, item.center.y)
        if type(sx) == "number" and type(sy) == "number"
            and sx >= -100 and sx <= (mapUI.width or 1920) + 100
            and sy >= -40 and sy <= (mapUI.height or 1080) + 40
        then
            local rName = PackManagerUI.resolveLocalizedName(item.regionName)
            local label = (item.active and "[*] " or "[ ] ") .. rName
            local pillW = measureTextWidth(UIFont.Small, label) + 14
            local x1 = math.floor(sx - pillW / 2)
            local y1 = math.floor(sy - pillH / 2)
            local hovered = (not blocked) and (mx >= x1 and my >= y1 and mx < x1 + pillW and my < y1 + pillH)

            if item.active then
                mapUI:drawRect(x1, y1, pillW, pillH, hovered and 0.9 or 0.78, 0.12, 0.32, 0.18)
                mapUI:drawRectBorder(x1, y1, pillW, pillH, 0.95, 0.4, 0.95, 0.55)
            else
                mapUI:drawRect(x1, y1, pillW, pillH, hovered and 0.85 or 0.68, 0.12, 0.12, 0.14)
                mapUI:drawRectBorder(x1, y1, pillW, pillH, hovered and 0.95 or 0.7, 0.75, 0.75, 0.8)
            end
            mapUI:drawText(label, x1 + 7, y1 + 4, 1, 1, 1, 1, UIFont.Small)

            local rect = {
                x1 = x1,
                y1 = y1,
                x2 = x1 + pillW,
                y2 = y1 + pillH,
                packId = item.packId,
                regionId = item.regionId,
            }
            mapUI._cmlQuickPinRects[#mapUI._cmlQuickPinRects + 1] = rect
            if hovered then
                mapUI._cmlMouseOverPin = rect
            end
        end
    end
end

function PackManagerUI.onWorldMapMouseDown(mapUI, x, y)
    if not mapUI or not mapUI._cmlQuickPinRects or #mapUI._cmlQuickPinRects == 0 then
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
