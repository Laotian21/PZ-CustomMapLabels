if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local d=assert(Model.new("board"))
assert(Model.add(d,{id="text_1",kind="text",x=10,y=10,text="x"}))
local c=Controller.new(d)
assert(c:selectAt(10,10,2).id=="text_1")
assert(c:beginMove(10,10));c:moveTo(20,25);assert(c:selected().x==20 and c:selected().y==25)
assert(c:commit());assert(c:undoOnce());assert(c:selected().x==10 and c:selected().y==10)
assert(c:redoOnce());assert(c:selected().x==20 and c:selected().y==25)
assert(c:beginMove(20,25));c:moveTo(50,50);assert(c:cancel() and c:selected().x==20)
assert(c:deleteSelected() and #d.items==0);assert(c:undoOnce() and #d.items==1)
local draw=Controller.new(d)
assert(draw:beginFreehand({minDistance=0,tolerance=0,width=2}))
assert(draw:addFreehandPoint(0,0));assert(draw:addFreehandPoint(10,0));assert(draw:finishFreehand())
assert(#d.items==2 and d.items[2].kind=="freehand")
local created=d.items[2].generation
assert(draw:beginEraser(5,-5,{radius=1,minDistance=0}))
assert(draw:addEraserPoint(5,5));assert(draw:finishEraser())
assert(#d.items==3,"partial erase splits freehand and preserves original item")
assert(created and d.items[2].generation==created and d.items[3].generation==d.revision and created<d.revision)
assert(draw:undoOnce() and #d.items==2,"eraser undo")
assert(draw:beginFreehand({minDistance=0}))
assert(draw:addFreehandPoint(10,10));assert(draw:breakFreehand());assert(draw:breakFreehand())
assert(draw:addFreehandPoint(100,100));assert(draw:addFreehandPoint(110,110));assert(draw:finishFreehand())
assert(#d.items==4 and #d.items[3].points==1 and #d.items[4].points==2)
assert(draw:undoOnce() and #d.items==2);assert(draw:redoOnce() and #d.items==4)
assert(draw:beginFreehand({minDistance=0}));assert(draw:addFreehandPoint(0,0));draw:breakFreehand()
assert(draw:addFreehandPoint(10000001,10));assert(not draw:finishFreehand() and #d.items==4)
local doc=assert(Model.new("conflict"))
local edit=assert(Controller.new(doc))
assert(edit:create({kind="line",id="line",points={{x=1,y=2},{x=5,y=6}}}))
local original=doc.items[1]
assert(edit:beginMove(0,0) and edit:moveTo(9,9))
local other={kind="text",id="other",x=1,y=2,text="other"}
table.insert(doc.items,1,other);doc.revision=10
assert(not edit:commit() and doc.revision==10 and doc.items[1]==other and doc.items[2]==original)
assert(edit:beginVertex(1) and edit:vertexTo(10,10))
doc.revision=11
assert(edit:cancel() and doc.items[2]==original and doc.revision==11)
assert(edit:beginTransform(0,0) and edit:transformTo(2))
local replacement=Model.clone(original);replacement.points[1].x=100
doc.items[2]=replacement;doc.revision=12
assert(not edit:commit() and doc.items[2]==replacement and #edit.undo==1)
assert(edit:create({kind="freehand",id="thin",style={width=.1},points={{x=0,y=0},{x=10,y=0}}}))
assert(edit:beginEraser(5,1.2,{radius=1,selectedOnly=true}) and edit.gesture.candidates==1)
local cut=edit:erasePreview()
assert(#cut.items==4 and cut.items[3].style.width==.1)
assert(edit:addEraserPoint(5,10) and edit:erasePreview()==cut)
assert(edit:cancel() and #doc.items==3)
local hidden=assert(Model.new("unpainted"))
for i,style in ipairs({{alpha=0},{a=0},{stroke={r=1,g=0,b=0,a=0}},{color={r=0,g=1,b=0,a=0},alpha=1}}) do
    assert(Model.add(hidden,{id="h"..i,kind="freehand",style=style,points={{x=0,y=0},{x=22,y=0}}}))
end
local h=assert(Controller.new(hidden))
assert(not h:selectAt(11,0,1))
for _,whole in ipairs({false,true}) do
    h.selectedId="h4"
    assert(h:selected() and h:beginEraser(11,-10,{radius=3,whole=whole}))
    assert(h:addEraserPoint(11,10) and h.gesture.candidates==0 and not h:finishEraser())
    assert(h:beginEraser(11,0,{radius=4,whole=whole,selectedOnly=true}) and not h:finishEraser())
    assert(#hidden.items==4 and #h.undo==0)
end
assert(h:create({kind="freehand",id="painted",style={alpha=0,color={r=0,g=1,b=0,a=.2}},points={{x=0,y=0},{x=22,y=0}}}))
assert(h:selectAt(11,0,1).id=="painted" and h:beginEraser(11,0,{radius=3,whole=true}))
assert(h:finishEraser() and #hidden.items==4 and h:undoOnce() and #hidden.items==5)
do
    local board=Model.new("multi")
    local ctrl=assert(Controller.new(board))
    assert(ctrl:create({id="a",kind="text",text="A",x=0,y=0,style={ink={r=1,g=0,b=0,a=.4},
        lineColors={"#224466"},stroke=1,fontSize=12}}))
    assert(ctrl:create({id="b",kind="rect",x1=10,y1=10,x2=20,y2=20,
        style={color={r=1,g=1,b=0,a=.2},width=4,maxZoom=12}}))
    assert(ctrl:create({id="c",kind="circle",cx=60,cy=60,r=2}))
    assert(ctrl:addLayer("other","Other"))
    assert(ctrl:create({id="d",kind="freehand",points={{x=1,y=2},{x=2,y=3}},style={color="#FFFFFF"}}))
    assert(ctrl:setSelection({"d","b","a","b"},"b"))
    assert(ctrl:selectionCount()==3 and table.concat(ctrl:selectionIds(),",")=="a,b,d")
    local caps=assert(ctrl:batchCapabilities())
    assert(caps.color and caps.width and caps.zoom and caps.count==3,
        "mixed selection exposes shared color/width/zoom fields")
    assert(ctrl:selectionSet()==ctrl:selectionSet() and ctrl.activeLayerId=="default")
    assert(not ctrl:setSelection({"a","missing"}) and not ctrl:setSelection({"a"},"b"))
    assert(not ctrl:setSelection({[2]="a"}) and not ctrl:setSelection({a="a"}))
    assert(ctrl:selectionCount()==3 and ctrl.selectedId=="b")
    local n,rev=#ctrl.undo,board.revision
    local text,rect,other=board.items[1],board.items[2],board.items[3]
    assert(not ctrl:batchEdit({dx=1,style={minZoom=16}}))
    assert(not ctrl:batchTranslate(9999990,0) and not ctrl:batchDuplicate(9999990,0))
    assert(not ctrl:batchEdit({scale=0}) and not ctrl:batchEdit({scale=100}))
    assert(not ctrl:batchEdit({id="other"}) and not ctrl:batchEdit({style={generation=0}}))
    assert(board.items[1]==text and board.items[2]==rect and board.revision==rev and #ctrl.undo==n)
    assert(ctrl:batchEdit({dx=1,dy=-2,scale=2,style={color={r=0,g=1,b=0},width=3,minZoom=4}}))
    assert(#ctrl.undo==n+1 and board.revision==rev+1 and board.items[3]==other)
    local a,b,f=board.items[1],board.items[2],board.items[4]
    assert(a.x==-9 and a.y==-12 and a.style.fontSize==24 and a.style.width==nil)
    assert(a.style.ink.a==.4 and a.style.stroke==1 and a.style.lineColors[1]=="#224466")
    assert(b.style.stroke.a==.2 and b.style.color==nil and b.x2==31 and b.style.width==3)
    assert(f.style.color.g==1 and f.style.width==3 and f.revision==a.revision and b.revision==a.revision)
    assert(ctrl:undoOnce() and ctrl:selectionCount()==3 and board.items[1].x==0)
    assert(not ctrl:batchEdit({style={maxZoom=-1}}) and #ctrl.redo==1)
    assert(ctrl:redoOnce() and board.items[1].x==-9 and ctrl.selectedId=="b")
    assert(ctrl:batchStyle({color={r=0,g=1,b=1,a=0}}) and board.items[1].style.ink.a==0)
    assert(ctrl:batchStyle({color="#FFAABB"}) and board.items[1].style.ink.a==0)
    rev=board.revision
    assert(ctrl:batchStyle({color="#FFAABB"}) and board.revision==rev)
    assert(not ctrl:batchStyle({color="#123"}) and board.revision==rev)
    assert(ctrl:batchDuplicate(2,3) and #board.items==7 and ctrl:selectionCount()==3)
    assert(ctrl.selectedId==board.items[6].id and board.items[5].generation==board.revision)
    assert(ctrl:batchDelete() and #board.items==4 and ctrl:selectionCount()==0)
    assert(ctrl:undoOnce() and ctrl:selectionCount()==3 and ctrl:undoOnce() and ctrl.selectedId=="b")
    assert(ctrl:batchReorder(true) and board.items[1].id=="c" and board.items[2].id=="a"
        and board.items[3].id=="b" and board.items[4].id=="d")
    assert(ctrl:batchReorder(false) and board.items[1].id=="a" and board.items[2].id=="b")
    assert(ctrl:assignSelectedToLayer("other") and board.items[1].layerId=="other" and ctrl:undoOnce())
    assert(ctrl:updateLayer("other",{locked=true}) and ctrl:selectionCount()==0)
    assert(not ctrl:setSelection({"a","d"}) and ctrl:setSelection({"d"}) and not ctrl:batchDelete())
    assert(ctrl:undoOnce() and ctrl:selectionCount()==3)
    assert(ctrl:updateLayer("other",{visible=false}) and not ctrl:setSelection({"d","b"}) and ctrl:undoOnce())
    assert(ctrl:toggleSelection("d") and ctrl:selectionCount()==2)
    a,b=board.items[1],board.items[2]
    assert(ctrl:beginMove(0,0) and ctrl:moveTo(5,5) and ctrl:moveTo(2,1))
    assert(not ctrl:batchDelete() and not ctrl:clearSelection() and board.items[1].x==a.x+2)
    assert(ctrl:cancel() and board.items[1]==a and board.items[2]==b)
    assert(ctrl:beginTransform(0,0) and ctrl:transformTo(2) and ctrl:commit())
    assert(board.items[1].x==a.x*2 and board.items[2].x2==b.x2*2 and ctrl:undoOnce())
    a=board.items[1]
    assert(ctrl:beginMove(0,0) and ctrl:moveTo(2,3))
    local replacement=Model.clone(board.items[2])
    board.items[2]=replacement;board.revision=board.revision+1
    assert(not ctrl:commit() and board.items[1]==a and board.items[2]==replacement)
end
do
    local board=Model.new("multi_erase")
    local ctrl=Controller.new(board)
    for i=1,3 do
        assert(ctrl:create({id="f"..i,kind="freehand",points={{x=0,y=i},{x=10,y=i}}}))
    end
    assert(ctrl:setSelection({"f1","f3"}))
    assert(ctrl:beginEraser(5,2,{radius=5,whole=true,selectedOnly=true}) and ctrl:finishEraser())
    assert(#board.items==1 and board.items[1].id=="f2" and ctrl:selectionCount()==0)
    assert(ctrl:undoOnce() and ctrl:selectionCount()==2)
end
do
    local board=Model.new("split_selection")
    local ctrl=Controller.new(board)
    assert(ctrl:create({id="f",kind="freehand",points={{x=0,y=0},{x=100,y=0}}}))
    assert(ctrl:create({id="a",kind="text",x=0,y=20,text="a"}))
    assert(ctrl:create({id="outside",kind="freehand",points={{x=0,y=1},{x=100,y=1}}}))
    assert(ctrl:setSelection({"f","a"},"f") and ctrl:groupSelected())
    local n,before=#ctrl.undo,ctrl:selectionSet()
    local opts={radius=4,selectedOnly=true}
    assert(ctrl:beginEraser(50,0,opts) and ctrl:finishEraser())
    local split=board.items[2].id
    assert(ctrl:selectionCount()==3 and ctrl.selectedId=="f" and ctrl:isSelected(split))
    assert(ctrl:arrangementUnitCount()==1 and not before[split] and #ctrl.undo==n+1)
    assert(ctrl:undoOnce() and ctrl:selectionCount()==2 and #board.items==3 and not ctrl:isSelected(split))
    assert(ctrl:redoOnce() and ctrl:isSelected(split) and ctrl:selectionCount()==3 and #board.items==4)
    assert(ctrl:beginEraser(75,0,opts) and ctrl:finishEraser())
    local third=board.items[3].id
    assert(ctrl:selectionCount()==4 and ctrl:isSelected(third) and ctrl:isSelected(split))
    assert(board.items[5].id=="outside" and board.items[5].points[1].x==0)
    local previous=board.items[3].points[1].x
    assert(ctrl:batchTranslate(20,0) and board.items[3].points[1].x==previous+20)
    assert(board.items[4].x==20 and board.items[5].points[1].x==0 and ctrl:undoOnce())
    assert(ctrl:beginEraser(10,0,{radius=4,selectedOnly=true,whole=true}) and ctrl:finishEraser())
    assert(ctrl:selectionCount()==3 and not ctrl:isSelected("f") and ctrl.selectedId=="a")
    assert(ctrl:undoOnce() and ctrl.selectedId=="f" and ctrl:isSelected(third))
    local undo,redo,rev,lookup=#ctrl.undo,#ctrl.redo,board.revision,ctrl:selectionSet()
    local limit=Model.MAX_CHARS
    assert(ctrl:beginEraser(10,0,opts))
    Model.MAX_CHARS=1
    local ok=ctrl:finishEraser()
    Model.MAX_CHARS=limit
    assert(not ok and rev==board.revision and #ctrl.undo==undo and #ctrl.redo==redo)
    assert(ctrl:selectionSet()==lookup and ctrl:selectionCount()==4 and #board.items==5 and ctrl:redoOnce())
end
do
    local board=Model.new("split_and_remove")
    local ctrl=Controller.new(board)
    for _,id in ipairs({"long","other"}) do
        assert(ctrl:create({id=id,kind="freehand",points={{x=0,y=0},{x=100,y=0}}}))
    end
    assert(ctrl:create({id="dot",kind="freehand",points={{x=50,y=0}}}))
    assert(ctrl:setSelection({"long","dot"},"dot"))
    assert(ctrl:beginEraser(50,0,{radius=4}) and ctrl:finishEraser())
    assert(#board.items==4 and ctrl:selectionCount()==2 and ctrl:isSelected("long"))
    assert(ctrl.selectedId==board.items[2].id and ctrl:isSelected(ctrl.selectedId))
    assert(not ctrl:isSelected("dot") and not ctrl:isSelected("other") and not ctrl:isSelected(board.items[4].id))
    assert(ctrl:undoOnce() and ctrl.selectedId=="dot" and #board.items==3)
    assert(ctrl:redoOnce() and ctrl.selectedId==board.items[2].id and ctrl:selectionCount()==2)
end
do
    local board=Model.new("groups")
    local ctrl=Controller.new(board)
    for i=1,4 do
        assert(ctrl:create({id="p"..i,kind="text",x=i*20,y=0,text="item"}))
    end
    assert(not ctrl:groupSelected())
    assert(ctrl:setSelection({"p2","p1"}) and ctrl:groupSelected())
    local group=board.items[1].groupId
    assert(group and board.items[2].groupId==group and board.items[3].groupId==nil)
    assert(ctrl:undoOnce() and not board.items[2].groupId and ctrl:selectionCount()==2)
    assert(ctrl:redoOnce() and board.items[2].groupId==group)
    assert(ctrl:selectAt(40,0,1).id=="p2" and ctrl:selectionCount()==2)
    assert(ctrl:toggleSelection("p3") and ctrl:selectionCount()==3)
    assert(ctrl:toggleSelection("p1") and ctrl:selectionCount()==1 and ctrl.selectedId=="p3")
    assert(ctrl:toggleSelection("p2") and ctrl:selectionCount()==3 and ctrl.selectedId=="p2")
    assert(ctrl:setSelection({"p3","p4"}) and ctrl:groupSelected())
    assert(ctrl:selectObjects({"p3","p2"},"p3") and ctrl:selectionCount()==4)
    local n=#ctrl.undo
    assert(ctrl:duplicate(10,-1) and #ctrl.undo==n+1 and ctrl:selectionCount()==4)
    local ga,gb=board.items[5].groupId,board.items[7].groupId
    assert(ga~=gb and ga==board.items[6].groupId and gb==board.items[8].groupId)
    assert(ga~=group and gb~=group and ga~=board.items[3].groupId and gb~=board.items[3].groupId)
    assert(ctrl:ungroupSelected() and not board.items[5].groupId and board.items[2].groupId==group)
    assert(ctrl:undoOnce() and board.items[5].groupId==ga and ctrl:undoOnce() and #board.items==4)
    assert(ctrl:setSelection({"p1"}) and not ctrl:ungroupSelected())
    assert(ctrl:updateSelected({style={minZoom=12}}))
    assert(not ctrl:selectObjects({"p2"},"p2",8) and ctrl.selectedId=="p1")
    assert(ctrl:selectObjects({"p2"},"p2",12) and ctrl:selectionCount()==2)
    assert(ctrl:setSelection({"p1"}) and ctrl:updateSelected({style={visible=false}}))
    assert(not ctrl:selectObjects({"p2"}))
    assert(ctrl:updateSelected({style={visible=true}}))
    assert(not ctrl:updateSelected({groupId="fake"}) and not ctrl:updateSelected({locked=false}))
    assert(not ctrl:create({kind="text",text="intruder",x=0,y=0,groupId=group}))
    assert(ctrl:selectObjects({"p1"}) and ctrl:beginMove(0,0))
    assert(not ctrl:setItemsLocked({"p1"},true) and not ctrl:ungroupSelected() and ctrl:cancel())
    n=#ctrl.undo
    assert(not ctrl:setItemsLocked({"p1","missing"},true) and not ctrl:setItemsLocked({"p1"},1))
    assert(ctrl:setItemsLocked({"p1","p1"},true) and #ctrl.undo==n+1 and not ctrl.selectedId)
    assert(not ctrl:selectObjects({"p2"}) and not ctrl:toggleSelection("p2"))
    assert(ctrl:setSelection({"p1"}) and not ctrl:canEditItem(ctrl:selected()))
    assert(not ctrl:beginMove(0,0) and not ctrl:beginTransform(0,0))
    assert(not ctrl:deleteSelected() and not ctrl:duplicate() and not ctrl:reorder(true))
    assert(not ctrl:batchDuplicate() and not ctrl:batchStyle({color="#112233"}) and not ctrl:batchDelete())
    assert(not ctrl:updateSelected({text="bad"}) and not ctrl:assignSelectedToLayer("default"))
    assert(not ctrl:batchReorder(true) and not ctrl:batchTranslate(1,2))
    assert(not Model.update(board,"p1",{text="bad"}) and not Model.remove(board,"p1"))
    local saved=assert(Model.decode(assert(Model.encode(board))))
    assert(saved.items[1].locked and saved.items[1].groupId==group)
    assert(ctrl:undoOnce() and not board.items[1].locked and ctrl:selectionCount()==2)
    assert(ctrl:redoOnce() and board.items[1].locked)
    assert(ctrl:setItemsLocked({"p1"},false) and board.items[1].locked==nil)
    assert(ctrl:selectObjects({"p1"}) and ctrl:ungroupSelected() and not board.items[2].groupId)
    local invalid=Model.clone(board.items[1])
    invalid.locked=0;assert(not Model.validateItem(invalid))
    invalid.locked=nil;invalid.groupId="not valid";assert(not Model.validateItem(invalid))
end
do
    local board=Model.new("drag_buffers")
    local ctrl=Controller.new(board)
    local points={}
    for i=1,500 do points[i]={x=i,y=i+2} end
    assert(ctrl:create({id="path",kind="freehand",points=points,style={width=3}}))
    assert(ctrl:create({id="box",kind="rect",x1=2,y1=3,x2=4,y2=5}))
    assert(ctrl:create({id="oval",kind="ellipse",cx=10,cy=11,rx=2,ry=3}))
    assert(ctrl:create({id="txt",kind="note",x=1,y=3,text="note"}))
    assert(ctrl:setSelection({"path","box","oval","txt"}))
    local start=ctrl:snapshot()
    assert(ctrl:beginMove(2,3) and ctrl:moveTo(4,7))
    local path,point=board.items[1],board.items[1].points[500]
    local mid=ctrl:snapshot()
    assert(mid.items[1]~=path and mid.items[1].points[500]~=point and start.items[1]~=path)
    assert(ctrl:moveTo(9,8) and board.items[1]==path and path.points[500]==point)
    assert(point.x==507 and point.y==507 and start.items[1].points[500].x==500)
    assert(mid.items[1].points[500].x==502 and mid.items[1].points[500].y==506)
    assert(board.items[2].x1==9 and board.items[3].cy==16 and board.items[4].x==8)
    assert(ctrl:commit() and ctrl:undoOnce() and ctrl:redoOnce())
    assert(board.items[1].points[500].x==507 and start.items[1].points[500].x==500)
    assert(ctrl:undoOnce() and ctrl:beginTransform(0,0) and ctrl:transformTo(-2,3))
    ctrl.gesture.previewItem.style.fontSize=99
    assert(ctrl:transformTo(1.5,2))
    assert(board.items[1].points[500].x==750 and board.items[1].points[500].y==1004)
    assert(board.items[2].x1==3 and board.items[2].x2==6 and board.items[3].ry==6)
    assert(board.items[4].style.fontSize==24 and start.items[4].style==nil)
    assert(ctrl:transformTo(1,1) and not ctrl:commit() and board.items[4].style==nil)
    assert(ctrl:beginMove(0,0) and ctrl:moveTo(2,3) and ctrl:moveTo(10000000,0))
    assert(not ctrl:commit() and board.items[1].points[500].x==500 and ctrl:redoOnce())
    assert(ctrl:create({id="line",kind="line",points={{x=1,y=1},{x=5,y=5}}}))
    assert(ctrl:beginVertex(2) and ctrl:vertexTo(3,2) and ctrl:vertexTo(5,5) and not ctrl:commit())
    assert(ctrl:beginVertex(2) and ctrl:vertexTo(3,2) and ctrl:vertexTo(3,2) and ctrl:commit())
    assert(ctrl:undoOnce() and ctrl:selected().points[2].x==5)
end
print("P4 C-a2 controller transactions passed")
