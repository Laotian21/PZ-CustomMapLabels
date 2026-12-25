-- Real toolbar, runtime, history and store. No filesystem or game input.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local function noop() end
local files,writes,failedWrites={},0,false
function getCurrentSaveName() return "Sandbox/delete" end
function isClient() return false end
function getTimestampMs() return 1700000000000 end
function getModStorage()
    return {exists=function(_,path) return files[path]~=nil end,
        reader=function(_,path)
            local text=files[path]
            return {readLine=function() local v=text;text=nil;return v end,close=noop}
        end,
        writer=function(_,path)
            assert(path:sub(1,7)=="canvas/","foreign write")
            if failedWrites then error("mock storage unavailable") end
            writes=writes+1
            return {write=function(_,raw) files[path]=raw end,close=noop}
        end,
        delete=function(_,path) files[path]=nil;return true end}
end
UIFont={Small=1}
local fh=34
local tm={getFontHeight=function() return fh end,MeasureStringX=function(_,font,t) return #t*12 end}
function getTextManager() return tm end
function getText(k) return k.." long translation" end
local function widget(x,y,w,h)
    local a={x=x,y=y,width=w,height=h,children={},initialise=noop,instantiate=noop,drawRect=noop}
    function a:setX(v) self.x=v end
    function a:setY(v) self.y=v end
    function a:setWidth(v) self.width=v end
    function a:setHeight(v) self.height=v end
    function a:setVisible(v) self.visible=v end
    function a:setEnable(v) self.enable=v end
    function a:setCapture(v) self.captured=v end
    function a:addChild(b) self.children[b]=true end
    function a:removeChild(b) assert(self.children[b]);self.children[b]=nil end
    function a:drawText(t,l,top) assert(l+#t*12<=self.width and top+fh<=self.height) end
    return a
end
ISPanel={new=function(_,x,y,w,h) return widget(x,y,w,h) end}
ISButton={new=function(_,x,y,w,h,title,target,fn)
    assert(#title*12+10<=w,"button overflow")
    local b=widget(x,y,w,h)
    b.title=title
    function b:setTooltip(t) self.tooltip=t end
    function b:click() fn(target,self) end
    return b
end}
ISTextEntryBox={new=function(_,s,x,y,w,h)
    local b=widget(x,y,w,h)
    function b:setText(t) s=t end
    function b:getText() return s end
    b.unfocus=noop
    return b
end}
local R=require("CML_CanvasRuntime")
local ui=widget(30,60,360,480)
ui.mapAPI={zoom=9,getZoomF=function(self) return self.zoom end}
assert(R.open(ui))
local s,bar=ui._cmlCanvasRuntime,ui._cmlCanvasToolbar
local c=s.controller
local doc=c.doc
local function find(p,key,arg)
    for _,b in pairs(p.buttons) do
        if b.key==key and (not arg or b.arg==arg) then return b end
    end
end
local function button(p,key,arg) return assert(find(p,key,arg),key) end
local function check(p)
    assert(p.x>=0 and p.y>=0 and p.x+p.width<=ui.width and p.y+p.height<=ui.height)
    for b in pairs(p.children) do
        assert(b.x>=0 and b.y>=0 and b.x+b.width<=p.width and b.y+b.height<=p.height)
    end
    p:render()
end
local function deleteButton()
    bar:render();check(bar)
    local b=button(bar,"deleteSelected")
    assert(b._cmlRole=="danger")
    return b
end
assert(not find(bar,"deleteSelected"))
for i=1,3 do
    assert(c:create({kind="text",x=i,y=i,text="Item "..i,style={minZoom=6}}))
end
local a,b,d=doc.items[1].id,doc.items[2].id,doc.items[3].id
s:changed();assert(s:save())
local saved=writes
local old=deleteButton()
button(bar,"more"):click()
assert(R.key(ui,1,false) and R.key(ui,1,true) and not bar.popup)
assert(c:setSelection({a}))
old:click();assert(#doc.items==3)
local single=deleteButton()
ui.mapAPI.zoom=3;single:click();assert(#doc.items==3 and not s.dirty)
ui.mapAPI.zoom=9
assert(c:setItemsLocked({a},true) and c:setSelection({a}))
deleteButton():click();assert(#doc.items==3)
assert(c:setItemsLocked({a},false) and c:updateLayer("default",{locked=true}) and c:setSelection({a}))
deleteButton():click();assert(#doc.items==3)
assert(c:updateLayer("default",{locked=false,visible=false}) and c:setSelection({a}))
deleteButton():click();assert(#doc.items==3)
assert(c:updateLayer("default",{visible=true}) and c:setSelection({a}))
deleteButton():click()
assert(#doc.items==2 and s.dirty and writes==saved and doc.items[1].id==b)
assert(s:action("undo") and #doc.items==3 and s:action("redo") and #doc.items==2)
assert(s:action("undo") and s:action("marquee"))
assert(c:setSelection({a,b}))
deleteButton():click();check(bar.popup)
local stale=button(bar.popup,"confirmDelete")
assert(c:setSelection({b,d}))
stale:click();assert(#doc.items==3 and not bar.popup)
deleteButton():click();stale=button(bar.popup,"confirmDelete")
assert(c:updateLayer("default",{name="Updated"}))
stale:click();assert(#doc.items==3 and not bar.popup)
assert(c:setSelection({a,b}))
deleteButton():click();stale=button(bar.popup,"confirmDelete")
assert(R.key(ui,1,false) and R.key(ui,1,true) and not bar.popup)
deleteButton():click();stale:click();assert(bar.popup and #doc.items==3)
ui.mapAPI.zoom=4;button(bar.popup,"confirmDelete"):click()
assert(#doc.items==3 and not bar.popup)
ui.mapAPI.zoom=9
deleteButton():click()
local history=#c.undo
button(bar.popup,"confirmDelete"):click()
assert(#c.undo==history+1 and #doc.items==1 and doc.items[1].id==d and not bar.popup)
assert(s:action("undo") and #doc.items==3 and c:selectionCount()==2)
assert(s:action("redo") and #doc.items==1 and s:save() and writes>saved and not s.dirty)
assert(#require("CML_CanvasStore").openCurrent().doc.items==1)
ui.width,ui.height=1440,900
bar:render()
for _,key in ipairs({"layers","arrange","objects"}) do
    bar:dispatch(key=="layers" and "manageLayers" or key)
    local p=assert(bar.popup)
    check(p)
    if p.entry then
        p.entry:setText("Draft")
        p:onMouseDown(p.entry.x+1,p.entry.y+1);assert(not p.dragging)
        assert(R.key(ui,211,false) and #doc.items==1)
    end
    assert(p:onMouseDown(15,9) and p.captured)
    assert(p:onMouseMoveOutside(5000,5000) and p.x+p.width==ui.width and p.y+p.height==ui.height)
    assert(p:onMouseUpOutside() and not p.captured)
    assert(R.down(ui,10,10) and R.up(ui,10,10) and not s.drag)
    local x,y=p.x,p.y
    if key=="layers" then button(p,"locked"):click();assert(doc.layers[1].locked)
    elseif key=="arrange" then button(p,"grid"):click();assert(s.grid) end
    assert(p.x==x and p.y==y)
    ui.width,ui.height=800,600;bar:render();check(p)
    if p.entry then assert(p.entry:getText()=="Draft") end
    p:onMouseDown(12,8);p:onMouseMove(-5000,-5000);assert(p.x==0 and p.y==0)
    assert(R.key(ui,1,false) and R.key(ui,1,true) and not p.captured and not bar.popup)
    ui.width,ui.height=1440,900;bar:render()
end
-- With the B42 pause notice the old list could only move 8px down, and
-- a redundant "Lower" tooltip obscured the next action in the layer dialog.
local Util=require("CML_Packs_UIUtil")
local Frame=require("CML_DialogFrame")
do
    local map=widget(85,71,1000,700)
    local visible=false
    local toolbar=widget(0,0,1000,90)
    map._cmlCanvasToolbar=toolbar
    function toolbar:avoidRect()
        if visible then return {x=self.x,y=self.y,w=self.width,h=self.height} end
    end
    local function open(owner,key)
        local panel=widget(0,0,1,1)
        Util.dragMapPanel(panel,owner,function() return 42 end,function() return true end,key)
        panel:setWidth(200);panel:setHeight(120)
        Util.placeMapPanel(panel,owner,fh,100,160)
        return panel
    end
    local p=open(map,"layers")
    p:onMouseDown(16,8);p:onMouseMoveOutside(630,-155);p:onMouseUpOutside()
    assert(p.x==730 and p.y==5 and not p.captured)
    p=open(map,"layers")
    assert(p.moved and p.x==730 and p.y==5,"restore map-local drag after reopen")
    p=open(map,"objects")
    assert(not p.moved and p.x==100 and p.y==160,"separate popup positions")
    local other=widget(85,71,1000,700)
    assert(open(other,"layers").x==100,"position escaped map session")
    visible=true
    p=open(map,"layers")
    assert(p.y>=90 and p.y+p.height<=map.height,"restored position covered toolbar")
    map.width,map.height=480,330
    Util.placeMapPanel(p,map,fh,p.x,p.y)
    assert(p.x>=0 and p.x+p.width<=map.width and p.y>=90 and p.y+p.height<=map.height)
    Frame.clearSession(map)
    assert(open(map,"layers").x==100,"map teardown left a stale position")
end
-- The previous drag scenarios intentionally moved every panel to the edge.
-- Start the default paused-layout assertions with a fresh map session.
Frame.clearSession(ui)
ui.width,ui.height,fh=800,600,34
isGamePaused=function() return true end
local oldText=getText
getText=function(k)
    if k=="UI_CML_BoardBar_lower" then return "Lower" end
    if k=="IGUI_GamePaused" then return "Paused" end
    return oldText(k)
end
bar:render()
local _,bottom=Util.pauseBand(ui,fh)
local function shownTip(b)
    assert(b.tooltip and b.tooltip~=b.title)
    local t={visible=true}
    function t:getIsVisible() return self.visible end
    function t:setVisible(v) self.visible=v end
    function t:removeFromUIManager() self.removed=true end
    b.tooltipUI=t
    return t
end
for _,key in ipairs({"layers","arrange","objects"}) do
    bar:dispatch(key=="layers" and "manageLayers" or key)
    local p=assert(bar.popup)
    check(p)
    local x,y=p.x,p.y
    assert(x>=24 and y>=bottom+24 and ui.height-p.height-y>=24,key.." cramped")
    if key=="layers" then
        local lower=button(p,"move",-1)
        assert(lower.title=="Lower" and not lower.tooltip)
        assert(not button(p,"browse",1).tooltip)
        local t=shownTip(button(p,"rename"))
        p:layout()
        assert(t.removed and not t.visible,"relayout left floating hint")
    elseif key=="objects" then
        assert(p.pageSize>=1 and p.statusY>=p.top+p.pageSize*p.row)
    end
    p:onMouseDown(16,8);p:onMouseMove(-20,-20)
    assert(p.x==x-20 and p.y==y-20 and p.captured)
    p:onMouseUpOutside()
    local rect=bar:avoidRect()
    assert(not p.captured and p.x==x-20)
    if y-20<rect.y+rect.h and rect.y+rect.h+6+p.height<=ui.height then
        assert(p.y>=rect.y+rect.h and p.y+p.height<=ui.height,"toolbar covered after release")
    else assert(p.y==y-20) end
    local target=math.min(p.y+40,ui.height-p.height)
    p:onMouseDown(16,8);p:onMouseMove(40,40);p:onMouseUpOutside()
    assert(p.x==x+20 and p.y==target and not p.captured)
    local tip
    for _,b in pairs(p.buttons) do if b.tooltip then tip=shownTip(b);break end end
    assert(R.key(ui,1,false) and R.key(ui,1,true) and not bar.popup)
    assert(not tip or (tip.removed and not tip.visible),"ESC leaked a tooltip")
end
-- An automatic save failure must keep the toolbar and dirty work in place.
assert(c:updateLayer("default",{locked=false}))
assert(c:create({kind="text",x=10,y=20,text="Unsaved on close"}))
s:changed()
bar:render()
local keep=writes
failedWrites=true
button(bar,"close"):click()
bar:render()
assert(ui._cmlCanvasToolbar==bar and s.dirty and writes==keep)
assert(bar.saveButton._cmlRole=="danger" and s.statusKey)
assert(bar.saveButton.tooltip and bar.saveButton.tooltip:find(s.statusKey,1,true))
failedWrites=false
button(bar,"close"):click()
assert(not ui._cmlCanvasToolbar and not s.dirty and writes>keep)
assert(#require("CML_CanvasStore").openCurrent().doc.items==2)
print("R6 toolbar deletion, clipped hints and draggable paused popups passed")
