if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Store=require("CML_CanvasStore")
local Controller=require("CML_CanvasController")
local Model=require("CML_CanvasModel")
local Share=require("CML_CanvasShare")
local Export=require("CML_CanvasExport")
local Import=require("CML_CanvasImport")
local Json=require("CML_Json")
local savedStorage,savedName,savedClient,savedClock=getModStorage,getCurrentSaveName,isClient,getTimestampMs
local files,fault,world,writes={},nil,"local",0
getCurrentSaveName=function() return "Sandbox/"..world end
getTimestampMs=function() return 1700000000000 end
isClient=function() return false end
getModStorage=function()
    return {
        exists=function(_,p) return files[p]~=nil end,
        reader=function(_,p)
            local raw=files[p]
            return {readLine=function() local v=raw;raw=nil;return v end,close=function() end}
        end,
        writer=function(_,p)
            assert(p:sub(1,7)=="canvas/")
            writes=writes+1
            return {write=function(_,raw)
                files[p]=fault=="partial" and raw:sub(1,22) or raw
                if fault=="switch" then world="elsewhere" end
            end,close=function() return fault~="close" end}
        end,
        delete=function(_,p) files[p]=nil;return true end,
    }
end
local pack=[[ {"schemaVersion":1,"packId":"roads","name":"Roads","regions":[{"id":"west","name":{"en":"West"},"scope":{"type":"global"},"symbols":[{"kind":"text","x":2,"y":3,"text":"Hi","id":"one"}]}]} ]]
local src=assert(Model.new("sender"))
assert(Model.add(src,{kind="text",id="a",x=1,y=2,text="first"}))
local function bundle(withPack)
    local board,r=assert(Export.makeDocument(src,{kind="full"}))
    return assert(Share.decode(assert(Share.encode(board,r.source,withPack))))
end
local function open()
    local s=assert(Store.openCurrent())
    local c=assert(Controller.new(s.doc))
    assert(Import.bind(c))
    return s,c
end
local s,c=open()
local stale,other=open()
local first=bundle(pack)
local preview=assert(Import.preview(c,first,"copy"))
assert(preview.added==1 and preview.packJson==pack and writes==0 and #c.doc.items==0)
assert(not Import.apply(c,first,"merge") and not Import.apply(c,first,"invalid"))
local bad=Model.clone(first);bad.packJson="{}"
assert(not Import.apply(c,bad,"copy") and writes==0)
c.gesture={};assert(not Import.apply(c,first,"copy"));c.gesture=nil
for _,f in ipairs({"partial","close","switch"}) do
    fault=f
    assert(not Import.apply(c,first,"copy"))
    fault=nil;world="local"
    assert(#c.doc.items==0 and not s.receipts.sender and #c.undo==0)
    assert(#Store.openCurrent().doc.items==0)
end
local ok,report=Import.apply(c,first,"copy")
assert(ok and report.packJson==pack and #c.undo==1 and #s.doc.items==1 and s.doc==c.doc)
assert(not Import.apply(other,first,"copy") and #other.doc.items==0)
for _,raw in pairs(files) do assert(not raw:find("schemaVersion")) end
assert(c:undoOnce() and #s.doc.items==0 and not s.receipts.sender)
assert(Store.saveCurrent(s))
local undone=open();assert(not undone.receipts.sender and #undone.doc.items==0)
assert(c:redoOnce() and s.receipts.sender and Store.saveCurrent(s))
s,c=open()
assert(Import.preview(c,first,"merge").unchanged==1)
local n=writes
assert(Import.apply(c,first,"merge") and writes==n and #c.undo==0)
assert(Model.update(src,"a",{text="second"}))
local second=bundle()
local old=s.receipts
fault="partial";assert(not Import.apply(c,second,"merge"));fault=nil
assert(s.receipts==old and #c.undo==0 and open().doc.items[1].text=="first")
fault="close";assert(not Import.apply(c,second,"merge"));fault=nil
assert(s.receipts==old and #c.undo==0 and open().doc.items[1].text=="first")
assert(Import.apply(c,second,"merge") and s.doc.items[1].text=="second")
assert(c:undoOnce() and s.doc.items[1].text=="first" and Store.saveCurrent(s))
s,c=open()
assert(Import.preview(c,second,"merge").updated==1 and Import.apply(c,second,"merge"))
local latest=s.route.base..(s.active==1 and ".a" or ".b")
local intact=files[latest]
local invalid=assert(Json.decode(intact));invalid.receipts.sender.destination="foreign"
files[latest]=assert(Json.encode(invalid))
local recovered=open();assert(recovered.doc.items[1].text=="first" and recovered.receipts.sender.revision==first.source.revision)
files[latest]=intact
s,c=open();c.selectedId=c.doc.items[1].id
assert(c:updateSelected({text="mine"}))
assert(Model.update(src,"a",{text="third"}))
local third=bundle()
assert(Import.preview(c,third,"merge").conflicts==1)
assert(c:undoOnce() and Import.preview(c,third,"merge").updated==1)
assert(c:redoOnce() and Import.preview(c,third,"merge").conflicts==1)
assert(c:undoOnce() and Import.apply(c,third,"merge"))
local firstId=c.doc.items[1].id
assert(Import.apply(c,first,"copy") and s.receipts.sender.items.a.localId~=firstId)
assert(c:undoOnce() and s.receipts.sender.items.a.localId==firstId)
local legacy={doc=first.doc}
assert(Import.apply(c,legacy,"copy") and s.receipts.sender.items.a.localId==firstId)
assert(not Import.apply(c,legacy,"merge"))
-- Both sides of a scoped replacement must be fully inside. Empty scoped
-- imports must not advance the replay boundary for unrelated regions.
world="scope";s,c=open()
local scope={kind="rect",x1=0,y1=0,x2=10,y2=10}
assert(Model.add(src,{kind="text",id="b",x=51,y=2,text="far"}))
assert(Model.add(src,{kind="line",id="edge",points={{x=3,y=2},{x=11,y=2}}}))
local initial=bundle()
local count=writes
assert(not Import.preview(c,initial,"copy",{kind="unknown"}))
assert(not Import.apply(c,initial,"copy",{ops={}}) and writes==count)
local q=assert(Import.preview(c,initial,"copy",scope))
assert(q.added==1 and q.outside==2 and writes==count)
assert(Import.apply(c,initial,"copy",scope) and #c.doc.items==1)
assert(Model.update(src,"a",{x=66}));local moved=bundle()
count=writes
assert(Import.preview(c,moved,"merge",scope).outside==3)
assert(Import.apply(c,moved,"merge",scope) and writes==count and c.doc.items[1].x==1)
assert(s.receipts.sender.revision==initial.source.revision)
assert(Import.apply(c,moved,"merge") and #c.doc.items==3)
assert(Model.update(src,"a",{x=4}));assert(Model.update(src,"b",{x=6}))
local inward=bundle();q=assert(Import.preview(c,inward,"merge",scope))
assert(q.outside==3 and q.updated==0)
assert(Import.apply(c,inward,"merge",scope) and c.doc.items[1].x==66 and c.doc.items[2].x==51)
assert(Import.apply(c,inward,"merge"))
assert(Model.update(src,"a",{text="changed"}));local last=bundle()
assert(Import.preview(c,last,"merge",scope).updated==1)
assert(Import.apply(c,last,"merge",scope) and open().doc.items[1].text=="changed")
getModStorage,getCurrentSaveName,isClient,getTimestampMs=savedStorage,savedName,savedClient,savedClock
print("P4 import transaction and history tests passed")
