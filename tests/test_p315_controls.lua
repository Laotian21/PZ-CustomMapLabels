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
print("test_p315_controls: ok")
