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
local pack=[[ {"schemaVersion":1,"packId":"roads","name":"Roads","regions":[{"id":"west","name":{"en":"West"},"scope":{"type":"global"},"symbols":[{"kind":"text","x":2,"y":3,"text":"Hi","id":"one"}]}]} ]]
local ui=ISPanel:new(0,0,320,280)
local doc=assert(Model.new("src"))
doc.layers[2]={id="secret",visible=false}
doc.layers[3]={id="locked",locked=true}
assert(Model.add(doc,{id="a",kind="text",x=2,y=2,text="Hi"}))
assert(Model.add(doc,{id="b",kind="rect",x1=1,y1=1,x2=12,y2=4}))
assert(Model.add(doc,{id="c",kind="text",x=2,y=2,text="private",layerId="secret"}))
local state={controller={doc=doc},writes=0}
function state:previewShare(d,mode)
    if mode=="merge" and not self.receipt then return nil,"missing receipt" end
    return Share.preview(self.controller.doc,d,mode=="merge" and self.receipt or nil)
end
function state:importShare(d,mode)
    if self.fail then return nil,"storage" end
    local fn=mode=="merge" and Share.mergeInto or Share.copyInto
    local out,receipt=fn(self.controller.doc,d,self.receipt)
    self.controller.doc,self.receipt=assert(out),receipt
    self.writes=self.writes+1
    return true
end
local clip="old"
Clipboard={getClipboard=function() return clip end,setClipboard=function(s) clip=s end}
local function open(opts)
    local ok,w=UI.open(ui,state,opts)
    assert(ok and ui.children[w] and UI.isOpen(ui) and not UI.open(ui,state,opts))
    assert(w.y==math.floor((ui.height-w.height)/2) and w.body.y+w.body.height<w.height-2*w.rh)
    assert(w.buttons.Apply.y+w.buttons.Apply.height<=w.height and w.buttons.Apply.x+w.buttons.Apply.width<=w.width)
    w:render() w.body:paintContent()
    return w
end
local closed,w=0,nil
local function onClose()
    assert(not UI.isOpen(ui) and not ui.children[w] and w.visible==false)
    closed=closed+1
    UI.close(ui)
end
local opts={region={kind="rect",x1=0,x2=10,y1=0,y2=10},packJson=pack,onClose=onClose}
assert(not UI.open(ISPanel:new(0,0,240,180),state,opts) and closed==0)
w=open(opts)
assert(not w.pack and not w.previewPackJson and closed==0)
assert(w.report and #w.report.selected==0 and not w.buttons["layer:secret"] and w.buttons["layer:locked"])
w.buttons.Apply:click()
assert(clip=="old" and w.error)
w.buttons["layer:default"]:click()
assert(#w.report.selected==1 and #w.report.crossed==1 and w.buttons.Crossing)
w.buttons.Apply:click()
local pure=assert(Share.decode(clip))
assert(#pure.doc.items==1 and not pure.packJson)
w.buttons.Crossing:click()
assert(#w.report.selected==2)
w.buttons.Scope:click()
assert(w.full and not w.crossing and not w.buttons.Crossing and #w.report.selected==2)
w.buttons.Scope:click() w.buttons.Crossing:click() w.buttons.Pack:click()
local prev=clip
opts.region.x2=9
w.buttons.Apply:click()
assert(clip==prev and not w.crossing and not w.pack and #w.report.selected==0)
w.buttons["layer:default"]:click() w.buttons.Crossing:click() w.buttons.Pack:click()
w.buttons.Apply:click()
local combined=clip
local d=assert(Share.decode(combined))
assert(#d.doc.items==2 and d.packJson==pack and d.doc.items[2].x2==12)
local setter=Clipboard.setClipboard
Clipboard.setClipboard=function() return false end
w.buttons.Apply:click() assert(w.error)
Clipboard.setClipboard=setter
assert(UI.key(ui,211,false) and UI.key(ui,1,true) and UI.isOpen(ui))
assert(UI.key(ui,1,false) and not UI.isOpen(ui) and not ui.children[w])
UI.close(ui) w.buttons.Cancel:click() assert(closed==1)
ui.width=276
w=open({includePack=true,packJson="",onClose=onClose})
assert(not w.pack and not w.buttons.Pack)
w.buttons.Cancel:click() assert(closed==2)
opts.includePack=true
local valid=false
opts.validatePack=function(raw,region)
    if valid=="error" then error("internal") end
    return valid and raw==opts.packJson and region==opts.region
end
w=open(opts)
assert(w.pack and w.previewPackJson==pack and w.packId=="roads")
assert(not w.buttons.Scope and w.regionCount==1 and w.symbolCount==1)
w.buttons.Pack:click() w.buttons.Scope:click() assert(w.full)
w.buttons.Pack:click() assert(not w.full and not w.buttons.Scope and not w.crossing)
assert(w:onMouseWheel(1) and w.body:getYScroll()==-40)
w.buttons["layer:default"]:click()
assert(w.body:getYScroll()==-40 and w.y==8)
clip="unchanged"
w.buttons.Apply:click() assert(clip=="unchanged" and w.error and w.status=="UI_CML_CanvasShareUI_PackChanged")
valid="error"
w.buttons.Apply:click() assert(clip=="unchanged" and w.error and w.status=="UI_CML_CanvasShareUI_PackChanged")
valid=true
w.buttons.Apply:click()
assert(Share.decode(clip).packJson==pack)
prev=clip
opts.packJson=pack:gsub('"roads"','"other"')
w.buttons.Apply:click()
assert(clip==prev and not w.pack and not w.previewPackJson and #w.report.selected==0 and w.body:getYScroll()==0)
w.buttons["layer:default"]:click() w.buttons.Pack:click()
assert(w.previewPackJson==opts.packJson and w.packId=="other")
w.buttons.Apply:click()
assert(Share.decode(clip).packJson==opts.packJson)
w.buttons.Cancel:click() assert(closed==3)
state.controller.doc=assert(Model.new("personal"))
clip="garbage"
w=open({import=true,onClose=onClose})
w.buttons.Apply:click() assert(not w.report and state.writes==0)
clip=combined w.buttons.Read:click()
assert(w.report.added==2 and #state.controller.doc.items==0 and w.buttons.Extract)
local oldExtract=w.buttons.Extract
clip="invalid" w.buttons.Read:click() oldExtract:click()
assert(not w.buttons.Extract and clip=="invalid")
clip=combined w.buttons.Read:click()
assert(w.buttons.Extract.y+w.buttons.Extract.height<=w.body.total)
clip="changed"
w.buttons.Extract:click() assert(clip==pack and state.writes==0 and w.status=="UI_CML_CanvasShareUI_Extracted")
w.buttons.merge:click() w.buttons.Apply:click() assert(not w.report and state.writes==0)
assert(w.status=="UI_CML_CanvasShareUI_NoMerge")
for _,l in ipairs(w.lines) do assert(not l.text:find("missing receipt")) end
w.buttons.copy:click()
assert(Model.add(state.controller.doc,{id="local",kind="text",x=4,y=5,text="personal"}))
w.buttons.Apply:click() assert(state.writes==0 and w.error)
state.fail=true w.buttons.Apply:click() assert(w.error and UI.isOpen(ui))
assert(closed==3 and w.status=="UI_CML_CanvasShareUI_Failed")
state.fail=false w.buttons.Apply:click() assert(state.writes==1 and not UI.isOpen(ui) and #state.controller.doc.items==3)
assert(closed==4)
clip=combined w=open({import=true}) w.buttons.merge:click()
assert(w.report.unchanged==2 and state.writes==1)
w.buttons.Apply:click() assert(state.writes==2 and not UI.isOpen(ui))
Clipboard=nil w=open({import=true}) assert(w.error and not w.report)
w.buttons.Cancel:click() assert(not UI.isOpen(ui))
print("P4 SHARE UI PASS")
