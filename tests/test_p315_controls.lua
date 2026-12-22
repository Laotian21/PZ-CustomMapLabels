-- P3.15a focused contract checks. Pure ASCII and safe without ISUI.
if package and package.path then package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;" .. package.path end
local modern=true
local rendered=0
NinePatchTexture={getSharedTexture=function(key) if key=="frame.png" then rendered=rendered+1; if rendered<2 then return nil end; return {render=function() rendered=rendered+10 end} end end}
local Assets=require("CML_ThemeAssets")
local Theme=require("CML_Theme")
local ui={getAbsoluteX=function() return 10 end,getAbsoluteY=function() return 20 end,drawRect=function(self,...) self.fallback=true end,drawRectBorder=function() end}
assert(Assets.drawNinePatch(ui,"frame.png",2,3,80,40,{r=1,g=1,b=1,a=1})==false)
assert(Assets.drawNinePatch(ui,"frame.png",2,3,80,40,{r=1,g=1,b=1,a=1})==true)
assert(Theme.setPreferences({uiMode="classic"}))
assert(Assets.drawNinePatch(ui,"frame.png",2,3,80,40,{r=1,g=1,b=1,a=1})==false and ui.fallback)
local Controls=require("CML_ThemeControls")
assert(Controls.paint({},"flat") ~= nil)
assert(Theme.setPreset("obsidian"))
local key,paint
NinePatchTexture.getSharedTexture=function(k)
    return {render=function(_,x,y,w,h,r,g,b,a) key=k;paint={r,g,b,a} end}
end
Assets.drawPanel(ui,0,0,200,100,{shadow=true})
assert(key:find("frame_obsidian",1,true) and paint[1]==1 and paint[2]==1 and paint[3]==1)
local button={width=70,height=32}
Controls.paint(button,"primary")
button:prerender()
assert(button.textColor.r<.2 and key:find("btn_round",1,true))
Controls.paint(button,"light")
assert(button.backgroundColor.a==0)
button.mouseOver=true
button:prerender()
assert(paint[4]>0)
ISButton={new=function(_,x,y,w,h,t,owner,fn)
    return {width=w,height=h,initialise=function() end,onclick=fn,drawRect=function() end}
end}
local toggle=Controls.newToggle(0,0,50,30,false)
toggle:prerender()
assert(key:find("pill_track",1,true) and toggle.title=="" and not toggle:isSelected())
assert(Theme.setPreset("classic_vanilla"))
key=nil
toggle:prerender()
assert(key==nil and toggle.title=="[ ]")
toggle:setSelected(true)
assert(toggle.title=="[x]")
assert(Theme.setPreset("atlas_light"))
toggle:prerender()
assert(toggle.title=="" and key:find("pill_track",1,true))
local frames={}
NinePatchTexture.getSharedTexture=function(k)
    return {render=function() frames[#frames+1]=k end}
end
assert(Theme.setPreferences({uiMode="modern",modernTheme="obsidian",custom={
    basePreset="obsidian",customFrame=true,frameFillColor="#102030",frameBorderColor="#E0C080"
}}))
Assets.drawPanel(ui,0,0,200,100,{})
assert(#frames>=2 and frames[#frames-1]:find("frame_tintable_",1,true) and frames[#frames]:find("frame_tintable_",1,true))
-- P5.1: exercise the resolved registry shape independently of persistence.
local R=require("CML_ThemeRegistry")
local function slot(name,w,h) return {path="media/ui/artist/"..name..".png",width=w,height=h} end
local slots={ninePatchFrame=slot("paper_b42_9patch",129,129),emblemBadge=slot("badge",40,20),
    bgTexture=slot("paper",32,32),panelBackdropSprite=slot("sprite",60,120),watermark=slot("seal",48,48)}
local ref={id="artist.paper",version=1}
assert(R.registerPreset({id=ref.id,version=1,basePreset="obsidian",nameKey="UI_CML_Theme_Artist",assets=slots,panelOpacity=.8}))
local p,status=R.resolve(ref,"obsidian")
assert(status=="ok")
local current=Theme.current
Theme.current=function() return p end
local now,requests,events=0,{},{}
function getTimestampMs() return now end
local function log(k) events[#events+1]=k end
local function request(k) requests[k]=(requests[k] or 0)+1 end
local pending,incorrect,badFrame,noEdge=true,false,false,false
function getTexture(k)
    request(k)
    for name,m in pairs(slots) do
        if m.path==k then
            local w,h=m.width,m.height
            if incorrect then w=w+1 end
            return {id=name,getWidth=function() return w end,getHeight=function() return h end,
                isReady=function() return not pending end}
        end
    end
    return {id="official"}
end
NinePatchTexture.getSharedTexture=function(k)
    request(k)
    local id=k==slots.ninePatchFrame.path and "paper" or "base"
    if k:find("shadow",1,true) then id="shadow" end
    if k:find("tintable_fill",1,true) then id="fill" end
    if k:find("tintable_border",1,true) then
        if noEdge then return nil end
        id="edge"
    end
    local function extent(_,i) return i==1 and (badFrame and 90 or 96) or 16 end
    return {getColumnWidth=extent,getRowHeight=extent,isReady=function() return id~="paper" or not pending end,
        render=function(_,x,y,w,h,r,g,b,a)
            if id=="paper" and (r~=1 or g~=1 or b~=1 or a~=.8 or x~=12 or y~=23) then id="bad" end
            log(id)
        end}
end
function ui:drawTextureTiled(t,x,y,w,h,r,g,b,a)
    if x~=8 or y~=9 or w~=188 or h~=88 or r~=1 or a>=.1 then log("bad tile") end
    log(t.id)
end
function ui:drawTextureScaled(t,x,y,w,h,a,r,g,b)
    if t.id=="emblemBadge" then
        if x~=2 or y~=8 or w~=20 or h~=10 or a~=1 then log("bad badge") end
    elseif t.id~="official" and (x<8 or y<9 or x+w>196 or y+h>97 or a>.2 or b~=1) then log("overflow") end
    log(t.id)
end
local function panel(expected)
    events={}
    assert(Assets.drawPanel(ui,2,3,200,100,{shadow=true}))
    assert(table.concat(events,",")==expected,table.concat(events,","))
end
Assets.invalidate()
panel("shadow,base,official")
assert(Assets.drawBadge(ui,2,3,20) and events[#events]=="official")
pending=false
panel("shadow,base,official")
assert(Assets.drawBadge(ui,2,3,20))
for _,s in pairs(slots) do assert(requests[s.path]==1) end
now=251
panel("shadow,paper,bgTexture,panelBackdropSprite,watermark")
assert(Assets.drawBadge(ui,2,3,20) and events[6]=="emblemBadge")
panel("shadow,paper,bgTexture,panelBackdropSprite,watermark")
for _,s in pairs(slots) do assert(requests[s.path]==2) end
incorrect,badFrame=true,true
Assets.invalidate()
panel("shadow,base,official")
assert(Assets.drawBadge(ui,2,3,20) and events[#events]=="official")
incorrect,badFrame,p.customFrame,noEdge=false,false,true,true
Assets.invalidate()
panel("shadow,paper,bgTexture,panelBackdropSprite,watermark")
now,noEdge=502,false
panel("shadow,fill,bgTexture,panelBackdropSprite,watermark,edge")
p.useBgTexture=false
panel("shadow,fill,panelBackdropSprite,watermark,edge")
events={}
assert(not Assets.drawPanel(ui,2,3,10,10,{}) and #events==0)
-- The toolbar falls back to text when an icon cannot be drawn.
do
    local original=getTexture
    local path="media/ui/cml/icons/24/brush.png"
    local queued,failed,draws=true,false,0
    local texture={isReady=function() return not queued end,isFailure=function() return failed end}
    function getTexture(k) request(k); if k==path then return texture end end
    local button={}
    function button:drawTextureScaled(t,x,y,w,h,a,r,g,b)
        draws=draws+1
        assert(t==texture and x==2 and y==3 and w==24 and h==24)
        assert(a==.4 and r==.1 and g==.2 and b==.3)
        -- B42 returns no value on success.
    end
    local function icon()
        return Assets.drawIcon(button,"brush",2,3,24,{r=.1,g=.2,b=.3,a=.4})
    end
    assert(not icon() and draws==0 and requests[path]==1)
    queued,failed,now=false,true,now+250
    assert(not icon() and draws==0 and requests[path]==2)
    failed,now=false,now+249
    assert(not icon() and draws==0 and requests[path]==2)
    now=now+1
    assert(icon() and icon() and draws==2 and requests[path]==4)
    texture.getWidth=function() return 0 end
    assert(not icon() and draws==2)
    texture.getWidth=function() error("unavailable") end
    now=now+250
    assert(not icon() and draws==2)
    texture.getWidth=nil
    now=now+250
    assert(icon() and draws==3)
    button.drawTextureScaled=function() return false end
    assert(not icon())
    button.drawTextureScaled=function() error("draw failed") end
    assert(not icon())
    local track="media/ui/cml/widgets/toggle_knob_24.png"
    local rects={}
    function button:drawRect(x,y,w,h)
        assert(w>0 and h>0)
        if w==16 and h==16 then rects[#rects+1]=x end
    end
    function getTexture(k) request(k); if k==track then return texture end end
    local function switch(checked)
        return Assets.drawToggle(button,0,0,48,24,checked)
    end
    queued=true
    assert(not switch(false) and not switch(true) and requests[track]==1)
    assert(#rects==2 and rects[1]<rects[2])
    queued,failed,now=false,true,now+250
    assert(not switch(false) and requests[track]==2 and #rects==3)
    failed,now=false,now+250
    assert(not switch(true) and #rects==4)
    button.drawTextureScaled=function() return false end
    assert(not switch(true) and #rects==5)
    button.drawTextureScaled=function() end
    assert(switch(true) and #rects==5)
    function getTexture() return nil end
    assert(not switch(false) and #rects==6)
    getTexture=original
end
Theme.current=current
assert(Theme.setPreset("classic_vanilla"))
Assets.invalidate()
requests={}
assert(not Assets.drawPanel(ui,2,3,200,100,{shadow=true}))
assert(not Assets.drawBadge(ui,2,3,20))
assert(not Assets.drawIcon(ui,"badge",2,3,24))
assert(not Assets.drawToggle(ui,2,3,44,24,true))
for k in pairs(requests) do error("classic requested "..k) end

-- P3.21: native disabled text, per-instance wrapping and map-session lifetime.
do
    local Frame=require("CML_DialogFrame")
    local Fonts=require("CML_UIFonts")
    local Text=require("CML_TextLayout")
    UIFont={Small="small",Medium="medium"}
    local fh=25
    function getTextManager() return {
        getFontHeight=function() return fh end,
        MeasureStringX=function(_,font,t) return #t*9 end} end
    local count,ink,caption=0,nil,nil
    local b={title="Very long caption",width=70,height=36,enable=true,
        drawText=function(self,t,x,y,r,g,blue) count=count+1;ink=r;caption=t end,
        setEnable=function(self,v) self.enable=v;self.borderColorEnabled={};self.backgroundColorEnabled={} end}
    Controls.paint(b,"light",{short="Open"})
    local pre=b.prerender
    for _,theme in ipairs({"obsidian","atlas_dark","atlas_light","stealth","classic_vanilla"}) do
        assert(Theme.setPreset(theme));b:setEnable(false);b:prerender()
        local n=count
        b:drawText(b.title,0,0,.3,.3,.3,1,UIFont.Small)
        assert(count==n+1 and ink==b.textColor.r and ink~=.3 and caption=="Open" and b.tooltip==b.title)
        Controls.setSelected(b,true);assert(not b.enable and b._cmlButtonStyle.selected)
        b:setEnable(true);assert(b.enable and b._cmlButtonStyle.marker=="selected")
        Controls.setSelected(b,false);assert(b.prerender==pre and b.backgroundColor.a==0)
    end
    local rev=Fonts.revision();fh=28;now=now+110
    assert(Fonts.revision()>rev and Text.getFontHeight(UIFont.Small)==28)
    b.width=250;b:drawText(b.title,0,0,1,1,1,1,UIFont.Small)
    assert(caption==b.title and b.tooltip==nil)
    local m={width=800,height=600}
    local resume,closed,requests,post=nil,0,0,0
    local w={x=720,y=180,width=420,height=300,session=m,background=true,drawFrame=true,
        list=function() error("not a list") end,title="Test",titleBarHeight=function() return 26 end,
        drawRect=function() end,drawText=function() end,
        prerender=function(self) assert(self.drawFrame==Theme.isClassic());post=post+1 end,
        render=function(self) assert(self.drawFrame==Theme.isClassic());post=post+1 end,
        close=function() closed=closed+1 end}
    local spec={key="demo",session=m,space="map",rowHeight=31,actions={{title="Left",w=260},{title="Right",w=200}},
        tryClose=function(self,how,cb) requests=requests+1;resume=cb;return "pending" end}
    Controls.window(w,spec);Controls.window(w,spec)
    w:prerender();w:render();assert(post==2 and w:titleBarHeight()==26 and w.x==380)
    assert(Theme.setPreset("obsidian"));w:prerender();w:render()
    assert(w.drawFrame and w.background and w:titleBarHeight()==40 and post==4)
    local l=w._cmlFrame.layout
    assert(l.body.h%31==0 and l.actionRects[1].y~=l.actionRects[2].y)
    assert(Frame.canDrag(w,10,10) and not Frame.canDrag(w,l.close.x,10))
    Frame.requestClose(w,"closeButton");Frame.requestClose(w,"escape")
    assert(requests==1 and closed==0);resume(false);assert(closed==0)
    Frame.requestClose(w,"back");resume(true);resume(true);assert(closed==1)
    Frame.requestClose(w,"escape");Frame.dispose(w,"map");resume(true);assert(closed==1)
    local broken={x=0,y=0,width=200,height=180,drawFrame=true,background=true,
        prerender=function() error("old frame failed") end}
    Frame.attachNative(broken,{session=m,space="map"})
    assert(not pcall(broken.prerender,broken) and broken.drawFrame and broken.background)
end
print("test_p315_controls: ok")
