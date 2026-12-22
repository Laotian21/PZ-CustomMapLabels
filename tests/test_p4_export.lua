if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Model=require("CML_CanvasModel")
local Export=require("CML_CanvasExport")
local d=assert(Model.new("board"))
assert(Model.add(d,{id="inside",kind="rect",x1=1,y1=1,x2=3,y2=3}))
assert(Model.add(d,{id="outside",kind="text",x=20,y=20,text="out"}))
assert(Model.add(d,{id="shapeRect",kind="rect",x1=2,y1=2,x2=4,y2=4,style={width=1}}))
assert(Model.add(d,{id="far",kind="circle",cx=100,cy=100,r=2}))
local share,report=assert(Export.makeDocument(d,{kind="rect",x1=0,y1=0,x2=10,y2=10},{idSeed="import"}))
assert(#share.items==2 and share.items[1].id~="inside")
assert(report.sourceRevision==d.revision and #report.excluded==2)
local inspected=assert(Export.inspect(d,{kind="rect",x1=0,y1=0,x2=10,y2=10},{includeCrossing=true}))
assert(#inspected.crossed==0,"far and outside objects are not crossing")
local inspected2=assert(Export.inspect(d,{kind="rect",x1=0,y1=0,x2=3,y2=3},{includeCrossing=true}))
assert(#inspected2.crossed>=1,"overlapping shape is crossing")
local raw=assert(Export.encode(share))
local round=assert(Export.decode(raw))
assert(#round.items==2 and round.items[1].text==nil)
assert(not Export.decode('{"format":"CML_CANVAS_SHARE_V1","version":1,"canvas":{"items":[]}}'))

local Pack=require("CML_PackExporter")
local Json=require("CML_Json")
do
    local localDoc=Model.clone(d)
    localDoc.items[1].groupId="private_group";localDoc.items[1].locked=true
    localDoc.items[3].groupId="private_group";localDoc.items[3].locked=false
    local original=assert(Model.encode(localDoc))
    local scoped=assert(Export.makeDocument(localDoc,{kind="rect",x1=0,y1=0,x2=10,y2=10}))
    assert(#scoped.items==2)
    for _,v in ipairs(scoped.items) do assert(v.groupId==nil and v.locked==nil) end
    local direct=assert(Export.encode(localDoc))
    assert(direct==Export.encode(d) and Model.encode(localDoc)==original)
    local forged=assert(Json.decode(direct))
    forged.canvas.items[1].groupId="foreign";forged.canvas.items[1].locked=true
    local clean=assert(Export.decode(assert(Json.encode(forged))))
    assert(clean.items[1].groupId==nil and clean.items[1].locked==nil)
end
local function pt(x,y) return {x=x,y=y} end
local function rect(x1,y1,x2,y2) return {kind="rect",x1=x1,y1=y1,x2=x2,y2=y2} end
local function line(x1,y1,x2,y2) return {kind="line",points={pt(x1,y1),pt(x2,y2)}} end
local function check(item,region,group)
    local board=assert(Model.new("check"))
    item.id="check"
    assert(Model.add(board,item))
    local result=assert(Export.inspect(board,region))
    assert(#result[group]==1,item.kind.." expected "..group)
    assert(#result.selected==(group=="included" and 1 or 0),"crossing is opt-in")
end
local box=rect(10,10,0,0)
check(line(-1,4,11,4),box,"crossed")
check(line(-2,1,1,-2),box,"excluded")
check(line(-2,2,2,-2),box,"crossed")
check(line(-2,0,12,0),box,"crossed")
check(line(0,0,10,0),box,"included")
check({kind="circle",cx=12,cy=12,r=2.1},box,"excluded")
check({kind="circle",cx=12,cy=5,r=2},box,"crossed")
check({kind="ellipse",cx=5,cy=5,rx=5,ry=2},box,"included")
check({kind="ellipse",cx=5,cy=5,rx=12,ry=15},box,"crossed")
check({kind="ellipse",cx=5,cy=5,rx=5.1,ry=0.1},box,"crossed")
check({kind="note",x=10,y=10,text="anchor",style={width=20}},box,"included")
local notch={kind="polygon",points={pt(0,0),pt(10,0),pt(10,10),pt(7,10),pt(7,3),pt(6,3),pt(6,10),pt(0,10)}}
check(line(1,5,9,5),notch,"crossed")
check({kind="freehand",points={pt(1,5),pt(9,5)},style={dash={2,3}}},notch,"crossed")
check(rect(6.2,4,6.8,7),notch,"excluded")
check(Model.clone(notch),rect(6.2,4,6.8,7),"excluded")
check(Model.clone(notch),rect(1,2,3,4),"crossed")
check(Model.clone(notch),notch,"included")
local outer=assert(Pack.makeRectOp("add",0,0,10,10))
local hole=assert(Pack.makeRectOp("sub",4,4,6,6))
local restore=assert(Pack.makeRectOp("add",4,4,6,6))
local ring={ops={outer,hole}}
-- Both rendered and serialized paths must stay within the selection.
local stroke={kind="freehand",points={pt(1,1),pt(5,9),pt(9,1)},style={smoothing=1}}
check(stroke,ring,"crossed")
check(stroke,{outer,hole,restore},"included")
check({kind="freehand",points={pt(1,1),pt(5,5),pt(9,1)},style={smoothing=1}},ring,"crossed")
local strokes=assert(Model.new("strokes"))
assert(Model.add(strokes,stroke))
local optIn,strokeReport=assert(Export.makeDocument(strokes,ring,{includeCrossing={check=true}}))
assert(#optIn.items==1 and optIn.items[1].points[2].y==9 and optIn.items[1].style.smoothing==1)
local Share=require("CML_CanvasShare")
local scoped,_,scopeReport=Share.planImport(d,{doc=optIn,source=strokeReport.source},{},"copy",ring)
assert(scoped and scopeReport.outside==1 and #scoped.items==#d.items)
check(rect(1,1,9,9),ring,"crossed")
check({kind="circle",cx=5,cy=5,r=3},ring,"crossed")
check(line(1,5,9,5),ring,"crossed")
check(line(4,4,6,4),ring,"excluded")
check(rect(1,1,9,9),{outer,hole,restore},"included")
check(rect(1,1,9,9),{outer,restore,hole},"crossed")
check(rect(-5,-5,20,20),{outer,Pack.makeRectOp("sub",0,0,10,10)},"excluded")
local inner=assert(Pack.makePolyOp("add",{pt(4.5,4.5),pt(5.5,4.5),pt(5,5.5)}))
check({kind="text",x=5,y=5,text="restored"},{outer,hole,inner},"included")
check(rect(4.1,4.1,5.9,5.9),{outer,hole,inner},"crossed")
assert(not Export.inspect(d,{ops={}}))
assert(not Export.inspect(d,{ops={{kind="rect",mode="oops",rect=box}}}))
assert(not Export.inspect(d,{kind="polygon",points={pt(0,0),pt(2,2),pt(2,0),pt(0,2)}}))
local board=assert(Model.new("private"))
board.layers[2]={id="secret",visible=false,nameKey="secretLayer"}
board.layers[3]={id="locked",locked=true}
assert(Model.add(board,{id="a",kind="text",x=1,y=1,text="keep"}))
assert(Model.add(board,{id="b",kind="arrow",points={pt(-1,2),pt(7,2)},layerId="locked"}))
assert(Model.add(board,{id="c",kind="text",x=2,y=2,text="hiddenContent",layerId="secret"}))
assert(Model.add(board,{id="d",kind="note",x=2,y=2,text="hiddenObject",style={visible=false}}))
assert(Model.add(board,{id="e",kind="note",x=2,y=2,text="hiddenStyle",style={visible=false}}))
assert(Model.add(board,{id="f",kind="text",x=3,y=3,text="last"}))
local exported,preview=assert(Export.makeDocument(board,box,{includeCrossing={b=true}}))
assert(#preview.crossed==1 and #preview.selected==3 and #exported.items==3)
assert(exported.items[2].kind=="arrow" and exported.items[2].points[1].x==-1)
assert(#exported.layers==2 and preview.layers.locked.selected==1)
assert(#assert(Export.inspect(board,{kind="full"},{layerId="default"})).included==2)
assert(#assert(Export.inspect(board,nil,{fullMap=true,layerIds={"locked"}})).included==1)
assert(#assert(Export.inspect(board,{fullMap=true},{layerIds={secret=true},includeHidden=true})).included==1)
local data=assert(Export.encode(exported,preview.source))
assert(exported.layers[2].locked and board.layers[3].locked)
assert(not assert(Export.decode(data)).layers[2].locked and not data:find('"locked":true',1,true))
assert(not data:find("hidden") and not data:find("secretLayer"))
-- The same allowlists govern canvas data and provenance in both envelopes.
local pack=[[{"schemaVersion":1,"packId":"roads","name":"Roads","regions":[{"id":"west","name":{"en":"West"},"scope":{"type":"global"},"symbols":[{"kind":"text","x":2,"y":3,"text":"Hi","id":"one"}]}]}]]
local function filteredShare(doc,opts,ids)
    local out,r=assert(Export.makeDocument(doc,box,opts))
    assert(#out.items==#ids and #r.source.items==#ids)
    for i,id in ipairs(ids) do
        assert(r.source.items[i].sourceId==id and r.source.items[i].id==out.items[i].id)
    end
    local raw=assert(Share.encode(out,r.source,pack))
    assert(not raw:find("hidden") and not raw:find("secretLayer"))
    local decoded=assert(Share.decode(raw))
    assert(decoded.packJson==pack and #decoded.doc.items==#ids and #decoded.source.items==#ids)
    return decoded
end
local only=filteredShare(board,{itemIds={"a","c","d","e"},includeCrossing=true},{"a"})
assert(#only.doc.layers==1 and only.doc.layers[1].id=="default")
filteredShare(board,{layerIds={default=true,secret=true},includeCrossing={b=true}},{"a","f"})
filteredShare(board,{itemIds={a=true,b=true},layerIds={"locked"},includeCrossing=true},{"b"})
filteredShare(board,{itemIds={},includeCrossing=true},{})
filteredShare(board,{layerIds={},includeCrossing=true},{})
-- A later partial update cannot delete omitted items or their merge baselines.
local receiver,receipt=Share.copyInto(Model.new("receiver"),assert(Share.decode(data)))
local changed=Model.clone(board)
assert(Model.update(changed,"a",{text="new"}))
assert(Model.update(changed,"f",{style={visible=false},text="hiddenLater"}))
changed.layers[3].visible=false
local partial=filteredShare(changed,{layerIds={default=true,locked=true},includeCrossing=true},{"a"})
local merged,nextReceipt,stats=Share.mergeInto(receiver,partial,receipt)
assert(stats.updated==1 and #merged.items==3 and merged.items[1].text=="new")
for i,id in ipairs({"b","f"}) do
    assert(Json.encode(merged.items[i+1])==Json.encode(receiver.items[i+1]))
    assert(nextReceipt.items[id].baseline==receipt.items[id].baseline)
end
local imported,source=assert(Export.decode(data))
assert(imported.source==nil and source.boardId==board.boardId and source.revision==board.revision)
assert(source.items[1].revision==board.items[1].revision and source.items[2].sourceId=="b" and source.items[2].id==imported.items[2].id)
local again=assert(Export.makeDocument(board,box,{includeCrossing=true}))
assert(again.items[2].id==imported.items[2].id)
exported.items[2].points[1].x=123
assert(board.items[2].points[1].x==-1 and board.items[2].id=="b")
local tampered=Json.decode(data)
tampered.source.items[2].sourceId="a"
assert(not Export.decode(Json.encode(tampered)))
local long=string.rep("a",96)
local longBoard=assert(Model.new(long))
assert(Model.add(longBoard,{id=long,kind="text",x=1,y=1,text="long"}))
local longCopy=assert(Export.makeDocument(longBoard,box))
assert(#longCopy.items[1].id<=96 and longCopy.items[1].id~=long)
local private=Model.clone(again)
private.items[1].localPath="privatePath"
assert(not Export.encode(private))
local dirtySource=Model.clone(preview.source)
dirtySource.history="privateHistory"
assert(not assert(Export.encode(again,dirtySource)):find("privateHistory"))
local hiddenDefault=Model.clone(board)
hiddenDefault.layers[1].visible=false
local filtered=assert(Export.makeDocument(hiddenDefault,{fullMap=true}))
assert(#filtered.items==1 and filtered.items[1].kind=="arrow" and #filtered.layers==1)
assert(Model.update(imported,imported.items[1].id,{text="edited"}))
assert(board.items[1].text=="keep" and imported.items[1].text=="edited")
local sparse={[1]=outer,[3]=hole}
assert(not Export.inspect(d,sparse))
-- One line crosses 64 simple, ordered zigzag polygons (3968 cuts).
do
    local ops={}
    for j=1,64 do
        local points,x={},j*100
        for i=1,62 do points[i]=pt(x+i,i%2==1 and -5 or 5) end
        points[63],points[64]=pt(x+63,-10),pt(x+1,-10)
        ops[j]={mode="add",kind="poly",points=points}
    end
    check(line(0,0,10000,0),{ops=ops},"crossed")
end
-- A dense 64x64 edge comparison must fail closed within the export budget
-- instead of freezing the map. No partial report or copy is acceptable.
do
    local ops={}
    for j=1,64 do
        local points={}
        for i=1,64 do
            local a=i*math.pi/32
            points[i]=pt(50+30*math.cos(a),50+30*math.sin(a))
        end
        ops[j]={mode=j%2==1 and "add" or "sub",kind="poly",points=points}
    end
    local stress=assert(Model.new("selection_budget"))
    assert(Model.add(stress,{id="early",kind="text",x=20,y=20,text="first"}))
    assert(Model.add(stress,{id="stress_rect",kind="rect",x1=-10,y1=-10,x2=110,y2=110}))
    local report,err=Export.inspect(stress,{ops=ops})
    assert(report==nil and err=="UI_CML_CanvasShareUI_Complex")
    local copy,why=Export.makeDocument(stress,{ops=ops},{includeCrossing=true})
    assert(copy==nil and why==err)
    assert(#assert(Export.makeDocument(stress,{fullMap=true})).items==2)
end
do
    local fixture=Model.clone(board)
    assert(Model.add(fixture,{id="outside",kind="text",x=500,y=500,text="Far"}))
    local r=assert(Export.inspect(fixture,box,{layerIds={"default"},itemIds={a=true,outside=true}}))
    assert(#r.selected==1 and #r.excluded==6 and #r.crossed==0)
    assert(r.excludedReasons.hidden==3 and r.excludedReasons.layer==1)
    assert(r.excludedReasons.item==1 and r.excludedReasons.region==1)
    assert(r.reasonById.a==nil and r.reasonById.b=="layer" and r.reasonById.c=="hidden")
    assert(r.reasonById.f=="item" and r.reasonById.outside=="region")
    local cross=assert(Export.inspect(fixture,box))
    assert(#cross.crossed==1 and cross.reasonById.b==nil and cross.excludedReasons.region==1)
    assert(#assert(Export.inspect(fixture,box,{includeCrossing={"b"}})).selected==3)
    assert(#assert(Export.inspect(fixture,box,{itemIds=false})).selected==0)
end
do
    local fixture=Model.new("membership")
    local misses={}
    for i=1,Model.MAX_ITEMS do
        fixture.items[i]={id="row"..i,kind="line",points={{x=-2,y=2},{x=4,y=2}}}
        misses[i]="miss"..i
    end
    local byLayer=assert(Export.inspect(fixture,box,{layerIds=misses}))
    assert(byLayer.excludedReasons.layer==Model.MAX_ITEMS and #byLayer.selected==0)
    local byId=assert(Export.inspect(fixture,box,{itemIds=misses}))
    assert(byId.excludedReasons.item==Model.MAX_ITEMS and #byId.selected==0)
    misses.row11=true
    local cross=assert(Export.inspect(fixture,box,{includeCrossing=misses}))
    assert(#cross.crossed==Model.MAX_ITEMS and #cross.selected==1 and cross.selected[1].id=="row11")
    assert(#cross.excluded==0 and cross.excludedReasons.region==0)
end
print("P4 C-a3 canvas export/import tests passed")
