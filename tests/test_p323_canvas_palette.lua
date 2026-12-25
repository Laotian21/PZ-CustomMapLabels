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
local P=require("CML_Palette")
local Style=require("CML_Style")
local ui=ISPanel:new(0,0,800,600)
local exact=.364673
assert(c:create({kind="note",text="First\nSecond",x=42,y=43,style={ink={r=.1,g=.2,b=.3,a=exact}}}))
local ok,w=Props.open(ui,c)
assert(ok)
w.buttons.pick_color:click()
local p=w.picker
p:render()
assert(#p.swatches==10 and #p.zones==3)
local chip=p.swatches[4]
local n=#c.undo
assert(p:onMouseDown(chip.x+1,chip.y+1))
local ink=c:selected().style.ink
assert(Style.hex(ink)==chip.key and ink.a==exact and #c.undo==n+1)
assert(P.list("recent")[1]==chip.key)
p:render()
assert(#p.swatches==11 and p.swatches[11].key==chip.key)
p.hexBox:setText("zzzzzz")
p.buttons.Apply:click()
assert(w.picker==p and p.badHex and #c.undo==n+1)
p.hexBox:setText("#64322180")
p.hexBox.onCommandEntered()
ink=c:selected().style.ink
assert(Style.hex(ink)=="#643221" and ink.a==128/255 and #c.undo==n+2)
p.buttons.undo:click()
assert(w.picker~=p and c:selected().style.ink.a==exact and Style.hex(c:selected().style.ink)==chip.key)
p=w.picker
p.hexBox:setText("#456789")
p.hexBox.onOtherKey(p.hexBox,1)
assert(not w.picker and #c.undo==n+1 and w.body.visible)
w.buttons.rowStyle2:click()
w.buttons.pick_rowInk:click()
p=w.picker
p:render()
assert(p.buttons.Clear.title~="" and #p.swatches==12)
chip=p.swatches[2]
p:onMouseDown(chip.x+1,chip.y+1)
assert(Style.hex(c:selected().style.lineStyles[1].ink)==chip.key)
p.buttons.Clear:click()
assert(not c:selected().style.lineStyles and c:selected().style.ink.a==exact)
w.buttons.Apply:click()
assert(not Props.isOpen(ui))
print("P3.23 canvas palette OK")
