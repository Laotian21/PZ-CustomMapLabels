-- Keep the UI contract independent of the atlas calibration constants.
if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path
end
UIFont={Small=1,Medium=2}
local line=26
local tm={getFontHeight=function() return line end,MeasureStringX=function(_,f,s) return #s*7 end}
function getTextManager() return tm end
function getText(key) return key:gsub("UI_CML_Menu_","") end
local Theme=require("CML_Theme")
local Text=require("CML_TextLayout")
local Faces=require("CML_CanvasFonts")
local Picker=require("CML_StyleControls")
local seen={}
local fake={id="reed"}
function fake:measure(f,s) return #s*20 end
function fake:draw(w,f,s,x,y,scale)
    seen[s]={w=w,x=x,y=y,scale=scale}
end
Faces.resolve=function() return fake end
Faces.fit=function(face,h,f,context,s)
    assert(face==fake and h==line and f==1 and context=="ui" and type(s)=="string")
    return .5,4
end
assert(Theme.setPreferences({uiMode="modern",uiFont="reed"}))
Text.fontRevision()
local function noop() end
local widget={initialise=noop,addChild=noop,removeChild=noop,bringToTop=noop,setTooltip=noop,
    setEnable=noop,addOption=noop,setSelected=noop,drawRect=noop,drawRectBorder=noop,drawText=noop}
function widget:new(x,y,w,h,title,target,onclick)
    return setmetatable({x=x,y=y,width=w,height=h,title=title,target=target,onclick=onclick},{__index=self})
end
function widget:setX(x) self.x=x end
function widget:setY(y) self.y=y end
function widget:setVisible(v) self.visible=v end
local b=widget:new(0,0,120,36,"ABC")
Theme.paint(b)
assert(Text.measureTextWidth(1,b.title)==30)
local function draw() b:drawText(b.title,11,5,1,1,1,1,1) end
draw()
assert(seen.ABC.x==45 and seen.ABC.y==9 and seen.ABC.scale==.5)
b._cmlCaptionX=28
draw()
assert(seen.ABC.x==28 and seen.ABC.y==9)
b.title="AB<LINE>C"
draw()
assert(seen["AB C"].x==28 and seen["AB C"].y==9)
b.title="ABC"
b._cmlCaptionX=nil
draw()
assert(seen.ABC.x==45)
local page={height=134,scrollStep=56}
local h,step=Picker.paletteHeight(50,page)
assert(h>=96 and h+10+step<=page.height and step<page.scrollStep)
local footer=widget:new(0,0,220,170)
Text.attachFont(footer)
local footerTop,footerStep=100,line+4
Text.footer(footer,"ABC DEF",12,footerTop,30,2*footerStep,2,1,1,1)
assert(seen.ABC.w==footer and seen.ABC.y==footerTop+4)
assert(seen.DEF.w==footer and seen.DEF.y==footerTop+footerStep+4)
assert(seen.DEF.y+line<=footerTop+2*footerStep)

ISPanel,ISButton,ISTickBox=widget,widget,widget
CustomMapLabels=CustomMapLabels or {}
local Menu=require("CML_MapMenu")
require("CML_Options").loadTheme=noop
Menu.extend=noop
local ui=widget:new(0,0,800,600)
ui.buttonPanel=widget:new(700,530,60,48)
assert(Menu.attach(ui))
ui._cmlPacksBtn.onclick(ui)
local menu=assert(ui._cmlMenu)
menu:prerender()
assert(seen.PackLayer.w==menu and seen.LargeLabels.w==menu)
assert(seen.PackLayer.y==8+(menu.quick.PackLayer.height-line)/2+4)
menu:showTab(2)
local tick=menu.controls.masterSwitch
tick:drawText("Check",9,2,1,1,1,1,1)
assert(seen.Check.w==tick and seen.Check.x==9 and seen.Check.y==6)
line=38
Menu.sync(ui)
assert(ui._cmlMenu~=menu and ui._cmlMenu.tab==2 and not menu.visible)
assert(ui._cmlMenu.quick.PackLayer.height>=line)
print("P3.22 UI fit, explicit captions, short palette and menu reflow passed")
