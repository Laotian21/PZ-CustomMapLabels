-- Manual read-only inspection. No global events, automatic retries or symbol edits.
local Model=require("CML_TextDiagnostics")
local Engine=require("CML_Engine")
local Controls=require("CML_ThemeControls")
local Theme=require("CML_Theme")
local Layout=require("CML_TextLayout")
local Glyph=require("CML_GlyphFallback")
local Visibility=require("CML_MapVisibility")
local Cards=require("CML_ResultCards")
local UI={}
local PAGE=12
local function tr(k) return Glyph.translate("UI_CML_TextDiag_"..k) end
local function fit(s,w) return Layout.truncateText(UIFont.Small,s,w) end
local function plain(s) return (tostring(s):gsub("[%c]"," ")) end
local function point(r) return (string.format("%.2f, %.2f",r.x,r.y):gsub("%.00","")) end
local function source(r) return tr(r.sourceKind) end
-- Explicit allowlist. Never serialize a row, identifier, error or arbitrary table.
local fields={"scanned","total","publicRows","onScreen","overlaps","exact","listed","pending","ignored","stored","managed",
    "vanillaCandidate","externalUnknown","personal","shared","unknownProtection","unverified",
    "readErrors","boundsErrors","nonText","hidden","offscreen","compared"}
local function summary(s)
    local lines={tr(s.complete and "Complete" or "Partial")}
    if s.viewChanged then lines[#lines+1]=Cards.tr("Snapshot") end
    if s.symbolsTruncated or s.pairsTruncated or s.listTruncated then lines[#lines+1]=tr("Limited") end
    for _,k in ipairs(fields) do
        if type(s[k])=="number" then lines[#lines+1]=tr(k).."  "..s[k] end
    end
    return lines
end
local Window
local function build()
    if Window then return Window end
    if not ISCollapsableWindow then pcall(require,"ISUI/ISCollapsableWindow") end
    if not ISScrollingListBox then pcall(require,"ISUI/ISScrollingListBox") end
    if not ISButton then pcall(require,"ISUI/ISButton") end
    if not ISCollapsableWindow or not ISButton or not ISScrollingListBox then return end
    Window=ISCollapsableWindow:derive("CML_TextDiagnosticWindow")

    function Window:clearList()
        local l=self.list
        Cards.dismiss(l)
        l:clear()
        l.selected,l.smoothScrollY,l.smoothScrollTargetY=0,nil,nil
        if l.setScrollHeight then l:setScrollHeight(0) end
        if l.setYScroll then l:setYScroll(0) end
    end
    function Window:line(s,slot,accent)
        self.list:addItem(fit(s,self.list.width-40),{slot=slot,accent=accent})
    end
    function Window:paragraph(s,accent)
        for _,line in ipairs(Layout.wrapTextLines(UIFont.Small,s,self.list.width-40,4096)) do
            self:line(line,nil,accent)
        end
    end
    local function index(w) return w.slot and (w.page-1)*PAGE+w.slot end
    local function pairRow(w)
        if w.group~="overlaps" or not w.slot then return end
        local entry=w.list.items[w.slot+1]
        return entry and entry.item.row
    end
    local function ignoreTitle(row)
        return Cards.tr(row.ignored and "Restore" or row.ignoreKind=="save" and "IgnoreSave" or "IgnoreSession")
    end
    local function enabled(b,value) b:setEnable(value==true) end
    local function display(b,value)
        if not b then return end
        if b:isVisible()~=value then b:setVisible(value) end
    end
    local function caption(b,title,active)
        if not b then return end
        Cards.caption(b,title)
        enabled(b,active)
    end
    local function arrange(w,items,y)
        Cards.row(w,items,y,w.actionHeight)
        for _,b in ipairs(items) do Cards.caption(b,b.tooltip) end
    end
    local function reviewable(w,row)
        return row and not row.status and w.checked==index(w)
    end
    function Window:buttons()
        if not self.actionHeight then return end
        local ready,detail=self.state=="done",self.slot~=nil
        local pair=self.group=="overlaps"
        local row=pairRow(self)
        local available=reviewable(self,row)
        local st,b=self.stats or {},self.btn
        local pos=index(self) or 0
        local total=pair and st.listed or st.publicRows
        if self.resultStrip then
            local ignore=self.resultStrip.actions[6]
            if ignore and row then
                local short=row.ignored and "RestoreShort" or row.ignoreKind=="save" and "SaveShort" or "SessionShort"
                Cards.caption(ignore,ignoreTitle(row),Cards.tr(short))
                enabled(ignore,row.ignored or available)
            end
            return
        end
        local function metric(k,key,n,selected,tone,extra)
            Cards.metric(b[k],key,n,tone,extra)
            enabled(b[k],ready)
            Controls.setSelected(b[k],selected)
        end
        metric("symbols","Public",st.publicRows,self.group=="symbols","accent",tr("scanned").." "..(st.scanned or 0))
        metric("screen","Screen",st.onScreen,self.group=="summary","fgPrimary")
        metric("overlaps","Pending",st.pending or st.overlaps,pair,"warning")
        metric("exact","Exact",st.exact,pair and self.filter=="same","danger",Cards.tr("ignored").." "..(st.ignored or 0))
        caption(b.summary,tr("summary"),ready)
        Controls.setSelected(b.summary,self.group=="summary")
        local counts={pending=st.pending or st.overlaps,all=st.overlaps,ignored=st.ignored,same=st.exact}
        for _,key in ipairs({"pending","all","ignored","same"}) do
            local button=b[key]
            if button then
                display(button,pair)
                caption(button,Cards.tr(key).." "..(counts[key] or 0),ready)
                Controls.setSelected(button,self.filter==key)
            end
        end
        local canClear=pair and ((st.stored or 0)>0 or (st.ignored or 0)>0)
        display(b.clear,canClear)
        caption(b.clear,Cards.tr(self.confirm=="clear" and "ConfirmClear" or "clear"),ready and ((st.stored or 0)>0 or (st.ignored or 0)>0))
        local paging=ready and self.group~="summary"
        caption(b.left,detail and (pair and tr("JumpA") or Cards.tr("Locate")) or tr("Previous"),paging and (detail or self.page>1))
        caption(b.middle,tr(detail and "Back" or "Copy"),ready)
        caption(b.right,tr(detail and "JumpB" or "Next"),paging and ((detail and pair) or (not detail and self.page<self.pages)))
        caption(b.refresh,self.state=="running" and tr("Cancel") or (st.viewChanged and Cards.tr("Rescan") or tr("Refresh")),true)
        caption(b.close,tr("Close"),true)
        local h,g=self.actionHeight,5
        local bottom=self.height-h-8
        local top=self.listTop
        if pair then
            local filters={b.pending,b.all,b.ignored,b.same}
            if canClear then filters[#filters+1]=b.clear end
            arrange(self,filters,top)
            top=top+h+g
        end
        for _,key in ipairs({"prev","next","fold"}) do display(b[key],detail) end
        display(b.summary,not detail)
        display(b.close,not detail)
        display(b.right,not detail or pair)
        if detail then
            caption(b.prev,Cards.tr(pair and "PrevPair" or "Previous"),pos>1)
            caption(b.next,Cards.tr(pair and "NextPair" or "Next"),pos<(total or 0))
            caption(b.fold,Cards.tr("Fold"),true)
            local trail={b.prev,b.left}
            if pair then trail[#trail+1]=b.right end
            trail[#trail+1]=b.next;trail[#trail+1]=b.fold
            trail[#trail+1]=b.middle;trail[#trail+1]=b.refresh
            arrange(self,trail,bottom)
        else
            arrange(self,{b.left,b.right,b.summary,b.middle,b.refresh,b.close},bottom)
        end
        local actions={}
        for _,key in ipairs({"ignore","editA","hideA","editB","hideB"}) do display(b[key],false) end
        if row then
            local function add(key,label,ok)
                local button=b[key]
                display(button,true);caption(button,label,ok)
                actions[#actions+1]=button
            end
            if row.ignored or available then add("ignore",ignoreTitle(row),true) end
            if available then
                for _,side in ipairs({"A","B"}) do
                    local kind=row["manage"..side]
                    if kind=="catalog" or kind=="pack" then
                        add("edit"..side,Cards.tr(kind=="catalog" and "Edit" or "Pack").." "..side,true)
                        if kind=="catalog" then
                            add("hide"..side,Cards.tr(self.confirm=="hide"..side and "ConfirmHide" or "Hide").." "..side,true)
                        end
                    end
                end
            end
        end
        -- Context actions belong to the selected pair, above the list.
        -- The bottom navigation always occupies exactly one row.
        -- The first click may enable review actions one frame later. Keep
        -- the list origin fixed for B42's subsequent rowAt(x,y) double click.
        local hint=pair and #actions==0 and (st.listed or 0)>0
        display(b.pairHint,hint)
        if hint then
            local text=row and Cards.tr(row.status or "Checking") or Cards.tr("DoubleClick")
            if st.listTruncated or st.pairsTruncated or st.symbolsTruncated then text=text.."  /  "..tr("Limited") end
            caption(b.pairHint,text,false)
            actions[1]=b.pairHint
        end
        if #actions>0 then arrange(self,actions,top);top=top+h+g end
        local nav=bottom
        Cards.bounds(self.list,10,top,self.width-20,math.max(1,nav-top-g))
        Cards.listHeight(self.list,nav-top-g)
    end
    function Window:failure(reason)
        if reason=="Stale" then self:discard("Stale");return end
        local messages={Checking=true,Separated=true,Outside=true,NoBounds=true,Failed=true,Full=true}
        self.title=fit(messages[reason] and Cards.tr(reason) or tr("Unavailable"),self.width-108)
    end
    function Window:filterPairs(key)
        if not self.job or self.state~="done" then return end
        if not self.job.setFilter then
            self.filter=key
            self:show("overlaps",1)
            return
        end
        local ok,stats=self.job:setFilter(key)
        if not ok then self:failure(stats);return end
        self.stats,self.filter=stats,key
        self:show("overlaps",1)
    end
    function Window:toggleIgnore()
        local row=pairRow(self)
        if not row or not self.job or (not row.ignored and not reviewable(self,row)) then return end
        local id,strip=index(self),self.resultStrip
        local ok,stats=self.job:setIgnored(id,not row.ignored)
        if not ok then self:failure(stats);return end
        self.stats=stats
        Cards.restore(self)
        id=math.min(id,stats.listed)
        local n=math.max(1,math.ceil(id/PAGE))
        self:show("overlaps",n,id>0 and id-(n-1)*PAGE or nil)
        if strip and self.slot then self:jump(false) end
    end
    function Window:clearIgnored()
        if not self.job or self.group~="overlaps" then return end
        if self.confirm~="clear" then self.confirm="clear";self:buttons();return end
        self.confirm=nil
        local ok,stats=self.job:clearIgnored()
        if not ok then self:buttons();self:failure(stats);return end
        self.stats=stats
        self:filterPairs("pending")
    end
    function Window:manage(side,action)
        local row=pairRow(self)
        if not reviewable(self,row) then return end
        local kind=row["manage"..side]
        if kind~="catalog" and not (kind=="pack" and action=="edit") then return end
        if action=="hide" and self.confirm~="hide"..side then self.confirm="hide"..side;self:buttons();return end
        self.confirm=nil
        local ok,reason=self.job:manage(index(self),side:lower(),action)
        if not ok and not self.closed then self:buttons();self:failure(reason)
        elseif ok and action=="hide" then
            if not self.closed then self:refresh()
            elseif not self.ui._cmlTextDiagnostics and not self.ui._cmlCoverage then UI.open(self.ui) end
        end
    end
    function Window:clearTarget()
        self.confirm,self.checked=nil,nil
        self.boxA,self.boxB,self.target,self.second=nil,nil,nil,nil
    end
    function Window:discard(state)
        Cards.restore(self)
        self:clearTarget()
        self.title=self.baseTitle
        if self.job then self.job:cancel() end
        self.job,self.slot,self.stats=nil,nil,nil
        self.state,self.group,self.page,self.pages=state,"summary",1,1
        self:clearList()
        self:buttons()
        self:paragraph(tr(state),true)
    end
    function Window:close()
        if self.closed then return end
        self.closed=true
        Cards.dispose(self)
        self:clearTarget()
        if self.job then self.job:cancel() end
        self.job,self.stats,self.slot=nil,nil,nil
        if self.list then self:clearList() end
        if self.ui._cmlTextDiagnostics==self then self.ui._cmlTextDiagnostics=nil end
        self:setVisible(false)
        self:removeFromUIManager()
    end
    function Window:refresh()
        if self.closed then return end
        if self.state=="running" then self:discard("Cancelled");return end
        self:discard("running")
        self.filter="pending"
        self.job=Model.start(self.ui,Engine)
        if not self.job then self:discard("Unavailable") end
    end
    function Window:readPage()
        if not self.job or self.state~="done" then return end
        local rows,total=self.job:page(self.group,self.page,PAGE)
        if not rows then self:discard("Stale");return end
        self.pages=math.max(1,math.ceil(total/PAGE))
        return rows
    end
    local function details(r)
        local s=plain(r.text).."  /  "..source(r).."  /  "..point(r).."  /  "..tr("Layer").." "..plain(r.layer)
            .."  /  "..tr("Zoom").." "..r.minZoom.." - "..r.maxZoom.."  /  "..tr("Scale").." "..r.scale
            .."  /  "..tr("Rotation").." "..r.rotation.."  /  "..tr(r.visible and "Visible" or "Hidden")
        if r.providerId then s=s.."  /  "..tr(r.providerId).." "..plain(r.uid) end
        return s
    end
    local function note(row,state)
        if not row.b then return source(row).."  /  "..point(row) end
        local kind=state and Cards.tr(state) or ((row.manageA or row.manageB) and Cards.tr("Verified") or Cards.tr("Unknown"))
        if row.ignored then kind=Cards.tr(row.ignoreKind=="save" and "Saved" or "Temporary").."  /  "..kind end
        local match=row.exact and tr("Duplicate") or row.a.x==row.b.x and row.a.y==row.b.y and Cards.tr("SamePoint") or tr("Estimate")
        return kind.."  /  "..match
    end
    function Window:select(slot)
        self:clearTarget()
        self.slot=slot
        self.list.selected=slot and slot+1 or 0
        if not self.resultStrip then
            local row=slot and self.list.items[slot+1] and self.list.items[slot+1].item.row
            if row then
                local i=(self.page-1)*PAGE+slot
                local total=row.b and self.stats.listed or self.stats.publicRows
                self.title=fit(tr(self.group).."  "..i.." / "..total.."   "..point(row.a or row),self.width-108)
            else self.title=self.baseTitle end
        end
        self:buttons()
    end
    function Window:show(group,n,slot)
        if self.closed or not self.job or self.state~="done" then return end
        self.group,self.page=group,n
        self:clearList()
        if group=="summary" then
            self:paragraph(tr("Scope"),true)
            for _,line in ipairs(summary(self.stats)) do self:paragraph(line) end
        else
            local rows=self:readPage()
            if not rows then return end
            local hint=group=="overlaps" and tr("scanned").." "..self.stats.scanned.." / "..self.stats.total or Cards.tr("DoubleClick")
            self:line(tr(group).."   "..n.." / "..self.pages.."    "..hint,nil,true)
            if #rows==0 then self:paragraph(tr("Empty")) end
            for i,row in ipairs(rows) do
                local a=row.a or row
                local id=(n-1)*PAGE+i
                local width=self.list.width-40
                local item={slot=i,id=id,row=row,accent=true,note=fit(note(row,row.status),width)}
                if row.b then
                    local col=math.floor((width-8)/2)-12
                    item.sides={}
                    for i,mark in ipairs({row.a,row.b}) do
                        local tag=Cards.tr(i==1 and "MarkA" or "MarkB")
                        item.sides[i]={text=fit(tag.."  "..plain(mark.text),col),
                            origin=fit(source(mark).."  /  "..point(mark),col)}
                    end
                    item.zoom=fit(tr("Zoom").."  "..a.minZoom.." - "..a.maxZoom.."   /   "..row.b.minZoom.." - "..row.b.maxZoom,width)
                end
                local title=id..".  "..(row.b and Cards.tr("MarkA").."   "..source(a).."  /  " or "")..plain(a.text)
                local tip=Layout.itemHint(details(a),row.b and details(row.b) or note(row),math.min(500,width))
                self.list:addItem(fit(title,width),item,tip)
                self.list.items[#self.list.items].height=(row.b and 4 or 2)*(self.fh+3)+14
            end
        end
        self:select(slot)
    end
    function Window:onCMLFontChanged()
        if self.state~="done" or not self.job or self.resultStrip then return end
        local target,second,a,b=self.target,self.second,self.boxA,self.boxB
        Cards.reflow(self.list,function()
            self:show(self.group,self.page,self.slot)
            if not self.job or self.state~="done" then return false end
            self.target,self.second,self.boxA,self.boxB=target,second,a,b
        end)
    end
    function Window:layoutCards(rect,fh)
        local top,h=Cards.diagnosticLayout(self,rect,fh)
        self.actionHeight=h
        local b=self.btn
        self.metrics={b.symbols,b.screen,b.overlaps,b.exact}
        self.listTop=Cards.metricRow(self,self.metrics,top)
        self.list.itemheight=fh+8
        self.baseTitle=fit(Cards.tr("DiagnosticTitle"),self.width-108)
        if not self.slot then self.title=self.baseTitle end
        self:buttons()
        if self.state=="done" then self:onCMLFontChanged()
        elseif self.state then
            self:buttons()
            if self.state~="running" then self:clearList();self:paragraph(tr(self.state),true) end
        end
    end
    function Window:travel(dir)
        if not self.slot then return end
        local index=(self.page-1)*PAGE+self.slot+dir
        local total=self.group=="overlaps" and self.stats.listed or self.stats.publicRows
        if index<1 or index>total then return end
        local n=math.ceil(index/PAGE)
        local slot=index-(n-1)*PAGE
        if n~=self.page then self:show(self.group,n,slot) else self:select(slot) end
        if not self.slot then return end
        if self.list.ensureVisible then self.list:ensureVisible(slot+1) end
        if self.resultStrip then self:jump(false) end
    end
    function Window:fold()
        if not self.slot or not self.stats or self.closed then return end
        local i=(self.page-1)*PAGE+self.slot
        local pair=self.group=="overlaps"
        local total=pair and self.stats.listed or self.stats.publicRows
        local title=tr(self.group).."  "..i.." / "..total
        if pair then title=title.."   "..Cards.tr(self.second and "MarkB" or "MarkA") end
        local r=self.target
        if r then
            title=title.."   "..point(r.a and (self.second and r.b or r.a) or r)
            if pair then
                title=title.."  "..plain(r.a.text)
                if r.a.text~=r.b.text then title=title.." / "..plain(r.b.text) end
            end
        end
        self.stripCaption=title
        Cards.fold(self,self.ui,title,function(d) self:travel(d) end,i>1,i<total,pair,function(b) self:jump(b) end)
        if pair then
            Controls.setSelected(self.resultStrip.actions[3],not self.second)
            Controls.setSelected(self.resultStrip.actions[4],self.second==true)
            self:buttons()
        end
    end
    function Window:jump(second)
        if not self.slot or self.closed then return end
        self:clearTarget()
        local rows=self:readPage()
        if not rows then return end
        local row=rows[self.slot]
        local target=row
        if row and row.a then target=second and row.b or row.a end
        if not target or target.userDefined~=false or target.isShared~=false then self:discard("Stale");return end
        local ok,result=pcall(function() return self.ui.mapAPI:centerOn(target.x,target.y) end)
        if not ok or result==false then
            Cards.restore(self)
            self.title=fit(Cards.tr("Failed"),self.width-108)
            return
        end
        self.title=fit(tr(self.group).."  "..((self.page-1)*PAGE+self.slot).." / "..(row.b and self.stats.listed or self.stats.publicRows)
            .."   "..point(target),self.width-108)
        if self.resultStrip then self.resultStrip.title=self.title end
        self.target,self.second=row,second
        self.lastStatus=nil
        self:fold()
    end
    function Window:middle()
        if self.slot then self:select(nil);return end
        if self.state~="done" or not self.job then return end
        local state,s=self.job:step()
        if state~="done" then self:discard("Stale");return end
        local ok,result=pcall(function() return Clipboard.setClipboard(table.concat(summary(s),"\n")) end)
        local b=self.btn.middle
        b:setTitle(fit(tr(ok and result~=false and "Copied" or "CopyFailed"),b.width-16))
    end
    function Window:move(dir)
        if self.slot then self:jump(dir>0);return end
        local n=self.page+dir
        if n>=1 and n<=self.pages then self:show(self.group,n) end
    end
    function Window:handleEscape()
        if self.resultStrip then Cards.restore(self);self:buttons()
        elseif self.confirm then self.confirm=nil;self:buttons()
        elseif self.slot then self:select(nil) else self:close() end
        return true
    end
    function Window:onMouseWheel(d)
        if not self.closed and self.list and not self.isCollapsed and not self.resultStrip then self.list:onMouseWheel(d) end
        return true
    end
    function Window:update()
        if self.closed then return end
        if ISCollapsableWindow.update then ISCollapsableWindow.update(self) end
        if self.ui~=ISWorldMap_instance or not self.ui:isVisible() or Visibility.paused(self.ui) then
            self:close();return
        end
        if not self.job then return end
        if self.state=="done" then
            if not self.job:isCurrent(self.group,self.page,PAGE) then self:discard("Stale");return end
            local idx=self.slot and (self.page-1)*PAGE+self.slot
            local a,b,changed,status,moved=self.job:review(self.group,idx)
            if status=="Stale" then self:discard("Stale");return end
            local verified=(idx and self.group=="overlaps" and not status and a and b) and idx or nil
            local redraw=self.checked~=verified
            self.checked=verified
            if self.target then
                self.boxA,self.boxB=a,b
                if self.resultStrip and self.lastStatus~=status then
                    self.lastStatus=status
                    self.title=fit(self.stripCaption..(status and "  /  "..Cards.tr(status) or ""),self.width-108)
                end
            end
            if moved and not self.stats.viewChanged then
                self.stats.viewChanged=true
                self:buttons()
                local title=fit(Cards.tr("Snapshot"),self.width-108)
                if self.resultStrip then self.resultStrip.title=title else self.title=title end
            end
            if changed and self.group=="overlaps" then
                for _,entry in ipairs(self.list.items) do
                    local item=entry.item
                    if item.row then
                        local state=self.job:status(item.id)
                        if state~=item.row.status then
                            if item.id==idx then redraw=true end
                            item.row.status=state
                            item.note=fit(note(item.row,state),self.list.width-40)
                        end
                    end
                end
            end
            if redraw then self:buttons() end
            return
        end
        local status,s=self.job:step()
        if status=="cancelled" then self:discard("Stale");return end
        self.stats=s
        if status=="done" then
            self.state="done"
            self:show("overlaps",1)
        else
            self:buttons()
            self:clearList()
            self:line(tr("running").."  "..s.scanned.." / "..s.total,nil,true)
            self:line(tr("compared").."  "..s.compared)
        end
    end
    local function frame(ui,box,pad,dash,active)
        if not box then return end
        local x,y=math.max(0,box.x-pad),math.max(0,box.y-pad)
        local right,bottom=math.min(ui.width-3,box.right+pad),math.min(ui.height-3,box.bottom+pad)
        local r,g,b=.2,.64,1
        if dash then r,g,b=1,.55,.12 end
        local t=active and 3 or 2
        local stride=dash and 11 or math.max(ui.width,ui.height)+1
        local len=dash and 7 or stride
        for i=x,right,stride do
            local w=math.min(right-i+t,len)
            ui:drawRect(i,y,w,t,1,r,g,b)
            ui:drawRect(i,bottom,w,t,1,r,g,b)
        end
        for i=y,bottom,stride do
            local h=math.min(bottom-i+t,len)
            ui:drawRect(x,i,t,h,1,r,g,b)
            ui:drawRect(right,i,t,h,1,r,g,b)
        end
    end
    local function badge(ui,box,right,key)
        if not box or not ui.drawText then return end
        local label=Cards.tr(key)
        local w=Layout.measureTextWidth(UIFont.Small,label)+8
        local h=Layout.getFontHeight(UIFont.Small)+2
        local x=math.max(0,math.min(ui.width-w,right and box.right+8 or box.x-w-4))
        local y=math.max(0,math.min(ui.height-h,right and box.bottom+5 or box.y-h-4))
        ui:drawRect(x,y,w,h,.97,right and .52 or .04,right and .21 or .25,right and .02 or .48)
        ui:drawText(label,x+4,y+1,1,1,1,1,UIFont.Small)
    end
    function Window:drawLocator()
        if self.closed or not self.target or not self:isVisible() or not self.ui.drawRect then return end
        if not self.job or not self.job:isCurrent(self.group,self.page,PAGE) then self:discard("Stale");return end
        if not self.job:canDraw() then return end
        local row=self.target
        local same=row.b and row.a.x==row.b.x and row.a.y==row.b.y
        local a,b=self.boxA,self.boxB
        if same and a and b then
            -- Same anchor can still produce very different text dimensions.
            -- Keep the dashed frame outside both measured rectangles.
            b={x=math.min(a.x,b.x),y=math.min(a.y,b.y),right=math.max(a.right,b.right),bottom=math.max(a.bottom,b.bottom)}
        end
        frame(self.ui,a,3,false,not self.second)
        frame(self.ui,b,same and 9 or 4,true,self.second)
        if row.b then
            badge(self.ui,a,false,"MarkA")
            badge(self.ui,b,true,"MarkB")
        end
    end
    function Window:createChildren()
        ISCollapsableWindow.createChildren(self)
        if self.setResizable then self:setResizable(false) end
        Cards.diagnosticTabs(self,"text")
        self:createPane()
        Cards.initialLayout(self)
        self:refresh()
    end
    function Window:createPane()
        self.btn={}
        local fh=self.fh
        local top=self:titleBarHeight()+8
        local h,g=fh+12,6
        local bottom=self.height-h-10
        local nav=bottom-h-g
        local w=math.floor((self.width-20-2*g)/3)
        local function button(k,key,x,y,width,click)
            local b=Layout.newButton(x,y,width,h,fit(tr(key),width-16),self,click)
            b:initialise()
            b:setTooltip(tr(key))
            Controls.paint(b,k=="refresh" and "primary" or k=="close" and "light" or "flat")
            self:addChild(b)
            self.btn[k]=b
        end
        for i,k in ipairs({"summary","symbols","overlaps"}) do
            local group=k
            button(k,k,10+(w+g)*(i-1),top,w,function(win)
                if group=="overlaps" then win:filterPairs("pending") else win:show(group,1) end
            end)
        end
        local function add(k,fn)
            self.btn[k]=Cards.button(self,10,top,w,h,"",fn)
        end
        add("screen",function(win) win:show("summary",1) end)
        add("exact",function(win) win:filterPairs("same") end)
        for _,key in ipairs({"pending","all","ignored","same"}) do
            local mode=key
            add(mode,function(win) win:filterPairs(mode) end)
            self.btn[mode]._cmlPill=true
        end
        add("pairHint",function() end)
        add("clear",Window.clearIgnored)
        add("ignore",Window.toggleIgnore)
        for _,key in ipairs({"A","B"}) do
            local side=key
            add("edit"..side,function(win) win:manage(side,"edit") end)
            add("hide"..side,function(win) win:manage(side,"hide") end)
        end
        button("left","Previous",10,nav,w,function(win) win:move(-1) end)
        button("middle","Copy",10+w+g,nav,w,Window.middle)
        button("right","Next",10+2*(w+g),nav,w,function(win) win:move(1) end)
        local half=math.floor((self.width-20-g)/2)
        button("refresh","Refresh",10,bottom,half,Window.refresh)
        button("close","Close",10+half+g,bottom,half,Window.close)
        local extra=nav-h-g
        self.btn.prev=Cards.button(self,10,extra,w,h,"",function(win) win:travel(-1) end)
        self.btn.fold=Cards.button(self,10+w+g,extra,w,h,Cards.tr("Fold"),Window.fold)
        self.btn.next=Cards.button(self,10+2*(w+g),extra,w,h,"",function(win) win:travel(1) end)
        local y=top+h+g
        self.selectedHeight,self.normalHeight=extra-y-g,nav-y-g
        local l=ISScrollingListBox:new(10,y,self.width-20,self.selectedHeight)
        self.list=l
        l:initialise()
        l.itemheight=fh+8
        l.drawBorder=true
        l:setOnMouseDownFunction(self,function(win,item)
            if item and item.slot then win:select(item.slot) elseif win.slot then win:select(nil) end
        end)
        Cards.doubleClick(self,l,function(win,item)
            if not item.slot then return end
            win:select(item.slot);win:jump(false)
        end)
        l.doDrawItem=function(box,py,item,alt)
            local pos=py+box:getYScroll()
            local rh=item.height or box.itemheight
            if pos+rh>0 and pos<box.height then
                local data=item.item
                local p=Cards.background(box,item,py,rh,data.slot,alt)
                local fg=data.accent and p.fgPrimary or p.fgSecondary
                local yy=py+self.fh+7
                if data.sides then
                    local col=math.floor((box.width-48)/2)
                    local bg=p.content3
                    for i,side in ipairs(data.sides) do
                        local x=10+(i-1)*(col+8)
                        local tint=i==1 and p.accent or p.warning
                        box:drawRect(x,py+5,col,2*self.fh+8,.78,bg.r,bg.g,bg.b)
                        box:drawRect(x,py+5,col,2*self.fh+8,.1,tint.r,tint.g,tint.b)
                        box:drawText(side.text,x+6,py+7,fg.r,fg.g,fg.b,1,UIFont.Small)
                        local muted=p.fgSecondary
                        box:drawText(side.origin,x+6,py+self.fh+10,muted.r,muted.g,muted.b,1,UIFont.Small)
                    end
                    yy=py+2*self.fh+15
                    box:drawText(data.zoom,10,yy,p.fgSecondary.r,p.fgSecondary.g,p.fgSecondary.b,1,UIFont.Small)
                    yy=yy+self.fh+3
                else box:drawText(item.text,8,py+4,fg.r,fg.g,fg.b,1,UIFont.Small) end
                if data.note then
                    local row=data.row
                    local c=row.ignored and p.fgSecondary or row.status=="Separated" and p.success
                        or row.b and not (row.manageA or row.manageB) and p.danger or row.b and p.warning or p.fgSecondary
                    c=c or p.fgSecondary
                    if row.b then box:drawRect(2,py+4,3,rh-8,.9,c.r,c.g,c.b) end
                    box:drawText(data.note,8,yy,c.r,c.g,c.b,1,UIFont.Small)
                end
            end
            return py+rh
        end
        self:addChild(l)
    end
    return Window
end
function UI.activate(w)
    if not Cards.changeDiagnostic(w,"text",build()) then return end
    Cards.diagnosticReflow(w)
    if not w.state then w:refresh() end
    return w
end
function UI.close(ui)
    if ui and ui._cmlTextDiagnostics then ui._cmlTextDiagnostics:close() end
end
function UI.handleEscape(ui)
    local win=ui and ui._cmlTextDiagnostics
    if win and not win.closed and win:isVisible() then return win:handleEscape() end
    return false
end
function UI.open(ui)
    if not ui or ui~=ISWorldMap_instance or not ui:isVisible() or Visibility.paused(ui)
        or ui._cmlDraftWindow or ui._cmlPackManagerWin or ui._cmlAuthorStyle or ui._cmlThemeGuide then return end
    local cls=build()
    if not cls then return end
    local fh=Layout.getFontHeight(UIFont.Small)
    local w=math.floor(math.min(ui.width-24,math.max(440,math.min(ui.width*.55,fh*30))))
    local h=math.floor(math.min(ui.height-32,fh*26+100))
    if w<340 or h<7*fh+116 then return end
    if ui._cmlCoverage and ui._cmlCoverage.diagTabs then return UI.activate(ui._cmlCoverage) end
    UI.close(ui)
    if ui._cmlCoverage then ui._cmlCoverage:close() end
    local y=math.floor((ui.height-h)/2)
    -- The native pause toast paints above even always-on-top windows. Keep
    -- the tabs and title clear without changing global UIManager settings.
    local _,top,half=Layout.pauseBand(ui,fh)
    if top and w+12>ui.width/2-half then
        top=math.max(132,top)
        if ui.height-top-16>=7*fh+116 then
            y=math.max(y,top)
            h=math.min(h,ui.height-y-16)
        end
    end
    local win=ISCollapsableWindow:new(ui.width-w-12,y,w,h)
    setmetatable(win,cls)
    cls.__index=cls
    win.ui,win.fh,win.title,win.resizable=ui,fh,fit(tr("Title"),w-108),false
    win.baseTitle=win.title
    Cards.window(win,"diagnostics.text")
    win:initialise()
    win:addToUIManager()
    if win.setAlwaysOnTop then win:setAlwaysOnTop(true) end
    if win.bringToTop then win:bringToTop() end
    ui._cmlTextDiagnostics=win
    return win
end
return UI
