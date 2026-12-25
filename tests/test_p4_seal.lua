if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Store=require("CML_CanvasStore")
local Model=require("CML_CanvasModel")
local Json=require("CML_Json")
local storage,name,client,clock=getModStorage,getCurrentSaveName,isClient,getTimestampMs
local unicode=CML_JAVA_FIXTURES and CML_JAVA_FIXTURES.CN_ZHONGWEN..CML_JAVA_FIXTURES.EMOJI_GRIN or string.char(195,169)
local malformed=CML_JAVA_FIXTURES and string.char(0xD800) or string.char(255)
local files,writes,reads={},0,0
getCurrentSaveName=function() return "Sandbox/world_"..unicode end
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
        writer=function(_,p) return {write=function(_,v) files[p]=v;writes=writes+1 end,close=function() end} end
    }
end
local s=assert(Store.openCurrent())
local function verify()
    local rec={generation=s.generation,version=5,scope=s.route.key,payload=assert(Model.encode(s.doc))}
    for _ in pairs(s.receipts) do rec.receipts=s.receipts;break end
    local raw=assert(Json.encode(rec))
    local actual=assert(Json.decode(s.files[s.active]));assert(actual.version==5 and actual.scope==rec.scope and actual.payload==rec.payload,"v5 envelope changed")
    local parsed=assert(Json.decode(raw,{maxDepth=6}))
    assert(parsed.payload==rec.payload and Model.decode(parsed.payload))
    local clone=assert(Store.openCurrent())
    assert(clone.generation==s.generation and Model.encode(clone.doc)==rec.payload)
    assert(Json.encode(clone.receipts)==Json.encode(s.receipts))
    Store.releaseCurrent(clone)
end
assert(Store.saveCurrent(s));verify()
local text=unicode..'\\ " \n\r\t'..string.char(0,1,31)
assert(Model.add(s.doc,{id="one",layerId="default",kind="note",x=-1e-7,y=.25,text=text}))
local baseline=assert(Json.encode(s.doc.items[1]))
local receipt={boardId="sender",destination=s.boardId,revision=2,localRevision=1,layers={layer="default"},
    items={o1={localId="one",revision=1,baseline=baseline,order=1}}}
s.receipts.sender=receipt
assert(Store.saveCurrent(s));verify()
local decode=Json.decode
local checked=0
Json.decode=function(raw,opts)
    if raw==baseline then checked=checked+1 end
    return decode(raw,opts)
end
assert(Model.update(s.doc,"one",{text="revised"..text}))
reads=0
assert(Store.saveCurrent(s) and checked==0 and reads>0,"unchanged baseline or slot readback")
verify()
local function reject(t,k,v)
    local old,count,gen,a,b=t[k],writes,s.generation,s.files[1],s.files[2]
    t[k]=v
    assert(not Store.saveCurrent(s) and count==writes and s.generation==gen)
    assert(s.files[1]==a and s.files[2]==b)
    t[k]=old
end
reject(receipt.items.o1,"baseline","{")
reject(receipt.items.o1,"baseline",malformed)
reject(receipt.items.o1,"localId","changed")
reject(receipt,"layers",{layer="not_the_same_layer"})
reject(receipt.items.o1,"extra",true)
reject(receipt.items.o1,"order",Model.MAX_ITEMS+1)
reject(receipt,"localRevision",nil)
reject(receipt,"future",{})
reject(receipt,"layers",Json.array({}))
reject(receipt,"items",receipt)
reject(s,"receipts","bad")
reject(s.doc.items[1],"text",malformed)
reject(s.doc,"revision",0)
-- Edits without a revision bump must take effect even when key counts
-- and lengths stay unchanged. Reopening cannot alias the public tables.
receipt.items.o1.order=2
checked=0
assert(Store.saveCurrent(s) and checked==0);verify()
local prior=receipt.items.o1.baseline
local changed=assert(Json.decode(prior))
changed.revision=2
receipt.items.o1.baseline=assert(Json.encode(changed))
assert(Store.saveCurrent(s));verify()
-- The baseline now requires doc.revision >= 2 even though the receipt's
-- own localRevision is only 1. A later rollback cannot borrow that proof.
reject(s.doc,"revision",1)
receipt.items.o1.baseline=prior
checked=0
assert(Store.saveCurrent(s) and checked>0);verify()
receipt.items.o2=receipt.items.o1;receipt.items.o1=nil
assert(Store.saveCurrent(s));verify()
receipt.items.o2.order=12
local fresh=assert(Store.openCurrent())
assert(fresh.receipts.sender.items.o2.order==2 and not fresh.receipts.sender.items.o1)
Store.releaseCurrent(fresh)
receipt.items.o2.order=2
Store.clearReopenCache()
s=assert(Store.openCurrent())
verify()
checked=0
assert(Store.saveCurrent(s) and checked==0);verify()
-- A complete disk change must still reject a cached local save.
local target=s.route.base..(s.active==1 and ".b" or ".a")
local before=writes
files[target]=files[target].." "
assert(not Store.saveCurrent(s) and writes==before)
Json.decode=decode
getModStorage,getCurrentSaveName,isClient,getTimestampMs=storage,name,client,clock
print("P4 canonical v1 saves, receipt reuse, context and readback passed")
