if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
-- Exercise a smooth B42 zoom with constant target zoom. Geometry must be
-- projected once, while authored pixel styles track the displayed scale.
UIFont={Small="Small"}
local probes=0
local tm={getFontHeight=function() return 10 end,MeasureStringX=function(_,_,s) probes=probes+1;return #s*5 end}
function getTextManager() return tm end
function getText(k) return k end
local R=require("CML_CanvasRenderer")
local M=require("CML_CanvasModel")
local G=require("CML_CanvasGestures")
local C=require("CML_CanvasController")
local Scale=require("CML_CanvasScale")
local Theme=require("CML_Theme")
local Export=require("CML_CanvasExport")
local Share=require("CML_CanvasShare")
local function noop() end
local function near(a,b) assert(math.abs(a-b)<.00001,tostring(a).." != "..tostring(b)) end
local api={scale=2,dx=0,reads=0}
function api:getZoomF() return 15 end
function api:getWorldScale() self.reads=self.reads+1;return self.scale end
function api:worldToUIX(x,y) return self.dx+self.scale*(self.iso and (x-y)*.70710678 or x) end
function api:worldToUIY(x,y) return self.scale*(self.iso and (x+y)*.35355339 or y) end
function api:uiToWorldX(x,y) return (self.iso and (x-self.dx+2*y)*.70710678 or x-self.dx)/self.scale end
function api:uiToWorldY(x,y) return (self.iso and (2*y-x+self.dx)*.70710678 or y)/self.scale end
local ui={mapAPI=api,width=800,height=600,setStencilRect=noop,clearStencilRect=noop,drawRectBorder=noop}
local labels,quads,rects
function ui:drawPolygon(_,a,b,c,d,e,f,g,h) quads[#quads+1]={a,b,c,d,e,f,g,h} end
function ui:drawTextZoomed(s,x,y,z) labels[#labels+1]={s,x,y,z} end
function ui:drawRect(x,y,w,h) rects[#rects+1]={x,y,w,h} end
local function draw(doc)
    labels,quads,rects={},{},{}
    local reads=api.reads
    local n=R.draw(ui,doc)
    assert(api.reads==reads+1,"one camera scale read per frame")
    return n,ui._cmlCanvasCache
end
local function paint(v)
    local doc={items={v}}
    assert(draw(doc)==1)
    return ui._cmlCanvasCache.objects[v],doc
end
local function state(tool)
    local c=assert(C.new(M.new("scale")))
    local s={tool=tool,controller=c,ui=ui,changed=noop,fail=function(_,why) error(why) end}
    function s:openText(v) self.draft=v end
    return s,c
end
local function drag(s,x,y,a,b)
    assert(G.down(s,x,y) and G.up(s,a,b))
end
local function click(s,x,y) drag(s,x,y,x,y) end
local palette=Theme.getCanvasPalette
Theme.getCanvasPalette=function() return nil end
for _,tool in ipairs({"text","note","rect","square","circle","ellipse","line","arrow","regular","triangle","freehand","polyline","polygon"}) do
    api.scale=2
    local s,c=state(tool)
    if tool=="text" or tool=="note" then
        click(s,50,60)
        assert(s.draft.style.fontSize==10)
        s.draft.text="A";assert(c:create(s.draft))
    elseif tool=="polyline" or tool=="polygon" then
        click(s,40,40);api.scale=4
        click(s,140,80);click(s,140,140);assert(G.finish(s))
    else drag(s,80,80,125,130) end
    local v=c:selected()
    assert(v.style.referenceScale==2 and M.validate(c.doc),tool)
    api.scale=4
    local r=paint(v)
    near(r.ratio,2);near(r.width,4)
    if v.points then near(r.points[1].x,v.points[1].x*4)
    elseif v.kind=="rect" then near(r.points[1].x,v.x1*4)
    elseif v.cx then near(r.x2,(v.cx+(v.r or v.rx))*4+2)
    else near(labels[1][4],2) end
    local old=assert(M.encode(c.doc))
    assert(c:duplicate(1,1) and c:selected().style.referenceScale==2)
    assert(c:undoOnce() and c:redoOnce() and c:selected().style.referenceScale==2)
    assert(M.decode(old).items[1].style.referenceScale==2)
end
Theme.getCanvasPalette=palette
api.scale=2
local note={kind="note",id="n",x=20,y=15,text="ABCDE\nF",style={referenceScale=2,fontSize=20,wrapWidth=30,
    align="right",padding=3,stroke=2,backgroundBorder="#112233"}}
local r,doc=paint(note)
assert(#r.text.lines==3 and #labels==27)
local measurements=probes
near(r.x1,37);near(r.x2,73);near(r.y1,27);near(r.y2,105)
near(labels[27][2],60);near(labels[27][3],78);near(labels[27][4],2)
api.scale=4
assert(draw(doc)==1 and probes==measurements,"zoom does not rewrap")
near(r.x1,74);near(r.x2,146);near(r.y1,54);near(r.y2,210)
near(labels[27][2],120);near(labels[27][3],156);near(labels[27][4],4)
near(labels[1][2],76);near(rects[1][1],74);near(rects[1][3],72);near(rects[2][4],2)
assert(R.hitTest(ui,doc,145,209,0)==note and not R.hitTest(ui,doc,147,209,0))
assert(#R.containedIds(ui,doc,75,54,146,210)==0 and R.containedIds(ui,doc,74,54,146,210)[1]=="n")
api.dx=10;draw(doc);near(labels[27][2],130);assert(R.hitTest(ui,doc,155,209,0)==note)
api.dx=0;api.iso=true;draw(doc);near(labels[27][4],4)
api.iso=false
local copy=M.clone(note)
copy.style.fixedSize=true
r=paint(copy)
near(labels[27][4],2);near(r.x2-r.x1,36)
local legacy={id="legacy",kind="text",x=5,y=6,text="Old"}
local legacyDoc=M.new("legacy");legacyDoc.items[1]=legacy
local raw=assert(M.encode(legacyDoc))
api.scale=1;draw(legacyDoc);near(labels[1][4],1)
api.scale=2.5;R.invalidate(ui);draw(legacyDoc);near(labels[1][4],2.5)
assert(raw==M.encode(legacyDoc) and not legacy.style)
local other=M.decode(raw);draw(other);near(labels[1][4],2.5)
local getter=api.getWorldScale
for _,bad in ipairs({-1,0,0/0,math.huge,"2",false}) do
    api.getWorldScale=function(self) self.reads=self.reads+1;return bad end
    assert(not Scale.current(ui));draw(other);near(labels[1][4],1)
    local invalid=M.clone(note);invalid.style.referenceScale=bad
    assert(not M.validateItem(invalid))
end
api.getWorldScale=function(self) self.reads=self.reads+1;error("no scale") end
assert(not Scale.current(ui));draw(other);near(labels[1][4],1)
api.getWorldScale=getter
draw(other);near(labels[1][4],2.5)
local bad=M.clone(copy);bad.style.fixedSize=1;assert(not M.validateItem(bad))
bad=M.clone(copy);bad.style.referenceScale=1e-12;assert(not M.validateItem(bad))
assert(Scale.factor({referenceScale=Scale.MIN},Scale.MAX)<=65536)
local board=M.new("portable");assert(M.add(board,note));copy.id="fixed";assert(M.add(board,copy))
local wire,report=assert(Export.makeDocument(board,nil,{fullMap=true}))
local shared=assert(Share.decode(assert(Share.encode(wire,report.source))))
local imported=assert(Share.copyInto(M.new("imported"),shared))
assert(imported.items[1].style.referenceScale==2 and imported.items[2].style.fixedSize)
api.scale=4
for _,dash in ipairs({"dashed","dotted",{6,3}}) do
    local path={id="dash",kind="line",style={width=3,referenceScale=2,dash=dash,dashPhase=.25},points={{x=10,y=20},{x=60,y=20}}}
    local line=paint(path)
    near(line.width,6);near(quads[1][1],40)
    near(quads[1][3],40+2*((dash=="dashed" and 8 or dash=="dotted" and 1 or 6)-.25))
    assert(R.hitTest(ui,ui._cmlCanvasCache.doc,80,83,0)==path)
end
local arrow={kind="arrow",style={width=2,referenceScale=2},points={{x=10,y=20},{x=60,y=20}}}
local span=paint(arrow)
near(span.wings[1].x,240-22)
local diag={kind="line",style={width=10,referenceScale=1},points={{x=-20,y=10},{x=20,y=50}}}
paint(diag);assert(quads[1][1]<-20,"diagonal retains the outside half of a crossing")
local s,c=state("select")
assert(c:create({kind="text",x=20,y=20,text="AA",style={fontSize=10,referenceScale=2}}))
draw(c.doc)
drag(s,103,107,123,131)
near(c:selected().style.fontSize,20);near(c:selected().style.referenceScale,2)
assert(c:undoOnce() and c:selected().style.fontSize==10)
local pen={kind="freehand",style={referenceScale=1,width=10},points={{x=10,y=25},{x=60,y=25}}}
s,c=state("eraser");s.radius=1
assert(c:create(pen));click(s,120,118)
assert(#c.doc.items==2 and c.doc.items[1].style.referenceScale==1 and c:undoOnce())
click(s,120,122);assert(#c.doc.items==1)
s,c=state("eraser");s.radius=1
pen.points={{x=30,y=25}};assert(c:create(pen))
draw(c.doc);assert(R.hitTest(ui,c.doc,138,118,0)==c:selected(),"tap corner is visible")
click(s,138,118);assert(#c.doc.items==0 and c:undoOnce())
drag(s,92,118,148,118);assert(#c.doc.items==0 and c:undoOnce())
click(s,141,121);assert(#c.doc.items==1,"rounded eraser outside the corner")
api.scale=.001
local far={kind="line",style={width=2,referenceScale=2,dash="dashed"},points={{x=0,y=10},{x=800000,y=10}}}
paint(far);assert(#quads==1,"subpixel dash budget")
print("R6 canvas world scale, zoomed selection, sharing and erasure passed")
