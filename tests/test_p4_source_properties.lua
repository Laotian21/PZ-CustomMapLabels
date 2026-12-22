if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
function getText(k) return k end
local function noop() end
local function movable(b)
    function b:setX(v) self.x=v end
    function b:setY(v) self.y=v end
    function b:setWidth(v) self.width=v end
    function b:setHeight(v) self.height=v end
    function b:setVisible(v) self.visible=v end
    return b
end
ISPanel={}
function ISPanel:new(x,y,w,h)
    return movable(setmetatable({x=x,y=y,width=w,height=h,children={},initialise=noop,instantiate=noop,drawText=noop}, {__index=self}))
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
    return movable({x=x,y=y,width=w,height=h,value=title,initialise=noop,instantiate=noop,setMultipleLine=noop,setMaxLines=noop,setMaxTextLength=noop,
        setText=function(self,v) self.value=v end,getInternalText=function(self) return self.value end,
        focus=function(self) self.focused=true end,unfocus=function(self) self.focused=false end})
end
local P=require("CML_CanvasProperties")
local C=require("CML_CanvasController")
local M=require("CML_CanvasModel")
local ui=ISPanel:new(0,0,900,600)
local c=assert(C.new(M.new("source-properties")))
local function open(draft)
    local ok,w=P.open(ui,c,nil,draft)
    assert(ok and P.isOpen(ui))
    w:render()
    return w
end

assert(c:create({kind="icon",symbolId="Apple",x=100,y=120,style={
    scale=1.5,ink={r=.2,g=.4,b=.6,a=.8},rotation=0,matchPerspective=false
}}))
local icon=c:selected()
local w=open()
assert(w.boxes.scale and w.boxes.color and w.boxes.rotation and w.buttons.matchPerspective)
assert(not w.boxes.width and not w.boxes.dashLength and not w.boxes.dashGap and not w.boxes.fill
    and not w.boxes.fillOpacity and not w.buttons.dash and not w.buttons.fillState,
    "icons expose no line or area-fill controls")
assert(w.boxes.color.initial=="#336699CC","icon colour reads its ink")
w.boxes.scale:setText("2.25");w.boxes.scale:onLostFocus()
assert(c:selected().style.scale==2.25)
w.boxes.color:setText("#804020");w.boxes.color:onLostFocus()
assert(c:selected().style.ink.r==128/255 and c:selected().style.ink.g==64/255
    and c:selected().style.ink.b==32/255 and c:selected().style.ink.a==.8)
w.boxes.rotation:setText("35");w.boxes.rotation:onLostFocus()
assert(c:selected().style.rotation==35)
w.buttons.matchPerspective:click()
assert(c:selected().style.matchPerspective==true,"grounding toggle applies")
w.buttons.undo:click()
assert(c:selected().style.matchPerspective==false,"grounding edit is independently undoable")
w.buttons.undo:click()
assert(c:selected().style.rotation==0,"rotation edit is independently undoable")
w.boxes.rotation:setText("361");w.boxes.rotation:onLostFocus()
assert(w.status and c:selected().style.rotation==0,"invalid icon rotation is rejected")
w.boxes.rotation:setText("0");w.boxes.rotation:onLostFocus()
P.close(ui)

assert(c:create({kind="text",text="Grounded text",x=10,y=20,style={ink="#336699"}}))
w=open()
assert(w.boxes.rotation and w.buttons.matchPerspective,"text exposes rotation and grounding")
w.boxes.rotation:setText("-90");w.boxes.rotation:onLostFocus()
assert(c:selected().style.rotation==-90)
w.buttons.matchPerspective:click()
assert(c:selected().style.matchPerspective==true)
w.buttons.undo:click()
assert(c:selected().style.matchPerspective==nil and c:selected().style.rotation==-90)
w.buttons.undo:click()
assert(c:selected().style.rotation==nil)
P.close(ui)

local draft={kind="icon",symbolId="Apple",x=300,y=400,style={ink="#FFFFFF"}}
w=open(draft)
w.boxes.scale:setText("3")
w.boxes.scale:onLostFocus()
w.boxes.rotation:setText("90")
w.boxes.rotation:onLostFocus()
w.buttons.matchPerspective:click()
assert(w.preview and w.preview.item.style.scale==3 and w.preview.item.style.rotation==90
    and w.preview.item.style.matchPerspective==true,"icon edits preview before saving")
assert(draft.style.scale==nil and draft.style.rotation==nil and draft.style.matchPerspective==nil,
    "preview leaves the draft source untouched")
w.buttons.Apply:click()
assert(not P.isOpen(ui) and c:selected().kind=="icon" and c:selected().style.scale==3
    and c:selected().style.rotation==90 and c:selected().style.matchPerspective==true,
    "apply confirms the preview into the canvas")
assert(c:undoOnce() and c:selected().kind=="text","the created icon can be undone")

assert(c:redoOnce());local icon=c.selectedId
assert(c:create({kind="line",points={{x=1,y=3},{x=2,y=5}}}))
local line=c.selectedId
assert(c:setSelection({line,icon},icon));assert(c:batchStyle({width=6,color="#338844"}))
assert(c:selected().style.ink=="#338844" and not c:selected().style.width)
assert(c:setSelection({line},line));assert(c:selected().style.width==6)
print("PASS icon and text properties, rotation, grounding and mixed styles")
