if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
function getText(k) return k end
local function noop() end
ISPanel={}
function ISPanel:new(x,y,w,h)
    return setmetatable({width=w,height=h,children={},initialise=noop,instantiate=noop,setVisible=noop,drawText=noop}, {__index=self})
end
function ISPanel:addChild(b) self.children[b]=true end
function ISPanel:removeChild(b) self.children[b]=nil end
function ISPanel:setScrollHeight(n) self.total=n end
ISButton={}
function ISButton:new(x,y,w,h,title,target,fn)
    return {width=w,height=h,title=title,initialise=noop,setTitle=function(self,v) self.title=v end,
        click=function(self) fn(target,self) end}
end
ISTextEntryBox={}
function ISTextEntryBox:new(title,x,y,w,h)
    return {value=title,initialise=noop,instantiate=noop,setMultipleLine=noop,setMaxLines=noop,setMaxTextLength=noop,
        setText=function(self,v) self.value=v end,getInternalText=function(self) return self.value end,
        focus=function(self) self.focused=true end,unfocus=function(self) self.focused=false end}
end
local P=require("CML_CanvasProperties")
local C=require("CML_CanvasController")
local M=require("CML_CanvasModel")
local ui=ISPanel:new(0,0,800,480)
local c=assert(C.new(M.new("props")))
local changed
local function open(draft)
    local ok,w=P.open(ui,c,function(v) changed=v end,draft)
    assert(ok and ui.children[w] and P.isOpen(ui) and not P.open(ui,c))
    w:render()
    w.body:paintContent()
    return w
end
local draft={kind="note",x=20.25,y=21,text="",style={ink={r=.01,g=.2,b=.5}}}
local w=open(draft)
assert(w.boxes.text.focused and w.body.total>w.body.height and not w.buttons.Delete)
assert(P.key(ui,211,false) and P.isOpen(ui))
w.buttons.Apply:click()
assert(w.status and #c.doc.items==0,"empty note stays open")
w.boxes.text:setText("A\nB")
w.boxes.lineColors:setText("#FF0000 #00FF0080")
w.boxes.fontSize:setText("26")
w.boxes.stroke:setText("2")
w.boxes.background:setText("#12345688")
w.buttons.align:click()
w.buttons.Apply:click()
assert(changed and not P.isOpen(ui) and not w.boxes.text.focused and not ui.children[w])
local n=c:selected()
assert(n.text=="A\nB" and n.style.lineColors[2].g==1 and n.style.lineColors[2].a==128/255)
assert(n.style.align=="center" and n.style.fontSize==26 and n.style.ink.r==.01 and draft.text=="")
w=open()
w.boxes.text:setText("lost")
w.buttons.Delete:click()
assert(P.isOpen(ui) and c:selected()==n,"no loss on a conflicting action")
assert(P.key(ui,1,false) and not changed and not P.isOpen(ui) and not P.key(ui,211,false))
w=open()
w.boxes.x:setText("10.75")
w.boxes.minZoom:setText("19")
w.boxes.maxZoom:setText("18")
w.buttons.Apply:click()
assert(P.isOpen(ui) and c:selected().x==20.25,"invalid interval rolls back")
w.boxes.maxZoom:setText("21")
w.buttons.Apply:click()
assert(changed and c:selected().x==10.75 and c:undoOnce() and c:selected().x==20.25)
open().buttons.Duplicate:click()
assert(#c.doc.items==2 and c:selected().x==22.25)
open().buttons.Back:click()
assert(c.doc.items[1]==c:selected())
open().buttons.Front:click()
assert(c.doc.items[2]==c:selected())
open().buttons.Delete:click()
assert(#c.doc.items==1)
assert(c:create({kind="arrow",points={{x=1,y=2},{x=4,y=4}}}))
w=open()
w.boxes.points:setText("2.5, 3\n4, 8")
w.buttons.dash:click()
w.buttons.arrow:click()
w.boxes.width:setText("5")
w.buttons.Apply:click()
assert(c:selected().points[1].x==2.5 and c:selected().style.arrow=="both" and c:selected().style.dash=="dashed")
assert(c:create({kind="rect",x1=0,x2=3,y1=1,y2=2}))
w=open()
w.boxes.fill:setText("#112233AA")
w.buttons.Apply:click()
assert(c:selected().style.fill.a==170/255)
assert(c:create({kind="freehand",points={{x=2,y=3},{x=10,y=10}}}))
w=open()
w.boxes.smoothing:setText("0.5")
w.boxes.anchorX:setText("5")
w.buttons.Apply:click()
assert(c:selected().points[2].x==13 and c:selected().style.smoothing==.5)
w=open()
P.close(ui)
assert(not changed and not P.isOpen(ui))
print("P4 PROPERTIES PASS")
