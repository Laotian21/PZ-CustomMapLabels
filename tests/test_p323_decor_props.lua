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
function ISPanel:setEnable(b) self.enable=b end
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
local Styles=require("CML_CanvasStyles")
local Fonts=require("CML_CanvasFonts")
ui.javaObject={DrawPolygon=noop}
local issue,rev,follow=nil,0,"native"
Fonts.followFont=function() return follow end
Fonts.poll=function() return rev end
Fonts.resolve=function(s,text)
    local id=s.fontId=="@follow" and follow or s.fontId
    if not id or id=="native" then return end
    if issue then return nil,issue end
    return {projectPages=function(self) return self end}
end
-- Exercise the actual named library and dialog with in-memory ModStorage.
local Presets=require("CML_CanvasPresets")
local disk,store={},{}
function getModStorage() return store end
function store:exists(path) return disk[path]~=nil end
function store:reader(path)
    local line=disk[path]
    return {readLine=function() local s=line;line=nil;return s end,close=noop}
end
function store:writer(path)
    return {write=function(_,raw) disk[path]=raw end,close=noop}
end
local draft={kind="note",text="A\nB",x=30,y=40,leader={x=2,y=3},
    style={stroke=2,fontId="@follow",fontVersion=1,shadow={color="#000000",strength=.5}}}
local w=open(draft)
click(w,"tabEffects")
assert(not w.buttons.italic.enable and w.italicHint:find("ItalicNative"))
click(w,"italic")
assert(not w.preview.item.style.italic)
for _,key in ipairs({"bold","underline","strike"}) do click(w,key);assert(w.preview.item.style[key]==true) end
assert(w.preview.item.style.stroke==2 and w.preview.item.style.shadow.strength==.5)
assert(not draft.style.bold and #c.doc.items==0 and #c.undo==0)
follow="reed";w:render()
assert(w.buttons.italic.enable and not w.italicHint)
click(w,"italic");assert(w.preview.item.style.italic)
click(w,"tabBasic");click(w,"rowStyle2")
click(w,"rowBold")
assert(w.preview.item.style.lineStyles[1].bold==true)
click(w,"rowBold")
assert(w.preview.item.style.bold and w.preview.item.style.lineStyles[1].bold==false)
click(w,"rowBold")
assert(not w.preview.item.style.lineStyles and w.preview.item.style.bold and w.choices.rowBold=="RowInherit")
w.boxes.fontSize:setText("36");w.boxes.fontSize:onLostFocus()
click(w,"presets")
local panel=w.presetDialog
assert(panel and panel.namedLibrary and ui.children[panel])
panel.entry:setText("Draft guide");click(panel,"Save")
local saved=assert(Presets.load().items[1]).sample
assert(saved.kind=="note" and saved.style.fontSize==36 and saved.style.italic)
assert(not saved.style.id and not saved.style.text and not saved.style.x and not saved.style.leader)
assert(Props.mapBlocked(ui) and not w.visible and not w.body.visible and not w.buttons.tabEffects.visible and not w.buttons.Apply.visible)
ui.width=760;panel:prerender()
assert(w.presetDialog==panel and panel.x==math.floor((ui.width-panel.width)/2) and not w.buttons.mini.visible)
assert(Props.key(ui,1,false) and not w.presetDialog and w.visible and w.body.visible and Props.isOpen(ui))
w:prerender()
assert(w.boxes.text.value=="A\nB" and w.preview.item.style.bold and #c.doc.items==0)
local sample={kind="text",style={ink={r=1,g=.5,b=.25,a=1},fontSize=23,underline=true,
    fontId="rice",fontVersion=1,lineStyles={{line=2,bold=false}}}}
assert(Presets.change(Presets.load(),"Save",nil,"Second",sample))
click(w,"presets")
click(w.presetDialog,"Next");click(w.presetDialog,"Apply")
assert(not w.presetDialog and w.body.visible)
assert(not w.preview.item.style.bold and w.preview.item.style.fontSize==23 and w.preview.item.style.underline)
assert(w.preview.item.style.lineStyles[1].bold==false and w.choices.rowBold=="fillOff")
assert(w.boxes.text.value=="A\nB" and w.preview.item.leader.x==2 and w.preview.item.x==30)
assert(#c.doc.items==0 and #c.undo==0 and not draft.style.underline)
click(w,"Apply")
assert(#c.doc.items==1 and #c.undo==1 and c:selected().style.underline)
w=open()
click(w,"tabEffects")
for _,key in ipairs({"bold","strike","italic","underline"}) do
    local undo=#c.undo
    local old=c:selected().style[key]
    click(w,key)
    assert(#c.undo==undo+1 and (c:selected().style[key]==true)~= (old==true))
    click(w,"undo");assert(c:selected().style[key]==old)
    click(w,"redo");assert((c:selected().style[key]==true)~=(old==true))
end
assert(c:selected().style.bold and c:selected().style.lineStyles[1].bold==false)
click(w,"tabBasic");click(w,"rowStyle2");click(w,"rowBold")
assert(not c:selected().style.lineStyles and c:selected().style.bold)
click(w,"undo");assert(c:selected().style.lineStyles[1].bold==false)
click(w,"foldFonts");click(w,"fontDefault");click(w,"tabEffects")
assert(w.italicHint:find("ItalicNative") and w.buttons.italic.enable and c:selected().style.italic)
click(w,"italic");w:render()
assert(not c:selected().style.italic and not w.buttons.italic.enable)
click(w,"tabBasic");click(w,"fontReed");click(w,"tabEffects")
for _,reason in ipairs({"loading","glyph","missing"}) do
    issue=reason;rev=rev+1;w:render()
    assert(not w.buttons.italic.enable and w.italicHint:lower():find(reason))
    local prior=c.doc.revision
    click(w,"italic");assert(c.doc.revision==prior)
end
issue=nil;rev=rev+1;w:render()
assert(w.buttons.italic.enable)
ui._cmlBadPolygon=ui.javaObject;w:render()
assert(not w.buttons.italic.enable and w.italicHint:find("ItalicProjection"))
ui._cmlBadPolygon=nil;w:render()
assert(w.buttons.italic.enable)
click(w,"tabBasic");click(w,"presets")
local prior=#c.undo
assert(w.presetDialog and w.presetDialog.namedLibrary and Props.mapBlocked(ui))
click(w.presetDialog,"Next");click(w.presetDialog,"Apply")
assert(not w.presetDialog and #c.undo==prior+1)
assert(c:selected().style.fontSize==23 and c:selected().text=="A\nB" and c:selected().leader.x==2)
click(w,"undo");assert(c:selected().style.fontId=="reed")
click(w,"presets")
c.doc.layers[1].locked=true
assert(not w:applyPreset(sample) and c:selected().style.fontId=="reed")
c.doc.layers[1].locked=nil
c.doc.revision=c.doc.revision+1
assert(not w:applyPreset(sample))
Props.close(ui)
assert(not Props.isOpen(ui) and not w.presetDialog)
local count=#c.doc.items
w=open({kind="text",text="",x=100,y=120,style={fontId="reed",fontVersion=1}})
click(w,"tabEffects");assert(w.buttons.italic.enable)
click(w,"italic");click(w,"tabBasic");click(w,"presets")
assert(w.presetDialog and w.boxes.text.value=="")
click(w.presetDialog,"Apply")
assert(not w.presetDialog and w.preview.item.text=="+" and w.boxes.text.value=="")
click(w,"Apply");assert(Props.isOpen(ui) and #c.doc.items==count)
Props.close(ui)
print("P3.23 text decorations, fallback, inherited bold and inspector presets passed")
