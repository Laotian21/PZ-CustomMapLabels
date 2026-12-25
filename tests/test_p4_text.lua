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
local F=require("CML_GlyphFallback")
local orig=Json.decode('"\\u9009\\u62e9"')
local alt=Json.decode('"\\u9078\\u64c7"')
local layer=Json.decode('"\\u56fe\\u5c42"')
local counts=0
local tm={getFontHeight=function() return 12 end,MeasureStringX=function(_,font,s)
    counts=counts+1
    if font=="Small" and (s==orig:sub(1,#orig/2) or s==orig:sub(1+#orig/2) or s==layer:sub(1,#layer/2)) then return 0 end
    return 12*#s
end}
getTextManager=function() return tm end
eq(#CanvasText.parse("a\r\nb<br>c"),3,"source line count")
eq(counts,0,"unwrapped source parser does not measure rows")
getText=function(key,v) return v or orig end
local key="UI_CML_BoardBar_select"
eq(F.translate(key),alt,"missing glyphs")
local probes=counts
eq(F.translate(key),alt,"cached title");eq(counts,probes,"no hot-frame glyph remeasurement")
eq(F.translate(key,orig..emoji.." 2"),alt..emoji.." 2","replaced caption and intact surrogate")
eq(F.translate("MapLabel_example"),orig,"native label data untouched")
eq(F.display(orig,"Medium"),orig,"font with glyphs wins")
local e=CanvasText.new{text=orig,style={font=UIFont.Small}}
eq(e.text,orig,"editor source untouched");eq(e.lines[1],alt,"displayed note")
local widget=CanvasText.new{text="abcd\nz",style={wrapWidth=24,ink={r=.2,g=.6},lineColors={["1"]={r=.7}},
    background={r=.4,a=.8},backgroundBorder={g=.5},halo={a=1},stroke=1}}
local box,layout,initial=widget.bounds,widget.lines,counts
local passes,edges=0,0
local screen={drawRect=function() end,drawRectBorder=function(_,x,y,w,h,a,r,g)
    edges=edges+1
    eq(a,.8,"border inherits alpha");eq(r,.4,"border inherits red");eq(g,.5,"border override")
end,drawTextZoomed=function(_,line,x,y,scale,r,g)
    passes=passes+1
    if passes%9==0 then
        eq(r,line=="z" and .2 or .7,"resolved ink");eq(g,.6,"inherited ink")
    end
end}
for i=1,50 do
    widget:setPosition(i,i*2)
    eq(widget:draw(screen,4),27,"all halo samples and fills")
end
eq(passes,1350,"draw calls");eq(edges,50,"borders")
eq(widget.bounds,box,"reused bounds");eq(box.right,74,"updated right");eq(box.bottom,142,"updated bottom")
widget:update{x=3,y=5,align="right",ink={r=.8,g=.9},stroke=0,lineHeight=17}
widget:setText("abcd\nz")
eq(widget.lines,layout,"layout reused");eq(counts,initial,"no repeat width probes")
eq(box.bottom,56,"new line spacing")
local shown={}
local plain={drawText=function(_,line,x,y,r,g) shown[#shown+1]={x=x,y=y,r=r,g=g} end}
widget:setLineColor(1,{r=.1})
eq(widget:draw(plain,4),3,"plain fallback")
eq(shown[2].r,.1,"numeric key wins");eq(shown[2].g,.9,"fallback ink refreshed")
eq(shown[3].x,15,"right aligned");eq(shown[3].y,39,"spacing")
widget:setLineColor(1,nil);shown={};widget:draw(plain,4)
eq(shown[1].r,.7,"string override restored")
widget:setStyle{lineColors={},wrapWidth=48}
eq(#widget.lines,2,"wrap invalidation")
widget:setStyle{scale=2}
eq(#widget.lines,3,"scale invalidation")
widget:setText("x");eq(#widget.lines,1,"text invalidation")
widget:setStyle{font="Medium"};eq(widget.style.lineHeight,17,"fixed line height")
local oldLayout=widget.lines
local other={getFontHeight=function() return 12 end,MeasureStringX=function() return 20 end}
getTextManager=function() return other end
widget:setStyle{align="center"}
a(widget.lines~=oldLayout,"text manager change");eq(widget.width,40,"font reloaded")
e:setText(orig);eq(e.lines[1],orig,"glyph fallback refreshed")
other.getFontHeight=function() return 16 end
e:setStyle{align="left"};eq(e.height,18,"automatic line height refresh")
getTextManager=function() return {MeasureStringX=function() return 0 end} end
eq(F.translate(key),orig,"no usable fallback")
getTextManager=function() return {MeasureStringX=function() return 12 end} end
eq(F.translate(key),orig,"replacement fonts win")
local language="CN"
Translator={getLanguage=function() return {name=function() return language end} end}
local reused={getFontHeight=function() return 19 end}
function reused:MeasureStringX(_,s)
    return language=="CN" and (s==orig:sub(1,#orig/2) or s==orig:sub(1+#orig/2)) and 0 or 12
end
getTextManager=function() return reused end
eq(F.translate(key),alt,"Chinese font without the original glyph")
language="EN"
eq(F.translate(key),orig,"same text manager invalidates cached glyph substitution on language change")
print("P4 TEXT PASS")
