if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Store=require("CML_CanvasStore")
local Model=require("CML_CanvasModel")
local Import=require("CML_CanvasImport")
local Controller=require("CML_CanvasController")
local Share=require("CML_CanvasShare")
local Export=require("CML_CanvasExport")
local storage,name,client,clock=getModStorage,getCurrentSaveName,isClient,getTimestampMs
local files,world,failNext,unreadable,noDelete,noWrite={}, "first"
getCurrentSaveName=function() return "Sandbox/"..world end
getTimestampMs=function() return 1700000000000 end
isClient=function() return false end
getModStorage=function()
    return {
        exists=function(_,p) return files[p]~=nil end,
        reader=function(_,p)
            if unreadable then return nil end
            local raw=files[p]
            return {readLine=function() local v=raw;raw=nil;return v end,close=function() end}
        end,
        writer=function(_,p)
            if noWrite then return nil end
            return {write=function(_,v)
                files[p]=v
                if failNext then failNext=nil;unreadable=true end
            end,close=function() end}
        end,
        delete=function(_,p) if noDelete then return false end;files[p]=nil;return true end
    }
end
local function open() return assert(Store.openCurrent()) end
local src=assert(Model.new("sender"))
assert(Model.add(src,{kind="text",id="one",text="import",x=1,y=2}))
local board,r=assert(Export.makeDocument(src,{kind="full"}))
local bundle=assert(Share.decode(assert(Share.encode(board,r.source))))
local function failedCopy(s)
    local c=assert(Controller.new(s.doc))
    assert(Import.bind(c))
    local old=assert(Model.encode(s.doc))
    failNext=true
    assert(not Import.apply(c,bundle,"copy") and unreadable)
    assert(Model.encode(s.doc)==old and not s.receipts.sender and #c.undo==0)
    assert(not Store.openCurrent() and not Store.saveCurrent(s))
    unreadable=false
    return c
end
-- Reopening before retry must not expose an unconfirmed import, even if
-- the original editor is gone or deletion itself initially fails.
local s=open()
local c=failedCopy(s)
world="elsewhere";assert(#open().doc.items==0);world="first"
noDelete=true;assert(not Store.openCurrent());noDelete=false
assert(#open().doc.items==0 and not files[s.route.base..".a"])
assert(Import.apply(c,bundle,"copy") and #open().doc.items==1)
world="saved";s=open()
assert(Model.add(s.doc,{kind="text",id="one",text="saved",x=1,y=2}))
assert(Store.saveCurrent(s))
assert(Model.update(s.doc,"one",{text="draft"}))
failNext=true;assert(not Store.saveCurrent(s) and s.generation==1)
unreadable=false
assert(Model.update(s.doc,"one",{text="edited again"}))
assert(Store.saveCurrent(s) and open().doc.items[1].text=="edited again")
local a,b=s.route.base..".a",s.route.base..".b"
local oldA,oldB=files[a],files[b]
c=failedCopy(s)
noWrite=true;assert(not Store.openCurrent());noWrite=false
assert(#open().doc.items==1 and files[a]==oldA and files[b]==oldB)
assert(Import.apply(c,bundle,"copy") and #open().doc.items==2)
-- A complete unsupported newer slot must never be silently recycled after
-- falling back to the older, valid slot. Check both fresh and stale sessions.
local Json=require("CML_Json")
local current,other=files[a],files[b]
-- Cut the actual envelope both inside the escaped payload and just after
-- nested receipt objects. Neither closing delimiter finishes the envelope.
local function recoverPrefix(raw)
    files[a]=raw
    local recovered=open()
    assert(recovered.active==2 and #recovered.doc.items==1 and not recovered.receipts.sender)
    assert(files[a]==raw and files[b]==other)
    files[a]=current
end
local receiptStart=assert(current:find('"receipts":',1,true))
local nestedEnd=assert(current:find('},"layers":',receiptStart,true))
local arrayEnd=assert(current:find("]",1,true))
recoverPrefix(current:sub(1,nestedEnd))
files[a]=current:sub(1,nestedEnd)
local retry=open()
assert(Store.saveCurrent(retry) and retry.active==1 and files[b]==other)
assert(#open().doc.items==1)
files[a]=current
recoverPrefix(current:sub(1,arrayEnd))
recoverPrefix(current:sub(1,-2))
recoverPrefix('{"receipts":{"items":[]}  ')
recoverPrefix('{"payload":"escaped \\" }')
for _,tail in ipairs({'tru','fals','nu','-','1.','1e+','"abc\\','"\\u00'}) do
    recoverPrefix('{"x":'..tail)
end
for _,raw in ipairs({'{"version":2} trailing','{"version":1,"version":2}', '{"x":]}', '{"x":tru}', '{"x":"\\u00"}',
    '{"n":1.}', '{"n":1e}', '{"n":1e+}', '[]','null','false','42','"foreign"'}) do
    files[a]=raw
    assert(not Store.openCurrent() and not Store.saveCurrent(s),raw)
    assert(files[a]==raw and files[b]==other)
end
files[a]=current
local function protect(mutate)
    local rec=assert(Json.decode(current))
    local data=assert(Json.decode(rec.payload))
    mutate(rec,data,rec.receipts.sender,rec.receipts.sender.items.one)
    rec.payload=assert(Json.encode(data))
    local future=assert(Json.encode(rec))
    files[a]=future
    assert(not Store.openCurrent() and not Store.saveCurrent(s))
    assert(files[a]==future and files[b]==other)
    files[a]=current
end
protect(function(_,data) data.version=3 end)
protect(function(rec) rec.version=3 end)
protect(function(rec) rec.version=2 end)
protect(function(_,data) data.items[1].style={future=true} end)
protect(function(rec) rec.future={a={b={c={d={e={f={}}}}}}} end)
protect(function(rec) rec.scope=nil end)
protect(function(_,_,r) r.future=true end)
protect(function(_,_,_,v) v.future=true end)
protect(function(_,_,r,v) v.revision=r.revision+1 end)
protect(function(rec,_,r)
    local second=Model.clone(r)
    second.boardId="other"
    second.items={}
    rec.receipts.other=second
end)
protect(function(rec,_,r)
    local second=Model.clone(r)
    second.boardId="other"
    second.layers.default="other_layer"
    local item=assert(Json.decode(second.items.one.baseline))
    item.layerId="other_layer"
    second.items.one.baseline=assert(Json.encode(item))
    rec.receipts.other=second
end)
for _,n in ipairs({0,1.5,Model.MAX_ITEMS+1,"1"}) do protect(function(_,_,_,v) v.order=n end) end
for _,n in ipairs({false,1,Model.MAX_ITEMS}) do
    local rec=assert(Json.decode(current))
    rec.receipts.sender.items.one.order=n or nil
    files[a]=assert(Json.encode(rec))
    assert(#open().doc.items==2)
end
files[a]=current
-- An external replacement during the outage must survive recovery.
failNext=true;assert(not Store.saveCurrent(s));unreadable=false
files[b]="another writer"
assert(not Store.saveCurrent(s) and files[b]=="another writer")
local d=assert(Model.new("named"))
failNext=true;assert(not Store.write("named",d));unreadable=false
assert(Store.write("named",d) and Store.read("named").boardId=="named")
getModStorage,getCurrentSaveName,isClient,getTimestampMs=storage,name,client,clock
print("P4 deferred canvas readback recovery passed")
