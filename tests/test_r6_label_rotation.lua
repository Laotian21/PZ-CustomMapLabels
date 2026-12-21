if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
UIFont={Medium="Medium",Small="Small",SdfBold="Bold"}
local R=require("CML_LabelRenderer")
local function near(a,b) assert(math.abs(a-b)<.0001,tostring(a).." != "..tostring(b)) end
local api={iso=false,z=12,reads=0}
function api:getStyleAPI() return self end
function api:getLayerByName(id) assert(id=="text-town");return self end
function api:getFont() return UIFont.Medium end
function api:getFillStops() return 1 end
function api:getFillZoom() return 0 end
function api:getFillRed() return 12 end
function api:getFillGreen() return 55 end
function api:getFillBlue() return 78 end
function api:getFillAlpha() return 255 end
function api:getZoomF() return self.z end
function api:getWorldScale() return self.iso and math.sqrt(2) or 1 end
function api:worldToUIX(x,y) return self.iso and x-y or x end
function api:worldToUIY(x,y) return self.iso and (x+y)/2 or y end
function api:getSymbolsAPIv2() return self end
function api:getDisplayScale() return 1 end
function api:getTextLayoutWidth(s) self.reads=self.reads+1;return self.bad and 0 or 40 end
function api:getTextLayoutHeight(s) return 20 end
local trace={}
local ui={mapAPI=api,width=500,height=350,javaObject={}}
function ui:drawTextZoomed() error("lost rotation") end
function ui.javaObject:DrawTextSdfRotated(id,text,x,y,ax,ay,angle,scale,ground,apply,r,g,b,a)
    assert(id=="text-town" and ax==0 and ay==0 and not apply)
    trace[#trace+1]={text=text,x=x,y=y,angle=angle,scale=scale,ground=ground,r=r,a=a}
end
local ctx={api=api,ui=ui,symbols=api,categories={Town=true},layers={}}
local ok,chinese=pcall(string.char,20013,25991)
if not ok then chinese=string.char(228,184,173,230,150,135) end
local function make(angle,ground)
    return R.prepare({x=200,y=80,layerID="text-town",scale=3,rotation=angle,anchorX=0,anchorY=0,
        explicitInk=true,r=.2,g=.3,b=.4,a=.8,groundOverride=ground,applyZoom=false},
        chinese.."<br>West","Other",ctx)
end
local rec=assert(make(90,true))
local records={rec}
assert(R.render(ui,records)==1 and #trace==27)
local first,second,sub=trace[9],trace[18],trace[27]
assert(first.text==chinese and second.text=="West" and sub.text=="Other")
assert(first.angle==90 and first.ground==false and first.scale==1)
near(first.x,200);near(first.y,80);near(second.x,221);near(second.y,80)
near(first.r,.2);near(first.a,.8);near(sub.scale,.6)
near(rec.rows[1].x2,20);near(rec.rows[1].y1,-40)
near(rec.rows[3].upY,0);assert(rec.rows[3].upX<0)
for i=1,8 do
    local p=trace[i]
    assert(p.angle==90 and p.r~=first.r)
    near(math.sqrt((p.x-first.x)^2+(p.y-first.y)^2),rec.rows[1].radius*(i<=4 and math.sqrt(2)*.707 or 1))
end
trace={}
api.iso=true
assert(R.render(ui,records)==1 and trace[9].ground)
near(trace[18].x,120+21/math.sqrt(2));near(trace[18].y,140+10.5/math.sqrt(2))
near(rec.ux,1/math.sqrt(2));near(rec.uy,-.5/math.sqrt(2))
assert(api.reads==3,"camera motion must reuse row metrics")
trace={}
local flat=assert(make(-90,false))
assert(R.render(ui,{flat})==1 and not trace[9].ground)
near(trace[18].x,99);near(trace[18].y,140)
assert(trace[9].angle==-90 or trace[9].angle==270)
api.bad=true
assert(not make(45,true),"zero width leaves the symbol native")
api.bad=false
ui.javaObject=nil
assert(not make(45,true),"missing widget leaves the symbol native")
assert(make(360,false),"whole turns still use flat rendering")
print("R6 rotated modern label tests passed")
