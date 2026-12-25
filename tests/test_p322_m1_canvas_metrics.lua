if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
local manager={getFontHeight=function() return 10 end,MeasureStringX=function(_,_,s) return #(s or "")*10 end}
function getTextManager() return manager end
local CanvasText=require("CML_CanvasText")
local adapter={revision=7}
function adapter:metrics() return {height=29,lineHeight=38,inkTop=6,baseline=35,revision=self.revision} end
function adapter:measure(_,s) return #(s or "")*29 end
function adapter:display(_,s) return s end
local t=CanvasText.new{text="AB\nCD",adapter=adapter,style={font="Small",scale=1}}
assert(t.fontHeight==29,"atlas height contract")
assert(t.style.lineHeight==38,"atlas line-height contract")
assert(t.height==76,"line layout uses authored line height")
adapter.revision=8
adapter.metrics=function(self) return {height=30,lineHeight=40,inkTop=6,baseline=36,revision=self.revision} end
t:setStyle{align="left"}
assert(t.fontHeight==30 and t.style.lineHeight==40,"revision refreshes metrics")
local Fonts=require("CML_CanvasFonts")
local Renderer=require("CML_CanvasRenderer")
local Json=require("CML_Json")
local function near(a,b) assert(math.abs(a-b)<.0001,tostring(a).." vs "..tostring(b)) end
local height=19
function manager:getFontHeight() return height end
function getTexture()
    return {isReady=function() return true end,getWidth=function() return 2048 end,getHeight=function() return 2048 end}
end
local glyph=assert(Json.decode('"\\u529e"'))
local raw=glyph..glyph..glyph
local style={font="Small",fontId="ink",fontVersion=1,fontSize=19,lineHeight=24,anchorX=.5,anchorY=.5}
local face=assert(Fonts.resolve(style,raw))
local scale,offset=Fonts.fit(face,19,"Small","canvas",raw)
local advance=face:measure("Small",glyph)*scale
style.wrapWidth=advance*2.1
local item={id="guide",kind="text",x=100,y=100,text=raw,style=style}
local doc={items={item},revision=1}
local before=assert(Json.encode(item,{}))
local function noop() end
local api={getZoomF=function() return 13 end,getWorldScale=function() return 1 end,
    worldToUIX=function(_,x) return x end,worldToUIY=function(_,x,y) return y end}
local ui={width=400,height=300,mapAPI=api,drawRect=noop,drawRectBorder=noop,drawPolygon=noop,
    drawSubTexture=noop,drawTextZoomed=noop,setStencilRect=noop,clearStencilRect=noop}
local state={}
local function draw()
    assert(Renderer.drawLayer(ui,doc,state,{synchronous=true})==1)
    return state._cmlCanvasCache.objects[item].text
end
local plain=draw()
assert(plain.lines[1]==glyph..glyph and plain.lines[2]==glyph)
near(plain.width,advance*2)
near(plain.height,48)
near(plain.x,100-advance)
near(plain.y,76)
local batch=state._cmlCanvasCache.batch
near(batch[1][3],76+offset)
near(batch[2][3],100+offset)
near(batch[1][5],scale)
assert(Renderer.layerHits(ui,doc,state,100+advance-1,100).guide)
assert(not Renderer.layerHits(ui,doc,state,100+advance+8,100).guide)
assert(draw()==plain and not ui._cmlCanvasCache)
local rich=CanvasText.new{text=raw.."\nA",style={fontId="ink",fontVersion=1,fontSize=19,
    lineHeight=24,wrapWidth=style.wrapWidth,lineStyles={{line=2,fontId="native",fontSize=12}}}}
near(rich.width,plain.width)
near(rich.scales[1],scale)
near(rich.ys[3],48)
near(rich.scales[3],12/19)
local draws={}
rich:setPosition(10,20,2):draw({_cmlFontBatch=true,drawTextZoomed=noop,
    drawCanvasFont=function(_,a,f,line,x,y,z) draws[#draws+1]={y,z} end},13)
near(draws[1][1],20+offset*2)
near(draws[2][1],20+(24+offset)*2)
near(draws[1][2],scale*2)
height=26
assert(not Renderer.layerHits(ui,doc,state,100,100).guide)
local refreshed=draw()
assert(refreshed~=plain and refreshed.fontHeight==26)
near(refreshed.style.scale*refreshed.fontHeight,19)
assert(Renderer.layerHits(ui,doc,state,100,100).guide)
local language="EN"
Translator={getLanguage=function() return {name=function() return language end} end}
local latin=CanvasText.new{text="ABC",adapter=face,style={font="Small",fontSize=26}}
local englishWidth=latin.width
language="CN"
latin:setStyle{}
assert(englishWidth~=latin.width,"a same-height language change refreshes fitted width")
assert(draw()~=refreshed)
refreshed=draw()
assert(draw()==refreshed and Json.encode(item,{})==before)
print("P322 M1 CANVAS METRICS PASS")
