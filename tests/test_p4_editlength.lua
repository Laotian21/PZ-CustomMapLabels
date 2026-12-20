if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local M=require("CML_CanvasModel")
local C=require("CML_CanvasController")
local J=require("CML_Json")
local fixtures=CML_JAVA_FIXTURES
local utf=fixtures and fixtures.CN_ZHONGWEN..fixtures.EMOJI_GRIN or string.char(195,169)
local bad=fixtures and fixtures.RAW_LONE_HIGH_SURROGATE_JSON or string.char(255)
local d=assert(M.new("edit_test"))
local function compare()
    local raw,err=M.encode(d)
    local n,why=M.checkEdit(d)
    assert((raw and n==#raw and not why) or (not raw and not n and err==why),tostring(err).." / "..tostring(why).." / "..tostring(n))
    return n,why
end
assert(compare())
d.items={}
assert(compare())
d.items={
    {id="t",kind="text",x=1,y=-1,text="A",revision=0,locked=false},
    {id="n",kind="note",x=1.5,y=-0.5,text=utf.."\r\n\t\\"..string.char(0,1,31,34),style={stroke=2,lineColors={{r=0,g=1,b=0.2,a=1},"#A0a0a0"}}},
    {id="a-1.2_:a",kind="freehand",groupId="g",points={{x=0,y=-0.0},{x=1e-7,y=1.25}},style={dash={2,3},stroke={r=.25,g=.125,b=.75}}},
    {id="a4",kind="circle",cx=1,cy=2,r=.5,revision=M.MAX_REVISION,generation=1},
    {id="a5",kind="ellipse",cx=1,cy=2,rx=3,ry=4},
    {id="a6",kind="rect",x1=-3,y1=-2,x2=1,y2=2,style=J.object({})}
}
for _,k in ipairs({"line","arrow","polyline","polygon"}) do
    local p={{x=1,y=0},{x=0,y=2}}
    if k=="polygon" then p[3]={x=0,y=0} end
    d.items[#d.items+1]={id=k,kind=k,points=J.array(p),layerId="default"}
end
d.layers[1].name=utf
assert(compare())
local depth=J.DEFAULT_MAX_DEPTH
J.DEFAULT_MAX_DEPTH=5
assert(not compare())
J.DEFAULT_MAX_DEPTH=depth
d=assert(M.decode(assert(M.encode(d))))
assert(compare())
local c=assert(C.new(d))
assert(c:setSelection({"t"}))
local original=d.items[1]
local n=d.items[2]
local point=d.items[3].points[2]
local color=n.style.lineColors[1]
local limit=M.MAX_CHARS
local function rejected()
    local rev,undo,redo=d.revision,#c.undo,#c.redo
    assert(not c:updateSelected({text="B"}))
    assert(d.items[1]==original and original.text=="A" and d.revision==rev)
    assert(#c.undo==undo and #c.redo==redo and c.selectedId=="t")
end
local size=assert(compare())
M.MAX_CHARS=size
color.g=.123456
assert(not compare())
rejected()
color.g=1
point.x=-123456.789
assert(not compare())
rejected()
point.x=1e-7
assert(compare())
M.MAX_CHARS=size-1
assert(not compare())
assert(not C.new(d),"reopened controller exceeded the document budget")
rejected()
M.MAX_CHARS=limit
color.g=1.5
assert(not compare())
rejected()
color.g=1
local text=n.text
n.text=bad
assert(not compare())
rejected()
n.text=text
d.layers[1].nameKey=bad
assert(not compare())
rejected()
d.layers[1].nameKey=nil
original.locked=true
rejected()
original.locked=false
d.layers[1].locked=true
rejected()
d.layers[1].locked=false
M.MAX_CHARS=assert(compare())
assert(c:updateSelected({text="B"}))
assert(compare())
assert(c:undoOnce() and d.items[1].text=="A")
assert(c:redoOnce() and d.items[1].text=="B")
M.MAX_CHARS=limit
assert(compare())
local pts=d.items[3].points
for i=3,1110 do pts[i]={x=i+.5,y=-i-.125} end
assert(compare())
print("Edit length, Unicode, nested mutation, rollback and history passed")
