if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local function path(doc,id,y,style,group,locked)
    assert(Model.add(doc,{kind="freehand",id=id,groupId=group,locked=locked,style=style or {width=2},
        points={{x=0,y=y},{x=100,y=y}}}))
end
local function project(x,y) return 500+2*x,200+2*y end
local d=assert(Model.new("reproject"))
path(d,"cut",0)
path(d,"gap",-20)
path(d,"new",30,{width=2,minZoom=12})
path(d,"blocked",50,nil,"group")
path(d,"locked",60,nil,"group",true)
local c=Controller.new(d)
local revision=d.revision
assert(c:beginEraser(20,0,{radius=3,zoom=10}))
local g=c.gesture
local before,fragments,grid=g.before,g.fragments,g.grid
assert(#fragments[1]==2 and not g.entries[3] and g.blocked.group)
assert(c:reprojectEraser({project=project,radius=4,worldScale=2,zoom=13}))
assert(c.gesture==g and g.before==before and g.fragments==fragments and g.grid~=grid)
assert(not g.last and g.count==1 and g.entries[3] and g.blocked.group)
assert(c:addEraserPoint(660,200) and #fragments[1]==3 and not fragments[2])
assert(#c:erasePreview().items==7 and #d.items==5 and d.revision==revision and #c.undo==0)
c:breakEraser()
assert(c:addEraserPoint(600,260,true,true) and #fragments[3]==0)
assert(c:addEraserPoint(600,300) and not fragments[4] and not fragments[5])
assert(c:finishEraser() and #c.undo==1 and #d.items==6)
assert(c:undoOnce() and #d.items==5 and d.items[3].id=="new" and #c.undo==0)
assert(c:redoOnce() and #d.items==6)

local board=assert(Model.new("retry"))
path(board,"first",0)
path(board,"second",20)
local edit=Controller.new(board)
assert(edit:beginEraser(30,0,{radius=2}))
local drag=edit.gesture
local entries,oldGrid,oldPreview=drag.entries,drag.grid,edit:erasePreview()
for _,throws in ipairs({false,true}) do
    local ok,reason=edit:reprojectEraser({radius=8,project=function(x,y)
        if y==20 then
            if throws then error("map unavailable") end
            return nil
        end
        return project(x,y)
    end})
    assert(not ok and reason=="projection unavailable")
    assert(edit.gesture==drag and not drag.last and drag.grid==oldGrid and drag.entries==entries)
    assert(drag.radius==2 and not edit:addEraserPoint(50,20) and drag.count==1)
    assert(edit:erasePreview()==oldPreview and #edit.undo==0)
end
assert(edit:reprojectEraser({project=project,radius=2}))
assert(edit:addEraserPoint(600,240) and #drag.fragments[2]==2)
assert(edit:finishEraser() and #board.items==4 and edit:undoOnce())
edit.selectedId="first"
assert(edit:beginEraser(30,0,{radius=2,selectedOnly=true}))
assert(edit:reprojectEraser({project=project,radius=4}))
assert(edit:addEraserPoint(600,240) and not edit.gesture.entries[2])
assert(not edit:reprojectEraser({layerId="other"}))
assert(not edit:addEraserPoint(600,200) and edit:cancel() and #board.items==2)
print("P3.23 eraser reprojection passed")
