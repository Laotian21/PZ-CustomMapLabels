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
Theme.current=current
assert(Theme.setPreset("classic_vanilla"))
Assets.invalidate()
requests={}
assert(not Assets.drawPanel(ui,2,3,200,100,{shadow=true}))
assert(not Assets.drawBadge(ui,2,3,20))
assert(not Assets.drawIcon(ui,"badge",2,3,24))
assert(not Assets.drawToggle(ui,2,3,44,24,true))
for k in pairs(requests) do error("classic requested "..k) end
print("test_p315_controls: ok")
