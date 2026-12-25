-- Exercise the actual draw cache, not just the font adapter in isolation.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
local waiting={reed=true,rice=true}
local loads,measures,native,custom,fail={},0,0,{},false
local tm={getFontHeight=function() return 16 end,MeasureStringX=function(_,_,s) return #s*8 end}
function getTextManager() return tm end
local function noop() end
AngelCodeFont={new=function(path)
    local id=assert(path:match("cmlfonts/(%a+)/face.fnt"))
    loads[id]=(loads[id] or 0)+1
    return {
        isLoading=function() return waiting[id] end,
        isSdf=function() return false end,
        getLineHeight=function() return id=="rice" and 39 or 38 end,
        getWidth=function(_,s,advance)
            assert(advance)
            measures=measures+1
            return #s*(id=="reed" and 29 or 22)
        end,
        drawString=function(_,x,y,scale,line)
            if fail and id=="reed" then error("lost texture") end
            custom[#custom+1]={id=id,x=x,y=y,scale=scale,line=line}
        end
    }
end}
local M=require("CML_CanvasModel")
local R=require("CML_CanvasRenderer")
local Fonts=require("CML_CanvasFonts")
local J=require("CML_Json")
local api={dx=0,dy=0}
function api:getZoomF() return 13 end
function api:getWorldScale() return 1 end
function api:worldToUIX(x,y) return x+self.dx end
function api:worldToUIY(x,y) return y+self.dy end
local ui={width=800,height=600,mapAPI=api,setStencilRect=noop,clearStencilRect=noop,
    drawRect=noop,drawRectBorder=noop,drawPolygon=noop,drawTextZoomed=function() native=native+1 end}
local function label(id,x,y,text)
    return {kind="text",x=x,y=y,text=text or "ABCD",style={fontId=id,fontVersion=1,fontSize=16}}
end
local function draw(d,count)
    assert(R.draw(ui,d,{synchronous=true})==(count or 1))
    return ui._cmlCanvasCache.objects[d.items[1]]
end
local function near(x,y) assert(math.abs(x-y)<.0001,tostring(x).." vs "..tostring(y)) end
local d=assert(M.new("fonts"))
assert(M.add(d,label("reed",60,70)))
local before=assert(M.encode(d))
local r=draw(d)
assert(r.fontIssue=="loading" and not r.text.adapter and native==1 and #custom==0)
assert(draw(d)==r and native==2 and loads.reed==1)
waiting.reed=false
local loaded=draw(d)
assert(loaded~=r and loaded.text.adapter.id=="reed" and not loaded.fontIssue)
assert(custom[1].line=="ABCD" and ui._cmlCanvasCache.batch[1][1]==5)
local face=loaded.text.adapter
local scale,offset=Fonts.fit(face,16,"Small","canvas","ABCD")
near(loaded.text.width,face:measure("Small","ABCD")*scale)
near(custom[1].scale,scale)
near(custom[1].y,70+offset-face:metrics("Small").inkTop*scale)
local edge=60+loaded.text.width
assert(R.hitTest(ui,d,edge-1,75)==d.items[1] and not R.hitTest(ui,d,edge+12,75))
-- No display list in the direct path.
local n=#custom
assert(R.draw(ui,d,{noCache=true})==1 and #custom==n+1 and custom[n+1].id=="reed")
assert(M.encode(d)==before)
local draft=label("rice",200,140,"DRAFT")
local preview={draft=true,item=draft}
ui._cmlCanvasProps={sourceDoc=d,controller={doc=d},revision=d.revision,preview=preview}
draw(d)
assert(preview.record.fontIssue=="loading" and not preview.record.text.adapter)
waiting.rice=false
draw(d)
assert(preview.record.text.adapter.id=="rice" and custom[#custom].line=="DRAFT")
ui._cmlCanvasProps=nil
local oldHeight=loaded.text.fontHeight
assert(M.update(d,d.items[1].id,{style=draft.style}))
local changed=draw(d)
assert(changed.text.fontHeight==oldHeight and changed.text.width<loaded.text.width)
assert(not R.hitTest(ui,d,edge-1,75) and loads.rice==1)
local bad=label("reed",20,60,"ABC"..assert(J.decode('"\\u9f98"')).." END")
local unknown=label("slate",65,125)
unknown.style.fontVersion=2
local f={items={bad,unknown}}
local b=draw(f,2)
assert(b.fontIssue=="glyph" and not b.text.adapter and b.text.text==bad.text and b.text.lines[1]:sub(-3)=="END")
assert(not loads.slate and ui._cmlCanvasCache.objects[unknown].fontIssue=="missing")
-- A substitute near the top left must not push a long label off to the left.
-- Rebuilding after panning must agree with the replayed display list.
local note=label("unknown",15,14,"Mall\nEntrance on floor two")
note.id="guide";note.kind="note";note.leader={x=22,y=15};note.leaderRoute="hv"
note.style.layout="list";note.style.bracket="both"
local board={items={note,label("reed",150,300)}}
for i=3,48 do board.items[i]={kind="rect",x1=1000+i,y1=10,x2=1010+i,y2=20} end
local original=assert(J.encode(note,{}))
local box=draw(board,2)
assert(box.text.bounds.left>=0 and box.text.bounds.top>=0 and #box.text.lines==2 and #box.points>=2)
assert(box.textBox.y1>15 or box.textBox.x1>22)
local x,y=box.text.x,box.text.y
local prior=measures
api.dx,api.dy=72,55
assert(draw(board,2)==box and ui._cmlCanvasCache.shiftX==72 and measures==prior)
near(custom[#custom].x,222)
assert(R.hitTest(ui,board,x+api.dx+4,y+api.dy+4)==note)
local eraser=assert(R.eraseRecord(ui,note,1))
near(eraser.text.x,x+72);near(eraser.text.y,y+55)
R.invalidate(ui)
local projected=draw(board,2)
near(projected.text.x,x+72);near(projected.text.y,y+55)
assert(J.encode(note,{})==original)
api.dx,api.dy=0,0
local close=label("unknown",50,50,"1234567890")
close.kind="note";close.leader={x=133,y=55}
local fit=draw({items={close}})
assert(fit.text.x<50 and fit.text.y==50 and fit.text.ratio==1,"preserve size if the box can extend left")
assert(fit.textBox.x2<close.leader.x and #fit.points==2 and close.style.fontSize==16)
local tighter=M.clone(close)
tighter.leader={x=126,y=59}
fit=draw({items={tighter}})
assert(fit.text.x>=42 and fit.text.y==50 and fit.text.ratio>=.85 and fit.text.ratio<1)
assert(fit.textBox.x2<tighter.leader.x and #fit.points==2 and tighter.style.fontSize==16)
local lost={items={label("reed",25,100)}}
assert(draw(lost).text.adapter)
local previous=native
fail=true
draw(lost)
assert(native==previous+1)
local recovered=draw(lost)
assert(recovered.fontIssue=="missing" and not recovered.text.adapter and native==previous+2)
assert(loads.reed==1 and loads.rice==1 and not loads.slate)
print("PASS canvas fonts, draft, width, fallback, anchored pan, eraser and replay")
