if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
function getTextManager() return {MeasureStringX=function(_,_,s)return #(s or "")*10 end,getFontHeight=function()return 10 end} end
local CanvasText=require("CML_CanvasText")
local function a(c,m)if not c then error("ASSERT "..tostring(m))end end
local function eq(x,y,m)if x~=y then error("ASSERT "..tostring(m).." "..tostring(x).." != "..tostring(y))end end
local o=CanvasText.new{x=10,y=20,text="one<br>two",style={font=UIFont.Small,scale=2,align="center",stroke=2,ink={r=1,g=0,b=0,a=1},halo={r=0,g=0,b=0,a=1},background={r=.1,g=.2,b=.3,a=.5},minZoom=2,maxZoom=8}}
eq(#o.lines,2,"line parse");eq(o.width,60,"width");a(not o:visibleAt(1),"min zoom");a(o:visibleAt(4),"visible")
local n=0;local ui={drawRect=function()n=n+1 end,drawTextZoomed=function()n=n+1 end,drawRectBorder=function()n=n+1 end};local d=o:draw(ui,4);a(d>0,"draw");a(n>10,"stroke");o:setLineColor(2,{r=0,g=1,b=0,a=1});o:update{text="a\\nb\\nc",align="right",minZoom=0,maxZoom=24};eq(#o.lines,3,"update lines");a(o.bounds.bottom>o.bounds.top,"bounds");o:setStyle{visible=false};eq(o:draw(ui,4),0,"hidden")
local Json=require("CML_Json")
local cn=Json.decode('"\\u4e2d\\u6587"')
local emoji=Json.decode('"\\ud83d\\ude00"')
local t=CanvasText.new{text=cn..emoji.."\r\nB\n",style={scale=2,wrapWidth=20,lineColors={{r=.3},{r=.7}}}}
eq(#t.lines,5,"wrapped and trailing blank")
eq(t.lines[1]..t.lines[2],cn,"Chinese preserved")
eq(t.lines[3],emoji,"surrogate pair kept")
local reds={}
t:draw({drawTextZoomed=function(_,line,x,y,scale,r) reds[#reds+1]=r end},5)
eq(reds[2],.3,"soft wrap keeps ink")
eq(reds[4],.7,"hard break advances ink")
eq(t:setPosition(11,12).bounds.left,11,"reposition")
eq(#CanvasText.parse("a<LINE>b<LiNe>c"),3,"explicit line markers")
print("P4 TEXT PASS")
