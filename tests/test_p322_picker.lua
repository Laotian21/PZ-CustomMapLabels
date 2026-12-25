-- Scroll between paint and mouse-down must not activate a hidden color control.
if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path
end
local Picker=require("CML_StyleControls")
local Style=require("CML_Style")
local body={height=212,scrollStep=44,offset=0}
function body:getYScroll() return self.offset end
local p={y=36,hue=.4,sat=.5,bright=.6,pickerViewport=body}
function p:drawRect() self.rects=self.rects+1 end
function p:drawRectBorder() end
function p:flush() return true end
function p:changed() end
function p:setCapture(on) self.captured=on end
p.model=Style.new({{r=.2,g=.5,b=.6,a=1}})
local function paint()
    p.rects,p.zones=0,{}
    Picker.palette(p,6,32,240,Picker.paletteHeight(32,body))
    Picker.slider(p,6,134,240,32,"hue",p.hue)
end
paint()
assert(#p.zones==2 and p.zones[1].h>=96 and p.rects>0)
body.offset=-65
Picker.down(p,10,34)
assert(not p.gesture and not p.captured)
paint()
assert(#p.zones==1 and p.zones[1].key=="hue")
body.offset=-172
Picker.down(p,10,140)
assert(not p.gesture)
paint()
assert(#p.zones==0 and p.rects==0)
body.offset=0
paint()
Picker.down(p,6,32)
assert(p.captured and p.sat==0 and p.bright==1)
Picker.move(p,245,127)
assert(p.sat==1 and p.bright==0)
Picker.release(p)
assert(not p.captured and not p.gesture)
for _,row in ipairs({24,32,42,50}) do
    body.height,body.scrollStep=180,row+6
    local h=Picker.paletteHeight(row,body)
    assert(h>=96 and h+10+body.scrollStep<=body.height)
end
print("P3.22 picker height, full-row clipping and hit targets passed")
