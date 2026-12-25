local uiText=require("CML_GlyphFallback").translate
local Layout=require("CML_TextLayout")
-- On-demand point inspection. No retained Java objects or per-frame searches.
local Map = require("CML_MapIndex")
local Engine = require("CML_Engine")
local Registry = require("CML_Registry")
local Diagnostics = require("CML_Diagnostics")
local Names = require("CML_MapNames")
local Options = require("CML_Options")
local Cards=require("CML_ResultCards")
local Controls=require("CML_ThemeControls")
local Theme=require("CML_Theme")
local Coverage = {}

local function tr(key,...)
    return uiText("UI_CML_Coverage_" .. key,...)
end

local function point(x,y)
    return string.format("%.2f, %.2f",x,y)
end

local function closer(a,b)
    if a.distance ~= b.distance then return a.distance < b.distance end
    if a.source ~= b.source then return a.source < b.source end
    if a.name ~= b.name then return a.name < b.name end
    if a.x ~= b.x then return a.x < b.x end
    return a.y < b.y
end

function Coverage.inspect(x,y)
    if CustomMapLabels.prepareCoverage then CustomMapLabels.prepareCoverage(false) end
    local report = Map.describePoint(x,y)
    report.labels, report.hidden = {}, 0
    report.pendingSync = Engine.isDirty()
    report.filterOff = Options.get("hideCovered") ~= true
    if report.reason == "Pending" then return report end
    local function add(ax,ay,ids,name,source,nativeReason,nativeOwner)
        if math.floor(ax/300) ~= report.cx or math.floor(ay/300) ~= report.cy then return end
        local hidden, reason, owner
        if nativeReason then
            hidden, reason, owner = true, nativeReason, nativeOwner
        else
            hidden, reason, owner = Map.decision(ax,ay,ids)
        end
        if hidden then report.hidden = report.hidden + 1 end
        report.labels[#report.labels+1] = {
            x=ax, y=ay, distance=(ax-x)^2+(ay-y)^2, name=Registry.singleLine(name),
            source=source or tr("Native"), hidden=hidden, reason=reason, owner=owner
        }
    end
    local ok,warning = pcall(Engine.visitCoverageLabels,add)
    if ok then report.warning=warning else report.warning="Partial" end
    table.sort(report.labels,closer)
    return report
end

local function decision(hidden,reason,owner)
    local status = tr(hidden and "Suppressed" or "Pass")
    return status .. "  /  " .. tr(reason) .. (owner and "  /  " .. owner or "")
end

-- nil exports the full snapshot. The two UI modes share the same facts,
-- including the point policy and the independent, all-reasons cell count.
function Coverage.rows(report,expanded)
    local rows = {}
    local function row(title,detail,style,anchor,toggle)
        rows[#rows+1] = {title=Registry.singleLine(title), detail=Registry.singleLine(detail),
            style=style,anchor=anchor,toggle=toggle}
    end
    local here={x=report.x,y=report.y}
    local captions,names={},{}
    local issue=report.warning or (report.pendingSync and "NotReady") or report.areaIssue
    if report.reason=="Pending" or report.reason=="Unknown" then issue=report.reason end
    if report.paused and #report.paused>0 then issue=issue or "AreaPaused" end
    for _,m in ipairs(report.maps) do
        names[m.dir]=Names.directory(m.dir,m.id,m.status=="Ambiguous")
        captions[m.dir]=Names.caption(names[m.dir],m.dir)
        if m.status=="UnknownDir" or m.status=="Ambiguous" or m.status=="MissingLots" then
            issue=issue or m.status
        end
    end
    local unknown=report.reason=="Pending" or report.reason=="Unknown"
    local title=unknown and tr("PointUnknown") or report.owner and
        (tr("PointMap").."  /  "..(names[report.owner] or report.owner)) or tr("PointClear")
    local policy=tr(report.vanillaHidden and "PointHide" or "PointKeep")
    if unknown or report.reason=="NoBase" then policy=tr(report.reason)
    elseif report.warning=="MasterOff" then policy=tr("MasterOff")
    elseif report.filterOff then policy=tr("Disabled") end
    row(title,policy,unknown and "warn" or "winner",here)
    if issue then
        row(tr("CellUnavailable"),tr(issue),"warn")
    else
        local note=#report.labels==0 and "CellEmpty" or report.hidden==0 and "CellZero" or "CellScope"
        row(tr("CellCount",tostring(report.hidden),tostring(#report.labels)),tr(note),"header")
    end
    if expanded~=nil then
        row((expanded and "[-]  " or "[+]  ")..tr(expanded and "HideDetails" or "ShowDetails"),
            #report.labels>0 and tr("Focus") or "","toggle",nil,true)
    end
    if expanded==false then
        for _,mark in ipairs(report.labels) do
            row(tr(mark.hidden and "Suppressed" or "Pass").."  /  "..mark.name,"",
                mark.hidden and "warn" or nil,mark)
        end
        return rows
    end
    row(tr("Here") .. "  " .. point(report.x,report.y),
        tr("Cell") .. "  " .. report.cx .. "," .. report.cy .. "    |    " ..
        tr("Lot") .. "  " .. report.lx .. "," .. report.ly, "header", here)
    if report.reason == "Pending" then return rows end
    if report.warning then row(tr(report.warning),"","warn") end
    if report.areaIssue then row(tr(report.areaIssue),tr("AreaSessionOnly"),"warn") end
    for _,dir in ipairs(report.paused or {}) do
        row(tr("AreaPaused") .. "  /  " .. dir,tr("AreaReview"),"warn")
    end
    if report.areaSource then
        local title=tr(report.areaSource)
        if report.areaPriority then
            title=title.." / "..tr(report.areaPriority=="last" and "LastWins" or "KeepWins")
        end
        row(title,captions[report.areaDir] or report.areaDir,"header")
    end
    if report.pendingSync then row(tr("NotReady"),"","warn") end
    row(tr("Policy"),report.filterOff and tr("Disabled") or decision(report.vanillaHidden,report.reason,captions[report.filterDir] or report.filterDir),
        report.vanillaHidden and "warn" or "header")
    for _, m in ipairs(report.maps) do
        local id = m.id or ""
        if m.workshopId then id = id .. "  /  " .. m.workshopId end
        local style = m.status=="Winner" and "winner" or nil
        if m.status=="UnknownDir" or m.status=="Ambiguous" or m.status=="MissingLots" then style="warn" end
        local caption=captions[m.dir]
        row(tr("Priority") .. " #" .. m.rank .. "    " .. caption,
            tr(m.status) .. (id~="" and "    " .. id or ""),style)
    end
    if #report.labels>0 then row(tr("Labels"),tr("Focus"),"header") end
    for _, mark in ipairs(report.labels) do
        row((mark.hidden and "[-] " or "[+] ") .. mark.name .. "  (" .. point(mark.x,mark.y) .. ")",
            decision(mark.hidden,mark.reason,captions[mark.owner] or mark.owner) .. "    " .. mark.source,
            mark.hidden and "warn" or nil,mark)
    end
    return rows
end

function Coverage.text(rows)
    local lines = {}
    for _, row in ipairs(rows) do
        lines[#lines+1] = row.title .. "  |  " .. row.detail
    end
    return table.concat(lines,"\n")
end

local Window
local function windowClass()
    if Window then return Window end
    if not ISCollapsableWindow then pcall(require,"ISUI/ISCollapsableWindow") end
    if not ISButton then pcall(require,"ISUI/ISButton") end
    if not ISScrollingListBox then pcall(require,"ISUI/ISScrollingListBox") end
    if not ISCollapsableWindow or not ISButton or not ISScrollingListBox then return nil end
    Window = ISCollapsableWindow:derive("CML_CoverageWindow")

    function Window:close()
        if self.closed then return end
        self.closed=true
        if self.job then self.job:cancel();self.job=nil end
        Cards.dispose(self)
        self.focus,self.selectedRow=nil,nil
        if self.ui._cmlCoverage==self then self.ui._cmlCoverage=nil end
        self:setVisible(false)
        self:removeFromUIManager()
    end
    function Window:handleEscape()
        if self.resultStrip then Cards.restore(self) else self:close() end
        return true
    end

    function Window:showRows()
        Cards.restore(self)
        self.selectedRow=nil
        self.locateBtn:setEnable(false)
        if self.report then self.rows=Diagnostics.page(self.report,self.group,self.page)
        elseif self.snapshot then self.rows=Coverage.rows(self.snapshot,self.expanded)
        else self.rows={{title=uiText("UI_CML_Menu_PickInspectOnly"),detail=Cards.tr("ChoosePoint"),pick=true}} end
        Cards.dismiss(self.list)
        self.list:clear()
        -- B42 clear() keeps scroll animation and the previous scroll height.
        self.list.smoothScrollY,self.list.smoothScrollTargetY=nil,nil
        if self.list.setScrollHeight then self.list:setScrollHeight(0) end
        if self.list.setYScroll then self.list:setYScroll(0) end
        self.list.selected = 0
        self.copy:setTitle(self.fit(UIFont.Small,tr("Copy"),self.copy.width-16))
        self.copy:setEnable(self.report~=nil or self.snapshot~=nil)
        if self.areaButton then self.areaButton:setVisible(not self.report and self.snapshot~=nil) end
        self:layoutFooter()
        if self.areaButton and not self.report and self.focus and self.focus.x==self.wx and self.focus.y==self.wy then
            local target=Map.areaTarget(self.wx,self.wy)
            self.areaTarget=target
            self.areaButton:setEnable(target~=nil and not target.blocked)
            local label,raw = tr("AreaNone"),nil
            if target then
                local name=Names.directory(target.dir,target.id,target.ambiguous)
                if target.blocked or name~=target.dir then raw=target.dir end
                label = target.blocked and tr("AreaBlocked") or tr("AreaEdit") .. "  /  " .. name
            end
            self.areaButton:setTitle(self.fit(UIFont.Small,label,self.areaButton.width-20))
            self.areaButton:setTooltip(raw and Names.caption(label,raw) or label)
        end
        local overview=self.report and not self.group
        self.list.itemheight=2*self.fh+14
        for _, row in ipairs(self.rows) do
            local w = self.list.width - 38
            local title,detail=self.fit(UIFont.Small,row.title,w),self.fit(UIFont.Small,row.detail,w)
            local tooltip
            if title~=row.title or detail~=row.detail then tooltip=Layout.itemHint(row.title,row.detail,math.min(w,500)) end
            local lines=(overview or not self.report) and Layout.wrapTextLines(UIFont.Small,row.detail,w,3) or {detail}
            self.list:addItem(title,{detail=detail,lines=lines,style=row.style,anchor=row.anchor,
                group=row.group,home=row.home,page=row.page,toggle=row.toggle,pick=row.pick},tooltip)
            -- B42 uses item.height both for hit tests and smooth scrolling.
            self.list.items[#self.list.items].height=(1+#lines)*self.fh+14
        end
        Cards.listHeight(self.list,self.report and self.diagHeight or self.pointHeight)
    end

    function Window:layoutFooter()
        local h,g=math.max(self.fh+12,Theme.density().controlHeight),6
        local bottom=self.height-h-10
        local final={self.refreshBtn}
        if self.focus or not self.report then final[#final+1]=self.repick end
        if self.report then final[#final+1]=self.switch end
        final[#final+1]=self.pins
        final[#final+1]=self.copy;final[#final+1]=self.locateBtn
        self.switch:setVisible(self.report~=nil)
        self.pins:setVisible(true)
        Cards.row(self,final,bottom,h)
        Cards.caption(self.refreshBtn,tr("Refresh"))
        Cards.caption(self.repick,tr("Repick"))
        Cards.caption(self.copy,tr("Copy"))
        Cards.caption(self.locateBtn,Cards.tr("Locate"))
        Cards.caption(self.pins,tr("Pins"))
        Cards.caption(self.switch,self.switch.tooltip or tr("Overview"))
        local y=self.mapTop or self.list.y
        if self.areaButton then
            Cards.row(self,{self.areaButton},y,h)
            if self.snapshot and not self.report then y=y+h+g end
        end
        Cards.bounds(self.list,10,y,self.width-20,math.max(1,bottom-y-g))
        self.pointHeight,self.diagHeight=bottom-y-g,bottom-y-g
        self:mapMetrics()
    end
    function Window:mapMetrics()
        local r,s=self.report,self.snapshot
        local m=self.mapCards
        self.metrics=m
        if r then
            Cards.metric(m[1],"Checked",r.checked,"fgPrimary")
            Cards.metric(m[2],"Alerts",#(r.alerts or {}),"danger")
            Cards.metric(m[3],"ReviewDuplicates",#(r.Duplicates or {}),"warning")
            Cards.metric(m[4],"BoardCount",r.canvasCount,"accent")
        else
            local known=s and s.reason~="Pending" and s.reason~="Unknown"
            local cell=s and s.cx and s.cy and (s.cx..", "..s.cy)
            local policy=known and tr(s.vanillaHidden and "Suppressed" or "Pass")
            if known and s.reason=="NoBase" then policy=tr("NoBase")
            elseif known and s.warning=="MasterOff" then policy=tr("MasterOff")
            elseif known and s.filterOff then policy=tr("Disabled") end
            Cards.metric(m[1],"Cell",cell,"fgPrimary")
            Cards.metric(m[2],"Policy",policy or nil,"accent")
            local counts=known and not s.warning and not s.pendingSync and (s.hidden.." / "..#s.labels)
            Cards.metric(m[3],"HiddenCount",counts or nil,"warning")
            Cards.metric(m[4],"Directories",s and s.maps and #s.maps,"fgPrimary")
        end
    end
    function Window:layoutCards(rect,fh)
        local y=Cards.diagnosticLayout(self,rect,fh)
        self.mapTop=Cards.metricRow(self,self.mapCards,y)
        Cards.bounds(self.list,10,self.mapTop,self.width-20,math.max(1,self.height-self.mapTop-10))
        self:onCMLFontChanged()
    end

    function Window:onCMLFontChanged()
        if self.resultStrip or not self.rows then return end
        local selected,active=self.list.selected,self.selectedRow
        Cards.reflow(self.list,function()
            self:showRows()
            local item=self.list.items[selected]
            if item then
                self.list.selected=selected
                if active and item.item.anchor then
                    self.selectedRow=item.item
                    self.locateBtn:setEnable(true)
                end
            end
        end)
    end

    function Window:refresh()
        Cards.restore(self)
        self.page=1
        self.diagTab=self.report and "full" or "coverage"
        for id,b in pairs(self.diagTabs) do Controls.setSelected(b,self.diagTab==id) end
        self.title=Cards.tr("DiagnosticTitle")
        if self.report then
            -- Direct diagnostics bypasses the point inspector. Sync the
            -- current world's optional coverage rules before scanning.
            if CustomMapLabels.prepareCoverage then CustomMapLabels.prepareCoverage(false) end
            self.report=Diagnostics.inspect(self.ui.mapAPI,self.ui)
            if self.group and (not self.report[self.group] or #self.report[self.group]==0) then self.group=nil end
            local label=not self.focus and uiText("UI_CML_Menu_PickInspectOnly")
                or tr(self.focus.x==self.wx and self.focus.y==self.wy and "ReturnPoint" or "InspectPoint")
            self.switch:setTitle(self.fit(UIFont.Small,label,self.switch.width-16))
            self.switch:setTooltip(label)
        else
            self.hideMarker=nil
            self.focus,self.snapshot=nil,nil
            if self.wx and self.wy then
                self.focus={x=self.wx,y=self.wy}
                self.snapshot=Coverage.inspect(self.wx,self.wy)
            end
            self.expanded=self.expanded or false
            self.switch:setTitle(self.fit(UIFont.Small,tr("Overview"),self.switch.width-16))
            self.switch:setTooltip(tr("Overview"))
        end
        self.pins:setEnable(self.focus~=nil)
        self.repick:setVisible(self.focus~=nil or not self.report)
        self:showRows()
    end

    function Window:pickPoint()
        if not CustomMapLabels.DebugTool.pickCoverage(self.ui) then
            self.title=uiText("UI_CML_AStyle_Busy")
        end
    end

    function Window:switchView()
        Cards.restore(self)
        if self.report then
            if not self.focus then return self:pickPoint() end
            self.wx,self.wy=self.focus.x,self.focus.y
            self.report,self.group=nil,nil
            self.title=tr("Title")
        else
            self.report={}
            self.title=tr("Overview")
        end
        self:refresh()
    end

    function Window:choose(item)
        if item.anchor and not (item.group or item.home or item.page or item.toggle) then
            self.selectedRow=item
            self.hideMarker=true
            self.locateBtn:setEnable(true)
            return
        end
        self.selectedRow=nil
        self.locateBtn:setEnable(false)
        self:locate(item)
    end
    function Window:neighbor(dir)
        local items=self.list.items
        local i=self.list.selected+dir
        while items[i] do
            local item=items[i].item
            if item.anchor and not (item.group or item.home or item.page or item.toggle) then return i end
            i=i+dir
        end
    end
    function Window:travel(dir)
        local i=self:neighbor(dir)
        if not i then return end
        self.list.selected=i
        if self.list.ensureVisible then self.list:ensureVisible(i) end
        self:choose(self.list.items[i].item)
        self:locate(self.selectedRow)
    end
    function Window:locate(item)
        if not item then return end
        if item.pick then self:pickPoint();return end
        if not self.report and item.toggle then
            self.expanded=not self.expanded
            self:showRows()
            return
        end
        if self.report and (item.home or item.group or item.page) then
            if item.home then self.group=nil
            elseif item.group then self.group=item.group end
            self.page=item.page or 1
            self:showRows()
            return
        end
        local a = item.anchor
        local api = self.ui.mapAPI
        if not a then return end
        Cards.restore(self)
        local ok,result=pcall(function() return api:centerOn(a.x,a.y) end)
        if not ok or result==false then
            self.title=self.fit(UIFont.Small,Cards.tr("Failed"),self.width-108)
            return
        end
        self.title=tr(self.report and "Overview" or "Title")
        self.focus=a
        self.hideMarker=nil
        if self.report then
            self.switch:setTitle(self.fit(UIFont.Small,tr("InspectPoint"),self.switch.width-16))
            self.switch:setTooltip(tr("InspectPoint"))
            self.pins:setEnable(true)
            self.repick:setVisible(true)
            self:layoutFooter()
        elseif self.areaButton then
            -- A row locator can move the crosshair away from the inspected
            -- point. Require an explicit inspection before changing targets.
            if a.x~=self.wx or a.y~=self.wy then
                self.areaButton:setTitle(self.fit(UIFont.Small,tr("InspectPoint"),self.areaButton.width-20))
                self.areaButton:setTooltip(tr("InspectPoint"))
                self.areaButton:setEnable(true)
            else
                local target=self.areaTarget
                self.areaButton:setEnable(target~=nil and not target.blocked)
                local label=target and tr(target.blocked and "AreaBlocked" or "AreaEdit") or tr("AreaNone")
                self.areaButton:setTitle(self.fit(UIFont.Small,label,self.areaButton.width-20))
                self.areaButton:setTooltip(label)
            end
        end
        Cards.fold(self,self.ui,point(a.x,a.y),function(d) self:travel(d) end,
            self:neighbor(-1)~=nil,self:neighbor(1)~=nil)
    end

    -- Draw a transient locator even for a filtered-out anchor. This is
    -- never a map symbol and must not enter the save, export or hit tests.
    function Window:drawLocator()
        if not self.hideMarker and self:isVisible() then Cards.drawPoint(self.ui,self.focus) end
    end

    function Window:copyReport()
        if not self.report and not self.snapshot then return end
        local ok, result = pcall(function()
            local rows=self.report and Diagnostics.report(self.report,self.group) or Coverage.rows(self.snapshot)
            return Clipboard.setClipboard(Coverage.text(rows))
        end)
        self.copy:setTitle(self.fit(UIFont.Small,tr(ok and result~=false and "Copied" or "Failed"),self.copy.width-16))
    end

    function Window:createChildren()
        ISCollapsableWindow.createChildren(self)
        if self.setResizable then self:setResizable(false) end
        Cards.diagnosticTabs(self,self.report and "full" or "coverage")
        self:createPane()
        Cards.initialLayout(self)
        self:refresh()
    end
    function Window:createPane()
        local fh = self.fh
        self.mapCards={}
        for i=1,4 do
            local b=Cards.button(self,10,0,100,fh*2+10,"",function() end)
            b:setEnable(false)
            self.mapCards[i]=b
        end
        local top = (self.titleBarHeight and self:titleBarHeight() or fh+8) + 8
        local bottom = self.height - fh - 26
        local toggleY=bottom-fh-20
        local half=math.floor((self.width-28)/2)
        self.pins=Layout.newButton(18+half,toggleY,half,fh+14,self.fit(UIFont.Small,tr("Pins"),half-16),self,function(win)
            if not win.focus then return end
            CustomMapLabels.DebugTool.openModLabelWorkbench(win.ui,win.focus.x,win.focus.y,true)
        end)
        self.pins:initialise()
        self:addChild(self.pins)
        self.switch=Layout.newButton(10,toggleY,half,fh+14,self.fit(UIFont.Small,tr("Overview"),half-16),self,Window.switchView)
        self.switch:initialise()
        self:addChild(self.switch)
        self.switch:setTooltip(tr("Overview"))
        self.pins:setTooltip(tr("Pins"))
        local listBottom=toggleY
        if CustomMapLabels.startCoverageAreas then
            listBottom=toggleY-fh-20
            self.areaButton=Layout.newButton(10,listBottom,self.width-20,fh+14,self.fit(UIFont.Small,tr("AreaEdit"),self.width-40),self,function(win)
                if win.report or not win.focus then return end
                if win.focus.x~=win.wx or win.focus.y~=win.wy then
                    win.wx,win.wy=win.focus.x,win.focus.y
                    win:refresh()
                    return
                end
                if not Map.isAreaCurrent(win.areaTarget) then
                    win:refresh()
                    return
                end
                if not CustomMapLabels.startCoverageAreas(win.ui,win.wx,win.wy) then
                    win.areaButton:setTitle(win.fit(UIFont.Small,tr("AreaBusy"),win.areaButton.width-20))
                end
            end)
            self.areaButton:initialise()
            self:addChild(self.areaButton)
        end
        self.textDiagnostics=self.diagTabs.text
        self.pointHeight,self.diagHeight=listBottom-top-8,toggleY-top-8
        local list = ISScrollingListBox:new(10,top,self.width-20,self.pointHeight)
        self.list = list
        list:initialise()
        list.itemheight = 2*fh+14
        list.drawBorder = true
        list:setOnMouseDownFunction(self,Window.choose)
        Cards.doubleClick(self,list,function(win,item,index)
            if not item.anchor or item.group or item.home or item.page or item.toggle then return end
            list.selected=index
            win:choose(item);win:locate(item)
        end)
        list.doDrawItem = function(box,y,item,alt)
            local h = item.height or box.itemheight
            local pos = y+box:getYScroll()
            if pos+h<=0 or pos>=box.height then return y+h end
            local data = item.item
            local link=data.group or data.home or data.page or data.anchor or data.toggle
            local c,selected=Cards.background(box,item,y,h,link,alt)
            local edge=data.style=="warn" and c.warning or data.style=="review" and c.info
                or (data.style=="info" or data.style=="header" or link) and c.accent
            if edge and not selected then box:drawRect(2,y+5,2,h-10,.78,edge.r,edge.g,edge.b) end
            local fg=data.toggle and c.accent or c.fgPrimary
            box:drawText(item.text,9,y+4,fg.r,fg.g,fg.b,1,UIFont.Small)
            local note=(selected or data.style=="winner") and c.fgPrimary or c.fgSecondary
            for i,text in ipairs(data.lines) do
                box:drawText(text,9,y+i*self.fh+7,note.r,note.g,note.b,1,UIFont.Small)
            end
            return y+h
        end
        self:addChild(list)
        local w = math.floor((self.width-44)/4)
        local function button(x,label,fn,role)
            local b=Layout.newButton(x,bottom,w,fh+14,self.fit(UIFont.Small,tr(label),w-16),self,fn)
            b:setTooltip(tr(label))
            b:initialise()
            Controls.paint(b,role or "flat")
            self:addChild(b)
            return b
        end
        self.locateBtn=Cards.button(self,10+3*(w+8),bottom,w,fh+14,Cards.tr("Locate"),function(win)
            win:locate(win.selectedRow)
        end,"primary")
        self.refreshBtn=button(10,"Refresh",Window.refresh)
        self.repick=button(w+18,"Repick",Window.pickPoint,"primary")
        self.copy=button(2*w+26,"Copy",Window.copyReport)
        Controls.paint(self.pins,"flat")
        Controls.paint(self.switch,"flat")
        Controls.setSelected(self.switch,false)
        if self.areaButton then Controls.paint(self.areaButton,"primary") end
    end
    return Window
end

function Coverage.activate(w,tab)
    w.fit=w.fit or Layout.truncateText
    if not Cards.changeDiagnostic(w,tab,windowClass()) then return end
    if tab=="full" then
        w.report=w.report or {}
    else
        if w.focus then w.wx,w.wy=w.focus.x,w.focus.y end
        w.report=nil
    end
    w.group=nil
    w:refresh()
    Cards.diagnosticReflow(w)
    return w
end
function Coverage.open(ui,x,y,fit,overview)
    local cls=windowClass()
    if not cls then return nil end
    local tm = getTextManager and getTextManager()
    local fh = tm and tm:getFontHeight(UIFont.Small) or 18
    local sw,sh = ui.width or 1280,ui.height or 720
    local w = math.min(sw-24,math.max(440,math.min(sw*0.47,fh*32)))
    local h = math.min(sh-36,fh*24+118)
    if h<fh*6+110 or w<320 then return nil end
    if ui._cmlTextDiagnostics and ui._cmlTextDiagnostics.diagTabs then
        local w=ui._cmlTextDiagnostics
        if not overview then w.wx,w.wy,w.focus=x,y,nil end
        Coverage.activate(w,overview and "full" or "coverage")
        return w
    end
    if ui._cmlTextDiagnostics then ui._cmlTextDiagnostics:close() end
    if ui._cmlCoverage then ui._cmlCoverage:close() end
    local panelY=math.floor((sh-h)/2)
    if ui.height then panelY,h=Layout.mapPanelBounds(ui,fh,h,fh*8+130) end
    local o=ISCollapsableWindow:new(sw-math.floor(w)-12,panelY,math.floor(w),h)
    setmetatable(o,cls)
    cls.__index=cls
    o.title,o.ui,o.wx,o.wy,o.fit,o.fh=tr("Title"),ui,x,y,fit,fh
    if overview then o.title,o.report=tr("Overview"),{} end
    o.resizable=false
    Cards.window(o,overview and "coverage.overview" or "coverage.query")
    o:initialise()
    o:addToUIManager()
    if o.setAlwaysOnTop then o:setAlwaysOnTop(true) end
    if o.bringToTop then o:bringToTop() end
    ui._cmlCoverage=o
    return o
end

return Coverage
