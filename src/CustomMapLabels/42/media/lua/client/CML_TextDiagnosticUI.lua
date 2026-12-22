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
local function point(r) return string.format("%.2f, %.2f",r.x,r.y) end
local function source(r) return tr(r.sourceKind) end
-- Explicit allowlist. Never serialize a row, identifier, error or arbitrary table.
local fields={"scanned","total","publicRows","onScreen","overlaps","exact","listed","managed",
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
    function Window:buttons()
        local ready=self.state=="done"
        local detail=self.slot~=nil
        for _,k in ipairs({"summary","symbols","overlaps"}) do
            local b=self.btn[k]
            b:setEnable(ready)
            Controls.setSelected(b,self.group==k)
        end
        local function action(k,key,enabled)
            local b=self.btn[k]
            b:setTitle(fit(tr(key),b.width-16))
            b:setTooltip(tr(key))
            b:setEnable(enabled==true)
        end
        local paging=ready and self.group~="summary"
        action("left",detail and "JumpA" or "Previous",paging and (detail or self.page>1))
        action("middle",detail and "Back" or "Copy",ready)
        action("right",detail and "JumpB" or "Next",paging and
            ((detail and self.group=="overlaps") or (not detail and self.page<self.pages)))
        action("refresh",self.state=="running" and "Cancel" or "Refresh",true)
        if not self.resultStrip then
            local height=detail and self.selectedHeight or self.normalHeight
            Cards.listHeight(self.list,height)
        end
        local pair=self.group=="overlaps"
        local pos=(self.page-1)*PAGE+(self.slot or 0)
        local total=self.stats and (pair and self.stats.listed or self.stats.publicRows) or 0
        for _,k in ipairs({"prev","next","fold"}) do self.btn[k]:setVisible(detail and not self.resultStrip) end
        for _,k in ipairs({"prev","next"}) do
            local b=self.btn[k]
            local text=Cards.tr(k=="prev" and (pair and "PrevPair" or "Previous") or (pair and "NextPair" or "Next"))
            b:setTooltip(text)
            b:setTitle(fit(text,b.width-16))
            b:setEnable(detail and (k=="prev" and pos>1 or k=="next" and pos<total))
        end
        if detail and not pair then
            self.btn.left:setTitle(fit(Cards.tr("Locate"),self.btn.left.width-16))
            self.btn.left:setTooltip(Cards.tr("Locate"))
        end
        if self.stats and self.stats.viewChanged then
            self.btn.refresh:setTitle(fit(Cards.tr("Rescan"),self.btn.refresh.width-16))
            self.btn.refresh:setTooltip(Cards.tr("Snapshot"))
        end
    end
    function Window:clearTarget()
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
        local key=row.a.x==row.b.x and row.a.y==row.b.y and Cards.tr("SamePoint") or tr("Estimate")
        return (state and Cards.tr(state) or key).."  /  "..source(row.a).." + "..source(row.b)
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
            self:line(tr(group).."   "..n.." / "..self.pages,nil,true)
            if #rows==0 then self:paragraph(tr("Empty")) end
            for i,row in ipairs(rows) do
                local a=row.a or row
                local id=(n-1)*PAGE+i
                local width=self.list.width-40
                local item={slot=i,id=id,row=row,accent=true,note=fit(note(row,row.status),width)}
                if row.b then item.second=fit(Cards.tr("MarkB").."   "..plain(row.b.text),width) end
                local title=id..".  "..(row.b and Cards.tr("MarkA").."   " or "")..plain(a.text)
                local tip=Layout.itemHint(details(a),row.b and details(row.b) or note(row),math.min(500,width))
                self.list:addItem(fit(title,width),item,tip)
                self.list.items[#self.list.items].height=(row.b and 3 or 2)*(self.fh+3)+10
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
        self.fh=fh
        local width=math.floor(math.min(rect.w-8,math.max(440,math.min((rect.w+16)*.55,fh*30),fh*19)))
        local height=math.min(rect.h,fh*26+100)
        Cards.bounds(self,self.x,self.y,width,height)
        local top=self:titleBarHeight()+8
        local h,g=math.max(fh+12,Theme.density().controlHeight),6
        local bottom=height-h-10
        local nav=bottom-h-g
        local extra=nav-h-g
        local b=self.btn
        Cards.row(self,{b.summary,b.symbols,b.overlaps},top,h)
        Cards.row(self,{b.prev,b.fold,b.next},extra,h)
        Cards.row(self,{b.left,b.middle,b.right},nav,h)
        Cards.row(self,{b.refresh,b.close},bottom,h)
        for _,k in ipairs({"summary","symbols","overlaps"}) do Cards.caption(b[k],tr(k)) end
        Cards.caption(b.close,tr("Close"))
        Cards.caption(b.fold,Cards.tr("Fold"))
        local y=top+h+g
        self.selectedHeight,self.normalHeight=extra-y-g,nav-y-g
        Cards.bounds(self.list,10,y,width-20,self.normalHeight)
        self.list.itemheight=fh+8
        self.baseTitle=fit(tr("Title"),width-108)
        if not self.slot then self.title=self.baseTitle end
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
        if r then title=title.."   "..point(r.a and (self.second and r.b or r.a) or r) end
        self.stripCaption=title
        Cards.fold(self,self.ui,title,function(d) self:travel(d) end,i>1,i<total,pair,function(b) self:jump(b) end)
        if pair then
            Controls.setSelected(self.resultStrip.actions[3],not self.second)
            Controls.setSelected(self.resultStrip.actions[4],self.second==true)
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
        if self.resultStrip then Cards.restore(self) elseif self.slot then self:select(nil) else self:close() end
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
                            item.row.status=state
                            item.note=fit(note(item.row,state),self.list.width-40)
                        end
                    end
                end
            end
            return
        end
        local status,s=self.job:step()
        if status=="cancelled" then self:discard("Stale");return end
        self.stats=s
        if status=="done" then
            self.state="done"
            self:show("summary",1)
        else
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
            button(k,k,10+(w+g)*(i-1),top,w,function(win) win:show(group,1) end)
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
        l.doDrawItem=function(box,py,item,alt)
            local pos=py+box:getYScroll()
            local rh=item.height or box.itemheight
            if pos+rh>0 and pos<box.height then
                local data=item.item
                local p=Cards.background(box,item,py,rh,data.slot,alt)
                local fg=data.accent and p.fgPrimary or p.fgSecondary
                box:drawText(item.text,8,py+4,fg.r,fg.g,fg.b,1,UIFont.Small)
                local yy=py+self.fh+7
                if data.second then
                    box:drawText(data.second,8,yy,fg.r,fg.g,fg.b,1,UIFont.Small)
                    yy=yy+self.fh+3
                end
                if data.note then
                    local c=data.row.status=="Separated" and p.warning or p.fgSecondary
                    box:drawText(data.note,8,yy,c.r,c.g,c.b,1,UIFont.Small)
                end
            end
            return py+rh
        end
        self:addChild(l)
        Cards.initialLayout(self)
        self:refresh()
    end
    return Window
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
