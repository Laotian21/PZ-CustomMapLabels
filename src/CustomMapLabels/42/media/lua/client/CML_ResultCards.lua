-- In-place result strip. Keep native controls (including unsaved text and
-- scroll animations) alive, and hide them while the map is being inspected.
local Layout=require("CML_TextLayout")
local Controls=require("CML_ThemeControls")
local Theme=require("CML_Theme")
local Glyph=require("CML_GlyphFallback")
local Cards={}
function Cards.tr(k) return Glyph.translate("UI_CML_Results_"..k) end
local function set(w,field,method,v)
    if w[method] then w[method](w,v) else w[field]=v end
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
function Cards.restore(w)
    local s=w.resultStrip
    if not s then return end
    w.resultStrip=nil
    for _,b in ipairs(s.actions) do Cards.dismiss(b);b:setVisible(false) end
    set(w,"height","setHeight",s.height)
    set(w,"x","setX",s.x)
    set(w,"y","setY",s.y)
    w.title=s.title
    for _,c in ipairs(s.shown) do c:setVisible(true) end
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
function Cards.fold(w,ui,title,move,prev,nextItem,pair,jump)
    local h=Layout.getFontHeight(UIFont.Small)+12
    local top=w:titleBarHeight()+4
    local s=w.resultStrip
    if not s then
        s={height=w.height,x=w.x,y=w.y,title=w.title,shown={},actions={}}
        w.resultStrip=s
        for _,c in pairs(w.children or {}) do
            if c.y and c.y>=w:titleBarHeight() and c:isVisible() then
                s.shown[#s.shown+1]=c
                Cards.dismiss(c)
                c:setVisible(false)
            end
        end
        local count=pair and 5 or 3
        local gap=5
        local expand=Cards.tr("Expand")
        local space=w.width-16-(count-1)*gap
        local ew=math.min(math.floor(space*.42),Layout.calcButtonWidth(expand,84))
        local bw=math.floor((space-ew)/(count-1))
        local function action(i,label,cb)
            local text=label
            if i<=2 and Layout.measureTextWidth(UIFont.Small,label)+16>bw then text=i==1 and "<" or ">" end
            local b=Cards.button(w,8+(i-1)*(bw+gap),top,i==count and ew or bw,h,text,cb,i==count and "primary" or "flat")
            b:setTooltip(label)
            s.actions[i]=b
        end
        -- Buttons are reused between folds. Call the current strip's callbacks.
        w.resultButtons=w.resultButtons or {}
        local cache=w.resultButtons[count]
        if not cache then
            action(1,Cards.tr(pair and "PrevPair" or "Previous"),function(win) if win.resultStrip then win.resultStrip.move(-1) end end)
            action(2,Cards.tr(pair and "NextPair" or "Next"),function(win) if win.resultStrip then win.resultStrip.move(1) end end)
            if pair then
                action(3,Cards.tr("MarkA"),function(win) if win.resultStrip and win.resultStrip.jump then win.resultStrip.jump(false) end end)
                action(4,Cards.tr("MarkB"),function(win) if win.resultStrip and win.resultStrip.jump then win.resultStrip.jump(true) end end)
            end
            action(count,expand,Cards.restore)
            w.resultButtons[count]=s.actions
        else
            s.actions=cache
            for _,b in ipairs(s.actions) do b:setVisible(true) end
        end
        set(w,"height","setHeight",top+h+7)
        set(w,"x","setX",math.max(8,(ui.width or 1280)-w.width-12))
        -- Stay clear of the map's bottom buttons and the centre of the map.
        set(w,"y","setY",math.max(8,(ui.height or 720)-w.height-math.max(80,h+40)))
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
    box:drawRect(0,y,box.width,h,1,bg.r,bg.g,bg.b)
    local edge=c.borderSubtle
    box:drawRect(0,y+h-1,box.width,1,1,edge.r,edge.g,edge.b)
    if selected then
        edge=c.accent
        box:drawRect(0,y,3,h,1,edge.r,edge.g,edge.b)
    end
    return c,selected
end
return Cards
