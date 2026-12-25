-- Kahlua UI doubles exercise the real controller, theme and keyboard contract.
if package and package.path then package.path="src/CustomMapLabels_Packs/42/media/lua/client/?.lua;src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
UIFont={Small=1}
local height=28
local tm={getFontHeight=function() return height end,MeasureStringX=function(_,f,t) return #t*13 end}
getTextManager=function() return tm end
getText=function(k)
    if k=="UI_CML_CanvasProps_undoHint" then return "Undo (Ctrl+Z)" end
    if k=="UI_CML_CanvasProps_redoHint" then return "Redo (Ctrl+Y)" end
    return k:gsub("^UI_CML_BoardBar_","")
end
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
    function box:unfocus() self.blurred=true;self.focused=false end
    function box:isFocused() return self.focused end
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
local state={controller=c,tool="select",sides=6,radius=4,changes=0,grid=false,snap=false,gridStep=10}
function state:beforeLayers() return not self.pending end
function state:configureGrid(key,arg)
    if key=="gridStep" then self.gridStep=arg else self[key]=not self[key] end
    return true
end
function state:arrangeSelection(mode)
    self.lastMode=mode
    return self.controller:arrangeSelection(mode)
end
function state:action(k,arg)
    self.last=k;self.arg=arg
    if k=="changed" then self.changes=self.changes+1
    elseif k=="pencilWidth" then self.pencilWidth=arg
    elseif k=="eraserRadius" then self.radius=arg
    elseif k=="pencilColor" then self.pencilColor=arg
    elseif k=="freehand" then self.tool=k
    elseif k=="radius" then self.radius=self.radius+arg
    elseif k=="whole" then self.whole=not self.whole
    elseif k=="selectedOnly" then self.selectedOnly=not self.selectedOnly
    elseif k=="sides" then self.sides=self.sides+arg
    elseif k=="multi" then self.multi=not self.multi
    elseif k=="smartSnap" or k=="guides" or k=="measure" then self[k]=not self[k]
    elseif k=="marquee" then self.tool=k
    elseif k=="clearSelection" then c:clearSelection()
    elseif k=="text" or k=="line" or k=="rect" or k=="regular" or k=="eraser" or k=="select" or k=="polyline" or k=="polygon" then self.tool=k end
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
local function visit(menu,fn)
    local p=bar.popup
    local function browse(owner)
        for page=1,owner.pages do
            if page>1 then press(owner,"menuNext") end
            check(owner)
            assert(owner.page==page)
            if fn(owner) then return true end
        end
    end
    if menu=="more" then
        for _,k in ipairs({"editGroup","assistGroup","fileGroup"}) do
            press(p,k)
            if browse(p.flyout or p) then return true end
            assert(Toolbar.key(map,1,false) and Toolbar.key(map,1,true) and bar.popup==p)
        end
    else
        if browse(p) then return true end
    end
    assert(Toolbar.key(map,1,false) and Toolbar.key(map,1,true) and not bar.popup)
end
local function reach(k,arg)
    if find(bar,k,arg) then press(bar,k,arg);return end
    for _,menu in ipairs({"more","tools","shapePicker","templates"}) do
        local direct=find(bar,menu)
        local overflow=false
        for _,d in ipairs(bar.more) do if d.key==menu then overflow=true end end
        if direct or overflow then
            if direct then press(bar,menu) else reach(menu) end
            check(bar.popup)
            if visit(menu,function(p)
                if find(p,k,arg) then press(p,k,arg);return true end
            end) then return end
        end
    end
    error("inaccessible "..k)
end
local function checkRows()
    local a,b=assert(bar.primaryRect),assert(bar.secondaryRect)
    assert(b.y-a.y-a.height==6,"wrong gap")
    local avoid=assert(bar:avoidRect())
    for _,r in ipairs({a,b}) do
        local x,y=bar.x+r.x,bar.y+r.y
        assert(math.abs(2*x+r.width-map.width)<=2,"row not centered")
        assert(avoid.x<=x and avoid.y<=y and avoid.x+avoid.w>=x+r.width and avoid.y+avoid.h>=y+r.height)
        assert(Toolbar.contains(map,x+math.floor(r.width/2),y+2))
        assert(Toolbar.contains(map,x,y) and Toolbar.contains(map,x+r.width-1,y+r.height-1))
        assert(not Toolbar.contains(map,x+r.width,y+2) and not Toolbar.contains(map,x-1,y+2))
        if r.x>=2 then assert(not Toolbar.contains(map,x-2,y+2),"transparent margin intercepted map") end
    end
    assert(not Toolbar.contains(map,map.width/2,bar.y+b.y-3),"gap intercepted map")
    assert(#bar:hitRects()==2)
end
local function manageLayers()
    reach("layers")
    local menu=assert(bar.popup)
    check(menu)
    assert(#bar:hitRects()==3 and Toolbar.contains(map,menu.x+2,menu.y+2))
    press(menu,"manageLayers")
    assert(bar.popup and bar.popup.entry)
end
assert(not Toolbar.key(map,1,false) and not Toolbar.contains(map,0,0))
checkRows()
local function available()
    local seen={}
    check(bar)
    for _,b in ipairs(bar.buttons) do seen[b.key]=true end
    for _,key in ipairs({"more","tools","shapePicker","templates"}) do
        if seen[key] then
            reach(key);check(bar.popup)
            visit(key,function(owner)
                for _,b in ipairs(owner.buttons) do seen[b.key]=true end
            end)
        end
    end
    return seen
end
local seen=available()
assert(find(bar,"tools"),"compact toolbar lost the tool menu")
assert(not seen.page and not seen.closePath and not seen.finish)
for _,k in ipairs({"select","text","line","rect","freehand","eraser","undo","redo","properties","back","region","close","save","share","import","multi","marquee","clearSelection","arrange"}) do assert(seen[k],k) end
assert(seen.styles and seen.smartSnap and seen.measure and seen.guides)
reach("smartSnap");reach("measure");reach("guides")
assert(state.smartSnap and state.measure and state.guides)
reach("text");local noteTools=available();assert(noteTools.note and noteTools.number and noteTools.callout)
for _,k in ipairs({"guideList","bracketNote","verticalShop"}) do assert(noteTools[k],k);reach(k) end
reach("line");assert(available().arrow);reach("polyline");reach("select");assert(available().polyline)
reach("rect")
for _,k in ipairs({"square","circle","ellipse","triangle","regular","polygon"}) do assert(available()[k],k) end
reach("select")
state.pending=true;reach("arrange");assert(not bar.popup)
state.pending=false;reach("arrange")
local arrange=bar.popup;check(arrange)
assert(not find(arrange,"arrange","left") and not find(arrange,"arrange","distributeX"))
local oldGrid=find(arrange,"grid")
local snap=find(arrange,"snap")
local captions={}
for _,l in ipairs(arrange.lines) do if l.x then captions[l.text]=l end end
assert(captions.grid.x+captions.grid.limit<oldGrid.x and captions.snap.x>=oldGrid.x+oldGrid.width)
assert(captions.snap.x+captions.snap.limit<snap.x and captions.grid.y==captions.snap.y)
assert(not oldGrid:isSelected() and not snap:isSelected())
state.modal=true;press(arrange,"grid");state.modal=nil
assert(not oldGrid:isSelected() and not state.grid,"rejected switch must stay in sync")
press(arrange,"grid");assert(state.grid and not state.snap)
assert(find(arrange,"grid"):isSelected() and not find(arrange,"snap"):isSelected())
oldGrid.onclick(arrange,oldGrid);assert(state.grid,"old button cannot toggle twice")
press(arrange,"snap");press(arrange,"grid");assert(not state.grid and state.snap)
for _,value in ipairs({1,2,5,10,25,50,100}) do
    press(arrange,"gridStep",value);check(arrange)
    assert(state.gridStep==value and find(arrange,"gridStep",value)._cmlRole=="selected")
end
assert(Toolbar.key(map,1,false) and not bar.popup and Toolbar.key(map,1,true))
reach("multi");assert(state.multi);reach("marquee");assert(state.tool=="marquee")
check(bar);reach("properties");assert(state.last=="properties")
reach("clearSelection");assert(c:selectionCount()==0)
reach("select");reach("multi");assert(not state.multi)
do
    map.width=1920;bar:render();checkRows()
    local expected={select=true,marquee=true,noteBridge=true,properties=true,objects=true}
    for _,b in ipairs(bar.buttons) do
        if b.y>=bar.secondaryRect.y then
            assert(expected[b.key],"unexpected selection command "..b.key)
            expected[b.key]=nil
        end
    end
    for key in pairs(expected) do error("missing selection command "..key) end
    assert(bar.primaryRect.width<map.width-16)
    map.width=360;bar:render()
end
state.conflict=true;bar:render();check(bar)
local reload=assert(find(bar,"reload"));assert(find(bar,"share"))
state.reload={};bar:render();check(bar)
local discard=assert(find(bar,"discard"))
assert(discard.x+discard.width<=reload.x and not find(bar,"reload"))
state.conflict,state.reload=nil,nil;bar:render();assert(not find(bar,"discard"))
reach("polyline");check(bar)
reach("closePath");assert(state.last=="closePath");reach("back");reach("finish")
reach("rect");reach("polygon");assert(not find(bar,"closePath"));check(bar);reach("finish")
reach("regular");reach("sides",1);assert(state.sides==7);check(bar)
reach("sides",-1);assert(state.sides==6)
reach("eraser");reach("whole");reach("selectedOnly");reach("radius",1)
assert(state.tool=="eraser" and state.whole and state.selectedOnly and state.radius==5)
reach("radius",-1);assert(state.radius==4)
manageLayers()
local p=bar.popup;check(p)
assert(Toolbar.contains(map,p.x+1,p.y+1) and Toolbar.key(map,211,false))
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
assert(c:addLayer("target","Target"));assert(c:setActiveLayer("default"));assert(c:setSelection({doc.items[1].id}))
reach("layers");press(bar.popup,"activeLayer","target")
assert(not bar.popup and c.activeLayerId=="target" and doc.items[1].layerId=="default")
reach("layers");press(bar.popup,"activeLayer","default")
assert(not bar.popup and c.activeLayerId=="default")
assert(c:setSelection({doc.items[1].id}))
manageLayers();p=bar.popup;press(p,"browse",1);press(p,"assign")
assert(doc.items[1].layerId=="target" and not find(p,"remove"))
press(p,"browse",-1);press(p,"use");assert(c.activeLayerId=="default" and state.changes==10)
assert(Toolbar.key(map,1,false) and not bar.popup and p.entry.blurred)
assert(Toolbar.key(map,1,true) and not Toolbar.key(map,211,false))
-- The primary already belongs to the destination. The other object must still be assignable.
assert(c:setSelection({doc.items[1].id,doc.items[2].id},doc.items[1].id))
map.width=800;map.height=600;bar:render()
reach("arrange");arrange=bar.popup;check(arrange)
assert(find(arrange,"arrange","left") and not find(arrange,"arrange","distributeX"))
press(arrange,"arrange","left");assert(state.lastMode=="left" and doc.items[2].x==doc.items[1].x)
assert(c:undoOnce() and doc.items[2].x==2)
press(arrange,"arrange","right");assert(arrange.message and doc.items[1].x==1,"stale dialog must refresh")
press(arrange,"dismiss");assert(not bar.popup)
manageLayers();p=bar.popup
if p.layerId~="target" then press(p,"browse",1) end
press(p,"assign");assert(doc.items[1].layerId=="target" and doc.items[2].layerId=="target")
assert(not find(p,"assign") and state.changes==11)
press(p,"dismiss");assert(c:undoOnce() and doc.items[2].layerId=="default")
local source=doc.items[1].id
assert(c:setItemsLocked({source},true) and c:setSelection({source}))
manageLayers();p=bar.popup;press(p,"browse",-1)
assert(p.layerId=="default" and not find(p,"assign"),"a locked item cannot move to an editable layer")
press(p,"dismiss")
assert(c:setItemsLocked({source},false) and c:updateLayer("target",{locked=true}) and c:setSelection({source}))
manageLayers();p=bar.popup;press(p,"browse",-1)
assert(p.layerId=="default" and not find(p,"assign"),"read-only source layer prevents assigning a located item")
press(p,"dismiss")
assert(c:updateLayer("target",{locked=false}))
map.width=1440;map.height=900;height=16;assert(Theme.setPreset("classic_vanilla"));bar:render();check(bar)
assert(bar.mapW==1440 and bar.fontH==16)
for _,key in ipairs({"undo","redo","more","close"}) do
    local b=bar.history[key] or find(bar,key)
    assert(b and b.title==key,"classic text fallback "..key)
end
manageLayers();check(bar.popup);p=bar.popup
p.entry:setText("Travel");press(p,"add");assert(c.activeLayerId~=oldId)
map.onKeyRelease=function() end
p.entry:onOtherKey(1);assert(not map._cmlCanvasEsc and not bar.consume and not bar.popup)
assert(c:create({kind="text",x=20,y=16,text="gamma"}))
local ids={doc.items[1].id,doc.items[2].id,doc.items[3].id}
assert(c:setSelection(ids))
reach("arrange");arrange=bar.popup;check(arrange)
for _,mode in ipairs({"left","centerX","right","top","centerY","bottom","distributeX","distributeY"}) do
    assert(find(arrange,"arrange",mode))
end
press(arrange,"arrange","distributeX")
assert(state.lastMode=="distributeX" and doc.items[2].x==10.5)
press(arrange,"dismiss")
assert(c:setSelection({ids[1],ids[2]}) and c:groupSelected())
assert(c:setSelection(ids));reach("arrange")
assert(find(bar.popup,"arrange","left") and not find(bar.popup,"arrange","distributeX"),"a group counts once")
press(bar.popup,"dismiss")
local Layout=require("CML_TextLayout")
local oldPause,oldUI=isGamePaused,UIManager
isGamePaused=function() return true end
UIManager={isShowPausedMessage=function() return true end}
for _,dims in ipairs({{800,600,34},{1280,800,28},{1920,1080,26}}) do
    map.width,map.height,height=dims[1],dims[2],dims[3]
    bar:render()
    local top,bottom,half=Layout.pauseBand(map,height)
    assert(bar.paused and bottom>map.height/6 and top<map.height/6)
    local all=available()
    assert(bar.history.undo and bar.history.redo and bar.history.undo.tooltip:find("Ctrl+Z",1,true))
    assert(bar.history.redo.tooltip:find("Ctrl+Y",1,true))
    assert(bar.history.redo.enable==(#c.redo>0))
    for _,b in ipairs(bar.buttons) do
        local x,y=bar.x+b.x,bar.y+b.y
        assert(y+b.height<=top or y>=bottom or x+b.width<=map.width/2-half or x>=map.width/2+half,"pause overlap "..b.key)
    end
    assert(all.select and all.arrange and all.share and all.eraser)
    manageLayers();assert(bar.popup.y>=bottom);press(bar.popup,"dismiss")
    reach("arrange");assert(bar.popup.y>=bottom);press(bar.popup,"dismiss")
end
UIManager.isShowPausedMessage=function() return false end
bar:render();assert(not bar.paused)
isGamePaused,UIManager=oldPause,oldUI
map.width,map.height,height=800,600,34
bar:render()
press(bar,"more");local menu=bar.popup
assert(menu.dropdown and menu.y>=bar.y+bar.row)
assert(not Toolbar.outsideDown(map,menu.x+4,menu.y+4) and bar.popup==menu)
assert(Toolbar.outsideDown(map,0,0) and not bar.popup and not Toolbar.outsideDown(map,0,0))
press(bar,"layers");press(bar,"layers");assert(not bar.popup)
manageLayers();p=bar.popup;p.entry:setText("Unsaved")
press(bar,"more");assert(bar.popup==p);press(p,"dismiss")
for _,tool in ipairs({"freehand","eraser"}) do
    reach(tool);check(bar)
    local slider,entry=bar.slider,bar.sizeEntry
    assert(slider and entry and slider.x+slider.width<entry.x and entry.x+entry.width<=bar.width)
    entry.focused=true;assert(Toolbar.key(map,44,false))
    entry:setText("73");map.width=map.width+25;bar:render()
    assert(bar.slider==slider and bar.sizeEntry==entry and entry.focused and entry:getText()=="73")
    entry:onCommandEntered();assert(state.arg==73 and not entry.focused)
    entry:setText("129");entry:onLostFocus();assert(entry:getText()=="73")
    slider:onMouseDown(slider.width);assert(state.arg==128)
    assert(Toolbar.contains(map,0,0),"dragging slider must capture transparent map space")
    slider.getMouseX=function() return -20 end
    slider:onMouseMoveOutside();assert(state.arg==1);slider:onMouseUpOutside();assert(not slider.dragging)
    assert(not Toolbar.contains(map,0,0),"released slider must restore map access")
    assert(state.last==(tool=="freehand" and "pencilWidth" or "eraserRadius"))
    if tool=="freehand" then
        state.drawSample={kind="line",style={width=4.5}};state.pencilWidth=nil;bar:render()
        assert(entry:getText()=="4.5")
        entry.focused=true;entry:setText("17");press(bar,"more")
        assert(state.pencilWidth==17 and not entry.focused);press(bar,"more")
    end
end
Toolbar.close(map)
for _ in pairs(map.children) do error("toolbar child leaked") end
assert(not Toolbar.contains(map,0,0))
-- On first open B42 can return a queued texture. Keep Undo legible while
-- loading, and switch to the glyph without changing the clickable area.
local oldButton,oldTexture,oldTime=ISButton.new,getTexture,getTimestampMs
local now,ready,texts,draws=1000,false,0,0
function getTimestampMs() return now end
function getTexture(path)
    if path=="media/ui/cml/icons/16/undo.png" then
        return {isReady=function() return ready end}
    end
end
function ISButton:new(...)
    local b=oldButton(self,...)
    function b:render() texts=texts+1 end
    function b:drawTextureScaled() draws=draws+1 end
    return b
end
map.width,map.height,height=1440,900,16
assert(Theme.setPreset("obsidian"))
bar=Toolbar.open(map,state)
local undo=bar.history.undo
local ux,uw=undo.x,undo.width
assert(undo.title=="undo")
undo:render();assert(texts==1 and draws==0)
now=1300;ready=true
bar:render();undo:render()
assert(draws==1 and texts==1 and undo==bar.history.undo and undo.x==ux and undo.width==uw)
Toolbar.close(map)
-- With all themed assets available the short row uses the same real
-- actions as the overflow menu, with a gap before the destructive button.
now=2000
function getTexture(path) return {path=path} end
local icons={}
function ISButton:new(...)
    local b=oldButton(self,...)
    function b:render() end
    function b:drawTextureScaled(texture) icons[self.key]=texture.path end
    return b
end
map.width,map.height,height=1920,1080,28
state.tool="select"
assert(c:setSelection({doc.items[1].id}))
bar=Toolbar.open(map,state)
check(bar)
local delete
for _,b in ipairs(bar.buttons) do
    b:render()
    if b.key=="deleteSelected" then delete=b end
end
checkRows()
assert(delete and delete._cmlRole=="danger" and delete.x+delete.width<=bar.secondaryRect.x+bar.secondaryRect.width)
assert(delete.title:find("(1)",1,true))
for _,b in ipairs(bar.buttons) do
    if b.y==delete.y and b~=delete then assert(b.x+b.width<=delete.x-12) end
end
for key,name in pairs({deleteSelected="trash",properties="edit",objects="objects",lockItems="lock"}) do
    assert(icons[key] and icons[key]:find("/"..name..".png",1,true),key)
end
state.tool="regular";bar:render();check(bar)
bar.sizeEntry:setText("37");bar.sizeEntry:onCommandEntered();assert(state.sides==37)
bar.sizeEntry:setText("2");bar.sizeEntry:onLostFocus();assert(state.sides==37 and bar.sizeEntry:getText()=="37")
state.tool="freehand";bar:render()
bar.sizeEntry:setText("4.75");bar.sizeEntry:onLostFocus();assert(state.pencilWidth==4.75)
local colors={}
for _,b in ipairs(bar.buttons) do
    if b.key=="quickColor" then colors[#colors+1]=b end
end
assert(#colors==5 and find(bar,"styles"))
for i,b in ipairs(colors) do
    assert(Toolbar.contains(map,bar.x+b.x+b.width/2,bar.y+b.y+b.height/2))
    for j=1,i-1 do
        local q=colors[j]
        assert(q.arg.r~=b.arg.r or q.arg.g~=b.arg.g or q.arg.b~=b.arg.b)
    end
end
colors[3].onclick(bar,colors[3]);assert(state.pencilColor==colors[3].arg)
local entry=bar.sizeEntry
entry.focused=true;entry:setText("17.25")
assert(Toolbar.key(map,1,false) and Toolbar.key(map,1,true))
assert(not entry.focused and entry:getText()=="4.75" and state.pencilWidth==4.75)
state.tool="polyline";state.pen={points={{x=1,y=2},{x=3,y=4}}};bar:render()
assert(bar.vertices==2 and find(bar,"finish") and find(bar,"closePath") and find(bar,"back"))
local count
for _,b in ipairs(bar.buttons) do if b.key=="vertices" then count=b;break end end
assert(count and count.title:find("2",1,true) and not count.enable)
state.pen.points[3]={x=5,y=6};bar:render();assert(bar.vertices==3)
state.pen=nil
for key=2,7 do assert(not Toolbar.key(map,key,false),"number keys must stay available to the map") end
state.statusKey="UI_CML_Canvas_Saved";state.saveStatusKey=state.statusKey;state.saveAttempt=1;bar:render()
assert(bar.saveButton.title==state.statusKey and bar.saveButton._cmlRole=="primary")
now=3799;state.saveAttempt=2;bar:render();assert(bar.saveButton.title==state.statusKey)
now=3800;bar:render();assert(bar.saveButton.title==state.statusKey)
now=5598;bar:render();assert(bar.saveButton.title==state.statusKey)
now=5599;bar:render();assert(bar.saveButton.title=="save")
state.statusKey="UI_CML_Canvas_SaveFailed";state.saveStatusKey=state.statusKey;state.saveAttempt=3;bar:render()
state.statusKey=nil;bar:render()
now=10000;bar:render()
assert(bar.saveButton.title==state.saveStatusKey and bar.saveButton._cmlRole=="danger")
state.saveStatusKey=nil;bar:render()
local labeledWidth=bar.saveButton.width
local labeledRow=bar.primaryRect.width
assert(not Theme.getCanvasIconMode());reach("iconMode");assert(Theme.getCanvasIconMode())
local compactReady=false
local labelFallback,compactIcon=0,0
local rects={}
function getTexture(path)
    return {path=path,isReady=function() return compactReady end}
end
function ISButton:new(...)
    local b=oldButton(self,...)
    function b:drawRect(x,y,w,h)
        if h==2 then rects[self.key]={x=x,y=y,w=w,h=h} end
    end
    function b:render() if self.key=="save" then labelFallback=labelFallback+1 end end
    function b:drawTextureScaled(texture,x,y,w,h)
        if texture.path:find("/save.png",1,true) then
            assert(math.abs(2*x+w-self.width)<=1 and math.abs(2*y+h-self.height)<=1)
            compactIcon=compactIcon+1
        end
    end
    return b
end
Toolbar.close(map)
now=12000;bar=Toolbar.open(map,state);assert(Theme.getCanvasIconMode())
local save=bar.saveButton
assert(save.width==save.height and save.width<labeledWidth and bar.primaryRect.width<labeledRow)
assert(save.title~="" and #save.title*13+10<=save.width)
assert(save.tooltip and save.tooltip:find("save",1,true))
local active=assert(find(bar,"polyline"))
for _,key in ipairs({"select","text","polyline","rect","freehand","eraser","undo","redo","more","save","close"}) do
    for _,b in ipairs(bar.buttons) do
        if b.key==key and b.y==save.y then
            assert(b.width==save.width and b.height==save.height,"inconsistent compact button "..key)
            b:prerender()
            if b~=active then assert(not rects[b.key],"inactive tool has an underline "..key) end
        end
    end
end
local underline=assert(rects[active.key],"active tool underline missing")
assert(underline.y+underline.h==active.height-2 and math.abs(2*underline.x+underline.w-active.width)<=1)
local x,y,w,h=save.x,save.y,save.width,save.height
local absX,absY=bar.x+x+w/2,bar.y+y+h/2
assert(Toolbar.contains(map,absX,absY));save:render();assert(labelFallback==1 and compactIcon==0)
now=12300;compactReady=true;bar:render();bar.saveButton:render()
assert(labelFallback==1 and compactIcon==1)
save=bar.saveButton
assert(save.x==x and save.y==y and save.width==w and save.height==h)
assert(bar.x+x+w/2==absX and bar.y+y+h/2==absY and Toolbar.contains(map,absX,absY))
reach("iconMode");assert(not Theme.getCanvasIconMode())
Toolbar.close(map)
ISButton.new,getTexture,getTimestampMs=oldButton,oldTexture,oldTime
print("test_p4_toolbar: all assertions passed")
