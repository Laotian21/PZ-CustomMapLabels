if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local ms={files={},writes=0}
function getModStorage() return ms end
function ms:exists(path) return self.files[path]~=nil end
function ms:reader(path)
    local raw=self.files[path]
    return {readLine=function() local t=raw;raw=nil;return t end,close=function() end}
end
function ms:writer(path)
    self.writes=self.writes+1
    return {write=function(_,text)
        if ms.fault then ms.files[path]="{";error("disk full") end
        ms.files[path]=text
    end,close=function() end}
end
UIFont={Small="Small"}
function getText(k) return k end
local size=32
function isGamePaused() return true end
function getTextManager() return {getFontHeight=function() return size end,MeasureStringX=function(_,_,str) return #str*size/2 end} end
local function noop() end
ISPanel={initialise=noop,instantiate=noop,drawText=noop}
function ISPanel:new(x,y,w,h)
    return setmetatable({x=x,y=y,width=w,height=h,children={}},{__index=self})
end
function ISPanel:addChild(b) self.children[b]=true end
function ISPanel:removeChild(b) self.children[b]=nil end
function ISPanel:setCapture(b) self.capture=b end
function ISPanel:setVisible(b) self.visible=b end
function ISPanel:setX(v) self.x=v end
function ISPanel:setY(v) self.y=v end
function ISPanel:setWidth(v) self.width=v end
function ISPanel:setHeight(v) self.height=v end
function ISPanel:drawRect(x,y,w,h)
    assert(x>=0 and y>=0 and w>=0 and h>=0 and x+w<=self.width+.1 and y+h<=self.height+.1)
end
ISPanel.drawRectBorder=ISPanel.drawRect
ISButton={}
function ISButton:new(x,y,w,h,title,owner,fn)
    local b=ISPanel:new(x,y,w,h)
    function b:setTitle(v) self.title=v end
    function b:click() fn(owner,self) end
    return b
end
ISTextEntryBox={}
function ISTextEntryBox:new(title,x,y,w,h)
    local b=ISPanel:new(x,y,w,h)
    function b:setText(v) self.value=v end
    function b:getInternalText() return self.value end
    b.unfocus=noop
    return b
end
local P=require("CML_Palette")
local Style=require("CML_Style")
local Json=require("CML_JsonCodec")
local map=ISPanel:new(0,0,800,600)
local initial={r=.3456789,g=.2,b=.6,a=.3747382}
local function layout(p)
    p:prerender()
    assert(p.y>=130 and p.x>=0 and p.x+p.width<=map.width and p.y+p.height<=map.height)
    for b in pairs(p.children) do p:drawRect(b.x,b.y,b.width,b.height) end
    for _,z in ipairs(p.zones) do
        assert(z.w>0 and z.h>0 and z.y+z.h<=p.hexBox.y)
        p:drawRect(z.x,z.y,z.w,z.h)
    end
end
local defaults=P.list("common")
assert(#defaults==10 and defaults[1]=="#F59E0B" and defaults[10]=="#111827")
assert(#P.list("recent")==0 and ms.writes==0)
assert(P.parse(" #Ab12CD00 ").a==0 and not P.parse("#000") and not P.parse("zzzzzz"))
local called,closed=0,0
local p=P.open(map,{color=initial,title="Palette",onApply=function(c)
    called=called+1
    assert(c.r==initial.r and c.a==128/255 and closed==0)
    return called>1
end,onClose=function(panel)
    assert(not map.children[panel] and not panel.capture)
    closed=closed+1
end})
layout(p)
assert(#p.zones==13 and map.children[p])
p.hexBox:setText("INVALID")
assert(not p:apply() and p.invalid and not p.closed and called==0)
p.hexBox:setText(Style.hex(initial).."80")
assert(not p:apply() and not p.closed and ms.writes==0)
assert(p:apply() and p.closed and called==2 and closed==1 and #P.list("recent")==1)
p:closePanel();assert(closed==1)
local inherited
p=P.open(map,{color=initial,onInherit=function() inherited=true end})
layout(p)
local chip=p.zones[4]
assert(p:onMouseDown(chip.x+1,chip.y+1))
assert(Style.hex(p.color)=="#F59E0B" and p.color.a==initial.a)
p.Inherit:click()
assert(inherited and p.closed and ms.writes==1)
p=P.open(map,{color=initial})
layout(p)
local sv=p.zones[1]
assert(p:onMouseDown(sv.x,sv.y) and p.capture)
assert(p:key(1) and not p.capture and p.closed and ms.writes==1)
size=16
p=P.open(map,{color=initial,alpha=false})
layout(p)
p.hexBox:setText("#AABBCCDD")
assert(not p:apply() and p.invalid)
p.hexBox:setText("#112233")
assert(p:apply() and initial.r==.3456789 and initial.a==.3747382)
for i=1,10 do P.remember(Style.parseRGB(defaults[i])) end
local list=P.list("recent")
assert(#list==8 and list[1]==defaults[10] and list[8]==defaults[3])
list[1]="bad"
P.remember(Style.parseRGB(defaults[4]))
assert(P.list("recent")[1]==defaults[4] and P.list("recent")[2]==defaults[10])
local writes=ms.writes
P.remember(Style.parseRGB(defaults[4]))
assert(ms.writes==writes)
local best,path
for file,raw in pairs(ms.files) do
    local d=Json.decode(raw)
    if not best or d.generation>best.generation then best,path=d,file end
end
assert(best.colors[1]==defaults[4] and #best.colors==8)
ms.fault=true
P.remember(Style.parseRGB(defaults[1]))
assert(P.list("recent")[1]==defaults[1] and Json.decode(ms.files[path]).generation==best.generation)
P.remember(Style.parseRGB(defaults[2]))
assert(ms.writes==writes+1 and P.list("recent")[1]==defaults[2])
if package and package.loaded then
    package.loaded.CML_Palette=nil
    local fresh=require("CML_Palette")
    assert(fresh.list("recent")[1]==defaults[4])
    fresh.remember(Style.parseRGB("#AABBCC"))
    assert(ms.writes==writes+1 and fresh.list("recent")[1]=="#AABBCC")
end
print("P3.23 shared palette OK")
