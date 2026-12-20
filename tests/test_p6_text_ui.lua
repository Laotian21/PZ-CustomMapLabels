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
    assert(w.x+w.width<=m.width and w.y+w.height<=m.height)
    assert(w.list.height>=2*w.fh)
    for _,b in ipairs(w.children) do
        assert(b.x>=0 and b.y>=0 and b.x+b.width<=w.width and b.y+b.height<=w.height)
        if b.title then assert(tm:MeasureStringX(nil,b.title)+10<=b.width) end
    end
    local y=0
    for _,item in ipairs(w.list.items) do y=w.list:doDrawItem(y,item,false) end
end
assert(reads==0 and not UI.handleEscape(m))
local oldPause=isGamePaused
isGamePaused=function() return true end
local w=assert(UI.open(m))
assert(w.y>=132 and w.y+w.height<=m.height and w.list.height>=2*fh)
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
selectRow(w,4);assert(w.slot==1 and w.btn.right.enable)
click(w,"right")
assert(w.closed and w.removed and not m._cmlTextDiagnostics and a.focus.x==502 and a.focus.y==420)
local doneReads=reads
w:update();assert(reads==doneReads)
w=assert(UI.open(m));finish(w)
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
clip=nil;click(w,"middle");assert(not clip and w.state=="Stale")
pending=true;click(w,"refresh");assert(w.state=="Unavailable" and not w.job)
pending=false;click(w,"refresh")
assert(UI.handleEscape(m) and w.closed and not UI.handleEscape(m))
fh=18;m.width=1280;m.height=720
w=assert(UI.open(m));finish(w);layout(w)
click(w,"symbols");selectRow(w,2);click(w,"left")
assert(w.closed and a.focus.x==501)
w=assert(UI.open(m));ISWorldMap_instance=nil;w:update()
assert(w.closed and not m._cmlTextDiagnostics and protected>0 and leaks==0)
Engine.isDirty,Engine._resolveMapSymbolsAPI=oldDirty,oldResolver
ISWorldMap_instance,ISCollapsableWindow,ISScrollingListBox,ISButton=old.instance,old.window,old.list,old.button
UIFont,getTextManager,getText,Clipboard=old.font,old.tm,old.text,old.clip
print("P6.1 read-only diagnostics UI, paging, privacy, stale data, 800x600/28px and ESC passed")
