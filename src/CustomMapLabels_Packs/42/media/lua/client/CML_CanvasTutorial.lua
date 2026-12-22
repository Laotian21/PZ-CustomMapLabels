-- A read-only toolbar popup. No controller, selection or document changes.
local Util=require("CML_Packs_UIUtil")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Assets=require("CML_ThemeAssets")
local wrap=require("CML_PackGuide").wrap
local uiText=require("CML_GlyphFallback").translate
local Tutorial={}
local topics={"Start","Shape","Properties","Ink","Text","Layouts","Fonts","Leaders","Select","MapNotes","Align","Style","Share","GuidePack"}
local icons={"arrow","square","edit","eraser","callout","text","edit","arrow","select","note","measure","styles","export","layers"}
local function tr(key) return uiText("UI_CML_CanvasTutorial_"..key) end
local function live(p)
    return p.bar.popup==p and p.bar.map._cmlCanvasToolbar==p.bar
end
function Tutorial.close(bar)
    local p=bar and bar.popup
    if not p or not p.tutorial then return false end
    Util.dismissButtonHints(p.buttons)
    p:releasePopup()
    bar.popup=nil
    p:setVisible(false);bar.map:removeChild(p)
    return true
end
local function turn(p,delta)
    if not live(p) or p.dragging then return true end
    local i=math.max(1,math.min(#p.pages,p.page+delta))
    if i~=p.page then
        p.page=i
        p.prev:setEnable(i>1);p.next:setEnable(i<#p.pages)
    end
    return true
end
local function press(p,b)
    if not live(p) or p.dragging or b.detached or b.enable==false then return end
    if b.delta then turn(p,b.delta) else Tutorial.close(p.bar) end
end
local function button(p,x,w,label,delta)
    local shown=Util.truncateText(UIFont.Small,label,w-16)
    local b=ISButton:new(x,p.height-p.h-10,w,p.h,shown,p,press)
    b.delta=delta
    b:initialise();p:addChild(b)
    Util.captionHint(b,shown,label)
    Controls.paint(b,delta and "flat" or "primary")
    p.buttons[#p.buttons+1]=b
    return b
end
local function layout(p)
    local bar=p.bar
    local fh=bar.fontH
    local mw,room=Util.canvasPanelRoom(bar.map,fh)
    local w,h=math.min(810,mw),math.min(room,math.max(330,fh*15+60))
    local line=fh+5
    local start=fh+20
    local cap=math.floor((h-bar.row-30-start)/line)-1
    if cap<2 or w<270 then Tutorial.close(bar);return end
    local topic=p.pages and p.pages[p.page].topic or 1
    Util.dismissButtonHints(p.buttons)
    for _,b in ipairs(p.buttons) do b.detached=true;p:removeChild(b) end
    p.pages,p.buttons,p.page={}, {},1
    p.h,p.line,p.start=bar.row,line,start
    local longest=0
    for i,key in ipairs(topics) do
        local title=tr(key)
        local lines=wrap(tr(key.."A"),w-42)
        local second=#lines+1
        for _,text in ipairs(wrap(tr(key.."B"),w-42)) do lines[#lines+1]=text end
        if i==topic then p.page=#p.pages+1 end
        for first=1,math.max(1,#lines),cap do
            local page={topic=i,title=title,lines={}}
            for j=first,math.min(first+cap-1,#lines) do page.lines[#page.lines+1]=lines[j] end
            if first<second and second<first+#page.lines then page.breakAt=second-first+1 end
            longest=math.max(longest,#page.lines)
            p.pages[#p.pages+1]=page
        end
    end
    -- Use the same bounds for the whole lesson so paging never moves the
    -- buttons. Short translations should not cover the map with empty space.
    p:popupBounds(w,math.min(h,start+(longest+1)*line+bar.row+30))
    local third=math.floor((w-32)/3)
    p.prev=button(p,10,third,tr("Previous"),-1)
    p.next=button(p,16+third,third,tr("Next"),1)
    button(p,22+2*third,w-32-2*third,tr("Return"))
    p.prev:setEnable(p.page>1);p.next:setEnable(p.page<#p.pages)
end
local function render(p)
    if not live(p) then return end
    p:drawGrip("  "..p.page.." / "..#p.pages)
    local c=Theme.current().colors
    local page=p.pages[p.page]
    local width=p.width-28
    local accent=c.accent
    p:drawRect(14,p.start-8,width,3,.65,c.content4.r,c.content4.g,c.content4.b)
    p:drawRect(14,p.start-8,math.floor(width*p.page/#p.pages),3,1,accent.r,accent.g,accent.b)
    local size=p.bar.fontH>=24 and 24 or 16
    local iconY=p.start+math.floor((p.bar.fontH-size)/2)
    local indent=Assets.drawIcon(p,icons[page.topic],14,iconY,size,accent) and size+7 or 0
    local title=Util.truncateText(UIFont.Small,page.topic..".  "..page.title,width-indent)
    p:drawText(title,14+indent,p.start,accent.r,accent.g,accent.b,1,UIFont.Small)
    local fg=c.fgPrimary
    for i,text in ipairs(page.lines) do
        local gap=page.breakAt and i>=page.breakAt and 8 or 0
        p:drawText(text,20,p.start+i*p.line+3+gap,fg.r,fg.g,fg.b,1,UIFont.Small)
    end
end
local function swallow() return true end
function Tutorial.open(bar)
    if not bar or bar.map._cmlCanvasToolbar~=bar or bar.popup or bar.state.controller.gesture then return false end
    local p=ISPanel:new(0,0,1,1)
    p:initialise()
    p.bar,p.tutorial,p.buttons,p.layout,p.render=bar,true,{},layout,render
    p.onMouseDown,p.onMouseUp,p.onRightMouseDown,p.onRightMouseUp=swallow,swallow,swallow,swallow
    function p:onMouseWheel(d) return turn(self,d>0 and 1 or -1) end
    Controls.window(p)
    bar.makeMovable(p,"tutorial")
    bar.popup=p;bar.map:addChild(p)
    p:layout()
    if not live(p) then return false end
    if p.bringToTop then p:bringToTop() end
    return true,p
end
return Tutorial
