if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
local function noop() end
local function near(a,b) assert(math.abs(a-b)<.0001,tostring(a).." vs "..tostring(b)) end
local tm={getFontHeight=function() return 16 end,MeasureStringX=function(_,_,line) return #line*8 end}
function getTextManager() return tm end
local rects,labels,quads,flat,measures={},{},{},{},0
local function reset() rects,labels,quads,flat={},{},{},{} end
local api={pan=0}
function api:getZoomF() return 14 end
function api:getWorldScale() return self.iso and math.sqrt(2) or 1 end
function api:worldToUIX(x,y) return self.pan+(self.iso and x-y or x) end
function api:worldToUIY(x,y) return self.iso and (x+y)*.5 or y end
function api:getSymbolsAPIv2() return self end
function api:getDefaultTextLayerID() return "map" end
function api:getTextLayoutHeight() return 20 end
function api:getTextLayoutWidth(s) measures=measures+1;return #s*15 end
local ui={width=800,height=600,mapAPI=api,javaObject={},drawPolygon=noop,drawRectBorder=noop,setStencilRect=noop,clearStencilRect=noop}
function ui:drawTextZoomed(...) labels[#labels+1]={...} end
function ui:drawRect(...) rects[#rects+1]={...} end
function ui.javaObject:DrawTextSdfRotated(...) labels[#labels+1]={...} end
function ui.javaObject:DrawPolygon(tile,...) quads[#quads+1]={tile=tile,...} end
local ready=false
local tex={isReady=function() return ready end,getWidth=function() return 2048 end,getHeight=function() return 2048 end}
function tex:split(x,y,w,h) return {w=w,h=h} end
function getTexture() return tex end
AngelCodeFont={new=function()
    return {isLoading=function() return false end,isSdf=function() return false end,
        getWidth=function(_,s) return #s*17 end,getLineHeight=function() return 38 end,
        drawString=function(_,x,y,scale,line) flat[#flat+1]=line end}
end}
local T=require("CML_CanvasText")
local R=require("CML_CanvasRenderer")
local F=require("CML_CanvasFonts")
local J=require("CML_JsonCodec")
local t=T.new{text="ABCDE\n\nZ",style={bold=true,underline=true,strike=true,wrapWidth=17,
    fontSize=16,lineStyles={{line=1,ink="#FF0000"},{line=3,bold=false,fontSize=24,ink="#00FF00"}}}}
assert(#t.lines==5 and t.lines[1]=="AB" and t.lines[4]=="")
assert(t.runs[1].bold>0 and t.runs[3].bold==0)
t:setPosition(20,30,1.5);t:draw(ui,14)
assert(#rects==8 and #labels==8)
near(rects[1][3],(16+.72)*1.5);near(rects[1][2]+rects[1][4],30+24)
assert(rects[1][6]==1 and rects[1][7]==0 and rects[7][7]==1 and rects[7][6]==0)
assert(rects[7][4]>rects[1][4])
t:setStyle({bold=false});near(t.widths[1],16)
t:setStyle({bold=true});near(t.widths[1],16.72)
local tight=T.new{text="X\nY",style={lineHeight=6,underline=true}}
assert(tight.height==22,"compressed last row rule escaped its bounds")
reset()
t=T.new{text="A B",style={layout="vertical",underline=true,strike=true,shadow={strength=.5},halo="#FF0000",stroke=1}}
t:draw(ui,12)
assert(#rects==6 and rects[1][3]<rects[1][4] and rects[1][1]>rects[2][1])
near(rects[1][4],16)
local function item(style,text) return {id="d",kind="text",style=style,x=250,y=150,text=text or "AB"} end
local style={rotation=90,bold=true,underline=true,strike=true,anchorX=.5,fontSize=20,ink="#FF0000"}
local it=item(style)
local doc={items={it}}
-- The display list only reserves a camera guard band at 48+ objects.
for i=2,48 do doc.items[i]={id="off"..i,kind="text",style={minZoom=20},text="x",x=50,y=50} end
reset()
assert(R.draw(ui,doc)==1 and #labels==2 and #quads==2)
near(labels[2][4],165.45);near(labels[1][4],164.55)
local q=quads[1]
near(q[1],268.9);near(q[2],165.45);near(q[4],134.55)
assert(q[9]==1 and q[10]==0 and R.hitTest(ui,doc,269,134.6,0)==it)
local before=measures
api.pan=10;reset();assert(R.draw(ui,doc)==1 and measures==before)
near(quads[1][1],278.9)
api.pan=0;api.iso=true;style.matchPerspective=true;doc.revision=1;reset()
assert(R.draw(ui,doc)==1 and #quads==2 and labels[1][9])
near(quads[1][3]-quads[1][1],30.9)
near(quads[1][4]-quads[1][2],-30.9/2)
api.iso=false
local bundled={fontId="reed",fontVersion=1,italic=true,underline=true,
    lineStyles={{line=2,fontId="native"}}}
local bad=assert(J.decode('"\\ue001"'))
local mixed=item(bundled,"AB\nCD\n"..bad.."F")
local guide={items={mixed}}
local ok,reason=T.canItalic(ui,bundled,mixed.text)
assert(not ok and reason=="loading",tostring(reason))
reset();assert(R.draw(ui,guide)==1 and #flat==1 and #labels==2 and #quads==0)
ready=true;F.poll()
assert(T.canItalic(ui,bundled,mixed.text))
assert(not T.canItalic(ui,{fontId="native",fontVersion=1},"A") and not T.canItalic(ui,bundled,bad))
reset();assert(R.draw(ui,guide)==1 and #quads==2 and #rects==3 and #labels==2)
assert(labels[1][1]=="CD" and labels[2][1]:sub(-1)=="F")
q=quads[1]
assert(q.tile and q[1]>q[7] and q[2]==q[4])
near((q[1]-q[7])/(q[8]-q[2]),.2)
local l,u,r,b=R.itemBounds(ui,mixed)
for _,quad in ipairs(quads) do
    for i=1,8,2 do
        assert(quad[i]>=l-.001 and quad[i]<=r+.001 and quad[i+1]>=u-.001 and quad[i+1]<=b+.001)
    end
end
local polygon=ui.javaObject.DrawPolygon
ui.javaObject.DrawPolygon=function() error("runtime polygon unavailable") end
reset();assert(R.draw(ui,guide)==1 and #flat==1 and flat[1]=="AB" and #labels==2)
assert(not T.canItalic(ui,bundled,"A"))
ui.javaObject.DrawPolygon=nil;ui.drawPolygon=nil
reset();R.invalidate(ui);assert(R.draw(ui,guide)==1 and #flat==1 and #labels==2 and #rects==3)
local strokes=0
function ui:drawLine() strokes=strokes+1 end
reset();assert(R.draw(ui,doc)==1 and #labels==2 and strokes==2)
ui.javaObject.DrawPolygon=polygon;ui._cmlBadPolygon=nil
bundled.rotation=30;guide.revision=1
reset();assert(R.draw(ui,guide)==1 and #quads==5 and #labels==2)
-- A note's background reaches the polygon API before its first glyph.
-- A failed quad must not swallow the text of the current or later rows.
mixed.kind="note";guide.revision=2
ui.javaObject.DrawPolygon=function() error("projection context lost") end
reset();assert(R.draw(ui,guide)==1 and #labels==3,"failed background dropped text")
print("P3.23 decorations, mixed italic fallback, rotated and isometric bounds OK")
