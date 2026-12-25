if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local G=require("CML_CanvasGestures")
local C=require("CML_CanvasController")
local M=require("CML_CanvasModel")
local api={zoom=7,scale=1,offset=0}
function api:getZoomF() return self.zoom end
function api:worldToUIX(x,y) return self.offset+self.scale*(self.iso and x-y or x) end
function api:worldToUIY(x,y) return self.scale*(self.iso and (x+y)*.5 or y) end
function api:uiToWorldX(x,y) return (self.iso and y+(x-self.offset)*.5 or x-self.offset)/self.scale end
function api:uiToWorldY(x,y) return (self.iso and y-(x-self.offset)*.5 or y)/self.scale end
local ui={mapAPI=api,width=400,height=300,lines=0,marks=0}
function ui:drawRect() self.marks=self.marks+1 end
function ui:drawLine(_,x,y,u,v,w,a,r,g,b) self.lines=self.lines+1;if r==1 and g<.3 then self.red=true end end
local function state(tool)
    local s={controller=C.new(assert(M.new("a"))),ui=ui,tool=tool,radius=4,n=0}
    function s:changed() self.n=self.n+1 end
    function s:fail(e) self.error=e end
    function s:openText(v) self.draft=v end
    return s,s.controller
end
local function drag(s,x,y,u,v)
    assert(G.down(s,x,y) and G.active(s));assert(G.up(s,u,v) and not G.active(s))
end
local function click(s,x,y) drag(s,x,y,x,y) end
local function reset()
    api.offset,api.scale,api.iso,api.zoom=0,1,false,7
end
local function stable(s,c,n,rev)
    G.draw(s)
    assert(G.active(s) and not s.error and G.validate(s),"camera change cancelled drag")
    assert(s.n==n and #c.undo==n and c.doc.revision==rev,"camera change committed")
end
local s,c=state("rect")
drag(s,20,20,100,100)
local rev=c.doc.revision
s.tool="select"
assert(G.down(s,60,60));G.move(s,80,90)
for i=1,3 do
    if i==1 then api.offset=100 elseif i==2 then api.scale=2;api.zoom=8 else api.iso=true end
    stable(s,c,1,rev)
    G.move(s,80,90)
    assert(c:selected().x1==40 and c:selected().y1==50,"stationary preview jumped")
end
-- Inverse isometric delta at scale 2 maps (20,10) to (10,0).
G.up(s,100,100)
assert(s.n==2 and #c.undo==2 and c:selected().x1==50 and c:selected().y1==50)
assert(c:undoOnce() and c:selected().x1==20 and c:selected().y1==20)
reset()
s,c=state("line")
assert(G.down(s,20,30));G.move(s,100,60)
api.offset=50
stable(s,c,0,c.doc.revision)
G.up(s,100,60)
local p=c:selected().points
assert(p[1].x==20 and p[1].y==30 and p[2].x==100 and p[2].y==60,"stationary endpoint jumped")
reset()
for _,tool in ipairs({"polyline","polygon"}) do
    s,c=state(tool)
    click(s,20,20);assert(G.down(s,80,20));api.offset=10
    stable(s,c,0,c.doc.revision)
    G.up(s,80,20)
    assert(#s.pen.points==2 and s.pen.points[2].x==80)
    api.scale=0
    assert(not G.validate(s) and not s.error and #s.pen.points==2)
    api.scale=2;click(s,170,160)
    assert(G.finish(s) and s.n==1 and #c.undo==1)
    p=c:selected().points
    assert(p[1].x==20 and p[2].x==80 and p[3].x==80 and p[3].y==80)
    reset()
end
-- A screen-space origin left at x=100 would also include the first object.
s,c=state("rect")
drag(s,50,40,70,60);drag(s,125,40,145,60)
s.tool="marquee"
assert(G.down(s,100,20));api.offset=80
stable(s,c,2,c.doc.revision)
G.up(s,250,80)
assert(s.tool=="select" and c:selectionCount()==1 and c:isSelected(c.doc.items[2].id))
assert(s.n==2 and #c.undo==2)
reset()
function getTimestampMs() return 1000 end
s,c=state("polyline")
click(s,20,20);click(s,80,20)
assert(s.pen.lastClick and G.down(s,81,20))
api.offset=50;G.up(s,81,20)
assert(s.pen and #s.pen.points==3 and #c.undo==0,"camera change triggered a double click")
getTimestampMs=nil
reset()
s,c=state("freehand")
assert(G.down(s,150,100));G.move(s,180,100)
api.offset=100
stable(s,c,0,c.doc.revision)
G.move(s,180,100);G.move(s,190,100);G.up(s,210,100)
assert(#c.doc.items==2 and s.n==1 and #c.undo==1)
p=c.doc.items[1].points
assert(p[1].x==150 and p[#p].x==180)
p=c.doc.items[2].points
assert(p[1].x==90 and p[#p].x==110,"pencil crossed camera gap")
assert(c:undoOnce() and #c.doc.items==0)
reset()
s,c=state("freehand")
drag(s,40,30,40,130);drag(s,140,30,140,130)
s.tool="eraser";s.whole=true
assert(G.down(s,140,70));api.offset=100
stable(s,c,2,c.doc.revision)
G.up(s,140,70)
assert(#c.doc.items==1 and c.doc.items[1].points[1].x==40 and #c.undo==3,"eraser sampled stationary release")
assert(c:undoOnce() and #c.doc.items==2)
reset()
s,c=state("rect")
assert(G.down(s,20,20));G.move(s,80,80)
api.scale=0;G.draw(s)
assert(G.active(s) and not G.validate(s) and not s.error and s.n==0)
api.scale=1;stable(s,c,0,c.doc.revision)
G.up(s,90,90);assert(c:selected().x1==20 and c:selected().x2==90)
assert(G.down(s,40,40));G.move(s,100,100);api.scale=0
G.up(s,120,120);reset()
assert(not G.active(s) and #c.undo==1 and s.n==1 and #c.doc.items==1)
s,c=state("line")
assert(G.down(s,20,20));G.move(s,80,80)
api.scale=0;c.doc.revision=c.doc.revision+1
assert(not G.validate(s) and s.error=="stale gesture" and not G.pending(s))
assert(#c.undo==0 and #c.doc.items==0 and s.n==0)
reset()
-- The camera probes can succeed while a stroke in the eraser index fails.
s,c=state("freehand")
drag(s,40,30,40,130);s.tool="eraser";s.whole=true
assert(G.down(s,40,70));api.offset=10
local forwardX=api.worldToUIX
function api:worldToUIX(x,y) if x~=40 then return forwardX(self,x,y) end end
G.move(s,70,80)
assert(c.gesture and c.gesture.projectionInvalid)
G.up(s,70,80)
api.worldToUIX=forwardX
assert(not G.active(s) and not c.gesture and #c.undo==1,"failed reindex left a stranded eraser")
reset()
-- The map can still project geometry while the inverse pointer lookup fails.
s,c=state("line")
assert(G.down(s,20,20));G.move(s,80,80)
local inverseX=api.uiToWorldX
function api:uiToWorldX() return nil end
G.move(s,100,100);G.draw(s)
G.up(s,100,100)
api.uiToWorldX=inverseX
assert(not G.active(s) and #c.undo==0 and s.n==0,"bad inverse committed old endpoint")
reset()
-- Resolve default leader offsets at the current projection of the original tip.
s,c=state("callout")
assert(G.down(s,100,100));api.offset=100
G.up(s,100,100)
assert(s.draft and s.draft.leader.x==100 and s.draft.x==160 and s.draft.y==65,
    "callout body used the stale press pixel")
reset()
-- Runtime polls the middle button even while the left-button gesture is live.
local Pan=require("CML_MapPan")
local held=true
function isMouseButtonDown(button) return held and button==2 end
function ui:getMouseX() return self.mx end
function ui:getMouseY() return 70 end
function api:getCenterWorldX() return 100 end
function api:getCenterWorldY() return 100 end
function api:centerOn(x,y) self.centerCalls=(self.centerCalls or 0)+1 end
function api:uiToWorldX(x,y)
    if x==42 then return nil end
    if x==43 then error("inverse offline") end
    if x==44 then return 0/0 end
    return inverseX(self,x,y)
end
for _,x in ipairs({42,43,44}) do
    for _,first in ipairs({true,false}) do
        s,c=state("line")
        assert(G.down(s,20,20));G.move(s,30,30)
        ui.mx=first and x or 40
        Pan.update(ui,s,false)
        ui.mx=first and 40 or x
        Pan.update(ui,s,false)
        assert(not api.centerCalls and G.active(s) and s.n==0,"invalid map center")
        G.cancel(s)
    end
end
api.uiToWorldX=inverseX
isMouseButtonDown=nil
print("P3.23 camera gesture tests passed")
