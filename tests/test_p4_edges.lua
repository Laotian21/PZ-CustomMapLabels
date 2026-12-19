if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
function getText(k) return k end
local function noop() end
ISPanel={}
function ISPanel:new(x,y,w,h)
    return setmetatable({x=x,y=y,width=w,height=h,children={},initialise=noop,instantiate=noop,drawText=noop}, {__index=self})
end
function ISPanel:setVisible(v) self.visible=v end
function ISPanel:getYScroll() return self.scroll or 0 end
function ISPanel:setYScroll(n) self.scroll=math.max(self.height-self.total,math.min(n,0)) end
function ISPanel:addChild(b) self.children[b]=true end
function ISPanel:removeChild(b) self.children[b]=nil end
function ISPanel:setScrollHeight(n) self.total=n end
ISButton={}
function ISButton:new(x,y,w,h,title,target,fn)
    return {x=x,y=y,width=w,height=h,title=title,initialise=noop,setTitle=function(self,v) self.title=v end,
        click=function(self) fn(target,self) end}
end
local UI=require("CML_CanvasShareUI")
local Model=require("CML_CanvasModel")
local Share=require("CML_CanvasShare")
local Json=require("CML_Json")
local ui=ISPanel:new(0,0,480,380)
local api={x=400,y=300}
function api:centerOn(x,y) self.x,self.y=x,y end
function api:getCenterWorldX() return self.x end
function api:getCenterWorldY() return self.y end
function api:worldToUIX(x,y) return x-self.x+240 end
function api:worldToUIY(x,y) return y-self.y+190 end
ui.mapAPI=api
local doc=assert(Model.new("local"))
doc.layers[2]={id="copy",nameKey="UI_CML_Canvas_LayerDefault"}
doc.layers[3]={id="hidden",visible=false}
for i=1,10 do
    assert(Model.add(doc,{id="edge"..i,kind="rect",x1=2,y1=1,x2=10+i,y2=5,style={minZoom=12}}))
end
assert(Model.add(doc,{id="extra",kind="rect",layerId="copy",x1=4,y1=1,x2=14,y2=3}))
local initial=Json.encode(doc)
local state={controller={doc=doc,selectedId="extra"},session={receipts={origin={layers={default="copy"}}}}}
local region={kind="rect",x1=0,x2=10,y1=0,y2=10}
local opts={region=region}
local clip="unchanged"
Clipboard={getClipboard=function() return clip end,setClipboard=function(s) clip=s end}
local ok,w=UI.open(ui,state,opts)
assert(ok and w.buttons.ImportSelection and not w.buttons["layer:hidden"])
assert(w.buttons["layer:copy"].tooltip~=w.buttons["layer:default"].tooltip)
local source=false
for _,l in ipairs(w.lines) do if l.text:find("origin") then source=true end end
assert(source)
w.buttons["layer:default"]:click()
assert(#w.report.crossed==10 and #w.report.selected==0 and not w.buttons["cross:edge9"])
w.buttons["cross:edge2"]:click()
assert(#w.report.selected==1 and w.report.selected[1].id=="edge2")
w.buttons.Next:click() w.buttons["cross:edge9"]:click()
w.buttons.Apply:click()
local d=assert(Share.decode(clip))
assert(#d.doc.items==2 and d.source.items[1].sourceId=="edge2" and d.source.items[2].sourceId=="edge9")
w.buttons.Prev:click() w.buttons["cross:edge2"]:click()
assert(#w.report.selected==1 and w.report.selected[1].id=="edge9")
w.buttons.Crossing:click() assert(#w.report.selected==10)
w.buttons.Crossing:click() assert(#w.report.selected==0 and not w.crossing)
w.buttons["cross:edge1"]:click()
w.buttons["layer:copy"]:click() assert(not w.crossing and #w.report.crossed==11)
w.buttons["cross:edge2"]:click()
w.buttons["locate:edge2"]:click()
local p=w.focus
assert(p and ui.children[p] and w.visible==false and api.x==7 and api.y==3)
local strokes,borders=0,0
function p:drawLine() strokes=strokes+1 end
function p:drawRectBorder() borders=borders+1 end
p:render()
assert(strokes==4 and borders==1 and state.controller.selectedId=="extra" and Json.encode(doc)==initial)
w.buttons.Cancel:click() assert(UI.isOpen(ui))
assert(UI.key(ui,1,false) and w.visible and not w.focus and not ui.children[p] and api.x==400 and api.y==300)
assert(w.crossing.edge2 and #w.report.selected==1)
w.buttons["locate:edge2"]:click() w.buttons.Back:click() assert(not w.focus)
w.buttons.Scope:click() assert(not w.buttons.ImportSelection and not w.crossing)
w.buttons.Scope:click()
function state:previewShare(data,mode,r)
    assert(r==region and mode=="copy") self.preview=r
    return Share.preview(doc,data,nil,r)
end
function state:importShare(data,mode,r) assert(r==self.preview and mode=="copy") self.applied=r return true end
w.buttons.ImportSelection:click() assert(w.importing and w.report.outside==2)
w.buttons.ReturnExport:click() assert(not w.importing and w.buttons.ImportSelection)
w.buttons.ImportSelection:click() w.buttons.Apply:click()
assert(state.applied==region and not UI.isOpen(ui) and Json.encode(doc)==initial)
ok,w=UI.open(ui,state,opts)
w.buttons["layer:default"]:click() w.buttons["locate:edge2"]:click()
doc.revision=doc.revision+1
w.buttons.Back:click()
assert(w.error and not w.focus and not w.crossing and #w.report.selected==0)
w.buttons["layer:default"]:click() w.buttons["locate:edge2"]:click()
p=w.focus UI.close(ui)
assert(not ui.children[p] and not ui.children[w] and api.x==400 and api.y==300)
print("P4 EDGES PASS")
