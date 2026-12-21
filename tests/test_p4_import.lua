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
assert(not Store.openCurrent())
files[latest]=intact
s,c=open();c.selectedId=c.doc.items[1].id
assert(s.doc.items[1].text=="second" and s.receipts.sender.revision==second.source.revision)
assert(c:updateSelected({text="mine"}))
assert(Model.update(src,"a",{text="third"}))
local third=bundle()
assert(Import.preview(c,third,"merge").conflicts==1)
assert(c:undoOnce() and Import.preview(c,third,"merge").updated==1)
assert(c:redoOnce() and Import.preview(c,third,"merge").conflicts==1)
assert(c:undoOnce() and Import.apply(c,third,"merge"))
local firstId=c.doc.items[1].id
assert(Import.apply(c,first,"copy") and s.receipts.sender.items.a.localId==firstId)
assert(c.doc.items[2].id~=firstId and c.doc.items[2].text=="first" and not Import.preview(c,second,"merge"))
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
assert(q.added==1 and q.outside==2 and q.crossing==1 and writes==count)
assert(q.details[2].reason=="outside" and q.details[3].reason=="crossing boundary")
assert(Import.apply(c,initial,"copy",scope) and #c.doc.items==1)
assert(Model.update(src,"a",{x=66}));local moved=bundle()
count=writes
assert(Import.preview(c,moved,"merge",scope).outside==3)
assert(Import.apply(c,moved,"merge",scope) and writes==count and c.doc.items[1].x==1)
assert(s.receipts.sender.revision==initial.source.revision)
assert(Import.apply(c,moved,"merge") and #c.doc.items==3)
assert(Model.update(src,"a",{x=4}));assert(Model.update(src,"b",{x=6}))
local inward=bundle();q=assert(Import.preview(c,inward,"merge",scope))
assert(q.outside==3 and q.updated==0 and q.details[1].reason=="local outside")
assert(Import.apply(c,inward,"merge",scope) and c.doc.items[1].x==66 and c.doc.items[2].x==51)
assert(Import.apply(c,inward,"merge"))
assert(Model.update(src,"a",{text="changed"}));local last=bundle()
assert(Import.preview(c,last,"merge",scope).updated==1)
assert(Import.apply(c,last,"merge",scope) and open().doc.items[1].text=="changed")
-- Receipt-only advances must survive both directions of merge history.
src=assert(Model.new("sender"))
assert(Model.add(src,{kind="text",id="a",x=1,y=1,text="a"}));local v1=bundle()
assert(Model.add(src,{kind="text",id="b",x=2,y=1,text="b"}));local v2=bundle()
assert(Model.add(src,{kind="text",id="c",x=3,y=1,text="c"}));local v3=bundle()
assert(Model.remove(src,"b") and Model.remove(src,"c"));local v5=bundle()
for _,direction in ipairs({"undo","redo"}) do
    world=direction;s,c=open()
    assert(Import.apply(c,v1,"copy") and Import.apply(c,v2,"merge"))
    fault="close";assert(not Import.apply(c,v5,"merge"));fault=nil
    assert(c:undoOnce() and s.receipts.sender.revision==1 and Import.preview(c,v2,"merge").added==1)
    if direction=="redo" then
        assert(#c.redo==1)
    else
        assert(c:redoOnce() and s.receipts.sender.revision==2)
    end
    assert(Import.apply(c,v5,"merge") and s.receipts.sender.revision==5)
    if direction=="redo" then
        assert(c:redoOnce() and #c.doc.items==2 and s.receipts.sender.items.b)
    else
        assert(c:undoOnce() and #c.doc.items==1 and not s.receipts.sender.items.b)
    end
    assert(s.receipts.sender.revision==5 and not Import.apply(c,v3,"merge"),direction.." lowered replay boundary")
    if direction=="undo" then
        assert(c:undoOnce() and not s.receipts.sender)
        assert(c:redoOnce() and s.receipts.sender.revision==5)
    end
    assert(Store.saveCurrent(s))
    s,c=open()
    assert(not Import.preview(c,v3,"merge") and Import.preview(c,v5,"merge").unchanged==1)
end
-- Redo stamps every restored item with the same revision. Reusing by slot
-- and revision alone would silently duplicate the displaced neighbour.
world="stack";s,c=open();src=assert(Model.new("sender"))
for _,id in ipairs({"a","b","c"}) do assert(Model.add(src,{kind="text",id=id,x=1,y=2,text=id})) end
assert(Import.apply(c,bundle(),"copy") and c:undoOnce() and c:redoOnce())
assert(c.doc.items[1].revision==c.doc.items[2].revision)
local sender=Controller.new(src);sender.selectedId="a";assert(sender:reorder(true))
local reordered=bundle()
assert(Import.preview(c,reordered,"merge").updated==1)
assert(Import.apply(c,reordered,"merge"))
assert(c.doc.items[1].text=="b" and c.doc.items[2].text=="c" and c.doc.items[3].text=="a")
assert(c:undoOnce() and c.doc.items[1].text=="a" and s.receipts.sender.items.a.order==1)
assert(c:redoOnce() and c.doc.items[1].text=="b" and s.receipts.sender.items.a.order==3)
assert(Store.saveCurrent(s));s,c=open()
assert(s.receipts.sender.items.a.order==3 and Import.preview(c,reordered,"merge").unchanged==3)
c.selectedId=c.doc.items[1].id;assert(c:reorder(true) and c:undoOnce() and c:redoOnce())
assert(sender:reorder(false))
local conflict=Import.preview(c,bundle(),"merge")
assert(conflict.conflicts>0 and conflict.updated==0 and c.doc.items[3].text=="b")
-- A scoped repeat copy must not replace the original mapping, including
-- edits outside the scope. Only a merge enrolls newly seen source items.
world="detached";s,c=open();src=assert(Model.new("sender"))
assert(Model.add(src,{kind="text",id="a",x=1,y=1,text="one"}))
assert(Model.add(src,{kind="text",id="b",x=51,y=1,text="two"}))
assert(Import.apply(c,bundle(),"copy"))
local original=s.receipts.sender
c.selectedId=original.items.b.localId
assert(c:updateSelected({text="mine"}))
assert(Model.update(src,"a",{text="two-a"}))
assert(Model.update(src,"b",{text="two-b"}))
assert(Model.add(src,{kind="text",id="n",x=2,y=2,text="new"}))
local repeatWire=bundle()
local duplicate=assert(Import.preview(c,repeatWire,"copy",scope))
assert(duplicate.independentCopy and duplicate.added==2 and duplicate.outside==1)
assert(Import.apply(c,repeatWire,"copy",scope) and #c.doc.items==4)
assert(c:undoOnce() and #c.doc.items==2 and c:redoOnce() and #c.doc.items==4)
assert(Store.saveCurrent(s));s,c=open()
assert(s.receipts.sender.revision==original.revision and not s.receipts.sender.items.n)
assert(s.receipts.sender.items.a.localId==original.items.a.localId)
assert(Model.update(src,"a",{text="three-a"}))
assert(Model.update(src,"n",{text="three-n"}))
local nextWire=bundle()
local plan=assert(Import.preview(c,nextWire,"merge"))
assert(plan.updated==1 and plan.conflicts==1 and plan.added==1 and not plan.independentCopy)
assert(Import.apply(c,nextWire,"merge") and #c.doc.items==5)
assert(c.doc.items[1].text=="three-a" and c.doc.items[2].text=="mine")
assert(c.doc.items[3].text=="two-a" and c.doc.items[4].text=="new")
assert(c.doc.items[5].text=="three-n" and c.doc.items[5].layerId==c.doc.items[1].layerId)
assert(c.doc.items[5].layerId~=c.doc.items[4].layerId and s.receipts.sender.items.n.localId==c.doc.items[5].id)
-- Three runs share a creation revision. Undo and draw again: the numeric
-- allocator reuses the third ID, but that old fragment still exists remotely.
world="fragment_receiver"
s,c=open()
src=assert(Model.new("runs"))
local pen=assert(Controller.new(src))
assert(pen:beginFreehand())
for i=1,3 do assert(pen:addFreehandPoint(i,0));assert(pen:breakFreehand()) end
assert(pen:finishFreehand())
local oldId=src.items[3].id
assert(Import.apply(c,bundle(),"copy"))
assert(pen:undoOnce() and pen:beginFreehand() and pen:addFreehandPoint(77,42) and pen:finishFreehand())
assert(src.items[1].id==oldId)
local fromDisk=assert(Model.decode(assert(Model.encode(src))))
assert(fromDisk.items[1].generation==3)
assert(not Model.update(src,oldId,{generation=1}))
local wire=bundle()
assert(wire.source.items[1].generation==3)
local malformed=Model.clone(wire);malformed.source.items[1].generation=4
assert(not Share.encode(malformed.doc,malformed.source))
local applied,stats=Import.apply(c,wire,"merge")
assert(applied and stats.added==1 and stats.updated==0 and #c.doc.items==4)
assert(c.doc.items[3].points[1].x==3 and c.doc.items[4].points[1].x==77)
s,c=open()
assert(Import.preview(c,wire,"merge").unchanged==1)
assert(pen:updateSelected({points={{x=88,y=42}}}))
assert(Import.apply(c,bundle(),"merge"))
assert(#c.doc.items==4 and c.doc.items[3].points[1].x==3 and c.doc.items[4].points[1].x==88)
assert(c:undoOnce() and c.doc.items[4].points[1].x==77 and c:redoOnce())
assert(Store.saveCurrent(s) and open().doc.items[4].points[1].x==88)
do
    world="selection_rebind";s,c=open();src=assert(Model.new("selection_source"))
    for _,id in ipairs({"a","b","c"}) do assert(Model.add(src,{kind="text",id=id,x=2,y=3,text=id})) end
    assert(Import.apply(c,bundle(),"copy"))
    local a,b=c.doc.items[1].id,c.doc.items[2].id
    assert(c:setSelection({a,b},a))
    local author=assert(Controller.new(src));author.selectedId="a";assert(author:reorder(true))
    local changed=bundle()
    fault="partial";assert(not Import.apply(c,changed,"merge"));fault=nil
    assert(c.selectedId==a and c:selectionCount()==2 and c.doc.items[1].id==a)
    assert(Import.apply(c,changed,"merge"))
    assert(c.doc.items[3].id==a and c.selectedId==a and c:isSelected(b) and c:selectionCount()==2)
    assert(c:undoOnce() and c.doc.items[1].id==a and c:isSelected(b) and c.selectedId==a)
    assert(c:redoOnce() and c.doc.items[3].id==a and c:selectionCount()==2)
    assert(author:addLayer("top","Top"))
    author.selectedId="a";assert(author:assignSelectedToLayer("top"))
    assert(Import.apply(c,bundle(),"merge"))
    assert(c.selectedId==a and c.activeLayerId==c:selected().layerId and c.activeLayerId==s.receipts.selection_source.layers.top)
    c.selectedId="import_copy_fresh"
    assert(Model.add(src,{kind="text",id="fresh",x=1,y=1,text="new"}))
    assert(Import.apply(c,bundle(),"merge"))
    assert(c:selectionCount()==0 and not c.selectedId)
end
do
    world="group_history";s,c=open();src=assert(Model.new("group_author"))
    for i=1,3 do assert(Model.add(src,{kind="text",id="g"..i,x=i,y=1,text="label",groupId="local"})) end
    local incoming=bundle(pack)
    assert(Import.preview(c,incoming,"copy").groupsCreated==1 and #s.doc.items==0)
    fault="partial";assert(not Import.apply(c,incoming,"copy"));fault=nil
    assert(#s.doc.items==0 and not s.receipts.group_author and #c.undo==0)
    local ok,r=Import.apply(c,incoming,"copy");assert(ok and r.groupsCreated==1 and #c.undo==1)
    local id=s.doc.items[1].groupId
    assert(id and id~="local" and id==s.doc.items[3].groupId)
    assert(c:undoOnce() and #s.doc.items==0 and not s.receipts.group_author)
    assert(c:redoOnce() and s.doc.items[1].groupId==id)
    for i,item in ipairs(s.doc.items) do
        assert(Json.encode(item)==s.receipts.group_author.items["g"..i].baseline)
    end
    assert(Store.saveCurrent(s));s,c=open()
    assert(s.doc.items[3].groupId==id and Import.preview(c,incoming,"merge").unchanged==3)
end
getModStorage,getCurrentSaveName,isClient,getTimestampMs=savedStorage,savedName,savedClient,savedClock
print("P4 import transaction and history tests passed")
