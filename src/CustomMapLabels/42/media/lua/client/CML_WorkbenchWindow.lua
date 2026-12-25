-- Core-only workbench view. The owner keeps draft persistence, validation
-- and the map hooks, including when the optional packs addon is absent.
local Options = require("CML_Options")
local Engine = require("CML_Engine")
local Cards=require("CML_ResultCards")
local Registry = require("CML_Registry")
local AuthorStyle = require("CML_AuthorStyle")
local Picker=require("CML_MapPicker")
local Removal = require("CML_AuthorRemoval")
local AuthorMaps = require("CML_AuthorMaps")
local Audit = require("CML_IdAudit")
local DataReload = require("CML_DataReload")
local Templates=require("CML_AuthorTemplates")
local Sources=require("CML_AuthorSources")
local Visibility=require("CML_Visibility")
local Personal=require("CML_PersonalLabels")
local Mine=require("CML_MyLabels")
local Editor=require("CML_PersonalEditor")
local Workbench=require("CML_WorkbenchUI")
local Browse=require("CML_WorkbenchSearch")
local Labels=require("CML_PersonalBrowse")
local Theme=require("CML_Theme")
local ThemeControls=require("CML_ThemeControls")
local Frame=require("CML_DialogFrame")
local Layout=require("CML_TextLayout")
local getCoreFontHeight=Layout.getFontHeight
local measureCoreTextW=Layout.measureTextWidth

local Window = {}

function Window.bind(DebugTool, context)
    local CML, tr = context.cml, context.tr
    local isFinite, trimStr = context.isFinite, context.trimStr
    local copyToClipboard, readLabelName = context.copyToClipboard, context.readLabelName
    local placeholderKey, persistDraft = context.placeholderKey, context.persistDraft
    local encodeDraftSingleLine = context.encodeDraftSingleLine
    local fitListLine, nowCoreMs = context.fitListLine, context.nowCoreMs

    local function formatNumberCompact(n)
        if not isFinite(n) then
            return "0"
        end
        if math.floor(n) == n then
            return tostring(math.floor(n))
        end
        local s = string.format("%.4f", n)
        s = s:gsub("0+$", ""):gsub("%.$", "")
        return s
    end

    local ModLabelDraftWindow = nil

    local function buildDraftWindowClass()
        if ModLabelDraftWindow then
            return ModLabelDraftWindow
        end
        if type(require) == "function" then
            if not ISCollapsableWindow then pcall(require, "ISUI/ISCollapsableWindow") end
            if not ISPanel then pcall(require, "ISUI/ISPanel") end
            if not ISButton then pcall(require, "ISUI/ISButton") end
            if not ISTextEntryBox then pcall(require, "ISUI/ISTextEntryBox") end
            if not ISComboBox then pcall(require, "ISUI/ISComboBox") end
            if not ISScrollingListBox then pcall(require, "ISUI/ISScrollingListBox") end
        end
        if not ISCollapsableWindow or not ISButton or not ISTextEntryBox then
            return nil
        end

        ModLabelDraftWindow = ISCollapsableWindow:derive("CML_ModLabelDraftWindow")

        local FIELD_DEFS = {
            { key = "mod", labelKey = "UI_CML_Draft_Field_Mod" },
            { key = "sourceLabel", labelKey = "UI_CML_Draft_SourceLabel" },
            { key = "logicalId", labelKey = "UI_CML_Draft_Field_LogicalId" },
            { key = "modId", labelKey = "UI_CML_Draft_Field_ModId" },
            { key = "workshopId", labelKey = "UI_CML_Draft_Field_WorkshopId" },
            { key = "key", labelKey = "UI_CML_Draft_Field_Key" },
            { key = "typeScale", labelKey = "UI_CML_Draft_Field_TypeScale" },
            { key = "textCn", labelKey = "UI_CML_Draft_Field_TextCn" },
            { key = "textEn", labelKey = "UI_CML_Draft_Field_TextEn" },
            { key = "coords", labelKey = "UI_CML_Draft_Field_Coords" },
        }

        function ModLabelDraftWindow:new(x, y, width, height, mapUI, worldX, worldY, preferencesOnly)
            local o = ISCollapsableWindow:new(x, y, width, height)
            setmetatable(o, self)
            self.__index = self
            o.mapUI = mapUI
            o.initX = math.floor((worldX or 0) + 0.5)
            o.initY = math.floor((worldY or 0) + 0.5)
            local owner=not preferencesOnly and CML.MapIndex.at(o.initX,o.initY)
            o.candidates=preferencesOnly and {} or DebugTool.getActivatedModCandidates()
            Browse.prepareMods(o)
            if owner then
                for i, candidate in ipairs(o.candidates) do
                    if candidate.modId == owner.modId then o.selectedCandIdx = i; break end
                end
            end
            o.tplIdx = 1
            o.textBoxes = {}
            o.rowY = {}
            o.lastAutoCn = ""
            o.lastAutoEn = ""
            o.statusMsg = tr("UI_CML_Draft_Hint")
            o.statusIsError = false
            o.title = tr("UI_CML_Draft_WindowTitle")
            o.resizable = false
            o.moveWithMouse = true
            o.backgroundColor=Theme.copy(Theme.current().colors.content2)
            o.borderColor=Theme.copy(Theme.current().colors.borderStrong)
            ThemeControls.window(o,{key=preferencesOnly and "personal" or "author",session=mapUI,
                footerHeight=function(w)
                    if w.resultStrip then return 0 end
                    if w.browsing then return w.listFooterH or 0 end
                    return w.statusY and w.height-w.statusY+6 or 0
                end,
                onClose=function(w) w:requestExit() end})
            local draw=o.prerender
            function o:prerender()
                Workbench.syncCollapse(self)
                draw(self)
            end
            return o
        end

        function ModLabelDraftWindow:readBox(box)
            if not box then return "" end
            if type(box.getInternalText) == "function" then
                return tostring(box:getInternalText() or "")
            end
            if type(box.getText) == "function" then
                return tostring(box:getText() or "")
            end
            return tostring(box.title or "")
        end

        function ModLabelDraftWindow:writeBox(box, val)
            if not box then return end
            local s = tostring(val or "")
            if type(box.setText) == "function" then
                pcall(function() box:setText(s) end)
            else
                box.title = s
            end
        end

        function ModLabelDraftWindow:closeOwnedCombo()
            local combo = self.modCombo
            if self.myMap and self.myMap.expanded then combo=self.myMap end
            if self.myTemplate and self.myTemplate.expanded then combo=self.myTemplate end
            if self.tplCombo and self.tplCombo.expanded then combo=self.tplCombo end
            if self.labelCombo and self.labelCombo.expanded then combo=self.labelCombo end
            if self.sourceCombo and self.sourceCombo.expanded then combo=self.sourceCombo end
            if combo and combo.expanded then
                local owns = (combo.popup == nil) or (combo.popup.parentCombo == combo)
                combo.expanded = false
                if owns and type(combo.hidePopup) == "function" then
                    pcall(function() combo:hidePopup() end)
                end
                return owns
            end
            return false
        end

        -- Only user exits consult the draft guard. Map teardown still calls close().
        function ModLabelDraftWindow:mayLeaveForm()
            if self.preferencesOnly then
                if self.browsing or Editor.mayLeave(self) then return true end
            elseif Sources.maySwitch(self,"close") then return true end
            self.statusMsg,self.statusIsError=tr("UI_CML_Draft_DiscardConfirm"),true
            if self.browsing or self.isCollapsed then self.title=self.statusMsg end
            return false
        end

        function ModLabelDraftWindow:requestExit()
            if self.mapUI and self.mapUI._cmlAuthorStyle then return end
            if self.resultStrip then Cards.restore(self);return end
            if self:closeOwnedCombo() then return end
            if self:mayLeaveForm() then self:close() end
        end

        function ModLabelDraftWindow:handleEscape(source)
            if self.mapUI then self.mapUI._cmlDraftEscCloseMs=nowCoreMs() end
            if self.resultStrip then Cards.restore(self);return true end
            if self:closeOwnedCombo() then return true end
            if self.isCollapsed then self:requestExit();return true end
            if Browse.escape(self,source) then return true end
            if self.resetAction then self:showList(self.listScope,true)
            elseif self.preferencesOnly and self.browsing and self.labelBatch then
                self.labelBatch=false;self:showList(self.listScope,true)
            elseif self.preferencesOnly and not self.browsing then Editor.escape(self)
            elseif self.preferencesOnly then self:requestExit()
            elseif self.removal then self:showList(self.listScope)
            elseif self.browsing then self:showForm() else self:requestExit() end
            return true
        end

        function ModLabelDraftWindow:attachBox(parent, x, y, w, h, initVal)
            local box = ISTextEntryBox:new(tostring(initVal or ""), x, y, w, h)
            box:initialise()
            if box.instantiate then box:instantiate() end
            local win = self
            box.onOtherKey = function(entrySelf, key)
                local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
                if key == escCode then
                    if entrySelf.unfocus then pcall(function() entrySelf:unfocus() end) end
                    if win.mapUI then win.mapUI._cmlAuthorEsc=true end
                    win:handleEscape()
                end
            end
            parent:addChild(box)
            Workbench.field(box)
            self.textBoxes[#self.textBoxes + 1] = box
            return box
        end

        -- I5: Track auto-filled CN/EN text so switching Mod A -> Mod B updates auto-filled fields cleanly
        -- without leaking Mod A's name AND without clobbering genuine manual user edits!
        function ModLabelDraftWindow:setBinding(row)
            self.boundRow = row
            Workbench.details(self,row==nil,true)
            self.mapOrigin = nil
            self.stylePatch = {}
            local native = row and row.scope ~= "mod"
            for _, box in ipairs({self.logicalIdBox, self.modIdBox, self.keyBox}) do
                if box.setEditable then box:setEditable(row == nil) end
            end
            if self.workshopIdBox.setEditable then self.workshopIdBox:setEditable(not native and (not row or self:readBox(self.workshopIdBox) == "")) end
            local editable=not (row and row.scope=="vanilla")
            if self.tplCombo then self.tplCombo:setEnabled(editable)
            else self.tplBtn:setEnable(editable) end
            self.statusIsError = false
            self.statusMsg = tr(row and row.scope == "vanilla" and "UI_CML_Draft_NativeInfo" or "UI_CML_Draft_Hint")
        end

        function ModLabelDraftWindow:loadRow(row, idx)
            if row.scope == "mod" and not idx then
                for i, cand in ipairs(self.candidates) do
                    if cand.isCataloged and cand.logicalId == row.id then idx = i; break end
                end
                if not idx then return end
            end
            local cand = idx and self.candidates[idx] or nil
            self.selectedCandIdx = idx
            local owner = cand and cand.name or tr("UI_CML_Draft_Fallback")
            Browse.syncCandidate(self)
            if self.modCycleBtn then self.modCycleBtn:setTitle(owner) end
            self:writeBox(self.logicalIdBox, row.id)
            self:writeBox(self.modIdBox, cand and cand.modId or "-")
            self:writeBox(self.workshopIdBox, cand and cand.workshopId or "")
            self:writeBox(self.keyBox, row.key)
            self:writeBox(self.xBox, formatNumberCompact(row.x))
            self:writeBox(self.yBox, formatNumberCompact(row.y))
            self:writeBox(self.scaleBox, tostring(row.scale))
            self:writeBox(self.textCnBox, row.textCn)
            self:writeBox(self.textEnBox, row.textEn)
            self.lastAutoCn, self.lastAutoEn = row.textCn, row.textEn
            self:setTemplate(row.type)
            self:setBinding(row)
            Sources.refresh(self)
            Sources.remember(self)
            if row.textCn == "" or row.textEn == "" then self.statusMsg = tr("UI_CML_Draft_ReadOnly") end
            if self.formScrollPanel then self.formScrollPanel:setYScroll(0) end
        end

        function ModLabelDraftWindow:requestNewLabel()
            if Sources.maySwitch(self,"new") then self:onNewLabel() end
        end

        function ModLabelDraftWindow:onNewLabel()
            local idx = self.selectedCandIdx or (#self.candidates > 0 and 1 or nil)
            if not idx then return end
            self:applyCandidate(idx, true)
            local base="MapLabel_New_" .. math.abs(self.initX) .. "_" .. math.abs(self.initY)
            local key,n=base,1
            local _,used=Registry.getAllManagedKeys()
            while used[key:lower()] do n=n+1;key=base.."_"..n end
            self:writeBox(self.keyBox,key)
            self:writeBox(self.textCnBox, "")
            self:writeBox(self.textEnBox, "")
            Sources.remember(self)
        end

        function ModLabelDraftWindow:applyCandidate(idx, createNew)
            local cand = idx and self.candidates and self.candidates[idx] or nil
            if not cand then
                return
            end
            if cand.isCataloged and not createNew then
                local rows = DebugTool.listMapLabels("mod", self.initX, self.initY, cand.logicalId)
                if rows[1] then self:loadRow(rows[1], idx); return end
            end
            if self.boundRow or createNew then
                self:setTemplate("Town")
                self:writeBox(self.scaleBox, formatNumberCompact(Registry.resolveTemplate("Town").scale))
                self:writeBox(self.xBox, self.initX)
                self:writeBox(self.yBox, self.initY)
                self:writeBox(self.textCnBox, "")
                self:writeBox(self.textEnBox, "")
            end
            self:setBinding(nil)
            self.selectedCandIdx = idx
            Browse.syncCandidate(self)
            local candName = cand.name or cand.modId
            self:writeBox(self.logicalIdBox, cand.logicalId)
            self:writeBox(self.modIdBox, cand.modId)
            self:writeBox(self.workshopIdBox, cand.workshopId or "")
            self:writeBox(self.keyBox, DebugTool.suggestLabelKey(candName))

            local curEn = trimStr(self:readBox(self.textEnBox))
            if curEn == "" or curEn == self.lastAutoEn then
                self:writeBox(self.textEnBox, candName)
            end
            local curCn = trimStr(self:readBox(self.textCnBox))
            if curCn == "" or curCn == self.lastAutoCn then
                self:writeBox(self.textCnBox, candName)
            end
            self.lastAutoEn = candName
            self.lastAutoCn = candName
            Sources.refresh(self)
            Sources.remember(self)
        end

        local function actionTitle(button,title)
            button:setTitle(fitListLine(UIFont.Small,title,button.width-16))
            button:setTooltip(title)
        end

        function ModLabelDraftWindow:createLabelList(pad, top, width, bh, fontH)
            self.formWidgets = {self.formScrollPanel, self.saveBtn, self.copyBtn, self.closeBtn, self.listBtn, self.newBtn, self.styleBtn, self.batchBtn}
            self.listWidgets = {}
            local function add(widget)
                widget:initialise()
                self:addChild(widget)
                widget:setVisible(false)
                self.listWidgets[#self.listWidgets + 1] = widget
                return widget
            end
            local col = self.preferencesOnly and math.floor((width-32)/5) or math.floor((width - 24) / 4)
            self.listButtonWidth=col
            local function button(idx, y, title, callback)
                local w=y==top and (self.preferencesOnly and math.floor((width-24)/4) or math.floor((width-32)/5)) or col
                local caption=fitListLine(UIFont.Small,tr("UI_CML_Draft_"..title),w-16)
                local btn=add(Layout.newButton(pad + (idx - 1) * (w + 8), y, w, bh, caption, self, callback))
                btn:setTooltip(tr("UI_CML_Draft_"..title))
                Workbench.paint(btn,"light")
                return btn
            end
            self.tabs = {
                mod = button(1, top, "Mods", function(win) win:showList("mod") end),
                vanilla = button(2, top, "Native", function(win) win:showList("vanilla") end),
                extra = button(3, top, "Extra", function(win) win:showList("extra") end),
            }
            if self.preferencesOnly then
                self.tabs.mine=button(4,top,"Mine",function(win) win:showList("mine") end)
            else
                self.tabs.unknown=button(4,top,"Unknown",function(win) win:showList("unknown") end)
                self.tabs.audit=button(5,top,"Audit",function(win) win:showList("audit") end)
            end
            local bottom = self.height - pad - bh
            self.auditRefresh=button(1,bottom,"Refresh",function(win) win:showList("audit") end)
            self.auditCopy=button(2,bottom,"AuditCopy",function(win)
                local ok,result=pcall(function() return Clipboard.setClipboard(win.auditText) end)
                win.title=tr(ok and result~=false and "UI_CML_Draft_CopiedReport" or "UI_CML_Draft_CopyFail")
            end)
            self.dataBtn=button(3,bottom,"ReadBuild",self.reloadBuild)
            local listY = top + bh + 8
            local pinW=math.min(math.floor(width*0.45),math.max(124,
                measureCoreTextW(UIFont.Small,tr("UI_CML_Draft_PinOn"))+24,
                measureCoreTextW(UIFont.Small,tr("UI_CML_Draft_PinOff"))+24))
            self.pinBtn=add(Layout.newButton(pad+width-pinW,listY,pinW,bh,"",self,self.togglePin))
            self.pinBtn:setTooltip(tr("UI_CML_Draft_PinHelp"))
            if self.preferencesOnly then
                local half=math.floor((width-pinW-16)/2)
                self.myAdd=add(Layout.newButton(pad,listY,half,bh,fitListLine(UIFont.Small,tr("UI_CML_Draft_New"),half-14),self,Editor.new))
                self.myRefresh=add(Layout.newButton(pad+half+8,listY,half,bh,fitListLine(UIFont.Small,tr("UI_CML_Draft_Refresh"),half-14),self,Editor.reload))
                self.myAdd:setTooltip(tr("UI_CML_Draft_New"))
                self.myRefresh:setTooltip(tr("UI_CML_Draft_Refresh"))
            end
            if ISComboBox and ISComboBox.new then
                self.sourceCombo=add(ISComboBox:new(pad,listY,width-pinW-8,bh,self,Sources.chooseFilter))
            end
            self.listFooterH=pad+bh+8
            self.listTop,self.listHeight=listY,bottom-listY-14
            local list = add(ISScrollingListBox:new(pad, listY, width, bottom - listY - 8))
            self.labelList = list
            Browse.attachList(self,pad,listY,width,bh)
            Browse.doubleClick(self,list)
            list.itemheight = fontH * 2 + 16
            Workbench.field(self.sourceCombo)
            Workbench.field(list)
            list.drawBorder = false
            list.doDrawItem = function(box, y, item, alt)
                local h = box.itemheight
                local pos = y + box:getYScroll()
                if pos + h <= 0 or pos >= box.height then return y + h end
                local c=Cards.background(box,item,y,h,true,alt)
                local row = item.item
                local left=10
                if self.labelBatch and row.scope and not self.resetAction then
                    local size=math.min(fontH+3,math.floor(h*.44))
                    local active=self.labelAll or self.labelChecked[row]
                    local edge=active and c.accent or c.fgSecondary
                    box:drawRect(10,y+6,size,size,1,edge.r,edge.g,edge.b)
                    if not active then Workbench.rect(box,12,y+8,size-4,size-4,c.content1) end
                    left=math.floor(h*.65)+4
                end
                Workbench.text(box,item.text,left,y+5,row.labelHidden and c.fgMuted or c.fgPrimary)
                if row.detail then Workbench.text(box,row.detail,left,y+fontH+9,c.fgSecondary) end
                return y + h
            end
            self.jumpBtn = button(1, bottom, "Jump", self.jumpToSelected)
            self.editBtn = button(2, bottom, "Edit", self.editSelected)
            self.removeBtn = button(3, bottom, "Remove", self.reviewRemoval)
            self.filterBtn = button(3,bottom,"All",function(win)
                win.mapFilter=(win.mapFilter or 1)%#AuthorMaps.filters+1
                win:showList("unknown",true)
            end)
            self.backBtn = button(self.preferencesOnly and 5 or 4, bottom, "Back", function(win)
                if win.resetAction then win:showList(win.listScope,true)
                elseif win.labelBatch then win.labelBatch=false;win:showList(win.listScope,true)
                elseif win.preferencesOnly then win:requestExit() elseif win.removal then win:showList(win.listScope) else win:showForm() end
            end)
            if self.preferencesOnly then
                Labels.attach(self,add,pad,listY,width,bh,bottom)
                self.personalEditBtn=button(2,bottom,"PersonalEdit",Editor.open)
                self.hideBtn=button(3,bottom,"Hide",self.toggleHidden)
                self.resetBtn=button(4,bottom,"ResetAll",self.reviewVisibilityReset)
                self.resetBtn:setTooltip(tr("UI_CML_Draft_ResetHelp"))
                self.confirmResetBtn=add(Layout.newButton(pad,bottom,col*2+8,bh,
                    fitListLine(UIFont.Small,tr("UI_CML_Draft_ConfirmReset"),col*2-8),self,self.confirmVisibilityReset))
            end
            self.confirmRemovalBtn=add(Layout.newButton(pad,bottom,col*2+8,bh,fitListLine(UIFont.Small,tr("UI_CML_Remove_Confirm"),col*2-8),self,self.confirmRemoval))
            Workbench.paint(self.pinBtn,"flat")
            Workbench.paint(self.editBtn,"primary")
            Workbench.paint(self.auditCopy,"primary")
            Workbench.paint(self.removeBtn,"danger")
            Workbench.paint(self.resetBtn,"danger")
            Workbench.paint(self.myRefresh,"light")
            Workbench.paint(self.confirmRemovalBtn,"danger")
            if self.preferencesOnly then
                Workbench.paint(self.myAdd,"primary")
                Workbench.paint(self.personalEditBtn,"primary")
                Workbench.paint(self.confirmResetBtn,"danger")
            end
        end

        function ModLabelDraftWindow:setPage(browse)
            Cards.restore(self)
            Browse.unfocus(self)
            self.batchPreview=nil
            self.templatePage=nil
            for _,button in ipairs(self.guideButtons or {}) do button:setVisible(false) end
            self.browsing = browse
            Frame.invalidate(self,"page")
            self.loadConfirm=nil
            self.removal=nil
            for _, widget in ipairs(self.formWidgets) do widget:setVisible(not browse) end
            for _, widget in ipairs(self.listWidgets) do widget:setVisible(browse) end
            Labels.reset(self)
            self.resetAction=nil
            if self.confirmResetBtn then self.confirmResetBtn:setVisible(false) end
            self.confirmRemovalBtn:setVisible(false)
            self.pinBtn:setVisible(false)
            self.filterBtn:setVisible(false)
            self.auditRefresh:setVisible(false)
            self.auditCopy:setVisible(false)
            self.dataBtn:setVisible(false)
        end

        function ModLabelDraftWindow:showForm()
            self:setPage(false)
            self.title = tr("UI_CML_Draft_WindowTitle")
        end

        function ModLabelDraftWindow:openList()
            self:showList(self.boundRow and self.boundRow.scope or "mod")
        end

        function ModLabelDraftWindow:reloadBuild()
            if not self.browsing or self.listScope~="audit" or self.mapUI._cmlDraftWindow~=self then return end
            if not self.loadConfirm then
                self.loadConfirm=true
                self.title=tr("UI_CML_Draft_ConfirmLoad")
                self.auditCopy:setEnable(false)
                self.dataBtn:setTitle(fitListLine(UIFont.Small,tr("UI_CML_Draft_ReadAgain"),self.listButtonWidth-16))
                return
            end
            local ok,why=DataReload.run(self.mapUI)
            if not ok then
                self:showList("audit")
                self.title=tr("UI_CML_Draft_"..why)
                return
            end
            local fresh=DebugTool.openModLabelWorkbench(self.mapUI,self.initX,self.initY)
            if fresh then
                fresh:showList("audit")
                fresh.title=tr("UI_CML_Draft_LoadOk",#Registry.mods)
            end
        end

        function ModLabelDraftWindow:showUnknown(list,width,font)
            self.searchRows,self.mapWarning=AuthorMaps.inspect(self.mapUI)
            self.searchIndex={}
            self:filterLabels()
        end

        function ModLabelDraftWindow:drawUnknown(rows,width,font,selected)
            local list,warning=self.labelList,self.mapWarning
            local filter=AuthorMaps.filters[self.mapFilter]
            self.removeBtn:setVisible(false)
            self.filterBtn:setVisible(true)
            actionTitle(self.filterBtn,tr("UI_CML_Draft_"..filter))
            actionTitle(self.editBtn,tr("UI_CML_Draft_Fill"))
            local counts={Todo=0,Auto=0,Named=0,Check=0}
            for _,row in ipairs(rows) do
                counts[row.state]=counts[row.state]+1
                if filter=="All" or filter==row.state then
                    local title="["..tr("UI_CML_Draft_"..row.state).."] "..Registry.singleLine(row.title)
                    if row.state=="Named" and row.name~=row.title then
                        title=title.." / "..Registry.singleLine(row.name)
                    end
                    local detail=Registry.singleLine(row.dir).."  /  "..Registry.singleLine(row.modId)
                    if row.workshopId~="" then detail=detail.."  /  "..row.workshopId end
                    detail=detail.."  ("..row.x..", "..row.y..")"
                    if row.reason then detail=tr("UI_CML_Draft_"..row.reason).."  "..detail end
                    row.detail=fitListLine(font,detail,width)
                    list:addItem(fitListLine(font,title,width),row,title.." <LINE> "..detail)
                end
            end
            local n=#list.items
            self.title=warning and tr("UI_CML_Draft_"..warning) or
                tr("UI_CML_Draft_Totals",counts.Todo,counts.Auto,counts.Named,counts.Check)
            if n==0 then list:addItem(tr("UI_CML_Draft_"..(warning or "Empty")),{}) end
            self.jumpBtn:setEnable(n>0)
            self.editBtn:setEnable(n>0)
            Browse.restore(self,selected)
        end

        function ModLabelDraftWindow:fillUnknown(row)
            local p,reason=AuthorMaps.prepare(self,row)
            if not p then self.title=tr("UI_CML_Draft_"..reason); return end
            self:showForm()
            self:applyCandidate(p.index,true)
            Browse.syncCandidate(self)
            if self.modCycleBtn then self.modCycleBtn:setTitle(row.modId) end
            self:writeBox(self.logicalIdBox,p.id)
            self:writeBox(self.workshopIdBox,p.workshopId)
            local exact,lower=Registry.getAllManagedKeys()
            local base=DebugTool.suggestLabelKey(row.dir)
            local key,n=base,1
            while exact[key] or lower[key:lower()] or Registry.isRewriteKey(key) do
                n=n+1
                key=base.."_"..n
            end
            self:writeBox(self.keyBox,key)
            self:writeBox(self.xBox,math.floor(row.x+0.5))
            self:writeBox(self.yBox,math.floor(row.y+0.5))
            self:writeBox(self.scaleBox,formatNumberCompact(row.scale))
            self:writeBox(self.textEnBox,p.text)
            self:writeBox(self.textCnBox,p.text)
            self.lastAutoCn,self.lastAutoEn=p.text,p.text
            self.mapOrigin=row
            Sources.remember(self)
            self.statusMsg=tr("UI_CML_Draft_Suggested")
            if self.formScrollPanel then self.formScrollPanel:setYScroll(0) end
        end

        function ModLabelDraftWindow:refreshPin()
            local list=self.labelList
            local item=list.items[list.selected]
            local row=item and item.item
            local active=row and row.key and Visibility.get(row.scope,row.id,row.key)
            local hidden=row and row.key and Visibility.hidden(row.scope,row.id,row.key)
            self.pinBtn:setEnable(row~=nil and row.key~=nil and not hidden)
            if self.hideBtn then
                self.hideBtn:setEnable(row~=nil and row.key~=nil)
                self.personalEditBtn:setEnable(row~=nil and row.base~=nil)
                if self.listScope=="mine" then self.jumpBtn:setEnable(row~=nil and row.key~=nil and not row.paused) end
                self.personalEditBtn:setTooltip(tr("UI_CML_Personal_Help"))
                local title=tr(hidden and "UI_CML_Draft_Show" or "UI_CML_Draft_Hide")
                self.hideBtn:setTitle(fitListLine(UIFont.Small,title,self.listButtonWidth-16))
                self.hideBtn:setTooltip(tr("UI_CML_Draft_HideHelp"))
            end
            local key=active and "UI_CML_Draft_PinOff" or "UI_CML_Draft_PinOn"
            self.pinBtn:setTitle(fitListLine(UIFont.Small,tr(key),self.pinBtn.width-16))
            self.pinSelection=list.selected
        end

        function ModLabelDraftWindow:togglePin()
            if self.removal or not self.browsing or self.templatePage then return end
            local list=self.labelList
            local item=list.items[list.selected]
            local row=item and item.item
            if not row or not row.key or not row.scope then return end
            if Visibility.hidden(row.scope,row.id,row.key) then return end
            local enabled=not Visibility.get(row.scope,row.id,row.key)
            if not Visibility.set(row.scope,row.id,row.key,enabled) then
                self.title=tr("UI_CML_Draft_PinError")
                return
            end
            self:refreshVisibility(row,enabled)
        end

        function ModLabelDraftWindow:toggleHidden()
            if not self.preferencesOnly or not self.browsing or self.resetAction then return end
            local list=self.labelList
            local item=list.items[list.selected]
            local row=item and item.item
            if not row or not row.key then return end
            local hidden=Visibility.hidden(row.scope,row.id,row.key)
            if not Visibility.setHidden(row.scope,row.id,row.key,not hidden) then
                self.title=tr("UI_CML_Draft_PinError")
                return
            end
            self:refreshVisibility(row,hidden and Visibility.get(row.scope,row.id,row.key))
        end

        function ModLabelDraftWindow:reviewVisibilityReset()
            if not self.preferencesOnly or self.resetAction then return end
            Labels.reset(self)
            self:closeOwnedCombo()
            local pins,hidden,confirm=Visibility.reviewReset()
            if pins+hidden==0 then self.title=tr("UI_CML_Draft_NoSettings");return end
            self.resetAction=confirm
            Browse.listMode(self,false)
            self.title=tr("UI_CML_Draft_ResetTitle")
            self.jumpBtn:setVisible(false)
            self.hideBtn:setVisible(false)
            self.personalEditBtn:setVisible(false)
            self.myAdd:setVisible(false)
            self.myRefresh:setVisible(false)
            self.pinBtn:setVisible(false)
            if self.sourceCombo then self.sourceCombo:setVisible(false) end
            self.resetBtn:setVisible(false)
            self.confirmResetBtn:setVisible(true)
            actionTitle(self.backBtn,tr("UI_CML_Draft_Back"))
            local list=self.labelList
            list:clear()
            if list.setYScroll then list:setYScroll(0) end
            local function line(a,b)
                list:addItem(fitListLine(UIFont.Small,a,list.width-36),
                    {detail=fitListLine(UIFont.Small,b,list.width-36)},a.." <LINE> "..b)
            end
            line(tr("UI_CML_Draft_ResetCounts",pins,hidden),tr("UI_CML_Draft_ResetScope"))
            line(tr("UI_CML_Draft_ResetSafe"),tr("UI_CML_Draft_ResetCancel"))
        end

        function ModLabelDraftWindow:confirmVisibilityReset()
            if not self.resetAction then return end
            local saved=self.resetAction()
            local synced=(saved or Visibility.reload()) and Engine.sync(self.mapUI)
            self:showList(self.listScope,true)
            if not saved then self.title=tr("UI_CML_Draft_PinError")
            elseif not synced then self.title=tr("UI_CML_Draft_PrefSyncFailed") end
        end

        function ModLabelDraftWindow:refreshVisibility(row,enabled)
            local list=self.labelList
            local ok=Engine.sync(self.mapUI)
            local scroll=not row.fresh and list.getYScroll and list:getYScroll()
            self:showList(row.scope,true)
            for i,it in ipairs(list.items) do
                if it.item.id==row.id and it.item.key==row.key then list.selected=i;break end
            end
            if scroll and list.setYScroll then list:setYScroll(scroll) end
            self:refreshPin()
            Sources.refresh(self)
            if not ok then self.title=tr("UI_CML_Draft_PrefSyncFailed")
            elseif enabled then
                local site=row.scope=="vanilla" and Engine.vanillaSites[row.id]
                local layer=site and site.layerID or Registry.buildLabelProps(row.rawLabel).layerID
                for _,d in ipairs(Engine.getRenderDiagnostics()) do
                    if d.code=="ALWAYS_VISIBLE_UNAVAILABLE" and d.uid==layer then
                        self.title=tr("UI_CML_AStyle_Unavailable")
                    end
                end
            end
        end

        function ModLabelDraftWindow:showList(scope,keepFilter)
            self:closeOwnedCombo()
            for _, box in ipairs(self.textBoxes) do if box.unfocus then box:unfocus() end end
            self:setPage(true)
            self.listScope=scope
            local mine=self.preferencesOnly and scope=="mine"
            self.waitingForMaps=mine and not CML.MapIndex.ensure()
            local labels=scope=="mod" or scope=="extra" or scope=="vanilla" or mine
            if self.myAdd then
                Workbench.paint(self.personalEditBtn,mine and "flat" or "primary")
                self.myAdd:setVisible(mine)
                self.myRefresh:setVisible(mine)
                self.myAdd:setEnable(not self.waitingForMaps and self.myMap~=nil)
                self.myRefresh:setEnable(not self.waitingForMaps)
            end
            if self.sourceCombo then self.sourceCombo:setVisible(scope=="mod") end
            self.pinBtn:setVisible(labels)
            local offset=labels and self.pinBtn.height+8 or 0
            local searchable=scope~="audit" and not self.waitingForMaps and not (mine and Mine.readFailed())
            Browse.listMode(self,searchable,self.listTop+offset)
            if searchable then offset=offset+self.pinBtn.height+8 end
            offset=offset+Labels.layout(self,searchable)
            self.labelList:setY(self.listTop+offset)
            local room=math.max(1,self.listHeight-offset)
            local rowH=self.labelList.itemheight
            if room>=rowH then room=math.floor(room/rowH)*rowH end
            if self.labelList.setHeight then self.labelList:setHeight(room)
            else self.labelList.height=room end
            -- B42 creates the scrollbar at the original list height. This list
            -- changes height independently of the window as filters appear.
            local scroll=self.labelList.vscroll
            if scroll and scroll.setHeight then
                if scroll.setAnchorBottom then scroll:setAnchorBottom(false) end
                scroll:setHeight(room)
            end
            if self.preferencesOnly then
                self.title=tr("UI_CML_Draft_PinTitle")
                self.editBtn:setVisible(false)
                self.removeBtn:setVisible(false)
                if not self.labelBatch or not searchable then actionTitle(self.backBtn,tr("UI_CML_Draft_Btn_Close")) end
            else
                self.title = tr("UI_CML_Draft_List") .. "  /  " .. tr("UI_CML_Draft_ListHelp")
            end
            Workbench.tabs(self,scope)
            local list = self.labelList
            list:clear()
            if list.setYScroll then list:setYScroll(0) end
            local width = math.max(0, list.width - 36)
            local font = UIFont and UIFont.Small
            if scope=="audit" then
                self.jumpBtn:setVisible(false)
                self.editBtn:setVisible(false)
                self.removeBtn:setVisible(false)
                self.auditRefresh:setVisible(true)
                self.auditCopy:setVisible(true)
                self.auditCopy:setEnable(true)
                self.dataBtn:setVisible(true)
                actionTitle(self.dataBtn,tr("UI_CML_Draft_ReadBuild"))
                return Audit.show(self,width,font,tr,fitListLine)
            end
            if scope=="unknown" then
                if not keepFilter then self.mapFilter=1 end
                return self:showUnknown(list,width,font)
            end
            actionTitle(self.editBtn,tr("UI_CML_Draft_Edit"))
            if mine and Mine.readFailed() then
                self.myAdd:setEnable(false)
                list:addItem(fitListLine(font,tr("UI_CML_Personal_ReadError"),width),{},tr("UI_CML_Personal_ReadError"))
                self.jumpBtn:setEnable(false)
                self:refreshPin()
                return
            end
            if self.waitingForMaps then
                list:addItem(tr("UI_CML_Personal_Indexing"),{})
                self.jumpBtn:setEnable(false)
                self:refreshPin()
                return
            end
            local rows = mine and Mine.rows() or DebugTool.listMapLabels(scope, self.initX, self.initY)
            if self.preferencesOnly then
                self.mySnapshot=Mine.snapshot()
                self.personalSnapshot=Personal.snapshot()
                for _,row in ipairs(rows) do Editor.prepare(row) end
            end
            if scope=="mod" then rows=Sources.filter(self,rows) end
            self.searchRows,self.searchIndex=rows,{}
            self:filterLabels()
        end

        function ModLabelDraftWindow:onCMLFontChanged()
            if not self.browsing or self.resultStrip or self.templatePage or self.removal or self.resetAction
                or self.listScope=="audit" or self.waitingForMaps or not self.searchRows
                or self.listScope=="mine" and Mine.readFailed() then return end
            Cards.reflow(self.labelList,function() self:filterLabels() end)
        end

        function ModLabelDraftWindow:filterLabels(changed)
            local list,scope=self.labelList,self.listScope
            local width,font=math.max(0,list.width-36),UIFont.Small
            local mine=scope=="mine"
            local rows,selected=Browse.filter(self)
            if scope=="unknown" then return self:drawUnknown(rows,width,font,selected) end
            if self.preferencesOnly then
                if changed then Labels.changed(self) end
                rows=Labels.page(self,rows)
                if self.labelBatch then width=width-math.floor(list.itemheight*.65) end
            end
            for _, row in ipairs(rows) do
                local name = Registry.singleLine(row.textCn)
                local en = Registry.singleLine(row.textEn)
                if en ~= "" and en ~= name then
                    name = name ~= "" and (name .. "  /  " .. en) or en
                end
                if name == "" then name = row.key end
                if row.paused then name=tr("UI_CML_Personal_Paused").." "..name end
                if row.custom then name=tr("UI_CML_Personal_Tag").." "..name end
                row.labelHidden=Visibility.hidden(row.scope,row.id,row.key)
                if row.labelHidden then
                    name=tr("UI_CML_Draft_HiddenTag").." "..name
                end
                if (not row.labelHidden or self.preferencesOnly) and Visibility.get(row.scope,row.id,row.key) then
                    name=tr("UI_CML_Draft_AlwaysTag").." "..name
                end
                local detail = "(" .. row.x .. ", " .. row.y .. ")    " .. Templates.name(row.type) .. "  x" ..
                    formatNumberCompact(row.scale) .. "    " .. Registry.singleLine(row.source)
                local caption = fitListLine(font, name, width)
                row.detail = fitListLine(font, detail, width)
                local tooltip
                if caption ~= name or row.detail ~= detail then tooltip=Layout.itemHint(name,detail,math.min(self.width-48,500)) end
                list:addItem(caption, row, tooltip)
            end
            if #rows == 0 then
                local empty=self.queries[scope] and self.queries[scope]~="" and "UI_CML_Draft_NoMatch"
                    or (mine and "UI_CML_Personal_Empty" or "UI_CML_Draft_Empty")
                list:addItem(tr(empty),{})
            end
            self.jumpBtn:setEnable(#rows > 0)
            self.editBtn:setEnable(#rows > 0)
            self.removeBtn:setEnable(#rows > 0)
            actionTitle(self.removeBtn,tr(scope=="vanilla" and "UI_CML_Draft_Revert" or "UI_CML_Draft_Remove"))
            Browse.restore(self,selected)
            self:refreshPin()
        end

        function ModLabelDraftWindow:reviewRemoval()
            if self.removal or not self.browsing then return end
            local list=self.labelList
            local item=list.items[list.selected]
            local row=item and item.item
            if not row or not row.key then return end
            local native=row.scope=="vanilla"
            if native and (not Engine.vanillaSites[row.id] or not Engine.vanillaSites[row.id].override) then
                self.title=tr("UI_CML_Remove_Original")
                return
            end
            local plan=Removal.plan(row,DebugTool.escapeJsonString,readLabelName)
            if not plan then self.title=tr("UI_CML_Remove_Stale"); return end
            self.removal=plan
            Browse.listMode(self,false)
            self.pinBtn:setVisible(false)
            if self.sourceCombo then self.sourceCombo:setVisible(false) end
            self.title=tr(native and "UI_CML_Remove_Native" or "UI_CML_Remove_Review")
            self.jumpBtn:setVisible(false)
            self.editBtn:setVisible(false)
            self.removeBtn:setVisible(false)
            actionTitle(self.confirmRemovalBtn,tr(native and "UI_CML_Remove_Restore" or "UI_CML_Remove_Confirm"))
            self.confirmRemovalBtn:setVisible(true)
            list:clear()
            if list.setYScroll then list:setYScroll(0) end
            local function line(a,b)
                local w=list.width-36
                list:addItem(fitListLine(UIFont.Small,a,w),{detail=fitListLine(UIFont.Small,b,w)},a.." <LINE> "..b)
            end
            line(Registry.singleLine(row.textCn).." / "..Registry.singleLine(row.textEn),
                row.id.."  ("..row.x..", "..row.y..")")
            line(tr("UI_CML_Remove_Queue"),tr("UI_CML_Remove_Watcher"))
            line(row.key,tr(native and "UI_CML_Remove_KeepOriginal" or "UI_CML_Remove_One"))
            line(tr("UI_CML_Remove_Shared",plan.names,plan.shared),tr("UI_CML_Remove_Untouched"))
            if plan.last then line(tr("UI_CML_Remove_Last"),tr("UI_CML_Remove_KeepGroup")) end
            list.selected=1
        end

        function ModLabelDraftWindow:confirmRemoval()
            local plan=self.removal
            if not plan or not self.browsing then return end
            self.removal=nil
            local ok,why=Removal.confirm(plan,DebugTool.escapeJsonString,readLabelName,persistDraft,self.mapUI)
            local row=plan.row
            if ok and self.boundRow and self.boundRow.scope==row.scope and self.boundRow.id==row.id and self.boundRow.key==row.key then
                -- Discard only the removed target's form. It must not resubmit
                -- the old draft by accident on returning from the list.
                if row.scope=="vanilla" then
                    local found=false
                    for _,native in ipairs(DebugTool.listMapLabels("vanilla",row.x,row.y)) do
                        if native.id==row.id then self:loadRow(native); found=true; break end
                    end
                    if not found then self:setBinding(nil); self:writeBox(self.keyBox,"") end
                elseif #self.candidates>0 then self:onNewLabel()
                else
                    self:setBinding(nil)
                    self:writeBox(self.keyBox,"")
                    self:writeBox(self.textCnBox,"")
                    self:writeBox(self.textEnBox,"")
                end
            end
            Sources.refresh(self)
            self:showList(row.scope)
            self.title=why:sub(1,7)=="UI_CML_" and tr(why) or tostring(why)
        end

        function ModLabelDraftWindow:openPersonalTarget(scope,id,key)
            if not self.preferencesOnly or not self.browsing or self.mapUI._cmlDraftWindow~=self then return false end
            local target=Editor.resolve(scope,id,key)
            if not target then return false end
            self.queries[scope],self.labelFilters,self.labelBatch,self.sourceFilter="",{},false,nil
            self:showList(scope)
            for i,entry in ipairs(self.labelList.items) do
                local row=entry.item
                if row.scope==scope and row.id==target.id and row.key==target.key then
                    self.labelList.selected=i
                    if self.labelList.ensureVisible then self.labelList:ensureVisible(i) end
                    Editor.open(self)
                    return not self.browsing and self.boundRow==row
                end
            end
            return false
        end
        function ModLabelDraftWindow:editSelected()
            Cards.restore(self)
            local item = self.labelList.items[self.labelList.selected]
            local row=item and item.item
            if not row or not (row.key or row.dir) or self.preferencesOnly then return end
            local target="edit:"..self.listScope.."|"..(row.id or row.modId or "").."|"..(row.key or row.dir)
            if not Sources.maySwitch(self,target) then
                self.title=self.statusMsg
                return
            end
            if self.listScope=="unknown" and row.dir then return self:fillUnknown(row) end
            if row.key then
                self:showForm()
                self:loadRow(row)
            end
        end

        function ModLabelDraftWindow:neighbor(dir)
            local i=self.labelList.selected+dir
            while self.labelList.items[i] do
                local row=self.labelList.items[i].item
                if not row.paused and (row.key or row.dir) and isFinite(row.x) and isFinite(row.y) then return i end
                i=i+dir
            end
        end
        function ModLabelDraftWindow:jumpToSelected()
            if not self.browsing or self.templatePage or self.removal or self.resetAction or self.listScope=="audit" then return end
            local item = self.labelList.items[self.labelList.selected]
            local row = item and item.item
            if not row or row.paused or not (row.key or row.dir) or not isFinite(row.x) or not isFinite(row.y) then return end
            Cards.restore(self)
            if row.dir and row.scope~="mine" and not AuthorMaps.current(self.mapUI,row) then self.title=tr("UI_CML_Draft_Stale"); return end
            local zoom = math.max((row.minZoom or 0) + 0.25, math.min(13.5, (row.maxZoom or 24) - 0.25))
            local ok,result=pcall(function() return self.mapUI.mapAPI:transitionTo(row.x,row.y,zoom) end)
            if not ok or result==false then self.title=tr("UI_CML_Draft_JumpFail");return end
            Workbench.dismissInputs(self)
            local list=self.labelList
            Cards.fold(self,self.mapUI,list.selected.." / "..#list.items.."   "..item.text,function(dir)
                local i=self:neighbor(dir)
                if not i then return end
                list.selected=i
                if list.ensureVisible then list:ensureVisible(i) end
                self:jumpToSelected()
            end,self:neighbor(-1)~=nil,self:neighbor(1)~=nil)
            self.resultStrip.anchor=row
        end
        function ModLabelDraftWindow:drawLocator()
            local strip=self.resultStrip
            if not strip or not self.browsing or not self:isVisible() then return end
            local list=self.labelList
            local selected=list.items[list.selected]
            local a=strip.anchor
            if a and selected and selected.item==a and not a.paused then Cards.drawPoint(self.mapUI,a) end
        end

        function ModLabelDraftWindow:uncollapse()
            if ISCollapsableWindow.uncollapse then ISCollapsableWindow.uncollapse(self) end
            if self.isCollapsed then return end
            Workbench.syncCollapse(self)
        end

        function ModLabelDraftWindow:createChildren()
            ISCollapsableWindow.createChildren(self)
            local fontS = UIFont and UIFont.Small
            local fontH = getCoreFontHeight(fontS)
            local density=Theme.density()
            local pad = math.max(16,density.padMd)
            local rowH = math.max(density.controlHeight, fontH + 10)
            local rowGap = rowH + 8
            local btnH = math.max(28,rowH)
            local innerW = self.width - pad * 2
            self.layoutPad=pad
            self.stacked=innerW<math.max(620,fontH*28)
            self.safetyY=self:titleBarHeight()+6
            self.safetyLines=Layout.wrapTextLines(fontS,tr(self.preferencesOnly and "UI_CML_Personal_Safety" or "UI_CML_Draft_Safety"),innerW,2)
            local navY=self.safetyY+#self.safetyLines*(fontH+3)+5
            self.contentTop=navY

            if self.preferencesOnly then
                self:createLabelList(pad,navY,innerW,btnH,fontH)
                Personal.reload()
                Mine.reload()
                Editor.create(self,pad,btnH,fontH,fitListLine,measureCoreTextW)
                self:showList("mod")
                return
            end

            local formTopY=navY+btnH+10
            local footerTopY=self.height-pad-btnH-fontH-20
            local formViewH=math.max(96,footerTopY-formTopY-4)
            local scrollReserveW=18
            self.sections={}
            Workbench.actions(self,pad,innerW,btnH,navY,fitListLine,measureCoreTextW)

            self.layoutPad = pad
            self.layoutRowH = rowH
            self.dividerY = footerTopY
            self.statusY = footerTopY + 5

            local formParent = self
            local y = formTopY + 6
            if ISPanel and type(ISPanel.new) == "function" then
                local fp=ThemeControls.viewport(self,0,formTopY,self.width,formViewH)
                fp.beforeScroll=function() self:closeOwnedCombo() end
                fp.paintContent=function(panel) Workbench.drawForm(self,panel) end
                self.formScrollPanel = fp
                formParent = fp
                y = 6
            end

            local maxLblW = 0
            for i = 1, #FIELD_DEFS do
                local w = measureCoreTextW(fontS, tr(FIELD_DEFS[i].labelKey))
                if w > maxLblW then maxLblW = w end
            end
            local contentW = self.width - pad * 2 - scrollReserveW
            local labelW = math.min(math.ceil(maxLblW) + 18, math.floor(contentW * 0.44))
            local captionH=self.stacked and fontH+4 or 0
            if self.stacked then labelW=0 end
            local fieldX = pad + labelW
            local fieldW = math.max(150, contentW - labelW)
            self.layoutLabelW = labelW

            y=Workbench.section(self,"GroupMap",y,fontH)
            y=y+captionH
            self.rowY.mod = y
            if ISComboBox and type(ISComboBox.new) == "function" then
                local searchY=y
                y=y+rowGap
                local combo = ISComboBox:new(fieldX, y, fieldW, rowH, self, self.onModComboChanged)
                combo:initialise()
                formParent:addChild(combo)
                self.modCombo=combo
                Browse.attachMods(self,formParent,fieldX,searchY,fieldW,rowH)
            else
                self.modCycleBtn = Layout.newButton(fieldX, y, fieldW, rowH, tr("UI_CML_Draft_NoActiveMods"), self, self.onCycleMod)
                self.modCycleBtn:initialise()
                formParent:addChild(self.modCycleBtn)
            end
            y = y + rowGap

            if self.modCombo then
                y=y+captionH
                self.rowY.sourceLabel=y
                self.labelCombo=ISComboBox:new(fieldX,y,fieldW,rowH,self,Sources.choose)
                self.labelCombo:initialise()
                formParent:addChild(self.labelCombo)
                Sources.refresh(self)
                y=y+rowGap
            end
            y=Workbench.section(self,"GroupLabel",y+2,fontH)
            y=y+captionH
            self.rowY.typeScale = y
            local guide=tr("UI_CML_Template_Guide")
            local helpW=math.ceil(measureCoreTextW(fontS,guide))+24
            local minTplW=100
            for _,id in ipairs(Templates.order) do
                minTplW=math.max(minTplW,math.ceil(measureCoreTextW(fontS,Templates.name(id)))+36)
            end
            local wrapGuide=fieldW<minTplW+helpW+92
            local remaining=fieldW-(wrapGuide and 8 or helpW+16)
            local scaleW=math.max(76,math.min(remaining-minTplW,math.floor(remaining*0.29)))
            local tplW=remaining-scaleW
            local scaleX=fieldX+tplW+8
            if ISComboBox and type(ISComboBox.new)=="function" then
                local combo=ISComboBox:new(fieldX,y,tplW,rowH,self,function(win,box)
                    win:chooseTemplate(box.selected)
                end)
                combo:initialise()
                for _,id in ipairs(Templates.order) do combo:addOption(Templates.name(id)) end
                combo:setSelected(1)
                self.tplCombo=combo
                formParent:addChild(combo)
            else
                self.tplBtn=Layout.newButton(fieldX,y,tplW,rowH,Templates.name("Town"),self,self.onCycleTemplate)
                self.tplBtn:initialise()
                formParent:addChild(self.tplBtn)
            end
            local guideX=wrapGuide and fieldX or scaleX+scaleW+8
            local guideY=wrapGuide and y+rowGap or y
            local guideWidth=wrapGuide and fieldW or helpW
            self.guideBtn=Layout.newButton(guideX,guideY,guideWidth,rowH,fitListLine(fontS,guide,guideWidth-16),self,Templates.open)
            self.guideBtn:initialise()
            self.guideBtn:setTooltip(guide)
            formParent:addChild(self.guideBtn)
            local defTpl = Registry.resolveTemplate(DebugTool.TEMPLATE_ORDER[self.tplIdx])
            self.scaleBox = self:attachBox(formParent, scaleX, y, scaleW, rowH, formatNumberCompact(defTpl and defTpl.scale or 3.5))
            y = y + (wrapGuide and 2 or 1)*rowGap

            y=y+captionH
            self.rowY.textCn = y
            self.textCnBox = self:attachBox(formParent, fieldX, y, fieldW, rowH, "")
            y = y + rowGap

            y=y+captionH
            self.rowY.textEn = y
            self.textEnBox = self:attachBox(formParent, fieldX, y, fieldW, rowH, "")
            y = y + rowGap

            y=y+captionH
            self.rowY.coords = y
            local pickTitle=tr("UI_CML_AStyle_Pick")
            local pickW=math.ceil(measureCoreTextW(fontS,pickTitle))+24
            local ownRow=fieldW-pickW-16<math.max(160,fontH*8)
            local coordsW=ownRow and fieldW or fieldW-pickW-8
            local halfW = math.floor((coordsW - 8) / 2)
            self.xBox = self:attachBox(formParent, fieldX, y, halfW, rowH, tostring(self.initX))
            self.yBox = self:attachBox(formParent, fieldX + halfW + 8, y, coordsW - halfW - 8, rowH, tostring(self.initY))
            if ownRow then y=y+rowGap;pickW=fieldW end
            self.pickBtn=Layout.newButton(fieldX+fieldW-pickW,y,pickW,rowH,fitListLine(fontS,pickTitle,pickW-16),self,
                function(win) Picker.pick(win,fontH,fitListLine,measureCoreTextW) end)
            self.pickBtn:initialise()
            self.pickBtn:setTooltip(pickTitle)
            formParent:addChild(self.pickBtn)
            y = y + rowGap + 8

            self.idsY=y
            self.basicHeight=y+rowH+8
            y=y+rowGap
            y=y+captionH
            self.rowY.logicalId = y
            self.logicalIdBox = self:attachBox(formParent, fieldX, y, fieldW, rowH, "new_map_mod")
            y = y + rowGap

            y=y+captionH
            self.rowY.modId = y
            self.modIdBox = self:attachBox(formParent, fieldX, y, fieldW, rowH, "")
            y = y + rowGap

            y=y+captionH
            self.rowY.workshopId = y
            self.workshopIdBox = self:attachBox(formParent, fieldX, y, fieldW, rowH, "")
            y = y + rowGap

            y=y+captionH
            self.rowY.key = y
            self.keyBox = self:attachBox(formParent, fieldX, y, fieldW, rowH, "MapLabel_NewLocation")
            y = y + rowGap

            self.detailsHeight=y
            if self.formScrollPanel then
                self.formContentActualH = y
                self.formScrollPanel:contentHeight(y)
            end

            Workbench.attach(self,formParent,FIELD_DEFS,pad,contentW,rowH,fontH,fitListLine)
            if self.formScrollPanel and ISScrollingListBox then
                self:createLabelList(pad, navY, innerW, btnH, fontH)
                Templates.attach(self,pad,navY,innerW,btnH)
                for _,btn in ipairs(self.guideButtons) do
                    if btn~=self.guideChart then Workbench.paint(btn,btn==self.guideUse and "primary" or "light") end
                end
            else
                self.guideBtn:setEnable(false)
                self.listBtn:setEnable(false)
            end
            if self.selectedCandIdx then
                self:applyCandidate(self.selectedCandIdx)
                if self.modCycleBtn then
                    local c = self.candidates[self.selectedCandIdx]
                    self.modCycleBtn:setTitle((c.isCataloged and "" or tr("UI_CML_Draft_Unlisted").." ") .. tostring(c.name))
                end
            end
            if not self.sourceBaseline then Sources.remember(self) end
        end

        function ModLabelDraftWindow:onModComboChanged(combo)
            if not combo or #self.candidates == 0 then return end
            local pos=(type(combo.getSelected)=="function" and combo:getSelected()) or combo.selected
            local idx=self.modRows and self.modRows[pos]
            if not idx then Browse.syncCandidate(self);return end
            if idx >= 1 and idx <= #self.candidates and idx~=self.selectedCandIdx then
                if not Sources.maySwitch(self,"mod:"..idx) then
                    Browse.syncCandidate(self)
                    return
                end
                self:applyCandidate(idx)
            end
        end

        function ModLabelDraftWindow:onCycleMod()
            if #self.candidates == 0 then return end
            local idx = ((self.selectedCandIdx or 0) % #self.candidates) + 1
            if not Sources.maySwitch(self,"mod:"..idx) then return end
            self:applyCandidate(idx)
            if self.modCycleBtn then
                local c = self.candidates[idx]
                self.modCycleBtn:setTitle((c.isCataloged and "" or tr("UI_CML_Draft_Unlisted").." ") .. tostring(c.name))
            end
        end

        function ModLabelDraftWindow:setTemplate(id)
            self.tplIdx=nil
            self.templateId=id
            for i,name in ipairs(Templates.order) do
                if name==id then self.tplIdx=i end
            end
            if self.tplCombo then
                self.tplCombo.noSelectionText=Templates.name(id)
                self.tplCombo:setSelected(self.tplIdx or 0)
            else
                self.tplBtn:setTitle(Templates.name(id))
            end
        end

        function ModLabelDraftWindow:chooseTemplate(idx)
            local id=Templates.order[idx]
            if not id or self.tplIdx==idx or (self.boundRow and self.boundRow.scope=="vanilla") then return end
            local t=Registry.resolveTemplate(id)
            if not t then return end
            local p=self.stylePatch or {}
            local raw=self.boundRow and self.boundRow.rawLabel or {}
            local lo,hi=p.minZoom or raw.minZoom,p.maxZoom or raw.maxZoom
            self:setTemplate(id)
            self:writeBox(self.scaleBox,formatNumberCompact(t.scale))
            if lo or hi then
                lo,hi=lo or t.minZoom,hi or t.maxZoom
                if not Templates.valid(id,lo,hi) then
                    lo,hi=Templates.bounds(id)
                    self.statusMsg,self.statusIsError=tr("UI_CML_Template_Reset"),false
                end
                p.minZoom,p.maxZoom=lo,hi
                self.stylePatch=p
            end
        end

        function ModLabelDraftWindow:onCycleTemplate()
            self:chooseTemplate((self.tplIdx or 0)%#Templates.order+1)
        end

        function ModLabelDraftWindow:collectDraftTable()
            local cand = self.selectedCandIdx and self.candidates and self.candidates[self.selectedCandIdx] or nil
            return {
                scope = self.boundRow and self.boundRow.scope or "mod",
                createNew = self.boundRow == nil,
                id = self:readBox(self.logicalIdBox),
                modId = self:readBox(self.modIdBox),
                workshopId = self:readBox(self.workshopIdBox),
                key = self:readBox(self.keyBox),
                type = self.templateId or DebugTool.TEMPLATE_ORDER[self.tplIdx] or "Town",
                scale = self:readBox(self.scaleBox),
                style = self.stylePatch,
                boundLabel = self.boundRow and self.boundRow.rawLabel,
                textCn = self:readBox(self.textCnBox),
                textEn = self:readBox(self.textEnBox),
                modNameEn = (cand and cand.name) or self:readBox(self.textEnBox),
                modNameCn = self:readBox(self.textCnBox),
                x = self:readBox(self.xBox),
                y = self:readBox(self.yBox),
            }
        end

        function ModLabelDraftWindow:onStyle()
            if not self:checkMapOrigin() then return end
            local rec,err=DebugTool.validateDraftInput(self:collectDraftTable(),true)
            if rec then
                local ok
                ok,err=AuthorStyle.open(self,rec,getCoreFontHeight(UIFont.Small),fitListLine)
                if ok then return end
            end
            self.statusMsg,self.statusIsError=err,true
        end

        function ModLabelDraftWindow:checkMapOrigin()
            if self.mapOrigin then
                local id=trimStr(self:readBox(self.logicalIdBox))
                if not AuthorMaps.current(self.mapUI,self.mapOrigin) or Registry.modsById[id]
                    or Registry.trimLeadingSlash(trimStr(self:readBox(self.modIdBox)))~=self.mapOrigin.modId then
                    self.statusMsg,self.statusIsError=tr("UI_CML_Draft_Stale"),true
                    return false
                end
            end
            return true
        end

        function ModLabelDraftWindow:onBatch()
            if self.preferencesOnly or self.browsing then return end
            local pending=self.batchPreview
            self.batchPreview=nil
            local prior=pending and pending.message==self.statusMsg and pending.raw
            local plan,status=require("CML_AuthorExchange").step(prior)
            local key="UI_CML_Draft_Batch"..status
            if status=="Confirm" then
                self.statusMsg=tr(key,tostring(plan.count),tostring(plan.removed))
                self.batchPreview={raw=plan.raw,message=self.statusMsg}
            elseif plan then
                self.statusMsg=tr(key,tostring(plan.count),plan.base..".json")
            else self.statusMsg=tr(key) end
            self.statusIsError=not plan and status~="Empty"
            self.batchBtn:setTooltip(self.statusMsg)
        end

        function ModLabelDraftWindow:checkLabelKey()
            if self.boundRow or not placeholderKey(self:readBox(self.keyBox)) then return true end
            Workbench.details(self,true,false)
            if self.keyBox.focus then self.keyBox:focus() end
            self.statusMsg,self.statusIsError=tr("UI_CML_Draft_ReplacePlaceholder"),true
            return false
        end

        function ModLabelDraftWindow:onSaveDraft()
            self.batchPreview=nil
            if not self:checkLabelKey() or not self:checkMapOrigin() then return end
            local draft=self:collectDraftTable()
            local check=DebugTool.validateDraftInput(draft)
            local previous=self.confirmOutside
            self.confirmOutside=nil
            if check then
                local issue,revision=Sources.check(self,check)
                if issue=="WrongId" then
                    self.statusMsg,self.statusIsError=tr("UI_CML_Draft_WrongId"),true
                    return
                elseif issue=="WrongMap" then
                    local token=revision.."|"..encodeDraftSingleLine(check)
                    if previous~=token then
                        self.confirmOutside=token
                        local xy="("..check.label.x..", "..check.label.y..")"
                        self.statusMsg,self.statusIsError=tr("UI_CML_Draft_WrongMap",xy),true
                        return
                    end
                end
            end
            local ok, err, rec, synced = DebugTool.saveModLabelDraft(draft, self.mapUI)
            if ok then
                if not self.boundRow and rec.scope == "mod" then
                    self:setBinding({ scope = "mod", id = rec.id, key = rec.label.key })
                    if self.selectedCandIdx then
                        local cand = self.candidates[self.selectedCandIdx]
                        Browse.cataloged(self,cand,rec.id)
                    end
                end
                -- Rebind the exact new registry entry after a write, without
                -- resetting the rest of the form or reusing a stale sample.
                for _,row in ipairs(DebugTool.listMapLabels(rec.scope,rec.label.x,rec.label.y,rec.id)) do
                    if row.id==rec.id and row.key==rec.label.key then self.boundRow=row; self.stylePatch={}; break end
                end
                Sources.refresh(self)
                Sources.remember(self)
                local switch = rec.scope == "vanilla" and "enableVanillaRewrite"
                    or (rec.scope == "extra" and "enableVanillaExtra" or "enableModLabels")
                local hidden = not Options.get("masterSwitch") or not Options.get(switch)
                    or (rec.scope ~= "vanilla" and not Options.isCategoryEnabled(Registry.buildLabelProps(rec.label).category))
                self.statusMsg = tr(synced == false and "UI_CML_Draft_SyncFailed"
                    or (hidden and "UI_CML_Draft_Enable" or "UI_CML_Draft_SavedOk"))
                self.statusIsError = synced == false
            else
                self.statusMsg = tostring(err)
                self.statusIsError = true
            end
        end

        function ModLabelDraftWindow:onCopyEntry()
            if not self:checkLabelKey() or not self:checkMapOrigin() then return end
            local rec, err = DebugTool.validateDraftInput(self:collectDraftTable())
            if not rec then
                self.statusMsg = tostring(err)
                self.statusIsError = true
                return
            end
            -- Clipboard entries are standalone. Queue writes stay sparse.
            local raw=self.boundRow and self.boundRow.rawLabel
            if raw then
                for _,k in ipairs(AuthorStyle.fields) do
                    if rec.label[k]==nil then rec.label[k]=raw[k] end
                end
            end
            local lo,hi=Templates.bounds(rec.label.type)
            if not Templates.valid(rec.label.type,rec.label.minZoom or lo,rec.label.maxZoom or hi) then
                self.statusMsg,self.statusIsError=tr("UI_CML_AStyle_Outside"),true
                return
            end
            copyToClipboard(DebugTool.formatModEntryJson(rec))
            self.statusMsg = tr("UI_CML_Draft_CopiedOk")
            self.statusIsError = false
        end

        function ModLabelDraftWindow:render()
            ISCollapsableWindow.render(self)
            if self.resultStrip then return end
            local fontS = UIFont and UIFont.Small
            local fontH = getCoreFontHeight(fontS)
            local pad = self.layoutPad or 16
            local rowH = self.layoutRowH or math.max(26, fontH + 10)
            local offY = math.max(0, math.floor((rowH - fontH) / 2))

            local c=Theme.current().colors
            if not self.isCollapsed then
                for i,line in ipairs(self.safetyLines) do
                    Workbench.text(self,line,pad,self.safetyY+(i-1)*(fontH+3),c.fgSecondary)
                end
            end
            if not self.formScrollPanel and not self.preferencesOnly then
                for i = 1, #FIELD_DEFS do
                    local d = FIELD_DEFS[i]
                    local ry = self.rowY[d.key]
                    if ry and (self.idsOpen or ry<self.idsY) then
                        Workbench.text(self,tr(d.labelKey),pad,ry+(self.stacked and -fontH-4 or offY),c.fgSecondary)
                    end
                end
            end

            if self.waitingForMaps and self.browsing and not self.resetAction and CML.MapIndex.ensure() then
                self:showList("mine",true)
            end
            if self.browsing and not self.templatePage and not self.removal and self.pinBtn:isVisible()
                and self.pinSelection~=self.labelList.selected then self:refreshPin() end
            if self.templatePage and not self.isCollapsed then Templates.draw(self,fontS,fontH,fitListLine,measureCoreTextW) end
            if self.browsing or self.isCollapsed then return end
            if Theme.isClassic() and self.dividerY and self.drawRect then
                Workbench.rect(self,pad,self.dividerY,self.width-pad*2,1,c.borderStrong)
            end

            if self.statusMsg and self.statusMsg ~= "" then
                local ink=self.statusIsError and c.danger or c.fgPrimary
                Layout.footer(self,self.statusMsg,pad,self.statusY or (self.height-64),self.width-pad*2,fontH+6,1,ink.r,ink.g,ink.b)
            end
        end

        function ModLabelDraftWindow:close()
            Cards.dispose(self)
            Workbench.dismissInputs(self)
            if self.mapUI and self.mapUI._cmlAuthorStyle then self.mapUI._cmlAuthorStyle:finish(false,true) end
            for _, box in ipairs(self.textBoxes or {}) do
                if box and type(box.unfocus) == "function" then
                    pcall(function() box:unfocus() end)
                end
            end
            self:closeOwnedCombo()
            self:setVisible(false)
            if self.removeFromUIManager then
                self:removeFromUIManager()
            end
            if self.mapUI and self.mapUI._cmlDraftWindow == self then
                self.mapUI._cmlDraftWindow = nil
            end
        end

        return ModLabelDraftWindow
    end

    return buildDraftWindowClass
end

return Window
