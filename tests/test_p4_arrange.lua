if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local A=require("CML_CanvasArrange")
local items={
    {id="a",kind="text",x=-10,y=0,text="anchor",style={width=3}},
    {id="b",kind="rect",x1=0,y1=-20,x2=10,y2=0,style={width=128},groupId="a"},
    {id="c",kind="circle",cx=15,cy=5,r=5,groupId="a"},
    {id="d",kind="line",points={{x=35,y=15},{x=45,y=25}}}
}
local function check(mode,dx,dy)
    local p=assert(A.plan(items,mode))
    assert(p.b.dx==dx and p.b.dy==dy and p.c.dx==dx and p.c.dy==dy,mode)
    return p
end
check("left",-10,0)
check("right",25,0)
check("centerX",7.5,0)
check("top",0,0)
check("bottom",0,15)
check("centerY",0,7.5)
local p=check("distributeX",5,0)
assert(p.a.dx==0 and p.d.dx==0)
p=check("distributeY",0,0)
assert(p.a.dy==7.5 and p.d.dy==0 and p.b.dy==0)
assert(items[2].style.width==128 and items[2].x1==0 and items[4].points[2].x==45)
assert(not A.plan({items[2],items[3]},"left"))
assert(not A.plan({items[1],items[2],items[3]},"distributeX"))
assert(not A.plan({items[1],items[1]},"top") and not A.plan(items,"bad"))
local tie={id="t",kind="note",x=-10,y=5}
p=assert(A.plan({tie,items[1],items[4]},"distributeX"))
assert(p.t.dx==0 and p.a.dx==25,"equal centers retain input order")
local x,y=A.snap(-2.5,2.5,5)
assert(x==-5 and y==5)
x,y=A.snap(-.4,1.2,.5);assert(x==-.5 and y==1)
x,y=A.snap(-3,7,0);assert(x==-3 and y==7)
local api={}
local ui={mapAPI=api,width=800,height=600}
local iso,scale,n=false,1,0
function api:uiToWorldX(x,y) return ((iso and x*.5+y or x)-400)/scale end
function api:uiToWorldY(x,y) return ((iso and y-x*.5 or y)-300)/scale end
function api:worldToUIX(x,y) return iso and (x-y)*scale+100 or x*scale+400 end
function api:worldToUIY(x,y) return iso and (x+y)*.5*scale+350 or y*scale+300 end
function ui:drawLine(tex,a,b,c,d,width,alpha)
    assert(a>=0 and a<=self.width and b>=0 and b<=self.height)
    assert(c>=0 and c<=self.width and d>=0 and d<=self.height)
    local x1,x2=api:uiToWorldX(a,b),api:uiToWorldX(c,d)
    local y1,y2=api:uiToWorldY(a,b),api:uiToWorldY(c,d)
    local function multiple(v) return math.abs(v/20-math.floor(v/20+.5))<.00001 end
    assert((math.abs(x1-x2)<.00001 and multiple(x1)) or (math.abs(y1-y2)<.00001 and multiple(y1)))
    assert(width==1 and alpha>0 and alpha<1)
    n=n+1
end
assert(A.drawGrid(ui,20)==72 and n==72)
for _,projection in ipairs({true,false}) do
    iso=projection
    for _,zoom in ipairs({1,.0001,5}) do
        scale=zoom;n=0
        assert(A.drawGrid(ui,20)==n and n>0 and n<=96)
    end
end
assert(A.drawGrid({},2)==0 and A.drawGrid(ui,0)==0 and A.drawGrid(ui,math.huge)==0)
api.uiToWorldY=function() return 0 end
assert(A.drawGrid(ui,20)==0,"inconsistent camera")
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
do
    local board=Model.new("arrange")
    for _,v in ipairs(items) do assert(Model.add(board,v)) end
    local c=assert(Controller.new(board))
    assert(c:setSelection({"a","b"}) and c:arrangementUnitCount()==0)
    assert(not c:arrangeSelection("left") and not c:groupSelected())
    assert(c:selectObjects({"b"}) and c:arrangementUnitCount()==1)
    assert(not c:arrangeSelection("left"))
    assert(c:selectObjects({"a","b"}) and c:arrangementUnitCount()==2)
    assert(not c:arrangeSelection("distributeX") and not c:arrangeSelection("invalid"))
    assert(c:selectObjects({"a","b","d"},"b") and c:arrangementUnitCount()==3)
    local rev=board.revision
    local ok,moved=c:arrangeSelection("distributeX")
    assert(ok and moved==2 and board.revision==rev+1 and #c.undo==1)
    assert(board.items[2].x1==5 and board.items[3].cx==20 and board.items[2].groupId=="a")
    assert(board.items[2].revision==rev+1 and board.items[3].revision==rev+1)
    assert(board.items[1].x==-10 and board.items[4].points[1].x==35)
    assert(c:selectionCount()==4 and c.selectedId=="b")
    ok,moved=c:arrangeSelection("distributeX")
    assert(ok and moved==0 and board.revision==rev+1 and #c.undo==1)
    assert(c:clearSelection() and c:undoOnce() and c:selectionCount()==4 and c.selectedId=="b")
    assert(board.items[2].x1==0 and board.items[3].cx==15)
    assert(c:redoOnce() and board.items[2].x1==5 and board.items[3].cx==20)
    assert(c:selectObjects({"a","b","d"},"b") and c:beginMove(0,0))
    assert(not c:arrangeSelection("left") and c:cancel())
    assert(c:setItemsLocked({"b"},true))
    assert(not c:selectObjects({"a","c","d"}))
    assert(c:setSelection({"a","c","d"}) and not c:arrangeSelection("right"))
    assert(c:setSelection({"b"}) and not c:arrangeSelection("left"))
    assert(c:undoOnce() and c:arrangementUnitCount()==3)
    assert(c:updateLayer("default",{visible=false}) and not c:arrangeSelection("bottom"))
end
do
    local board=Model.new("arrange_limits")
    assert(Model.add(board,{id="a",kind="text",x=0,y=0,text="A"}))
    assert(Model.add(board,{id="b",kind="text",x=1,y=1,text="B"}))
    assert(Model.add(board,{id="c",kind="circle",cx=2,cy=0,r=9000000}))
    assert(Model.add(board,{id="d",kind="text",x=10000000,y=5,text="D"}))
    local c=assert(Controller.new(board))
    assert(c:setSelection({"a","b","c","d"}) and c:arrangeSelection("top") and c:undoOnce())
    local rev,second=board.revision,board.items[2]
    assert(not c:arrangeSelection("distributeX"),"large circle would leave world bounds")
    assert(board.items[2]==second and second.x==1 and board.items[3].cx==2)
    assert(board.revision==rev and #c.undo==0 and #c.redo==1 and c:selectionCount()==4 and c:redoOnce())
end
print("P4 arrangement, snapping and bounded grid passed")
