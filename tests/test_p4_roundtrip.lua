-- M3-5: exercise real model, controller, store and share modules together.
-- Only the host's storage and world identity are simulated.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local Store=require("CML_CanvasStore")
local Export=require("CML_CanvasExport")
local Share=require("CML_CanvasShare")
local Import=require("CML_CanvasImport")
local Json=require("CML_Json")
local oldStorage,oldName,oldClient,oldClock=getModStorage,getCurrentSaveName,isClient,getTimestampMs
local files,world,writes={},"M35Sender",0
getCurrentSaveName=function() return "Sandbox/"..world end
isClient=function() return false end
getTimestampMs=function() return 1780000000000 end
getModStorage=function()
    return {
        exists=function(_,p) return files[p]~=nil end,
        reader=function(_,p)
            local raw=files[p]
            return {readLine=function() local line=raw;raw=nil;return line end,close=function() end}
        end,
        writer=function(_,p)
            assert(p:sub(1,7)=="canvas/")
            local pending
            return {write=function(_,raw) pending=raw end,close=function() files[p]=pending;writes=writes+1 end}
        end,
        delete=function(_,p) files[p]=nil;return true end,
    }
end
local function open()
    local s=assert(Store.openCurrent())
    local c=assert(Controller.new(s.doc));assert(Import.bind(c))
    return s,c
end
local function reopen(s)
    local raw=assert(Model.encode(s.doc))
    assert(Store.saveCurrent(s))
    local r,c=open()
    assert(r.doc~=s.doc and Model.encode(r.doc)==raw and #c.undo==0 and #c.redo==0)
    return r,c
end
local function point(x,y) return {x=x,y=y} end
local function content(item)
    local v=Model.clone(item);v.id=nil;v.revision=nil;v.generation=nil;v.layerId=nil
    return assert(Json.encode(v))
end
-- Check all properties except the revision, which advances on undo and redo.
local function edit(c,id,patch,vertex)
    assert(c:setSelection({id},id))
    local initial=assert(c:selected())
    local old,rev,n=content(initial),c.doc.revision,#c.undo
    local expected=Model.clone(initial)
    for k,v in pairs(patch) do expected[k]=v end
    local changed=content(expected)
    assert(changed~=old)
    if vertex then
        local p=patch.points[vertex]
        assert(c:beginVertex(vertex) and c:vertexTo(p.x,p.y))
        assert(content(c:selected())==changed and c.doc.revision==rev and #c.undo==n)
        assert(c:commit())
    else
        assert(c:updateSelected(patch))
    end
    assert(#c.undo==n+1 and c.doc.revision==rev+1 and content(c:selected())==changed)
    assert(c:undoOnce() and c.selectedId==id and content(c:selected())==old)
    assert(c:redoOnce() and c.selectedId==id and content(c:selected())==changed)
    assert(c:selected().revision==c.doc.revision and c.doc.revision==rev+3)
end
-- Exercise the same editable properties after storage and after ID remapping.
local function revise(c,item,recipient)
    local k,step=item.kind,recipient and 2 or 1
    local style=Model.clone(item.style)
    if k=="text" or k=="note" then
        style.fontSize=(style.fontSize or 16)+step
        style.align=recipient and "right" or "left"
        if k=="note" then
            style.wrapWidth=style.wrapWidth+10*step
            style.lineColors[3]=recipient and "#007755" or "#aa5500"
        end
        edit(c,item.id,{text=item.text..(recipient and " / local" or " / shared"),style=style})
    elseif k=="circle" then edit(c,item.id,{r=item.r+step})
    elseif k=="ellipse" then edit(c,item.id,{rx=item.rx+step,ry=item.ry+step/2})
    elseif k=="rect" then edit(c,item.id,{x2=item.x2+step,y2=item.y2+step})
    elseif k=="freehand" then
        style.width=style.width+step
        style.smoothing=recipient and 0.75 or 0.25
        edit(c,item.id,{style=style})
    else
        local points=Model.clone(item.points)
        local index=k=="polygon" and 3 or 2
        points[index].x=points[index].x+step
        points[index].y=points[index].y+step
        edit(c,item.id,{points=points},index)
    end
end
local source,c=open()
local examples={
    {{kind="text",x=4,y=5,text="Road",style={fontSize=18,ink="#102030",align="center"}},{text="Road \"A\""}},
    {{kind="note",x=8,y=9,text="A\nB",style={wrapWidth=125,lineColors={"#ff0000","#0000ff"}}},{text="A\nB\nC"}},
    {{kind="circle",cx=15,cy=20,r=4},{r=6.25}},
    {{kind="ellipse",cx=30,cy=20,rx=4,ry=2},{ry=3}},
    {{kind="rect",x1=40,y1=5,x2=60,y2=20},{x2=55}},
    {{kind="line",points={point(0,30),point(10,30)}},{points={point(1,30),point(10,35)}}},
    {{kind="arrow",points={point(20,30),point(30,30)},style={arrow="both",width=2}},{points={point(20,30),point(30,35)}}},
    {{kind="polyline",points={point(40,30),point(50,35),point(60,30)}},{points={point(40,30),point(50,37),point(60,30)}}},
    {{kind="polygon",points={point(75,30),point(85,30),point(80,40)}},{points={point(75,30),point(85,30),point(80,44)}}},
}
for i,pair in ipairs(examples) do
    if i==3 then assert(c:addLayer("marks","Marks")) end
    local v=pair[1];v.id="original_"..v.kind
    v.style=v.style or {width=2.5,dash={3,4},color={r=0.5,g=0.25,b=1,a=0.75}}
    assert(c:create(v));edit(c,v.id,pair[2])
end
local function draw(y)
    assert(c:beginFreehand({minDistance=0,style={width=2,color="#112233",alpha=0.7}}))
    for x=0,100,25 do assert(c:addFreehandPoint(x,y)) end
    assert(c:finishFreehand());return c.selectedId
end
local untouched=draw(60)
edit(c,untouched,{style={width=3,color="#123abc",smoothing=0.5}})
local cut=draw(100)
local prior=content(c:selected())
assert(c:beginEraser(50,90,{radius=2,selectedOnly=true}))
assert(c:finishEraser(50,110) and #c.doc.items==12)
local left,right=c.doc.items[11],c.doc.items[12]
assert(left.id==cut and right.id~=cut and left.points[#left.points].x==47 and right.points[1].x==53)
assert(c:undoOnce() and #c.doc.items==11 and content(c:selected())==prior)
assert(c:redoOnce() and #c.doc.items==12 and content(c.doc.items[11])==content(left) and content(c.doc.items[12])==content(right))
assert(c:selectionCount()==2 and c:isSelected(right.id))
edit(c,left.id,{style={width=4,color="#111111"}})
edit(c,right.id,{style={width=5,color="#222222"}})
source,c=reopen(source)
local reopenedRevision=source.doc.revision
for i=1,12 do
    local item=source.doc.items[i]
    assert(c:setActiveLayer(item.layerId))
    revise(c,item,false)
    assert(c:selected().id==item.id and c:selected().revision>reopenedRevision)
end
assert(#c.undo==12 and source.doc.revision==reopenedRevision+36)
source,c=reopen(source)
local sourceRaw=assert(Model.encode(source.doc))
local exported,report=assert(Export.makeDocument(source.doc,{kind="full"}))
assert(#exported.items==12 and #exported.layers==2)
local decoded,metadata=assert(Export.decode(assert(Export.encode(exported,report.source))))
local wire=assert(Share.encode(decoded,metadata))
assert(not wire:find(world) and not wire:find("receipts"))
local share=assert(Share.decode(wire))
for i,v in ipairs(source.doc.items) do
    local copy,meta=share.doc.items[i],share.source.items[i]
    assert(copy.id~=v.id and content(copy)==content(v) and copy.layerId==v.layerId)
    assert(meta.sourceId==v.id and meta.id==copy.id and meta.revision==v.revision)
end
world="M35Recipient"
local target,receiver=open()
assert(target.doc.boardId~=source.doc.boardId)
local n=writes
assert(Import.preview(receiver,share,"copy").added==12 and writes==n and #target.doc.items==0)
local ok,result=Import.apply(receiver,share,"copy")
assert(ok and result.added==12 and writes==n+1 and #receiver.undo==1)
assert(receiver:undoOnce() and #target.doc.items==0 and #target.doc.layers==1 and not target.receipts[source.doc.boardId])
assert(receiver:redoOnce() and #target.doc.items==12 and #target.doc.layers==3)
target,receiver=reopen(target)
assert(Import.preview(receiver,share,"merge").unchanged==12)
local receipt=assert(target.receipts[source.doc.boardId])
for i,original in ipairs(source.doc.items) do
    local item=target.doc.items[i]
    assert(item.id==receipt.items[original.id].localId and item.id~=original.id and item.id~=share.doc.items[i].id)
    assert(item.layerId==receipt.layers[original.layerId] and item.layerId~=original.layerId)
    assert(content(item)==content(original) and receiver:setActiveLayer(item.layerId))
    revise(receiver,item,true)
    local revised=receiver:selected()
    local style=Model.clone(revised.style);style.alpha=0.25+i/100
    edit(receiver,item.id,{style=style})
    assert(receiver:beginMove(0,0) and receiver:moveTo(2,3) and receiver:commit())
    local moved=receiver:selected()
    if moved.points then
        for j,p in ipairs(revised.points) do
            assert(moved.points[j].x==p.x+2 and moved.points[j].y==p.y+3)
        end
    elseif moved.cx then assert(moved.cx==revised.cx+2 and moved.cy==revised.cy+3)
    elseif moved.x1 then assert(moved.x1==revised.x1+2 and moved.y2==revised.y2+3)
    else assert(moved.x==revised.x+2 and moved.y==revised.y+3) end
end
target,receiver=reopen(target)
assert(Import.preview(receiver,share,"merge").conflicts==12)
assert(target.doc.items[1].text=='Road "A" / shared / local' and target.doc.items[1].style.fontSize==21)
assert(target.doc.items[2].style.wrapWidth==155 and target.doc.items[2].style.lineColors[3]=="#007755")
assert(target.doc.items[8].points[2].x==55 and target.doc.items[9].points[3].y==50)
assert(target.doc.items[11].points[3].x==49 and target.doc.items[12].points[1].x==55)
assert(Share.encode(share.doc,share.source)==wire)
world="M35Sender"
local again=open();assert(Model.encode(again.doc)==sourceRaw)
-- V1 notes without annotation fields remain ordinary notes, even when their
-- entire text is a number. Generated markers and callouts keep independent
-- source identities across reopens, local edits and incremental imports.
do
    local A=require("CML_CanvasAnnotations")
    local legacy=assert(Model.decode([[{"format":"CML_CANVAS_V1","version":1,"boardId":"old","revision":1,"items":[{"id":"plain","kind":"note","text":"999","x":10,"y":20,"revision":1}]}]]))
    assert(A.tool(legacy.items[1])=="note" and A.nextNumber(legacy)=="1")
    world="AnnotationSender"
    local sender,pen=open()
    assert(pen:create(legacy.items[1]))
    for i=1,2 do
        local marker=assert(A.number(sender.doc,point(i*10,40),"default",{ink="#224466"}))
        assert(marker.text==tostring(i) and marker.numbered and pen:create(marker))
    end
    for i=1,2 do
        local note=A.callout(point(i*20,80),point(i*20+10,120),"default",{fontSize=17})
        note.text="Label "..i;assert(pen:create(note))
    end
    local board=sender.doc.boardId
    local ids,gens={},{}
    for i,v in ipairs(sender.doc.items) do ids[i],gens[i]=v.id,v.generation end
    local function bundle()
        local out,report=assert(Export.makeDocument(sender.doc,{kind="full"}))
        local decoded=assert(Share.decode(assert(Share.encode(out,report.source))))
        for i,v in ipairs(sender.doc.items) do
            local meta=decoded.source.items[i]
            assert(meta.sourceId==ids[i] and meta.generation==gens[i] and meta.revision==v.revision)
            assert(content(decoded.doc.items[i])==content(v))
        end
        return decoded
    end
    sender,pen=reopen(sender)
    assert(A.nextNumber(sender.doc)=="3" and A.tool(sender.doc.items[4])=="callout")
    local first=bundle()
    world="AnnotationRecipient"
    local localStore,editor=open()
    assert(Import.apply(editor,first,"copy") and #editor.doc.items==5)
    assert(editor:undoOnce() and #editor.doc.items==0 and not localStore.receipts[board])
    assert(editor:redoOnce() and #editor.doc.items==5)
    localStore,editor=reopen(localStore)
    local localIds,localGens={},{}
    for i,v in ipairs(editor.doc.items) do
        localIds[i],localGens[i]=v.id,v.generation
        assert(v.id~=ids[i] and content(v)==content(sender.doc.items[i]))
    end
    local function identities(n)
        local receipt=assert(localStore.receipts[board])
        for i=1,n do
            local v=editor.doc.items[i]
            local m=assert(receipt.items[ids[i]])
            assert(m.localId==localIds[i] and v.id==localIds[i] and v.generation==localGens[i])
            assert(m.generation==gens[i])
        end
        assert(A.tool(editor.doc.items[1])=="note" and editor.doc.items[1].text=="999")
    end
    identities(5)
    edit(editor,localIds[2],{style={ink="#AABBCC",align="center"}})
    edit(editor,localIds[4],{leader=point(12,34)})
    assert(editor:beginMove(0,0) and editor:moveTo(5,7) and editor:commit())
    local moved=editor:selected()
    assert(moved.x==35 and moved.y==127 and moved.leader.x==17 and moved.leader.y==41)
    local mineMarker,mineCallout=content(editor.doc.items[2]),content(moved)
    localStore,editor=reopen(localStore)
    Store.clearReopenCache()
    world="AnnotationSender";sender,pen=open()
    edit(pen,ids[2],{x=99})
    edit(pen,ids[3],{y=96})
    edit(pen,ids[4],{text="New shared caption"})
    edit(pen,ids[5],{text="Updated",leader=point(123,147)})
    assert(pen:create(assert(A.number(sender.doc,point(140,160),"default"))))
    ids[6],gens[6]=pen.selectedId,pen:selected().generation
    assert(pen:selected().text=="3" and A.nextNumber(sender.doc)=="4")
    sender,pen=reopen(sender)
    local second=bundle()
    Store.clearReopenCache()
    world="AnnotationRecipient";localStore,editor=open()
    local count=writes
    local preview=assert(Import.preview(editor,second,"merge"))
    assert(preview.conflicts==2 and preview.updated==2 and preview.unchanged==1 and preview.added==1 and writes==count)
    local applied,stats=Import.apply(editor,second,"merge")
    assert(applied and stats.conflicts==2 and #editor.undo==1 and writes==count+1)
    localIds[6],localGens[6]=editor.doc.items[6].id,editor.doc.items[6].generation
    local function checkMerged()
        identities(6)
        local items=editor.doc.items
        assert(#items==6 and content(items[2])==mineMarker and content(items[4])==mineCallout)
        assert(items[3].numbered and items[3].text=="2" and items[3].y==96)
        assert(items[5].text=="Updated" and items[5].leader.x==123 and items[5].leader.y==147)
        assert(items[6].numbered and items[6].text=="3" and A.nextNumber(editor.doc)=="4")
    end
    checkMerged()
    assert(editor:undoOnce() and #editor.doc.items==5 and not localStore.receipts[board].items[ids[6]])
    identities(5)
    assert(content(editor.doc.items[2])==mineMarker and content(editor.doc.items[4])==mineCallout)
    assert(editor.doc.items[3].y==40 and editor.doc.items[5].leader.x==40 and editor.doc.items[5].text=="Label 2")
    assert(editor:redoOnce());checkMerged()
    localStore,editor=reopen(localStore);checkMerged()
    Store.clearReopenCache();localStore,editor=open();checkMerged()
    local replay=assert(Import.preview(editor,second,"merge"))
    assert(replay.conflicts==2 and replay.unchanged==4 and replay.added==0 and replay.updated==0)
    assert(not Import.apply(editor,first,"merge"))
    checkMerged()
end
-- A shop can be edited locally while a remote change to its neighbour's
-- guide arrives. Art, local paths and transient font metrics never travel.
do
    world="MallCreator"
    local sender,pen=open()
    local list={kind="note",x=80,y=40,text="Mill\n10L\n2F",leader=point(120,90),leaderRoute="hv",
        style={layout="list",fontId="ink",fontVersion=1,titleSize=29,titleInk="#e0cb82",
            fontSize=18,bracket="both",lineColors={"#AABBCC","#88CCDD","#CCBBAA"}}}
    assert(pen:create(list))
    local sourceId=pen.selectedId
    assert(pen:create({kind="text",x=170,y=45,text="Shop 1\n-1F",style={layout="vertical",
        fontId="rice",fontVersion=1,columnGap=8}}))
    assert(pen:create({kind="note",x=200,y=40,text="A<br>2F\nB<br>1F",style={layout="columns",
        fontId="slate",fontVersion=1,columnGap=20,bracket="right"}}))
    local function bundle()
        local out,report=assert(Export.makeDocument(sender.doc,{kind="rect",x1=0,y1=0,x2=300,y2=200}))
        local wire=assert(Share.encode(out,report.source))
        assert(#out.items==3 and not wire:find("cmlfonts",1,true) and not wire:find("adapter",1,true))
        local decoded=assert(Share.decode(wire))
        assert(decoded.doc.version==2 and decoded.doc.items[1].style.fontId=="ink")
        return decoded
    end
    sender,pen=reopen(sender)
    local first=bundle()
    world="MallReader"
    local reader,pencil=open()
    assert(Import.apply(pencil,first,"copy"))
    Store.clearReopenCache();reader,pencil=open()
    assert(Import.preview(pencil,first,"merge").unchanged==3)
    local shop=reader.doc.items[2]
    local style=Model.clone(shop.style)
    style.fontId="reed"
    edit(pencil,shop.id,{text="Shop 2\n-1F",style=style})
    reader,pencil=reopen(reader)
    local mine=content(reader.doc.items[2])
    world="MallCreator"
    Store.clearReopenCache();sender,pen=open()
    edit(pen,sourceId,{text="Mill\n20L\n2F"})
    sender,pen=reopen(sender)
    local second=bundle()
    world="MallReader"
    Store.clearReopenCache();reader,pencil=open()
    local ok,delta=Import.apply(pencil,second,"merge")
    assert(ok and delta.updated==1 and delta.conflicts==1 and delta.unchanged==1)
    assert(pencil:undoOnce() and reader.doc.items[1].text==list.text)
    assert(pencil:redoOnce())
    reader,pencil=reopen(reader)
    Store.clearReopenCache();reader,pencil=open()
    local updated=reader.doc.items[1]
    assert(updated.text=="Mill\n20L\n2F" and updated.leaderRoute=="hv" and updated.leader.x==120)
    assert(updated.style.titleSize==29 and updated.style.fontId=="ink" and updated.style.lineColors[3]=="#CCBBAA")
    assert(content(reader.doc.items[2])==mine and reader.doc.items[2].style.fontId=="reed")
    assert(reader.doc.items[3].style.fontId=="slate" and reader.doc.items[3].style.columnGap==20)
    local replay=assert(Import.preview(pencil,second,"merge"))
    assert(replay.updated==0 and replay.added==0 and replay.unchanged==2 and replay.conflicts==1)
end
getModStorage,getCurrentSaveName,isClient,getTimestampMs=oldStorage,oldName,oldClient,oldClock
print("P4 roundtrip passed: editable strokes, numbers, callouts and four built-in guide faces")
