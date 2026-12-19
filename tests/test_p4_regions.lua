if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Regions=require("CML_CanvasRegions")
local Pack=require("CML_PackExporter")
local Export=require("CML_CanvasExport")
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local Shapes=require("CML_CanvasShapes")
local function p(x,y) return {x=x,y=y} end
local function rejects(fn,v)
    local out,why=fn(v)
    assert(out==nil and type(why)=="string" and #why>0,"expected conversion rejection")
end
local from,to=Regions.fromItem,Regions.toItem
local c=Controller.new(assert(Model.new("regions")))
local box={kind="rect",x1=40,y1=50,x2=-1,y2=-2}
local draft=assert(to(box));assert(draft.x1==-1 and draft.y1==-2 and draft.x2==40 and draft.y2==50 and box.x1==40)
assert(c:addLayer("mine","Mine"));assert(c:create(draft));local item=c:selected()
assert(item.layerId=="mine" and item.id and not draft.id and not draft.layerId)
local region=assert(from(item));local op=region.ops[1]
assert(op.mode=="add" and op.kind=="rect" and op.rect.x1==-1 and op.aabb.maxY==50)
assert(Pack.containsPoint(region.ops,-1,-2) and not Pack.containsPoint(region.ops,41,10))
local report=assert(Export.inspect(c.doc,region));assert(#report.included==1)
for _,input in ipairs({op,region.ops,region,report.region,{ops={op},fullMap=false}}) do
    local v=assert(to(input));assert(v.kind=="rect" and v.y2==50 and v.id==nil and v.layerId==nil)
    v.y2=100;assert(op.rect.y2==50 and item.y2==50)
end
op.rect.y2=42;assert(item.y2==50);rejects(to,region)
local ring={p(0,0),p(10,0),p(10,3),p(3,3),p(3,10),p(0,10)}
local poly={kind="polygon",points=ring,style={fill="#FFFFFF"}}
local copy=assert(from(poly));local ps=copy.ops[1].points
assert(copy.ops[1].kind=="poly" and ps~=ring and ps[1]~=ring[1])
assert(Pack.containsPoint(copy.ops,2,9) and not Pack.containsPoint(copy.ops,5,5))
local outline=assert(to(copy));assert(outline.kind=="polygon" and not outline.style and not outline.id)
assert(c:create(outline));assert(c:selected().layerId=="mine")
assert(#assert(Export.inspect(c.doc,copy)).included==1)
outline.points[1].x=90;assert(ps[1].x==0 and c:selected().points[1].x==0)
ps[2].x=9;assert(ring[2].x==10 and c:selected().points[2].x==10)
assert(to({kind="polygon",points=ring}));assert(to({kind="poly",points=ring}))
local add=assert(Pack.makeRectOp("add",0,0,10,10))
local hole=assert(Pack.makeRectOp("sub",2,2,4,4))
for _,v in ipairs({false,5,"bad",{},{fullMap=true},{kind="full"},{ops={add,hole}},{ops={add,add}},hole,{hole},
    {ops={add},holes={hole}},{ops={add,[3]=add}},{ops={add},fullMap="no"},{ops={box}},
    {kind="rect",x1=0,x2=0,y1=1,y2=5},{kind="rect",x1=0,y1=2,x2=10000001,y2=5},
    {kind="rect",x1=0,y1=0,x2=math.huge,y2=1},{kind="rect",rect=add.rect,x1=2},
    {kind="poly",points=ring,holes={hole}},{kind="polygon",points={p(1,1),p(4,4),p(1,4),p(4,1)}},
    {kind="poly",points={p(0,0),p(0,3),p(4,4),p(0,0)}},{kind="poly",points={p(0,0),p(0,3),p(4,4),extra=true}},
    {kind="poly",points={p(0,0),p(0,3),{x=4,y=4,z=3}}},{kind="poly",points={p(1,1),p(2,2),p(3,3)}}}) do rejects(to,v) end
rejects(from,nil);rejects(to,nil)
for _,v in ipairs({box,{kind="circle",cx=1,cy=1,r=3},{kind="ellipse",cx=1,cy=1,rx=3,ry=5},
    {kind="line",points={p(0,0),p(4,5)}},{kind="polyline",points=ring},{kind="freehand",points=ring},
    {kind="polygon",points=ring,holes={hole}},{kind="polygon",points={p(0,0),p(.0000005,0),p(10,0),p(10,10),p(0,10)}},
    {kind="polygon",points={p(0,0),p(.01,0),p(.01,.01)}}}) do rejects(from,v) end
local limit=assert(Shapes.regular(0,0,100,64));assert(#assert(to(assert(from(limit)))).points==64)
local over=assert(Shapes.regular(0,0,100,65));rejects(from,over);rejects(to,{kind="poly",points=over.points})
assert(#c.doc.items==2 and #c.undo==3 and c:undoOnce() and #c.doc.items==1)
print("p4_regions OK")
