if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
function getText(k) return k end
local function noop() end
local function movable(w)
    function w:setX(x) self.x=x end
    function w:setY(y) self.y=y end
    function w:setWidth(width) self.width=width end
    function w:setHeight(height) self.height=height end
    function w:setVisible(value) self.visible=value end
    return w
end
ISPanel={}
function ISPanel:new(x,y,w,h)
    return movable(setmetatable({width=w,height=h,children={},initialise=noop,instantiate=noop,drawText=noop}, {__index=self}))
end
function ISPanel:addChild(b) self.children[b]=true end
function ISPanel:removeChild(b) self.children[b]=nil end
function ISPanel:setScrollHeight(n) self.total=n end
ISButton={}
function ISButton:new(x,y,w,h,title,target,fn)
    return movable({width=w,height=h,title=title,initialise=noop,setTitle=function(self,v) self.title=v end,
        click=function(self) fn(target,self) end})
end
ISTextEntryBox={}
function ISTextEntryBox:new(title,x,y,w,h)
    return movable({value=title,initialise=noop,instantiate=noop,setMultipleLine=noop,setMaxLines=noop,setMaxTextLength=noop,
        setText=function(self,v) self.value=v end,getInternalText=function(self) return self.value end,
        focus=function(self) self.focused=true end,unfocus=function(self) self.focused=false end})
end
local P=require("CML_CanvasProperties")
local C=require("CML_CanvasController")
local M=require("CML_CanvasModel")
local ui=ISPanel:new(0,0,800,480)
local G=require("CML_CanvasGestures")
local R=require("CML_CanvasRenderer")
local Theme=require("CML_Theme")
local Export=require("CML_CanvasExport")
local Share=require("CML_CanvasShare")
local Json=require("CML_Json")
local tm={MeasureStringX=function(_,_,s) return #s*8 end,getFontHeight=function() return 14 end}
function getTextManager() return tm end
ui.mapAPI={getZoomF=function() return 8 end,worldToUIX=function(_,x) return x end,
    worldToUIY=function(_,x,y) return y end}
ui.mapAPI.uiToWorldX,ui.mapAPI.uiToWorldY=ui.mapAPI.worldToUIX,ui.mapAPI.worldToUIY
local bg,lines,polys
function ui:drawRect(x,y,w,h,a,r,g,b) bg={r=r,g=g,b=b,a=a} end
function ui:drawTextZoomed(line,x,y,scale,r,g,b,a) lines[#lines+1]={r=r,g=g,b=b,a=a} end
function ui:drawPolygon(_,x,y,u,v,i,j,k,l,r,g,b,a) polys[#polys+1]={r=r,g=g,b=b,a=a} end
local function render(doc)
    bg,lines,polys=nil,{},{}
    assert(R.draw(ui,doc,{synchronous=true})==#doc.items)
end
local function same(a,b)
    for _,key in ipairs({"r","g","b","a"}) do
        assert(a and b and math.abs(a[key]-b[key])<.000001,"channel mismatch "..key)
    end
end
local c=C.new(M.new("palette"))
local s={controller=c,ui=ui,changed=noop,fail=function(_,e) error(e) end}
function s:openText(draft) assert(P.open(ui,c,noop,draft)) end
local function begin(tool,style)
    s.tool,s.style=tool,style
    assert(G.down(s,40,30) and G.up(s,40,30))
    return assert(ui._cmlCanvasProps)
end
local function accept(w,text)
    if text then w.boxes.text:setText(text) end
    w.buttons.Apply:click()
    assert(not P.isOpen(ui) and M.validate(c.doc))
    return c:selected()
end
local getter=Theme.getCanvasPalette
local p={ink={r=.1,g=.2,b=.3,a=1},stroke={r=.2,g=.25,b=.4,a=.95},
    noteInk={r=.96,g=.92,b=.94,a=1},background={r=.07,g=.08,b=.1,a=.88},fill={r=.75,g=.4,b=.8,a=.24}}
Theme.getCanvasPalette=function() return p end
local w=begin("note")
assert(w.boxes.background.initial:sub(-2)=="E0" and w.boxes.color.initial:sub(-2)=="FF")
local note=accept(w,"One\nTwo")
render(c.doc)
same(bg,p.background);same(lines[1],p.noteInk);same(lines[2],p.noteInk)
assert(#lines==2 and not note.style.stroke)
local first=Json.encode(note.style)
-- Neither rereading the tool nor an unrelated commit may recolor existing notes.
p.noteInk.r=.1;p.background.r=.9
assert(P.open(ui,c,noop))
w=ui._cmlCanvasProps
local changed=accept(w,"Three")
assert(Json.encode(changed.style)==first)
assert(c:duplicate(0,80) and Json.encode(c:selected().style)==first)
w=begin("text",{alpha=0,lineStyles={{line=1,ink={r=1,g=0,b=0,a=.3}}}})
local label=accept(w,"Red\nTransparent")
assert(not label.style.lineColors and not label.style.background and not label.style.stroke and label.style.ink.a==0)
render({items={label}})
assert(not bg and #lines==2 and lines[1].a==.3 and lines[1].r==1 and lines[2].a==0)
w=begin("note",{ink="#123456",background={r=0,g=0,b=0,a=0},stroke=0})
local explicit=accept(w,"Manual")
assert(explicit.style.ink=="#123456" and explicit.style.background.a==0)
w=begin("note")
w.boxes.background:setText("#10203000")
w.boxes.color:setText("#33445580")
local edited=accept(w,"RGBA")
render({items={edited}})
assert(bg.a==0 and lines[1].a==128/255 and lines[1].g==68/255)
s.tool,s.style="rect",nil
assert(G.down(s,50,150));G.move(s,180,200)
local pending=s.drag.style
same(pending.color,p.stroke);same(pending.fill,p.fill)
p.stroke.r=.9
assert(G.up(s,180,200))
local rect=c:selected()
render({items={rect}})
same(polys[1],p.fill);same(polys[2],pending.color)
assert(rect.style.color.r==.2)
for _,tool in ipairs({"line","freehand","arrow","polyline"}) do
    local style=G.creationStyle(tool,{width=4})
    same(style.color,p.stroke);assert(not style.fill)
end
assert(G.creationStyle("line",{stroke="#111111"}).color==nil)
local hidden=G.creationStyle("rect",{a=0,fillAlpha=0})
assert(hidden.color.a==0 and hidden.fill.a==0)
local old=assert(c:create({kind="text",x=45,y=45,text="Legacy"}))
assert(old and not c:selected().style)
local wire,report=assert(Export.makeDocument(c.doc,nil,{fullMap=true}))
local raw=assert(Share.encode(wire,report.source))
local decoded=assert(Share.decode(raw))
Theme.getCanvasPalette=function() error("palette consulted while importing or rendering") end
local copy=assert(Share.copyInto(M.new("copy"),decoded))
assert(not copy.items[#copy.items].style)
for i,v in ipairs(copy.items) do
    assert(Json.encode(v.style or {})==Json.encode(decoded.doc.items[i].style or {}))
end
render(copy)
Theme.getCanvasPalette=getter
print("Canvas palette properties, rendering and import passed")
-- Exercise the real Theme module after the isolated channel-routing checks.
assert(Theme.setPreset("obsidian"))
local committed=assert(Theme.getCanvasPalette())
local before=Json.encode(committed)
local realNote=G.creationStyle("note",{})
same(realNote.background,committed.background)
same(realNote.ink,committed.noteInk or committed.ink)
assert(Theme.preview({uiMode="modern",modernTheme="atlas_light",custom=false}))
assert(Theme.current().id=="atlas_light")
assert(Json.encode(Theme.getCanvasPalette())==before,"preview changed committed drawing colors")
assert(Theme.preview(nil))
assert(Theme.setPreset("classic_vanilla"))
assert(Theme.getCanvasPalette()==nil,"classic mode injected modern drawing defaults")
assert(G.creationStyle("rect",nil)==nil)
local legacy=G.creationStyle("note",{width=2})
assert(legacy.width==2 and not legacy.ink and not legacy.background)
assert(Theme.preview({uiMode="modern",modernTheme="obsidian",custom=false}))
assert(Theme.getCanvasPalette()==nil)
assert(Theme.preview(nil))
for _,id in ipairs({"atlas_light","atlas_dark","obsidian","stealth"}) do
    assert(Theme.setPreset(id))
    local palette=assert(Theme.getCanvasPalette())
    local text=G.creationStyle("text",{})
    local shape=G.creationStyle("rect",{})
    local draft=G.creationStyle("note",{})
    same(text.ink,palette.ink)
    same(shape.color,palette.stroke or palette.ink)
    same(draft.ink,palette.noteInk or palette.ink)
    same(draft.background,palette.background)
    assert(not text.stroke and not text.background and not shape.ink)
    assert(draft.background.a>shape.fill.a and shape.fill.a>0 and shape.fill.a<.5)
    local function intensity(c) return .21*c.r+.72*c.g+.07*c.b end
    assert(math.abs(intensity(draft.ink)-intensity(draft.background))>.35,id.." note contrast")
    assert(intensity(text.ink)<.6,id.." light map contrast")
    assert(M.validateItem({id="sample",kind="note",x=1,y=1,text="Ink",style=draft}))
end
print("P4 committed canvas palette passed")
