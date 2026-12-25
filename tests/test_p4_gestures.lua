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
for _,tool in ipairs({"rect","square","circle","ellipse","line","arrow","triangle","regular"}) do
    local s,c=state(tool);s.sides=7
    assert(G.down(s,100,100));G.move(s,90,80);local old=ui.lines;G.draw(s)
    assert(ui.lines>old and #c.doc.items==0,tool)
    G.up(s,70,60);local v=c:selected();assert(v and s.n==1 and M.validate(c.doc),tool)
    if tool=="square" then assert(v.x1==60 and v.y1==60)
    elseif tool=="regular" then assert(#v.points==7)
    elseif tool=="triangle" then assert(#v.points==3)
    elseif tool=="circle" then assert(v.r==50) end
    click(s,25,25);assert(s.n==1)
    G.down(s,50,50);G.move(s,70,60,true);G.up(s,80,80);assert(s.n==1 and not G.pending(s))
end
for _,tool in ipairs({"text","note"}) do
    local s,c=state(tool);click(s,20,30);assert(s.draft.kind==tool and s.draft.x==20 and s.draft.y==30 and s.n==0)
end
local s,c=state("polygon")
click(s,20,20);click(s,60,60);assert(G.pending(s) and not G.finish(s));G.draw(s)
click(s,20,60);click(s,60,20);assert(not G.finish(s) and G.back(s));assert(G.finish(s) and s.n==1)
s.tool="polyline";click(s,100,100);click(s,150,100);assert(G.finish(s));s.tool="select"
G.draw(s);assert(ui.marks>0);drag(s,125,100,125,140);assert(#c:selected().points==3)
drag(s,125,140,135,145);assert(c:selected().points[2].x==135)
G.draw(s);assert(G.back(s) and #c:selected().points==2 and not G.back(s))
click(s,100,100);assert(not G.back(s) and #c:selected().points==2)
s,c=state("rect");drag(s,20,20,100,100);s.tool="select"
click(s,22,22);assert(s.n==1);drag(s,20,20,30,35);assert(c:selected().x1==30)
G.down(s,60,60);G.move(s,80,90);G.draw(s);assert(c:selected().x1==50);G.cancel(s);assert(c:selected().x1==30)
drag(s,60,60,80,90);assert(c:selected().x1==50);assert(c:undoOnce() and c:selected().x1==30)
s,c=state("freehand");s.editBounds={x=10,y=10,w=300,h=200}
assert(not G.down(s,5,20) and not G.down(s,20,20,true) and not G.up(s,20,20))
G.down(s,20,20);G.move(s,30,20);G.move(s,40,20,true);G.move(s,50,20,true);G.move(s,60,20);G.draw(s);G.up(s,60.5,20)
assert(s.n==1 and #c.doc.items==2 and c.doc.items[2].points[2].x==60.5 and #c.undo==1)
assert(c:undoOnce() and #c.doc.items==0 and c:redoOnce());G.down(s,20,25);G.up(s,-1,20,true);assert(not G.active(s) and #c.doc.items==3)
G.down(s,30,30);api.zoom=8;assert(G.validate(s) and c.gesture and s.n==2);G.cancel(s)
G.down(s,30,30);api.offset=2;G.up(s,40,30);assert(s.n==3 and not G.pending(s));api.offset=0
G.down(s,30,30);c.doc.revision=c.doc.revision+1;assert(not G.validate(s) and not c.gesture)
assert(c:updateLayer("default",{locked=true}));assert(not G.down(s,50,50))
assert(c:updateLayer("default",{locked=false,visible=false}));assert(not G.down(s,50,50))
s,c=state("freehand");drag(s,20,100,200,100);s.tool="eraser"
G.down(s,100,60);G.move(s,100,100,true);G.up(s,100,140);assert(s.n==1 and #c.undo==1)
G.down(s,100,60);G.up(s,100,140);assert(s.n==2 and #c.doc.items==2 and c:undoOnce())
G.down(s,60,100);G.draw(s);assert(#c.doc.items==1);G.cancel(s);assert(s.n==2)
s.whole=true;ui.red=false;G.down(s,50,100);G.draw(s);assert(ui.red and #c.doc.items==1);G.up(s,50,100);assert(#c.doc.items==0)
api.iso=true;api.scale=2;s,c=state("line");drag(s,40,100,80,120)
local p=c:selected().points;assert(p[1].x==60 and p[1].y==40 and p[2].x==80 and p[2].y==40)
s.tool="select";drag(s,80,120,100,130);assert(c:selected().points[2].x==90)
G.down(s,100,130);api.iso=false;G.draw(s);assert(G.pending(s) and c.gesture)
G.up(s,100,130);assert(not G.pending(s) and not c.gesture and c:selected().points[2].x==90)
api.scale=.125
s,c=state("rect");drag(s,10,10,12,12);assert(#c.doc.items==0)
drag(s,10,10,100,100);s.tool="select"
drag(s,40,40,42,42);drag(s,10,10,11,11)
assert(s.n==1 and c:selected().x1==80 and #c.undo==1)
drag(s,40,40,43,40);assert(s.n==2 and c:selected().x1==104)
api.scale=1
local now=1000
function getTimestampMs() return now end
UIFont={Small="Small"}
function getTextManager()
    return {MeasureStringX=function(_,_,str) return #str*8 end,getFontHeight=function() return 14 end}
end
for _,kind in ipairs({"text","note"}) do
    s,c=state("select");s.edits=0
    function s:editSelectedText()
        assert(not G.active(self) and not c.gesture and c:selected().kind==kind)
        self.edits=self.edits+1
    end
    assert(c:create({kind=kind,x=30,y=40,text="Editable"}))
    drag(s,32,41,33,42);now=now+350;click(s,34,42)
    assert(s.edits==1 and s.n==0 and #c.undo==1 and c:selected().x==30)
    click(s,32,41);now=now+351;click(s,32,41);assert(s.edits==1)
    now=now+20;click(s,45,41);assert(s.edits==1)
    G.cancel(s);click(s,45,41);assert(s.edits==1)
    api.zoom=api.zoom+1;click(s,45,41);assert(s.edits==1)
    drag(s,45,41,55,41);click(s,55,41);assert(s.edits==1 and s.n==1)
    local clock=getTimestampMs;getTimestampMs=nil;click(s,55,41);click(s,55,41);assert(s.edits==1);getTimestampMs=clock
end
for _,kind in ipairs({"text","note"}) do
    s,c=state("select")
    api.iso=true;api.scale=2
    assert(c:create({kind=kind,x=55,y=15,text="A",style={color="#123456"}}))
    local pad=kind=="note" and 4 or 0
    local x,y=80+8+pad+3,70+16+pad+3
    G.draw(s)
    assert(G.down(s,x,y));G.move(s,x+8,y+16);G.draw(s)
    local v=c:selected()
    assert(v.style.fontSize==28 and v.x==55 and v.y==15 and v.style.color=="#123456")
    assert(G.cancel(s) and not c.gesture and not c:selected().style.fontSize and #c.undo==1)
    G.draw(s);drag(s,x,y,x-20,y-30)
    assert(c:selected().style.fontSize==4 and M.validate(c.doc) and s.n==1)
    assert(c:undoOnce());G.draw(s)
    drag(s,x,y,396,297)
    v=c:selected()
    assert(v.style.fontSize==256 and v.x==55 and v.y==15 and M.validate(c.doc) and s.n==2)
    assert(c:undoOnce() and not c:selected().style.fontSize)
    assert(c:updateSelected({style={fontSize=28}}));G.draw(s)
    drag(s,x+8,y+16,x,y)
    assert(c:selected().style.fontSize==14 and c:selected().x==55 and c:selected().y==15)
    api.iso=false;api.scale=1
end
s,c=state("select")
assert(c:create({kind="text",x=40,y=40,text="Editable"}))
assert(c:create({kind="line",points={{x=30,y=90},{x=130,y=90}}}))
assert(c:create({kind="rect",x1=10,y1=10,x2=150,y2=150}))
function s:editSelectedText() self.edited=c:selected().kind end
click(s,55,45);now=now+150;click(s,55,45)
assert(s.edited=="text" and s.n==0,"double-click through empty interior")
drag(s,70,90,70,100)
assert(c:selected().kind=="line" and c:selected().points[1].y==100 and s.n==1)
drag(s,75,125,85,125)
assert(c:selected().kind=="rect" and c:selected().x1==20 and s.n==2,"empty interior still draggable")
local function barrier(_,x,y,u,v) return math.min(x,u)<100 and math.max(x,u)>100 end
s,c=state("freehand");s.segmentBlocked=barrier
drag(s,20,30,180,30);assert(#c.doc.items==2 and #c.undo==1)
assert(#c.doc.items[1].points==1 and #c.doc.items[2].points==1)
s,c=state("freehand");drag(s,100,10,100,150)
s.tool="eraser";s.segmentBlocked=barrier
drag(s,20,50,180,50);assert(s.n==1 and #c.doc.items==1)
G.down(s,100,50);api.offset=10;G.up(s,100,90);assert(s.n==2 and not c.gesture and c:undoOnce());api.offset=0
s,c=state("polyline");click(s,15,15);click(s,30,30)
s.segmentBlocked=barrier;G.move(s,150,30);assert(s.pen.paused);s.segmentBlocked=nil
G.down(s,40,40);G.move(s,60,60,true);G.move(s,100,100);G.up(s,110,110)
assert(#s.pen.points==2 and s.pen.paused and not G.active(s))
local before=ui.lines;G.draw(s);assert(ui.lines==before+1)
click(s,120,120);assert(#s.pen.points==3 and not s.pen.paused)
api.scale=1.25;api.zoom=9;G.draw(s)
assert(s.pen and s.pen.frame[1]==9 and #s.pen.points==3 and not s.error)
api.offset=10;api.iso=true;click(s,110,100)
assert(G.finish(s) and not G.pending(s) and #c.undo==1)
local vertices=c:selected().points
assert(vertices[1].x==15 and vertices[1].y==15 and vertices[3].x==120 and vertices[3].y==120)
assert(vertices[4].x==120 and vertices[4].y==40)
api.scale=1;api.offset=0;api.iso=false
s,c=state("polygon");click(s,20,20);click(s,60,20);click(s,60,60)
api.offset=5;assert(G.finish(s) and c:selected().points[1].x==20)
s,c=state("polyline");click(s,20,20);assert(G.down(s,30,30))
api.offset=10;G.draw(s);assert(G.active(s) and not s.error and #c.doc.items==0)
assert(#s.pen.points==1 and s.pen.points[1].x==15 and not s.pen.lastClick)
assert(G.up(s,30,30) and #s.pen.points==2 and s.pen.points[2].x==25)
api.scale=0;G.draw(s);assert(not G.validate(s) and #s.pen.points==2 and not s.error)
api.scale=1
click(s,20,20);c.doc.revision=c.doc.revision+1;api.offset=0
assert(not G.validate(s) and not G.pending(s) and s.error=="stale gesture")
for _,kind in ipairs({"polygon","polyline"}) do
    s,c=state(kind)
    click(s,10,10);click(s,60,10);click(s,10,10)
    local draft=s.pen
    assert(not G.finish(s,kind=="polyline") and s.pen==draft and #draft.points==3 and #c.undo==0)
    assert(G.back(s));click(s,60,60);click(s,10,10)
    assert(G.finish(s,kind=="polyline") and not s.pen and #c.undo==1)
    assert(c:selected().kind=="polygon" and #c:selected().points==3 and M.validate(c.doc))
end
s,c=state("polyline")
click(s,10,10);click(s,60,60);click(s,10,60);click(s,60,10)
assert(not G.finish(s,true) and #s.pen.points==4 and #c.doc.items==0)
assert(G.finish(s) and c:selected().kind=="polyline" and #c:selected().points==4)
do
    local cursor=state("eraser")
    local lines=ui.lines
    G.move(cursor,100.25,90.5)
    G.draw(cursor)
    assert(ui.lines==lines+48,"legacy cursor uses drawLine")
    local quads={}
    function ui:drawPolygon(_,a,b,x,y,u,v,e,f,r,g,blue,alpha)
        assert(r==1 and alpha==1 and g==(cursor.whole and .25 or 1) and blue==(cursor.whole and .15 or 1))
        for _,px in ipairs({a,x,u,e}) do assert(px>=0 and px<=self.width) end
        for _,py in ipairs({b,y,v,f}) do assert(py>=0 and py<=self.height) end
        quads[#quads+1]={a,b,x,y,u,v,e,f}
    end
    for _,whole in ipairs({false,true}) do
        cursor.whole=whole
        quads={}
        G.draw(cursor)
        assert(#quads==48 and ui.lines==lines+48,"prefer float polygons")
        local half=whole and 1 or .5
        assert(quads[1][1]==100.25+cursor.radius-half and quads[1][7]==100.25+cursor.radius+half)
        for i,q in ipairs(quads) do
            local nextQuad=quads[i%48+1]
            assert(q[3]==nextQuad[1] and q[4]==nextQuad[2] and q[5]==nextQuad[7] and q[6]==nextQuad[8],"open cursor seam")
        end
    end
    quads={}
    G.move(cursor,1,1);G.draw(cursor)
    assert(#quads>0 and #quads<48,"only visible arc at map corner")
    ui.drawPolygon=nil
end
do
    local R=require("CML_CanvasRenderer")
    local draw,hit,overview,rect=R.draw,R.hitTest,R.isOverview,ui.drawRect
    local dx,dy,hx,hy=53,-12
    local function shifted(u)
        u._cmlCanvasCache.shiftX,u._cmlCanvasCache.shiftY=dx,dy
    end
    function R.draw(u,doc,opts)
        local n=draw(u,doc,opts);shifted(u);return n
    end
    function R.hitTest(u,doc,x,y,margin)
        local v=hit(u,doc,x-dx,y-dy,margin);shifted(u);return v
    end
    function ui:drawRect(x,y,w,h)
        if w==6 and h==6 then hx,hy=x+3,y+3 end
    end
    for _,kind in ipairs({"text","note"}) do
        local st,ctrl=state("select")
        assert(ctrl:create({kind=kind,x=40,y=40,text="A"}))
        dx,dy,hx,hy=53,-12,nil,nil
        G.draw(st)
        local r=ui._cmlCanvasCache.objects[ctrl:selected()]
        assert(hx==r.x2+3+dx and hy==r.y2+3+dy,"marker follows retained text bounds")
        dx,dy=71,16 -- hit test refreshes the shift before the next frame
        assert(G.down(st,r.x2+3+dx,r.y2+3+dy) and st.drag.handle.fontSize,"shifted text handle hit")
        G.cancel(st)
        dx,dy,hx,hy=ui.width,0,nil,nil
        G.draw(st);assert(not hx and not hy,"shifted handle outside viewport")
    end
    R.draw,R.hitTest,ui.drawRect=draw,hit,rect
    local dense
    function R.isOverview(u,doc) return u==ui and doc==dense end
    for _,tool in ipairs({"select","eraser","freehand","rect","polyline"}) do
        local st,ctrl=state(tool)
        dense=ctrl.doc
        assert(not G.down(st,50,50) and st.error=="dense overview" and not G.pending(st) and not ctrl.gesture)
    end
    local st,ctrl=state("freehand")
    drag(st,20,100,200,100)
    st.tool="eraser"
    assert(G.down(st,100,100))
    dense=ctrl:erasePreview()
    assert(dense~=ctrl.doc and #dense.items==2)
    local draws=0
    function R.draw(u,doc,opts)
        draws=draws+1;assert(doc==dense and opts.synchronous==G.active(st));return 17
    end
    local lines,marks=ui.lines,ui.marks
    assert(G.draw(st)==17 and st.error=="dense overview" and not G.pending(st) and not ctrl.gesture)
    assert(#ctrl.doc.items==1 and #ctrl.undo==1 and ui.lines==lines,"overview cancels erase without cursor or commit")
    st.tool="select";dense=ctrl.doc
    assert(G.draw(st)==17 and ui.marks==marks,"overview hides handles")
    st.tool="polyline";dense=nil;click(st,40,40);dense=ctrl.doc
    assert(G.draw(st)==17 and st.pen.paused and draws==3 and ui.marks==marks,"overview suppresses pen preview")
    assert(not G.down(st,50,50) and not G.up(st,50,50) and #st.pen.points==1 and not G.active(st))
    assert(G.draw(st)==17 and #st.pen.points==1 and ui.marks==marks)
    dense=nil;click(st,70,70);click(st,90,40)
    dense=ctrl.doc
    assert(not G.finish(st) and st.pen.paused and not st.cursor)
    assert(not G.finish(st,true) and G.back(st) and #st.pen.points==2 and #ctrl.undo==1,
        "only uncommitted pen anchors may be removed during an overview")
    dense=nil
    assert(G.finish(st) and #ctrl:selected().points==2 and ctrl:selected().points[1].x==40)
    st.tool="rect";assert(G.down(st,10,10));dense=ctrl.doc
    assert(G.up(st,90,90) and not G.active(st) and #ctrl.undo==2,"overview before release prevents commit")
    dense=nil;st,ctrl=state("polyline")
    click(st,40,40);click(st,80,40);click(st,80,80);assert(G.finish(st))
    st.tool="select";click(st,80,40);assert(st.vertex)
    dense=ctrl.doc
    assert(not G.back(st) and #ctrl:selected().points==3 and #ctrl.undo==1)
    dense=nil;st.tool="rect"
    for i=2,1001 do ctrl.doc.items[i]=ctrl.doc.items[1] end
    assert(G.down(st,10,10))
    function R.draw(u,doc,opts)
        assert(doc==ctrl.doc and opts.synchronous==true,"live drags must not slice large documents")
        return 1001
    end
    assert(G.draw(st)==1001 and G.active(st));G.cancel(st)
    R.draw,R.isOverview=draw,overview
end
do
    local st,ctrl=state("rect")
    api.iso,api.scale,api.zoom,api.offset=false,1,8,0
    drag(st,30,40,50,60);drag(st,90,40,110,60);drag(st,160,40,180,60)
    local first,second,third=ctrl.doc.items[1].id,ctrl.doc.items[2].id,ctrl.doc.items[3].id
    local rev,n=ctrl.doc.revision,#ctrl.undo
    st.tool="marquee"
    assert(G.down(st,135,80));G.move(st,15,25);G.draw(st)
    assert(ctrl:selectionCount()==1 and ctrl:isSelected(third))
    G.up(st,15,25)
    assert(st.tool=="select" and ctrl:selectionCount()==2 and ctrl:isSelected(first) and ctrl:isSelected(second))
    assert(ctrl.doc.revision==rev and #ctrl.undo==n and st.n==3)
    drag(st,30,40,35,49)
    assert(ctrl.doc.items[1].x1==35 and ctrl.doc.items[2].x1==95 and ctrl.doc.items[3].x1==160)
    assert(st.n==4 and #ctrl.undo==n+1 and ctrl:undoOnce() and ctrl:selectionCount()==2)
    assert(ctrl.doc.items[1].x1==30 and ctrl.doc.items[2].x1==90)
    assert(G.down(st,40,50));G.move(st,58,70);G.cancel(st)
    assert(ctrl.doc.items[1].x1==30 and ctrl.doc.items[2].x1==90 and ctrl:selectionCount()==2)
    st.multi=true;click(st,170,50);assert(ctrl:selectionCount()==3)
    click(st,40,50);assert(ctrl:selectionCount()==2 and not ctrl:isSelected(first))
    drag(st,170,50,200,55);assert(ctrl:selectionCount()==2 and not ctrl.gesture and st.n==4)
    st.tool="marquee";drag(st,20,30,115,65)
    assert(ctrl:selectionCount()==3 and st.tool=="select")
    st.multi=false;st.tool="marquee"
    G.down(st,20,30);G.move(st,60,70,true);G.up(st,60,70)
    assert(ctrl:selectionCount()==3 and not G.pending(st))
    G.down(st,20,30);api.offset=1;G.up(st,60,70);api.offset=0
    assert(ctrl:selectionCount()==1 and ctrl:isSelected(first) and st.tool=="select" and not st.error)
    st.tool="marquee";G.down(st,20,30);G.cancel(st);assert(ctrl:selectionCount()==1)
    drag(st,30,40,50,60);assert(ctrl:selectionCount()==0,"stroke must fit entirely")
    st.tool="marquee";api.iso=true;api.offset=100
    drag(st,60,25,115,60);assert(ctrl:selectionCount()==1 and ctrl:isSelected(first),"iso screen bounds")
    api.iso=false;api.offset=0;st.tool="select"
    function isShiftKeyDown() return true end
    click(st,100,50);isShiftKeyDown=nil
    assert(ctrl:selectionCount()==2 and st.n==4)
    click(st,250,250);assert(ctrl:selectionCount()==0)
    assert(ctrl:addLayer("hidden","Hidden") and ctrl:updateLayer("hidden",{locked=true}))
    st.tool="marquee";drag(st,20,30,65,80)
    assert(ctrl:isSelected(first) and ctrl.activeLayerId=="default","locked active layer must not block other layers")
end
do
    local st,ctrl=state("rect")
    api.iso,api.scale,api.zoom,api.offset=false,1,8,0
    drag(st,20,30,60,70);drag(st,100,30,140,70)
    local a,b=ctrl.doc.items[1].id,ctrl.doc.items[2].id
    assert(ctrl:setSelection({a,b}) and ctrl:groupSelected() and ctrl:clearSelection())
    st.tool="select";click(st,40,50)
    assert(ctrl:selectionCount()==2 and ctrl:isSelected(b))
    st.tool="marquee";drag(st,10,20,80,90)
    assert(ctrl:selectionCount()==0,"marquee cannot select a partial group")
    st.tool="marquee";drag(st,10,20,160,90)
    assert(ctrl:selectionCount()==2)
    assert(ctrl:setItemsLocked({b},true));st.tool="select"
    assert(not G.down(st,40,50) and not ctrl.gesture and not G.pending(st))
    assert(ctrl:setItemsLocked({b},false));assert(ctrl:setSelection({b}) and ctrl:updateSelected({style={maxZoom=5}}))
    assert(ctrl:clearSelection() and not G.down(st,40,50) and not ctrl.gesture and not G.pending(st))
    assert(st.error=="hidden group member")
    st,ctrl=state("rect")
    drag(st,20,30,70,80);drag(st,30,40,80,90);drag(st,10,20,60,70)
    local front,mid,back=ctrl.doc.items[3].id,ctrl.doc.items[2].id,ctrl.doc.items[1].id
    st.tool="select";click(st,45,54);assert(ctrl.selectedId==front)
    assert(G.cycle(st) and ctrl.selectedId==mid and G.cycle(st) and ctrl.selectedId==back)
    assert(G.cycle(st) and ctrl.selectedId==front and st.n==3 and #ctrl.undo==3)
    api.offset=4;assert(not G.cycle(st) and ctrl.selectedId==front)
    api.offset=0;assert(ctrl:setItemsLocked({mid},true) and not G.cycle(st))
    click(st,45,54);assert(G.cycle(st) and ctrl.selectedId==back)
end
do
    local st,ctrl=state("line")
    api.iso,api.scale,api.zoom,api.offset=false,1,8,0
    st.grid,st.snap,st.gridStep=true,true,10
    drag(st,23,34,57,86)
    local ps=ctrl:selected().points
    assert(ps[1].x==20 and ps[1].y==30 and ps[2].x==60 and ps[2].y==90)
    st.tool="select";drag(st,58,91,73,107)
    ps=ctrl:selected().points
    assert(ps[2].x==80 and ps[2].y==110,"snap endpoint, not the pointer")
    st.tool="note";click(st,77,32);assert(st.draft.x==80 and st.draft.y==30)
    st.tool="polyline";click(st,71,91);click(st,73,88);click(st,96,127)
    assert(G.finish(st) and #ctrl:selected().points==2 and ctrl:selected().points[2].y==130)
    st.tool="select";drag(st,85,110,76,112)
    assert(ctrl:selected().points[2].x==80 and ctrl:selected().points[2].y==110)
    st.tool="freehand";drag(st,12,13,117,13)
    assert(ctrl:selected().points[1].x==12 and ctrl:selected().points[2].y==13)
    st.tool="eraser";drag(st,44,2,44,25)
    assert(#ctrl.doc.items==4 and ctrl.doc.items[3].points[2].x==39)
    st,ctrl=state("rect")
    drag(st,21,23,64,65);drag(st,83,46,123,86)
    local a,b=ctrl.doc.items[1].id,ctrl.doc.items[2].id
    assert(ctrl:setSelection({a,b}))
    st.tool="select";st.snap=true;st.gridStep=10
    click(st,46,39);assert(ctrl.doc.items[1].x1==21 and st.n==2)
    drag(st,46,39,53,44)
    assert(ctrl.doc.items[1].x1==30 and ctrl.doc.items[1].y1==30 and ctrl.doc.items[2].x1==92)
    assert(ctrl:undoOnce() and ctrl.doc.items[1].x1==21)
    assert(ctrl:groupSelected() and ctrl:setSelection({a}))
    drag(st,46,39,53,44);assert(ctrl:selectionCount()==2 and ctrl.doc.items[2].x1==92)
    api.iso,api.offset=true,200
    st.tool="line";drag(st,211,56,257,102)
    ps=ctrl:selected().points
    assert(ps[1].x==60 and ps[1].y==50 and ps[2].x==130 and ps[2].y==70)
    api.iso,api.offset=false,0
end
do
    local st,ctrl=state("rect")
    api.iso,api.scale,api.zoom,api.offset=false,1,8,0
    drag(st,20,40,80,100);drag(st,30,50,95,110);drag(st,150,50,230,110)
    local lower,top,far=ctrl.doc.items[1].id,ctrl.doc.items[2].id,ctrl.doc.items[3].id
    assert(ctrl:setSelection({top,far}) and ctrl:groupSelected() and ctrl:setItemsLocked({far},true))
    st.tool="select";click(st,54,69)
    assert(ctrl.selectedId==lower and not G.cycle(st),"locked group cannot obscure editable item")
    st.multi=true;click(st,54,69);assert(ctrl:selectionCount()==0);st.multi=false
    assert(ctrl:setItemsLocked({far},false) and ctrl:setSelection({far}))
    assert(ctrl:updateSelected({style={minZoom=7}}) and ctrl:clearSelection())
    click(st,54,69);assert(ctrl:selectionCount()==2)
    api.zoom=5
    assert(not G.down(st,55,70) and not ctrl.gesture and st.error=="hidden selection")
    assert(ctrl:clearSelection());click(st,54,69)
    assert(ctrl.selectedId==lower and not G.cycle(st) and ctrl.doc.items[3].x1==150)
    api.zoom=8
end
do
    local Theme=require("CML_Theme")
    local previous=Theme.getCanvasPalette
    local palette={ink={r=.1,g=.2,b=.3,a=.9},fill={r=.7,g=.8,b=.9,a=.2}}
    local reads=0
    Theme.getCanvasPalette=function() reads=reads+1;return palette end
    local st,ctrl=state("rect")
    assert(G.down(st,10,10))
    palette.ink.r=.4;palette.fill.a=.3
    assert(G.up(st,40,40))
    local old=ctrl:selected().style
    assert(old.color.r==.1 and old.fill.a==.2 and old.width==2)
    assert(ctrl:duplicate(50,50) and ctrl:selected().style.color.r==.1 and reads==1)
    drag(st,50,50,80,80)
    assert(ctrl:selected().style.color.r==.4 and ctrl:selected().style.fill.a==.3)
    assert(ctrl.doc.items[1].style.color.r==.1 and M.validate(ctrl.doc))
    st.style={stroke="#AABBCC",fill="#112233",width=4}
    drag(st,10,80,90,100)
    local v=ctrl:selected().style
    assert(v.stroke=="#AABBCC" and not v.color and v.fill=="#112233" and v.width==4)
    st.style={alpha=0,fillAlpha=0}
    drag(st,10,80,90,100)
    assert(ctrl:selected().style.color.a==0 and ctrl:selected().style.fill.a==0)
    assert(not st.style.color and not st.style.fill and palette.ink.a==.9 and palette.fill.a==.3)
    for _,tool in ipairs({"line","arrow","freehand"}) do
        st,ctrl=state(tool);drag(st,20,30,80,90)
        assert(ctrl:selected().style.color.r==.4 and not ctrl:selected().style.fill)
    end
    st,ctrl=state("polygon")
    local prior=reads
    click(st,20,20);palette.ink.r=.8;click(st,60,20);click(st,20,60)
    assert(G.finish(st) and reads==prior+1 and ctrl:selected().style.color.r==.4)
    assert(ctrl:selected().style.fill.a==.3)
    st,ctrl=state("note");click(st,40,40)
    assert(st.draft.style.background.a==.3 and st.draft.style.ink.r==.8)
    st.style={background="#112233",ink="#445566",stroke=2};click(st,40,40)
    assert(st.draft.style.background=="#112233" and st.draft.style.ink=="#445566")
    st,ctrl=state("text");st.style={stroke=2};click(st,40,40)
    assert(st.draft.style.ink.r==.8 and not st.draft.style.background and st.draft.style.stroke==2)
    st,ctrl=state("line");st.style={r=0,g=.5,b=0};drag(st,10,30,80,70)
    assert(not ctrl:selected().style.color and ctrl:selected().style.r==0)
    prior=reads;st.tool="select";click(st,210,210)
    assert(reads==prior)
    palette=nil
    st,ctrl=state("rect");drag(st,10,10,40,40)
    assert(not ctrl:selected().style.color and not ctrl:selected().style.fill)
    Theme.getCanvasPalette=previous
end
do
    api.iso,api.scale,api.zoom,api.offset=false,1,8,0
    for _,kind in ipairs({"line","arrow","polyline","freehand"}) do
        local st,ctrl=state("select")
        assert(ctrl:create({kind=kind,points={{x=40,y=40},{x=150,y=150}}}))
        function st:editSelectedText() error("box must not open properties") end
        click(st,65,110);click(st,65,110)
        assert(not st.pick and #ctrl.undo==1)
        drag(st,65,110,66,111);assert(#ctrl.undo==1)
        drag(st,65,110,75,120);assert(ctrl:selected().points[1].x==50 and #ctrl.undo==2)
        function isAltKeyDown() return true end
        drag(st,65,110,75,120);isAltKeyDown=nil
        assert(#ctrl.doc.items==2 and ctrl:selected().points[1].x==60)
    end
    local st,ctrl=state("select")
    assert(ctrl:create({kind="line",points={{x=40,y=40},{x=150,y=40}}}))
    local id=ctrl.selectedId
    function ui:drawRectBorder(x,y,w,h) self.border={x,y,w,h} end
    G.draw(st);assert(ui.border[2]==28 and ui.border[4]==24)
    drag(st,100,51,110,61);assert(ctrl:selected().points[1].y==50)
    click(st,100,63);assert(not ctrl:selected())
    assert(ctrl:create({kind="line",points={{x=50,y=50},{x=80,y=110}}}))
    local other=ctrl.selectedId
    assert(ctrl:setSelection({id}));drag(st,50,50,45,45)
    assert(ctrl.selectedId==id and ctrl:selected().points[1].x==45)
    click(st,55,60);assert(ctrl.selectedId==other)
    local ids={}
    st,ctrl=state("select")
    for i=1,129 do
        local y=i<65 and 40 or 200
        assert(M.add(ctrl.doc,{kind="line",points={{x=20,y=y},{x=160,y=y}}}))
        ids[i]=ctrl.doc.items[i].id
    end
    assert(ctrl:setSelection(ids));G.draw(st)
    drag(st,110,100,120,110)
    assert(ctrl:selectionCount()==129 and ctrl.doc.items[1].points[1].x==30)
    assert(ctrl.doc.items[129].points[1].y==210 and #ctrl.undo==1)
    ui.drawRectBorder=nil
end
print("p4_gestures OK")
