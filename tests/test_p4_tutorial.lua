-- Kahlua UI doubles exercise the real controller, theme and keyboard contract.
if package and package.path then package.path="src/CustomMapLabels_Packs/42/media/lua/client/?.lua;src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
UIFont={Small=1}
local height=28
local tm={getFontHeight=function() return height end,MeasureStringX=function(_,f,t) return #t*13 end}
getTextManager=function() return tm end
getText=function(k) return k:gsub("^UI_CML_BoardBar_","") end
local function widget(x,y,w,h)
    local self={x=x,y=y,width=w,height=h,children={}}
    function self:drawRect(x,y,w,h) assert(x>=0 and y>=0 and x+w<=self.width and y+h<=self.height) end
    function self:initialise() end
    function self:instantiate() end
    function self:setVisible(v) self.visible=v end
    function self:setEnable(v) self.enable=v end
    function self:setX(n) self.x=n end
    function self:setY(n) self.y=n end
    function self:setHeight(n) self.height=n end
    function self:setWidth(n) self.width=n end
    function self:addChild(b) self.children[b]=true end
    function self:removeChild(b) assert(self.children[b]);self.children[b]=nil end
    function self:drawText(s,x,y) assert(x+#s*13<=self.width and y+height<=self.height,"text overflow") end
    return self
end
ISPanel={new=function(_,x,y,w,h) return widget(x,y,w,h) end}
ISButton={new=function(_,x,y,w,h,t,owner,fn)
    local b=widget(x,y,w,h);b.title=t;b.target=owner;b.onclick=fn
    assert(#t*13+10<=w,"button overflow "..t)
    return b
end}

local Toolbar=require("CML_CanvasToolbar")
local Tutorial=require("CML_CanvasTutorial")
local c={doc={layers={{id="default",name="Home"}},items={},revision=1},activeLayerId="default",
    selectionCount=function() return 0 end}
local state={controller=c,tool="select",action=function() error("tutorial must not edit the canvas") end}
local map=widget(0,0,800,600)
local bar=Toolbar.open(map,state)
local before=getText
function getText(key)
    if key=="UI_CML_CanvasTutorial_StartA" then return string.rep("A very long introduction. ",30) end
    if key=="UI_CML_CanvasTutorial_ShapeB" then return string.rep("X",300) end
    return before(key)
end
local oldPause,oldUI=isGamePaused,UIManager
isGamePaused=function() return true end
UIManager={isShowPausedMessage=function() return true end}
for _,dims in ipairs({{800,600,34},{800,600,28},{1280,720,18}}) do
    map.width,map.height,height=dims[1],dims[2],dims[3]
    bar:render()
    bar:dispatch("more")
    local dropdown=assert(bar.popup)
    dropdown:dispatch("fileGroup")
    dropdown=dropdown.flyout or dropdown
    local item
    for i=1,dropdown.pages do
        for _,b in ipairs(dropdown.buttons) do if b.key=="tutorial" then item=b end end
        if item then break end
        dropdown:onMouseWheel(1)
    end
    assert(item,"tutorial must be reachable through More")
    item.onclick(dropdown,item)
    local p=assert(bar.popup)
    assert(p.kind=="tutorial" and #p.pages>9 and not Tutorial.open(bar))
    assert(p.x>=0 and p.y>=0 and p.x+p.width<=map.width and p.y+p.height<=map.height)
    assert(p.page==1 and not p.prev.enable and p.next.enable)
    local topics={}
    for i,page in ipairs(p.pages) do
        assert(p.page==i and #page.lines>0)
        assert(p.start+#page.lines*p.line+3+height<=p.next.y)
        topics[page.topic]=true
        p:render();p:onMouseWheel(1)
    end
    assert(#topics==14 and not p.next.enable)
    p.prev.onclick(p,p.prev);assert(p.page==#p.pages-1)
    local close=p.buttons[3];close.onclick(p,close)
    assert(not bar.popup and not Tutorial.close(bar))
    assert(Tutorial.open(bar));close.onclick(p,close);assert(bar.popup)
    assert(Toolbar.key(map,1,false) and Toolbar.key(map,1,true) and not bar.popup)
    assert(c.doc.revision==1 and state.tool=="select")
end
isGamePaused,UIManager=oldPause,oldUI
assert(Tutorial.open(bar) and Tutorial.close(bar))
Toolbar.close(map)
for _ in pairs(map.children) do error("tutorial child leaked") end
print("Canvas tutorial paging, bounds, stale clicks, read-only and Esc passed")
