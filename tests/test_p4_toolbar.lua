-- Kahlua UI doubles exercise the real controller, theme and keyboard contract.
if package and package.path then package.path="src/CustomMapLabels_Packs/42/media/lua/client/?.lua;src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
UIFont={Small=1}
local height=28
local tm={getFontHeight=function() return height end,MeasureStringX=function(_,f,t) return #t*13 end}
getTextManager=function() return tm end
getText=function(k) return k:gsub("^UI_CML_BoardBar_","") end
local function widget(x,y,w,h)
    local self={x=x,y=y,width=w,height=h,children={}}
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
ISTextEntryBox={new=function(_,s,x,y,w,h)
    local box=widget(x,y,w,h)
    function box:unfocus() self.blurred=true end
    function box:setText(v) self.text=v end
    function box:getText() return self.text end
    return box
end}
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local Toolbar=require("CML_CanvasToolbar")
local Theme=require("CML_Theme")
local doc=assert(Model.new("toolbar"))
local c=assert(Controller.new(doc))
assert(c:create({kind="text",x=1,y=2,text="alpha"}))
assert(c:create({kind="text",x=2,y=3,text="beta"}))
local state={controller=c,tool="select",sides=6,radius=4,changes=0}
function state:action(k,arg)
    self.last=k;self.arg=arg
    if k=="changed" then self.changes=self.changes+1
    elseif k=="radius" then self.radius=self.radius+arg
    elseif k=="whole" then self.whole=not self.whole
    elseif k=="selectedOnly" then self.selectedOnly=not self.selectedOnly
    elseif k=="sides" then self.sides=self.sides+arg
    elseif k=="regular" or k=="eraser" or k=="select" or k=="polyline" or k=="polygon" then self.tool=k end
end
local map=widget(120,50,360,480)
local bar=Toolbar.open(map,state)
local function check(p)
    assert(p.x>=0 and p.y>=0 and p.x+p.width<=map.width and p.y+p.height<=map.height,"window bounds")
    for i,b in ipairs(p.buttons) do
        assert(b.x>=0 and b.y>=0 and b.x+b.width<=p.width and b.y+b.height<=p.height,"button bounds")
        for j=1,i-1 do
            local a=p.buttons[j]
            assert(a.x+a.width<=b.x or b.x+b.width<=a.x or a.y+a.height<=b.y or b.y+b.height<=a.y,"overlap")
        end
    end
    p:render()
end
local function find(p,k,arg)
    for _,b in ipairs(p.buttons) do if b.key==k and b.arg==arg and b.enable~=false then return b end end
end
local function press(p,k,arg)
    local b=assert(find(p,k,arg),"missing "..k);b.onclick(p,b)
end
local function reach(k,arg)
    for i=1,bar.pages do
        if find(bar,k,arg) then press(bar,k,arg);return end
        press(bar,"page",1)
    end
    error("inaccessible "..k)
end
assert(not Toolbar.key(map,1,false) and Toolbar.contains(map,bar.x,bar.y) and not Toolbar.contains(map,0,0))
local seen={}
assert(bar.pages>1)
for i=1,bar.pages do
    check(bar)
    for _,b in ipairs(bar.buttons) do seen[b.key]=true end
    press(bar,"page",1)
end
for _,k in ipairs({"select","text","note","line","arrow","polyline","polygon","rect","square","circle","ellipse","triangle","regular","freehand","eraser","undo","redo","properties","back","region","close","save","share","import"}) do assert(seen[k],k) end
assert(not seen.closePath and not seen.finish)
state.conflict=true;bar:render();check(bar)
local reload=assert(find(bar,"reload"));assert(find(bar,"share"))
state.reload={};bar:render();check(bar)
local discard=assert(find(bar,"discard"))
assert(discard.x+discard.width<=reload.x and not find(bar,"reload"))
state.conflict,state.reload=nil,nil;bar:render();assert(not find(bar,"discard"))
reach("polyline");assert(bar.page==1);check(bar)
reach("closePath");assert(state.last=="closePath");reach("back");reach("finish")
reach("polygon");assert(bar.page==1 and not find(bar,"closePath"));check(bar);reach("finish")
reach("regular");assert(bar.page==1);reach("sides",1);assert(state.sides==7);check(bar)
reach("sides",-1);assert(state.sides==6)
reach("eraser");reach("whole");reach("selectedOnly");reach("radius",1)
assert(state.tool=="eraser" and state.whole and state.selectedOnly and state.radius==5)
reach("radius",-1);assert(state.radius==4)
press(bar,"layers")
local p=bar.popup;check(p)
assert(Toolbar.contains(map,0,0) and Toolbar.key(map,211,false))
local previous=state.last;press(bar,"close");assert(state.last==previous)
p.entry:setText("   ");press(p,"add");assert(p.message and #doc.layers==1)
p.entry:setText("Notes");press(p,"add");assert(#doc.layers==2 and doc.layers[2].name=="Notes")
p.entry:setText("Travel");press(p,"rename");assert(doc.layers[2].name=="Travel")
press(p,"locked");assert(doc.layers[2].locked and not find(p,"remove"));press(p,"locked")
press(p,"visible");assert(not doc.layers[2].visible);press(p,"visible")
press(p,"move",-1);assert(doc.layers[1].name=="Travel");press(p,"move",1)
local oldId=doc.layers[2].id
press(p,"remove");assert(#doc.layers==1 and c.activeLayerId=="default")
press(p,"object",1);press(p,"locate");assert(not bar.popup and state.last=="locate" and state.arg==doc.items[2].id)
assert(c:addLayer("target","Target"));assert(c:setActiveLayer("default"));c.selectedId=doc.items[1].id
press(bar,"layers");p=bar.popup;press(p,"browse",1);press(p,"assign")
assert(doc.items[1].layerId=="target" and not find(p,"remove"))
press(p,"browse",-1);press(p,"use");assert(c.activeLayerId=="default" and state.changes==10)
assert(Toolbar.key(map,1,false) and not bar.popup and p.entry.blurred)
assert(Toolbar.key(map,1,true) and not Toolbar.key(map,211,false))
map.width=1440;map.height=900;height=16;assert(Theme.setPreset("classic_vanilla"));bar:render();check(bar)
assert(bar.mapW==1440 and bar.fontH==16)
press(bar,"layers");check(bar.popup);p=bar.popup
p.entry:setText("Travel");press(p,"add");assert(c.activeLayerId~=oldId)
map.onKeyRelease=function() end
p.entry:onOtherKey(1);assert(not map._cmlCanvasEsc and not bar.consume and not bar.popup)
Toolbar.close(map)
for _ in pairs(map.children) do error("toolbar child leaked") end
assert(not Toolbar.contains(map,0,0))
print("test_p4_toolbar: all assertions passed")
