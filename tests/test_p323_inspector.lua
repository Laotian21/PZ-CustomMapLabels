if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
function getText(k)
    if k=="UI_CML_CanvasProps_KeepColor" then return "Keep color" end
    if k=="UI_CML_CanvasProps_Done" then return "Done" end
    return k
end
local fh=28
function getTextManager() return {getFontHeight=function() return fh end,MeasureStringX=function(_,font,s) return #s*12 end} end
local function noop() end
ISPanel={initialise=noop,instantiate=noop,drawText=noop}
function ISPanel:new(x,y,w,h)
    return setmetatable({x=x,y=y,width=w,height=h,children={},visible=true},{__index=self})
end
function ISPanel:addChild(child) self.children[child]=true end
function ISPanel:removeChild(child) self.children[child]=nil end
function ISPanel:setVisible(b) self.visible=b end
function ISPanel:setCapture(b) self.captured=b end
function ISPanel:setScrollHeight(h) self.total=h end
function ISPanel:getMouseX() return self.mx end
function ISPanel:getMouseY() return self.my end
function ISPanel:drawRect(x,y,width,height)
    assert(x>=-6 and y>=-6 and x+width<=self.width+6 and y+height<=self.height+6 and width>=0 and height>=0)
end
ISPanel.drawRectBorder=ISPanel.drawRect
ISButton={}
function ISButton:new(x,y,w,h,title,target,fn)
    local b=ISPanel:new(x,y,w,h)
    b.title=title
    function b:setTitle(t) self.title=t end
    function b:setTooltip(t) self.tooltip=t end
    function b:click() fn(target,self) end
    return b
end
ISTextEntryBox={}
function ISTextEntryBox:new(title,x,y,w,h)
    local b=ISPanel:new(x,y,w,h)
    b.value=title
    b.setMultipleLine,b.setMaxLines,b.setMaxTextLength=noop,noop,noop
    function b:setText(v) self.value=v end
    function b:getInternalText() return self.value end
    function b:focus() self.focused=true end
    function b:unfocus() self.focused=false end
    return b
end
local Props=require("CML_CanvasProperties")
local Controller=require("CML_CanvasController")
local Model=require("CML_CanvasModel")
local changes=0
function ISPanel:setX(x) self.x=x end
function ISPanel:setY(y) self.y=y end
function ISPanel:setWidth(v) self.width=v;changes=changes+1 end
function ISPanel:setHeight(v) self.height=v end
function ISPanel:getYScroll() return self.scroll or 0 end
function ISPanel:setYScroll(v) self.scroll=math.min(0,math.max(v,self.height-(self.total or self.height))) end
local ui=ISPanel:new(0,0,1300,800)
local api={zoom=8,scale=2}
function api:getZoomF() return self.zoom end
function api:worldToUIX(x,y) return self.scale*x end
function api:worldToUIY(x,y) return self.scale*y end
function api:uiToWorldX(x,y) return x/self.scale end
function api:uiToWorldY(x,y) return y/self.scale end
ui.mapAPI=api
ui.drawTextZoomed,ui.drawPolygon=noop,noop
local c=assert(Controller.new(Model.new("inspector")))
local changed,closed=0,0
local function open(draft)
    local ok,w=Props.open(ui,c,function(value)
        closed=closed+1
        if value then changed=changed+1 end
    end,draft)
    assert(ok)
    w.onChange=function() changed=changed+1 end
    w:prerender();w:render()
    return w
end
local function click(w,key) w.buttons[key]:click() end
local draft={kind="note",x=100,y=100,text="",leader={x=80,y=65},layerId="default"}
local w=open(draft)
assert(#w.tabs==4 and w.tab=="Basic" and w.boxes.text.visible and not w.boxes.stroke.visible)
assert(w.preview and w.preview.item.text=="+" and w.boxes.text.value=="")
assert(not Props.mapDown(ui,500,500) and not Props.mapDown(ui,200,200,true))
assert(Props.mapDown(ui,200,200) and Props.mapActive(ui))
assert(Props.mapMove(ui,220,230) and w.preview.item.x==110 and w.preview.item.leader.y==80)
assert(#c.doc.items==0 and #c.undo==0 and draft.x==100)
assert(Props.key(ui,1,false) and not Props.mapActive(ui) and w.preview.item.x==100)
assert(Props.mapDown(ui,200,200) and Props.mapUp(ui,220,230))
assert(tonumber(w.boxes.x.value)==110 and tonumber(w.boxes.leaderY.value)==80)
click(w,"Apply")
assert(Props.isOpen(ui) and #c.doc.items==0 and #c.undo==0)
w.boxes.text:setText("A\nB");w:render()
click(w,"tabLayout")
assert(not w.boxes.text.visible and not w.buttons.rowEdit1.visible and w.boxes.wrapWidth.visible)
click(w,"tabEffects")
assert(w.buttons.shadow.visible and not w.boxes.wrapWidth.visible and not w.boxes.x.visible)
click(w,"tabPosition")
assert(w.boxes.x.visible and w.boxes.minZoom.visible and w.buttons.matchPerspective.visible)
local Theme=require("CML_Theme")
for _,id in ipairs({"obsidian","atlas_dark","atlas_light","stealth","classic_vanilla"}) do
    assert(Theme.preview(id=="classic_vanilla" and {uiMode="classic"} or {uiMode="modern",modernTheme=id}))
    w:prerender();w:render();w.body:paintContent()
    assert(w.tab=="Position" and w.boxes.x.visible and w.boxes.text.value=="A\nB")
    for _,tab in ipairs(w.tabs) do
        local b=w.buttons["tab"..tab]
        assert(b.visible and b.x>=0 and b.x+b.width<=w.width and b.y+b.height<w.body.y)
    end
end
assert(Theme.preview(nil));w:prerender()
local originalHeight=w.height
click(w,"mini")
assert(w.mini and not w.body.visible and not w.buttons.tabPosition.visible and w.height<originalHeight)
assert(Props.mapDown(ui,220,230) and Props.mapUp(ui,240,250))
assert(#c.doc.items==0 and w.boxes.text.value=="A\nB" and draft.leader.y==65)
ui.width,ui.height,fh=680,560,32
w:prerender();w:render()
assert(w.mini and w.height<=w.rh*2+2 and not w.buttons.Apply.visible)
click(w,"mini")
assert(not w.mini and w.body.visible and w.tab=="Position" and w.buttons.Apply.visible)
click(w,"Apply")
assert(#c.doc.items==1 and #c.undo==1 and c:selected().x==120 and c:selected().leader.y==90)
assert(c:selected().text=="A\nB" and changed==1 and closed==1)
local note=c:selected()
assert(c:create({kind="rect",x1=25,y1=25,x2=60,y2=60,style={width=2}}))
local shape=c:selected()
w=open()
assert(#w.tabs==2 and not w.buttons.tabEffects)
local undo,rev=#c.undo,c.doc.revision
assert(Props.mapDown(ui,50,50) and Props.mapMove(ui,90,80))
assert(c:selected()==shape and w.preview.item.x1==45 and #c.undo==undo and not c.gesture)
assert(Props.mapCancel(ui) and not Props.mapActive(ui) and not w.preview)
assert(Props.mapDown(ui,50,50) and not Props.mapUp(ui,60,60,true) and c.doc.revision==rev)
assert(Props.mapDown(ui,50,50) and Props.mapUp(ui,51,51) and #c.undo==undo)
assert(Props.mapDown(ui,50,50) and Props.mapUp(ui,90,80))
assert(#c.undo==undo+1 and changed==2 and c:selected().x1==45 and tonumber(w.boxes.y2.value)==75)
click(w,"undo");assert(c:selected().x1==25 and tonumber(w.boxes.y2.value)==60)
click(w,"redo");assert(c:selected().x1==45)
assert(Props.mapDown(ui,240,250) and c:selected().id==note.id and closed==1)
w=ui._cmlCanvasProps
assert(w.isText and Props.mapUp(ui,280,290) and c:selected().x==140 and c:selected().leader.y==110)
assert(w.source==c:selected() and tonumber(w.boxes.x.value)==140 and #c.undo==undo+2)
local prev=c:selected()
assert(Props.mapDown(ui,280,290))
c.doc.layers[1].locked=true
assert(not Props.mapUp(ui,300,300) and c:selected()==prev and not Props.mapActive(ui))
c.doc.layers[1].locked=nil
assert(Props.mapDown(ui,280,290))
local replacement=Model.clone(prev);replacement.text="external"
c.doc.items[1]=replacement;c.doc.revision=c.doc.revision+1
assert(not Props.mapUp(ui,320,320) and c.doc.items[1]==replacement and not w.preview)
Props.close(ui)
replacement.groupId="group"
c.doc.items[2].groupId="group"
w=open()
assert(not Props.mapDown(ui,280,290) and not Props.mapDown(ui,90,80))
Props.close(ui)
assert(c:selectObjects({replacement.id},replacement.id))
w=open()
assert(Props.mapBlocked(ui) and not Props.mapDown(ui,280,290))
Props.close(ui)
assert(not Props.mapBlocked(ui) and not Props.mapActive(ui))
local def={getTexturePath=function() return "media/ui/LootableMaps/map_apple.png" end,
    getWidth=function() return 20 end,getHeight=function() return 10 end}
MapSymbolDefinitions={getInstance=function() return {getSymbolById=function() return def end} end}
function getTexture(path) if path==def:getTexturePath() then return {} end end
assert(c:create({kind="icon",symbolId="Apple",x=130,y=140,style={rotation=30}}))
w=open()
assert(Props.mapDown(ui,260,280) and Props.mapUp(ui,280,300))
assert(c:selected().x==140 and c:selected().symbolId=="Apple" and c:selected().style.rotation==30)
click(w,"pick_color")
assert(Props.mapBlocked(ui) and not Props.mapDown(ui,280,300))
assert(Props.key(ui,1,false) and not Props.mapBlocked(ui))
assert(Props.mapDown(ui,280,300))
ui._cmlCanvasFilter=function() return false end
assert(not Props.mapUp(ui,310,310) and c:selected().x==140)
ui._cmlCanvasFilter=nil
Props.close(ui)
-- Restricted standardOnly pack session hides Effects controls (shadow/glow boxes
-- and choices are nil); flushFields() on a single text item must succeed cleanly.
assert(c:create({kind="text",x=160,y=170,text="Standard pack label",style={scale=1}}))
local stdItem=assert(c:selected())
ui._cmlPackSession={standardOnly=true}
w=open()
assert(w.live==true and w.standardOnly==true and w.choices.shadow==nil and w.boxes.shadowColor==nil,"standardOnly hides effect boxes")
w.boxes.scale:setText("1.25")
assert(w:flushFields(),"standardOnly text flushFields must not index nil effect boxes")
assert(math.abs(c:selected().style.scale-1.25)<.001,"standardOnly scale flush applied")
Props.close(ui)
ui._cmlPackSession=nil
assert(c:selectObjects({stdItem.id},stdItem.id) and c:deleteSelected())
print("P3.23 inspector tabs, collapse, draft, rebinding, move and stale release passed")
