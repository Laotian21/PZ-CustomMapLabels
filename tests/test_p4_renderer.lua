if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
local measures=0
function getTextManager()
    return {MeasureStringX=function(_,_,s) measures=measures+1 return #s*8 end,getFontHeight=function() return 12 end}
end
local R=require("CML_CanvasRenderer")
local S=require("CML_CanvasShapes")
local offset,iso,zoom=0,false,8
local api={}
function api:worldToUIX(x,y) return offset+(iso and x-y or x) end
function api:worldToUIY(x,y) return iso and (x+y)*.5 or y end
function api:getZoomF() return zoom end
local ui={mapAPI=api,width=200,height=150}
local fills,polys,lines,text,rect,border,depth,area=0,{}, {},0,0,0,0,0
function ui:setStencilRect(x,y,w,h) assert(w==200 and h==150) depth=depth+1 end
function ui:clearStencilRect() depth=depth-1 end
function ui:drawLine(tex,x,y,u,v,w,a,r,g,b)
    assert(x>=-.001 and u<=200.001 and y>=-.001 and v<=150.001,"clipping")
    lines[#lines+1]={x,y,u,v,w,a,r,g,b}
end
function ui:drawPolygon(tex,x,y,u,v,p,q,s,t,r,g,b,a)
    fills=fills+1
    polys[#polys+1]={x,y,u,v,p,q,s,t,r,g,b,a}
    if fills<=4 then area=area+math.abs((u-x)*(q-y)-(v-y)*(p-x))*.5 end
end
function ui:drawRect() rect=rect+1 end
function ui:drawRectBorder() border=border+1 end
function ui:drawTextZoomed(line,x,y,scale,r,g,b,a,font)
    assert(font=="Small" and scale==2 and g==.7,"text style")
    text=text+1
end
local l=S.lShape(10,10,40,40,10,10,{stroke="#FF0080",fill="#00CCFF",alpha=.5})
l.id="L"
local doc={items={l},layers={{id="default"},{id="hidden",visible=false},{id="locked",locked=true}}}
assert(R.draw(ui,doc,{selectedId="L"})==1 and depth==0 and border==1)
assert(fills==10 and #polys==10 and area==1300,"concave area")
assert(polys[5][9]==1 and polys[5][10]==0 and polys[5][11]>.5 and polys[5][12]==.5,"RGBA")
assert(R.hitTest(ui,doc,15,45,0)==l and not R.hitTest(ui,doc,30,45,0),"notch")
R.draw(ui,doc,{outlineOnly=true})
assert(fills==16,"outline only")
local bad={kind="polygon",points={{x=5,y=5},{x=45,y=45},{x=45,y=5},{x=5,y=45}},style={fill=true}}
doc.items={bad}
assert(R.draw(ui,doc)==1 and fills==20 and #lines==0,"invalid ring outline")
local note={kind="note",id="n",x=10,y=10,text="abcdef",style={fontSize=24,lineColors={{g=.7}},minZoom=4,maxZoom=9}}
doc.items={note,{kind="circle",cx=25,cy=20,r=10,layerId="locked"},{kind="rect",x1=0,y1=0,x2=99,y2=99,layerId="hidden"}}
assert(R.draw(ui,doc)==2 and text==1 and rect==1,"layers")
assert(R.hitTest(ui,doc,25,20)==note and R.hitTest(ui,doc,100,24)==note,"text bounds and lock")
local before=measures
R.draw(ui,doc)
offset=60
assert(not R.hitTest(ui,doc,25,20) and R.hitTest(ui,doc,150,20)==note and before==measures,"cache and pan")
zoom=10
assert(R.draw(ui,doc)==1 and not R.hitTest(ui,doc,150,20),"zoom")
iso=true
local x,y=R.project(ui,40,20)
assert(x==80 and y==30)
local circle={kind="circle",cx=40,cy=20,r=10}
doc.items={circle,S.ellipse(100,30,10,5),S.rectangle(90,50,110,70)}
assert(R.draw(ui,doc)==3 and R.hitTest(ui,doc,92,30,0)==circle and not R.hitTest(ui,doc,80,39,0),"isometric circle")
iso,offset=false,0
lines={};polys={}
doc.items={S.dashedLine(-3,10,15,10,5,3),S.doubleArrow(50,25,100,25),{kind="freehand",points={{x=50,y=50}},style={width=6}}}
assert(R.draw(ui,doc)==3 and #polys==8 and rect==3,"dashes, arrows and dot "..tostring(#polys).." "..tostring(rect))
assert(polys[1][1]==0 and polys[1][3]==2 and polys[2][1]==5,"phase across viewport")
local free={kind="freehand",points={{x=10,y=10},{x=50,y=100},{x=90,y=10}},style={smoothing=1}}
doc.items={free}
assert(R.hitTest(ui,doc,50,55,0)==free and free.points[2].y==100,"screen-only smoothing")
free.points[2].y=60
R.invalidate(ui)
assert(R.hitTest(ui,doc,50,35,0)==free,"draft invalidation")
local thin={kind="freehand",style={width=.1},points={{x=10,y=10},{x=20,y=10}}}
doc.items={thin,free};lines={};polys={}
assert(R.draw(ui,doc)==2)
assert(polys[1][1]==10 and polys[1][2]==10.25 and polys[1][3]==20 and polys[1][4]==10.25,
    "float stroke quad")
local first=ui._cmlCanvasCache.objects[thin]
local preview={items={thin},revision=doc.revision,previewSource=doc}
assert(R.draw(ui,preview)==1 and ui._cmlCanvasCache.objects[thin]==first)
assert(not ui._cmlCanvasCache.objects[free],"obsolete objects evicted")
offset=10;lines={};polys={}
assert(R.draw(ui,preview)==1 and polys[1][1]==20,"camera change")
offset=0;lines={};polys={}
assert(R.draw(ui,doc)==2 and polys[1][1]==10,"return from preview")
do
    local ring={items={S.circle(90.5,70.3,30,{width=4,alpha=.4})}}
    polys={}
    assert(R.draw(ui,ring)==1 and #polys==64)
    for i,p in ipairs(polys) do
        local next=polys[i%64+1]
        for j=1,2 do
            assert(math.abs(p[j+2]-next[j])<.000001 and math.abs(p[j+4]-next[j+6])<.000001,"solid ring seam")
        end
    end
    local saved=ui.drawPolygon
    ui.drawPolygon=nil;lines={}
    assert(R.draw(ui,ring)==1 and #lines==64 and lines[1][5]==4 and lines[1][6]==.4,"line fallback")
    ui.drawPolygon=saved
end
local label={kind="text",x=45,y=40,text="abc"}
local line={kind="line",points={{x=10,y=70},{x=130,y=70}}}
local box={kind="rect",x1=20,y1=20,x2=120,y2=120,layerId="front"}
local disk={kind="circle",cx=70,cy=70,r=45,layerId="front",style={fill={r=1,g=0,b=0,a=0}}}
local overlap={layers={{id="default"},{id="front"},{id="locked",locked=true}},items={box,disk,label,line}}
assert(R.hitTest(ui,overlap,50,45)==label and R.hitTest(ui,overlap,60,70)==line,"paint behind hollow layers")
assert(R.hitTest(ui,overlap,70,90)==disk and R.hitTest(ui,overlap,30,30)==box,"frontmost empty interior")
assert(R.hitTest(ui,overlap,115,70)==disk and R.hitTest(ui,overlap,20,70,0)==box,"outline above line")
box.style={fill="#AACCEE"};R.invalidate(ui)
assert(R.hitTest(ui,overlap,50,45)==box and R.hitTest(ui,overlap,60,70)==box,"fill above text and line")
box.layerId="locked";disk.layerId="locked";R.invalidate(ui)
assert(R.hitTest(ui,overlap,60,70)==line and not R.hitTest(ui,overlap,70,90),"locked fill and fallback ignored")
local invisible={kind="freehand",points=line.points,style={color={r=1,g=0,b=0,a=0},width=12}}
local stacked={items={line,invisible}}
lines={};polys={}
assert(R.draw(ui,stacked)==1 and #polys==1 and R.hitTest(ui,stacked,60,70)==line)
assert(not R.hitTest(ui,stacked,60,75,0),"transparent path cannot intercept clicks")
function api:uiToWorldX(x,y) return x-offset end
function api:uiToWorldY(x,y) return y end
local edge={kind="line",points={{x=30,y=-3},{x=140,y=-3}},style={width=8}}
local wing={kind="arrow",points={{x=10,y=-5},{x=110,y=-5}},style={width=4}}
local distant={kind="circle",cx=600,cy=80,r=10,style={fill="#AACCEE"}}
local leftNote={kind="note",x=-90,y=15,text="abcdefgh",style=note.style}
local edges={items={edge,wing,distant,leftNote}}
local edgeLines=0
function ui:drawPolygon() assert(depth==1);edgeLines=edgeLines+1 end
zoom=8
assert(R.draw(ui,edges)==3 and edgeLines==2 and depth==0)
assert(not ui._cmlCanvasCache.objects[distant].world and R.hitTest(ui,edges,96,2,0)==wing)
assert(R.hitTest(ui,edges,10,20)==leftNote)
offset=-500
assert(R.draw(ui,edges)==1 and R.hitTest(ui,edges,100,80)==distant)
offset=0
assert(R.draw(ui,edges)==3)
local plain={items={line}}
zoom=-1;assert(R.draw(ui,plain)==0)
zoom=25;assert(R.draw(ui,plain)==0)
zoom=8
function api:uiToWorldX(x,y) return x+9000 end
R.invalidate(ui)
assert(R.draw(ui,plain)==1 and not ui._cmlCanvasCache.view)
function api:uiToWorldX(x,y) error("map inverse unavailable") end
R.invalidate(ui)
assert(R.draw(ui,plain)==1 and not ui._cmlCanvasCache.view)
local savedFailurePolygon=ui.drawPolygon
ui.drawPolygon=function() error("draw failure") end
assert(not pcall(R.draw,ui,doc) and depth==0,"stencil restored on failure")
ui.drawPolygon=savedFailurePolygon
do
    local size,checks,drawScale=12,0,0
    function getTextManager()
        return {getFontHeight=function() checks=checks+1;return size end,
            MeasureStringX=function(_,_,s) return size*#s end}
    end
    function ui:drawTextZoomed(_,x,y,scale) drawScale=scale end
    local a={kind="text",text="AB",x=10,y=10}
    local b={kind="text",text="CD",x=10,y=100,style={fontSize=24}}
    local page={items={a,b}}
    assert(R.draw(ui,page)==2 and drawScale==2)
    checks=0
    assert(not R.hitTest(ui,page,49,12,0) and checks==1,"one font probe, no layout rebuild")
    size=24
    assert(R.hitTest(ui,page,49,12,0)==a,"hit bounds changed without pan")
    assert(R.draw(ui,page)==2 and drawScale==1,"explicit size remains stable")
    assert(R.hitTest(ui,page,49,102,0)==b)
    size=12
    assert(not R.hitTest(ui,page,49,12,0) and R.hitTest(ui,page,49,102,0)==b)
end
do
    local board={items={},revision=1}
    for i=1,48 do board.items[i]=S.circle(50+i,60,2,{fill="#FFCC00"}) end
    local marker={kind="note",id="text",x=20,y=20,text="M",style={backgroundBorder=true}}
    board.items[49]=marker
    local px,tx,calls=0,0,0
    function ui:drawPolygon(_,x) if calls==0 then px=x end;calls=calls+1 end
    function ui:drawTextZoomed(_,x) tx=x end
    function api:uiToWorldX(x,y) return x-offset end
    assert(R.draw(ui,board)==49 and calls==48*14 and tx==20 and depth==0)
    local b=ui._cmlCanvasCache.batch
    assert(b and b.count==calls+3 and px==53)
    calls=0
    assert(R.draw(ui,board)==49 and ui._cmlCanvasCache.batch==b and calls==48*14)
    offset=18;calls=0
    assert(R.draw(ui,board)==49 and ui._cmlCanvasCache.batch==b and px==71 and tx==38)
    assert(R.hitTest(ui,board,39,20,0)==marker and not R.hitTest(ui,board,20,20,0))
    assert(R.draw(ui,board)==49 and ui._cmlCanvasCache.batch==b)
    b=ui._cmlCanvasCache.batch
    iso=true
    assert(R.draw(ui,board)>0 and ui._cmlCanvasCache.batch~=b)
    iso,offset=false,0
    assert(R.draw(ui,board)==49)
    b=ui._cmlCanvasCache.batch;zoom=9
    assert(R.draw(ui,board)==49 and ui._cmlCanvasCache.batch~=b)
    marker.x=60;board.revision=2
    assert(R.draw(ui,board)==49 and tx==60)
    offset=-51
    assert(R.draw(ui,board)==49 and ui._cmlCanvasCache.shiftX==-51)
    b=ui._cmlCanvasCache.batch;offset=-52
    assert(R.draw(ui,board)==49 and ui._cmlCanvasCache.batch==b)
    offset=-53
    assert(R.draw(ui,board)==49)
    offset=-56
    local n=R.draw(ui,board)
    assert(n<49 and n==R.draw(ui,board,{selectedId="text"}) and ui._cmlCanvasCache.batch==b)
    assert(n==R.draw(ui,board,{noCache=true}),"guard band must not inflate the visible count")
    assert(ui._cmlCanvasCache.batch==b,"uncached preview must preserve the detail batch")
    assert(R.draw(ui,board)==n)
    b=ui._cmlCanvasCache.batch
    offset=0;assert(R.draw(ui,board)==49 and ui._cmlCanvasCache.batch==b,"items return from the guard band")
    offset=129;assert(R.draw(ui,board)>0 and ui._cmlCanvasCache.batch~=b,"pan beyond the guard band")
    offset=0;zoom=8
    assert(R.draw(ui,board,{selectedId="text"})==49 and depth==0)
    assert(R.draw(ui,board,{outlineOnly=true})==49 and depth==0)
end
do
    local crowded={items={}}
    for i=1,160 do crowded.items[i]=S.dashedLine(0,80,199,80,.5,.5) end
    local old=rect
    assert(R.draw(ui,crowded)==160 and R.isOverview(ui,crowded) and rect-old==160)
    assert(not R.hitTest(ui,crowded,50,80,0) and depth==0)
    assert(R.draw(ui,crowded)==160 and R.isOverview(ui,crowded))
    local copy={items=crowded.items,previewSource=crowded}
    assert(R.draw(ui,copy)==160 and R.isOverview(ui,crowded) and R.isOverview(ui,copy))
    R.invalidate(ui);assert(R.isOverview(ui,crowded))
    crowded.items={crowded.items[1]}
    assert(R.draw(ui,crowded)==1 and not R.isOverview(ui,crowded) and R.hitTest(ui,crowded,50,80))
    crowded.items={}
    for i=1,2 do crowded.items[i]={kind="text",x=1,y=20,text=string.rep("X",3000),style={stroke=1}} end
    assert(R.draw(ui,crowded)==2 and R.isOverview(ui,crowded),"glyph budget includes halo passes")
end
do
    local dense={items={}}
    for i=1,3000 do dense.items[i]=S.circle(20+(i%100),30+math.floor(i/100),1,{fill="#AACCEE"}) end
    zoom=16
    local start=rect
    assert(R.draw(ui,dense)==3000 and R.isOverview(ui,dense),"dense boards use a visible overview")
    local dots=rect-start
    assert(dots>=4 and dots<=8 and R.draw(ui,dense)==3000 and rect==start+dots*2,
        "overview aggregates nearby dots, preserves counts and redraws every frame")
    assert(not R.hitTest(ui,dense,30,30,4),"overview is read-only")
    zoom=18
    assert(R.draw(ui,dense)==3000 and not ui._cmlCanvasCache.overview,
        "detail returns after zoom")
    zoom=8

    -- Overview reuse must rebuild when the projection changes at the same
    -- zoom, and its guard band must retain items entering after a small pan.
    local edge={kind="circle",cx=250,cy=40,r=1,style={fill="#AACCEE"}}
    local edgeDense={items={edge}}
    for i=2,3000 do edgeDense.items[i]=S.circle(20+(i%100),30+math.floor(i/100),1,{fill="#AACCEE"}) end
    zoom=16;iso=false;offset=0
    assert(R.draw(ui,edgeDense)==2999 and ui._cmlCanvasCache.objects[edge],"overview guard band")
    local overviewCache=ui._cmlCanvasCache
    iso=true
    assert(R.draw(ui,edgeDense)>0 and ui._cmlCanvasCache~=overviewCache,
        "overview projection invalidation")
    iso=false
    offset=0
    assert(R.draw(ui,edgeDense)>0 and ui._cmlCanvasCache.objects[edge],
        "overview projection restore")
    offset=-60
    assert(R.draw(ui,edgeDense)>0 and ui._cmlCanvasCache.shiftX==-60
        and ui._cmlCanvasCache.objects[edge],
        "overview edge pan reuse")
    offset=0;zoom=8

    -- The first dot in a cell can be outside while a neighbour is still visible.
    local side={items={S.circle(217,40,1)}}
    for i=2,3000 do side.items[i]=S.circle(198,40,1) end
    zoom=16;start=rect
    assert(R.draw(ui,side)==2999 and rect==start+1)
    offset=-18
    assert(R.draw(ui,side)==3000 and rect==start+2)
    offset=6
    assert(R.draw(ui,side)==0 and rect==start+2 and R.isOverview(ui,side))
    offset=0;zoom=8

    local lineDense={items={}}
    for i=1,3000 do
        lineDense.items[i]=S.line(20+(i%100),30+math.floor(i/100),
            22+(i%100),32+math.floor(i/100),{stroke="#AACCEE"})
    end
    zoom=16
    assert(R.draw(ui,lineDense)==3000 and R.isOverview(ui,lineDense),"line overview")
    zoom=18
    assert(R.draw(ui,lineDense)==3000 and not ui._cmlCanvasCache.overview,
        "overview to detail line transition")
    zoom=8
end
do
    local crossing={items={}}
    for i=1,3000 do crossing.items[i]=S.line(-1200,30,210,30) end
    zoom=16
    assert(R.draw(ui,crossing)==0 and R.isOverview(ui,crossing) and not R.hitTest(ui,crossing,50,30),
        "offscreen overview anchors must not unlock invisible crossing paths")
    local now,size=0,12
    function getTimestampMs() now=now+13;return now end
    function getTextManager()
        return {getFontHeight=function() return size end,MeasureStringX=function(_,_,s) return size*#s end}
    end
    function ui:setStencilRect(x,y,w,h) assert(w==self.width and h==self.height);depth=depth+1 end
    local board={items={{kind="text",x=10,y=10,text="M"}},revision=1}
    for i=2,1000 do board.items[i]=S.line(10,60,110,60) end
    zoom=18
    assert(R.draw(ui,board)==1000 and R.isOverview(ui,board))
    local first=ui._cmlCanvasCache.pending
    assert(first and not R.hitTest(ui,board,10,10))
    for i=1,8 do
        offset=i
        if i>4 then zoom=zoom+.1 end
        assert(R.draw(ui,board)==1000 and R.isOverview(ui,board))
        assert(ui._cmlCanvasCache.waiting and not ui._cmlCanvasCache.pending,"moving view restarted the job")
    end
    R.draw(ui,board)
    local second=ui._cmlCanvasCache.pending
    assert(second and second~=first)
    size=20;R.draw(ui,board)
    assert(ui._cmlCanvasCache.pending~=second and ui._cmlCanvasCache.pending.fonts.Small.height==20)
    ui.width=220;R.draw(ui,board)
    assert(ui._cmlCanvasCache.waiting and not ui._cmlCanvasCache.pending)
    R.draw(ui,board)
    local job=ui._cmlCanvasCache.pending
    board.revision=2;R.draw(ui,board)
    assert(ui._cmlCanvasCache.pending~=job and ui._cmlCanvasCache.pending.revision==2)
    local project=api.worldToUIX
    function api:worldToUIX(x,y) if y==60 then error("interrupted projection") end;return project(self,x,y) end
    assert(not pcall(R.draw,ui,board) and not ui._cmlCanvasCache and R.isOverview(ui,board) and depth==0)
    api.worldToUIX=project
    for i=1,150 do
        assert(R.draw(ui,board)==1000 and depth==0)
        if not R.isOverview(ui,board) then break end
        assert(not R.hitTest(ui,board,40,60) and ui._cmlCanvasCache.pending)
    end
    assert(not R.isOverview(ui,board) and R.hitTest(ui,board,40,60)==board.items[1000])
    local batch=ui._cmlCanvasCache.batch
    offset=12
    assert(R.draw(ui,board)==1000 and ui._cmlCanvasCache.batch==batch and not R.isOverview(ui,board))
    local draw=ui.drawPolygon
    function ui:drawPolygon() error("replay failed") end
    assert(not pcall(R.draw,ui,board) and depth==0 and R.isOverview(ui,board) and not R.hitTest(ui,board,40,60))
    ui.drawPolygon=draw
    assert(R.draw(ui,board)==1000 and not R.isOverview(ui,board) and depth==0)
    getTimestampMs=nil
end
do
    local b={items={},layers={{id="default"},{id="hidden",visible=false},{id="lock",locked=true}}}
    local set={}
    for i=1,150 do
        local id="mark"..i;set[id]=true
        b.items[i]={id=id,kind="line",points={{x=25,y=35},{x=65,y=35}},style={width=2}}
    end
    b.items[1].layerId="hidden";b.items[2].layerId="lock";b.items[3].style.minZoom=19
    offset,iso,zoom=0,false,8
    local draws=0
    function ui:drawRectBorder() draws=draws+1 end
    assert(R.draw(ui,b,{selectedIds=set})==148 and draws==1,"large selections use one enclosing border")
    local list=ui._cmlCanvasCache.batch
    offset=47
    local ids=R.containedIds(ui,b,115,40,70,30)
    assert(#ids==147 and ids[1]=="mark4" and #R.containedIds(ui,b,0,0,66,45)==0)
    assert(#R.containedIds(ui,b,72,30,115,40)==0,"line width extends left of selection")
    assert(R.draw(ui,b,{selectedIds={mark4=true,mark5=true}})==148 and draws==3 and ui._cmlCanvasCache.batch==list)
    ui._cmlOverviewDoc=b
    assert(R.containedIds(ui,b,0,0,200,150)==nil)
    ui._cmlOverviewDoc=nil;offset=0
    local notes={items={{id="memo",kind="note",x=40,y=60,text="AB"}}}
    assert(#R.containedIds(ui,notes,40,60,120,120)==0)
    assert(R.containedIds(ui,notes,30,50,120,120)[1]=="memo")
end
do
    -- The same 500 objects can be cheap or expensive depending on the
    -- viewport. Exercise an actual deferred job, not a count-only cutoff.
    local b={items={},revision=1}
    for i=1,500 do b.items[i]=S.line(10,60,110,60) end
    local now,step,probes=0,0,0
    local project=api.worldToUIX
    function getTimestampMs() now=now+step;return now end
    function api:worldToUIX(x,y) probes=probes+1;return project(self,x,y) end
    zoom,offset=12,0
    assert(R.draw(ui,b)==500 and not R.isOverview(ui,b))
    local geometry=ui._cmlCanvasCache.objects[b.items[1]]
    zoom=13
    assert(R.draw(ui,b)==500 and not R.isOverview(ui,b))
    assert(ui._cmlCanvasCache.objects[b.items[1]]==geometry,"lost prepared geometry")
    step=13;zoom=14
    assert(R.draw(ui,b)==500 and R.isOverview(ui,b) and ui._cmlCanvasCache.pending)
    assert(not R.hitTest(ui,b,40,60) and not R.containedIds(ui,b,0,0,200,150))
    probes=0
    for i=1,8 do
        zoom=zoom+.1
        assert(R.draw(ui,b)==500 and R.isOverview(ui,b) and ui._cmlCanvasCache.waiting)
    end
    assert(probes==24,"camera movement restarted detailed projection")
    for i=1,70 do
        assert(R.draw(ui,b)==500)
        if not R.isOverview(ui,b) then break end
    end
    assert(R.hitTest(ui,b,40,60)==b.items[500] and ui._cmlCanvasCache.slowBuild)
    local batch=ui._cmlCanvasCache.batch
    offset=4
    assert(R.draw(ui,b)==500 and ui._cmlCanvasCache.batch==batch and not R.isOverview(ui,b))
    -- A cheap rebuild after motion restores real-time detail. Empty
    -- views retain a completed batch too.
    step=0;offset=400
    assert(R.draw(ui,b)==0 and R.isOverview(ui,b))
    assert(R.draw(ui,b)==0 and not R.isOverview(ui,b))
    probes=0
    assert(R.draw(ui,b)==0 and probes==3)
    offset=0
    assert(R.draw(ui,b)==500 and not R.isOverview(ui,b) and not ui._cmlCanvasCache.slowBuild)
    -- In-progress strokes and uncached previews must never be sliced.
    step=13;zoom=16
    assert(R.draw(ui,b)==500 and ui._cmlCanvasCache.pending)
    assert(R.draw(ui,b,{synchronous=true})==500 and not R.isOverview(ui,b))
    assert(R.hitTest(ui,b,40,60)==b.items[500])
    batch=ui._cmlCanvasCache.batch
    assert(R.draw(ui,b,{noCache=true})==500 and ui._cmlCanvasCache.batch==batch)
    assert(depth==0)
    api.worldToUIX=project
    getTimestampMs=nil
end
do
    -- The picker substitutes a single draw, even on a panned display list.
    -- Cancel, revision changes and other boards must show unmodified ink.
    offset,iso,zoom=0,false,12
    local shape=S.line(10,20,50,20,{stroke="#0000FF"})
    shape.id="line"
    local original={kind="text",id="label",x=20,y=40,text="A",style={ink="#0000FF"}}
    local edited={kind="text",id="label",x=20,y=40,text="A",style={ink="#FF0000"}}
    local board={items={shape},revision=7}
    local w={controller={doc=board},sourceDoc=board,revision=7}
    ui._cmlCanvasProps=w
    local red,blue,calls,left
    local function record(x,r,b)
        red,blue,calls,left=r,b,(calls or 0)+1,x
    end
    function ui:drawPolygon(_,x,y,u,v,p,q,s,t,r,g,b) record(x,r,b) end
    w.preview={source=shape,item=S.line(10,20,50,20,{stroke="#FF0000"})}
    assert(R.draw(ui,board)==1 and calls==1 and red==1 and blue==0 and depth==0)
    assert(R.hitTest(ui,board,20,20)==shape and shape.style.stroke=="#0000FF")
    w.preview=nil
    assert(R.draw(ui,board)==1 and calls==2 and red==0 and blue==1)
    board.items={original}
    for i=2,48 do board.items[i]=S.line(10,80,40,80) end
    function ui:drawPolygon() end
    function ui:drawTextZoomed(_,x,y,scale,r,g,b) record(x,r,b) end
    assert(R.draw(ui,board)==48 and calls==3 and blue==1)
    local batch=assert(ui._cmlCanvasCache.batch)
    w.preview={source=original,item=edited}
    offset=15
    assert(R.draw(ui,board)==48 and calls==4 and red==1 and blue==0 and left==35)
    assert(ui._cmlCanvasCache.batch==batch and R.hitTest(ui,board,37,42)==original)
    offset=18
    assert(R.draw(ui,board)==48 and calls==5 and red==1 and left==38)
    w.revision=6
    assert(R.draw(ui,board)==48 and calls==6 and blue==1 and ui._cmlCanvasCache.batch==batch)
    w.revision=7
    assert(R.draw(ui,{items=board.items,revision=7})==48 and calls==7 and blue==1)
    ui._cmlCanvasProps=nil
    assert(R.draw(ui,board)==48 and calls==8 and blue==1 and depth==0)
    assert(board.revision==7 and board.items[1]==original and original.style.ink=="#0000FF")
    local blank={items={},revision=0}
    ui._cmlCanvasProps={sourceDoc=blank,controller={doc=blank},revision=0,preview={draft=true,item=edited}}
    assert(R.draw(ui,blank)==0 and calls==9 and red==1 and depth==0)
    assert(#blank.items==0 and not R.hitTest(ui,blank,39,42))
    ui._cmlCanvasProps=nil
    assert(R.draw(ui,blank)==0 and calls==9 and depth==0)
end
print("P4 RENDERER PASS")
