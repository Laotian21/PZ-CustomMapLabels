-- Manual read-only inspection. No global events, automatic retries or symbol edits.
local Model=require("CML_TextDiagnostics")
local Engine=require("CML_Engine")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Layout=require("CML_TextLayout")
local Glyph=require("CML_GlyphFallback")
local Visibility=require("CML_MapVisibility")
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
            Controls.paint(b,self.group==k and "selected" or "flat")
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
    end
    function Window:discard(state)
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
    function Window:description(r,prefix)
        self:paragraph(prefix.."  "..source(r).."  /  "..point(r),true)
        self:paragraph(plain(r.text))
        self:paragraph(tr("Layer").."  "..plain(r.layer))
        self:paragraph(tr("Zoom").."  "..r.minZoom.." - "..r.maxZoom.."    "..tr("Scale").."  "..r.scale)
        self:paragraph(tr("Rotation").."  "..r.rotation.."    "..tr(r.visible and "Visible" or "Hidden"))
        if r.providerId then self:paragraph(tr(r.providerId).."  /  "..plain(r.uid)) end
    end
    function Window:show(group,n,slot)
        if self.closed or not self.job or self.state~="done" then return end
        self.group,self.page,self.slot=group,n,slot
        self:clearList()
        if group=="summary" then
            self:paragraph(tr("Scope"),true)
            for _,line in ipairs(summary(self.stats)) do self:paragraph(line) end
        else
            local rows=self:readPage()
            if not rows then return end
            if slot then
                local row=rows[slot]
                if not row then self:discard("Stale");return end
                if row.a then self:paragraph(tr(row.exact and "Duplicate" or "Estimate"),true) end
                self:description(row.a or row,"A")
                if row.b then self:description(row.b,"B") end
            else
                self:line(tr(group).."   "..n.." / "..self.pages.."   "..tr("Select"),nil,true)
                if #rows==0 then self:paragraph(tr("Empty")) end
                for i,row in ipairs(rows) do
                    local a=row.a or row
                    local id=(n-1)*PAGE+i
                    self:line(id..".  "..plain(a.text),i,true)
                    self:line(source(a).."  /  "..point(a),i)
                    if row.b then
                        self:line("B   "..plain(row.b.text),i,true)
                        self:line(source(row.b).."  /  "..point(row.b),i)
                    end
                end
            end
        end
        self:buttons()
    end
    function Window:jump(second)
        if not self.slot or self.closed then return end
        local rows=self:readPage()
        if not rows then return end
        local row=rows[self.slot]
        local target=row
        if row and row.a then target=second and row.b or row.a end
        if not target or target.userDefined~=false or target.isShared~=false then self:discard("Stale");return end
        local ok=pcall(function() assert(self.ui.mapAPI:centerOn(target.x,target.y)~=false) end)
        if ok then self:close() else self:discard("Unavailable") end
    end
    function Window:middle()
        if self.slot then self:show(self.group,self.page);return end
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
        if self.slot then self:show(self.group,self.page) else self:close() end
        return true
    end
    function Window:onMouseWheel(d)
        if not self.closed and self.list and not self.isCollapsed then self.list:onMouseWheel(d) end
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
            if not self.job:isCurrent(self.group,self.page,PAGE) then self:discard("Stale") end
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
            local b=ISButton:new(x,y,width,h,fit(tr(key),width-16),self,click)
            b:initialise()
            b:setTooltip(tr(key))
            Controls.paint(b,"flat")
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
        local y=top+h+g
        local l=ISScrollingListBox:new(10,y,self.width-20,nav-y-g)
        self.list=l
        l:initialise()
        l.itemheight=fh+8
        l.drawBorder=true
        l:setOnMouseDownFunction(self,function(win,item)
            if item and item.slot then win:show(win.group,win.page,item.slot) end
        end)
        l.doDrawItem=function(box,py,item,alt)
            local pos=py+box:getYScroll()
            local rh=box.itemheight
            if pos+rh>0 and pos<box.height then
                local p=Theme.current().colors
                local hover=item.item.slot and item.index==box.mouseoverselected
                local bg=hover and p.content4 or (alt and p.content2 or p.content1)
                local fg=item.item.accent and p.fgPrimary or p.fgSecondary
                box:drawRect(0,py,box.width,rh,1,bg.r,bg.g,bg.b)
                box:drawText(item.text,8,py+4,fg.r,fg.g,fg.b,1,UIFont.Small)
            end
            return py+rh
        end
        self:addChild(l)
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
    local w=math.floor(math.min(ui.width-24,math.max(490,fh*30)))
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
    local win=ISCollapsableWindow:new(12,y,w,h)
    setmetatable(win,cls)
    cls.__index=cls
    win.ui,win.fh,win.title,win.resizable=ui,fh,fit(tr("Title"),w-108),false
    Controls.window(win)
    win:initialise()
    win:addToUIManager()
    if win.setAlwaysOnTop then win:setAlwaysOnTop(true) end
    if win.bringToTop then win:bringToTop() end
    ui._cmlTextDiagnostics=win
    return win
end
return UI
