if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local S=require("CML_CanvasShapes")
local passed=0
local function ok(v,msg) if not v then error(msg) end passed=passed+1 end
local function eq(a,b,msg) if a~=b then error(msg.." expected="..tostring(b).." got="..tostring(a)) end passed=passed+1 end
local r=S.rectangle(10,20,2,4,{stroke="#123456",fill="#ABCDEF",width=2})
eq(r.kind,"rect","rectangle kind");eq(r.x1,2,"rectangle min x");eq(r.y2,20,"rectangle max y")
local c=S.circle(4,5,8);eq(c.kind,"circle","circle");local e=S.ellipse(4,5,8,3);eq(e.ry,3,"ellipse")
local l=S.line(0,0,10,10);eq(#l.points,2,"line");local d=S.dashedLine(0,0,10,0,3,2);eq(d.style.dash[1],3,"dash")
local pl=S.polyline({{x=0,y=0},{x=2,y=3},{x=4,y=1}});eq(#pl.points,3,"polyline")
local p=S.polygon({{x=0,y=0},{x=10,y=0},{x=10,y=4},{x=4,y=4},{x=4,y=10},{x=0,y=10}});ok(p,"L polygon");eq(p.kind,"polygon","polygon")
local ls=S.lShape(0,0,10,10,4,4);ok(ls,"L helper");local a=S.arrow(0,0,5,5);eq(a.style.arrow,"end","arrow");local da=S.doubleArrow(0,0,5,5);eq(da.style.arrow,"both","double arrow")
ok(not S.polygon({{x=0,y=0},{x=5,y=5},{x=0,y=5},{x=5,y=0}}),"bowtie rejected")
ok(not S.polygon({{x=0,y=0},{x=2,y=0},{x=4,y=0}}),"collinear rejected")
ok(not S.circle(0,0,0),"zero circle rejected");ok(not S.rectangle(0,0,0,2),"zero rect rejected");ok(not S.line(1,1,1,1),"zero line rejected")
ok(not S.rectangle(0,0,1,1,{stroke="bad"}),"bad style rejected")
ok(r:setStyle({stroke="#FFFFFF",dash={2,3}}),"style update");eq(r.style.dash[2],3,"style update value")
local copy=S.clone(p);ok(copy and copy~=p,"clone");eq(copy.points[2].x,10,"clone points");copy.points[2].x=99;eq(p.points[2].x,10,"clone independent")
local dashed=S.dashedLine(0,0,10,0,2,3,{stroke="#123456",fill="#ABCDEF",width=4})
local dashedCopy=assert(S.clone(dashed));eq(dashedCopy.style.stroke,"#123456","clone style stroke");eq(dashedCopy.style.dash[2],3,"clone style dash")
ok(not S.polygon({{x=0,y=0},{x=1,y=0},{x=1,y=1}}, {arrow="bad"}),"bad arrow rejected")
print("P4 shapes tests passed: "..tostring(passed))
