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
local UI=require("CML_TextDiagnosticUI")
local Engine=require("CML_Engine")
local Theme=require("CML_Theme")
local oldDirty,oldResolver=Engine.isDirty,Engine._resolveMapSymbolsAPI
local pending=false
Engine.isDirty=function() return pending end
Engine._resolveMapSymbolsAPI=function(ui) return ui.mapAPI:getSymbolsAPIv2() end
local reads,protected,leaks,closed,clip=0,0,0,0,nil
local function blocked() leaks=leaks+1;error("private getter") end
local secret={isUserDefined=function() protected=protected+1;return true end,isShared=function() return false end,
    getTranslatedText=blocked,getWorldX=blocked,getWorldY=blocked,isText=blocked}
local data={secret}
local function mark(i)
    return {isUserDefined=function() return false end,isShared=function() return false end,
        isText=function() return true end,getUntranslatedText=function() return nil end,
        getTranslatedText=function() return "PUBLIC_"..i..string.rep("x",55) end,
        getWorldX=function() return 500+i end,getWorldY=function() return 420 end,
        getLayerID=function() return "public-layer" end,getScale=function() return 1 end,
        getRotation=function() return 0 end,getMinZoom=function() return 0 end,getMaxZoom=function() return 24 end,
        isVisible=function() return true end,getDisplayX=function() return 10 end,getDisplayY=function() return 10 end,
        getDisplayWidth=function() return 60 end,getDisplayHeight=function() return 20 end}
end
for i=1,60 do data[#data+1]=mark(i) end
local api={getSymbolCount=function() return #data end,getSymbolByIndex=function(_,i) reads=reads+1;return data[i+1] end}
local a={getSymbolsAPIv2=function() return api end,zoom=12,getZoomF=function(self) return self.zoom end,
    getCenterWorldX=function() return 10 end,getCenterWorldY=function() return 20 end,
    centerOn=function(self,x,y) self.focus={x=x,y=y} end}
local m={width=800,height=600,mapAPI=a,isVisible=function() return true end,
    _cmlCoverage={close=function() closed=closed+1 end}}
ISWorldMap_instance=m
Clipboard={setClipboard=function(s) clip=s end}
local function click(win,k)
    local b=win.btn[k]
    assert(b.enable~=false,k)
    b.onclick(b.target,b)
end
local function selectRow(w,i)
    local l=w.list
    l.click(l.target,l.items[i].item)
end
local function finish(w)
    for i=1,100 do
        w:update()
        if w.state=="done" then return end
    end
    error("scan failed")
end
local function layout(w)
    assert(w.x>=(m.x or 0) and w.y>=(m.y or 0))
    assert(w.x+w.width<=m.width+(m.x or 0) and w.y+w.height<=m.height+(m.y or 0))
    assert(w.list.height>=2*w.fh)
    for _,b in ipairs(w.children) do
        if b.visible then
            assert(b.x>=0 and b.y>=0 and b.x+b.width<=w.width and b.y+b.height<=w.height)
            if b.title then
                assert(tm:MeasureStringX(nil,b.title)+10<=b.width)
                assert(b.height>=fh+8)
                assert(b.y+b.height<=w.list.y or b.y>=w.list.y+w.list.height)
            end
        end
    end
    local y=0
    for _,item in ipairs(w.list.items) do y=w.list:doDrawItem(y,item,false) end
end
assert(reads==0 and not UI.handleEscape(m))
local oldPause=isGamePaused
isGamePaused=function() return true end
local w=assert(UI.open(m))
assert(w.y>=132 and w.y+w.height<=m.height and w.list.height>=2*fh)
assert(w._cmlFrame.native and w._cmlFrame.spec.session==m and w._cmlFrame.spec.key=="diagnostics.text")
assert(w.btn.summary._cmlSelected and not w.btn.summary.enable and not w.btn.left.enable)
isGamePaused=oldPause
assert(closed==1 and w.state=="running" and reads==0)
w:update()
assert(w.state=="running" and reads<=48)
click(w,"refresh")
assert(w.state=="Cancelled" and not w.job)
local stopped=reads
w:update();assert(reads==stopped)
click(w,"refresh");finish(w);layout(w)
assert(w.stats.personal==1 and w.stats.publicRows==60 and w.stats.listTruncated)
click(w,"middle")
assert(clip and clip:find("personal",1,true) and not clip:find("PUBLIC_",1,true) and not clip:find("public-layer",1,true))
click(w,"symbols");layout(w)
assert(w.pages==5 and w:onMouseWheel(1) and w.list.scroll<0)
click(w,"right");assert(w.page==2 and w.list.scroll==0)
selectRow(w,2);assert(w.slot==1)
layout(w)
assert(UI.handleEscape(m) and w.page==2 and not w.slot and not w.closed)
click(w,"left");assert(w.page==1)
click(w,"overlaps");assert(w.pages==17)
assert(w.btn.overlaps._cmlSelected and w.btn.overlaps.enable and not w.btn.summary._cmlSelected)
w.list:setYScroll(-34)
selectRow(w,2);assert(w.slot==1 and w.btn.right.enable and not a.focus)
local center=a.centerOn
a.centerOn=function() return false end
click(w,"right");assert(not w.resultStrip and w.list.visible and w.slot==1)
a.centerOn=center
click(w,"right")
assert(w.resultStrip and not w.list.visible and m._cmlTextDiagnostics==w and a.focus.x==502 and a.focus.y==420)
assert(w.resultStrip.actions[4]._cmlSelected and not w.resultStrip.actions[3]._cmlSelected)
local blue,orange=0,0
m.drawRect=function(_,x,y,width,height,alpha,r,g,b) if r>b then orange=orange+1 else blue=blue+1 end end
w:update();w:drawLocator();assert(blue==4 and orange>4)
a.zoom=12.5
w:drawLocator();assert(blue==4 and orange>4,"skip old frames after a camera event")
for i=1,4 do w:update() end
w:drawLocator();assert(blue==8 and w.resultStrip and w.stats.viewChanged)
w.resultStrip.actions[3].onclick(w);assert(a.focus.x==501 and w.resultStrip)
assert(w.resultStrip.actions[3]._cmlSelected and not w.resultStrip.actions[4]._cmlSelected)
w.resultStrip.actions[5].onclick(w);assert(w.list.visible and w.list.scroll==-34 and w.slot==1)
do
    local Frame=require("CML_DialogFrame")
    local target=w.target
    m.x,m.y=62,37
    m.buttonPanel={y=550,visible=true}
    w:prerender()
    assert(w.y+w.height<=m.y+m.buttonPanel.y-6)
    assert(Frame.canDrag(w,15,8) and not Frame.canDrag(w,w.width-12,8))
    w.x,w.y,w.moving=92,55,true
    assert(w:onMouseUp())
    local cached=m._cmlPositions["diagnostics.text"]
    assert(cached and cached.x==92 and cached.y==m.y+8)
    click(w,"fold")
    local strip=w.resultStrip
    assert(strip and strip.actions[5].visible and w.y+w.height<m.y+m.buttonPanel.y)
    fh,m.width=34,720
    w:prerender()
    for _,b in ipairs(strip.actions) do
        assert(b.height>=fh+8 and b.x+b.width<=w.width and b.y+b.height<=w.height)
    end
    assert(m._cmlPositions["diagnostics.text"]==cached,"locator must not replace free window position")
    assert(UI.handleEscape(m) and w.target==target and w.slot==1 and w.list.scroll==-34)
    layout(w)
    assert(Theme.preview({uiMode="classic"}))
    w:prerender()
    assert(w:titleBarHeight()==fh+6 and w.nativeDraws>0)
    layout(w)
    Theme.preview(nil)
    fh,m.width,m.x,m.y,m.buttonPanel=28,800,nil,nil,nil
    w:prerender()
    layout(w)
end
local target=w.target
w.list.smoothScrollY,w.list.smoothScrollTargetY=-34,-48
w:onCMLFontChanged()
assert(w.slot==1 and w.list.selected==2 and w.target==target and w.list.scroll==-34)
assert(w.list.scrollHeight>0 and w.list.smoothScrollY==-34 and w.list.smoothScrollTargetY==-48)
selectRow(w,13);assert(not w.boxA and not w.target)
click(w,"next");assert(w.page==2 and w.slot==1)
click(w,"prev");assert(w.page==1 and w.slot==12)
w:close()
assert(w._cmlFrame.disposed and not w._cmlFrame.spec.session)
local doneReads=reads
w:update();assert(reads==doneReads)
w=assert(UI.open(m));finish(w)
assert(w.x==92,"reopen restores a user-dragged position in this map session")
click(w,"symbols");selectRow(w,2)
data[2]=secret;a.focus=nil
click(w,"left")
assert(w.state=="Stale" and not w.job and not a.focus and leaks==0)
for _,item in ipairs(w.list.items) do assert(not item.text:find("PUBLIC_",1,true)) end
data[2]=mark(1)
click(w,"refresh");finish(w)
click(w,"symbols");w:update();assert(w.state=="done")
data[2].isShared=function() return true end
w:update();assert(w.state=="Stale" and not w.job and not w.slot)
for _,item in ipairs(w.list.items) do assert(not item.text:find("PUBLIC_",1,true)) end
data[2]=mark(1)
click(w,"refresh");finish(w)
a.zoom=13
clip=nil;click(w,"middle");assert(clip and w.state=="done")
pending=true;click(w,"refresh");assert(w.state=="Unavailable" and not w.job)
pending=false;click(w,"refresh")
assert(UI.handleEscape(m) and w.closed and not UI.handleEscape(m))
fh=18;m.width=1280;m.height=720
w=assert(UI.open(m));finish(w);layout(w)
click(w,"symbols");selectRow(w,2);click(w,"left")
assert(w.resultStrip and a.focus.x==501)
data[2].isShared=function() return true end
w:update();assert(w.state=="Stale" and not w.resultStrip and not w.target and w.list.visible)
data[2]=mark(1)
data[3].getWorldX=data[2].getWorldX
data[3].getDisplayWidth=function() return 15 end
click(w,"refresh");finish(w);click(w,"overlaps");selectRow(w,2);click(w,"right");w:update()
local outer,inner=0,0
m.drawRect=function(_,x,y,width,height,alpha,r,g,b)
    if r>b then outer=math.max(outer,x+width) else inner=math.max(inner,x+width) end
end
w:drawLocator();assert(outer>inner and inner>70,"same point keeps orange outside a wider blue label")
local badges={}
m.drawText=function(_,label,x,y)
    assert(x>=0 and y>=0 and x<m.width and y<m.height)
    badges[#badges+1]=label
end
w:drawLocator()
assert(#badges==2 and badges[1]~=badges[2],"both targets have distinct corner badges")
w=assert(UI.open(m));ISWorldMap_instance=nil;w:update()
assert(w.closed and not m._cmlTextDiagnostics and protected>0 and leaks==0)
Engine.isDirty,Engine._resolveMapSymbolsAPI=oldDirty,oldResolver
ISWorldMap_instance,ISCollapsableWindow,ISScrollingListBox,ISButton=old.instance,old.window,old.list,old.button
UIFont,getTextManager,getText,Clipboard=old.font,old.tm,old.text,old.clip
print("P6.1 read-only diagnostics UI, paging, privacy, stale data, 800x600/28px and ESC passed")
