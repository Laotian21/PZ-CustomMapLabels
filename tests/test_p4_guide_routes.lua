if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
local tm={getFontHeight=function() return 10 end,MeasureStringX=function(_,_,s) return #s*5 end}
function getTextManager() return tm end
function getText(k) return k end
local A=require("CML_CanvasAnnotations")
local G=require("CML_CanvasGeometry")
local E=require("CML_CanvasExport")
local M=require("CML_CanvasModel")
local R=require("CML_CanvasRenderer")
local S=require("CML_CanvasStroke")
local C=require("CML_CanvasController")
local Gestures=require("CML_CanvasGestures")
local function p(x,y) return {x=x,y=y} end
local function near(a,b) assert(math.abs(a-b)<.00001,tostring(a).." != "..tostring(b)) end
local function at(v,x,y) near(v.x,x);near(v.y,y) end
local function noop() end
local api={}
function api:getZoomF() return 12 end
function api:getWorldScale() return 1 end
function api:worldToUIX(x,y) return self.iso and 300+x-y or x end
function api:worldToUIY(x,y) return self.iso and (x+y)*.5 or y end
function api:uiToWorldX(x,y) return self.iso and (x-300)*.5+y or x end
function api:uiToWorldY(x,y) return self.iso and y-(x-300)*.5 or y end
local ui={mapAPI=api,width=800,height=600,setStencilRect=noop,clearStencilRect=noop,drawRectBorder=noop,
    drawRect=noop,drawPolygon=noop,drawTextZoomed=noop}
local v={kind="note",id="n",x=100,y=100,text="AB",leader=p(220,220),leaderRoute="hv",style={width=2,padding=4}}
local world=G.leaderPoints(v)
assert(#world==3);at(world[2],220,100)
assert(G.contains(v,170,100,0) and G.contains(v,220,160,0) and not G.contains(v,160,160,0))
local alt=M.clone(v);alt.leaderRoute="vh"
at(G.leaderPoints(alt)[2],100,220)
assert(G.contains(alt,100,180,0) and not G.contains(alt,180,100,0))
local function checkRoute(t,box)
    local rec={item=t,x1=box[1],y1=box[2],x2=box[3],y2=box[4],ink={a=1},ratio=1,width=2}
    assert(A.decorate(ui,rec,R.project,noop))
    return rec.points
end
local path=checkRoute(v,{96,96,114,116})
at(path[1],114,100);at(path[2],220,100);at(path[3],220,220)
local short=M.clone(v);short.leader.x=105
path=checkRoute(short,{96,96,114,116})
assert(#path==2);at(path[1],105,116);at(path[2],105,220)
short.leader.y=101
assert(not checkRoute(short,{96,96,114,116}))
short.leader=p(100,220)
assert(#G.leaderPoints(short)==2);at(checkRoute(short,{96,96,114,116})[1],100,116)
short.leader=p(115,100.1)
assert(#checkRoute(short,{96,96,114,116})==3)
api.iso=true
path=checkRoute(v,{296,96,314,116})
at(path[1],314,107);at(path[2],420,160);at(path[3],300,220)
api.iso=false
local d=assert(M.new("routes"))
assert(M.add(d,v));v=d.items[1]
local function inspect(x,y)
    return assert(E.inspect(d,{kind="rect",x1=x-3,y1=y-3,x2=x+3,y2=y+3}))
end
assert(#inspect(170,100).crossed==1 and #inspect(220,160).crossed==1,"each leg crosses")
assert(#inspect(160,160).excluded==1,"no phantom diagonal in area export")
local out=assert(E.makeDocument(d,{kind="rect",x1=167,y1=97,x2=173,y2=103},{includeCrossing=true}))
assert(#out.items==1 and out.items[1].leaderRoute=="hv");at(out.items[1].leader,220,220)
local function paint(doc)
    R.invalidate(ui)
    assert(R.draw(ui,doc)==1)
    return ui._cmlCanvasCache.objects[doc.items[1]]
end
local poly={id="poly",kind="polyline",points={p(40,60),p(140,60),p(140,120)},style={arrow="both"}}
local arrows=paint({items={poly}}).wings
assert(#arrows==4 and arrows[1].x>40 and arrows[3].y<120)
at(arrows[1].tip,40,60);at(arrows[3].tip,140,120)
local resized=M.clone(v)
resized.style={layout="list",fontSize=12,titleSize=20,wrapWidth=80}
G.scale(resized,p(100,100),1.5)
assert(resized.style.titleSize==30 and resized.style.fontSize==18 and resized.style.wrapWidth==120)
-- Exercise independent decorations even when the body is off the eraser sweep.
local standalone={item={style={bracket="both"}},text=true,x1=96,y1=96,x2=114,y2=116,ink={a=1},ratio=1,width=2}
assert(A.decorate(ui,standalone,R.project,noop) and #standalone.points==0)
assert(S.hitsRecord(standalone,p(80,108),p(89,108),.1))
assert(not S.hitsRecord(standalone,p(91,105),p(91,112),.1))
local r=paint(d)
assert(#r.points==3 and #r.wings==2,"rendered elbow and arrow")
at(r.wings[1].tip,220,220);assert(r.wings[1].y<220)
local wing=r.wings[1]
assert(R.hitTest(ui,d,wing.x,wing.y,0)==v)
assert(S.hitsRecord(r,p(wing.x,wing.y),p(wing.x,wing.y),.1))
local erase=assert(R.eraseRecord(ui,v,1))
assert(#erase.points==3 and S.hitsRecord(erase,p(160,90),p(160,110),1))
assert(not S.hitsRecord(erase,p(150,160),p(170,160),1))
assert(R.hitTest(ui,d,170,100,0)==v and R.hitTest(ui,d,220,160,0)==v)
assert(not R.hitTest(ui,d,160,160,0),"empty diagonal")
assert(S.hitsRecord(r,p(170,100),p(170,101),1))
assert(not S.hitsRecord(r,p(160,160),p(161,160),1))
assert(#R.containedIds(ui,d,90,90,222,222)==0,"arrow wings outside")
assert(#R.containedIds(ui,d,90,90,230,230)==1)
api.iso=true;r=paint(d)
at(r.points[2],420,160)
assert(R.hitTest(ui,d,360,130,0)==v and not R.hitTest(ui,d,300,160,0))
api.iso=false
local b=M.clone(v);b.leader,b.leaderRoute=nil,nil;b.style.bracket="both"
local bd={items={b}}
r=paint(bd)
assert(#r.wings==6 and #r.points==0 and r.x1<r.textBox.x1 and r.x2>r.textBox.x2)
local edge=r.wings[2].x
assert(R.hitTest(ui,bd,edge,105,0)==b and not R.hitTest(ui,bd,edge+4,105,0))
assert(S.hitsRecord(r,p(edge,105),p(edge,106),.1))
assert(#R.containedIds(ui,bd,96,96,114,116)==0)
local c=assert(C.new(d))
local st={ui=ui,tool="select",controller=c,changed=noop,fail=function(_,why) error(why) end}
assert(Gestures.down(st,170,100) and Gestures.up(st,180,115))
at(c:selected(),110,115);at(c:selected().leader,230,235)
assert(c:undoOnce());at(c:selected(),100,100)
assert(Gestures.down(st,220,220) and Gestures.up(st,255,235))
at(c:selected(),100,100);at(c:selected().leader,255,235)
at(paint(d).points[2],255,100)
assert(c:undoOnce())
assert(Gestures.down(st,100,100) and Gestures.up(st,80,75))
at(c:selected(),80,75);at(c:selected().leader,220,220)
at(paint(d).points[2],220,75)
assert(c:undoOnce())
local opts={ui=ui,radius=1,whole=false,worldScale=1}
assert(c:beginEraser(160,160,opts) and not c:finishEraser())
assert(c:beginEraser(170,100,opts) and #c:erasePreview().items==0 and c:finishEraser())
assert(#d.items==0 and c:undoOnce() and d.items[1].leaderRoute=="hv")
local pd=assert(M.new("arrows"))
assert(M.add(pd,poly))
local pc=assert(C.new(pd))
assert(pc:beginEraser(90,60,opts) and pc:finishEraser() and #pd.items==0)
assert(pc:undoOnce() and #paint(pd).wings==4)
assert(#assert(S.erase({poly},{p(90,60)},1))==0)
local plain=M.clone(poly);plain.style.arrow=nil
assert(#assert(S.erase({plain},{p(90,60)},1))==2)
print("P4 GUIDE ROUTES PASS")
