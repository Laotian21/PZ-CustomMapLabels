if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
function getText(k) return k end
function getTextManager() return {getFontHeight=function() return 28 end,MeasureStringX=function(_,font,s) return #s*15 end} end
local function noop() end
ISPanel={initialise=noop,instantiate=noop,drawText=noop}
function ISPanel:new(x,y,w,h)
    return setmetatable({x=x,y=y,width=w,height=h,children={},visible=true},{__index=self})
end
function ISPanel:addChild(child) self.children[child]=true end
function ISPanel:removeChild(child) self.children[child]=nil end
function ISPanel:setVisible(b) self.visible=b end
function ISPanel:setX(v) self.x=v end
function ISPanel:setY(v) self.y=v end
function ISPanel:setWidth(v) self.width=v end
function ISPanel:setHeight(v) self.height=v end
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
    function b:setTitle(t) self.title=t end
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
local c=assert(Controller.new(Model.new("colors")))
local ui=ISPanel:new(0,0,800,600)
local w
local function form()
    local ok
    ok,w=Props.open(ui,c)
    assert(ok and w.width<=800 and w.height<=600)
end
local function pick(k)
    local b=w.buttons["pick_"..k]
    local box=w.boxes[k]
    assert(box.x+box.width<b.x and b.x+b.width<=w.inner)
    b:render()
    b:click()
    local p=w.picker
    assert(p and not w.body.visible and not w.buttons.Apply.visible and w:onMouseWheel(1))
    assert(p:onMouseWheel(-1))
    p:render()
    p:render()
    assert(#p.zones==3)
    return p
end
local function drag(p,id,u,v)
    local z=p.zones[id]
    assert(p:onMouseDown(z.x,z.y) and p.captured)
    p.mx,p.my=z.x+u*(z.w-1),z.y+v*(z.h-1)
    p:onMouseMoveOutside()
    assert(p:onMouseUpOutside() and not p.gesture and not p.captured)
end
local function red(p)
    drag(p,2,0,0)
    drag(p,1,2,-1)
    p.buttons.Apply:click()
    assert(not w.picker and w.body.visible and w.buttons.Apply.visible)
end
local a=.35712345
assert(c:create({kind="note",text="A\nB",x=3,y=5,style={ink={r=0,g=.2,b=.6,a=a},halo="#332211"}}))
local id=c:selected().id
local rev=c.doc.revision
form()
local p=pick("color")
assert(not w.boxes.text.focused)
drag(p,1,2,-1)
assert(Props.key(ui,1,false) and Props.key(ui,1,true) and not w.picker and Props.isOpen(ui))
assert(w.boxes.color.value==w.boxes.color.initial and c.doc.revision==rev+1)
assert(c:selected().style.ink.a==a and w:history("undo") and c:selected().style.ink.b==.6)
rev=c.doc.revision
red(pick("color"))
assert(w.boxes.color.value=="#FF00005B" and c.doc.revision==rev+2)
assert(not w.boxes.lineColors and not w.buttons.pick_lineColors)
w.buttons.rowStyle2:click()
assert(w.rowIndex==2 and w.boxes.rowInk.visible)
red(pick("rowInk"))
assert(w.boxes.rowInk.value=="#FF0000")
pick("halo").buttons.Clear:click()
p=pick("background")
drag(p,3,.5,0)
red(p)
w.buttons.Apply:click()
local s=c:selected().style
assert(s.ink.a==a and s.ink.r==1 and s.halo.a==0 and not s.lineColors and s.lineStyles[1].line==2 and s.lineStyles[1].ink.r==1 and s.background.a==128/255)
form()
red(pick("halo"))
w.buttons.Apply:click()
assert(c:selected().style.halo.a==.9 and c:selected().style.halo.r==1)
assert(c:create({kind="rect",x1=0,x2=3,y1=1,y2=2,style={alpha=.5,fill="#112233"}}))
form()
red(pick("fill"))
w.boxes.color:setText("#22446677")
red(pick("color"))
w.buttons.Apply:click()
assert(c:selected().style.stroke.a==119/255 and c:selected().style.fill.a==nil)
form()
pick("fill").buttons.Clear:click()
w.buttons.Apply:click()
assert(not c:selected().style.fill)
assert(c:create({kind="freehand",points={{x=2,y=1},{x=4,y=3}},style={color={r=.2,g=.2,b=.5,a=.61}}}))
local fid=c:selected().id
form()
red(pick("color"))
w.buttons.Apply:click()
assert(c:selected().style.stroke.a==.61 and c:selected().style.stroke.r==1)
assert(c:setSelection({id,fid},id))
form()
p=pick("color")
drag(p,2,.5,0)
drag(p,1,1,0)
p.buttons.Apply:click()
assert(w.boxes.color.value=="#00FFFF")
w.buttons.Apply:click()
assert(w.confirm)
w.buttons.Apply:click()
assert(c.doc.items[1].style.ink.a==a and c.doc.items[3].style.color.a==.61)
form()
p=pick("color")
p:onMouseDown(16,w.rh+9)
assert(p.captured)
Props.close(ui)
assert(not p.captured and not p.visible and not Props.isOpen(ui))
-- Real picker + form + renderer. Title and row overrides mask legacy colors.
local Renderer=require("CML_CanvasRenderer")
ui.mapAPI={worldToUIX=function(_,x,y) return x end,worldToUIY=function(_,x,y) return y end,getZoomF=function() return 8 end}
function ui:setStencilRect() end
function ui:clearStencilRect() end
function ui:drawPolygon() end
function ui:drawTextZoomed(text,x,y,scale,r,g,b,a,font)
    self.inks[#self.inks+1]={r=r,g=g,b=b,a=a}
end
local function drawn()
    ui.inks={}
    Renderer.draw(ui,c.doc)
    assert(#ui.inks==2,"extra or missing glyph run")
    return ui.inks[1],ui.inks[2]
end
c=assert(Controller.new(Model.new("liveInk")))
assert(c:create({kind="note",text="A\nB",x=120,y=100,style={
    ink={r=0,g=1,b=1,a=a},layout="list",titleInk="#0000FF",lineColors={"#FFFF00","#FF00FF"},
    lineStyles={{line=2,ink="#00FF00",fontSize=23,bold=false}}}}))
local old=c:selected()
rev=c.doc.revision
local top,second=drawn()
assert(top.b==1 and top.g==0 and second.g==1 and second.b==0)
form()
p=pick("color")
assert(p.rgb.b==1 and p.rgb.g==1 and p.rgb.r==0,"open on the paragraph ink")
local zone=p.zones[2]
assert(p:onMouseDown(zone.x,zone.y))
top,second=drawn()
assert(top.r==1 and second.r==1 and top.a==a and c:selected()==old and c.doc.revision==rev)
assert(old.style.titleInk=="#0000FF" and old.style.lineStyles[1].ink=="#00FF00")
p.mx,p.my=zone.x,zone.y
p:onMouseUpOutside()
top,second=drawn()
assert(top.r==1 and second.r==1 and not w.preview and c.doc.revision==rev+1)
assert(p.buttons.undo.enable and p.buttons.redo.enable==false)
p.buttons.undo:click()
top,second=drawn()
assert(not w.preview and top.b==1 and second.g==1 and old.style.lineColors[2]=="#FF00FF" and old.style.lineStyles[1].ink=="#00FF00")
w.picker.buttons.redo:click()
Keyboard={KEY_Z=44,KEY_Y=21,KEY_ESCAPE=1}
function isCtrlKeyDown() return true end
assert(Props.key(ui,44,false) and w.picker and c:selected().style.lineColors[2]=="#FF00FF" and c:selected().style.lineStyles[1].ink=="#00FF00")
assert(Props.key(ui,44,true) and Props.key(ui,21,false) and w.picker and not c:selected().style.lineColors)
isCtrlKeyDown=nil
w.picker.buttons.Apply:click()
s=c:selected().style
assert(c:selected()~=old and s.ink.a==a and not s.lineColors and not s.titleInk)
assert(#s.lineStyles==1 and s.lineStyles[1].line==2 and not s.lineStyles[1].ink)
assert(s.lineStyles[1].fontSize==23 and s.lineStyles[1].bold==false)
rev=c.doc.revision
w.buttons.rowStyle2:click()
p=pick("rowInk")
drag(p,2,.5,0)
top,second=drawn()
assert(top.r==1 and second.g==1 and second.b==1)
assert(Props.key(ui,1,false) and not w.preview)
top,second=drawn()
assert(top.r==1 and second.g==1 and c.doc.revision==rev+1)
w.buttons.undo:click()
w.buttons.undo:click()
top,second=drawn()
assert(top.b==1 and second.g==1 and c.doc.revision==rev+3)
assert(Props.key(ui,1,false) and not Props.isOpen(ui))
rev=c.doc.revision
form()
p=pick("color")
zone=p.zones[2]
assert(p:onMouseDown(zone.x,zone.y) and w.preview)
assert(Props.key(ui,1,false) and w.picker==p and not p.gesture and not w.preview and not p.captured)
assert(c.doc.revision==rev and c:selected().style.lineColors[2]=="#FF00FF" and c:selected().style.lineStyles[1].ink=="#00FF00")
drag(p,2,0,0)
p.buttons.Apply:click()
w.buttons.Apply:click()
assert(c.doc.revision==rev+1 and not c:selected().style.lineColors)
top,second=drawn()
assert(top.r==1 and second.r==1 and c:undoOnce())
top,second=drawn()
assert(top.b==1 and second.g==1 and c:selected().style.ink.a==a)
-- Clear a mixed row even though its hex field is already empty.
local function clearFirst(text)
    assert(c:create({kind="text",text=text,x=120,y=100,style={ink="#112233",
        lineColors={"#FF0000","#00FF00","#0000FF"},lineStyles={{line=1,fontSize=17,bold=false}}}}))
    form()
    w.buttons.rowStyle1:click()
    pick("rowInk").buttons.Clear:click()
    local style=c:selected().style
    assert(style.lineStyles[1].fontSize==17 and style.lineStyles[1].bold==false and not style.lineStyles[1].ink)
    return style
end
s=clearFirst("A<br>B\nC")
assert(not s.lineColors and s.lineStyles[2].line==2 and s.lineStyles[2].ink=="#0000FF")
w.buttons.Apply:click()
s=clearFirst("A\nB<br>C")
assert(s.lineColors[1]=="#112233" and s.lineColors[2]=="#00FF00" and s.lineColors[3]=="#0000FF")
assert(w.status=="UI_CML_CanvasProps_RowInkLimited",tostring(w.status))
w.buttons.Apply:click()
print("R6 CANVAS COLOR PASS")
