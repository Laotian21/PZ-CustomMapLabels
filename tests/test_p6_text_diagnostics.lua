if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local D=require("CML_TextDiagnostics")
local Tracker=require("CML_SymbolTracker")
local previous=ISWorldMap_instance
local writes,leaks,reads=0,0,0
local function forbidden() writes=writes+1;error("write") end
local methods={}
function methods:isUserDefined() return self.user end
function methods:isShared() return self.shared end
function methods:isText() return not self.icon end
function methods:isTexture() return self.icon end
function methods:getUntranslatedText() return self.key end
function methods:getTranslatedText() return self.name end
function methods:getLayerID() return self.layer end
function methods:getWorldX() return self.x end
function methods:getWorldY() return self.y end
function methods:getRotation() return self.rotation end
function methods:getScale() return 1 end
function methods:getMinZoom() return self.lo end
function methods:getMaxZoom() return self.hi end
function methods:isVisible() return self.visible end
function methods:getAnchorX() return 0.5 end
function methods:getAnchorY() return 0.5 end
function methods:getDisplayX() return self.sx end
function methods:getDisplayY() return self.sy end
function methods:getDisplayWidth() return self.w end
function methods:getDisplayHeight() return self.h end
function methods:getRed() return 1 end
methods.getGreen,methods.getBlue,methods.getAlpha=methods.getRed,methods.getRed,methods.getRed
function methods:isApplyZoom() return true end
function methods:isMatchPerspective() return false end
methods.setUserDefined,methods.setRGBA,methods.setVisible,methods.setScale=forbidden,forbidden,forbidden,forbidden
local function sym(name,sx,sy)
    return setmetatable({name=name,layer="text-town",user=false,shared=false,icon=false,visible=true,
        x=10,y=20,sx=sx or 100,sy=sy or 100,w=60,h=30,lo=0,hi=24,rotation=0},{__index=methods})
end
local function guard(user,shared)
    return setmetatable({isUserDefined=function() return user end,isShared=function() return shared end},
        {__index=function() leaks=leaks+1;error("protected data") end})
end
local function setup(items)
    local api={items=items,removeSymbolByIndex=forbidden,addTranslatedText=forbidden}
    function api:getSymbolCount() return #self.items end
    function api:getSymbolByIndex(i) reads=reads+1;return self.items[i+1] end
    local a={symbols=api,zoom=12,x=1,y=2}
    function a:getSymbolsAPIv2() return self.symbols end
    function a:getZoomF() return self.zoom end
    function a:getCenterWorldX() return self.x end
    function a:getCenterWorldY() return self.y end
    local m={width=800,height=600,mapAPI=a,open=true,isVisible=function(self) return self.open end}
    ISWorldMap_instance=m
    local e={_tracker=Tracker.new(true),revision=1,sync=forbidden,dirty=false,
        vanillaSites={["10_20"]={sourceKey="MapLabel_Test",layerID="text-town"}}}
    function e._resolveMapSymbolsAPI(ui) return ui.mapAPI:getSymbolsAPIv2() end
    function e.getSyncRevision() return e.revision end
    function e.isDirty() return e.dirty end
    return m,e,api
end
local function finish(job,readLimit,pairLimit)
    local last=0
    for i=1,2000 do
        local n=reads
        local status,r=job:step()
        assert(status~="cancelled",r)
        assert(reads-n<=(readLimit or 48) and r.candidates-last<=(pairLimit or 256))
        last=r.candidates
        for _,value in pairs(r) do assert(type(value)=="number" or type(value)=="boolean") end
        if status=="done" then return r,i end
    end
    error("unbounded scan")
end

local vanilla,foreign,pack=sym("Jim"),sym("Jim"),sym("Pack")
vanilla.key="MapLabel_Test"
foreign.layer="cml-always-text-town"
pack.x=500
local thrown=guard(false,false)
thrown.isShared=function() error("sensitive error") end
local missing={isUserDefined=function() return false end}
local private=sym("private")
local icon=sym("icon");icon.icon=true
local m,e,api=setup({guard(true,false),guard(false,true),guard(true,true),guard(nil,false),
    guard(false,"bad"),thrown,missing,icon,vanilla,foreign,pack,private})
-- Use the real tracker, with setup-only claims before arming mutation traps.
pack.setUserDefined=function(self,x) self.user=x end
private.setUserDefined=pack.setUserDefined
assert(e._tracker:track(api,pack,{provider="vector_packs",uid="p/r/42"}))
assert(e._tracker:track(api,private,{packId="__personal__",uid="private"}))
pack.setUserDefined,private.setUserDefined=forbidden,forbidden
local j=assert(D.start(m,e,{readsPerStep=2,pairsPerStep=1}))
assert(reads==0 and not j:page("symbols"))
local r=finish(j,2,1)
assert(r.personal==1 and r.shared==2 and r.unknownProtection==4 and r.unverified==1 and r.nonText==1)
assert(r.publicRows==3 and r.managed==1 and r.externalUnknown==1 and r.vanillaCandidate==1)
assert(r.overlaps==3 and r.exact==1 and r.compared==3 and r.candidates>3)
assert(not r.complete and leaks==0 and writes==0)
local page,total=j:page("symbols",1,2)
assert(total==3 and #page==2 and page[1].sourceKind=="vanillaCandidate")
assert(page[2].sourceKind=="externalUnknown" and page[2].boundsQuality=="estimated")
assert(page[1].text=="Jim" and page[1].rotation==0 and page[1].scale==1 and page[1].minZoom==0)
assert(page[1].userDefined==false and page[1].isShared==false and page[1].x==10 and page[1].y==20)
page[1].text="tampered"
local rows=j:page("symbols",2,2)
assert(#rows==1 and rows[1].uid=="p/r/42" and rows[1].providerId=="vector_packs")
local pairsPage,hits=j:page("overlaps",1,1)
assert(hits==3 and pairsPage[1].a.text=="Jim" and pairsPage[1].exact)
assert(not j:page("invalid") and not j:page("symbols",1,33))
api.items[9]=guard(true,false)
assert(not j:page("symbols") and j:step()=="cancelled" and leaks==0)
api.items[9]=vanilla
pack.name="recycled"
r=finish(assert(D.start(m,e)))
assert(r.managed==0 and r.unverified==2)
-- A matching wrapper in another API does not inherit ownership.
local old=e._tracker
m,e,api=setup({pack});e._tracker=old
r=finish(assert(D.start(m,e)))
assert(r.externalUnknown==1 and r.managed==0)

-- A personal native rewrite has no userDefined bit. Do not fingerprint,
-- read or reuse its original coordinates, even after a completed scan.
do
    local hidden=guard(false,false)
    local public=sym("Public")
    local builtin=sym("Town")
    m,e,api=setup({hidden,public,builtin})
    e._rewritesBySymbol={[hidden]={siteStyle={personalNames={en="private"}}},[public]={siteStyle={scale=2}}}
    builtin.setUserDefined=function(self,x) self.user=x end
    assert(e._tracker:track(api,builtin,{provider="cml_catalog",uid="__builtin__/town"}))
    builtin.setUserDefined=forbidden
    j=assert(D.start(m,e));r=finish(j)
    assert(r.publicRows==2 and r.personal==1 and r.managed==1 and leaks==0)
    assert(j:page("symbols")[2].providerId=="cml_catalog")
    e._rewritesBySymbol[public].siteStyle.personalText="private"
    public.getTranslatedText=function() leaks=leaks+1;error("private") end
    assert(not j:page("symbols") and leaks==0)
end
-- Losing edit authority is not permission to expose a private label.
do
    local p=sym("private")
    m,e,api=setup({p})
    p.setUserDefined=function(self,value) self.user=value end
    assert(e._tracker:track(api,p,{packId="__personal__",uid="private"}))
    p.setUserDefined=forbidden
    p.rotation=15
    local removed,_,reused,failed=e._tracker:cleanup(api)
    assert(reused==1 and removed==0 and failed==0)
    e._tracker:invalidate()
    p.getTranslatedText,p.getWorldX=forbidden,forbidden
    j=assert(D.start(m,e))
    assert(finish(j).unverified==1 and #j:page("symbols")==0 and writes==0)
end
-- Same-count replacements and protection changes invalidate a displayed
-- page immediately, without rereading sensitive fields on every frame.
for _,change in ipairs({
    function(p) p.shared=true end,
    function(p) p.user=true end,
    function(p) api.items[1]=sym("replacement") end,
    function(p) e._tracker.diagnosticExclusions[p]=api end,
    function(p) e._rewritesBySymbol={[p]={siteStyle={personalText="private"}}} end,
}) do
    local p=sym("original")
    m,e,api=setup({p,sym("other")})
    j=assert(D.start(m,e));finish(j)
    assert(j:page("overlaps",1,12)[1].a.text=="original")
    p.getTranslatedText,p.getWorldX=forbidden,forbidden
    assert(j:isCurrent("overlaps",1,12))
    change(p)
    assert(j:isCurrent("summary",1,12) and not j:isCurrent("overlaps",1,12))
    assert(j:step()=="cancelled" and writes==0)
end
-- World coincidence alone cannot establish an on-screen collision. Only
-- visible, clipped rectangles with simultaneous zoom intervals qualify.
local a,b,c,d,f,g,h=sym("A",0,0),sym("B",60,0),sym("C",500,0),sym("D",0,0),
    sym("E",0,0),sym("F",-100,0),sym("G",0,0)
d.visible=false;f.lo=13;h.hi=11
m,e=setup({a,b,c,d,f,g,h})
r=finish(assert(D.start(m,e)))
assert(r.overlaps==0 and r.hidden==3 and r.offscreen==1 and r.onScreen==3)
b.sx=59;b.x=10000;b.lo=12;a.hi=12
r=finish(assert(D.start(m,e)));assert(r.overlaps==1 and r.exact==0)
b.sx=60;a.rotation=90;b.sx=40
r=finish(assert(D.start(m,e)));assert(r.overlaps==1)
b.sx=48
r=finish(assert(D.start(m,e)));assert(r.overlaps==0)
b.w=0;a.getTranslatedText=function() error("bad") end
r=finish(assert(D.start(m,e)))
assert(r.readErrors==1 and r.boundsErrors==1 and not r.complete)

for _,change in ipairs({
    function(ui) ui.open=false end,
    function(ui) ui.mapAPI.zoom=15 end,
    function(ui) ui.mapAPI.x=3 end,
    function(ui) ui.width=700 end,
    function(ui) ui.isometric=true end,
    function(ui) ISWorldMap_instance={} end,
    function(ui,engine) engine.revision=2 end,
    function(ui,engine) engine._tracker:invalidate() end,
    function(ui,engine) engine.dirty=true end,
    function(ui,engine,api) api.items[3]=sym("more") end,
    function(ui,engine,api) api.getSymbolCount=function() error("unavailable") end end,
    function(ui) ui.mapAPI.symbols={getSymbolCount=function() return 2 end} end,
    function(ui,engine) engine._resolveMapSymbolsAPI=function() return {} end end,
}) do
    m,e,api=setup({sym("A"),sym("B")})
    j=assert(D.start(m,e,{readsPerStep=1}))
    assert(j:step()=="running")
    change(m,e,api)
    assert(j:step()=="cancelled" and not j:page("symbols"))
end
m,e,api=setup({sym("A"),sym("B")})
assert(not D.start(m,e,{maxPairs=-1}))
j=assert(D.start(m,e));j:cancel();local before=reads
assert(j:step()=="cancelled" and reads==before)
api.getSymbolCount=function() return 0/0 end
assert(not D.start(m,e))
m,e,api=setup({})
r=finish(assert(D.start(m,e)));assert(r.complete and r.scanned==0)

-- Finished results survive changes of camera. The selected pair is checked
-- first, then at most four more per step. Never add newly visible pairs.
do
    local data={}
    for i=1,10 do data[i]=sym("name"..i) end
    data[10].sx=1000
    m,e,api=setup(data)
    j=assert(D.start(m,e));r=finish(j);assert(r.listed==36)
    local original=j:page("overlaps",3,12)[12]
    m.mapAPI.x=11;m.mapAPI.zoom=13;m.isometric=true
    data[9].sx=270;data[10].sx=100
    assert(j:isCurrent("overlaps",3,12))
    local oldReads=reads
    for i=1,3 do assert(not j:review("overlaps",36)) end
    assert(reads==oldReads)
    local x,y,changed,status,moved=j:review("overlaps",36)
    assert(x and y and changed and moved and status=="Separated" and reads-oldReads<=10)
    assert(j:status(30)=="Checking")
    for i=1,12 do j:review("overlaps",36) end
    local page,total=j:page("overlaps",3,12)
    assert(total==36 and page[12].a.text==original.a.text and page[12].b.text==original.b.text)
    assert(page[12].status=="Separated" and j:status(30)~="Checking")
    m.mapAPI.y=42
    data[1]=guard(false,true)
    for i=1,4 do j:review("overlaps",36) end
    assert(not j:isCurrent() and leaks==0 and writes==0)
end

local dense={}
for i=1,5000 do dense[i]=sym("Dense",8,8) end
m,e,api=setup(dense)
j=assert(D.start(m,e,{maxPairs=2100,maxOverlaps=17,readsPerStep=64,pairsPerStep=100}))
local frames
r,frames=finish(j,64,100)
assert(r.scanned==5000 and r.candidates==2100 and r.overlaps==2100 and r.exact==2100)
assert(r.pairsTruncated and r.listTruncated and r.listed==17 and not r.complete)
assert(frames>=79 and frames<110 and #j:page("overlaps",2,10)==7)
j:cancel()
j=assert(D.start(m,e,{maxSymbols=5,maxOverlaps=2,maxPairs=20}))
r=finish(j)
assert(r.symbolsTruncated and r.scanned==5 and r.overlaps==10 and r.listed==2 and not r.pairsTruncated)
assert(writes==0 and leaks==0)
-- A completed snapshot must expire even before a page is requested.
e.revision=2
assert(j:step()=="cancelled" and not j:page("symbols"))
m,e,api=setup(dense)
j=assert(D.start(m,e,{maxSymbols=200,maxPairs=5000,pairsPerStep=1}))
for frame=1,5 do assert(j:step()=="running") end
m.mapAPI.y=42
assert(j:step()=="cancelled" and not j:page("overlaps"))
ISWorldMap_instance=previous
print("P6.1 privacy, attribution, pagination, stale viewport and 5000 dense text diagnostics passed")
