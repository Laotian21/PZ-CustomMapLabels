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
assert(edit:beginEraser(5,1.2,{radius=1}) and edit.gesture.candidates==1)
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
print("P4 C-a2 controller transactions passed")
