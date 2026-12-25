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
function ISPanel:isFocused() return self.focused end
-- Native ISTextEntryBox always returns true, even at the boundary.
function ISPanel:onMouseWheel(d)
    self:setYScroll(self:getYScroll()-40*d)
    return true
end
local ui=ISPanel:new(0,0,1920,1080)
ui.mapAPI={worldToUIX=function() return ui.width*.5 end}
local c=assert(Controller.new(Model.new("resize")))
assert(c:create({kind="note",text="One\nTwo",x=10,y=11,style={scale=1.99988,fontSize=109.88183659689399,referenceScale=.625}}))
local id=c:selected().id
local ok,w=Props.open(ui,c)
assert(ok and w.x+w.width<ui.width*.5,"properties cover the selected label")
local function fits(parent,child)
    assert(child.x>=0 and child.y>=0 and child.x+child.width<=parent.width and child.y+child.height<=parent.height)
end
local function resize(width,height,size)
    ui.width,ui.height,fh=width,height,size
    w:prerender();w:render()
    fits(ui,w);fits(w,w.body);fits(w,w.buttons.Apply)
    if w.live then fits(w,w.buttons.undo);fits(w,w.buttons.redo) else fits(w,w.buttons.Cancel) end
    for child in pairs(w.body.children) do
        assert(child.width>0 and child.x>=0 and child.x+child.width<=w.body.width and child.y+child.height<=w.body.total)
    end
    if w.picker then
        fits(w,w.picker);w.picker:render()
        for child in pairs(w.picker.children) do fits(w.picker,child) end
        for _,zone in ipairs(w.picker.zones) do
            assert(zone.h>0 and zone.w>0 and zone.x+zone.w<=w.width and zone.y+zone.h<=w.height)
        end
    end
    local n=changes
    w:prerender();w:render();assert(changes==n,"unchanged dimensions triggered another layout")
end
local text=w.boxes.text
assert(w.buttons.pick_color.title=="" and w.buttons.pick_color.tooltip==getText("UI_CML_CanvasProps_PickColor"))
assert(not w.buttons.Apply.tooltip and w.buttons.undo.tooltip and w.buttons.redo.tooltip)
assert(w.boxes.fontSize.initial=="109.88" and w.boxes.scale.initial=="2")
text:setText("Pending\nDraft")
w.buttons.sizeMode:click()
w:onMouseDown(12,6);w:onMouseMove(9999,9999);w:onMouseUpOutside()
assert(w.x>800)
resize(800,600,28)
assert(w.boxes.text==text and text.focused and text.value=="Pending\nDraft" and w.choices.sizeMode=="screenSize")
-- The panel moves by a complete UI row, the native entry by its own 40px step.
local step=w.rh
assert(step>=fh and w.body.height%step==0)
assert(w.boxes.color:onMouseWheel(1) and w.body:getYScroll()==-step)
text.total=text.height+40
assert(text:onMouseWheel(1) and text:getYScroll()==-40 and w.body:getYScroll()==-step)
assert(text:onMouseWheel(1) and w.body:getYScroll()==-2*step)
assert(text:onMouseWheel(-1) and text:getYScroll()==0 and w.body:getYScroll()==-2*step)
assert(text:onMouseWheel(-1) and w.body:getYScroll()==-step)
w.buttons.rowStyle2:click()
w.buttons.pick_rowInk:click()
local p=w.picker
assert(not p.buttons.Apply.tooltip)
p:render()
local left=w.x
assert(p:onMouseDown(p.width*.5,5) and w.dragging and w.captured and not p.gesture)
w:onMouseMove(-15,0);p:onMouseUpOutside()
assert(not w.dragging and not w.captured and w.x<left and w.rowIndex==2)
local z=p.zones[1]
assert(p:onMouseDown(z.x+z.w-1,z.y) and p.captured)
local color=p.rgb
local beforeResize=c.doc.revision
resize(360,390,28)
assert(p.buttons.Apply.title=="Done" or p.buttons.Apply.tooltip=="Done")
assert(w.buttons.sizeMode.tooltip==getText("UI_CML_CanvasProps_screenSize"))
assert(w.picker==p and not p.captured and not p.gesture and w.rowIndex==2 and p.rgb~=color and not w.preview)
assert(c.doc.revision==beforeResize,"resizing must cancel the in-flight color drag")
local scroll=w.body:getYScroll()
assert(w.boxes.color:onMouseWheel(1) and w.body:getYScroll()==scroll)
assert(Props.key(ui,1,false) and Props.key(ui,1,true) and not w.picker and w.body.visible)
assert(w.boxes.rowInk.value=="" and not w.boxes.lineColors and w.boxes.text==text)
isGamePaused=function() return true end
resize(800,600,34)
assert(w.y>100 and w.choices.sizeMode=="screenSize")
local _,bottom=require("CML_Packs_UIUtil").pauseBand(ui,fh)
assert(w.width<=ui.width-48 and w.height<=ui.height-bottom-48)
assert(not w.buttons.sizeMode.tooltip and not w.buttons.Apply.tooltip)
assert(w.buttons.pick_color.tooltip and w.buttons.pick_color.title=="")
w.buttons.Apply:click()
assert(c:selected().text=="Pending\nDraft" and c:selected().style.fixedSize and c:selected().style.scale==1.99988)
assert(c:selected().style.fontSize==109.88183659689399 and c:selected().style.referenceScale==.625)
ok,w=Props.open(ui,c)
assert(ok and w.choices.sizeMode=="screenSize")
w.buttons.sizeMode:click();w.buttons.Apply:click()
assert(not c:selected().style.fixedSize and c:selected().style.referenceScale==.625)
assert(c:create({kind="text",text="Other",x=2,y=3}))
assert(c:setSelection({id,c:selected().id}))
ok,w=Props.open(ui,c)
assert(ok)
w.boxes.dx:setText("5");w.buttons.Apply:click()
local confirm=assert(w.confirm)
resize(420,360,28)
assert(w.confirm==confirm and w.boxes.dx.value=="5")
w.buttons.Apply:click()
assert(not Props.isOpen(ui) and c.doc.items[1].x==15 and c.doc.items[2].x==7)
ok,w=Props.open(ui,c,nil,{kind="text",x=3,y=4,text="Unsaved"})
assert(ok)
resize(800,600,28)
w.boxes.text:setText("A\nB\nC\nD\nE");w:render()
w.buttons.rowStyle2:click()
local rowSize=w.boxes.rowSize
assert(rowSize.visible and rowSize.slider.visible and rowSize.x>rowSize.slider.x+rowSize.slider.width)
rowSize:setText("47.5");rowSize:focus()
resize(360,390,28)
assert(w.boxes.rowSize==rowSize and rowSize.value=="47.5" and rowSize.focused)
rowSize:unfocus();rowSize:onLostFocus()
w.buttons.pick_rowInk:click()
assert(w.picker and not w.body.visible)
resize(800,600,34)
w.picker.buttons.Apply:click()
assert(w.rowIndex==2 and w.preview and w.preview.item.style.lineStyles[1].fontSize==47.5)
w.buttons.foldTextStyle:click();w.buttons.shadow:click()
w.buttons.pick_shadowColor:click();assert(w.picker and not w.picker.buttons.Clear)
resize(800,600,28);w.picker.buttons.Apply:click()
local strength=w.boxes.shadowStrength.slider
strength:onMouseDown(0);assert(strength.captured)
resize(1024,720,16)
assert(not strength.captured and not w.sliding and w.boxes.shadowStrength.value=="50")
w.boxes.text:onOtherKey(1)
assert(not Props.isOpen(ui) and #c.doc.items==2)
print("R6 canvas resize, focus and wheel routing passed")
