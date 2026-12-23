-- Map-local edit banner and bounds overlay. Only the editor owns lock
-- transitions, session references and the save/discard transactions.
local Visibility = require("CML_MapVisibility")
local PackManager = require("CML_PackManager")
local Schema = require("CML_PackSchema")
local Engine = require("CML_Engine")
local UIUtil = require("CML_Packs_UIUtil")
local Theme = require("CML_Theme")
local ThemeControls = require("CML_ThemeControls")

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

local function resolveLocName(nameObj, fallback)
    if type(nameObj) == "string" and nameObj ~= "" then
        return nameObj
    end
    if type(nameObj) == "table" then
        if isChineseLocale() then
            return (nameObj.cn and nameObj.cn ~= "" and nameObj.cn)
                or (nameObj.en and nameObj.en ~= "" and nameObj.en)
                or tostring(fallback or "")
        end
        return (nameObj.en and nameObj.en ~= "" and nameObj.en)
            or (nameObj.cn and nameObj.cn ~= "" and nameObj.cn)
            or tostring(fallback or "")
    end
    return tostring(fallback or "")
end

local Banner = {}

function Banner.bind(PackEditor, context)
    local tr, nowMs = context.tr, context.nowMs
    local isFinite, safeCall = context.isFinite, context.safeCall
    local requireOwnedEditingLock = context.requireOwnedEditingLock
    local checkDiffSaveBlockers = context.checkDiffSaveBlockers
    local keepNotes = context.keepNotes
    local view = {}
    local EditDraftBanner = nil

    -- Map-local bounds. B42 anchors the symbols palette on the right and the
    -- zoom/close row at the bottom. Inspect only these fixed controls, never rows.
    function view.hudArea(map)
        local right, bottom = (map.width or 1280)-10, (map.height or 720)-10
        local symbols, buttons = map.symbolsUI, map.buttonPanel
        if symbols and symbols.x and symbols.x>0 and not Visibility.hidden(symbols) then
            right=math.min(right,symbols.x-8)
        end
        if buttons and buttons.y and buttons.y>0 and not Visibility.hidden(buttons) then
            bottom=math.min(bottom,buttons.y-8)
        end
        return right,bottom
    end

    local function bannerWidth(map)
        local right,bottom=PackEditor.hudArea(map)
        local left=10
        local key=map.keyUI
        if key and key.width and not Visibility.hidden(key) then
            local edge=(key.x or 0)+key.width+8
            if right-edge>=300 then left=edge end
        end
        local width=math.min(960,right-left)
        return width,left+math.floor((right-left-width)/2),bottom
    end

    local function buildEditBannerClass()
        if EditDraftBanner then
            return EditDraftBanner
        end
        if not ISPanel and type(require) == "function" then
            pcall(require, "ISUI/ISPanel")
        end
        if not ISButton and type(require) == "function" then
            pcall(require, "ISUI/ISButton")
        end
        if not ISPanel or not ISButton then
            return nil
        end

        EditDraftBanner = ISPanel:derive("CML_EditDraftBanner")

        function EditDraftBanner:new(x, y, width, height, mapUI, boundSessionId)
            local o = ISPanel:new(x, y, width, height)
            setmetatable(o, self)
            self.__index = self
            o.mapUI = mapUI
            o.boundSessionId = boundSessionId
            o.backgroundColor = { r = 0.14, g = 0.11, b = 0.05, a = 0.94 }
            o.borderColor = { r = 0.92, g = 0.68, b = 0.22, a = 0.96 }
            o.previewDirty = true
            o.cachedDiff = nil
            o.statusMsg = ""
            o.statusIsError = false
            o.confirmDiscardSig = nil
            o.confirmCrossSaveSig = nil
            return o
        end

        -- Consume empty panel space so a click cannot place a symbol behind a button.
        function EditDraftBanner:onMouseDown() return true end
        function EditDraftBanner:onMouseUp() return true end

        function EditDraftBanner:createChildren()
            ISPanel.createChildren(self)
            self.actions={}
            for _,spec in ipairs({
                {"saveBtn","UI_CML_Edit_Btn_SaveLock",self.onSaveAndRelock,"primary","UI_CML_Edit_Btn_ConfirmSave"},
                {"copyBtn","UI_CML_Edit_Btn_CopyJson",self.onCopyJson,"light"},
                {"discardBtn","UI_CML_Edit_Btn_Discard",self.onDiscard,"danger","UI_CML_Edit_Btn_ConfirmDiscard"},
                {"keepBtn","UI_CML_Edit_Btn_Keep",self.onKeepNotes,"selected","UI_CML_Edit_Btn_KeepConfirm"},
                {"jumpBtn","UI_CML_Btn_Jump",self.onJump,"light"},
            }) do
                local b=ISButton:new(0,0,1,1,"",self,spec[3])
                b:initialise()
                self:addChild(b)
                UIUtil.paint(b,spec[4])
                self[spec[1]]=b
                self.actions[#self.actions+1]={button=b,key=spec[2],confirm=spec[5]}
            end
            self:layoutActions()
        end

        function EditDraftBanner:caption(b,key)
            local text=tr(key)
            local shown=UIUtil.truncateText(UIFont.Small,text,b.width-18)
            b:setTitle(shown)
            b.tooltip=shown~=text and text or nil
        end

        function EditDraftBanner:layoutActions()
            local width,x,bottom=bannerWidth(self.mapUI)
            local fh=UIUtil.getFontHeight(UIFont.Small)
            self.bottom=bottom
            if self.x~=x then self:setX(x) end
            if self.layoutWidth==width and self.fh==fh then return end
            self.layoutWidth,self.fh=width,fh
            if self.setWidth then self:setWidth(width) else self.width=width end
            local inner=width-20
            local specs={}
            for i,a in ipairs(self.actions) do
                local w=UIUtil.calcButtonWidth(tr(a.key),56,20)
                if a.confirm then w=math.max(w,UIUtil.calcButtonWidth(tr(a.confirm),56,20)) end
                specs[i]={w=math.min(inner,w)}
            end
            local pos,block=UIUtil.layoutButtonRows(specs,10,0,inner,math.max(26,fh+8),6,5)
            self.buttonY,self.buttonBlockH=0,block
            for i,a in ipairs(self.actions) do
                local b,r=a.button,pos[i]
                b:setX(r.x); b:setY(r.y)
                if b.setWidth then b:setWidth(r.w) else b.width=r.w end
                if b.setHeight then b:setHeight(r.h) else b.height=r.h end
                local confirm=(b==self.saveBtn and self.saveReview) or (b==self.keepBtn and self.keepPhase)
                    or (b==self.discardBtn and self.confirmDiscardSig)
                self:caption(b,confirm and a.confirm or a.key)
            end
        end

        function EditDraftBanner:resetSaveConfirm()
            self.saveReview,self.confirmCrossSaveSig=nil,nil
            self:caption(self.saveBtn,"UI_CML_Edit_Btn_SaveLock")
        end

        function EditDraftBanner:resetDiscardConfirm()
            self.confirmDiscardSig = nil
            if self.discardBtn and self.discardBtn.setTitle then
                self:caption(self.discardBtn,"UI_CML_Edit_Btn_Discard")
            end
        end

        function EditDraftBanner:resetKeepConfirm()
            self.keepPhase = nil
            if self.keepBtn then self:caption(self.keepBtn,"UI_CML_Edit_Btn_Keep") end
        end

        -- Recovery for interrupted cleanup, old locks with no WAL, or uncertain
        -- ownership. This path never imports, deletes or reclassifies any note.
        function EditDraftBanner:onKeepNotes()
            self:resetDiscardConfirm()
            self:resetSaveConfirm()
            local lock, err = requireOwnedEditingLock(self.boundSessionId,true)
            if not lock then
                self:resetKeepConfirm()
                self.statusMsg, self.statusIsError = tostring(err), true
                return false
            end
            if self.keepPhase ~= lock.phase then
                self.keepPhase = lock.phase
                self:caption(self.keepBtn,"UI_CML_Edit_Btn_KeepConfirm")
                self.statusMsg, self.statusIsError = tr("UI_CML_Edit_KeepHint"), true
                return false
            end
            self:resetKeepConfirm()
            local ok, clearErr = keepNotes(lock, self.mapUI)
            if not ok then
                self.statusMsg, self.statusIsError = tostring(clearErr), true
                return false
            end
            return true
        end

        function EditDraftBanner:markChanged()
            self.previewJob = nil
            self.previewDirty = true
            self.previewAfter = nowMs() + PackEditor.PREVIEW_DELAY_MS
            self:resetSaveConfirm()
            self:resetDiscardConfirm()
            self:resetKeepConfirm()
            self.statusMsg = ""
        end

        function EditDraftBanner:refreshDiffIfNeeded(force)
            local map = self.mapUI
            if not force then
                local api = Engine._resolveMapSymbolsAPI(map)
                local ok, count = safeCall(api, "getSymbolCount")
                local tool = map.symbolsUI and map.symbolsUI.currentTool
                local busy = map.dragging or (type(tool) == "table" and (tool.dragging or tool.modal))
                local zoom = map.mapAPI and map.mapAPI.getZoomF and map.mapAPI:getZoomF()
                if (self.lastCount and self.lastCount ~= count) or (self.lastApi and self.lastApi ~= api)
                    or (self.wasEditing and not busy) then
                    self:markChanged()
                end
                local zooming = self.lastZoom and zoom ~= self.lastZoom
                self.wasEditing = type(tool) == "table" and (tool.dragging or tool.modal) and true or false
                self.lastCount, self.lastApi, self.lastZoom = count, api, zoom
                if not self.previewDirty or not ok or busy or zooming or nowMs() < (self.previewAfter or 0) then
                    return self.cachedDiff
                end
                self.previewJob = self.previewJob or {}
                local preview = PackEditor.computeEditDiff(map, { preview = self.previewJob })
                if preview.pending then return self.cachedDiff end
                self.cachedDiff = preview
            else
                self.cachedDiff = PackEditor.computeEditDiff(map, { strictDisk = true, expectedSessionId = self.boundSessionId })
                -- Never retain pooled Java symbol objects in the banner cache.
                self.cachedDiff.draftRecords = nil
            end
            self.previewJob, self.previewDirty = nil, false
            -- I1: Full content-bound sig invalidates both discard & cross-session save confirmations on ANY content edit!
            if self.confirmDiscardSig ~= nil and (not self.cachedDiff or not self.cachedDiff.ok or self.cachedDiff.sig ~= self.confirmDiscardSig) then
                self:resetDiscardConfirm()
            end
            if self.saveReview and (not self.cachedDiff or not self.cachedDiff.ok or self.cachedDiff.sig ~= self.saveReview) then
                self:resetSaveConfirm()
            end
            return self.cachedDiff
        end

        function EditDraftBanner:onSaveAndRelock()
            self:resetKeepConfirm()
            self:resetDiscardConfirm()
            -- Only the editing phase creates a new save. A pending transaction
            -- must still be resumable through its original recovery path.
            local summary=PackManager.getCurrentEditingLockSummary()
            if summary and summary.phase=="EDITING" then
                local diff=self:refreshDiffIfNeeded(true)
                local blocked=checkDiffSaveBlockers(diff,{confirmCrossSessionDeletions=true})
                if blocked or not diff.sig then
                    self:resetSaveConfirm()
                    self.statusMsg,self.statusIsError=blocked or tr("UI_CML_Edit_ErrAmbiguous"),true
                    return false
                end
                if self.saveReview~=diff.sig then
                    self.saveReview=diff.sig
                    self.confirmCrossSaveSig=diff.crossSessionDeletions and diff.sig or nil
                    self:caption(self.saveBtn,"UI_CML_Edit_Btn_ConfirmSave")
                    self.statusMsg=diff.crossSessionDeletions and tr("UI_CML_Edit_ErrCrossSessionDeleteConfirm",tostring(diff.deleted))
                        or tr("UI_CML_Edit_ReviewSave")
                    self.statusIsError=diff.crossSessionDeletions==true
                    return false
                end
            end
            -- Validate the stored confirmation against the fresh save scan itself.
            local ok, errOrWarn, resOrDiff = PackEditor.saveAndRelock(self.mapUI, {
                expectedSessionId = self.boundSessionId,
                confirmCrossSaveSig = self.confirmCrossSaveSig,
            })
            if not ok then
                if resOrDiff and resOrDiff.crossSessionDeletions and resOrDiff.sig then
                    self.confirmCrossSaveSig = resOrDiff.sig
                end
                self.statusMsg = tostring(errOrWarn or "save failed")
                self.statusIsError = true
                if resOrDiff and resOrDiff.ok then
                    resOrDiff.draftRecords = nil
                    self.cachedDiff = resOrDiff
                    self.previewJob, self.previewDirty = nil, false
                end
                return false
            end
            self:resetSaveConfirm()
            return true
        end

        function EditDraftBanner:onCopyJson()
            self:resetSaveConfirm()
            self:resetKeepConfirm()
            self:resetDiscardConfirm()
            local ok, err, jsonStr, diff = PackEditor.exportEditingJson(self.mapUI, {
                expectedSessionId = self.boundSessionId,
            })
            if ok then
                self.statusMsg = tr("UI_CML_Export_CopiedOk", diff and diff.totalRegionSymbols or 0, jsonStr and #jsonStr or 0)
                self.statusIsError = false
            else
                self.statusMsg = tostring(err)
                self.statusIsError = true
            end
        end

        function EditDraftBanner:onDiscard()
            self:resetKeepConfirm()
            self:resetSaveConfirm()
            local diff = self:refreshDiffIfNeeded(true)
            if not diff or not diff.ok or not diff.complete then
                self:resetDiscardConfirm()
                self.statusMsg = tostring((diff and diff.err) or "scan failed; discard blocked")
                self.statusIsError = true
                return false
            end
            local hasChanges = ((diff.added or 0) + (diff.modified or 0) + (diff.deleted or 0) > 0)
            if hasChanges and self.confirmDiscardSig ~= diff.sig then
                self.confirmDiscardSig = diff.sig
                if self.discardBtn and self.discardBtn.setTitle then
                    self:caption(self.discardBtn,"UI_CML_Edit_Btn_ConfirmDiscard")
                end
                self.statusMsg = tr("UI_CML_Edit_DiscardConfirmHint")
                self.statusIsError = true
                return false
            end
            self:resetDiscardConfirm()
            local ok, err = PackEditor.discardAndRelock(self.mapUI, {
                expectedSessionId = self.boundSessionId,
            })
            if not ok then
                self.statusMsg = tostring(err or "discard failed")
                self.statusIsError = true
                return false
            end
            return true
        end

        function EditDraftBanner:onJump()
            local summary = PackManager.getCurrentEditingLockSummary()
            if not summary or not self.mapUI or not self.mapUI.mapAPI or type(self.mapUI.mapAPI.transitionTo) ~= "function" then
                return
            end
            local eb = summary.editBounds
            local ctr = (summary.regionScope and summary.regionScope.center) or {
                x = (eb.x1 + eb.x2) * 0.5,
                y = (eb.y1 + eb.y2) * 0.5,
            }
            pcall(function() self.mapUI.mapAPI:transitionTo(ctr.x, ctr.y, 13.5) end)
        end

        function EditDraftBanner:render()
            ISPanel.render(self)
            local summary = PackManager.getCurrentEditingLockSummary()
            if not summary then
                return
            end
            self:layoutActions()
            local pad = 10
            local fontS = UIFont and UIFont.Small
            local innerW = self.width - pad * 2
            local diff = self:refreshDiffIfNeeded(false)

            local pName = resolveLocName(summary.packName, summary.packId)
            local rName = resolveLocName(summary.regionName, summary.regionId)
            local colors=Theme.current().colors
            local header=tr("UI_CML_Edit_Context",pName,rName)
            local title=UIUtil.hudLines(self,"headerLayout",header,innerW-8)
            local top=pad+math.min(2,#title.lines)*title.step+4
            local review=self.saveReview or self.confirmDiscardSig or self.keepPhase
            local stripe=review and colors.danger or colors.warning
            self:drawRect(0,0,4,self.height,1,stripe.r,stripe.g,stripe.b)
            local fg=colors.fgPrimary
            for i=1,math.min(2,#title.lines) do
                self:drawText(title.lines[i],pad+4,pad+(i-1)*title.step,fg.r,fg.g,fg.b,1,fontS)
            end
            local buttonY=top
            if diff and diff.ok then
                local cell=math.floor((innerW-12)/3)
                local h=title.step+8
                if self.countDiff~=diff or self.countWidth~=cell or self.countStep~=title.step then
                    self.countDiff,self.countWidth,self.countStep=diff,cell,title.step
                    self.counts={}
                    for i,field in ipairs({"Added","Modified","Deleted"}) do
                        local n=tostring(diff[field:lower()] or 0)
                        local label=tr("UI_CML_Edit_"..field,n)
                        if UIUtil.measureTextWidth(fontS,label)>cell-10 then
                            label=({"+","~","-"})[i]..n
                        end
                        self.counts[i]={text=label,offset=math.floor((cell-UIUtil.measureTextWidth(fontS,label))/2)}
                    end
                end
                for i,v in ipairs(self.counts) do
                    local x=pad+(i-1)*(cell+6)
                    local c=(i==1 and colors.success) or (i==2 and colors.info) or colors.danger
                    self:drawRect(x,top,cell,h,review and .21 or .11,c.r,c.g,c.b)
                    self:drawRect(x,top,cell,2,1,c.r,c.g,c.b)
                    self:drawText(v.text,x+v.offset,top+5,fg.r,fg.g,fg.b,1,fontS)
                end
                buttonY=top+h+6
            end
            if buttonY~=self.buttonY then
                for _,b in ipairs({self.saveBtn,self.copyBtn,self.discardBtn,self.keepBtn,self.jumpBtn}) do
                    local top=b.y+buttonY-self.buttonY
                    if b.setY then b:setY(top) else b.y=top end
                end
                self.buttonY=buttonY
                self.statusLineY=buttonY+self.buttonBlockH+6
            end

            local statusTxt = self.statusMsg or ""
            local isErr = self.statusIsError == true
            if statusTxt == "" then
                if summary.needsRecovery then
                    statusTxt = tr("UI_CML_Edit_ErrAmbiguous")
                    isErr = true
                elseif diff and not diff.ok then
                    statusTxt = tostring(diff.err or "")
                    isErr = true
                elseif diff and diff.personalConflict then
                    statusTxt = tr("UI_CML_Edit_ErrPersonalConflict", tostring(diff.missingPersonalCount))
                    isErr = true
                elseif diff and diff.draftsUncommitted then
                    statusTxt = tr("UI_CML_Edit_ErrUncommittedCrash")
                    isErr = true
                elseif diff and diff.hasOutOfBoundsDraft then
                    statusTxt = tr("UI_CML_Edit_ErrOutOfBounds", tostring(diff.outOfBoundsCount))
                    isErr = true
                elseif diff and diff.hasUntrackableDraft then
                    statusTxt = tr("UI_CML_Edit_ErrUntrackableText", tostring(diff.untrackableCount))
                    isErr = true
                elseif diff and diff.overLimit then
                    statusTxt = tr("UI_CML_Edit_ErrOverLimit", diff.totalPackSymbols, Schema.LIMITS.MAX_SYMBOLS_PER_PACK)
                    isErr = true
                elseif summary.source == "api" then
                    statusTxt = tr("UI_CML_Edit_ApiBannerHint", tostring(summary.targetPackId))
                else
                    statusTxt = tr("UI_CML_Edit_BannerHint")
                end
            end
            if statusTxt ~= "" then
                local c=isErr and colors.danger or colors.fgSecondary
                local lines=UIUtil.hudLines(self,"statusLayout",statusTxt,innerW)
                if self.lastStatus~=lines then self.statusOffset,self.lastStatus=0,lines end
                local available=math.max(1,math.floor((self.bottom-self.y-self.statusLineY-pad)/lines.step))
                self.maxOffset=math.max(0,#lines.lines-available)
                self.statusOffset=math.min(self.statusOffset,self.maxOffset)
                local showing=math.min(available,#lines.lines)
                UIUtil.fitHud(self,self.statusLineY+showing*lines.step+pad)
                for i=1,showing do
                    self:drawText(lines.lines[i+self.statusOffset],pad,self.statusLineY+(i-1)*lines.step,c.r,c.g,c.b,1,fontS)
                end
                if self.maxOffset>0 then
                    local track=showing*lines.step
                    local size=math.max(5,track*showing/#lines.lines)
                    self:drawRect(self.width-6,self.statusLineY+(track-size)*self.statusOffset/self.maxOffset,3,size,1,c.r,c.g,c.b)
                end
            end
        end

        function EditDraftBanner:onMouseWheel(delta)
            self.statusOffset=math.max(0,math.min(self.maxOffset or 0,(self.statusOffset or 0)+delta))
            return true
        end

        return EditDraftBanner
    end

    function view.handleEscape(mapUI,release)
        local b=mapUI and mapUI._cmlEditBanner
        if not b or Visibility.paused(mapUI) or Visibility.hidden(b) then return false end
        if not (b.saveReview or b.confirmDiscardSig or b.keepPhase or b.confirmCrossSaveSig) then return false end
        if release then
            b:resetKeepConfirm()
            b:resetSaveConfirm()
            b:resetDiscardConfirm()
            b.statusMsg,b.statusIsError="",false
        end
        return true
    end

    function view.closeBanner(mapUI)
        local targetMap = mapUI or ISWorldMap_instance
        if targetMap and targetMap._cmlEditBanner then
            local b = targetMap._cmlEditBanner
            if b.setVisible then b:setVisible(false) end
            if targetMap.removeChild then targetMap:removeChild(b) end
            b.previewJob, b.cachedDiff = nil, nil
            targetMap._cmlEditBanner = nil
        end
    end

    function view.syncBanner(mapUI)
        local targetMap = mapUI or ISWorldMap_instance
        if not targetMap then
            return nil
        end
        local summary = PackManager.getCurrentEditingLockSummary()
        if not summary then
            PackEditor.closeBanner(targetMap)
            return nil
        end
        if targetMap._cmlEditBanner then
            if targetMap._cmlEditBanner.boundSessionId == summary.sessionId then
                return targetMap._cmlEditBanner
            end
            PackEditor.closeBanner(targetMap)
        end
        if Visibility.paused(targetMap) then return nil end
        local Cls = buildEditBannerClass()
        if not Cls then
            return nil
        end
        local w,x=bannerWidth(targetMap)
        local banner = Cls:new(x, 10, w, 84, targetMap, summary.sessionId)
        ThemeControls.window(banner)
        banner:initialise()
        -- Map focus raises its entire top-level window. Keep the HUD inside it.
        targetMap:addChild(banner)
        if banner.bringToTop then
            banner:bringToTop()
        end
        targetMap._cmlEditBanner = banner
        return banner
    end

    function view.renderOverlay(mapUI)
        if not mapUI then
            return
        end
        local summary = PackManager.getCurrentEditingLockSummary()
        if not summary then
            if mapUI._cmlEditBanner then
                PackEditor.closeBanner(mapUI)
            end
            return
        end
        local banner=PackEditor.syncBanner(mapUI)
        if Visibility.paused(mapUI) or Visibility.hidden(banner) then return end

        local mapAPI = mapUI.mapAPI
        local eb = summary.editBounds
        if not mapAPI or not eb or type(mapAPI.worldToUIX) ~= "function" or type(mapAPI.worldToUIY) ~= "function" then
            return
        end
        local corners = {
            { x = mapAPI:worldToUIX(eb.x1, eb.y1), y = mapAPI:worldToUIY(eb.x1, eb.y1) },
            { x = mapAPI:worldToUIX(eb.x2, eb.y1), y = mapAPI:worldToUIY(eb.x2, eb.y1) },
            { x = mapAPI:worldToUIX(eb.x2, eb.y2), y = mapAPI:worldToUIY(eb.x2, eb.y2) },
            { x = mapAPI:worldToUIX(eb.x1, eb.y2), y = mapAPI:worldToUIY(eb.x1, eb.y2) },
        }
        if type(mapUI.drawLine) == "function" then
            for i = 1, 4 do
                local a = corners[i]
                local b = corners[(i % 4) + 1]
                if isFinite(a.x) and isFinite(a.y) and isFinite(b.x) and isFinite(b.y) then
                    mapUI:drawLine(nil, a.x, a.y, b.x, b.y, 2.0, 0.85, 0.96, 0.72, 0.22)
                end
            end
        end
    end

    return view
end

return Banner
