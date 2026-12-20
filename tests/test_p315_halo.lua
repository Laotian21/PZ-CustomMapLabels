if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
UIFont={Medium="M",Small="S",SdfBold="B"}
local now=100
function getTimestampMs() return now end
local Theme=require("CML_Theme")
local ThemeData=require("CML_ThemeData")
local R=require("CML_LabelRenderer")
local passed=0
local function eq(a,b,msg)
    if a~=b then error(msg.." expected="..tostring(b).." got="..tostring(a)) end
    passed=passed+1
end
local function near(a,b,msg) eq(math.abs(a-b)<.0001,true,msg) end
local layer={}
function layer:getFillStops() return 2 end
function layer:getFillZoom(i) return 10+i*2 end
function layer:getFillRed(i) return 255*i end
function layer:getFillGreen(i) return 51 end
function layer:getFillBlue(i) return 255*(1-i) end
function layer:getFillAlpha(i) return self.pin and 255 or i*255 end
local pinned={pin=true}
for k,v in pairs(layer) do pinned[k]=v end
local api={zoom=11,reads=0,calls=0,tx=0,ty=0,show=true}
function api:getZoomF() return self.zoom end
function api:getBoolean(k) return self.show end
function api:getStyleAPI() return self end
function api:getLayerByName(id)
    self.reads=self.reads+1
    if id=="cml-always-text-town" then return pinned end
    if id=="text-town" then return layer end
end
function api:worldToUIX(x,y)
    self.calls=self.calls+1
    if self.broken then return x+y-x*y/1000 end
    if self.iso then return x-y+self.tx end
    return x+self.tx
end
function api:worldToUIY(x,y)
    self.calls=self.calls+1
    if self.broken then return 20 end
    if self.iso then return (x+y)*.5+self.ty end
    return y+self.ty
end
local ui={width=400,height=200,mapAPI=api,prerender=function() end}
function ui:drawTextZoomed(text,x,y,s,r,g,b,a,font)
    self.last={text=text,x=x,y=y,s=s,r=r,g=g,b=b,a=a,font=font}
    if self.trace then self.trace[#self.trace+1]=self.last end
end
local ctx={api=api,layers={},categories=Theme.getPreferences().haloCategories}
local function label(x,y,id,rotation,scale,title,sub)
    return R.prepare({x=x,y=y,layerID=id or "text-town",rotation=rotation,scale=scale or 3,inherit=true},title or "A",sub,ctx)
end
eq(R.available(ui),true,"default halo")
local vanillaInk,vanillaHalo,vanillaWidth=R.resolveStyle(ThemeData.bigLabelStyles.modern_halo,"vanilla",{r=.2,g=.3,b=.4,a=1},false)
eq(vanillaInk.r,.2,"vanilla follows map color")
near(vanillaHalo.r,245/255,"vanilla halo")
eq(vanillaWidth,.105,"standard thickness")
local modInk,modHalo,modWidth=R.resolveStyle(ThemeData.bigLabelStyles.modern_halo,"mod",{r=.2,g=.3,b=.4,a=1},false)
eq(modInk.r,22/255,"mod profile color")
eq(modHalo.g,244/255,"mod halo color")
eq(modWidth,.105,"mod standard thickness")
local explicit=R.resolveStyle(ThemeData.bigLabelStyles.modern_halo,"mod",{r=.9,g=.1,b=.2,a=.8},true)
eq(explicit.r,.9,"explicit ink priority")
Theme.setPreferences({uiMode="classic"})
eq(R.available(ui),false,"classic")
Theme.setPreferences({uiMode="modern"})
eq(label(1,1,"text-place"),nil,"default excludes POI")
eq(label(1,1,"unknown"),nil,"unknown layer")
eq(label(1,1,nil,-.0001),nil,"small rotation")
eq(label(1,1,nil,90),nil,"rotation")
eq(api.reads,0,"native rows skip style lookup")
ctx.categories.POI=true
eq(label(1,1,"text-place"),nil,"missing fill layer")
local town=label(60,40)
local isWide,cjk=pcall(string.char,20013)
if not isWide or string.byte(cjk,1)~=20013 then cjk=string.char(228,184,173) end
local multi=label(100,100,nil,360,4,cjk.."<br>West\\nPoint<LINE>"..cjk,"Riverside")
eq(#multi.rows,5,"multiline plus subtitle")
eq(multi.rows[1].font,UIFont.Medium,"Chinese font")
eq(multi.rows[2].font,UIFont.SdfBold,"Latin font")
eq(multi.rows[5].font,UIFont.Small,"subtitle font")
eq(multi.rows[1].height,32,"personal scale")
eq(#label(1,1,nil,0,3,"A","A").rows,1,"duplicate subtitle")
eq(api.reads,2,"style lookup cached per layer")
local records={town,label(430,40)}
for i=1,1200 do records[#records+1]=label(1000+i*50,3000+i) end
local function render(count,reason)
    api.calls=0
    eq(R.render(ui,records),count,reason)
    return ui._cmlLabelFrame
end
local frame=render(1,"first frame")
eq(frame.directions,8,"initial quality")
eq(frame.calls,9,"Latin halo and fill")
near(ui.last.r,.5,"map color")
near(ui.last.a,.5,"fade")
eq(api.calls<=12,true,"early culling")
local base=frame.base
api.tx=-30
frame=render(2,"pan into edge")
eq(frame.base,base,"reuse candidate list")
eq(api.calls<=12,true,"bounded moving projections")
eq(frame.directions,4,"moving quality")
now=249
frame=render(2,"settling")
eq(frame.directions,4,"149ms")
eq(api.calls,6,"static projection probes only")
now=250
frame=render(2,"settled")
eq(frame.directions,8,"150ms")
api.iso=true;api.tx=25
frame=render(1,"isometric")
near(town.sx,45,"isometric x")
near(town.sy,50,"isometric y")
eq(api.calls<=12,true,"bounded isometric projections")
api.iso=false;api.tx=0;api.zoom=10
render(0,"fully faded")
local pin=label(30,60,"cml-always-text-town")
records={pin}
render(1,"no fade layer")
near(ui.last.a,1,"pinned opacity")
pin.inherit=false;pin.r=.3;pin.g=.4;pin.b=.6;pin.a=.7
api.zoom=12
render(1,"custom ink")
near(ui.last.r,.3,"custom red")
near(ui.last.a,.7,"custom alpha")
records={multi}
now=now+150
frame=render(1,"five lines")
eq(frame.rows,5,"draw all rows")
eq(frame.calls,47,"two CJK bold strokes")
records={label(510,40)}
render(0,"outside narrow viewport")
ui.width=520
render(1,"resize invalidates cache")
records={label(560,40)}
render(0,"far edge")
api.tx=-30
render(1,"partially visible label enters cached viewport")
api.tx=-1000
render(0,"large jump invalidates cache")
-- One context per sync, as in Engine.sync. Keep the same layer and change only style.
api.tx=0
api.zoom=11
local function styled(style,source,explicitInk,scale,subtitle,inherit)
    local props={x=40,y=60,layerID="text-town",scale=scale or 3,source=source,
        explicitInk=explicitInk,r=.9,g=.85,b=.8,a=explicitInk and .6 or 1,inherit=inherit~=false}
    local rec=R.prepare(props,"A",subtitle,{api=api,layers={},categories=ctx.categories,style=style})
    records={rec}
    ui.trace={}
    local f=render(1,"styled frame")
    return rec,f
end
local style=Theme.copy(ThemeData.bigLabelStyles.modern_halo)
eq(ThemeData.validProfiles(style.sourceProfiles),true,"RGB profiles")
local rec=styled(style,"mod")
near(ui.last.r,22/255,"mod foreground")
near(ui.last.a,.5,"mod layer fade")
near(ui.trace[1].a,.94*.5,"mod halo fade")
near(ui.trace[1].g,244/255,"mod halo green")
style.splitModAndVanilla=false
rec=styled(style,"mod")
near(ui.last.r,.5,"shared follows map")
near(ui.trace[1].a,.92*.5,"shared vanilla alpha")
style.sourceProfiles.vanilla.followMapColor=false
style.sourceProfiles.vanilla.textColor="#ABCDEF"
rec=styled(style,"mod")
near(ui.last.b,239/255,"shared manual override")
near(ui.trace[1].r,23/255,"light on light protection")
style.sourceProfiles.vanilla.haloColor="#123456"
rec=styled(style,"vanilla",true)
near(ui.trace[1].g,52/255,"retain manual dark edge")
near(ui.last.r,.9,"explicit ink on shared track")
near(ui.last.a,.3,"explicit alpha times map fade")
style.splitModAndVanilla=true
style.sourceProfiles.mod.followMapColor=true
rec=styled(style,"mod",false,nil,nil,false)
near(ui.last.g,.85,"follow fixed color mode")
rec=styled(style,"mod")
near(ui.last.g,.2,"follow native layer")
rec=styled(style,"mod",true)
near(ui.trace[1].b,38/255,"reverse light mod contour")
near(ui.trace[1].a,.92*.3,"reverse contour opacity")
for preset,k in pairs({none=0,thin=.075,standard=.105,bold=.145}) do
    style.haloThicknessPreset=preset
    rec,frame=styled(style,"mod",false,3,"B")
    near(rec.rows[1].radius,24*k,"title radius "..preset)
    near(rec.rows[2].radius,24*k*.55,"subtitle radius "..preset)
    eq(frame.calls,k==0 and 2 or 2*(frame.directions+1),"draw budget "..preset)
    eq(#ui.trace,frame.calls,"true draw count "..preset)
end
style.haloThicknessPreset="bold"
rec=styled(style,"mod",false,8,"B")
near(rec.rows[1].radius,5,"radius cap")
near(rec.rows[2].radius,2.75,"subtitle after cap")
local sample={trace={},drawTextZoomed=ui.drawTextZoomed}
local light=ThemeData.color("#FFFFFF",.6)
eq(R.drawSample(sample,"A",UIFont.SdfBold,10,20,1.5,light,rec.halo,5,false),9,"sample settled strokes")
near(sample.trace[1].r,23/255,"sample light protection")
near(sample.trace[1].a,.92*.6,"sample contour opacity")
near(sample.trace[5].x,5,"sample main radius")
near(sample.last.x,10,"sample placement")
near(sample.last.s,1.5,"sample scale")
near(sample.last.a,.6,"sample ink opacity")
sample.trace={}
eq(R.drawSample(sample,"B",UIFont.Small,10,20,1,light,rec.halo,5,true),9,"sample subtitle strokes")
near(sample.trace[5].x,10-rec.rows[2].radius,"sample subtitle radius")
near(sample.last.r,ui.last.r,"sample subtitle ink matches map")
eq(R.drawSample(sample,cjk,UIFont.Medium,10,20,1,light,rec.halo,0,false),2,"sample bold without halo")
ui.trace=nil
-- Only the overlapping Town subtitle is omitted. Main rows retain the
-- original anchor, including the space reserved for their subtitle.
do
    local a=label(120,65,nil,0,3,"North","MULDRAUGH")
    local b=label(120,92,nil,0,3,"South","RaccoonCity")
    local mainY=a.rows[1].y
    records={a,b}
    ui.trace={}
    local c=render(2,"two towns")
    eq(c.rows,3,"one subtitle collides with another main")
    eq(c.hiddenSubs[a],true,"upper subtitle suppressed")
    eq(c.hiddenSubs[b],nil,"lower subtitle preserved")
    eq(a.rows[1].y,mainY,"no main recenter")
    eq(a.sy,65,"world projection unchanged")
    for _,call in ipairs(ui.trace) do
        if call.text=="MULDRAUGH" then error("covered subtitle was painted") end
    end
    local hidden=c.hiddenSubs
    eq(render(2,"same camera").hiddenSubs,hidden,"layout reused")
    api.tx=.75;api.ty=.25
    c=render(2,"fractional pan")
    eq(c.hiddenSubs~=hidden,true,"moving projection refreshed")
    eq(c.rows,3,"moving four-way halo uses steady bounds")
    now=now+200
    eq(render(2,"settled again").rows,3,"eight-way halo remains stable")
    api.tx=0;api.ty=0
    api.iso=true
    records={label(190,40,nil,0,3,"A","N"),label(217,67,nil,0,3,"B","S")}
    eq(render(2,"isometric towns").rows,3,"isometric collision")
    api.iso=false
    eq(render(2,"rotation back").rows,4,"subtitles restored after separation")
    records={label(90,60,nil,0,3,"A","Long subtitle A"),label(182,60,nil,0,3,"B","Long subtitle B")}
    eq(render(2,"subtitle overlap only").rows,4,"subtitle overlap alone does not suppress")
    records={label(60,40,nil,0,3,"A",string.rep("X",130)),label(420,67,nil,0,3,"B")}
    eq(render(2,"long clipped subtitle").rows,2,"wide spans reach a distant title")
    records={label(210,75,nil,0,3,"West","Other"),label(210,74,nil,0,3,"A<br>B")}
    eq(render(2,"multi-row collision").rows,3,"second title line blocks subtitle")
    records={label(210,75,nil,0,3,"West","Other"),label(210,102,nil,0,3,"B")}
    records[2].minZoom=12
    eq(render(1,"zoom-limited neighbor").rows,2,"invisible title cannot block")
    api.zoom=12
    eq(render(2,"neighbor enters range").rows,2,"visible title blocks")
    api.zoom=11
    eq(render(1,"neighbor fades").rows,2,"restore on zoom")
    ctx.layers["text-place"]=a.fills
    local poi=label(120,92,"text-place",0,3,"South","RaccoonCity")
    records={a,poi}
    eq(render(2,"different layer").rows,4,"other categories stay independent")
    records={b,a}
    eq(render(2,"reverse order").rows,3,"draw order independent")
    records={label(100,65,nil,0,3,"A","B"),label(113,92,nil,0,3,"C")}
    local edgeRows=render(2,"near edge").rows
    for i=1,8 do
        api.tx=i*.125
        eq(render(2,"subpixel pan").rows,edgeRows,"no halo flicker from pixel snapping")
    end
    api.tx=0
    ui.trace=nil
    records={label(100,65),label(100,65)}
    c=render(2,"primary titles only")
    eq(c.rows,2,"overlapping primary titles are retained")
    eq(c.townScanlines,0,"single-language layout skips sweep")
    records={label(100,65,"cml-always-text-town",0,3,"A","B"),label(100,92)}
    api.zoom=10
    eq(render(1,"faded town behind pinned subtitle").rows,2,"fully faded title cannot block")
    api.zoom=11
    eq(render(2,"pinned bilingual town").rows,2,"always-visible town uses same rule")
    records={}
    for i=1,5000 do records[i]=label(150,65+i%2*27,nil,0,3,"A","B") end
    local quiet=ui.drawTextZoomed
    ui.drawTextZoomed=function() end
    c=render(5000,"dense towns")
    eq(c.rows,5000,"coincident neighboring halos block all subtitles but no mains")
    eq(c.townScanlines<=5000*56,true,"bounded per-row sweep work")
    local cached=c.hiddenSubs
    eq(render(5000,"dense steady state").hiddenSubs,cached,"dense static reuse")
    ui.drawTextZoomed=quiet
end
api.broken=true
records={label(2000,2000)}
frame=render(1,"degenerate basis falls back to exact coordinates")
eq(frame.base,nil,"discard bad projection cache")
api.show=false
render(0,"place names disabled")
eq(ui._cmlLabelFrame,nil,"release cache")
-- Real B42 scales the map font before projecting the ground plane. Keep the
-- native metric queries out of the hot drawing loop and never store a symbol.
do
    api.broken,api.show,api.iso,api.zoom=false,true,false,12
    api.tx,api.ty=0,0
    local metrics,scales,strokes=0,0,0
    local native={}
    function native:getTextLayoutHeight(text,id)
        eq(id,"text-town","metric layer")
        metrics=metrics+1
        return 20
    end
    function native:getTextLayoutWidth(text,id) return #text*10 end
    function native:getDisplayScale(id,size,follow)
        scales=scales+1
        if self.fail then error("unsupported metric") end
        return size*(follow and .2*2^(api.zoom-12) or .3)
    end
    function api:getSymbolsAPIv2() return native end
    function api:getWorldScale() return self.iso and 1.4142135624 or 1 end
    ui.javaObject={}
    function ui.javaObject:DrawTextSdfRotated(layerId,s,x,y,ax,ay,angle,scale,ground,zoom,r,g,b,a)
        if self.fail then error("foreign map widget") end
        strokes=strokes+1
        self.last={id=layerId,text=s,x=x,y=y,scale=scale,ground=ground,zoom=zoom}
    end
    local liveStyle=Theme.copy(ThemeData.bigLabelStyles.modern_halo)
    local live={api=api,symbols=native,layers={},categories={Town=true},style=liveStyle}
    local function nativeTown(x,y,override,sub,apply,title)
        return R.prepare({x=x,y=y,scale=4.5,layerID="text-town",groundOverride=override,
            applyZoom=apply,inherit=true},title or "Town",sub,live)
    end
    local a=nativeTown(160,70,nil,"Other")
    local b=nativeTown(290,80)
    records={a,b}
    local f=render(2,"native layout")
    near(a.rows[1].height,18,"zoom 12 follows native height")
    near(a.rows[2].height,10.8,"subtitle follows title height")
    near(a.rows[1].y,-9,"subtitle does not shift the main name")
    eq(scales,1,"shared native scale group")
    eq(metrics,3,"one native measurement per row")
    eq(f.rows,3,"both languages at readable size")
    eq(strokes,0,"flat map uses clear UI fonts")
    render(2,"static metrics")
    api.tx=1
    render(2,"panning metrics")
    eq(scales,1,"no scale queries while panning")
    eq(metrics,3,"text metrics never repeated on pan")
    local primaryY=a.rows[1].y
    records={a,nativeTown(160,89)}
    f=render(2,"occupied lower subtitle slot")
    eq(f.aboveSubs[a],true,"use clear upper slot")
    eq(f.rows,3,"bilingual title survives a nearby city")
    near(a.rows[1].y,primaryY,"no anchor movement when subtitle changes side")
    records={a,records[2],nativeTown(160,51)}
    f=render(3,"both secondary placements occupied")
    eq(f.hiddenSubs[a],true,"no subtitle over a third name")
    eq(f.rows,3,"all primary rows remain")
    records={a,b}
    api.zoom=11
    f=render(2,"distant map")
    near(a.rows[1].height,16,"minimum readable title")
    eq(f.rows,2,"tiny secondary lines collapse")
    eq(f.townScanlines,0,"no hidden subtitle sweep")
    api.zoom=13
    render(2,"near map")
    near(a.rows[1].height,36,"native growth")
    near(a.rows[1].y,-18,"zoom retains primary anchor")
    api.zoom=18
    render(2,"close map")
    near(a.rows[1].height,64,"maximum readable title")
    api.zoom=13
    api.iso=true
    records={a}
    f=render(1,"projected glyphs")
    eq(a.ground,true,"ground enabled by default")
    eq(strokes,f.calls,"native stroke budget")
    eq(ui.javaObject.last.id,"text-town","correct map font")
    eq(ui.javaObject.last.text,"Other","project subtitle too")
    near(ui.javaObject.last.scale,1.08,"map font normalized")
    near(ui.javaObject.last.x,a.sx+(a.rows[2].x-a.rows[2].y)/1.4142135624,"projected x")
    near(ui.javaObject.last.y,a.sy+(a.rows[2].x+a.rows[2].y)*.5/1.4142135624,"projected y")
    local fixed=nativeTown(160,70,nil,nil,false)
    records={fixed}
    render(1,"fixed-zoom style")
    near(fixed.rows[1].height,27,"honor applyZoom false")
    eq(ui.javaObject.last.zoom,false,"applyZoom forwarded")
    api.zoom=12
    render(1,"fixed style zoomed")
    near(fixed.rows[1].height,27,"fixed style is stable")
    liveStyle.matchPerspectiveCategories.Town=false
    eq(nativeTown(90,30).matchPerspective,false,"category horizontal")
    eq(nativeTown(90,30,true).matchPerspective,true,"personal opt-in")
    liveStyle.matchPerspectiveCategories.Town=true
    eq(nativeTown(90,30,false).matchPerspective,false,"personal opt-out")
    liveStyle.matchPerspective=false
    eq(nativeTown(90,30,true).matchPerspective,false,"master off takes precedence")
    liveStyle.matchPerspective=true
    records={nativeTown(160,70,nil,nil,true,"A<br>B")}
    render(1,"multiline native")
    near(records[1].rows[2].height,18,"no double-counting the number of lines")
    native.fail=true
    api.zoom=13
    render(1,"metric failure")
    near(records[1].h,36,"safe fallback to nominal size")
    native.fail=false
    ui.javaObject.fail=true
    eq(R.render(ui,records),1,"Java fallback still draws")
    eq(ui._cmlNoGround,true,"disable only broken ground path")
    render(1,"horizontal recovery")
    eq(records[1].ground,false,"reflow after native draw failure")
    eq(ui.last.text,"B","horizontal title remains available")
end
print("P3.15 halo tests passed: "..tostring(passed))
