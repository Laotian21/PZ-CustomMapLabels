if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local d=assert(Model.new("limit"))
d.revision=9007199254740990
local max=Model.MAX_REVISION
assert(Model.decode(assert(Model.encode(d))).revision==max)
local raw=assert(Model.encode(d))
assert(not Model.decode(raw:gsub('"items":%[%]','"items":{}')))
assert(not Model.decode(raw:gsub('"revision":[^,]+','"revision":1e100')))
local function text(id) return {id=id,kind="text",x=0,y=0,text="a"} end
local c=assert(Controller.new(d))
assert(not c:create(text("a")) and Model.encode(d)==raw)
local function draw(ctrl)
    assert(ctrl:beginFreehand({minDistance=0}))
    for i=1,4 do assert(ctrl:addFreehandPoint(i,0));assert(ctrl:breakFreehand()) end
    return ctrl:finishFreehand()
end
assert(not draw(c) and #c.undo==0 and Model.encode(d)==raw and not c.gesture)
d.revision=0
assert(c:create(text("freehand_1")))
assert(c:create(text("freehand_9007199254740990")))
d.revision=max-1
assert(draw(c) and d.revision==max and #d.items==6 and d.items[3].id=="freehand_2")
raw=assert(Model.encode(d));local n=#c.undo
assert(not c:undoOnce() and #c.undo==n and #c.redo==0)
assert(not c:deleteSelected() and not c:reorder(true))
assert(c:beginMove(0,0) and c:moveTo(1,1) and not c:commit())
assert(not c:addLayer("spare") and Model.encode(d)==raw)
assert(not Model.remove(d,d.items[1].id))
assert(not Model.update(d,d.items[1].id,{text="changed"}) and Model.encode(d)==raw)
local e=assert(Model.new("erase"))
local eraser=assert(Controller.new(e))
for i=1,4 do
    assert(eraser:create({kind="freehand",points={{x=0,y=i},{x=100,y=i}}}))
end
e.revision=max-1
assert(eraser:beginEraser(50,-10,{radius=2}))
assert(eraser:finishEraser(50,10) and #e.items==8 and Model.encode(e))
raw=Model.encode(e)
assert(eraser:beginEraser(0,0,{radius=5,whole=true}) and not eraser:finishEraser())
assert(Model.encode(e)==raw and not eraser.gesture)
assert(not eraser:beginEraser(0/0,1) and not eraser.gesture)
assert(eraser:beginEraser(1e30,1e30) and not eraser:finishEraser())
local board=Model.new("edit")
board.layers={{id="a"},{id="b"}}
local edit=Controller.new(board)
assert(edit:removeLayer("a") and edit.activeLayerId=="b")
assert(edit:undoOnce() and edit.activeLayerId=="a")
assert(edit:redoOnce() and edit.activeLayerId=="b")
assert(not edit:removeLayer("b") and edit.activeLayerId=="b" and #board.layers==1)
assert(edit:create(text("marker")))
raw=Model.encode(board);n=#edit.undo
local chars=Model.MAX_CHARS;Model.MAX_CHARS=#raw
assert(not edit:updateSelected({text="longer"}))
assert(not edit:create(text("extra")) and not draw(edit))
assert(edit.selectedId=="marker" and #edit.undo==n and Model.encode(board)==raw)
Model.MAX_CHARS=chars
local points=Model.MAX_POINTS;Model.MAX_POINTS=4
assert(not draw(edit) and Model.encode(board)==raw and #edit.undo==n)
Model.MAX_POINTS=points
assert(edit:undoOnce() and #board.items==0)
Model.MAX_CHARS=#Model.encode(board)
assert(not edit:redoOnce() and #board.items==0 and #edit.redo==1)
Model.MAX_CHARS=chars
assert(edit:redoOnce() and edit.selectedId=="marker")
assert(edit:beginFreehand() and edit:addFreehandPoint(0,0))
assert(not edit:addFreehandPoint(0/0,1) and not edit:finishFreehand())
local split=Controller.new(Model.new("split"))
assert(split:create({kind="freehand",points={{x=0,y=0},{x=100,y=0}}}))
raw=Model.encode(split.doc)
Model.MAX_POINTS=3
assert(split:beginEraser(50,-10,{radius=1}))
assert(not split:addEraserPoint(50,10) and split:erasePreview()==split.doc)
assert(not split:finishEraser() and Model.encode(split.doc)==raw and #split.undo==1)
Model.MAX_POINTS=points
-- Kahlua's recursive sort exhausts the stack on full-size source ID maps.
local Json=require("CML_Json")
for _,size in ipairs({32,33,64,65,5000}) do
    local forward,backward={},{}
    for i=1,size do forward["o"..i]=i end
    for i=size,1,-1 do backward["o"..i]=i end
    local encoded=assert(Json.encode(forward))
    assert(encoded==Json.encode(backward))
    local decoded=assert(Json.decode(encoded))
    local previous,count="",0
    for key in encoded:gmatch('"([^"]+)":') do
        assert(key>previous and decoded[key]==forward[key])
        count,previous=count+1,key
    end
    assert(count==size)
end
print("P4 revision, gesture, history and serialization limits passed")
