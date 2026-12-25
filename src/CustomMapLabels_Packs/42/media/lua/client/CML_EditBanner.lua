-- Map-local edit banner and bounds overlay. Only the editor owns lock
-- transitions, session references and the save/discard transactions.
local Visibility = require("CML_MapVisibility")
local PackManager = require("CML_PackManager")
local Schema = require("CML_PackSchema")
local Engine = require("CML_Engine")
local UIUtil = require("CML_Packs_UIUtil")
local Theme = require("CML_Theme")
local ThemeControls = require("CML_ThemeControls")
local PackDiffReview = require("CML_PackDiffReview")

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

    local function isRecoverySummary(summary)
        if not summary then return false end
        local phase = tostring(summary.phase or "")
        return summary.needsRecovery == true
            or phase=="SAVING" or phase=="PREPARING"
            or phase == "SAVE_CLEANUP_PENDING"
            or phase == "DISCARD_CLEANUP_PENDING"
            or phase == "ROLLBACK_CLEANUP_PENDING"
    end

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
        local width=math.min(1120,right-left)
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
                {"recoverBtn","UI_CML_Edit_Btn_Recovery",self.onRecovery,"primary"},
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

        function EditDraftBanner:applyButtonPolicy(summary)
            local recovery=isRecoverySummary(summary)
            local readOnly=summary and (summary.readOnly==true or summary.source=="guide")
            local function enable(button,value)
                if button and button.setEnable then button:setEnable(value==true)
                elseif button then button.enable=value==true end
            end
            enable(self.saveBtn,not recovery and not readOnly)
            enable(self.discardBtn,not recovery and not readOnly)
            enable(self.copyBtn,not recovery)
            enable(self.jumpBtn,not recovery)
            enable(self.keepBtn,true)
            enable(self.recoverBtn,recovery)
            self.recoveryMode=recovery
        end

        function EditDraftBanner:caption(b,key)
            local text=tr(key)
            local shown=UIUtil.truncateText(UIFont.Small,text,b.width-18)
            b:setTitle(shown)
            b.tooltip=shown~=text and text or nil
        end

        function EditDraftBanner:layoutActions(summary,diff)
            summary=summary or PackManager.getCurrentEditingLockSummary()
            if not summary then return end
            local width,x,bottom=bannerWidth(self.mapUI)
            local font=UIFont.Small
            local fh=UIUtil.getFontHeight(font)
            self.bottom=bottom
            if self.x~=x then self:setX(x) end
            local recovery=isRecoverySummary(summary)
            local api=summary.source=="api"
            local key=table.concat({tostring(width),tostring(fh),tostring(summary.phase),tostring(recovery),
                tostring(self.keepPhase~=nil),tostring(self.confirmDiscardSig~=nil),tostring(UIUtil.fontRevision()),
                tostring(diff and diff.added),tostring(diff and diff.modified),tostring(diff and diff.deleted)},"|")
            if self.layoutKey==key then return end
            self.layoutKey=key
            self:applyButtonPolicy(summary)
            if self.setWidth then self:setWidth(width) else self.width=width end
            local inner=width-16
            local height=math.max(28,fh+10)
            local function measure(s) return math.ceil(UIUtil.measureTextWidth(font,s)) end
            local badge=tr(recovery and "UI_CML_Edit_PolicyRecovery" or api and "UI_CML_Edit_PolicyAPI" or "UI_CML_Edit_PolicyFile")
            local badgeW=math.min(inner,measure(badge)+16)
            local order=recovery and {self.recoverBtn,self.keepBtn} or {self.jumpBtn,self.copyBtn,self.discardBtn,self.keepBtn,self.saveBtn}
            local full={[self.jumpBtn]="UI_CML_Btn_Jump",[self.copyBtn]="UI_CML_Edit_Btn_CopyJson",
                [self.discardBtn]=self.confirmDiscardSig and "UI_CML_Edit_Btn_ConfirmDiscard" or "UI_CML_Edit_Btn_Discard",
                [self.keepBtn]=self.keepPhase and "UI_CML_Edit_Btn_KeepConfirm" or "UI_CML_Edit_Btn_Keep",
                [self.recoverBtn]="UI_CML_Edit_Btn_Recovery",[self.saveBtn]=api and "UI_CML_Edit_ReviewAPI" or "UI_CML_Edit_ReviewLocal"}
            local short={[self.saveBtn]="UI_CML_Edit_ShortSave",[self.copyBtn]="UI_CML_Edit_ShortCopy"}
            if not self.confirmDiscardSig then short[self.discardBtn]="UI_CML_Edit_ShortDiscard" end
            if not self.keepPhase then short[self.keepBtn]="UI_CML_Edit_ShortKeep" end
            local function arrange(compact)
                local specs,used,chips,chipW={},0,{},0
                for i,b in ipairs(order) do
                    local label=tr(compact and short[b] or full[b])
                    local w=math.min(inner,math.max(42,measure(label)+18))
                    specs[i]={w=w,title=label};used=used+w+(i>1 and 5 or 0)
                end
                if not recovery then
                    for i,field in ipairs({"Added","Modified","Deleted"}) do
                        local n=tostring(diff and diff[field:lower()] or 0)
                        local label=compact and ({" +"," ~"," -"})[i]..n or tr("UI_CML_Edit_"..field,n)
                        local w=measure(label)+12
                        chips[i]={label=label,w=w};chipW=chipW+w+4
                    end
                end
                return specs,used,chips,chipW
            end
            local specs,used,chips,chipW=arrange(false)
            if used+badgeW+chipW+100>inner and not recovery then specs,used,chips,chipW=arrange(true) end
            local stacked=used+badgeW+chipW+48>inner
            local start=stacked and 8 or width-8-used
            local pos,block=UIUtil.layoutButtonRows(specs,start,stacked and height+10 or 6,inner,height,5,4)
            local shown={}
            for i,b in ipairs(order) do
                local r=pos[i]
                shown[b]=true
                b:setX(r.x);b:setY(r.y)
                if b.setWidth then b:setWidth(r.w) else b.width=r.w end
                if b.setHeight then b:setHeight(r.h) else b.height=r.h end
                local label=UIUtil.truncateText(font,specs[i].title,r.w-12)
                b:setTitle(label)
                b.tooltip=label~=tr(full[b]) and tr(full[b]) or nil
            end
            for _,a in ipairs(self.actions) do a.button:setVisible(shown[a.button]==true) end
            self.chips=chips
            self.chipX=(stacked and width-8 or start-6)-chipW
            self.badge,self.badgeW=badge,badgeW
            local name=resolveLocName(summary.packName,summary.packId).." / "..resolveLocName(summary.regionName,summary.regionId)
            self.header=UIUtil.truncateText(font,name,math.max(1,self.chipX-badgeW-22))
            self.controlHeight=height
            self.statusLineY=(stacked and height+10 or 6)+block+4
            UIUtil.fitHud(self,self.statusLineY+2)
        end

        function EditDraftBanner:resetSaveConfirm()
            self.saveReview,self.confirmCrossSaveSig=nil,nil
            self.layoutKey=nil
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

        function EditDraftBanner:onRecovery()
            local summary=PackManager.getCurrentEditingLockSummary()
            if not isRecoverySummary(summary) then return false end
            PackDiffReview.close(self)
            self:resetKeepConfirm()
            local phase=tostring(summary.phase or "")
            if phase=="SAVE_CLEANUP_PENDING" or phase=="SAVING" then
                local ok=PackEditor.saveAndRelock(self.mapUI,{expectedSessionId=self.boundSessionId})
                if not ok then self.statusMsg,self.statusIsError=tr("UI_CML_Edit_ReviewBlocked"),true end
                return ok
            end
            if phase=="DISCARD_CLEANUP_PENDING" or phase=="ROLLBACK_CLEANUP_PENDING" or phase=="PREPARING" then
                local ok=PackEditor.discardAndRelock(self.mapUI,{expectedSessionId=self.boundSessionId})
                if not ok then self.statusMsg,self.statusIsError=tr("UI_CML_Edit_ReviewBlocked"),true end
                return ok
            end
            self.statusMsg=tr("UI_CML_Edit_RecoveryOnly")
            self.statusIsError=true
            return false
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

        function EditDraftBanner:reviewDraft(diff, failure, conflict)
            local blocked=checkDiffSaveBlockers(diff,{confirmCrossSessionDeletions=true})
            if not diff.ok or not diff.complete then blocked=tr("UI_CML_Edit_WarnIncomplete",diff.readErrorCount or 1) end
            if not diff.sig and not blocked then blocked=tr("UI_CML_Edit_ErrAmbiguous") end
            local target
            if not blocked and PackEditor.reviewTarget then
                local stale
                target,stale=PackEditor.reviewTarget(self.mapUI,self.boundSessionId)
                if stale then failure,conflict=tr("UI_CML_Edit_ErrBasePackStale"),true end
            elseif not blocked and not failure then
                local lock=requireOwnedEditingLock(self.boundSessionId)
                if lock and lock.source=="file" and not PackManager.sourceIsCurrent(lock) then
                    failure,conflict=tr("UI_CML_Edit_ErrBasePackStale"),true
                end
            end
            self:resetSaveConfirm()
            return PackDiffReview.open(self,diff,function(copy)
                local summary=PackManager.getCurrentEditingLockSummary()
                if not summary or summary.sessionId~=self.boundSessionId or summary.phase~="EDITING" or isRecoverySummary(summary) then
                    self.statusMsg,self.statusIsError=tr("UI_CML_Edit_ErrSessionChanged"),true
                    return
                end
                local save=copy and PackEditor.saveCopy or PackEditor.saveAndRelock
                local ok,why=save(self.mapUI,{expectedSessionId=self.boundSessionId,expectedSig=diff.sig,
                    confirmCrossSaveSig=diff.crossSessionDeletions and diff.sig or nil})
                if ok then return end
                local state=PackManager.getCurrentEditingLockSummary()
                if not state or state.sessionId~=self.boundSessionId then return end
                local stale=why==tr("UI_CML_Edit_ErrBasePackStale")
                local msg=stale and why or tr("UI_CML_Edit_WriteFailed")
                if why==tr("UI_CML_Edit_ErrSessionChanged") then msg=why end
                self.statusMsg,self.statusIsError=msg,true
                if state.phase=="EDITING" and not isRecoverySummary(state) then
                    self:reviewDraft(self:refreshDiffIfNeeded(true),msg,stale)
                end
            end,{failure=blocked or failure,blocked=blocked~=nil,conflict=conflict,target=target})
        end

        function EditDraftBanner:flushInspector()
            local props=require("CML_CanvasProperties")
            if not props.flushPack then return true end
            local ok,key=props.flushPack(self.mapUI)
            if not ok then self.statusMsg,self.statusIsError=tr(key or "UI_CML_Edit_ErrAmbiguous"),true end
            return ok
        end

        function EditDraftBanner:onSaveAndRelock()
            if PackDiffReview.isOpen(self) then return true end
            self:resetKeepConfirm()
            self:resetDiscardConfirm()
            local summary=PackManager.getCurrentEditingLockSummary()
            if not summary or summary.sessionId~=self.boundSessionId then return false end
            if summary.phase=="EDITING" then
                if isRecoverySummary(summary) then return false end
                if not self:flushInspector() then return false end
                self:reviewDraft(self:refreshDiffIfNeeded(true))
                return false
            end
            local ok,why=PackEditor.saveAndRelock(self.mapUI,{expectedSessionId=self.boundSessionId})
            if not ok then self.statusMsg,self.statusIsError=why or tr("UI_CML_Edit_WriteFailed"),true end
            return ok
        end

        function EditDraftBanner:onCopyJson()
            if isRecoverySummary(PackManager.getCurrentEditingLockSummary()) or not self:flushInspector() then return false end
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
            if isRecoverySummary(PackManager.getCurrentEditingLockSummary()) then return false end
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
            local summary=PackManager.getCurrentEditingLockSummary()
            if not summary or summary.sessionId~=self.boundSessionId then return end
            local recovery=isRecoverySummary(summary)
            if recovery then PackDiffReview.close(self) end
            local diff
            if not recovery then diff=self:refreshDiffIfNeeded(false) end
            self:layoutActions(summary,diff)
            local font=UIFont.Small
            local colors=Theme.current().colors
            local fg=colors.fgPrimary
            local stripe=recovery and colors.danger or (summary.source=="api" and colors.info or colors.warning)
            local y=6+math.floor((self.controlHeight-UIUtil.getFontHeight(font))/2)
            self:drawRect(0,0,3,self.height,1,stripe.r,stripe.g,stripe.b)
            self:drawRect(8,6,self.badgeW,self.controlHeight,.18,stripe.r,stripe.g,stripe.b)
            self:drawText(self.badge,16,y,fg.r,fg.g,fg.b,1,font)
            self:drawText(self.header,self.badgeW+15,y,fg.r,fg.g,fg.b,1,font)
            local x=self.chipX
            for i,chip in ipairs(self.chips) do
                local c=({colors.success,colors.info,colors.danger})[i]
                self:drawRect(x,6,chip.w,self.controlHeight,.15,c.r,c.g,c.b)
                self:drawRect(x,6,chip.w,2,1,c.r,c.g,c.b)
                self:drawText(chip.label,x+6,y,fg.r,fg.g,fg.b,1,font)
                x=x+chip.w+4
            end
            local msg=self.statusMsg or ""
            local alert=self.statusIsError
            if recovery then
                local phase=summary.phase
                local reason=summary.needsRecovery and "UI_CML_Edit_ReasonUnknown"
                    or (phase=="SAVE_CLEANUP_PENDING" or phase=="SAVING") and "UI_CML_Edit_ReasonSave"
                    or phase=="DISCARD_CLEANUP_PENDING" and "UI_CML_Edit_ReasonDiscard"
                    or "UI_CML_Edit_ReasonRollback"
                local who=summary.saveContext and summary.saveContext.saveName or "?"
                msg=tr(reason,who)..(msg~="" and "  "..msg or "")
                alert=true
            elseif msg=="" and diff then
                if not diff.ok then msg=tr("UI_CML_Edit_WarnIncomplete",tostring(diff.readErrorCount or 1))
                elseif diff.personalConflict then msg=tr("UI_CML_Edit_WarnPersonal",diff.missingPersonalCount)
                elseif diff.draftsUncommitted then msg=tr("UI_CML_Edit_ErrUncommittedCrash")
                elseif diff.hasOutOfBoundsDraft then msg=tr("UI_CML_Edit_WarnOutOfBounds",diff.outOfBoundsCount)
                elseif diff.hasUntrackableDraft then msg=tr("UI_CML_Edit_WarnUntrackable",diff.untrackableCount)
                elseif diff.overLimit then msg=tr("UI_CML_Edit_ErrOverLimit",diff.totalPackSymbols,Schema.LIMITS.MAX_SYMBOLS_PER_PACK) end
                alert=true
            end
            if msg=="" then
                self.maxOffset=0
                UIUtil.fitHud(self,self.statusLineY+2)
                return
            end
            local lines=UIUtil.hudLines(self,"statusLayout",msg,self.width-24)
            if self.lastStatus~=lines then self.statusOffset,self.lastStatus=0,lines end
            local showing=math.min(4,#lines.lines,math.max(1,math.floor((self.bottom-self.y-self.statusLineY-8)/lines.step)))
            self.maxOffset=math.max(0,#lines.lines-showing)
            self.statusOffset=math.min(self.statusOffset,self.maxOffset)
            UIUtil.fitHud(self,self.statusLineY+showing*lines.step+6)
            local c=alert and colors.danger or colors.fgSecondary
            for i=1,showing do
                self:drawText(lines.lines[i+self.statusOffset],10,self.statusLineY+(i-1)*lines.step,c.r,c.g,c.b,1,font)
            end
            if self.maxOffset>0 then
                local track=showing*lines.step
                local size=math.max(5,track*showing/#lines.lines)
                self:drawRect(self.width-6,self.statusLineY+(track-size)*self.statusOffset/self.maxOffset,3,size,1,c.r,c.g,c.b)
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
        if PackDiffReview.isOpen(b) then
            if release then PackDiffReview.close(b) end
            return true
        end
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
        if targetMap and targetMap._cmlPackSession then require("CML_PackSession").close(targetMap,true) end
        if targetMap and targetMap._cmlEditBanner then
            local b = targetMap._cmlEditBanner
            PackDiffReview.close(b)
            if b.setVisible then b:setVisible(false) end
            if targetMap.removeChild then targetMap:removeChild(b) end
            b.previewJob, b.cachedDiff = nil, nil
            targetMap._cmlEditBanner = nil
        end
    end

    local function syncCanvas(map,banner,summary)
        local recover=isRecoverySummary(summary)
        if banner.canvasRecovery==recover and banner.canvasPhase==summary.phase
            and (recover or summary.phase~="EDITING" or map._cmlPackSession~=nil) then return end
        banner.canvasRecovery,banner.canvasPhase=recover,summary.phase
        if recover then
            PackDiffReview.close(banner)
            if map._cmlPackSession then require("CML_PackSession").close(map,true) end
            banner:resetKeepConfirm()
            banner:resetSaveConfirm()
            banner:resetDiscardConfirm()
            banner.statusMsg=""
            banner.layoutKey=nil
            banner:layoutActions(summary)
        elseif summary.phase=="EDITING" then
            -- Legacy editing locks are recovered by PackEditor only. New
            -- sessions never create this banner or a disk lock.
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
                syncCanvas(targetMap,targetMap._cmlEditBanner,summary)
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
        syncCanvas(targetMap,banner,summary)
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
        if mapUI._cmlPackDiffReview or mapUI._cmlPackGuidePreview then return end
        if (mapUI.width or 1280)<900 and mapUI._cmlPackProps then return end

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
