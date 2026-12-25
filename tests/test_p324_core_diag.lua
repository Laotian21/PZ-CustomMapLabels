if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local D=require("CML_TextDiagnostics")
local Tracker=require("CML_SymbolTracker")
local old=ISWorldMap_instance
local disk={}
local function sym(name,x,y)
    local s={name=name,x=x,y=y,sx=100,sy=100,w=60,h=30,lo=0,hi=24,layer="town"}
    function s:isUserDefined() return false end
    function s:isShared() return false end
    function s:isText() return true end
    function s:isTexture() return false end
    function s:getUntranslatedText() return self.name end
    function s:getTranslatedText() return nil end
    function s:getLayerID() return self.layer end
    function s:getWorldX() return self.x end
    function s:getWorldY() return self.y end
    function s:getRotation() return 0 end
    function s:getScale() return 1 end
    function s:getMinZoom() return self.lo end
    function s:getMaxZoom() return self.hi end
    function s:isVisible() return true end
    function s:getAnchorX() return .5 end
    function s:getAnchorY() return .5 end
    function s:getDisplayX() return self.sx end
    function s:getDisplayY() return self.sy end
    function s:getDisplayWidth() return self.w end
    function s:getDisplayHeight() return self.h end
    return s
end
local a,b=sym("same",1,1),sym("same",1,1)
local api={items={a,b}}
function api:getSymbolCount() return #self.items end
function api:getSymbolByIndex(i) return self.items[i+1] end
local map={width=800,height=600,mapAPI={getSymbolsAPIv2=function() return api end,getZoomF=function() return 12 end,getCenterWorldX=function() return 1 end,getCenterWorldY=function() return 1 end},isVisible=function() return true end}
ISWorldMap_instance=map
function map.mapAPI:getSymbolsAPIv2() return api end
local engine={_tracker=Tracker.new(true),revision=1,dirty=false}
function engine.getSyncRevision() return 1 end
function engine.isDirty() return false end
function engine._resolveMapSymbolsAPI() return api end
getCurrentSaveName=function() return "Sandbox/p324diag" end
isClient=function() return false end
getModStorage=function()
    return {exists=function(_,p) return disk[p]~=nil end,reader=function(_,p)
        local v=disk[p];return {readLine=function() local x=v;v=nil;return x end,close=function() end} end,
        writer=function(_,p) return {write=function(_,s) disk[p]=s end,close=function() end} end}
end
local j=assert(D.start(map,engine,{readsPerStep=4,pairsPerStep=8}))
local status,stats
for i=1,100 do status,stats=j:step();if status=="done" then break end end
assert(status=="done" and stats.overlaps==1 and stats.pending==1 and stats.ignored==0)
local rows,total=j:page("overlaps",1,10);assert(total==1 and rows[1].exact)
assert(j:setIgnored(1,true));assert(j:page("overlaps",1,10)==nil or select(2,j:page("overlaps",1,10))==0)
assert(j:setFilter("ignored"));rows,total=j:page("overlaps",1,10);assert(total==1 and rows[1].ignored)
local j2=assert(D.start(map,engine,{readsPerStep=4,pairsPerStep=8}))
for i=1,100 do status,stats=j2:step();if status=="done" then break end end
assert(stats.stored==0 and stats.pending==1 and stats.ignored==0)
assert(j2:setFilter("pending"));assert(select(2,j2:page("overlaps",1,10))==1)
assert(j2:setIgnored(1,false))
assert(j2:clearIgnored());assert(j2:setFilter("same"));rows,total=j2:page("overlaps",1,10);assert(total==1 and not rows[1].ignored)
assert(not j2:manage(1,"a","edit"))
-- Real tracker claims. The manager closes the diagnostic job synchronously.
for i,s in ipairs({a,b}) do
    function s:getRed() return 1 end
    s.getGreen,s.getBlue,s.getAlpha=s.getRed,s.getRed,s.getRed
    function s:isApplyZoom() return true end
    function s:isMatchPerspective() return false end
    function s:setUserDefined(v) assert(v==false) end
    assert(engine._tracker:track(api,s,{provider="vector_packs",uid="supply/center/"..i}))
end
local function scan()
    local task=assert(D.start(map,engine))
    for i=1,20 do
        local state,r=task:step()
        if state=="done" then return task,r end
    end
    error("scan timeout")
end
local task=scan()
local pair=assert(task:page("overlaps",1,12))[1]
assert(pair.ignoreKind=="save" and pair.manageA=="pack" and pair.manageB=="pack")
assert(not task:manage(1,"a","hide"))
assert(task:setIgnored(1,true))
api.items={b,a};engine.getSyncRevision=function() return 2 end
local active,result=scan()
assert(result.ignored==1 and result.stored==1 and result.pending==0)
assert(active:setFilter("ignored"));assert(active:setIgnored(1,false))
assert(active:setFilter("pending"))
local opened
local before=CustomMapLabels.PackManagerUI
CustomMapLabels.PackManagerUI={open=function(m)
    assert(m==map);active:cancel()
    return {refreshData=function(self,id) self.selectedPackId=id;opened=id end}
end}
assert(active:manage(1,"b","edit"));assert(opened=="supply")
assert(active:step()=="cancelled")
CustomMapLabels.PackManagerUI=before
local stale=scan()
assert(stale:page("overlaps",1,12))
function a:isShared() return true end
assert(not stale:manage(1,"a","edit") and stale:step()=="cancelled")
ISWorldMap_instance=old
print("P3.24 diagnostics ignore persistence, filters and clear passed")
