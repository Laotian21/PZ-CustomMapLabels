if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local old={instance=ISWorldMap_instance,window=ISCollapsableWindow,list=ISScrollingListBox,button=ISButton,
    font=UIFont,tm=getTextManager,text=getText,clip=Clipboard}
UIFont={Small="Small"}
local fh=28
local tm={getFontHeight=function() return fh end,MeasureStringX=function(_,font,s) return #s*math.floor(fh/2) end}
function getTextManager() return tm end
function getText(key) return (key:gsub("UI_CML_TextDiag_","")) end
local function base(x,y,w,h)
    return {x=x,y=y,width=w,height=h,visible=true,children={},
        initialise=function() end,addChild=function(self,c) self.children[#self.children+1]=c end,
        setVisible=function(self,v) self.visible=v end,isVisible=function(self) return self.visible end,
        drawRect=function() end,drawText=function(self,t,x) assert(x+tm:MeasureStringX(nil,t)<=self.width) end}
end
ISCollapsableWindow={}
function ISCollapsableWindow:derive()
    return setmetatable({},{__index=self})
end
function ISCollapsableWindow:new(x,y,w,h) return base(x,y,w,h) end
function ISCollapsableWindow:createChildren() end
function ISCollapsableWindow:setResizable(v) self.resizable=v end
function ISCollapsableWindow:titleBarHeight() return fh+6 end
function ISCollapsableWindow:onMouseUp() self.moving=false;return true end
function ISCollapsableWindow:prerender() self.nativeDraws=(self.nativeDraws or 0)+1 end
function ISCollapsableWindow:addToUIManager() self:createChildren() end
function ISCollapsableWindow:removeFromUIManager() self.removed=true end
ISButton={}
function ISButton:new(x,y,w,h,label,target,cb)
    local b=base(x,y,w,h)
    b.target,b.onclick,b.title=target,cb,label
    function b:setTitle(t) self.title=t end
    function b:setEnable(v) self.enable=v end
    function b:setTooltip(t) self.tooltip=t end
    return b
end
ISScrollingListBox={}
function ISScrollingListBox:new(x,y,w,h)
    local l=base(x,y,w,h)
    function l:clear() self.items={} end
    function l:setScrollHeight(n) self.scrollHeight=n end
    function l:setYScroll(n) self.scroll=n end
    function l:getYScroll() return self.scroll end
    function l:onMouseWheel(d) self.scroll=self.scroll-d*self.itemheight;return true end
    function l:setOnMouseDownFunction(t,fn) self.target,self.click=t,fn end
    function l:addItem(s,item)
        self.items[#self.items+1]={text=s,item=item,index=#self.items+1}
    end
    return l
end
local D=require("CML_TextDiagnostics")
local C=require("CML_Coverage")
local fakeRows={
 {id="pair1",a={text="A",sourceKind="managed",providerId="cml_catalog",uid="a",x=10,y=20,userDefined=false,isShared=false,minZoom=0,maxZoom=24,scale=1,rotation=0,visible=true,layer="map"},
  b={text="B",sourceKind="managed",providerId="vector_packs",uid="b",x=10,y=20,userDefined=false,isShared=false,minZoom=0,maxZoom=24,scale=1,rotation=0,visible=true,layer="map"},
  exact=true,ignoreKind="save",ignored=false,status=nil,manageA="catalog",manageB="pack"}
}
local stats={scanned=2,total=2,publicRows=2,onScreen=2,overlaps=1,exact=1,listed=1,
 pending=1,ignored=0,stored=0,managed=2,complete=true,viewChanged=false}
local job={}
function job:step() return "done",stats end
function job:cancel() self.cancelled=true end
function job:isCurrent() return true end
function job:canDraw() return true end
function job:review() return {},{},false,nil,false end
function job:status() return nil end
function job:page(group,n,size)
 if group=="overlaps" then return fakeRows,1 end
 return {},0
end
function job:setFilter(v) self.filter=v;return true,stats end
function job:setIgnored(i,v) fakeRows[1].ignored=v;stats.ignored=v and 1 or 0;stats.pending=v and 0 or 1;return true,stats end
function job:clearIgnored() fakeRows[1].ignored=false;stats.ignored=0;stats.pending=1;return true,stats end
function job:manage(i,side,action) self.managed=side..":"..action;return true end
D.start=function() return job end
C.inspect=function() return {labels={},hidden=0} end
C.rows=function() return {} end
local m={width=800,height=600,mapAPI={centerOn=function(self,x,y) self.focus={x=x,y=y};return true end},
    isVisible=function() return true end,drawRect=function() end,children={}}
ISWorldMap_instance=m
local UI=require("CML_TextDiagnosticUI")
local click=function(w,k) local b=w.btn[k];assert(b and b.onclick,k);b.onclick(b.target,b) end
local w=assert(UI.open(m))
for i=1,3 do w:update() end
assert(w.state=="done" and w.stats.pending==1 and w.stats.ignored==0)
assert(w.diagTabs and w.diagTabs.text and w.diagTabs.full and w.diagTabs.coverage)
local function checkLayout(win)
    assert(#win.metrics==4)
    local prev=0
    for _,card in ipairs(win.metrics) do
        assert(card.visible and card.metricLabel and card.metricValue)
        assert(card.y>win.diagTabs.text.y and card.y+card.height<=win.list.y)
        assert(card.x>=prev and card.x+card.width<=win.width)
        prev=card.x+card.width
        card:render()
    end
    local fy
    for _,child in ipairs(win.children) do
        if child.visible and child~=win.list and child.y>=win.list.y then
            assert(child.y>=win.list.y+win.list.height and child.y+child.height<=win.height)
            assert(not fy or fy==child.y,"diagnostic actions must share a single footer row")
            fy=child.y
        end
    end
    assert(fy and win.list.height>=2*win.fh)
end
assert(w.group=="overlaps" and w.filter=="pending")
checkLayout(w)
assert(w.metrics[1].metricValue=="2" and w.metrics[3].metricValue=="1")
local cards=w.list.items[2].item.sides
assert(#cards==2 and cards[1].origin and cards[2].origin)
local columns={}
function w.list:drawText(t,x,y) columns[#columns+1]={x=x,y=y} end
w.list:doDrawItem(0,w.list.items[2],false)
assert(columns[1].x<columns[3].x and columns[1].y==columns[3].y)

assert(w.btn.pending and w.btn.ignored and w.btn.all and w.btn.same)
click(w,"overlaps")
assert(w.group=="overlaps" and w.filter=="pending")
local listOrigin=w.list.y
w:show("overlaps",1,1)
assert(w.list.items[2].item.row.ignored==false)
w:select(1)
w.checked=1;w:buttons()
assert(w.list.y==listOrigin,"selecting a pair must not shift the target of a double-click")
assert(w.btn.ignore.visible and w.btn.ignore.tooltip:find("IgnoreSave",1,true))
checkLayout(w)
click(w,"ignore")
assert(fakeRows[1].ignored and w.stats.ignored==1)
click(w,"ignored")
assert(w.filter=="ignored" and w.list.items[2].item.row.ignored)
w:select(1);w:buttons();assert(w.btn.ignore.visible and w.btn.ignore.tooltip:find("Restore",1,true))
checkLayout(w)
click(w,"ignore");assert(not fakeRows[1].ignored)
click(w,"all");assert(w.filter=="all")
click(w,"same");assert(w.filter=="same")
click(w,"clear");assert(w.confirm=="clear")
click(w,"clear");assert(w.confirm==nil and stats.ignored==0)
w:select(1);w.checked=1;w:buttons()
click(w,"editA");assert(job.managed=="a:edit")
w.confirm=nil;w:buttons();click(w,"editB");assert(job.managed=="b:edit")
w.confirm=nil;w:buttons();click(w,"hideA");assert(w.confirm=="hideA")
click(w,"hideA");assert(job.managed=="a:hide" and w.state=="running")
w:update();assert(w.state=="done")
assert(w.diagTabs.coverage.onclick)
w.diagTabs.coverage.onclick(w,w.diagTabs.coverage)
assert(m._cmlCoverage==w and m._cmlTextDiagnostics==nil)
checkLayout(w)
local diagnostics=require("CML_Diagnostics")
diagnostics.inspect=function()
    return {summary={},checked=123,alerts={{}},Duplicates={{},{}},canvasCount=9}
end
w.diagTabs.full.onclick(w)
checkLayout(w)
for i,n in ipairs({"123","1","2","9"}) do assert(w.metrics[i].metricValue==n) end
m.width,m.height,fh=1280,760,17
w:prerender()
checkLayout(w)
w.diagTabs.text.onclick(w,w.diagTabs.text)
assert(m._cmlTextDiagnostics==w)
w:show("overlaps",1,1);w:select(1);w.target={a=fakeRows[1].a,b=fakeRows[1].b};w.boxA,w.boxB={},{}
local offset=w.list.height+100
w.list:setYScroll(-offset)
w.list.rowAt=function(_,x,y) assert(y==offset+7);return 2 end
w.list:onMouseDoubleClick(0,offset-1)
assert(not w.resultStrip)
w.list:onMouseDoubleClick(0,offset+7)
assert(w.resultStrip and not w.list.visible)
assert(w.resultStrip.actions[3] and w.resultStrip.actions[4])
assert(w.y<100 and w.resultStrip.actions[6].visible)
for _,card in ipairs(w.metrics) do assert(not card.visible) end
w.resultStrip.actions[3].onclick(w)
assert(m.mapAPI.focus and m.mapAPI.focus.x==10)
w:close()
print("P3.24 unified diagnostic UI tabs, filters, ignore, manage, locate and tour passed")
