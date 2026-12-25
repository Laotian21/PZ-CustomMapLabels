if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
UIFont={Medium="Medium",Small="Small",SdfBold="Bold"}
local Fonts=require("CML_CanvasFonts")
local Project=require("CML_ProjectedFonts")
local Renderer=require("CML_LabelRenderer")
local Theme=require("CML_Theme")
local function near(a,b) assert(math.abs(a-b)<.0001,tostring(a).." != "..tostring(b)) end
local wide=pcall(string.char,256)
local function cp(n)
    if wide then return string.char(n) end
    return string.char(224+math.floor(n/4096),128+math.floor(n/64)%64,128+n%64)
end
local text=cp(0x623F)..cp(0x8F66)
local ready=false
local tiles,flat,quads,sdf,measures=0,0,{},0,0
local tex={}
function tex:isReady() return ready end
function tex:getWidth() return 2048 end
function tex:getHeight() return 2048 end
function tex:split(x,y,w,h)
    assert(x>0 and y>0 and x+w<2048 and y+h<2048)
    tiles=tiles+1
    return {page=self.page,w=w,h=h}
end
function getTexture(path)
    local page=assert(path:match("face_(%d)%.png"))
    return setmetatable({page=page},{__index=tex})
end
AngelCodeFont={new=function(path)
    return {isLoading=function() return false end,isSdf=function() return false end,
        getWidth=function() return 64 end,getLineHeight=function() return path:find("rice") and 39 or 38 end,
        drawString=function() flat=flat+1 end}
end}
local api={pan=0,iso=true}
function api:getStyleAPI() return self end
function api:getLayerByName() return self end
function api:getFillStops() return 1 end
function api:getFillZoom() return 0 end
function api:getFillRed() return 100 end
function api:getFillGreen() return 90 end
function api:getFillBlue() return 80 end
function api:getFillAlpha() return 255 end
function api:getBoolean() return false end
function api:getZoomF() return 15 end
function api:getWorldScale() return self.iso and math.sqrt(2) or 1 end
function api:worldToUIX(x,y) return self.pan+(self.iso and x-y or x) end
function api:worldToUIY(x,y) return self.iso and (x+y)/2 or y end
function api:getSymbolsAPIv2() return self end
function api:getDisplayScale() return 1 end
function api:getTextLayoutHeight() return 30 end
function api:getTextLayoutWidth() measures=measures+1;return 80 end
local ui={width=600,height=450,mapAPI=api,javaObject={},prerender=function() end}
function ui:drawTextZoomed() error("unexpected horizontal fallback") end
function ui:drawSubTexture() flat=flat+1 end
function ui.javaObject:DrawTextSdfRotated(...) sdf=sdf+1 end
function ui.javaObject:DrawPolygon(tile,...) quads[#quads+1]={tile=tile,...} end
local ctx={ui=ui,api=api,symbols=api,layers={},categories={},forceModern=true}
local function make(id,angle,ground,title)
    ctx.mapFont=id
    return Renderer.prepare({x=210,y=80,anchorX=0,anchorY=0,rotation=angle,groundOverride=ground,
        layerID="private",scale=3,explicitInk=true,r=.1,g=.2,b=.3,a=.8},title or text,nil,ctx)
end
local function render(records) return Renderer.render(ui,records,false,true) end
Theme.setPreferences({bigLabelStyle="vanilla_print"})
assert(not Renderer.available(ui) and Renderer.available(ui,true))
local rec=assert(make("reed",90,true))
assert(rec.fontId=="native" and rec.fontIssue=="loading")
local rev=Fonts.poll();ready=true;assert(Fonts.poll()>rev)
for _,id in ipairs({"reed","rice","slate","ink"}) do
    local before=tiles
    rec=assert(make(id,90,true))
    assert(rec.fontId==id and rec.props.fontId==id and tiles==before+2,id)
    local records={rec}
    quads={}
    assert(Renderer.render(ui,records)==0 and render(records)==1)
    assert(rec.ground and #quads==18 and sdf==0)
    local row=rec.rows[1]
    local run=row.run
    local scale,inset=Fonts.fit(rec.adapter,30,row.font,"map",text)
    near(run.width,64);near(row.dx,rec.vx*inset);near(row.dy,rec.vy*inset)
    near(row.scale,scale);near(row.width,64*scale);near(row.inkHeight,run.height*scale)
    near(run.baseline,rec.adapter:metrics().baseline)
    assert(run.advance==run.width and run.inkHeight==run.height and run.metricRevision)
    local mw,mh,mt,mb=Project.metrics(run,2)
    near(mw,run.width*2);near(mh,run.height*2);near(mt,run.inkTop*2);near(mb,(run.height-run.inkTop)*2)
    local q=quads[17]
    assert(q.tile.page=="0" and quads[18].tile.page=="1")
    near(q[9],.1);near(q[12],.8)
    near(q[3]-q[1],q.tile.w*row.scale/math.sqrt(2));near(q[4]-q[2],-q.tile.w*row.scale/math.sqrt(8))
    near(q[7]-q[1],q.tile.h*row.scale/math.sqrt(2));near(q[8]-q[2],q.tile.h*row.scale/math.sqrt(8))
    local l,t,r,b=Renderer.bounds(rec,ui._cmlForcedLabelFrame)
    local left,top,right,bottom=math.huge,math.huge,-math.huge,-math.huge
    for _,draw in ipairs(quads) do
        for k=1,8,2 do
            left,top=math.min(left,draw[k]),math.min(top,draw[k+1])
            right,bottom=math.max(right,draw[k]),math.max(bottom,draw[k+1])
        end
    end
    near(l,left);near(t,top);near(r,right);near(b,bottom)
    local reads=measures
    api.pan=api.pan+10;quads={};assert(render(records)==1)
    near(quads[#quads-1][1],q[1]+10);assert(tiles==before+2 and measures==reads and row.run==run)
    api.pan=api.pan+1000;assert(render(records)==0 and not Renderer.bounds(rec,ui._cmlForcedLabelFrame))
    api.pan=0
    quads={};rec=assert(make(id,0,true));assert(render({rec})==1 and rec.ground and #quads>0)
    local old=flat
    rec=assert(make(id,0,false));assert(render({rec})==1 and flat>old and not rec.ground)
    assert(tiles==before+2)
end
-- A missing native glyph or native measurement must not veto a bundled run.
local oldManager=getTextManager
function getTextManager() return {MeasureStringX=function() return 0 end} end
assert(make("ink",45,true).fontId=="ink")
getTextManager=oldManager
local originalWidget=ui.javaObject
ui.javaObject={DrawPolygon=originalWidget.DrawPolygon}
assert(make("reed",0,true).fontId=="reed" and make("ink",45,true).fontId=="ink")
assert(not make("ink",0,true,text..cp(0x9F98)))
ui.javaObject=originalWidget
local missing=assert(make("ink",45,true,text..cp(0x9F98)))
assert(missing.fontId=="native" and missing.fontIssue=="glyph")
assert(render({missing})==1 and sdf>0)
-- Fit a centered multiline title independently of its subtitle. Bounds follow
-- the actual subtitle slot, including a hidden or moved line.
ctx.mapFont="slate"
local multi=assert(Renderer.prepare({x=210,y=80,layerID="private",scale=2,anchorX=.5,anchorY=.5,
    rotation=0,groundOverride=false},text.."<br>A","West",ctx))
assert(render({multi})==1 and #multi.rows==3)
near(multi.rows[1].x,-multi.rows[1].width/2);near(multi.rows[1].y,-30.5)
local frame=ui._cmlForcedLabelFrame
local _,top,_,bottom=Renderer.bounds(multi,frame)
frame.hiddenSubs={[multi]=true}
local _,t,_,b=Renderer.bounds(multi,frame)
near(t,top);assert(b<bottom)
frame.hiddenSubs=nil;frame.aboveSubs={[multi]=true}
local _,above,_,below=Renderer.bounds(multi,frame)
assert(above<t);near(below,b)
local restore=0
function ui.javaObject:DrawPolygon() error("widget replaced") end
rec=assert(make("ink",0,true));local records={rec,onRotationFailure=function() restore=restore+1 end}
assert(render(records)==1 and restore==1 and not Renderer.bounds(rec,ui._cmlForcedLabelFrame))
assert(make("ink",0,true).fontId=="native")
function ui.javaObject:DrawTextSdfRotated() error("native projection lost") end
records={make("ink",0,true),onRotationFailure=function() restore=restore+1 end}
assert(render(records)==1 and restore==2 and not make("ink",0,true))
print("PASS four projected faces, ink bounds, pan cache, forced labels, delayed pages and native restoration")
