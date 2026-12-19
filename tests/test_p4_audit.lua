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
-- A failed close must not publish a new generation or block later saves.
local s,c=open()
assert(c:create({kind="text",id="a",x=1,y=1,text="first"}))
fault="partial";assert(not Store.saveCurrent(s));fault=nil
assert(#open().doc.items==0)
assert(Store.saveCurrent(s))
for _,text in ipairs({"second","third"}) do
    local previous=open().doc.items[1].text
    assert(c:updateSelected({text="uncommitted"}))
    fault="close";assert(not Store.saveCurrent(s));fault=nil
    assert(open().doc.items[1].text==previous)
    assert(c:updateSelected({text=text}))
    assert(Store.saveCurrent(s) and open().doc.items[1].text==text)
end
world="elsewhere";assert(not Store.saveCurrent(s) and #open().doc.items==0)
world="local";assert(open().doc.items[1].text=="third")

-- Accepting a newer unchanged board must reject a superseded addition.
world="merge";s,c=open()
local first=bundle();assert(Import.apply(c,first,"copy"))
assert(Model.add(src,{kind="text",id="b",x=2,y=1,text="removed"}))
local middle=bundle();assert(Model.remove(src,"b"));local latest=bundle()
fault="close";assert(not Import.apply(c,latest,"merge"));fault=nil
assert(s.receipts.sender.revision==1 and open().receipts.sender.revision==1)
assert(Import.apply(c,latest,"merge") and #c.undo==1)
assert(s.receipts.sender.revision==latest.source.revision)
s,c=open();local n=writes
assert(not Import.apply(c,middle,"merge") and #s.doc.items==1)
assert(Import.apply(c,latest,"merge") and writes==n and #c.undo==0)
local bad=Model.clone(first);bad.source.items[1].revision=bad.source.revision+1
assert(not Share.encode(bad.doc,bad.source))

-- A receipt-only merge must survive undo/redo of another sender's copy.
world="independent";s,c=open()
local other=Model.clone(first);other.source.boardId="other"
assert(Import.apply(c,first,"copy") and Import.apply(c,other,"copy"))
assert(Import.apply(c,latest,"merge") and #c.undo==2)
assert(c:undoOnce() and not s.receipts.other and #s.doc.items==1)
assert(s.receipts.sender.revision==latest.source.revision and not Import.preview(c,middle,"merge"))
assert(c:redoOnce() and s.receipts.other and #s.doc.items==2)
assert(Store.saveCurrent(s))
s,c=open()
assert(not Import.preview(c,middle,"merge") and Import.preview(c,other,"merge").unchanged==1)

-- Deleted mappings must stay reserved across copies from different boards.
world="cross";s,c=open();assert(Import.apply(c,first,"copy"))
c.selectedId=s.doc.items[1].id;assert(c:deleteSelected());assert(c:removeLayer(s.receipts.sender.layers.default))
local original=src;src=assert(Model.new("other"));assert(Model.add(src,{kind="text",id="a",x=2,y=1,text="other"}))
assert(Import.apply(c,bundle(),"copy"))
s,c=open()
assert(s.receipts.sender.layers.default~=s.receipts.other.layers.default)
assert(s.receipts.sender.items.a.localId~=s.receipts.other.items.a.localId)
src=original;assert(Model.add(src,{kind="text",id="new",x=3,y=2,text="new"}))
local accepted,r=Import.apply(c,bundle(),"merge")
assert(accepted and r.added==0 and r.conflicts==2 and #s.doc.items==1 and s.doc.items[1].text=="other")

-- History can restore an untagged empty list. Both envelopes must round-trip.
world="empty";s,c=open();assert(c:create({kind="text",id="a",x=1,y=1,text="first"}));assert(c:undoOnce())
local raw=assert(Share.encode(s.doc));local decoded=assert(Share.decode(raw))
assert(#decoded.doc.items==0 and Json.getContainerType(decoded.doc.items)=="array")
assert(Share.decode(assert(Share.encode(s.doc,nil,pack))).packJson==pack)
local hidden=assert(Model.new("private"));hidden.layers[1].name="hidden_name";hidden.layers[1].visible=false
assert(Model.add(hidden,{kind="text",id="private_note",x=1,y=2,text="hidden_text"}))
local filtered,report=assert(Export.makeDocument(hidden,{kind="full"}))
raw=assert(Share.encode(filtered,report.source))
assert(not raw:find("hidden_name") and not raw:find("hidden_text") and not raw:find("private_note"))
local large="x";while #large<Share.MAX_CHARS do large=large..large end
assert(not Share.decode(large.."x") and not Export.decode(large) and not Model.decode(large))
getModStorage,getCurrentSaveName,isClient,getTimestampMs=savedStorage,savedName,savedClient,savedClock
print("P4 canvas save, replay, mapping and sharing audit passed")
