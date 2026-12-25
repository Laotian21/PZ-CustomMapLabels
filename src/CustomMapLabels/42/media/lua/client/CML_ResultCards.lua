-- In-place result strip. Keep native controls (including unsaved text and
-- scroll animations) alive, and hide them while the map is being inspected.
local Layout=require("CML_TextLayout")
local Controls=require("CML_ThemeControls")
local Theme=require("CML_Theme")
local Glyph=require("CML_GlyphFallback")
local Frame=require("CML_DialogFrame")
local Cards={}
function Cards.tr(k) return Glyph.translate("UI_CML_Results_"..k) end
local function set(w,field,method,v)
    if w[field]==v then return end
    if w[method] then w[method](w,v) else w[field]=v end
end
function Cards.bounds(w,x,y,width,height)
    set(w,"x","setX",x);set(w,"y","setY",y)
    set(w,"width","setWidth",width);set(w,"height","setHeight",height)
end
function Cards.caption(b,full,short)
    local shown=Layout.fitCaption(UIFont.Small,full,short,b.width-16)
    b:setTitle(shown)
    b:setTooltip(full)
end
-- Keep each footer row together. Give short actions' spare space to longer
-- captions, leaving a usable minimum even when every caption is long.
function Cards.row(w,buttons,y,h)
    local gap=6
    local inner=w.width-20-gap*(#buttons-1)
    local equal=math.floor(inner/#buttons)
    local widths,total={},0
    for i,b in ipairs(buttons) do
        local full=b.tooltip or b.title or ""
        widths[i]=math.max(math.floor(equal*.68),Layout.calcButtonWidth(full,48,16))
        total=total+widths[i]
    end
    local x=10
    for i,b in ipairs(buttons) do
        local width=total>inner and equal or widths[i]+math.floor((inner-total)/#buttons)
        if i==#buttons then width=w.width-10-x end
        Cards.bounds(b,x,y,width,h)
        x=x+width+gap
    end
end
function Cards.listHeight(list,room)
    if list._cmlCardTheme~=Theme.revision() then
        local c=Theme.current().colors
        list.backgroundColor=Theme.copy(c.content1)
        list.borderColor=Theme.copy(c.borderSubtle)
        list.drawBorder=Theme.isClassic()
        list._cmlCardTheme=Theme.revision()
    end
    local total=0
    for _,item in ipairs(list.items or {}) do
        local h=item.height or list.itemheight
        if total+h>room then
            if total>=(list.itemheight or h)*2 or total>=room*.65 then room=total end
            break
        end
        total=total+h
    end
    set(list,"height","setHeight",math.max(1,room))
end
local function mapBounds(w,map)
    local ui=map or w.mapUI or w.ui
    local x=ui.getAbsoluteX and ui:getAbsoluteX() or ui.x or 0
    local y=ui.getAbsoluteY and ui:getAbsoluteY() or ui.y or 0
    local width,height=ui.width or 1280,ui.height or 720
    local _,bottom,half=Layout.pauseBand(ui.height and ui or {height=height},Layout.getFontHeight(UIFont.Small))
    local top=bottom and w.width+12>width/2-half and math.max(132,bottom) or 8
    local band=ui.buttonPanel
    local edge=height-12
    if band and band.y and band.y>height*.7 and band.visible~=false and (not band.isVisible or band:isVisible()) then
        edge=math.min(edge,band.y-6)
    end
    return {x=x+8,y=y+top,w=width-16,h=math.max(1,edge-top)}
end
function Cards.window(w,key)
    Controls.window(w,{key=key,session=w.ui,getBounds=mapBounds})
    local pre=w.prerender
    function w:prerender(...)
        if self.closed then return end
        if self.list and not self.isCollapsed then
            local rect=mapBounds(self)
            local fh=Layout.getFontHeight(UIFont.Small)
            local th=self:titleBarHeight()
            if self._cardW~=rect.w or self._cardH~=rect.h or self._cardTop~=rect.y or self._cardLeft~=rect.x
                or self.fh~=fh or self._cardTH~=th or self._cardTheme~=Theme.revision() then
                self._cardW,self._cardH,self._cardTop,self._cardLeft=rect.w,rect.h,rect.y,rect.x
                self._cardTH,self._cardTheme=th,Theme.revision()
                if self.resultStrip then
                    self.resultStrip.reflow=true
                    self.fh=fh
                    Cards.layoutStrip(self,self.ui)
                else
                    self:layoutCards(rect,fh)
                    Frame.invalidate(self,"cards")
                end
            end
        end
        return pre(self,...)
    end
end
function Cards.initialLayout(w)
    local b=mapBounds(w)
    w._cardW,w._cardH,w._cardTop,w._cardLeft=b.w,b.h,b.y,b.x
    w._cardTH,w._cardTheme=w:titleBarHeight(),Theme.revision()
    w:layoutCards(b,w.fh)
    if not Frame.restore(w,b) then
        Cards.bounds(w,b.x+b.w-w.width-4,b.y+math.floor((b.h-w.height)/2),w.width,w.height)
    end
    Frame.clamp(w,b)
    w._cmlFrame.placed=true
end
function Cards.dispose(w)
    for _,c in pairs(w.children or {}) do
        if type(c)=="table" then Cards.dismiss(c) end
    end
    Frame.dispose(w,"closed")
end
-- Keep the scroll animation across a width-only reflow of the same data.
function Cards.reflow(list,rebuild)
    local y=list.getYScroll and list:getYScroll()
    local from,to=list.smoothScrollY,list.smoothScrollTargetY
    if rebuild()==false then return end
    if list.setScrollHeight then
        local h=0
        for _,item in ipairs(list.items) do h=h+(item.height or list.itemheight or 0) end
        list:setScrollHeight(h)
    end
    if y and list.setYScroll then list:setYScroll(y) end
    list.smoothScrollY,list.smoothScrollTargetY=from,to
end
function Cards.button(w,x,y,width,h,title,fn,role)
    local b=Layout.newButton(x,y,width,h,Layout.truncateText(UIFont.Small,title,width-16),w,fn)
    b:initialise()
    b:setTooltip(title)
    Controls.paint(b,role or "flat")
    w:addChild(b)
    return b
end
function Cards.dismiss(c)
    local tip=c and c.tooltipUI
    if tip and tip.setVisible then
        tip:setVisible(false)
        if tip.removeFromUIManager then tip:removeFromUIManager() end
    end
    if c then c.mouseOver,c.pressed=false,false end
end
-- The map owns one native diagnostic frame. The two page controllers
-- share its title bar, drag position and tabs, but never a result list.
function Cards.diagnosticTabs(w,tab)
    w.diagTab,w.diagTabs,w.diagViews=tab,{},{}
    for _,key in ipairs({"text","full","coverage"}) do
        local id=key
        w.diagTabs[id]=Cards.button(w,10,0,110,34,Cards.tr("Tab"..id),function(win)
            if win.closed or win.resultStrip or win.diagTab==id then return end
            if id=="text" then require("CML_TextDiagnosticUI").activate(win)
            else require("CML_Coverage").activate(win,id) end
        end)
    end
end
-- Use native buttons for keyboard/joypad focus and tooltips. Render the
-- number and caption separately so the label cannot truncate the value.
function Cards.metric(b,key,value,tone,extra)
    local label=Cards.tr(key)
    b.metricValue=value~=nil and tostring(value) or "-"
    b.metricLabel,b.metricTone=label,tone
    b:setTitle("")
    b:setTooltip(label.."  "..b.metricValue..(extra and ("  /  "..extra) or ""))
    if b._metricPaint then return end
    b._metricPaint=true
    local native=b.render
    function b:render(...)
        if native then native(self,...) end
        local colors=Theme.current().colors
        local bg=(self.mouseOver and self.enable~=false) and colors.content3 or colors.content2
        local ink=colors[self.metricTone or "accent"] or colors.fgPrimary
        local note=colors.fgSecondary
        local h,w=self.height,self.width
        local fh=Layout.getFontHeight(UIFont.Small)
        self:drawRect(1,1,w-2,h-2,1,bg.r,bg.g,bg.b)
        self:drawRect(1,h-3,w-2,2,self._cmlSelected and 1 or .38,ink.r,ink.g,ink.b)
        local function line(text,y,c)
            local t=Layout.truncateText(UIFont.Small,text,w-12)
            local x=math.max(4,math.floor((w-Layout.measureTextWidth(UIFont.Small,t))/2))
            self:drawText(t,x,y,c.r,c.g,c.b,1,UIFont.Small)
        end
        line(self.metricValue,3,ink)
        line(self.metricLabel,fh+5,note)
    end
end
function Cards.metricRow(w,buttons,y)
    local h=2*w.fh+10
    local width=math.floor((w.width-38)/4)
    for i,b in ipairs(buttons) do
        Cards.bounds(b,10+(i-1)*(width+6),y,width,h)
    end
    return y+h+6
end
function Cards.diagnosticLayout(w,rect,fh)
    w.fh=fh
    local width=math.min(rect.w-8,rect.w<810 and 696 or 764)
    local height=math.min(rect.h,math.max(610,fh*26+100))
    Cards.bounds(w,w.x,w.y,width,height)
    local h=math.max(fh+12,Theme.density().controlHeight)
    local top=w:titleBarHeight()+6
    local tabs=w.diagTabs
    Cards.row(w,{tabs.text,tabs.full,tabs.coverage},top,h)
    for id,b in pairs(tabs) do
        Controls.setSelected(b,w.diagTab==id)
        Cards.caption(b,Cards.tr("Tab"..id))
    end
    return top+h+5,h
end
function Cards.changeDiagnostic(w,tab,cls)
    if not cls or w.closed then return false end
    Cards.restore(w)
    local active=w.diagTab=="text" and "text" or "map"
    local nextPage=tab=="text" and "text" or "map"
    w.diagTab=tab
    if active==nextPage then return true end
    local view={list=w.list,group=w.group,page=w.page,title=w.title,controls={}}
    w.diagViews[active]=view
    for _,c in pairs(w.children or {}) do
        if c.y and c.y>=w:titleBarHeight() and c:isVisible() and c~=w.diagTabs.text
            and c~=w.diagTabs.full and c~=w.diagTabs.coverage then
            view.controls[#view.controls+1]=c
            Cards.dismiss(c);c:setVisible(false)
        end
    end
    local ui=w.ui
    ui._cmlCoverage,ui._cmlTextDiagnostics=nil,nil
    if tab=="text" then ui._cmlTextDiagnostics=w else ui._cmlCoverage=w end
    cls.__index=cls
    setmetatable(w,cls)
    local prior=w.diagViews[nextPage]
    if prior then
        w.list,w.group,w.page,w.title=prior.list,prior.group,prior.page,prior.title
        for _,c in ipairs(prior.controls) do c:setVisible(true) end
    else
        w.group,w.page=nil,1
        w:createPane()
    end
    return true
end
function Cards.doubleClick(w,list,callback)
    local native=list.onMouseDoubleClick
    function list:onMouseDoubleClick(x,y)
        if self.isMouseOverScrollBar and self:isMouseOverScrollBar() then
            if native then return native(self,x,y) end
            return true
        end
        -- B42 supplies scroll-content coordinates to rowAt, even for a
        -- double click. Only the viewport guard needs the scroll offset.
        local sy=y+(self.getYScroll and self:getYScroll() or 0)
        if w.closed or w.list~=self or w.resultStrip or w.isCollapsed
            or x<0 or sy<0 or x>=self.width or sy>=self.height then return true end
        local index=self:rowAt(x,y)
        local row=self.items[index]
        if row then callback(w,row.item,index) end
        return true
    end
end
function Cards.diagnosticReflow(w)
    w:layoutCards(mapBounds(w),Layout.getFontHeight(UIFont.Small))
    Frame.invalidate(w,"diagnostic tab")
    Frame.clamp(w,mapBounds(w))
end
function Cards.restore(w)
    local s=w.resultStrip
    if not s then return end
    w.resultStrip=nil
    for _,b in ipairs(s.actions) do Cards.dismiss(b);b:setVisible(false) end
    set(w,"height","setHeight",s.height)
    set(w,"width","setWidth",s.width)
    set(w,"x","setX",s.x)
    set(w,"y","setY",s.y)
    w.title=s.title
    for _,c in ipairs(s.shown) do c:setVisible(true) end
    if w.layoutCards and s.reflow then w:layoutCards(mapBounds(w),Layout.getFontHeight(UIFont.Small)) end
    if w._cmlFrame then Frame.invalidate(w,"expand");Frame.clamp(w) end
end
-- Pure UI feedback. A map symbol would enter the player's notes and exports.
function Cards.drawPoint(ui,a)
    local api=ui and ui.mapAPI
    if not a or not api or not api.worldToUIX or not api.worldToUIY or not ui.drawRect then return end
    local x=math.floor(api:worldToUIX(a.x,a.y))
    local y=math.floor(api:worldToUIY(a.x,a.y))
    if x<10 or y<10 or x>=ui.width-10 or y>=ui.height-10 then return end
    ui:drawRect(x-9,y-2,19,5,.9,.05,.1,.12)
    ui:drawRect(x-2,y-9,5,19,.9,.05,.1,.12)
    ui:drawRect(x-8,y-1,17,3,1,1,.8,.28)
    ui:drawRect(x-1,y-8,3,17,1,1,.8,.28)
end
function Cards.layoutStrip(w,ui)
    local s=w.resultStrip
    local h=math.max(Layout.getFontHeight(UIFont.Small)+12,Theme.density().controlHeight)
    local top=w:titleBarHeight()+4
    local rect=mapBounds(w,ui)
    local width=math.min(s.width,rect.w)
    local count=#s.actions
    local gap=5
    local space=width-16-(count-1)*gap
    local ew=math.min(math.floor(space*.42),Layout.calcButtonWidth(Cards.tr("Expand"),84))
    local bw=math.floor((space-ew)/(count-1))
    for i,b in ipairs(s.actions) do
        local at=count==6 and ((i==5 and 6) or (i==6 and 5)) or i
        Cards.bounds(b,8+(at-1)*(bw+gap),top,at==count and ew or bw,h)
        Cards.caption(b,b.tooltip or b.title,i<=2 and (i==1 and "<" or ">") or nil)
    end
    local height=top+h+7
    local x=rect.x+rect.w-width-4
    local y=rect.y+rect.h-height-math.max(68,h+28)
    if w.diagTabs then x=rect.x+math.floor((rect.w-width)/2);y=rect.y+6 end
    Cards.bounds(w,math.max(rect.x,x),math.max(rect.y,y),width,height)
    if w._cmlFrame then Frame.invalidate(w,"fold") end
end
function Cards.fold(w,ui,title,move,prev,nextItem,pair,jump)
    local s=w.resultStrip
    if not s then
        s={width=w.width,height=w.height,x=w.x,y=w.y,title=w.title,shown={},actions={}}
        w.resultStrip=s
        for _,c in pairs(w.children or {}) do
            if c.y and c.y>=w:titleBarHeight() and c:isVisible() then
                s.shown[#s.shown+1]=c
                Cards.dismiss(c)
                c:setVisible(false)
            end
        end
        local count=pair and (w.diagTabs and 6 or 5) or 3
        local expand=Cards.tr("Expand")
        local function action(i,label,cb)
            local b=Cards.button(w,8,0,64,32,label,cb,i==count and "primary" or "flat")
            s.actions[i]=b
        end
        -- Buttons are reused between folds. Call the current strip's callbacks.
        w.resultButtons=w.resultButtons or {}
        local cache=w.resultButtons[count]
        if not cache then
            action(1,Cards.tr(pair and "PrevPair" or "Previous"),function(win) if win.resultStrip then win.resultStrip.move(-1) end end)
            action(2,Cards.tr(pair and "NextPair" or "Next"),function(win) if win.resultStrip then win.resultStrip.move(1) end end)
            if pair then
                action(3,w.diagTabs and Glyph.translate("UI_CML_TextDiag_JumpA") or Cards.tr("MarkA"),function(win) if win.resultStrip and win.resultStrip.jump then win.resultStrip.jump(false) end end)
                action(4,w.diagTabs and Glyph.translate("UI_CML_TextDiag_JumpB") or Cards.tr("MarkB"),function(win) if win.resultStrip and win.resultStrip.jump then win.resultStrip.jump(true) end end)
            end
            if count==6 then
                action(5,expand,function(win)
                    Cards.restore(win)
                    win:buttons()
                    if win.slot and win.list.ensureVisible then win.list:ensureVisible(win.slot+1) end
                end)
                action(6,Cards.tr("Ignore"),function(win) if win.resultStrip then win:toggleIgnore() end end)
            else action(count,expand,Cards.restore) end
            w.resultButtons[count]=s.actions
        else
            s.actions=cache
            for _,b in ipairs(s.actions) do b:setVisible(true) end
        end
        Cards.layoutStrip(w,ui)
    end
    s.move,s.jump=move,jump
    s.actions[1]:setEnable(prev==true)
    s.actions[2]:setEnable(nextItem==true)
    w.title=Layout.truncateText(UIFont.Small,title,w.width-108)
end
function Cards.background(box,item,y,h,active,alt)
    local c=Theme.current().colors
    local selected=active and item.index==box.selected
    local bg=selected and c.content4 or (active and item.index==box.mouseoverselected and c.content3)
        or (alt and c.content2 or c.content1)
    local inset=Theme.isClassic() and 0 or 2
    box:drawRect(inset,y+1,box.width-2*inset,h-2,1,bg.r,bg.g,bg.b)
    local edge=c.borderSubtle
    box:drawRect(8,y+h-1,box.width-16,1,math.min(.18,edge.a or .18),edge.r,edge.g,edge.b)
    if selected then
        edge=c.accent
        box:drawRect(0,y,3,h,1,edge.r,edge.g,edge.b)
    end
    return c,selected
end
return Cards
