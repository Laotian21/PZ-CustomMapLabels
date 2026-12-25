-- Renderer effects use screen-local displacement even on a tilted map.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small",Medium="Medium",SdfBold="Bold",SdfBoldItalic="Italic"}
local R=require("CML_LabelRenderer")
local Theme=require("CML_Theme")
local Fonts=require("CML_CanvasFonts")
local now=0
function getTimestampMs() return now end
local ready=false
local pageRequests,splits,letters=0,0,{}
local tex={isReady=function() return ready end,getWidth=function() return 2048 end,getHeight=function() return 2048 end}
function tex:split() splits=splits+1;return self end
function getTexture() pageRequests=pageRequests+1;return tex end
AngelCodeFont={new=function() return {isLoading=function() return false end,isSdf=function() return false end,
    getWidth=function() return 48 end,getLineHeight=function() return 38 end,
    drawString=function(_,x,y,k,s,r,g,b,a) letters[#letters+1]={x,y,r,g,b,a,k} end} end}
local api={pan=0}
function api:getStyleAPI() return self end
function api:getLayerByName() return self end
function api:getFont() return UIFont.SdfBold end
function api:getFillStops() return 1 end
function api:getFillZoom() return 0 end
function api:getFillRed() return 100 end
function api:getFillGreen() return 90 end
function api:getFillBlue() return 80 end
function api:getFillAlpha() return 255 end
function api:getBoolean() return true end
function api:getZoomF() return 15 end
function api:getWorldScale() return 1 end
function api:worldToUIX(x,y) return self.pan+x end
function api:worldToUIY(x,y) return y*.5 end
function api:getSymbolsAPIv2() return self end
function api:getDisplayScale() return 1 end
function api:getTextLayoutHeight() return 30 end
function api:getTextLayoutWidth() return 80 end
local ui={width=600,height=450,mapAPI=api,javaObject={},prerender=function() end}
local native,draws={},{}
function ui:drawTextZoomed(s,x,y,k,r,g,b,a) native[#native+1]={s,x,y,k,r,g,b,a} end
function ui.javaObject:DrawPolygon(tile,x,y,x2,y2,x3,y3,x4,y4,r,g,b,a) draws[#draws+1]={x,y,r,g,b,a} end
function ui.javaObject:DrawTextSdfRotated(layer,text,x,y,ax,ay,angle,scale,ground,zoom,r,g,b,a)
    draws[#draws+1]={x,y,r,g,b,a}
    assert(ground)
end
local props={x=170,y=110,rotation=30,layerID="text-town",scale=3,explicitInk=true,r=.2,g=.3,b=.4,a=.75}
local function choose(style,shadow,mapFont)
    assert(Theme.setPreferences({uiMode="modern",bigLabelStyle=style,mapShadow=shadow,mapFont=mapFont or "native"}))
end
local function make()
    return {assert(R.prepare(props,"W",nil,{ui=ui,api=api,symbols=api,layers={},categories={Town=true}}))}
end
local function isShadow(call)
    return call[3]==0 and call[4]==0 and call[5]==0
end
local function render(rows,n,shadow,moving)
    draws={}
    assert(R.render(ui,rows)==1 and #draws==n)
    local face=draws[n]
    assert(face[3]==.2 and face[4]==.3 and face[5]==.4 and face[6]==.75)
    local shadows=0
    for _,call in ipairs(draws) do if isShadow(call) then shadows=shadows+1 end end
    assert(shadows==(shadow and not moving and 1 or 0))
    if shadow and not moving then
        local offset=draws[1][1]-face[1]
        assert(offset>0 and math.abs(draws[1][2]-face[2]-offset)<.00001 and draws[1][3]==0 and draws[1][6]<.75)
    elseif moving then
        assert(n==5)
        for i=1,4 do
            assert(not isShadow(draws[i]))
            assert(draws[i][1]~=face[1] and draws[i][2]~=face[2])
        end
    end
end
choose("modern_clean",true,"ink")
assert(R.available(ui))
local rows=make();assert(rows[1].fontId=="native" and rows[1].fontIssue=="loading")
local panel={drawTextZoomed=ui.drawTextZoomed}
function panel:drawSubTexture(tex,sx,sy,sw,sh,x,y,w,h,a,r,g,b) draws[#draws+1]={x,y,r,g,b,a} end
local _,_,loading=R.measureSample(panel,"W",UIFont.Medium,1,"ink")
assert(loading=="loading")
render(rows,1)
ready=true;Fonts.poll();rows=make();assert(rows[1].fontId=="ink")
render(rows,1)
choose("modern_halo",true,"ink");rows=make()
render(rows,10,true)
api.pan=15;now=10;render(rows,5,true,true)
local _,movingTop,movingRight,movingBottom=R.bounds(rows[1],ui._cmlLabelFrame)
now=159;render(rows,5,true,true)
now=160;render(rows,10,true)
local _,settledTop,settledRight,settledBottom=R.bounds(rows[1],ui._cmlLabelFrame)
assert(settledTop<movingTop and settledRight>movingRight and settledBottom>movingBottom)
local flatUI={width=ui.width,height=ui.height,mapAPI=api,javaObject={},prerender=function() end,
    drawTextZoomed=ui.drawTextZoomed}
api.pan=30;now=200
local flatProps={x=170,y=110,rotation=0,groundOverride=false,layerID="text-town",scale=3,
    explicitInk=true,r=.2,g=.3,b=.4,a=.75}
local flatRows={assert(R.prepare(flatProps,"W",nil,
    {ui=flatUI,api=api,symbols=api,layers={},categories={Town=true},mapFont="native"}))}
native={}
assert(R.render(flatUI,flatRows)==1 and #native==10)
api.pan=45;now=210;native={}
assert(R.render(flatUI,flatRows)==1 and #native==5)
local flatMovingShadows=0
for _,call in ipairs(native) do
    if call[5]==0 and call[6]==0 and call[7]==0 then flatMovingShadows=flatMovingShadows+1 end
end
assert(flatMovingShadows==0)
now=360;native={}
assert(R.render(flatUI,flatRows)==1 and #native==10)
local flatSettledShadows=0
for _,call in ipairs(native) do
    if call[5]==0 and call[6]==0 and call[7]==0 then flatSettledShadows=flatSettledShadows+1 end
end
assert(flatSettledShadows==1)
api.pan=15;now=360
choose("modern_halo",false,"native");rows=make();render(rows,9)
choose("vanilla_print",true,"ink");assert(not R.available(ui))
local ink={r=.2,g=.3,b=.4,a=.75}
local halo={r=1,g=1,b=1,a=1}
local clean={id="modern_clean",mapShadow=true}
local haloStyle={id="modern_halo",mapShadow=true}
local printStyle={id="vanilla_print"}
local pagesBefore,splitsBefore=pageRequests,splits
local w,h,issue=R.measureSample(panel,"W",UIFont.Medium,1,"ink")
assert(w>0 and h>0 and not issue)
draws,native={},{};assert(R.drawSample(panel,"W",UIFont.Medium,10,20,1,ink,halo,3,false,{style=clean,fontId="ink"})==1)
assert(#draws==1 and #native==0)
local measured,_,why=R.measureSample(panel,"W",UIFont.Medium,1,"reed")
local count,reason=R.drawSample(panel,"W",UIFont.Medium,10,20,1,ink,halo,3,false,{style=haloStyle,fontId="reed"})
assert(not why and not reason and count==10 and #letters==10 and #native==0)
assert(math.abs(measured-48*letters[10][7])<.0001 and isShadow(letters[1]) and letters[10][3]==ink.r)
assert(letters[1][1]-letters[10][1]==3.5 and math.abs(letters[1][2]-letters[10][2]-3.5)<.0001)
letters={}
assert(R.drawSample(panel,"W",UIFont.Medium,10,20,1,ink,halo,3,false,{style=haloStyle,fontId="reed",moving=true})==5)
assert(#letters==5 and not isShadow(letters[1]) and pageRequests==pagesBefore and splits==splitsBefore)
local _,_,missing=R.measureSample(panel,"W"..string.char(1),UIFont.Medium,1,"reed")
assert(missing=="missing")
local _,_,missingGlyph=R.measureSample(panel,string.char(1),UIFont.Medium,1,"ink")
assert(missingGlyph=="missing")
assert(R.drawSample(ui,"W",UIFont.Medium,10,20,1,ink,halo,3,false,{style=printStyle,fontId="ink"})==1)
assert(#draws==1 and #native==1)
local fallback,unavailable=R.drawSample(ui,"W",UIFont.Medium,10,20,1,ink,halo,3,false,{style=clean,fontId="missing"})
assert(fallback==1 and unavailable=="missing")
local _,_,pageUnavailable=R.measureSample({drawTextZoomed=ui.drawTextZoomed},"W",UIFont.Medium,1,"ink")
assert(pageUnavailable=="unavailable")
assert(#native==2)
native={}
local movingCount=R.drawSample(ui,"W",UIFont.Medium,10,20,1,ink,halo,3,false,
    {style=haloStyle,fontId="native",moving=true})
assert(movingCount==6 and #native==movingCount)
local movingShadows=0
for _,call in ipairs(native) do
    if call[5]==0 and call[6]==0 and call[7]==0 then movingShadows=movingShadows+1 end
end
assert(movingShadows==0)
native={}
local settledCount=R.drawSample(ui,"W",UIFont.Medium,10,20,1,ink,halo,3,false,
    {style=haloStyle,fontId="native"})
assert(settledCount==11 and #native==settledCount)
local settledShadows=0
for _,call in ipairs(native) do
    if call[5]==0 and call[6]==0 and call[7]==0 then settledShadows=settledShadows+1 end
end
assert(settledShadows==1)
print("PASS M3 text effects, camera settling, projected displacement and silent sample fallback")
