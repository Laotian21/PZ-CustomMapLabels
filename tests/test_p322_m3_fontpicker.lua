-- Font list warmup and honest flat previews in the Lua 5.1 runner.
if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path
end

UIFont={Small=1}
function getTextManager()
    return {getFontHeight=function() return 26 end,MeasureStringX=function(_,_,s) return #s*7 end}
end
function getText(key)
    if key=="UI_CML_Studio_Font_follow" then return "Follow" end
    return key
end

local Picker=require("CML_ThemePicker")
local Faces=require("CML_CanvasFonts")
local UIFonts=require("CML_UIFonts")
local requested,opened={},{}
local drawn,polls=nil,0
local states={ink="loading",rice="missing",reed="ready",slate="ready"}
local adapters={}
for _,id in ipairs({"ink","rice","reed","slate"}) do
    adapters[id]={id=id,measure=function(_,_,s) return #s*20 end}
    adapters[id].drawFlat=function(face,ui,text,x,y,scale,color)
        if ui.fail then error("draw failed") end
        drawn={id=face.id,text=text,x=x,y=y,scale=scale,color=color}
    end
    adapters[id].projectPages=function() error("projection must stay cold") end
end
Faces.resolve=function(style,s)
    local id=style.fontId
    assert(style.fontVersion==1 and adapters[id])
    if not requested[id] then
        assert(s=="")
        requested[id]=true
        opened[#opened+1]=id
    end
    if states[id]=="missing" then return nil,"missing" end
    if s:find("@",1,true) then return nil,"glyph" end
    if states[id]=="ready" then return adapters[id] end
    return nil,"loading"
end
Faces.poll=function() polls=polls+1 end
Faces.fit=function(face,h,f,context,text)
    assert(adapters[face.id]==face and h==26 and f==1 and context=="ui" and type(text)=="string")
    return .5,4
end

assert(table.concat(Picker.fontRows(),",")=="native,ink,rice,reed,slate")
assert(table.concat(Picker.fontRows(true),",")=="follow,native,ink,rice,reed,slate")
local rows=Picker.fontRows()
rows[1]="other"
assert(Picker.fontRows()[1]=="native")
assert(Picker.fontLabel("follow")=="Follow" and Picker.fontLabel("rice")=="rice")

local owner,other={},{}
assert(Picker.fontStatus("native","ABC",1,owner)=="ready")
assert(Picker.fontStatus("follow","ABC",1,owner)=="unavailable")
assert(Picker.fontStatus("unknown","ABC",1,owner)=="unavailable")
assert(Picker.fontStatus("ink","ABC",1,owner)=="loading")
assert(Picker.tickFontWarmup(owner)==nil and #opened==0 and polls==0)
Picker.startFontWarmup(owner)
assert(Picker.tickFontWarmup(other)==nil and #opened==0 and polls==0)
for i,id in ipairs({"ink","rice","reed","slate"}) do
    assert(Picker.tickFontWarmup(owner)==id and opened[i]==id and #opened==i and polls==i)
    if i<4 then
        assert(Picker.fontStatus("slate","ABC",1,owner)=="loading" and #opened==i)
    end
end
assert(Picker.tickFontWarmup(owner)==nil and #opened==4)
Picker.startFontWarmup(other)
assert(Picker.tickFontWarmup(other)==nil and #opened==4)
assert(Picker.fontStatus("ink","ABC",1,owner)=="loading")
assert(Picker.fontStatus("rice","ABC",1,owner)=="unavailable")
assert(Picker.fontStatus("reed","ABC@",1,owner)=="missing")
-- Model a stale loading result already cached by the general widget renderer.
assert(UIFonts.width(1,"ABC","ink")==nil)
states.ink="ready"
assert(Picker.fontStatus("ink","ABC",1,owner)=="ready")

local ui={drawText=function() error("attached renderer must be bypassed") end}
function ui:_cmlNativeText(text,x,y,r,g,b,a,font)
    assert(r==.2 and g==.4 and b==.6 and a==1 and font==1)
    drawn={id="native",text=text,x=x,y=y}
end
local color={r=.2,g=.4,b=.6}
local function draw(id,text,w) return Picker.drawFontSample(ui,id,text,12,20,color,1,w,owner) end
local ok,why,width=draw("native","ABCDE",29)
assert(ok and not why and width==28 and drawn.text=="A..." and drawn.id=="native" and drawn.y==20)
ok,why,width=draw("reed","ABCDEFG",52)
assert(ok and not why and width==50 and drawn.text=="AB..." and drawn.id=="reed")
assert(drawn.x==12 and drawn.y==24 and drawn.scale==.5 and drawn.color.a==1)
drawn=nil
ok,why=draw("reed","ABC@",20)
assert(not ok and why=="missing" and drawn==nil)
ok,why=draw("rice","ABC",60)
assert(not ok and why=="unavailable" and drawn==nil)
ok,why=draw("ink","ABC",60)
assert(not ok and why=="unavailable" and drawn==nil)
ui.drawSubTexture=function() end
ok,why,width=draw("ink","ABC",60)
assert(ok and not why and width==30 and drawn.id=="ink")
ok,why,width=draw("reed","ABC",12)
assert(ok and not why and width==10 and drawn.text=="A")
drawn=nil
ok,why=draw("reed","ABC",2)
assert(not ok and not why and drawn==nil)
ui.fail=true
ok,why=draw("reed","ABC",60)
assert(not ok and why=="unavailable" and drawn==nil)
assert(#opened==4)
print("P3.22 font picker ordering, warmup, status and strict previews passed")
