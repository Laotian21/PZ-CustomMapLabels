if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
-- Offline deterministic work counts. No game FPS, wall-clock or memory estimates.
local M=require("CML_CanvasModel")
local C=require("CML_CanvasController")
local R=require("CML_CanvasRenderer")
local doc=assert(M.new("stress"))
local side,steps=64,8
for i=0,side*side-1 do
    local x,y=8+24*(i%side),8+24*math.floor(i/side)
    local points={}
    for j=0,3 do points[j+1]={x=x+5*j,y=y} end
    doc.items[i+1]={kind="freehand",id="s"..i,points=points}
end
local c=assert(C.new(doc))
local n,points=#doc.items,c:snapshot().cost
local projections,lines,erase=0,0,0
local ui={mapAPI={},width=1600,height=1600}
function ui.mapAPI:worldToUIX(x,y) projections=projections+1;return x end
function ui.mapAPI:worldToUIY(x,y) return y end
function ui:drawLine() lines=lines+1 end
local function project(x,y) erase=erase+1;return x,y end
assert(R.draw(ui,doc)==n and projections==points+3 and lines==3*n)
local cold=projections
assert(R.draw(ui,doc)==n and projections==cold+3)
assert(c:beginEraser(15.5,8,{radius=1,project=project}))
projections,lines=0,0
for i=1,steps do
    if i>1 then assert(c:addEraserPoint(15.5,8+24*(i-1))) end
    local preview=c:erasePreview()
    assert(preview==c:erasePreview() and R.draw(ui,preview)==n+i)
end
local g=c.gesture
assert(projections==steps*(3+6),"only camera probes and new fragment points")
assert(lines==3*n*steps+steps*(steps+1)/2,"all visible segments still drawn")
assert(g.candidates==steps*2-1 and erase<=points+steps*12)
assert(g.totalItems==n+steps and g.totalPoints==points+2*steps)
assert(c:finishEraser() and #c.undo==1 and #doc.items==n+steps)
assert(c:undoOnce() and #doc.items==n and c:redoOnce() and #doc.items==n+steps)
for i=1,10 do c:recordSnapshot(c:snapshot()) end
assert(#c.undo==math.floor(c.maxHistoryPoints/g.totalPoints))
print("P4 offline stress items="..n.."/"..M.MAX_ITEMS.." points="..points.."/"..M.MAX_POINTS.." history="..#c.undo.." candidates="..g.candidates.." erase projections="..erase)
print("P4 offline render cold="..cold.." warm=3 previews="..steps.." projections="..projections.." lines="..lines)
-- Compare against full projection for the same camera and world objects.
ui.width,ui.height=160,160
local origin=400
local iso=false
function ui.mapAPI:worldToUIX(x,y)
    projections=projections+1
    return iso and x-y or x-origin
end
function ui.mapAPI:worldToUIY(x,y) return (iso and (x+y)*.5 or y)-origin end
function ui.mapAPI:uiToWorldX(x,y) return origin+(iso and y+x*.5 or x) end
function ui.mapAPI:uiToWorldY(x,y) return origin+(iso and y-x*.5 or y) end
for i=1,4 do
    iso=i>2
    origin=i%2==1 and 400 or 720
    projections,lines=0,0
    local full=R.draw(ui,doc,{noCache=true})
    local refLines,fullWork=lines,projections
    assert(full>0 and full<n and fullWork>=points)
    R.invalidate(ui)
    projections,lines=0,0
    assert(R.draw(ui,doc)==full and lines==refLines,"projection culling changed visible geometry")
    local work=projections
    assert(work<fullWork/10 and R.draw(ui,doc)==full and projections==work+3)
    print("P4 viewport iso="..tostring(iso).." visible="..full.." projections="..work.."/"..fullWork)
end
