-- B42 calls the map's outside handler after a child consumes a button down.
if package and package.path then
    package.path="src/CustomMapLabels_Packs/42/media/lua/client/?.lua;src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path
end
local function noop() end
local held=true
function isMouseButtonDown(i) return i==0 and held end
UIFont={Small=1}
function getText(k) return k end
local tm={getFontHeight=function() return 18 end,MeasureStringX=function(_,f,v) return #v*7 end}
function getTextManager() return tm end
local widget={initialise=noop,instantiate=noop,drawText=noop,drawRect=noop,unfocus=noop}
function widget:new(x,y,w,h) return setmetatable({x=x,y=y,width=w,height=h},{__index=self}) end
function widget:setX(v) self.x=v end
function widget:setY(v) self.y=v end
function widget:setWidth(v) self.width=v end
function widget:setHeight(v) self.height=v end
function widget:setCapture(v) assert(self.capture~=v);self.capture=v end
function widget:getMouseX() return self.mx end
function widget:setText(t) self.text=t;self.writes=(self.writes or 0)+1 end
function widget:isFocused() return self.focused end
ISPanel=widget
ISTextEntryBox={new=function(_,t,x,y,w,h) return widget:new(x,y,w,h) end}
local Inline=require("CML_CanvasToolbarControls")
local Runtime=require("CML_CanvasRuntime")
local Store=require("CML_CanvasStore")
local Gestures=require("CML_CanvasGestures")
Store.isViewing=function() return true end
Store.isCurrent=Store.isViewing
local downs=0
Gestures.down=function(s,x,y,blocked) downs=downs+1;assert(blocked) end
Gestures.move=function() error("slider move reached canvas") end
for _,kind in ipairs({"pencil","eraser"}) do
    local tool=kind=="pencil" and "freehand" or "eraser"
    local ui={}
    local s={ui=ui,tool=tool,controller={},calls=0}
    local bar={map=ui,state=s,tool=tool,fontH=18,x=20,y=30,addChild=noop,removeChild=noop,addButton=function() return {} end}
    ui._cmlCanvasToolbar,ui._cmlCanvasRuntime=bar,s
    function s:action(key,n)
        self.calls=self.calls+1
        if kind=="pencil" then assert(key=="pencilWidth");self.pencilWidth=n
        else assert(key=="eraserRadius");self.radius=n end
    end
    Inline.add(bar,kind,4,40,420,30)
    local slider,e=bar.slider,bar.sizeEntry
    local left=slider.trackLeft
    local track=slider.width-8-left
    local function press()
        held=true
        local before=downs
        assert(slider:onMouseDown(left,10))
        assert(Runtime.down(ui,bar.x+slider.x+left,bar.y+slider.y+10,true))
        assert(slider.capture and slider.dragging and downs==before)
    end
    local function released() assert(not slider.capture and not slider.dragging) end
    press()
    for _,u in ipairs({.1,.5,.8,1.4,-.3}) do
        local calls,writes=s.calls,e.writes
        slider.mx=left+u*track
        slider:onMouseMoveOutside()
        assert(Runtime.move(ui,bar.x+slider.x+slider.mx,-10,true))
        local ratio=math.max(0,math.min(1,u))
        local value=1+ratio*ratio*127
        local expected=kind=="pencil" and math.floor(value*100+.5)/100 or math.floor(value+.5)
        assert(s.calls==calls+1 and e.writes==writes+1 and tonumber(e.text)==expected and slider.capture)
    end
    held=false;slider:onMouseUpOutside();released()
    press();held=false;assert(Runtime.up(ui,-40,50,true));released()
    press();held=false;slider.mx=left+track;slider:onMouseMoveOutside();released()
    assert(tonumber(e.text)==1)
    press();local before=downs
    assert(Runtime.down(ui,-100,-100,true));released();assert(downs==before+1)
    press();ui.cmlCanvasShareUI={};slider:onMouseMove();released();ui.cmlCanvasShareUI=nil
    press();e.focused=true;slider:onMouseMove();released();e.focused=false
    press();bar.visible=false;slider:onMouseMove();released();bar.visible=true
    press();Inline.add(bar,kind,5,40,420,30);released()
    press();Inline.release(bar);released()
end
print("P3.23 slider parent dispatch, continuous drag and release passed")
