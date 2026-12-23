-- The manager owns the modal reference and map input. Keep the preview
-- class lazy and share the same dependency list and clipboard helpers.
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Frame=require("CML_DialogFrame")
local Pan = require("CML_MapPan")
local PackManager = require("CML_PackManager")
local GuideImport=require("CML_GuideImport")
local Tools = require("CML_PackTools")
local Desk=require("CML_PackDesk")
local Changes=require("CML_PackChanges")
local UIUtil = require("CML_Packs_UIUtil")
local getFontHeight = UIUtil.getFontHeight
local calcButtonWidth = UIUtil.calcButtonWidth
local truncateText = UIUtil.truncateText
local wrapTextLines = UIUtil.wrapTextLines
local layoutButtonRows = UIUtil.layoutButtonRows

local Preview = {}

function Preview.bind(PackManagerUI, context)
    local tr, safeCopyClipboard = context.tr, context.safeCopyClipboard
    local ensureBaseISUI, showMapWindow = context.ensureBaseISUI, context.showMapWindow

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
            local idxPersonal
            if self.preview.personalText then
                specs[#specs+1]={w=math.min(innerW,calcButtonWidth(tr("UI_CML_Guide_Personal"),96,22))}
                idxPersonal=#specs
            end
            local idxReview
            if self.preview.diff then
                specs[#specs + 1] = { w = calcButtonWidth(tr("UI_CML_Manage_review"),90,22) }
                idxReview = #specs
            end
            specs[#specs + 1] = { w = confirmW }
            idxConfirm = #specs
            specs[#specs + 1] = { w = cancelW, alignRight = true }
            idxCancel = #specs

            local _, btnBlockH = layoutButtonRows(specs, pad, 0, innerW, btnH, 10, 6)
            local yBtnTop = self.height - pad - btnBlockH
            local pos = layoutButtonRows(specs, pad, yBtnTop, innerW, btnH, 10, 6)
            self.btnRowY = yBtnTop
            Frame.invalidate(self,"footer")

            if idxPersonal then
                local p=pos[idxPersonal]
                local text=tr("UI_CML_Guide_Personal")
                self.personalBtn=ISButton:new(p.x,p.y,p.w,p.h,truncateText(UIFont.Small,text,p.w-14),self,function(modal)
                    local parent=modal.parentManager
                    if not parent or parent.previewModal~=modal or parent.worldMap._cmlDesk then return end
                    parent:openPersonal(modal.preview.personalText)
                end)
                self.personalBtn:initialise();UIUtil.paint(self.personalBtn,"flat");self.personalBtn.tooltip=text;self:addChild(self.personalBtn)
            end
            if idxReview then
                local p=pos[idxReview]
                self.reviewBtn=ISButton:new(p.x,p.y,p.w,p.h,tr("UI_CML_Manage_review"),self,function(modal)
                    local ok,err=Desk.review(modal)
                    if not ok then modal.statusMsg=tr(err) end
                end)
                self.reviewBtn:initialise()
                UIUtil.paint(self.reviewBtn,"flat")
                self:addChild(self.reviewBtn)
            end
            local cp = pos[idxConfirm]
            self.confirmBtn = ISButton:new(cp.x, cp.y, cp.w, cp.h, confirmTitle, self, self.onConfirmImport)
            self.confirmBtn:initialise()
            UIUtil.paint(self.confirmBtn,self.preview.conflictType=="overwrite_file" and "danger" or "primary")
            self:addChild(self.confirmBtn)

            local xcp = pos[idxCancel]
            self.cancelBtn = ISButton:new(xcp.x, xcp.y, xcp.w, xcp.h, tr("UI_CML_Btn_Cancel"), self, self.close)
            self.cancelBtn:initialise()
            UIUtil.paint(self.cancelBtn,"light")
            self:addChild(self.cancelBtn)

            local canImport = self.preview.ok and not self.preview.blocked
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
                UIUtil.paint(self.copyUrlBtn,"flat")
                self:addChild(self.copyUrlBtn)
            end
        end

        function ImportPreviewWindow:onCopyFirstWorkshopUrl()
            local ok=self.firstWorkshopUrl and safeCopyClipboard(self.firstWorkshopUrl)
            self.statusMsg=tr(ok and "UI_CML_Status_CopiedUrl" or "UI_CML_Export_ClipboardFail")
        end

        function ImportPreviewWindow:onConfirmImport()
            if not self.preview or not self.preview.ok then
                return
            end
            if self.preview.overBudget or self.preview.conflictType=="api_conflict" then return end
            local parent=self.parentManager
            if parent and (parent.previewModal~=self or (parent.worldMap and parent.worldMap._cmlDesk)) then return end
            local iconsOk,iconErr=Changes.checkIcons(self.preview.iconCheck)
            if not iconsOk then self.statusMsg=tr(iconErr); return end
            if self.preview.sources then
                local fresh, reason = Tools.check(self.preview.sources)
                if not fresh then
                    self.statusMsg = type(reason)=="string" and reason:sub(1,7)=="UI_CML_" and tr(reason) or tostring(reason)
                    return
                end
            end
            local ok,err,savedFilename=GuideImport.install(self.rawJson,self.preview)
            if ok then
                if self.parentManager then
                    local w=self.parentManager.worldMap and self.parentManager.worldMap._cmlStyle
                    if self.returnDesk then
                        Frame.dispose(self.returnDesk,"import")
                        self.returnDesk:removeFromUIManager()
                        self.returnDesk=nil
                        self.parentManager:setVisible(true)
                        if w then w:close() end
                    elseif w and self.preview.action=="style" then w:saved() end
                    self.parentManager:refreshData(self.preview.packId)
                    self.parentManager:setStatus(
                        self.preview.pasteKind and tr(PackManager.importStatus(self.preview.pack))
                            or tr("UI_CML_Status_ImportOk", tostring(savedFilename or self.preview.packId)),
                        false
                    )
                end
                self:close()
                if self.parentManager and self.parentManager.toolMode then
                    self.parentManager:setToolMode(false)
                    self.parentManager:setStatus(tr("UI_CML_Status_ImportOk",savedFilename or self.preview.packId),false)
                    if self.parentManager.styleColorError then
                        self.parentManager.styleColorError=nil
                        self.parentManager:setStatus(tr("UI_CML_Style_SavedNoRecent"),true)
                    end
                end
            else
                if self.parentManager then
                    self.parentManager:refreshData(self.preview.packId)
                end
                self.statusMsg = self.preview.pasteKind and tr(err) or tr("UI_CML_Status_ImportFail", tostring(err))
            end
        end

        local function missingTarget(w,x,y)
            local area=w.missingArea
            if not area or w.parentManager.previewModal~=w then return end
            local detail=Desk.hit(w,x,y,area.details)
            if detail then detail.k="detail";return detail end
            return Desk.hit(w,x,y,area.rows)
        end
        function ImportPreviewWindow:onMouseDown(x,y)
            local z=missingTarget(self,x,y)
            Desk.hold(self,z)
            if z then return true end
            return ISCollapsableWindow.onMouseDown(self,x,y)
        end
        function ImportPreviewWindow:onMouseUp(x,y)
            if self.heldZone then
                if Desk.release(self,missingTarget(self,x,y)) then PackManagerUI.missingModsMouseDown(self,x,y) end
                return true
            end
            if ISCollapsableWindow.onMouseUp then return ISCollapsableWindow.onMouseUp(self,x,y) end
        end
        function ImportPreviewWindow:onMouseUpOutside(x,y)
            self.heldZone=nil
            if ISCollapsableWindow.onMouseUpOutside then return ISCollapsableWindow.onMouseUpOutside(self,x,y) end
        end
        function ImportPreviewWindow:onMouseWheel(delta)
            self.heldZone=nil
            return PackManagerUI.missingModsMouseWheel(self,delta)
        end

        function ImportPreviewWindow:prerender()
            if ISCollapsableWindow.prerender then ISCollapsableWindow.prerender(self) end
            if Theme.isClassic() or self.isCollapsed then return end
            -- Keep text from the manager underneath out of the preview body.
            local bg=Theme.current().colors.content2
            local top=self:titleBarHeight()
            local bottom=(self.btnRowY or self.height)-5
            if bottom>top then self:drawRect(5,top,self.width-10,bottom-top,1,bg.r,bg.g,bg.b) end
        end

        function ImportPreviewWindow:render()
            self.missingArea = nil
            ISCollapsableWindow.render(self)
            if self.isCollapsed then return end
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
            local pal=Theme.current().colors

            local function drawWrapped(text,ink,font,maxLines,indent)
                local xOff = indent or 0
                local f = font or fontS
                local step = (f == fontM) and (medH + 5) or lh
                local lines = wrapTextLines(f, text, innerW - xOff, maxLines or 2)
                for i = 1, #lines do
                    if y + fontH > statusTopY then
                        return
                    end
                    self:drawText(lines[i], pad + xOff, y, ink.r,ink.g,ink.b, 1, f)
                    y = y + step
                end
            end

            if not p or not p.ok then
                drawWrapped(tr("UI_CML_Import_Invalid"), pal.danger, fontM, 2)
                y = y + 4
                drawWrapped(tostring(p and p.err or "unknown error"), pal.danger, fontS, 3)
                return
            end

            local displayName = PackManagerUI.resolveLocalizedName(p.name)
            local titleLine = truncateText(fontM, displayName .. " (" .. tostring(p.packId) .. ")", innerW)
            local ink=pal.fgPrimary
            self:drawText(titleLine, pad, y, ink.r,ink.g,ink.b, 1, fontM)
            y = y + medH + 6

            -- B2: Draw critical conflict/overwrite/over-budget banners FIRST so they can NEVER be clipped off
            -- under large fonts or long pack/author names!
            local function drawBanner(text,tone)
                local br,bg,bb=tone.r,tone.g,tone.b
                local trR,trG,trB=pal.fgPrimary.r,pal.fgPrimary.g,pal.fgPrimary.b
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
                drawBanner(tr("UI_CML_Import_OverwriteWarn", tostring(p.existingFilename)), pal.warning)
            elseif p.conflictType == "api_conflict" then
                drawBanner(tr("UI_CML_Import_ApiConflict"), pal.danger)
            end

            if p.overBudget then
                drawBanner(tr("UI_CML_Import_OverBudget"), pal.danger)
            end

            -- Leave one clickable row beneath warnings on small screens.
            local footerY = statusTopY
            if p.missingIcons and #p.missingIcons > 0 then statusTopY = footerY - lh - 2 end
            -- Secondary details fill remaining space cleanly
            if p.blocked=="UI_CML_ToolsLocked" then drawWrapped(tr(p.blocked),pal.danger,fontS,2) end
            if p.pasteKind=="split" then drawWrapped(tr("UI_CML_Guide_Split"),pal.warning,fontS,3) end
            if p.pack and p.pack.guide or (p.previousCanvasCount or 0)>0 then
                if p.conflictType=="overwrite_file" then
                    drawWrapped(tr("UI_CML_Guide_Change",p.previousCanvasCount,p.canvasCount),pal.warning,fontS,2)
                else drawWrapped(tr("UI_CML_Guide_Count",p.canvasCount),pal.info,fontS,1) end
                drawWrapped(tr("UI_CML_Guide_Managed"),pal.info,fontS,3)
            end
            if (p.inactive or 0)>0 then drawWrapped(tr("UI_CML_Guide_InactiveCount",p.inactive),pal.warning,fontS,1) end
            if p.diff then
                local d = p.diff
                drawWrapped(tr("UI_CML_ToolsDiff",d.previous,p.version,d.added,d.changed,d.removed),pal.warning,fontS,2)
                drawWrapped(tr("UI_CML_Manage_checksSummary",d.moved,d.unattributed,d.conflicts,d.uncertain),pal.warning,fontS,2)
            end
            if p.action == "rename" or p.action == "remove" then
                local text = p.newName and tr("UI_CML_ToolsRenameTo",p.regionId,p.newName) or tr("UI_CML_ToolsRemoveId",p.regionId)
                drawWrapped(text,pal.warning,fontS,1)
            elseif p.renamed and p.renamed > 0 then
                drawWrapped(tr((p.action=="copy" or p.action=="move") and "UI_CML_Manage_renamed" or "UI_CML_ToolsRenamed",p.renamed),pal.warning,fontS,1)
            end
            local metaLine = tr("UI_CML_Import_Meta", tostring(p.author ~= "" and p.author or "-"), tostring(p.version))
            drawWrapped(metaLine, pal.fgSecondary, fontS, 1)

            local countLine = tr("UI_CML_Import_Counts", p.regionCount, p.textCount, p.textureCount, p.symbolCount)
            drawWrapped(countLine, pal.fgPrimary, fontS, 1)

            drawWrapped(tr("UI_CML_Import_DefaultOffHint"), pal.info, fontS, 2)
            y = y + 2
            statusTopY = footerY

            if p.missingIcons and #p.missingIcons > 0 then
                PackManagerUI.drawMissingMods(self, p.missingIconMods or {}, #p.missingIcons, pad, y, innerW, statusTopY, fontS, fontH, lh)
            end

            if self.statusMsg and self.statusMsg ~= "" then
                UIUtil.footer(self,self.statusMsg,pad,statusTopY+2,innerW,lh*2,2,pal.warning.r,pal.warning.g,pal.warning.b)
            end
        end

        function ImportPreviewWindow:close()
            self.heldZone,self.missingArea=nil,nil
            Frame.dispose(self,"closed")
            self:setVisible(false)
            self:removeFromUIManager()
            if self.parentManager and self.parentManager.previewModal == self then
                self.parentManager.previewModal = nil
                if self.returnDesk then
                    self.returnDesk:resume()
                    self.returnDesk=nil
                    return
                end
                local w=self.parentManager.worldMap and self.parentManager.worldMap._cmlStyle
                if w then Pan.reset(w); w:setVisible(true); w:bringToTop() end
            end
        end

        function ImportPreviewWindow:new(x, y, width, height, rawJson, preview, parentManager)
            local o = ISCollapsableWindow.new(self, x, y, width, height)
            o.title = tr("UI_CML_Import_Title")
            if preview.action == "restore" then o.title = tr("UI_CML_ToolsRestore",preview.slot)
            elseif preview.action == "compose" then o.title = tr("UI_CML_ToolsCompose")
            elseif preview.action == "remove" then o.title = tr("UI_CML_ToolsRemoveId",preview.regionId)
            elseif preview.action == "rename" then o.title = tr("UI_CML_ToolsRename") end
            o.resizable = false
            o.rawJson = rawJson
            o.preview = preview
            o.parentManager = parentManager
            Controls.window(o,{key="packImportPreview",session=parentManager.worldMap,onClose=o.close,
                footerHeight=function(w) return w.btnRowY and w.height-w.btnRowY+4 or 0 end})
            o.statusMsg = ""
            o.backgroundColor = { r = 0.08, g = 0.09, b = 0.11, a = 0.95 }
            o.borderColor = { r = 0.45, g = 0.50, b = 0.58, a = 0.9 }
            return o
        end

        return ImportPreviewWindow
    end

    local function previewImport(self, rawText, preview)
        if preview.pack and not preview.diff then
            preview.diff = Tools.diff(preview.previousPack,preview.pack)
            if not preview.diff then
                self:setStatus(tr("UI_CML_Manage_Invalid"),true)
                return
            end
            preview.previousPack = nil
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
        local extraLines = preview.diff and 4 or 0
        if preview.personalText or (preview.previousCanvasCount or 0)>0 then extraLines=extraLines+6 end
        if preview.blocked or (preview.inactive or 0)>0 then extraLines=extraLines+2 end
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
        showMapWindow(modal)
        self.previewModal = modal
    end

    return previewImport
end

return Preview
