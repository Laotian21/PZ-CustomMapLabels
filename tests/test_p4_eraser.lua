if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local G=require("CML_CanvasGestures")
local C=require("CML_CanvasController")
local M=require("CML_CanvasModel")
local shift,now=false,1000
function isShiftKeyDown() return shift end
function getTimestampMs() return now end
UIFont={Small="Small"}
function getTextManager() return {getFontHeight=function() return 16 end,MeasureStringX=function(_,_,str) return #str*8 end} end
local api={}
function api:getZoomF() return 15 end
function api:worldToUIX(x,y) return x end
function api:worldToUIY(x,y) return y end
function api:uiToWorldX(x,y) return x end
function api:uiToWorldY(x,y) return y end
local function pt(x,y) return {x=x,y=y} end
local function path(kind,id,y)
    local ps={pt(20,y),pt(220,y)}
    if kind=="polyline" then ps[3]=pt(220,y+20) end
    return {id=id,kind=kind,points=ps,style={width=2,color="#114477"}}
end
local function setup(items,tool)
    local doc=assert(M.new("test"));doc.layers[2]={id="other",visible=true}
    for _,v in ipairs(items) do assert(M.add(doc,v)) end
    local c=assert(C.new(doc))
    local s={ui={width=500,height=350,mapAPI=api},controller=c,tool=tool or "eraser",radius=4,n=0,edits=0}
    function s:changed() self.n=self.n+1 end
    function s:fail(err) self.error=err end
    function s:editSelectedText()
        assert(not self.controller.gesture and not G.active(self));self.edits=self.edits+1
    end
    return s,c,doc
end
local function drag(s,x,y,a,b)
    assert(G.down(s,x,y) and G.active(s));assert(G.up(s,a,b) and not G.pending(s))
end
local function click(s,x,y) drag(s,x,y,x,y) end
for _,k in ipairs({"line","polyline","freehand"}) do
    local s,c,d=setup({path(k,"cut",60)})
    local original=M.encode(d)
    assert(G.down(s,100,45));G.move(s,100,75)
    assert(#c:erasePreview().items==2 and #d.items==1,k.." preview")
    assert(G.cancel(s) and not c.gesture and #c.undo==0 and original==M.encode(d),k.." cancel")
    drag(s,100,45,100,75)
    local a,b=d.items[1],d.items[2]
    assert(#d.items==2 and a.id=="cut" and b.id~=a.id and a.kind==k and b.kind==k,k.." split")
    assert(a.points[#a.points].x<=95.001 and b.points[1].x>=104.999 and a.style.color==b.style.color)
    assert(M.validate(d) and #c.undo==1 and s.n==1 and c:undoOnce() and #d.items==1)
    assert(c:redoOnce() and #d.items==2 and c:undoOnce())
    s.whole=true;click(s,100,60);assert(#d.items==0 and c:undoOnce() and #d.items==1,k.." whole")
end
-- Switching Shift during a sweep affects the next segment without committing
-- intermediate edits. The entire sweep remains one undo operation.
do
    local s,c,d=setup({path("line","first",40),path("polyline","second",100),path("freehand","third",160)})
    assert(G.down(s,100,20));G.move(s,100,65);assert(#c:erasePreview().items==4)
    shift=true;G.move(s,100,125);assert(c.gesture.whole and #c:erasePreview().items==3)
    shift=false;G.up(s,100,185);assert(#d.items==4 and s.n==1 and #c.undo==1 and M.validate(d))
    for _,v in ipairs(d.items) do assert(v.kind~="polyline") end
    assert(c:undoOnce() and #d.items==3 and d.items[2].id=="second")
    shift=true;click(s,100,40);shift=false;assert(#d.items==2 and c:undoOnce())
end
for _,shape in ipairs({{kind="rect",x1=50,y1=50,x2=150,y2=150},{kind="circle",cx=100,cy=100,r=50},
    {kind="ellipse",cx=100,cy=100,rx=50,ry=40},{kind="polygon",points={pt(50,50),pt(150,50),pt(150,150),pt(50,150)}}}) do
    shape.style={fill="#FF8800",fillAlpha=1,width=2}
    local s,c,d=setup({shape})
    drag(s,85,100,115,100);assert(#d.items==1 and #c.undo==0 and s.n==0,shape.kind.." interior")
    drag(s,40,100,60,100);assert(#d.items==0 and s.n==1 and c:undoOnce() and #d.items==1,shape.kind.." edge")
end
for _,v in ipairs({path("arrow","arrow",100),{kind="text",x=50,y=95,text="Erase label"},{kind="note",x=50,y=95,text="Erase note"}}) do
    local s,c,d=setup({v});click(s,70,100);assert(#d.items==0 and c:undoOnce() and #d.items==1,v.kind.." whole object")
end
do
    local list={}
    for _,id in ipairs({"pick","otherPick","locked","layer","hidden","zoom","transparent"}) do list[#list+1]=path("line",id,80) end
    list[3].locked=true;list[4].layerId="other";list[5].style.visible=false;list[6].style.minZoom=16;list[7].style.alpha=0
    local s,c,d=setup(list);s.whole=true;s.selectedOnly=true
    click(s,100,80);assert(#d.items==7 and #c.undo==0)
    assert(c:setSelection({"pick"},"pick"));click(s,100,80)
    assert(#d.items==6 and d.items[1].id=="otherPick" and c:undoOnce() and c.selectedId=="pick")
    s.selectedOnly=false;click(s,100,80);assert(#d.items==5 and #c.undo==1)
    for i,v in ipairs(d.items) do assert(v.id==list[i+2].id,v.id) end
    assert(c:undoOnce() and c:updateLayer("default",{locked=true}));assert(not G.down(s,100,80) and #d.items==7)
end
for _,v in ipairs({path("line","body",80),{kind="rect",x1=20,y1=80,x2=220,y2=180}}) do
    local s,c,d=setup({v},"select")
    click(s,70,80);now=now+200;click(s,71,80)
    assert(s.edits==1 and #c.undo==0 and s.n==0 and c:selected().kind==v.kind,v.kind.." double click")
    shift=true;click(s,70,80);shift=false;assert(not c:selected() and s.edits==1 and #d.items==1)
end
do
    local s,c,d=setup({},"freehand");s.pencilWidth=1
    assert(G.down(s,20,50));s.pencilWidth=128;G.up(s,200,50)
    assert(d.items[1].style.width==1,"pencil width must be captured at pointer down")
    drag(s,20,150,200,150);assert(d.items[2].style.width==128 and d.items[1].style.width==1,"next pencil width")
    assert(#c.undo==2 and M.validate(d) and c:undoOnce() and #d.items==1)
end
print("Canvas eraser, selection and pencil gesture tests passed")
