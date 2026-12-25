if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
if type(isClient)~="function" then function isClient() return false end end
local M=require("CML_NativeMigration")
local Sources=require("CML_ExportSources")
local Manager=require("CML_PackManager")
local NativeUI=require("CML_NativeImportUI")
local Engine=require("CML_Engine")

local files={}
local failWrite=false
M.setBackend({
    read=function(p) return files[p] end,
    write=function(p,v) if failWrite then return false end; files[p]=v; return true end,
    delete=function(p) files[p]=nil; return true end,
    migrations=files,
})

-- 1. Core journal transaction contract
local removed={}
local ok,j=M.begin({{id="a",kind="text",text="A"},{id="b",kind="icon",symbolId="Apple"}},
    {saveHash="saveA",batchId="batch1",remove=function(item) removed[#removed+1]=item.id;return true end})
assert(ok and j.status=="cleaned" and #removed==2)
local saved=assert(M.read("saveA","batch1")); assert(saved.status=="cleaned" and #saved.items==2)
local restored=0
assert(M.restore(saved,function() restored=restored+1;return true end) and restored==2)
local failed=M.begin({{id="c"}},{saveHash="saveA",batchId="batch2",remove=function() return false end})
assert(not failed)

-- 2. Full B42-style mock WorldMapSymbols API: unsorted multi-removal, journal write-fail protection,
--    real addTranslatedText + addTexture restore, and idempotent anti-duplicate on 2nd restore.
local symbols={}
local function makeSym(spec)
    local s={kind=spec.kind,text=spec.text,symbolId=spec.symbolId,x=spec.x,y=spec.y,
        r=spec.r or .2,g=spec.g or .3,b=spec.b or .4,a=spec.a==nil and 1 or spec.a,
        scale=spec.scale or 1,rotation=spec.rotation or 0,
        anchorX=spec.anchorX==nil and .5 or spec.anchorX,anchorY=spec.anchorY==nil and .5 or spec.anchorY,
        matchPerspective=spec.matchPerspective==true,applyZoom=spec.applyZoom~=false,
        minZoom=spec.minZoom or 0,maxZoom=spec.maxZoom==nil and 24 or spec.maxZoom,
        layerID=spec.layerID or "text-note",user=spec.user~=false,shared=spec.shared==true,visible=true}
    function s:isUserDefined() return self.user end
    function s:setUserDefined(v) self.user=v end
    function s:isShared() return self.shared end
    function s:isText() return self.kind=="text" end
    function s:isTexture() return self.kind=="texture" end
    function s:getTranslatedText() return self.text end
    function s:getUntranslatedText() return "" end
    function s:getSymbolID() return self.symbolId end
    function s:getWorldX() return self.x end
    function s:getWorldY() return self.y end
    function s:setPosition(x,y) self.x,self.y=x,y end
    function s:getRed() return self.r end
    function s:getGreen() return self.g end
    function s:getBlue() return self.b end
    function s:getAlpha() return self.a end
    function s:setRGBA(r,g,b,a) self.r,self.g,self.b,self.a=r,g,b,a end
    function s:hasCustomColor() return true end
    function s:getScale() return self.scale end
    function s:setScale(v) self.scale=v end
    function s:getRotation() return self.rotation end
    function s:setRotation(v) self.rotation=v end
    function s:getAnchorX() return self.anchorX end
    function s:getAnchorY() return self.anchorY end
    function s:setAnchor(ax,ay) self.anchorX,self.anchorY=ax,ay end
    function s:isMatchPerspective() return self.matchPerspective end
    function s:getMatchPerspective() return self.matchPerspective end
    function s:setMatchPerspective(v) self.matchPerspective=v end
    function s:isApplyZoom() return self.applyZoom end
    function s:setApplyZoom(v) self.applyZoom=v end
    function s:getMinZoom() return self.minZoom end
    function s:setMinZoom(v) self.minZoom=v end
    function s:getMaxZoom() return self.maxZoom end
    function s:setMaxZoom(v) self.maxZoom=v end
    if spec.kind=="text" then
        function s:getLayerID() return self.layerID end
    end
    function s:isVisible() return self.visible end
    function s:setVisible(v) self.visible=v end
    return s
end
local api={}
function api:getSymbolCount() return #symbols end
function api:getSymbolByIndex(i) return symbols[i+1] end
function api:removeSymbolByIndex(i)
    assert(i>=0 and i<#symbols,"removeSymbolByIndex out of bounds")
    table.remove(symbols,i+1);return true
end
function api:addTranslatedText(text,layer,x,y)
    local s=makeSym({kind="text",text=text,layerID=layer,x=x,y=y});symbols[#symbols+1]=s;return s
end
function api:addTexture(symbolId,x,y)
    local s=makeSym({kind="texture",symbolId=symbolId,x=x,y=y});symbols[#symbols+1]=s;return s
end

local s0=makeSym({kind="text",text="KeepZero",x=10,y=20,matchPerspective=true})
local s1=makeSym({kind="text",text="MiddleUntouched",x=30,y=40})
local s2=makeSym({kind="texture",symbolId="Apple",x=50,y=60,rotation=45,scale=1.5})
symbols={s0,s1,s2}

-- Write failure must leave ALL map symbols untouched (zero deletion without verified backup).
failWrite=true
local failOk=M.archiveAndClean({},api,{{index=0,sym=s0},{index=2,sym=s2}},{saveHash="saveB",batchId="bFail"})
assert(not failOk and #symbols==3,"journal write failure must remove zero symbols")
failWrite=false

-- Unsorted refs (index 0 before index 2) must remove s0 and s2 cleanly while preserving s1!
local archOk,journal=M.archiveAndClean({},api,{{index=0,sym=s0},{index=2,sym=s2}},
    {saveHash="saveB",batchId="bMulti",targetKind="canvas",targetId="board1"})
assert(archOk,tostring(journal))
assert(journal.status=="cleaned" and #symbols==1 and symbols[1]==s1,"middle untouched symbol must survive unsorted multi-remove")

local backups=M.listBackups("saveB",{targetKind="canvas",targetId="board1"})
assert(#backups==1 and #backups[1].items==2)

-- Real B42 addTranslatedText + addTexture restore + full props fidelity
local rOk,rJournal=M.restoreBackup({},api,backups[1])
assert(rOk and rJournal.restoredCount==2 and #symbols==3,"both text and texture symbols restored via B42 API")
local foundTex=false
for _,s in ipairs(symbols) do
    if s:isTexture() and s:getSymbolID()=="Apple" then
        assert(s:getWorldX()==50 and s:getWorldY()==60 and s:getRotation()==45 and s:getScale()==1.5)
        foundTex=true
    end
end
assert(foundTex,"restored texture symbol must retain rotation and scale")

-- Second restore is strictly idempotent (zero duplicates added)
local rOk2,rJournal2=M.restoreBackup({},api,backups[1])
assert(rOk2 and rJournal2.restoredCount==0 and #symbols==3,"second restore must skip existing symbols")

-- Shared symbols are strictly rejected
local shared=makeSym({kind="text",text="Shared",x=90,y=90,shared=true})
symbols={shared}
assert(not M.archiveAndClean({},api,{{index=0,sym=shared}},{saveHash="saveB",batchId="bShared"}))
assert(#symbols==1,"shared symbol must never be removed")

-- 3. NativeImportUI.scan finds BOTH private text and private texture icons, and counts shared as skipped!
local origResolve=Engine._resolveMapSymbolsAPI
Engine._resolveMapSymbolsAPI=function() return api end
symbols={
    makeSym({kind="text",text="NoteA",x=100,y=100}),
    makeSym({kind="texture",symbolId="House",x=110,y=110}),
    makeSym({kind="text",text="SharedB",x=120,y=120,shared=true}),
}
local refs,skipped=NativeUI.scan({})
assert(#refs==2 and skipped==1,"NativeImportUI.scan must return both text and texture and skip shared")
local sawText,sawIcon=false,false
for _,r in ipairs(refs) do
    if r.kind=="native" then sawText=true elseif r.kind=="native_icon" then sawIcon=true end
end
assert(sawText and sawIcon,"scan must classify both native text and native_icon")
Engine._resolveMapSymbolsAPI=origResolve

-- 4. ExportSources.postExport enforces enabled target pack for handoff, and copyOnly never deletes
local Storage=require("CML_Storage")
local origLoadStates,origSaveStates=Storage.loadStates,Storage.saveStates
local memStates=nil
Storage.loadStates=function() return memStates,nil end
Storage.saveStates=function(v) memStates=v;return true,nil end
Manager.reset()
assert(Manager.registerPack({
    schemaVersion=1,packId="p327c_gate",name="Gate",version="1.0.0",defaultEnabled=false,
    regions={{id="r1",name="R1",scope={type="global",modIds={}},symbols={}}}
},"p327c_test"))
local sess={}
local pSym=makeSym({kind="text",text="Elec",x=200,y=200})
symbols={pSym}
assert(Sources.setPostStrategy(sess,"handoff"))
local cOk,cMode=Sources.postExport(sess,{{index=0,sym=pSym}},{copyOnly=true,packId="p327c_gate",verified=true,mapUI={},symAPI=api})
assert(cOk and cMode=="copy" and #symbols==1,"copyOnly must never clean native symbols")
local disOk,disErr=Sources.postExport(sess,{{index=0,sym=pSym}},{copyOnly=false,packId="p327c_gate",verified=true,mapUI={},symAPI=api})
assert(not disOk and tostring(disErr):find("enabled",1,true) and #symbols==1,"handoff must reject disabled target pack")
assert(Manager.setPackEnabled("p327c_gate",true))
local enOk,enMode=Sources.postExport(sess,{{index=0,sym=pSym}},{copyOnly=false,packId="p327c_gate",verified=true,mapUI={},symAPI=api,saveHash="saveC",batchId="bExp"})
assert(enOk and enMode=="handoff" and #symbols==0,"handoff cleans once target pack is verified and enabled")

-- 5. Canvas single-item override hides exact pack sym.uid
local fakeMap={}
assert(Manager.setCanvasOverride(fakeMap,"p327c_gate","r1","p327c_gate/r1/s1",true))
assert(Manager.isCanvasOverridden(fakeMap,"p327c_gate","r1","p327c_gate/r1/s1")==true)
assert(Manager.setCanvasOverride(fakeMap,"p327c_gate","r1","p327c_gate/r1/s1",false))
assert(Manager.isCanvasOverridden(fakeMap,"p327c_gate","r1","p327c_gate/r1/s1")==false)

Storage.loadStates,Storage.saveStates=origLoadStates,origSaveStates
Manager.reset()
print("P3.27c ALL NATIVE MIGRATION & HANDOFF TESTS PASS")
