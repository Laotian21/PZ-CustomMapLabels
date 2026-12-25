-- The same body can be edited without letting the active creation tool write.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local G=require("CML_CanvasGestures")
local M=require("CML_CanvasModel")
local C=require("CML_CanvasController")
local S=require("CML_CanvasStyles")
local clock,ctrl,shift=1000,false,false
function getTimestampMs() return clock end
function isCtrlKeyDown() return ctrl end
function isShiftKeyDown() return shift end
UIFont={Small=1}
local tm={getFontHeight=function() return 17 end,MeasureStringX=function(_,_,v) return #v*8 end}
function getTextManager() return tm end
local a={offset=0}
function a:worldToUIX(x,y) return self.offset+x end
function a:worldToUIY(x,y) return y end
function a:uiToWorldX(x,y) return x-self.offset end
function a:uiToWorldY(x,y) return y end
function a:getZoomF() return 9 end
local function state(tool,flags)
    local doc=assert(M.new("clicks"))
    local v={kind="rect",id="target",x1=40,y1=40,x2=150,y2=140,style={color="#FEDCBA",fill="#CCDDFF"}}
    for k,value in pairs(flags or {}) do v[k]=value end
    assert(M.add(doc,v))
    local c=assert(C.new(doc))
    local s={controller=c,ui={mapAPI=a,width=600,height=350},tool=tool,radius=5,edits=0,changes=0}
    function s:editSelectedText()
        assert(not self.drag and not self.deferred and not c.gesture and c:selected().id=="target")
        self.edits=self.edits+1
    end
    function s:openText(v) self.draft=v end
    function s:changed() self.changes=self.changes+1 end
    function s:fail(reason) self.error=reason;return false end
    return s,c
end
local function click(s,x,y)
    if G.down(s,x,y) then G.up(s,x,y) end
end
for _,tool in ipairs({"marquee","text","note","number","callout","guideList","verticalShop","bracketNote",
    "line","arrow","rect","square","circle","ellipse","triangle","regular","polyline","polygon","freehand"}) do
    local s,c=state(tool)
    local before=M.encode(c.doc)
    click(s,70,80)
    assert(s.deferred and not c.gesture and not s.pen and not s.draft and #c.undo==0,tool)
    clock=clock+350;click(s,73,84)
    assert(s.edits==1 and s.tool==tool and not s.draft and s.changes==0 and not G.pending(s),tool)
    assert(M.encode(c.doc)==before and #c.undo==0,tool)
end
local s,c=state("freehand")
click(s,70,80);clock=clock+351
assert(G.flushClick(s) and not G.pending(s) and #c.undo==1 and s.changes==1)
assert(#c.doc.items==2 and #c.doc.items[2].points==1 and c.doc.items[2].points[1].x==70)
assert(not G.flushClick(s) and c:undoOnce())
assert(G.down(s,70,80));G.move(s,73,80);G.up(s,90,80)
assert(not s.deferred and #c.undo==1 and #c.doc.items[2].points>=2)
s,c=state("text")
click(s,200,250);assert(s.draft and s.draft.x==200 and not s.deferred);s.draft=nil
click(s,70,80);a.offset=30;clock=clock+351
assert(G.flushClick(s) and s.draft.x==70 and s.edits==0,"stale screen point replayed")
a.offset=0
s,c=state("number")
click(s,70,80);clock=clock+20;click(s,90,80)
assert(not s.edits or s.edits==0)
assert(#c.undo==2 and c.doc.items[2].text=="1" and c.doc.items[3].text=="2")
s,c=state("number")
click(s,70,80);c.doc.revision=c.doc.revision+1
assert(not G.flushClick(s,true) and #c.undo==0 and not G.pending(s))
click(s,70,80);assert(G.cancel(s) and not G.flushClick(s,true) and #c.undo==0)
s,c=state("eraser")
ctrl=true
click(s,70,80);assert(s.edits==1 and #c.undo==0 and not c.gesture and #c.doc.items==1)
shift=true
click(s,190,90);assert(s.edits==1 and #c.undo==0 and not c.gesture and #c.doc.items==1)
ctrl=false
assert(G.down(s,40,80) and c.gesture.whole and c.gesture.changed,"Shift must erase immediately")
G.up(s,40,80);assert(#c.doc.items==0 and #c.undo==1 and not s.deferred)
shift=false;assert(c:undoOnce());assert(G.down(s,40,80) and not c.gesture.whole)
G.up(s,40,80);assert(#c.doc.items==0 and #c.undo==1)
for _,flags in ipairs({{locked=true},{groupId="g"},{style={minZoom=14}}}) do
    s,c=state("eraser",flags);ctrl=true;click(s,70,80);ctrl=false
    assert(s.edits==0 and #c.doc.items==1 and #c.undo==0 and not c.gesture)
end
for _,tool in ipairs({"polyline","polygon"}) do
    s,c=state(tool)
    click(s,250,80);clock=clock+40;click(s,70,80)
    if tool=="polygon" then clock=clock+40;click(s,70,110) end
    assert(s.pen and not s.deferred and not s.draft)
    clock=clock+40;click(s,70,tool=="polygon" and 110 or 80)
    assert(not s.pen and s.edits==0 and #c.undo==1 and c:selected().kind==tool)
end
s,c=state("rect")
s.shapeFill,s.shapeWidth,s.shapeStrokeColor=false,7.25,{r=.7,g=.3,b=0,a=.9}
G.down(s,210,80);G.up(s,310,160)
local sty=c:selected().style
assert(not sty.fill and sty.width==7.25 and sty.color.a==.9)
s.shapeFill=true;s.shapeFillColor={r=.25,g=.5,b=1,a=.46}
G.down(s,340,80);G.up(s,450,160)
assert(c:selected().style.fill.a==.46 and S.quick(s,"shapeFillColor").g==.5)
s.tool="callout";s.nextTextSize=22;s.nextTextColor={r=1,g=.8,b=0,a=.77}
assert(G.newDraft(s) and s.draft and s.draft.leader.x==300 and s.draft.style.fontSize==22)
assert(s.draft.style.ink.a==.77 and #c.undo==2)
print("P3.23 cross-tool clicks, navigation, eraser priority and quick styling passed")
