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
local fills,lines,text,rect,border,depth,area=0,{},0,0,0,0,0
function ui:setStencilRect(x,y,w,h) assert(w==200 and h==150) depth=depth+1 end
function ui:clearStencilRect() depth=depth-1 end
function ui:drawLine(tex,x,y,u,v,w,a,r,g,b)
    assert(x>=-.001 and u<=200.001 and y>=-.001 and v<=150.001,"clipping")
    lines[#lines+1]={x,y,u,v,w,a,r,g,b}
end
function ui:drawPolygon(tex,x,y,u,v,p,q,s,t,r,g,b,a)
    fills=fills+1
    area=area+math.abs((u-x)*(q-y)-(v-y)*(p-x))*.5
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
assert(fills==4 and area==1300 and #lines==6,"concave area")
assert(lines[1][6]==.5 and lines[1][7]==1 and lines[1][8]==0,"ARGB")
assert(R.hitTest(ui,doc,15,45,0)==l and not R.hitTest(ui,doc,30,45,0),"notch")
R.draw(ui,doc,{outlineOnly=true})
assert(fills==4,"outline only")
local bad={kind="polygon",points={{x=5,y=5},{x=45,y=45},{x=45,y=5},{x=5,y=45}},style={fill=true}}
doc.items={bad}
assert(R.draw(ui,doc)==1 and fills==4 and #lines==16,"invalid ring outline")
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
lines={}
doc.items={S.dashedLine(-3,10,15,10,5,3),S.doubleArrow(50,25,100,25),{kind="freehand",points={{x=50,y=50}},style={width=6}}}
assert(R.draw(ui,doc)==3 and #lines==8 and rect==3,"dashes, arrows and dot "..tostring(#lines).." "..tostring(rect))
assert(lines[1][1]==0 and lines[1][3]==2 and lines[2][1]==5,"phase across viewport")
local free={kind="freehand",points={{x=10,y=10},{x=50,y=100},{x=90,y=10}},style={smoothing=1}}
doc.items={free}
assert(R.hitTest(ui,doc,50,55,0)==free and free.points[2].y==100,"screen-only smoothing")
free.points[2].y=60
R.invalidate(ui)
assert(R.hitTest(ui,doc,50,35,0)==free,"draft invalidation")
local thin={kind="freehand",style={width=.1},points={{x=10,y=10},{x=20,y=10}}}
doc.items={thin,free};lines={}
assert(R.draw(ui,doc)==2 and lines[1][5]==.5)
local first=ui._cmlCanvasCache.objects[thin]
local preview={items={thin},revision=doc.revision,previewSource=doc}
assert(R.draw(ui,preview)==1 and ui._cmlCanvasCache.objects[thin]==first)
assert(not ui._cmlCanvasCache.objects[free],"obsolete objects evicted")
offset=10;lines={}
assert(R.draw(ui,preview)==1 and lines[1][1]==20,"camera change")
offset=0;lines={}
assert(R.draw(ui,doc)==2 and lines[1][1]==10,"return from preview")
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
lines={}
assert(R.draw(ui,stacked)==1 and #lines==1 and R.hitTest(ui,stacked,60,70)==line)
assert(not R.hitTest(ui,stacked,60,75,0),"transparent path cannot intercept clicks")
function api:uiToWorldX(x,y) return x-offset end
function api:uiToWorldY(x,y) return y end
local edge={kind="line",points={{x=30,y=-3},{x=140,y=-3}},style={width=8}}
local wing={kind="arrow",points={{x=10,y=-5},{x=110,y=-5}},style={width=4}}
local distant={kind="circle",cx=600,cy=80,r=10,style={fill="#AACCEE"}}
local leftNote={kind="note",x=-90,y=15,text="abcdefgh",style=note.style}
local edges={items={edge,wing,distant,leftNote}}
local edgeLines=0
function ui:drawLine() assert(depth==1);edgeLines=edgeLines+1 end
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
ui.drawLine=function() error("draw failure") end
assert(not pcall(R.draw,ui,doc) and depth==0,"stencil restored on failure")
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
print("P4 RENDERER PASS")
