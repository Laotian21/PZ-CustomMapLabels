if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small=1}
local fh=28
local tm={getFontHeight=function() return fh end,MeasureStringX=function(_,f,s) return #s*14 end}
getTextManager=function() return tm end
function getText(k)
    if k=="UI_CML_BoardBar_text" then return "Lettering" end
    return k
end
local function widget(x,y,w,h)
    local self={x=x,y=y,width=w,height=h,children={}}
    function self:initialise() end
    function self:instantiate() end
    function self:setVisible(v) self.visible=v end
    function self:setEnable(v) self.enable=v end
    function self:setX(n) self.x=n end
    function self:setY(n) self.y=n end
    function self:setWidth(n) self.width=n end
    function self:setHeight(n) self.height=n end
    function self:addChild(b) self.children[b]=true end
    function self:removeChild(b) assert(self.children[b]);self.children[b]=nil end
    function self:drawText(s,a,b)
        assert(a>=0 and b>=0 and a+#s*14<=self.width and b+fh<=self.height,"text bounds")
    end
    function self:drawRect(a,b,c,d) assert(a>=0 and b>=0 and a+c<=self.width and b+d<=self.height) end
    return self
end
ISPanel={new=function(_,x,y,w,h) return widget(x,y,w,h) end}
ISButton={new=function(_,x,y,w,h,title,target,fn)
    local b=widget(x,y,w,h)
    assert(#title*14+10<=w,"button overflow")
    function b:press() fn(target,self) end
    return b
end}
ISTextEntryBox={new=function(_,text,x,y,w,h)
    local b=widget(x,y,w,h)
    function b:unfocus() self.blurred=true end
    function b:setText(s) text=s end
    function b:getInternalText() return text end
    return b
end}
local UI=require("CML_CanvasObjects")
local Toolbar=require("CML_CanvasToolbar")
local map=widget(0,0,800,600)
map.mapAPI={zoom=8,getZoomF=function(self) return self.zoom end}
local doc={revision=0,layers={{id="default",name="Travel"},{id="hidden",visible=false},{id="archive",locked=true}},items={}}
local cn=CML_JAVA_FIXTURES and CML_JAVA_FIXTURES.CN_ZHONGWEN or "Chinese"
for i=1,25 do doc.items[i]={id="item."..i,kind="text",text="Sample point "..i} end
doc.items[26]={id="top",kind="note",text=cn.." [1] <LINE> "..string.rep("W",512),groupId="group-one"}
doc.items[27]={id="frozen",kind="line",layerId="archive",locked=true}
doc.items[28]={id="invisible",kind="circle",layerId="hidden",locked=true}
local c={doc=doc}
function c:selectionCount() return 0 end
function c:selectObjects(ids,primary)
    self.ids,self.primary=ids,primary
    return true
end
function c:setItemsLocked(ids,on)
    assert(#ids>0)
    local set={}
    for _,id in ipairs(ids) do set[id]=true end
    for _,v in ipairs(doc.items) do
        if set[v.id] then assert(not v.layerId);v.locked=on end
    end
    doc.revision=doc.revision+1
    return true
end
local s={controller=c,tool="select",changes=0,allowed=true}
function s:action(k,arg) assert(not self.ui._cmlCanvasToolbar.popup);self.last,self.arg=k,arg end
function s:changed() self.changes=self.changes+1 end
function s:validateContext() return self.allowed end
s.ui=map
local bar=Toolbar.open(map,s)
local p
local function open()
    local ok
    ok,p=UI.open(bar)
    assert(ok and p==bar.popup and not UI.open(bar))
    p:render()
    local r=bar.primaryRect
    assert(Toolbar.contains(map,bar.x+r.x+r.width/2,bar.y+r.y+2))
    assert(Toolbar.contains(map,p.x+2,p.y+2) and Toolbar.key(map,71,false))
    assert(not Toolbar.contains(map,0,0),"transparent corner must remain usable")
    assert(p.x>=0 and p.y>=0 and p.x+p.width<=map.width and p.y+p.height<=map.height)
    for _,b in pairs(p.buttons) do
        assert(b.x>=0 and b.y>=0 and b.x+b.width<=p.width and b.y+b.height<=p.height)
        for _,a in pairs(p.buttons) do
            if b~=a then assert(a.x+a.width<=b.x or b.x+b.width<=a.x or a.y+a.height<=b.y or b.y+b.height<=a.y) end
        end
    end
end
local function search(q,n)
    p.entry:setText(q);p:render()
    assert(#p.matches==n and p.count==0 and p.page==1,q)
end
local function click(i) assert(p:onMouseDown(32,p.top+(i-1)*p.row+2)) end
local oldPause=isGamePaused
isGamePaused=function() return true end
local oldText=getText
local names={UI_CML_CanvasObjects_All="Select all matches",UI_CML_CanvasObjects_Clear="Clear checks",
    UI_CML_BoardBar_lock="Lock",UI_CML_BoardBar_unlock="Unlock",UI_CML_BoardBar_locate="Locate",
    UI_CML_BoardBar_done="Done",UI_CML_CanvasObjects_Select="Select objects"}
getText=function(k) return names[k] or oldText(k) end
fh=34;bar:render();open()
assert(p.pageSize>=1 and p.pages>1 and p.buttons.done.y==p.buttons.lock.y)
assert(p.buttons.all.width>p.buttons.prev.width and not p.buttons.all.tooltip)
for _,b in pairs(p.buttons) do assert(not b.tooltip,"clipped control "..b.key) end
assert(p.statusY>=p.top+p.pageSize*p.row and p.y>=p.toolbarBottom)
click(1);assert(p.count==1)
p:onMouseWheel(1);assert(p.page==2 and p.count==1)
p.buttons.done:press()
isGamePaused=oldPause;getText=oldText;fh=28;bar:render()
open()
assert(p.y>=p.toolbarBottom and p.pageSize>=2 and p.entry.y+p.entry.height<=p.top)
assert(p.pages>1 and not p.buttons.unlock.enable)
click(1);assert(not p.buttons.locate.enable and not p.buttons.unlock.enable)
p.buttons.unlock:press();assert(s.changes==0)
click(1);click(2);assert(p.buttons.locate.enable and not p.buttons.unlock.enable)
p.buttons.locate:press();assert(s.last=="locate" and s.arg=="frozen" and not bar.popup)
open()
search("absent",0);assert(not p.buttons.all.enable)
search("Travel "..cn.." [1]",1);click(1)
p.entry:setText("archive");p.buttons.lock:press();assert(s.changes==0 and p.count==0)
search("NOTE group-one",1)
search("lettering sample",25)
click(1);p:onMouseWheel(1);assert(p.page==2 and p.count==1)
click(1);p:render();assert(not p.buttons.locate.enable and p.count==2)
p.buttons.all:press();assert(p.count==25 and not p.buttons.all.enable)
s.allowed=false;p.buttons.lock:press();assert(s.changes==0)
s.allowed=true;p.buttons.lock:press();assert(s.changes==1 and p.page==2 and p.count==0)
p.buttons.all:press();assert(p.buttons.unlock.enable and not p.buttons.select.enable)
p.buttons.unlock:press();assert(s.changes==2)
p.buttons.all:press();p.buttons.clear:press();assert(p.count==0)
search("item.17",1);click(1)
doc.revision=doc.revision+1
p.buttons.lock:press();assert(s.changes==2 and p.message and p.count==0)
click(1);p.buttons.select:press()
assert(s.last=="select" and c.primary=="item.17" and #c.ids==1 and not bar.popup)
open();local old=p.buttons.all
map.width=1280;map.height=720;fh=16;bar:render();p:render()
old:press();assert(p.count==0)
assert(Toolbar.key(map,1,false) and not bar.popup and p.entry.blurred and Toolbar.key(map,1,true))
open();p.entry:onOtherKey(1);assert(not bar.popup and p.entry.blurred)
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local real=assert(Controller.new(Model.new("zoom")))
assert(real:create({kind="rect",x1=1,y1=1,x2=2,y2=2}))
assert(real:create({kind="rect",x1=3,y1=1,x2=4,y2=2,style={minZoom=7}}))
local a,b=real.doc.items[1].id,real.doc.items[2].id
assert(real:setSelection({a,b}) and real:groupSelected() and real:clearSelection())
s.controller=real
open()
local matches,rows=p.matches,p.rows
assert(not p.shown[1].hidden);click(2)
map.mapAPI.zoom=5;p:render()
assert(p.matches==matches and p.rows==rows and p.count==1 and p.shown[1].hidden and not p.shown[2].hidden)
p.buttons.select:press()
assert(bar.popup==p and p.message and real:selectionCount()==0,"implicit expansion cannot select a zoom-hidden member")
click(1);p.buttons.select:press()
assert(not bar.popup and real:selectionCount()==2,"explicit list checks can include an off-zoom item")
assert(real:clearSelection())
open();click(2);map.mapAPI.zoom=nil
p.buttons.select:press()
assert(bar.popup==p and p.message and real:selectionCount()==0,"unknown zoom fails closed")
map.mapAPI.zoom=8
p.buttons.select:press()
assert(not bar.popup and real:selectionCount()==2,"use click-time zoom even before the next render")
open();Toolbar.close(map)
assert(p.entry.blurred and not map._cmlCanvasToolbar)
for _ in pairs(map.children) do error("panel leak") end
print("P4 canvas objects passed")
