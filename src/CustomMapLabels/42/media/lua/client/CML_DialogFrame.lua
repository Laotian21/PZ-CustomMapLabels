-- Shared, instance-only chrome. The owner retains its UIManager/map lifetime,
-- form data and confirmation policy. No dependency on the optional expansion.
local Theme=require("CML_Theme")
local Assets=require("CML_ThemeAssets")
local Text=require("CML_TextLayout")
local Frame={}
local function box(x,y,w,h) return {x=x,y=y,w=math.max(0,w),h=math.max(0,h)} end
local function move(w,x,y)
    if w.x~=x then if w.setX then w:setX(x) else w.x=x end end
    if w.y~=y then if w.setY then w:setY(y) else w.y=y end end
end
local function size(w,x,y,ww,hh)
    move(w,x,y)
    if w.width~=ww then if w.setWidth then w:setWidth(ww) else w.width=ww end end
    if w.height~=hh then if w.setHeight then w:setHeight(hh) else w.height=hh end end
end
local function folded(w) return w.isCollapsed or w.resultStrip or w.collapsedContent or w.collapsed==true end
local function free(w)
    local s=w._cmlFrame and w._cmlFrame.spec
    return s and s.key and type(s.session)=="table" and (s.placement or "free")=="free" and not folded(w) and s
end
function Frame.invalidate(w,why)
    if w._cmlFrame then w._cmlFrame.dirty=why or true end
end
function Frame.track(w,spec)
    local f=w._cmlFrame or {spec={}}
    w._cmlFrame=f
    for k,v in pairs(spec or {}) do f.spec[k]=v end
    f.dirty=true
    return w
end
function Frame.clearSession(session)
    if type(session)=="table" then session._cmlPositions=nil end
end
function Frame.remember(w)
    local s=free(w)
    if not s or not w.x or not w.y or w._cmlFrame.disposed then return false end
    local positions=s.session._cmlPositions or {}
    s.session._cmlPositions=positions
    positions[s.key]={x=w.x,y=w.y,space=s.space or "screen"}
    return true
end
local function boundsFor(w)
    local spec=w._cmlFrame.spec
    local m=spec.session
    if spec.getBounds then return spec.getBounds(w) end
    if spec.space=="map" and m then return box(0,0,m.width,m.height) end
    local c=getCore and getCore()
    local sw=c and c.getScreenWidth and c:getScreenWidth() or m and m.width or math.max(0,w.x or 0)+w.width
    local sh=c and c.getScreenHeight and c:getScreenHeight() or m and m.height or math.max(0,w.y or 0)+w.height
    return box(0,0,sw,sh)
end
local function clamp(n,lo,hi) return math.max(lo,math.min(n,hi)) end
function Frame.clamp(w,bounds,avoid)
    local b=bounds or boundsFor(w)
    local left,top=b.x or 0,b.y or 0
    local right,bottom=left+b.w-w.width,top+b.h-w.height
    local x,y=clamp(w.x or 0,left,right),clamp(w.y or 0,top,bottom)
    local s=w._cmlFrame and w._cmlFrame.spec or {}
    for _,r in ipairs(avoid or {}) do
        local rx,ry=r.x,r.y
        if r.space and r.space~=(s.space or "screen") and s.session then
            local m=s.session
            local k=r.space=="map" and 1 or -1
            rx=rx+k*(m.getAbsoluteX and m:getAbsoluteX() or m.x or 0)
            ry=ry+k*(m.getAbsoluteY and m:getAbsoluteY() or m.y or 0)
        end
        if x<rx+r.w and x+w.width>rx and y<ry+r.h and y+w.height>ry then
            if ry+r.h+6<=bottom then y=ry+r.h+6
            elseif rx-w.width-6>=left then x=rx-w.width-6
            elseif rx+r.w+6<=right then x=rx+r.w+6
            elseif ry-w.height-6>=top then y=ry-w.height-6 end
        end
    end
    move(w,x,y)
    return b
end
function Frame.restore(w,bounds)
    local s=free(w)
    local p=s and s.session._cmlPositions and s.session._cmlPositions[s.key]
    if not p or p.space~=(s.space or "screen") then return false end
    move(w,p.x,p.y)
    Frame.clamp(w,bounds)
    return true
end
function Frame.titleHeight(w)
    local f=w._cmlFrame
    if f and f.nativeHeight and Theme.isClassic() then return f.nativeHeight(w) end
    local spec=f and f.spec or {}
    local requested=spec.headerHeight or spec.titleHeight or 0
    if type(requested)=="function" then requested=requested(w) end
    return math.max(32,requested,Text.getFontHeight(UIFont and UIFont.Small)+12)
end
local function actionLayout(w,s,pad,gap,fh)
    local entries=type(s.actions)=="function" and s.actions(w) or s.actions or {}
    local rows,rects,used=0,{},0
    local h=math.max(Theme.density().controlHeight,fh+8)
    local available=math.max(1,w.width-pad*2)
    for i=#entries,1,-1 do
        local a=entries[i]
        local full=a.title or a.text or ""
        local reserve=a.icon and 22 or 0
        local width=a.w or Text.calcButtonWidth(full,48,20+reserve)
        local shown=full
        if a.short and width>available-used then
            shown=a.short;width=Text.calcButtonWidth(shown,48,20+reserve)
        end
        width=math.min(width,available)
        if rows==0 or used+width>available then rows=rows+1;used=0 end
        local r=box(w.width-pad-used-width,w.height-pad-h-(rows-1)*(h+gap),width,h)
        r.title,r.full,r.action=shown,full,a
        rects[i]=r;used=used+width+gap
    end
    return rects,rows>0 and pad*2+rows*(h+gap)-gap or 0
end
function Frame.layout(w,bounds,avoid)
    local f=w._cmlFrame
    local s=f.spec
    local fh=Text.getFontHeight(UIFont and UIFont.Small)
    local pad=s.pad or (w.width<500 and 8 or 12)
    local gap=w.width<500 and 6 or 8
    local th=Frame.titleHeight(w)
    local closeSize=math.max(28,th-4)
    local right=w.width-pad
    local close=box(right-closeSize,2,closeSize,closeSize)
    if s.close~=false then right=close.x-gap end
    if f.native and (w.pinButton or w.collapseButton) then right=right-closeSize-gap end
    if w.infoButton and w.infoButton.getIsVisible and w.infoButton:getIsVisible() then right=right-closeSize-gap end
    local actions,footer=actionLayout(w,s,pad,gap,fh)
    footer=math.max(footer,type(s.footerHeight)=="function" and s.footerHeight(w) or s.footerHeight or 0)
    local body=box(pad,th+gap,w.width-pad*2,w.height-th-gap-footer-(footer>0 and gap or pad))
    if s.rowHeight and s.rowHeight>0 then body.h=math.floor(body.h/s.rowHeight)*s.rowHeight end
    local l={header=box(0,0,w.width,th),title=box(pad,math.floor((th-fh)/2),right-pad,fh),
        close=close,drag=box(0,0,right,th),body=body,footer=box(0,w.height-footer,w.width,footer),
        actionRects=actions,safeBounds=bounds or boundsFor(w),pad=pad,gap=gap}
    f.layout=l;f.dirty=nil
    if not folded(w) and s.placement~="docked" and s.placement~="anchored" and not w.moving and not w.dragging then
        if not f.placed then Frame.restore(w,l.safeBounds);f.placed=true end
        Frame.clamp(w,l.safeBounds,avoid)
    end
    if s.onLayout then s.onLayout(w,l) end
    return l
end
function Frame.canDrag(w,x,y)
    local f=w._cmlFrame
    if not f or not f.layout then return true end
    local d=f.layout.drag
    return x>=d.x and x<d.x+d.w and y>=d.y and y<d.y+d.h
end
-- A guard returns 'pending' only when it will call resume later. Returning
-- false vetoes the close. The owner, never this frame, saves or rolls back.
function Frame.requestClose(w,source)
    local f=w._cmlFrame
    if not f or f.disposed or f.pending then return true end
    local token={}
    f.pending=token
    local function resume(accepted)
        if f.pending~=token or f.disposed then return end
        f.pending=nil
        if accepted then
            local close=f.spec.onClose or w.close
            if close then close(w,source) end
        end
    end
    local guard=f.spec.tryClose
    if guard then
        local decision=guard(w,source,resume)
        if decision~="pending" then resume(decision==true) end
    else resume(true) end
    return true
end
function Frame.dispose(w,reason)
    local f=w and w._cmlFrame
    if not f or f.disposed then return end
    f.disposed=true;f.pending=nil
    if w.releasePopup then w:releasePopup() end
    if w.setCapture and w.javaObject then w:setCapture(false) end
    if f.spec.onDispose then f.spec.onDispose(w,reason) end
    f.spec.session=nil
end
local function closeButton(w,f,l)
    if f.spec.close==false then return end
    local b=w.closeButton
    if not b and not f.native and ISButton and w.addChild then
        b=ISButton:new(0,0,28,28,"",w,function(owner) Frame.requestClose(owner,"closeButton") end)
        b:initialise();w:addChild(b);w.closeButton=b
        b.displayBackground=false
    end
    if not b then return end
    if not f.closeOriginal then
        f.closeOriginal={x=b.x,y=b.y,w=b.width,h=b.height,render=b.render}
        b.onclick=function() return Frame.requestClose(w,"closeButton") end
        function b:render()
            if Theme.isClassic() and f.native and f.closeOriginal.render then return f.closeOriginal.render(self) end
            local c=Theme.current().colors
            local ink=self.mouseOver and c.danger or c.fgSecondary
            local x,y=math.floor((self.width-16)/2),math.floor((self.height-16)/2)
            if self.mouseOver and self.drawRect then self:drawRect(2,2,self.width-4,self.height-4,.12,ink.r,ink.g,ink.b) end
            if not Assets.drawIcon(self,"close",x,y,16,ink) and self.drawTextCentre then
                self:drawTextCentre("x",self.width/2,(self.height-Text.getFontHeight(UIFont.Small))/2,ink.r,ink.g,ink.b,1,UIFont.Small)
            end
        end
    end
    local classic=f.native and Theme.isClassic()
    local r=classic and f.closeOriginal or l.close
    local side=classic and l.header.h-2 or r.w
    size(b,r.x,r.y,side,side)
    local pin=w.pinButton or w.collapseButton
    if pin then
        local side=math.max(1,l.header.h-2)
        local x=classic and w.width-1-side or l.close.x-side-4
        local y=1
        if w.pinButton then size(w.pinButton,x,y,side,side) end
        if w.collapseButton then size(w.collapseButton,x,y,side,side) end
    end
    if w.infoButton then
        local info=w.infoButton
        f.infoX=f.infoX or info.x
        move(info,classic and f.infoX or l.title.x+l.title.w+2,classic and 1 or math.floor((l.header.h-info.height)/2))
    end
end
local function paint(w,f,l)
    local c=Theme.current().colors
    local h=w.isCollapsed and l.header.h or w.height
    Assets.drawPanel(w,0,0,w.width,h,{shadow=true,border=true})
    if Theme.isClassic() and w.drawRectBorder then
        local e=c.borderStrong;w:drawRectBorder(0,0,w.width,h,e.a,e.r,e.g,e.b)
    end
    local title=f.spec.getTitle and f.spec.getTitle(w) or w.title
    if title and w.drawText then
        local r,fg=l.title,c.fgPrimary
        if f.full~=title then
            f.full=title;f.shown=Text.truncateText(UIFont.Small,title,r.w)
        end
        w:drawText(f.shown,r.x,r.y,fg.r,fg.g,fg.b,1,UIFont.Small)
    end
    if w.drawRect and not w.isCollapsed then
        local e=c.borderStrong
        w:drawRect(l.pad,l.header.h-1,w.width-2*l.pad,1,e.a,e.r,e.g,e.b)
        if l.footer.h>0 then w:drawRect(l.pad,l.footer.y,w.width-2*l.pad,1,e.a,e.r,e.g,e.b) end
    end
end
-- The original native methods still establish and release the stencil and
-- draw joypad focus. Never call setDrawFrame: it hides the native controls.
local function invoke(w,fn,...)
    if not fn then return end
    local frame,bg=w.drawFrame,w.background
    w.drawFrame,w.background=false,false
    local ok,result=pcall(fn,w,...)
    w.drawFrame,w.background=frame,bg
    if not ok then error(result) end
    return result
end
local function attach(w,spec,native)
    Frame.track(w,spec)
    local f=w._cmlFrame
    if f.installed then return w end
    f.installed,f.native=true,native
    Text.attachFont(w)
    if native then
        f.nativeHeight=w.titleBarHeight
        w.titleBarHeight=Frame.titleHeight
        local down=w.onMouseDown
        if down and ISCollapsableWindow and down==ISCollapsableWindow.onMouseDown then
            function w:onMouseDown(x,y,...)
                if not Theme.isClassic() and not Frame.canDrag(self,x,y) then
                    if self.bringToTop then self:bringToTop() end
                    return true
                end
                return down(self,x,y,...)
            end
        end
    end
    local pre,post=w.prerender,w.render
    function w:prerender(...)
        if f.disposed then return end
        local rev,theme=Text.fontRevision(),Theme.revision()
        local b=boundsFor(self)
        local avoid=f.spec.getAvoidRects and f.spec.getAvoidRects(self)
        local changed=f.dirty or f.w~=self.width or f.h~=self.height or f.font~=rev or f.theme~=theme
            or f.sw~=b.w or f.sh~=b.h or f.collapsed~=self.isCollapsed or f.close~=self.closeButton
        local l=f.layout
        if changed then
            f.w,f.h,f.font,f.theme,f.sw,f.sh,f.collapsed=self.width,self.height,rev,theme,b.w,b.h,self.isCollapsed
            f.full=nil
            l=Frame.layout(self,b,avoid)
            closeButton(self,f,l);f.close=self.closeButton
            if self.isCollapsed and self.setMaxDrawHeight then self:setMaxDrawHeight(l.header.h) end
        elseif avoid and not self.moving and not self.dragging and free(self) then Frame.clamp(self,b,avoid) end
        if native and Theme.isClassic() then if pre then return pre(self,...) end;return end
        paint(self,f,l)
        return invoke(self,pre,...)
    end
    function w:render(...)
        if f.disposed then return end
        if native and Theme.isClassic() then if post then return post(self,...) end;return end
        local result=invoke(self,post,...)
        if native and self.resizable and not self.isCollapsed and self.drawRect then
            local e=Theme.current().colors.fgSecondary
            for i=1,3 do self:drawRect(self.width-4-i*3,self.height-4,2,2,.75,e.r,e.g,e.b) end
        end
        return result
    end
    if native or f.spec.drag then
        local function hook(name)
            local fn=w[name]
            if not fn then return end
            w[name]=function(self,...)
                local moving=self.moving or self.dragging
                local value=fn(self,...)
                if moving and free(self) then Frame.clamp(self);Frame.remember(self) end
                return value
            end
        end
        hook("onMouseUp");hook("onMouseUpOutside")
    end
    return w
end
function Frame.attachNative(w,spec) return attach(w,spec,true) end
function Frame.attachPopup(w,spec) return attach(w,spec,false) end
return Frame
