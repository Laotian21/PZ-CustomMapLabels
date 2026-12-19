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
    local v=Model.clone(item);v.id=nil;v.revision=nil;v.layerId=nil
    return assert(Json.encode(v))
end
-- Check all properties except the revision, which advances on undo and redo.
local function edit(c,id,patch)
    c.selectedId=id
    local initial=assert(c:selected())
    local old,rev,n=content(initial),c.doc.revision,#c.undo
    local expected=Model.clone(initial)
    for k,v in pairs(patch) do expected[k]=v end
    local changed=content(expected)
    assert(changed~=old and c:updateSelected(patch))
    assert(#c.undo==n+1 and c.doc.revision==rev+1 and content(c:selected())==changed)
    assert(c:undoOnce() and c.selectedId==id and content(c:selected())==old)
    assert(c:redoOnce() and c.selectedId==id and content(c:selected())==changed)
    assert(c:selected().revision==c.doc.revision and c.doc.revision==rev+3)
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
edit(c,left.id,{style={width=4,color="#111111"}})
edit(c,right.id,{style={width=5,color="#222222"}})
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
    local style=Model.clone(item.style);style.alpha=0.25+i/100
    edit(receiver,item.id,{style=style})
    assert(receiver:beginMove(0,0) and receiver:moveTo(2,3) and receiver:commit())
    local moved=receiver:selected()
    if moved.points then assert(moved.points[1].x==original.points[1].x+2 and moved.points[1].y==original.points[1].y+3)
    elseif moved.cx then assert(moved.cx==original.cx+2 and moved.cy==original.cy+3)
    elseif moved.x1 then assert(moved.x1==original.x1+2 and moved.y2==original.y2+3)
    else assert(moved.x==original.x+2 and moved.y==original.y+3) end
end
target,receiver=reopen(target)
assert(Import.preview(receiver,share,"merge").conflicts==12)
assert(target.doc.items[11].points[3].x==49 and target.doc.items[12].points[1].x==55)
assert(Share.encode(share.doc,share.source)==wire)
world="M35Sender"
local again=open();assert(Model.encode(again.doc)==sourceRaw)
getModStorage,getCurrentSaveName,isClient,getTimestampMs=oldStorage,oldName,oldClient,oldClock
print("P4 M3-5 roundtrip passed: 10 object types and 2 editable eraser fragments")
