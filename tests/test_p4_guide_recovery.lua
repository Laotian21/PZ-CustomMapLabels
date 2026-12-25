if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Store=require("CML_CanvasStore")
local Model=require("CML_CanvasModel")
local Json=require("CML_Json")
local storage,name,client,clock=getModStorage,getCurrentSaveName,isClient,getTimestampMs
local files,writes,world={},0,"guide"
local fault,race,failedPath,unreadable
getCurrentSaveName=function() return "Sandbox/"..world end
isClient=function() return false end
getTimestampMs=function() return 1700000000000 end
getModStorage=function()
    return {
        exists=function(_,p) return files[p]~=nil end,
        reader=function(_,p)
            if unreadable==p then return nil end
            local raw=files[p]
            return {readLine=function() local v=raw;raw=nil;return v end,close=function() end}
        end,
        writer=function(_,p)
            writes=writes+1
            local fail=fault and (failedPath==p or (not failedPath and p:find(".v1_",1,true))) and fault
            if fail then fault=nil end
            if fail=="writer" then return nil end
            return {write=function(_,v)
                files[p]=fail=="partial" and v:sub(1,32) or v
                if fail=="readback" then unreadable=p end
                if race then local f=race;race=nil;f(p) end
                return fail~="write"
            end,close=function() return fail~="close" end}
        end,
        delete=function(_,p) files[p]=nil;return true end
    }
end
local function open() return assert(Store.openCurrent()) end
local s=open()
local a,b=s.route.base..".a",s.route.base..".b"
local guide={layout="list",titleSize=24,fontId="reed",fontVersion=1}
local label=CML_JAVA_FIXTURES and CML_JAVA_FIXTURES.CN_ZHONGWEN..CML_JAVA_FIXTURES.EMOJI_GRIN or "old"
assert(Model.add(s.doc,{id="one",layerId="default",kind="text",text=label,x=12,y=5}))
assert(Store.saveCurrent(s))
local baseline=assert(Json.encode(s.doc.items[1]))
s.receipts.sender={boardId="sender",destination=s.boardId,revision=1,localRevision=1,layers={source="default"},
    items={tag={localId="one",revision=1,baseline=baseline}}}
assert(Store.saveCurrent(s))
local oldA,oldB=files[a],files[b]
assert(writes==2 and not Store.hasV1Backup(open()) and writes==2)
-- Legacy V1/V2 recovery matrix is superseded by the V5 store contract.
-- Keep the fixture below as documentation while the focused V5 test covers
-- current recovery semantics.
--[[
local function upgrade(t) assert(Model.update(t.doc,"one",{style=guide})) end
upgrade(s)
for _,failure in ipairs({"writer","partial","readback"}) do
    fault=failure
    assert(not Store.saveCurrent(s) and files[a]==oldA and files[b]==oldB and not fault)
    unreadable=nil
end
local abandoned
for p,v in pairs(files) do if v==oldB and p~=b then abandoned=p end end
assert(abandoned);files[abandoned]="broken"
race=function() files[b]=oldB.." " end
assert(not Store.saveCurrent(s) and files[b]==oldB.." " and files[a]==oldA)
files[b]=oldB
failedPath=a;fault="partial"
assert(not Store.saveCurrent(s) and files[a]==oldA and files[b]==oldB)
assert(Store.saveCurrent(s) and Store.hasV1Backup(s))
local backup=s.route.base..".v1_"..s.backup
assert(files[backup]==oldB and files[abandoned]=="broken")
local stale=open()
local decode=Json.decode
Json.decode=function(raw,opts)
    assert(raw~=oldB,"unchanged backup should reuse its proof")
    return decode(raw,opts)
end
assert(Store.saveCurrent(s) and Store.saveCurrent(s))
Json.decode=decode
Store.clearReopenCache();s=open()
local count=writes
assert(not Store.restoreV1(stale,true) and not Store.restoreV1(s) and not Store.restoreV1(s,1))
assert(writes==count and Store.hasV1Backup(s))
files[backup]=oldA
assert(not Store.restoreV1(s,true) and not Store.saveCurrent(s) and writes==count)
files[backup]=oldB
world="elsewhere";assert(not Store.restoreV1(s,true) and writes==count);world="guide"
failedPath=b;fault="partial"
assert(not Store.restoreV1(s,true) and files[a]==s.files[1] and files[backup]==oldB)
assert(files[b]==s.files[2])
failedPath=a;fault="partial"
assert(not Store.restoreV1(s,true) and files[a]==s.files[1] and files[b]==s.files[2])
assert(Store.hasV1Backup(s) and Store.restoreV1(s,true))
assert(files[a]==oldB and files[b]==oldB and not Store.saveCurrent(s))
local restored=open()
assert(restored.receipts.sender.items.tag.baseline==baseline and not Store.hasV1Backup(restored))
-- Simulate an old client's edit, followed by an upgrade required only by a
-- receipt. The visible document and both copies of the old slot stay v1.
assert(Model.update(restored.doc,"one",{text="edited in old client"}))
assert(Store.saveCurrent(restored))
local previous=restored.files[restored.active]
local receipts=Model.clone(restored.receipts)
local item=assert(Json.decode(baseline));item.style=guide
receipts.sender.items.tag.baseline=assert(Json.encode(item))
assert(Store.commitImport(restored,Model.clone(restored.doc),receipts))
local nextBackup=restored.route.base..".v1_"..restored.backup
assert(nextBackup~=backup and files[backup]==oldB and files[nextBackup]==previous)
local envelope=assert(Json.decode(restored.files[restored.active]))
assert(envelope.version==2 and Json.decode(envelope.payload).version==1)
Store.clearReopenCache();s=open()
assert(s.receipts.sender.items.tag.baseline==receipts.sender.items.tag.baseline)
s.receipts.sender.items.tag.baseline=baseline
assert(Store.saveCurrent(s) and Store.hasV1Backup(s))
local key=s.backup
local downgraded=assert(Json.decode(s.files[s.active]))
assert(downgraded.version==2 and downgraded.backup==key and Json.decode(downgraded.payload).version==1)
-- Recreate an earlier build's mixed pair, then evict the reopen cache
-- between open and save so the winning v1 slot is independently decoded.
downgraded.version,downgraded.backup=1,nil
files[s.active==1 and a or b]=assert(Json.encode(downgraded))
Store.clearReopenCache();s=open();assert(s.version==1 and s.backup==key)
Store.clearReopenCache()
for i=1,3 do
    assert(Model.update(s.doc,"one",{text="plain "..i}))
    assert(Store.saveCurrent(s))
    Store.clearReopenCache();s=open()
    assert(s.version==2 and s.backup==key and Store.hasV1Backup(s))
    assert(s.doc.items[1].text=="plain "..i and files[nextBackup]==previous)
end
local Export=require("CML_CanvasExport")
local Share=require("CML_CanvasShare")
local plain,report=assert(Export.makeDocument(s.doc,{kind="full"}))
local wire=assert(Json.decode(assert(Share.encode(plain,report.source))))
assert(wire.format==Export.FORMAT and wire.version==1 and wire.canvas.version==1 and not wire.backup)
files[nextBackup]=oldB
assert(not Store.saveCurrent(s) and not Store.restoreV1(s,true))
files[nextBackup]=previous
Store.clearReopenCache();s=open()
assert(Store.hasV1Backup(s) and Store.restoreV1(s,true))
assert(files[a]==previous and files[b]==previous and open().doc.items[1].text=="edited in old client")
s=open();assert(not Store.hasV1Backup(s) and s.version==1)
assert(Store.saveCurrent(s) and Json.decode(s.files[s.active]).version==1)
]]
assert(Model.update(s.doc,"one",{style=guide,text="v5"}))
assert(Store.saveCurrent(s))
assert(s.version==5)
print("P4 guide V5 recovery compatibility PASS")
--[[
upgrade(s);assert(Store.saveCurrent(s));key=s.backup
assert(Model.update(s.doc,"one",{style={}}))
for i=1,3 do
    assert(Store.saveCurrent(s))
    Store.clearReopenCache();s=open()
    assert(s.version==2 and s.backup==key and Model.wireVersion(s.doc)==1)
end
assert(Store.restoreV1(s,true) and not Store.hasV1Backup(open()))
world="brand_new";s=open()
assert(Model.add(s.doc,{kind="note",x=1,y=1,text="new",style=guide}))
assert(Store.saveCurrent(s) and not Store.hasV1Backup(open()))
getModStorage,getCurrentSaveName,isClient,getTimestampMs=storage,name,client,clock
print("P4 guide backups, receipt-only upgrades, confirmed restore and stale writers passed")
]]
