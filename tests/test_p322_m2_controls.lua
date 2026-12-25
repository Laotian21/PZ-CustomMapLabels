-- Model the B42 synchronous lost-focus callback and ISUI mouse capture.
if package and package.path then
    package.path="src/CustomMapLabels_Packs/42/media/lua/client/?.lua;src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path
end
UIFont={Small=1}
Keyboard={KEY_ESCAPE=1}
local mouseDown=true
function isMouseButtonDown(button) assert(button==0);return mouseDown end
function getText(k) return k:gsub("UI_CML_BoardBar_","") end
local tm={getFontHeight=function() return 22 end,MeasureStringX=function(_,f,s) return #s*8 end}
function getTextManager() return tm end
local function noop() end
local widget={initialise=noop,instantiate=noop,drawText=noop,drawRect=noop}
function widget:setX(x) self.x=x end
function widget:setY(y) self.y=y end
function widget:setWidth(w) self.width=w end
function widget:setHeight(h) self.height=h end
function widget:setCapture(c) self.captured=c end
function widget:getMouseX() return self.mouseX end
function widget:new(x,y,w,h)
    return setmetatable({x=x,y=y,width=w,height=h},{__index=self})
end
ISPanel=widget
ISTextEntryBox={new=function(_,text,x,y,w,h)
    local e=widget:new(x,y,w,h)
    e.text=text
    function e:isFocused() return self.focused end
    function e:unfocus()
        self.focused=false
        self:onLostFocus()
    end
    function e:setText(value) self.text=value end
    function e:getInternalText() return self.text end
    return e
end}
local Inline=require("CML_CanvasToolbarControls")
local state={tool="freehand",pencilWidth=8,radius=8,sides=6,controller={},calls=0,checks=0}
function state:validateContext()
    self.checks=self.checks+1
    return true
end
function state:action(key,arg)
    self.calls=self.calls+1
    if key=="pencilWidth" then self.pencilWidth=arg
    elseif key=="eraserRadius" then self.radius=arg
    elseif key=="sides" then self.sides=self.sides+arg
    else error("unexpected action "..key) end
end
local bar={state=state,map={},fontH=22,tool=state.tool,children={},x=14,y=22}
bar.map._cmlCanvasToolbar=bar
function bar:addButton() return {} end
function bar:addChild(w) assert(not self.children[w]);self.children[w]=true end
function bar:removeChild(w) assert(self.children[w]);self.children[w]=nil end
Inline.add(bar,"pencil",4,38,420,32)
local entry,slider=assert(bar.sizeEntry),assert(bar.slider)
local function edit(s) entry.focused=true;entry:setText(s) end
edit("7.25")
bar.x=16
Inline.add(bar,"pencil",12,45,360,36)
assert(bar.sizeEntry==entry and bar.slider==slider and entry.x>12 and entry.y==45 and entry.height==36)
assert(entry.focused and entry:getInternalText()=="7.25" and state.calls==0)
assert(Inline.commitInput(bar) and not entry.focused and state.pencilWidth==7.25)
assert(state.calls==1 and state.checks==1)
edit("64");entry:onOtherKey(1)
assert(bar.consume==1 and not entry.focused and tonumber(entry:getInternalText())==7.25)
assert(state.calls==1 and state.checks==1)
edit("65")
assert(Inline.cancelInput(bar) and not entry.focused and tonumber(entry:getInternalText())==7.25)
assert(state.calls==1 and state.checks==1)
edit("7.251");entry:unfocus()
assert(tonumber(entry:getInternalText())==7.25 and state.calls==1 and state.checks==2)
edit("128.00");entry:unfocus()
assert(state.pencilWidth==128 and state.calls==2 and state.checks==3)

local left=slider.trackLeft
local track=slider.width-left-8
assert(slider:onMouseDown(left) and slider.captured and slider.dragging and state.pencilWidth==1)
slider.mouseX=left+track/10
slider:onMouseMoveOutside()
assert(state.pencilWidth==2.27)
slider.mouseX=left+track/2
slider:onMouseMoveOutside()
assert(state.pencilWidth==32.75)
slider.mouseX=left+track*2
slider:onMouseMoveOutside()
assert(state.pencilWidth==128)
assert(slider:onMouseUpOutside() and not slider.dragging and not slider.captured)
slider:onMouseDown(left)
bar.x=bar.x+1
Inline.add(bar,"pencil",12,45,360,36)
assert(not slider.dragging and not slider.captured)
slider:onMouseDown(slider.trackLeft)
state.modal=true
slider:onMouseMoveOutside()
assert(not slider.dragging and not slider.captured)
state.modal=nil
slider:onMouseDown(slider.trackLeft)
mouseDown=false
slider:render()
assert(not slider.dragging and not slider.captured)
mouseDown=true

edit("19")
state.tool,bar.tool="eraser","eraser"
Inline.add(bar,"eraser",4,38,260,32)
assert(state.pencilWidth==1 and not entry.focused and not bar.children[entry] and not bar.children[slider])
entry,slider=bar.sizeEntry,bar.slider
edit("7.5");entry:unfocus()
assert(state.radius==8)
edit("128");entry:unfocus()
assert(state.radius==128)
left=slider.trackLeft
track=slider.width-left-8
slider:onMouseDown(left+track/2)
assert(state.radius==33 and slider.captured)
Inline.release(bar)
assert(not slider.captured and not bar.sizeEntry and not bar.slider)

state.tool,bar.tool="regular","regular"
Inline.add(bar,"polygon",4,38,220,32)
entry=bar.sizeEntry
assert(not bar.slider)
for _,v in ipairs({"2","3.5","129"}) do edit(v);entry:unfocus();assert(state.sides==6) end
edit("3");entry:unfocus();assert(state.sides==3)
edit("128");entry:unfocus();assert(state.sides==128)
print("P3.22 inline precision, native focus and capture lifecycle passed")
