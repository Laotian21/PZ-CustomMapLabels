if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
function getText(k) return k end
local function noop() end
local function movable(b)
    function b:setX(v) self.x=v end; function b:setY(v) self.y=v end
    function b:setWidth(v) self.width=v end; function b:setHeight(v) self.height=v end
    function b:setVisible(v) self.visible=v end
    return b
end
ISPanel={}
function ISPanel:new(x,y,w,h) return movable(setmetatable({x=x,y=y,width=w,height=h,children={},initialise=noop,instantiate=noop,drawText=noop}, {__index=self})) end
function ISPanel:addChild(b) self.children[b]=true end
function ISPanel:removeChild(b) self.children[b]=nil end
function ISPanel:setScrollHeight(n) self.total=n end
ISButton={}
function ISButton:new(x,y,w,h,title,target,fn) return movable({width=w,height=h,title=title,initialise=noop,setTitle=function(self,v) self.title=v end,click=function(self) fn(target,self) end}) end
ISTextEntryBox={}
function ISTextEntryBox:new(title,x,y,w,h) return movable({x=x,y=y,width=w,height=h,value=title,initialise=noop,instantiate=noop,setMultipleLine=noop,setMaxLines=noop,setMaxTextLength=noop,setText=function(self,v) self.value=v end,getInternalText=function(self) return self.value end,focus=function(self) self.focused=true end,unfocus=function(self) self.focused=false end}) end
local P=require("CML_CanvasProperties")
local C=require("CML_CanvasController")
local M=require("CML_CanvasModel")
local ui=ISPanel:new(0,0,800,480)
local c=assert(C.new(M.new("m4-properties-ui")))
assert(c:create({kind="note",x=1,y=2,text="A\nB",style={lineColors={"#FF0000","#00FF00"}}}))
local ok,w=P.open(ui,c,function() end)
assert(ok and w and not w.boxes.lineColors,"legacy line color input is removed")
assert(w.buttons.rowStyle1 and w.buttons.rowStyle2,"visual row style controls remain")
w.buttons.rowStyle1:click()
assert(w.boxes.rowInk and w.boxes.rowSize,"visual row color and size controls remain")
w.boxes.rowInk:setText("#123456")
w.boxes.rowInk:onLostFocus()
assert(c:selected().style.lineStyles and c:selected().style.lineStyles[1].ink.r==0x12/255,"row color edits remain available")
assert(c:selected().style.lineColors==nil,"legacy line colors migrate away after row edit")
w.buttons.foldFonts:click()
assert(w.choices.fontId=="default")
w.buttons.fontFollow:click()
assert(c:selected().style.fontId=="@follow" and w.choices.fontId=="@follow")
w.buttons.fontDefault:click()
assert(not c:selected().style.fontId and c:selected().style.lineStyles[1].ink.r==0x12/255)
w.buttons.undo:click()
assert(c:selected().style.fontId=="@follow")
P.close(ui)
print("M4 PROPERTIES UI PASS")
