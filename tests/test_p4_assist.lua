if package and package.path then package.path="src/CustomMapLabels_Packs/42/media/lua/client/?.lua;src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local A=require("CML_CanvasAssist")
local M=require("CML_CanvasModel")
local C=require("CML_CanvasController")
local function p(x,y) return {x=x,y=y} end
local function check(v,x,y) assert(math.abs(v.x-x)<.00001 and math.abs(v.y-y)<.00001,tostring(v.x)..","..tostring(v.y)) end
local api={scale=2,z=15,ox=0,reads=0}
function api:getZoomF() return self.z end
function api:worldToUIX(x,y) self.reads=self.reads+1;return self.ox+(self.iso and x-y or x)*self.scale end
function api:worldToUIY(x,y) return (self.iso and (x+y)*.5 or y)*self.scale end
local lines,labels,marks=0,0,0
UIFont={Small="Small"}
function getText(k) return k end
local ui={width=800,height=600,mapAPI=api}
function ui:drawLine(_,x,y,a,b) lines=lines+1;assert(x>=0 and y>=0 and a<800 and b<600) end
function ui:drawRect(x,y,w,h) assert(x>=0 and y>=0 and x+w<=800 and y+h<=600) end
function ui:drawRectBorder() marks=marks+1 end
function ui:drawTextZoomed() labels=labels+1 end
local doc=assert(M.new("a"));doc.layers[2]={id="hidden",visible=false}
local function add(v) assert(M.add(doc,v)) end
add({kind="line",id="self",points={p(15,10),p(45,10)}})
add({kind="rect",id="box",x1=50,y1=50,x2=90,y2=90})
add({kind="text",id="hidden",x=100,y=100,text="a",layerId="hidden"})
add({kind="text",id="zoom",x=200,y=100,text="b",style={minZoom=16}})
add({kind="circle",id="ring",cx=150,cy=100,r=10})
local c=assert(C.new(doc))
local s={controller=c,ui=ui,smartSnap=true,guides=true,measure=true}
local function point(x,y,mode,origin,k) return A.point(s,p(x,y),origin,k or "line",mode or "start") end
local raw=p(17,10);check(A.point(s,raw,nil,"line","start"),15,10);check(raw,17,10)
assert(s.assist.hit=="End");A.draw(s);assert(marks==1 and labels==1)
local idx=s.assistIndex;check(point(31,9),30,10);assert(s.assist.hit=="Middle" and idx==s.assistIndex)
check(point(68,73),70,70);assert(s.assist.hit=="Center")
check(point(53,70),50,70);check(point(147,100),150,100);check(point(141,100),140,100)
check(point(101,100),101,100);check(point(201,100),201,100)
api.z=16;check(point(201,100),200,100);assert(idx~=s.assistIndex)
api.scale=10;check(point(16,10),16,10);api.scale=2
assert(c:setSelection({"self","box"},"self"));check(point(16,10,"move",p(15,10)),16,10)
check(point(51,51,"move",p(15,10)),51,51);check(point(16,10,"vertex",p(15,10)),16,10)
check(point(51,51,"vertex",p(15,10)),50,50)
check(point(151,200,"move",p(15,10)),150,200);assert(s.assist.xGuide);A.draw(s);assert(lines>0)
s.smartSnap=false;s.snap=true;s.gridStep=10;check(point(12,19),10,20)
local shift=true
function isShiftKeyDown() return shift end
check(point(12,2,"draw",p(0,0)),12,0);check(point(12,10,"draw",p(0,0),"arrow"),11,11)
check(point(12,10,"draw",p(0,0),"rect"),12,12);check(point(-12,10,"draw",p(0,0),"ellipse"),-12,12)
shift=false;check(point(12,2,"draw",p(0,0)),10,0)
s.snap=false;s.smartSnap=true;s.pen={points={p(20,20),p(23,20),p(23,24)}}
check(point(21,21,"draw",p(23,24),"polygon"),20,20);assert(s.assist.closing and s.assist.total==12)
A.draw(s);assert(labels>=2)
s.smartSnap=false;check(point(26,28,"draw",p(23,24),"polyline"),26,28);assert(s.assist.total==12)
table.remove(s.pen.points);point(23,24,"draw",p(23,20),"polyline");assert(s.assist.total==7 and s.assist.angle==90)
s.pen=nil;api.iso=true;api.ox=400;s.smartSnap=true;check(point(73,73),70,70)
api.ox=-300;check(point(71,71),71,71)
A.clear(s);assert(not s.assist and not s.assistIndex and not s.assistLength)
-- Repeated input uses the same document index and a fixed projection budget.
api.iso=false;api.ox=0
for i=1,1000 do doc.items[#doc.items+1]={kind="text",id="t"..i,x=500+i,y=10,text="test"} end
doc.revision=doc.revision+1;point(70,70);idx=s.assistIndex;local reads=api.reads
for i=1,100 do point(70+i%3,71);assert(s.assistIndex==idx) end
assert(api.reads-reads<=300 and idx.count<100)
print("Canvas assist tests passed")
-- Both anchors and the midpoint belong to a single callout. The callout
-- must disappear from all candidate buckets while moving or editing it.
doc=assert(M.new("notes"))
add({kind="note",id="leader",text="Here",x=90,y=90,leader=p(130,130)})
add({kind="note",id="number",text="42",numbered=true,x=180,y=180})
c=assert(C.new(doc));s.controller=c
check(point(91,90),90,90);assert(s.assist.hit=="End")
check(point(129,130),130,130);assert(s.assist.hit=="End")
check(point(110,111),110,110);assert(s.assist.hit=="Middle")
check(point(181,180),180,180);assert(s.assist.hit=="Center")
assert(c:setSelection({"leader","number"},"leader"))
check(point(131,130,"move",p(90,90)),131,130);assert(not s.assist.hit and not s.assist.yGuide)
check(point(91,90,"vertex",p(130,130)),91,90);assert(not s.assist.hit)
check(point(181,180,"move",p(90,90)),181,180);assert(not s.assist.hit)
-- More than 256 topmost positions in the same 9 px cell as a lower midpoint.
for i=1,700 do doc.items[#doc.items+1]={kind="text",id="dense"..i,x=108+i*.0001,y=108,text="test"} end
doc.revision=doc.revision+1
check(point(110,110),110,110);assert(s.assist.hit=="Middle")
for _,cell in pairs(s.assistIndex.cells) do assert(#cell<=256) end
assert(c:beginMove(90,90));assert(c:moveTo(95,95))
check(point(135,135,"move",p(90,90)),135,135);assert(not s.assist.hit)
local moving=s.assistIndex
assert(c:moveTo(96,96));check(point(136,136,"move",p(90,90)),136,136)
assert(s.assistIndex==moving and not s.assist.hit and not s.assist.xGuide and not s.assist.yGuide)
c:cancel();check(point(130,130),130,130);assert(s.assist.hit=="End")
print("Canvas callout and dense snap passed")
