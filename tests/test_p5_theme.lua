if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local Registry=require("CML_ThemeRegistry")
local Theme=require("CML_Theme")
local def={id="author.skin",version=1,basePreset="obsidian",nameKey="UI_CML_Theme_author_skin",
    colors={accent="#123456"},assets={emblemBadge={path="media/ui/author/badge.png",width=32,height=32}}}
assert(Registry.registerPreset(def))
assert(Theme.setPreset("author.skin"))
local prefs=Theme.getPreferences()
assert(prefs.modernTheme=="obsidian" and prefs.custom and prefs.custom.community.id=="author.skin")
assert(Theme.current().id=="author.skin")
local palette=Theme.getCanvasPalette()
assert(palette.ink and palette.fill and palette.background)
assert(palette.ink.r and palette.fill.r and palette.background.r)
assert(not Theme.setPreset("missing.skin"))
assert(Theme.setPreset("atlas_light") and Theme.current().id=="atlas_light")
assert(Theme.setPreset("classic_vanilla") and Theme.isClassic())
print("P5 theme runtime passed")

-- V1 legacy metadata is preserved exactly. Each new field is validated
-- independently, including when nested in a custom preference payload.
local Store=require("CML_ThemeStore")
local Layout=require("CML_TextLayout")
local Fonts=require("CML_UIFonts")
local legacy=assert(Store.decodeTheme('{"format":"CML_THEME_V1","basePreset":"obsidian","fontProfile":"wenkai"}'))
assert(legacy.fontProfile=="wenkai" and legacy.uiFont=="native" and legacy.canvasFont=="native")
for _,ui in ipairs(Theme.data.fontIds) do
    for _,canvas in ipairs(Theme.data.fontIds) do
        legacy.uiFont,legacy.canvasFont=ui,canvas
        local decoded=assert(Store.decodeTheme(assert(Store.encodeTheme(legacy))))
        assert(decoded.uiFont==ui and decoded.canvasFont==canvas and decoded.fontProfile=="wenkai")
    end
end
for _,bad in ipairs({"../bad","other",true,{},42}) do
    assert(not Theme.setPreferences({uiFont=bad}) and not Theme.preview({canvasFont=bad}))
    assert(not Store.encodeTheme({basePreset="obsidian",canvasFont=bad}))
    assert(not Store.encodeTheme({basePreset="obsidian",uiFont=bad}))
end
local files={}
local storage={}
function storage:exists(k) return files[k]~=nil end
function storage:reader(k)
    local s=files[k]
    return {readLine=function() local t=s;s=nil;return t end,close=function() end}
end
function storage:writer(k) return {write=function(_,s) files[k]=s end,close=function() end} end
function getModStorage() return storage end
assert(Theme.setPreferences({uiMode="modern",uiFont="reed",canvasFont="ink"}))
assert(Store.save(Theme.getPreferences()))
local saved=Store.load()
assert(saved.uiFont=="reed" and saved.canvasFont=="ink")
assert(Store.saveTheme("personal_1",legacy,false))
local loaded=assert(Store.loadTheme("personal_1"))
assert(loaded.uiFont=="slate" and loaded.canvasFont=="slate" and loaded.fontProfile=="wenkai")
assert(Theme.preview({uiFont="rice",canvasFont="slate"}))
assert(Theme.getUIFont()=="rice" and Theme.getCanvasFont()=="ink")
assert(Theme.preview(nil) and Theme.getUIFont()=="reed")
assert(Theme.setPreset("classic_vanilla") and Theme.getUIFont()=="native" and Theme.getCanvasFont()=="native")
assert(Theme.setPreset("obsidian") and Theme.getUIFont()=="reed" and Theme.getCanvasFont()=="ink")

local loads,widths,native,draws,now,ready=0,0,0,0,100,false
UIFont={Small=1,Medium=2}
local tm={getFontHeight=function() return 29 end,MeasureStringX=function(_,font,s) return #s*7 end}
function getTextManager() return tm end
function getTimestampMs() return now end
local face={}
local Faces=require("CML_CanvasFonts")
local expectedScale,expectedOffset,expectedWidth
local function near(a,b) return math.abs(a-b)<.00001 end
function face:isLoading() return not ready end
function face:getLineHeight() return 38 end
function face:isSdf() return false end
function face:getWidth(s) widths=widths+1;return #s*16 end
function face:drawString(x,y,scale,text)
    assert(near(scale,expectedScale) and text=="ABC" and near(x,(100-expectedWidth)/2))
    draws=draws+1
end
AngelCodeFont={new=function(path) loads=loads+1;assert(path=="media/cmlfonts/reed/face.fnt");return face end}
local function stock() native=native+1 end
local button={width=100,title="ABC",drawText=stock}
local input={getInternalText=function() end,drawText=stock}
local map={mapAPI={},drawText=stock}
Layout.attachFont(input);Layout.attachFont(map)
assert(input.drawText==stock and map.drawText==stock and loads==0)
Theme.paint(button);Theme.paint(button)
assert(loads==0 and Layout.measureNativeWidth(1,"ABC")==21)
local events=0
Layout.attachFont(button,function() events=events+1 end)
local function draw(text) button:drawText(text,10,5,1,1,1,1,1) end
assert(Layout.measureTextWidth(1,"ABC")==21 and loads==1)
draw("ABC");assert(native==1 and draws==0)
ready=true;now=130;button:prerender()
local adapter=assert(Faces.resolve({fontId="reed",fontVersion=1},"ABC"))
expectedScale,expectedOffset=Faces.fit(adapter,29,1,"ui","ABC")
expectedWidth=48*expectedScale
assert(events==1 and near(Layout.measureTextWidth(1,"ABC"),expectedWidth))
local before=widths
for i=1,30 do draw("ABC");button:prerender();assert(near(Layout.measureTextWidth(1,"ABC"),expectedWidth)) end
assert(events==1 and widths==before and draws==30 and loads==1)
local drawString=face.drawString
-- The adapter draws in screen space. Align by the selected font's advance
-- before adding the panel's position and its own scroll offset exactly once.
local panel={drawText=stock,drawTextCentre=stock,drawTextRight=stock,
    getAbsoluteX=function() return 130 end,getAbsoluteY=function() return 210 end,
    getXScroll=function() return -8 end,getYScroll=function() return -41 end}
Layout.attachFont(panel)
local sx,sy
local baseline=181+expectedOffset-require("generated/CML_CanvasFontsData").reed.inkTop*expectedScale
function face:drawString(x,y,scale,text) sx,sy=x,y end
panel:drawTextCentre("ABC",70,12,1,1,1,1,1)
assert(near(sx,192-expectedWidth/2) and near(sy,baseline))
panel:drawTextRight("ABC",70,12,1,1,1,1,1)
assert(near(sx,192-expectedWidth) and near(sy,baseline) and widths==before and native==1)
local green=false
function face:drawString(x,y,scale,text,r,g,b,a)
    green=text=="ABC" and r==0 and g==1 and b==0 and a==.6
end
assert(Theme.preview({custom={format="CML_THEME_V1",basePreset="obsidian",accent="#00FF00"}}))
local accent=Theme.current().colors.accent
button:drawText("ABC",0,0,accent.r,accent.g,accent.b,.6,1)
assert(green and widths==before and events==1)
assert(Theme.preview(nil))
local originalButton=ISButton
ISButton={new=function(_,x,y,width,h,title,target,callback)
    return {width=math.max(width,#title*100+10),height=h,target=target,onclick=callback,
        drawText=stock,setTitle=function(self,value) self.title=value end}
end}
local label="ABC<LINE>DEF\nGHI"
local allocated=10+math.floor(5.5*16*expectedScale)
local action=Layout.newButton(0,0,allocated,42,label,button,draw)
assert(action.width==allocated and action.title==label and action.target==button and action.onclick==draw)
Theme.paint(action)
local captured
function face:drawString(x,y,scale,text) captured=text end
action:drawText(label,-400,-500,1,1,1,1,1)
assert(captured and captured=="AB..." and action.title==label)
ISButton=originalButton
face.drawString=drawString
local bad=CML_JAVA_FIXTURES and CML_JAVA_FIXTURES.EMOJI_GRIN or string.char(240,159,152,128)
draw("ABC"..bad);assert(native==2 and draws==30)
assert(Theme.preview({uiMode="classic"}));draw("ABC");assert(native==3 and Layout.measureTextWidth(1,"ABC")==21)
assert(Theme.preview(nil));draw("ABC");assert(draws==31)
function face:drawString() error("discarded") end
draw("ABC");draw("ABC");assert(native==5 and Layout.measureTextWidth(1,"ABC")==21)
print("P5 font share, legacy, drafts, classic, async reflow, local rendering and fallback passed")
