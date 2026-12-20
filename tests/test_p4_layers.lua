if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local M=require("CML_CanvasModel")
local S=require("CML_CanvasShapes")
local C=require("CML_CanvasController")
local E=require("CML_CanvasExport")
local d=assert(M.new("editable"));local c=assert(C.new(d))
local function p(x,y) return {x=x,y=y} end
local function stroke(y) return {kind="freehand",points={p(0,y),p(100,y)},style={width=2,color="#FF0000"}} end
assert(c:create(stroke(0)));local original=c.selectedId
assert(c:addLayer("other","Other"));assert(c:create(stroke(0)))
assert(c:updateLayer("other",{locked=true}));assert(not c:deleteSelected() and not c:create(stroke(2)))
assert(c:undoOnce() and c:selected() and c:selected().layerId=="other")
assert(c:redoOnce() and c:layerLocked("other"));assert(not c:removeLayer("other"))
assert(c:setActiveLayer("default"));assert(c:selectAt(20,0,1).id==original)
assert(c:beginTransform(0,0,p(0,0)));assert(c:transformTo(2));assert(c:transformTo(3));assert(c:commit())
assert(c:selected().points[2].x==300);local revision=d.revision
assert(c:undoOnce() and d.revision>revision and c:selected().points[2].x==100)
assert(c:duplicate(0,0));local second=c.selectedId
local previous=#c.undo
assert(c:beginEraser(20,-20,{radius=1,selectedOnly=true,project=function(x,y) return x*2,y*2 end}))
assert(c:addEraserPoint(20,20));c:breakEraser();assert(c:addEraserPoint(180,20))
assert(#c:erasePreview().items==4 and #d.items==3)
assert(c:finishEraser(180,-20));assert(#c.undo==previous+1 and #d.items==5 and d.items[3].id==second)
assert(d.items[3].points[2].x==9 and d.items[4].points[1].x==11 and d.items[4].points[2].x==89)
assert(d.items[1].points[2].x==100 and d.items[2].points[2].x==100)
assert(c:undoOnce() and #d.items==3);assert(c:redoOnce() and #d.items==5)
assert(c:beginEraser(5,0,{whole=true,radius=1}));assert(c:cancel() and #d.items==5)
assert(c:beginEraser(5,0,{whole=true,radius=1}));assert(c:finishEraser() and #d.items==3)
assert(c:undoOnce());assert(c:updateLayer("default",{visible=false}));assert(not c:beginEraser(10,0,{radius=1}))
assert(c:undoOnce());assert(c:updateLayer("other",{locked=false}));assert(c:moveLayer("other",1));assert(c:undoOnce() and d.layers[2].id=="other")
local dash={3,4};local r=assert(S.rectangle(1,1,2,2,{dash=dash}));dash[1]=99;assert(r.style.dash[1]==3)
assert(c:create(r));assert(c:assignSelectedToLayer("other"));assert(c:undoOnce() and c:selected().layerId=="default")
assert(c:create(S.regular(5,5,4,3)));assert(not c:vertex(2,nil,"remove"));assert(c:vertex(1,p(10,1),"insert"));assert(c:vertex(2,nil,"remove"))
assert(c:beginVertex(1));assert(c:vertexTo(c:selected().points[2].x,c:selected().points[2].y));assert(not c:commit());assert(M.validate(d))
assert(not c:updateSelected({id="forged"}));assert(not c:updateSelected({layerId="other"}));assert(not c:updateSelected({style={maxZoom=3,minZoom=5}}))
assert(not M.add(d,{kind="text",x=0,y=0,text="X",localPath="private"}))
assert(not M.add(d,{kind="text",x=0,y=0,text="X",layerId="missing"}))
local share,report=assert(E.makeDocument(d,{fullMap=true}));local back=assert(E.decode(assert(E.encode(share,report.source))))
assert(#back.items==#d.items);local restored=assert(C.new(assert(M.decode(assert(M.encode(back))))))
restored.selectedId=back.items[4].id;assert(restored:updateSelected({style={width=7}}));assert(restored:undoOnce());assert(restored:redoOnce())
assert(restored:selected().style.width==7)
local spare=M.new("spare");assert(M.encode(spare):find('"items":%[%]'))
assert(M.add(spare,{kind="note",x=0,y=0,text="hi"}));local ctrl=C.new(spare);ctrl.maxHistory=2
ctrl.selectedId=spare.items[1].id
for i=1,5 do assert(ctrl:updateSelected({text=tostring(i)})) end
assert(#ctrl.undo==2 and ctrl:undoOnce() and ctrl:undoOnce() and not ctrl:undoOnce())
do
    local Layers=require("CML_CanvasLayers")
    local board=M.new("locks")
    local edit=C.new(board)
    assert(edit:create(stroke(1)));local a=edit.selectedId
    assert(edit:addLayer("upper","Upper") and edit:create(stroke(2)));local b=edit.selectedId
    assert(edit:setSelection({a,b}) and edit:groupSelected())
    assert(edit:setItemsLocked({b},true) and not Layers.assign(board,b,"default"))
    assert(not edit:selectAt(20,2,.1) and not edit:selectObjects({a}))
    assert(edit:setSelection({b}) and not edit:beginVertex(1))
    assert(edit:beginEraser(10,2,{radius=5,whole=true}) and not edit:finishEraser())
    assert(#board.items==2 and board.items[2].locked)
    assert(edit:updateLayer("upper",{locked=true}))
    local rev=board.revision
    assert(not edit:setItemsLocked({a,b},false) and not edit:setItemsLocked({a,b},true))
    assert(board.revision==rev and not board.items[1].locked and board.items[2].locked)
    assert(edit:updateLayer("upper",{locked=false,visible=false}))
    assert(not edit:setItemsLocked({b},false) and not edit:selectObjects({a}))
    assert(edit:updateLayer("upper",{visible=true}) and edit:setItemsLocked({b},false))
    assert(edit:selectObjects({a}) and edit:selectionCount()==2)
    assert(edit:assignSelectedToLayer("default") and board.items[2].layerId=="default")
    assert(edit:undoOnce() and board.items[2].layerId=="upper")
    assert(edit:updateLayer("upper",{locked=true}))
    assert(not M.update(board,b,{style={width=2}}) and not M.remove(board,b))
    assert(not edit:selectObjects({a}) and edit:selectionCount()==0)
end
print("P4 layers, history, projected erasing and editable roundtrip passed")
