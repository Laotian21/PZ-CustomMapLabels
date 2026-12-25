if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Store=require("CML_CanvasStore")
local Model=require("CML_CanvasModel")
local Json=require("CML_Json")
local storage,name,client,clock=getModStorage,getCurrentSaveName,isClient,getTimestampMs
local files,reads,decodes={},0,0
getCurrentSaveName=function() return "Sandbox/reopen" end
isClient=function() return false end
getTimestampMs=function() return 1700000000000 end
getModStorage=function()
    return {
        exists=function(_,p) return files[p]~=nil end,
        reader=function(_,p)
            reads=reads+1
            local raw=files[p]
            return {readLine=function() local v=raw;raw=nil;return v end,close=function() end}
        end,
        writer=function(_,p) return {write=function(_,v) files[p]=v end,close=function() end} end
    }
end
local function open() return assert(Store.openCurrent()) end
local s=open()
assert(s.boardId~=open().boardId)
assert(Model.add(s.doc,{kind="text",id="one",text="saved",layerId="default",x=1,y=2}))
assert(Store.saveCurrent(s))
local baseline=assert(Json.encode(s.doc.items[1]))
s.receipts.sender={boardId="sender",destination=s.boardId,revision=1,localRevision=1,
    layers={source="default"},items={tag={localId="one",revision=1,baseline=baseline}}}
assert(Store.saveCurrent(s))
local a,b=s.route.base..".a",s.route.base..".b"
local decode=Json.decode
Json.decode=function(...) decodes=decodes+1;return decode(...) end
local function reopen()
    s.doc.items[1].text="draft"
    s.receipts.sender.items.tag.baseline="bad"
    s.route.key,s.route.scope.world,s.files[1]="wrong","wrong",false
    reads,decodes=0,0
    s=open()
    assert(reads==2 and decodes==0 and s.active==2 and s.files[1]==files[a])
    assert(s.doc.items[1].text=="saved" and s.receipts.sender.items.tag.baseline==baseline)
    assert(s.route.scope.world=="reopen" and Store.forDocument(s.doc)==s)
end
reopen()
reopen()
Store.clearReopenCache()
s=open()
assert(decodes>0)
reopen()
-- A failed read cannot reuse cached contents. An external writer may
-- change the active slot without changing its generation or byte count.
local backend=getModStorage
getModStorage=function()
    local b=backend()
    b.reader=function() return nil end
    return b
end
assert(not Store.openCurrent())
getModStorage=backend
local rawB=files[b]
files[b]=rawB:gsub("saved","other")
local external=open()
assert(external.doc.items[1].text=="other" and not Store.saveCurrent(s))
files[b]=rawB
assert(open().doc.items[1].text=="saved")
-- A second world cannot alias a cached slot, even if the raw bytes match.
getCurrentSaveName=function() return "Sandbox/second" end
local second=open()
assert(not second.active and #second.doc.items==0)
files[second.route.base..".a"],files[second.route.base..".b"]=files[a],files[b]
assert(not Store.openCurrent())
getCurrentSaveName=function() return "Sandbox/reopen" end
assert(open().boardId==s.boardId)
local old=files[a]
files[a]=files[a]:gsub('"version":5','"version":4',1)
assert(not Store.openCurrent())
files[a],files[b]=old,files[b]:sub(1,-2)
assert(open().active==1)
Json.decode=decode
getModStorage,getCurrentSaveName,isClient,getTimestampMs=storage,name,client,clock
print("P4 canvas reopen passed")
