if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
local function noop() end
local function near(x,y) assert(math.abs(x-y)<.001,tostring(x).." vs "..tostring(y)) end
function getTextManager() return {getFontHeight=function() return 16 end,MeasureStringX=function(_,_,s) return #s*8 end} end
local R=require("CML_CanvasRenderer")
local api={pan=0}
function api:getZoomF() return 14 end
function api:getWorldScale() return self.iso and math.sqrt(2) or 1 end
function api:worldToUIX(x,y) return self.pan+(self.iso and x-y or x) end
function api:worldToUIY(x,y) return self.iso and (x+y)/2 or y end
function api:getSymbolsAPIv2() return self end
function api:getDefaultTextLayerID() return "map" end
function api:getTextLayoutHeight() return 20 end
function api:getTextLayoutWidth(line) return #line*15 end
local ui={width=400,height=300,javaObject={},mapAPI=api,drawRect=noop,drawRectBorder=noop,drawPolygon=noop,
    drawTextZoomed=function() error("lost rotation") end,setStencilRect=noop,clearStencilRect=noop}
local labels,quads={},{}
function ui.javaObject:DrawTextSdfRotated(...) labels[#labels+1]={...} end
function ui.javaObject:DrawPolygon(tex,...) quads[#quads+1]={tex=tex,...} end
local t={id="a",kind="text",text="AB\nC",x=100,y=100,style={rotation=90,anchorX=.5,anchorY=0,
    lineStyles={{line=1,fontSize=20,ink="#FF0000",bold=true},{line=2,fontSize=10,ink="#00FF00"}}}}
local doc={items={t}}
local ok,why=R.canDisplay(ui,t);assert(ok,tostring(why))
assert(R.draw(ui,doc)==1 and #labels==3)
local a,b=labels[2],labels[3]
assert(a[1]=="map" and a[2]=="AB" and a[7]==90 and a[11]==1 and b[12]==1)
near(a[3],100);near(a[4],115.45);near(a[8],1);near(b[8],.5)
assert(R.hitTest(ui,doc,108,100,0)==t)
local l,u,h,v=R.itemBounds(ui,t,doc);near(l,100);near(u,84.55);near(v,115.45)
local tex={ready=false,isReady=function(self) return self.ready end}
local def={getTexturePath=function() return "media/ui/LootableMaps/map_apple.png" end,getWidth=function() return 20 end,getHeight=function() return 10 end}
MapSymbolDefinitions={getInstance=function() return {getSymbolById=function(_,id) if id=="Apple" then return def end end} end}
local reads=0
function getTexture(path) reads=reads+1;assert(path==def:getTexturePath());return tex end
local icon={id="b",kind="icon",symbolId="Apple",x=170,y=100,style={scale=2,rotation=90,ink="#00FF00"}}
local guide={items={icon}}
local state={}
local personal=ui._cmlCanvasCache
local failure
local opts={onFailure=function(item,reason) assert(item==icon);failure=reason end}
assert(R.drawLayer(ui,guide,state,opts)==1 and failure=="icon" and #quads==3)
assert(ui._cmlCanvasCache==personal and state._cmlCanvasCache~=personal)
tex.ready=true
assert(R.drawLayer(ui,guide,state,opts)==1 and quads[4].tex==tex)
near(quads[4][1],160);near(quads[4][2],120);near(quads[4][10],1)
assert(R.canDisplay(ui,icon));l,u,h,v=R.itemBounds(ui,icon);near(l,160);near(u,80);near(h,180);near(v,120)
local outside={kind="icon",symbolId="Apple",x=-5000,y=-5000,style={}}
assert(R.canDisplay(ui,outside) and R.itemBounds(ui,outside)==-5010)
local bad={kind="icon",symbolId="../file",x=80,y=80,style={}}
local before=reads
ok,why=R.canDisplay(ui,bad);assert(not ok and why=="icon" and reads==before)
assert(R.hitTest(ui,{items={bad}},80,80,0)==bad)
local hide=true
local function filter(item) return not hide end
R.setFilter(ui,filter,1);assert(R.draw(ui,guide)==0 and not R.hitTest(ui,guide,170,100,0))
assert(R.drawLayer(ui,guide,state)==1)
hide=false;R.setFilter(ui,filter,2);assert(R.hitTest(ui,guide,170,100,0)==icon)
api.iso=true;icon.style.matchPerspective=true;guide.revision=2
assert(R.draw(ui,guide)==1);assert(R.hitTest(ui,guide,70,135,0)==icon)
l,u,h,v=R.itemBounds(ui,icon);assert(not R.hitTest(ui,guide,l+1,u+1,0))
t.style.matchPerspective=true;doc.revision=2
R.draw(ui,doc);assert(labels[#labels][9]==true)
ui.javaObject.DrawTextSdfRotated=nil
ok,why=R.canDisplay(ui,t);assert(not ok and why=="projection")
print("PASS canvas projection, symbol lookup, picking, layer isolation and filter")
