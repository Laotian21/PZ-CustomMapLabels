-- The same input path drives previews, release, undo and picking.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local G=require("CML_CanvasGestures")
local R=require("CML_CanvasRenderer")
local C=require("CML_CanvasController")
local M=require("CML_CanvasModel")
local S=require("CML_CanvasStyles")
local E=require("CML_CanvasExport")
local Share=require("CML_CanvasShare")
local now,shift,alt=1000,false,false
function getTimestampMs() return now end
function isShiftKeyDown() return shift end
function isAltKeyDown() return alt end
function getText(k) return k end
UIFont={Small=1}
local tm={getFontHeight=function() return 16 end,MeasureStringX=function(_,_,v) return 8*#v end}
function getTextManager() return tm end
local function noop() end
local api={iso=false}
function api:getZoomF() return 14 end
function api:getWorldScale() return 1 end
function api:worldToUIX(x,y) return self.iso and 400+x-y or x end
function api:worldToUIY(x,y) return self.iso and (x+y)*.5 or y end
function api:uiToWorldX(x,y) return self.iso and y+(x-400)*.5 or x end
function api:uiToWorldY(x,y) return self.iso and y-(x-400)*.5 or y end
local ui={width=800,height=600,mapAPI=api,drawRect=noop,drawRectBorder=noop,drawText=noop,
    drawTextZoomed=noop,drawPolygon=noop,drawLine=noop}
local function start(tool)
    local c=C.new(assert(M.new("drawing")))
    local s={ui=ui,controller=c,tool=tool,measure=true,n=0,radius=3}
    function s:changed() self.n=self.n+1 end
    function s:openText(d) self.draft=d end
    function s:editSelectedText() self.edit=c:selected() end
    function s:fail(e) self.error=e end
    return s,c
end
local function drag(s,x,y,a,b)
    now=now+550
    assert(G.down(s,x,y))
    if a then assert(G.move(s,a,b));G.draw(s) end
    assert(G.up(s,a or x,b or y))
    assert(not s.error,s.error)
end
local function click(s,x,y) drag(s,x,y) end
local function second(s,x,y)
    now=now+150
    assert(G.down(s,x,y) and G.up(s,x,y))
end
local function check(p,x,y)
    assert(p and math.abs(p.x-x)<.001 and math.abs(p.y-y)<.001,"point "..x..","..y)
end
do
    local s,c=start("rect")
    assert(G.down(s,80,80) and G.move(s,120,95))
    assert(s.assist.width==40 and s.assist.height==15)
    shift=true;G.draw(s);check(s.drag.b,120,120)
    shift=false;G.draw(s);check(s.drag.b,120,95)
    shift=true;assert(G.up(s,120,95));assert(c:selected().y2==120 and not s.assist)
    s.tool="ellipse";assert(G.down(s,200,200) and G.move(s,222,185))
    assert(s.assist.width==44 and s.assist.height==44)
    G.up(s,222,185);assert(c:selected().rx==22 and c:selected().ry==22)
    s.tool="circle";assert(G.down(s,50,40) and G.move(s,53,44))
    assert(s.assist.width==10 and s.assist.height==10);G.cancel(s)
    s.tool="arrow";drag(s,60,180,110,191);check(c:selected().points[2],110,180)
    s.tool="polyline";drag(s,90,225,140,230)
    assert(#s.pen.points==2);check(s.pen.points[1],90,225);check(s.pen.points[2],140,225)
    G.move(s,175,250);G.draw(s);check(s.assist.point,170,255)
    local old=s.assist;G.draw(s);assert(old==s.assist and old.total>90)
    shift=false;G.draw(s);check(s.assist.point,175,250)
    click(s,175,250);second(s,175,250)
    assert(not s.pen and #c:selected().points==3);check(c:selected().points[3],175,250)
    s.smartSnap=true;s.tool="polygon"
    -- An idle polygon has a double-click candidate on this existing corner.
    click(s,83,79);assert(s.deferred and not s.pen)
    now=now+351;G.draw(s);check(s.pen.points[1],80,80)
    click(s,220,70);click(s,240,120);click(s,83,81)
    assert(not s.pen and c:selected().kind=="polygon" and #c:selected().points==3)
    s.tool="line";s.snap=true;s.gridStep=10;shift=true
    drag(s,311,279,365,285);check(c:selected().points[1],310,280);check(c:selected().points[2],365,280)
    shift=false;api.iso=true;G.draw(s)
    assert(R.hitTest(ui,c.doc,450,305,3).kind=="line")
    api.iso=false;G.draw(s);assert(R.hitTest(ui,c.doc,330,280,3).kind=="line")
    assert(c:undoOnce() and c:selected().kind=="polygon" and c:redoOnce())
end
do
    local s,c=start("rect")
    drag(s,20,30,90,90);drag(s,120,30,190,90)
    local ids={c.doc.items[1].id,c.doc.items[2].id}
    assert(c:setSelection(ids) and c:groupSelected())
    local group=c.doc.items[1].groupId
    local history=#c.undo
    s.tool="select";alt=true;click(s,40,50)
    assert(#c.undo==history and #c.doc.items==2)
    assert(G.down(s,40,50) and G.move(s,60,80));G.draw(s)
    assert(G.cancel(s) and #c.doc.items==2 and c.doc.items[1].x1==20)
    drag(s,40,50,60,80);alt=false
    assert(#c.doc.items==4 and #c.undo==history+1 and c:selectionCount()==2)
    assert(c.doc.items[1].x1==20 and c.doc.items[3].x1==40 and c.doc.items[4].x1==140)
    assert(c.doc.items[3].groupId~=group and c.doc.items[3].groupId==c.doc.items[4].groupId)
    assert(c:undoOnce() and #c.doc.items==2 and c:redoOnce() and #c.doc.items==4)
end
do
    local s,c=start("number")
    click(s,30,40);click(s,110,40);click(s,190,40)
    assert(c.doc.items[1].text=="1" and c.doc.items[2].text=="2" and c.doc.items[3].text=="3")
    assert(c:setSelection({c.doc.items[2].id}) and c:deleteSelected())
    assert(c.doc.items[2].text=="3")
    click(s,280,40);assert(c:selected().text=="4" and c:updateSelected({text="42"}))
    s.tool="callout";drag(s,100,150,350,320)
    local v=s.draft;v.text="Supplies";assert(c:create(v))
    s.tool="select";G.draw(s)
    local function projected()
        G.draw(s)
        local record=ui._cmlCanvasCache.objects[c:selected()]
        local a,b=record.points[1],record.points[2]
        local x,y=(a.x+b.x)/2,(a.y+b.y)/2
        assert(R.hitTest(ui,c.doc,x,y,2)==c:selected())
        return x,y,record.textBox
    end
    local x,y,box=projected()
    assert(not R.hitTest(ui,c.doc,120,300,2))
    assert(R.hitTest(ui,c.doc,360,325,2)==c:selected())
    click(s,x,y);second(s,x,y);assert(s.edit==c:selected())
    drag(s,100,150,95,140);check(c:selected().leader,95,140);check(c:selected(),350,320)
    drag(s,350,320,355,325);check(c:selected().leader,95,140);check(c:selected(),355,325)
    x,y,box=projected()
    local oldSize=c:selected().style.fontSize
    drag(s,box.x2+3,box.y2+3,box.x2+19,box.y2+7)
    assert(c:selected().style.fontSize>oldSize);check(c:selected().leader,95,140)
    x,y=projected()
    assert(G.down(s,x,y) and G.move(s,x+10,y+10) and G.move(s,x+20,y+16))
    assert(G.up(s,x+20,y+16));check(c:selected(),375,341);check(c:selected().leader,115,156)
    assert(c:undoOnce());check(c:selected(),355,325);check(c:selected().leader,95,140)
    api.iso=true;projected();api.iso=false;x,y=projected()
    local count=#c.undo;s.tool="eraser"
    click(s,120,300);assert(#c.undo==count and #c.doc.items==4)
    click(s,x,y);assert(#c.undo==count+1 and #c.doc.items==3)
    assert(c:undoOnce());check(c.doc.items[4].leader,95,140)
    local board,info=assert(E.makeDocument(c.doc,{kind="full"}))
    local loaded=assert(Share.decode(assert(Share.encode(board,info.source)))).doc
    assert(loaded.items[3].numbered and loaded.items[3].text=="42")
    local nextC=C.new(loaded)
    assert(nextC:setSelection({loaded.items[4].id}) and nextC:updateSelected({text="More"}))
    check(nextC:selected().leader,95,140)
end
do
    local s,c=start("line")
    s.style={width=11,color="#FFEEDD"};drag(s,20,40,120,40)
    s.drawSample=assert(S.sample(c));s.style=nil
    s.tool="freehand";drag(s,20,90,125,90)
    assert(S.pencilWidth(s)==11 and c:selected().style.width==11)
    s.pencilWidth=17;drag(s,20,150,125,150)
    assert(c:selected().style.width==17 and s.drawSample.style.width==11)
end
print("P4 drawing: constraints, snapping, copy, numbered notes, callouts and presets passed")
-- Templates reuse the captured appearance, never the source content or anchors.
for _,tool in ipairs({"guideList","bracketNote","verticalShop"}) do
    local s,c=start(tool)
    local sample={kind="text",style={fontSize=24,fontId="test",fontVersion=1,ink={r=1,g=0,b=0,a=1},
        layout="list",titleInk="#FFFF00",titleSize=36,bracket="right",lineColors={"#112233"}}}
    s.drawSample=sample
    click(s,55,75)
    local v=s.draft;check(v,55,75)
    assert(v.text=="" and not v.leader and not v.leaderRoute and #c.doc.items==0)
    assert(v.kind==(tool=="verticalShop" and "text" or "note"))
    assert(v.style.layout==({guideList="list",bracketNote="columns",verticalShop="vertical"})[tool])
    assert(v.style.bracket==(tool=="bracketNote" and "both" or nil))
    assert(v.style.fontId=="test" and v.style.fontVersion==1 and v.style.fontSize==24 and not v.style.lineColors)
    if tool~="guideList" then assert(not v.style.titleInk and not v.style.titleSize) end
    assert(sample.style.lineColors and sample.style.bracket=="right")
    if tool~="verticalShop" then
        local draw,preview=R.draw,nil
        R.draw=function(u,doc,opt)
            if opt.noCache then preview=doc.items[1] end
            return draw(u,doc,opt)
        end
        s.draft=nil
        assert(G.down(s,60,70) and G.move(s,310,230));sample.style.fontSize=31;G.draw(s)
        R.draw=draw
        assert(preview and preview.text=="" and preview.leaderRoute=="hv" and not s.draft)
        check(preview.leader,60,70);check(preview,310,230)
        assert(G.up(s,310,230));v=s.draft
        assert(v.leaderRoute==preview.leaderRoute and v.style.layout==preview.style.layout and v.style.fontSize==24)
        check(v.leader,60,70);check(v,310,230)
    end
    v.text="Source\nBody";v.style.lineColors={"#445566"};assert(c:create(v))
    local picked=assert(S.sample(c));assert(not picked.style.lineColors and not picked.text and not picked.x and not picked.leader)
    assert(c:duplicate(10,15));local copy=c:selected()
    assert(copy.text==v.text and copy.style.lineColors[1]=="#445566" and copy.leaderRoute==v.leaderRoute)
    if v.leader then check(copy.leader,70,85) end
    s.tool="number";s.drawSample=picked;click(s,400,300)
    -- Long list layouts can cover the chosen numbering point.
    now=now+351;G.draw(s);assert(not s.deferred and not s.edit)
    local num=c:selected();assert(num.numbered and not num.style.layout and not num.style.bracket and not num.style.columnGap)
    assert(not num.style.titleSize and not num.style.titleInk and num.style.fontId=="test")
    assert(S.apply(c,picked) and not c:selected().style.layout)
end
print("Blank guide templates, preview, duplication and number markers passed")
do
    local s,c=start("select")
    assert(c:create({kind="text",text="Legacy",x=100,y=100,style={ink="#112233"}}))
    G.draw(s)
    local r=ui._cmlCanvasCache.objects[c:selected()]
    local box=r.textBox or r
    r.text.fontHeight=41;r.text.style.fontSize=16
    assert(G.down(s,(r.gripRight or box.x2)+3,box.y2+3))
    assert(s.drag.handle and s.drag.handle.fontSize==16)
    G.cancel(s)
end
print("Text handle uses authoring size independently of glyph height")
