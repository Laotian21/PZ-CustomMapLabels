if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
function getText(k) return k end
local function noop() end
local fh=18
local tm={getFontHeight=function() return fh end,MeasureStringX=function(_,font,str) return #str*math.floor(fh/2) end}
function getTextManager() return tm end
ISPanel={}
function ISPanel:new(x,y,w,h)
    return setmetatable({x=x,y=y,width=w,height=h,children={},initialise=noop,instantiate=noop,drawText=noop}, {__index=self})
end
function ISPanel:setVisible(v) self.visible=v end
function ISPanel:setX(v) self.x=v end
function ISPanel:setY(v) self.y=v end
function ISPanel:setWidth(v) self.width=v end
function ISPanel:setHeight(v) self.height=v end
function ISPanel:getYScroll() return self.scroll or 0 end
function ISPanel:setYScroll(n) self.scroll=math.max(self.height-self.total,math.min(n,0)) end
function ISPanel:addChild(b) self.children[b]=true end
function ISPanel:removeChild(b) self.children[b]=nil end
function ISPanel:setScrollHeight(n) self.total=n end
ISButton={}
function ISButton:new(x,y,w,h,title,target,fn)
    assert(tm:MeasureStringX(UIFont.Small,title)+10<=w,"native button minimum width")
    return {x=x,y=y,width=w,height=h,title=title,initialise=noop,setTitle=function(self,v) self.title=v end,
        setX=ISPanel.setX,setY=ISPanel.setY,setWidth=ISPanel.setWidth,click=function(self) fn(target,self) end}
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
function state:previewShare(d,mode,region)
    local out,err,report=Share.planImport(self.controller.doc,d,self.receipts or {},mode,region)
    if not out then return nil,err end
    return report
end
function state:importShare(d,mode,region)
    if self.fail then return nil,"storage" end
    self.receipts=self.receipts or {}
    local out,receipt=Share.planImport(self.controller.doc,d,self.receipts,mode,region)
    self.controller.doc=assert(out)
    if receipt then self.receipts[receipt.boardId]=receipt end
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
local function resize(w,width,height)
    ui.width,ui.height=width,height
    w:prerender();w:render()
    assert(ui.cmlCanvasShareUI==w and w.x>=0 and w.y>=0 and w.x+w.width<=width and w.y+w.height<=height)
    for _,b in ipairs({w.buttons.Apply,w.buttons.Cancel}) do
        assert(b.x>=0 and b.y>w.body.y+w.body.height and b.x+b.width<=w.width and b.y+b.height<=w.height)
        assert(tm:MeasureStringX(UIFont.Small,b.title)+10<=b.width)
    end
end
do
    ui.width,ui.height,fh=1920,1080,34
    local builds=0
    local src={native=true,nativeCount=1,build=function() builds=builds+1;return pack end}
    local win=open({region=opts.region,sources=src})
    assert(win.body.height%win.rh==0 and win.buttons["layer:default"]._cmlToggle==false)
    win.buttons["layer:default"]:click();win.buttons.Crossing:click()
    assert(win.buttons["layer:default"]._cmlToggle and win.buttons.Crossing._cmlToggle)
    win:onMouseWheel(1)
    local out,report,oldButton,n=win.output,win.report,win.buttons.Crossing,builds
    assert(win.body:getYScroll()==-win.rh and #report.selected==2)
    resize(win,800,600)
    oldButton:click()
    assert(oldButton:isSelected() and win.buttons.Crossing:isSelected(),"rejected callback cannot flip the stale or current switch")
    assert(win.output==out and win.report==report and win.crossing and win.layers.default and win.native)
    assert(win.body:getYScroll()==-win.rh and builds==n and win.previewPackJson==pack)
    local body=win.body
    resize(win,800,600);assert(win.body==body)
    ui._cmlCanvasToolbar={avoidRect=function() return {x=10,y=8,w=780,h=120} end}
    resize(win,800,600)
    assert(win.y>=134 and win.y+win.height<=592 and win.output==out and win.report==report)
    body=win.body
    resize(win,800,600);assert(win.body==body)
    ui._cmlCanvasToolbar=nil
    resize(win,800,600);assert(win.y<134 and win.output==out and win.report==report)
    resize(win,1920,1080);assert(win.body:getYScroll()==-win.rh and builds==n)
    opts.region.x2=9
    resize(win,800,600)
    assert(win.error and not win.crossing and not win.native and not win.layers.default and clip=="old")
    opts.region.x2=10
    win.buttons.Cancel:click()
    ui.width,ui.height,fh=320,280,18
end
local chosen,valid={},true
local sources={native=false,pack=false,nativeCount=1,packLabel="roads / west"}
function sources.build(n,p)
    if n or p then return pack end
end
w=open({region=opts.region,sources=sources,validatePack=function(text,region,n,p)
    chosen={n,p}
    return valid and text==pack and region==opts.region
end})
assert(w.buttons["source:native"] and w.buttons["source:regionPack"] and not w.previewPackJson)
w.buttons.Scope:click()
assert(w.full)
w.buttons["source:native"]:click()
assert(w.native and not w.regionPack and not w.full and not w.buttons.Scope)
w.buttons.Apply:click()
assert(clip==pack and chosen[1] and not chosen[2])
w.buttons["source:regionPack"]:click()
w.buttons["layer:default"]:click()
w.buttons.Apply:click()
assert(chosen[1] and chosen[2] and Share.decode(clip).packJson==pack)
w.buttons["source:native"]:click()
local last=clip
valid=false w.buttons.Apply:click()
assert(clip==last and w.error and not chosen[1] and chosen[2])
w.buttons["source:regionPack"]:click()
w.buttons.Apply:click()
assert(not w.previewPackJson and not Share.decode(clip).packJson)
w.buttons.ImportSelection:click()
assert(w.importing and w.buttons.ReturnExport)
w.buttons.ReturnExport:click()
assert(not w.importing and not w.native and not w.regionPack and not w.previewPackJson)
w.buttons["source:native"]:click()
assert(w.previewPackJson and w.native)
assert(Model.update(doc,"a",{text="edited"}))
local beforeRefresh=clip
w.buttons.Apply:click()
assert(w.error and not w.native and not w.regionPack and not w.previewPackJson and clip==beforeRefresh)
w.buttons.Cancel:click()
clip="old"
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
assert(w:onMouseWheel(1) and w.body:getYScroll()==-w.rh)
w.buttons["layer:default"]:click()
assert(w.body:getYScroll()==-w.rh and w.y==8)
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
do
    local snapshot,report=w.decoded,w.report
    resize(w,800,600);resize(w,276,280)
    assert(w.error and w.status=="UI_CML_CanvasShareUI_Failed" and w.decoded==snapshot and w.report==report)
    assert(state.writes==0 and w.mode=="copy" and clip==pack)
end
state.fail=false w.buttons.Apply:click() assert(state.writes==1 and not UI.isOpen(ui) and #state.controller.doc.items==3)
assert(closed==4)
clip=combined w=open({import=true})
assert(w.report.independentCopy)
local warning=""
for _,l in ipairs(w.lines) do if l.warning then warning=warning..l.text end end
assert(warning:find("IndependentCopy"))
w.buttons.merge:click()
assert(not w.report.independentCopy)
assert(w.report.unchanged==2 and state.writes==1)
resize(w,800,600);resize(w,276,280);assert(w.mode=="merge" and w.report.unchanged==2 and state.writes==1)
w.buttons.Apply:click() assert(state.writes==2 and not UI.isOpen(ui))
-- A failed preview must drop the previous valid result and leave the clipboard untouched.
local export=require("CML_CanvasExport")
local inspect=export.inspect
local before=clip
w=open({region=opts.region})
assert(w.report)
export.inspect=function() return nil,"UI_CML_CanvasShareUI_Complex" end
w.buttons["layer:default"]:click()
assert(not w.report and not w.output and w.error and w.status=="UI_CML_CanvasShareUI_Complex")
w.buttons.Apply:click() assert(clip==before)
w.buttons.Cancel:click()
clip=combined w=open({import=true,region=opts.region})
assert(not w.report and w.error and w.status=="UI_CML_CanvasShareUI_Complex")
w.buttons.Apply:click() assert(state.writes==2)
w.buttons.Cancel:click()
export.inspect=inspect
-- Objects can cross layer boundaries after import. Never infer a source from
-- a layer name or the layer's old receipt.
ui.width,ui.height,fh=800,600,28
local dest=state.controller.doc
local imported=dest.items[2]
local other=dest.items[3]
local controller=assert(require("CML_CanvasController").new(dest))
state.controller=controller
state.session={receipts=state.receipts}
assert(controller:setSelection({imported.id}))
assert(controller:assignSelectedToLayer("default"))
assert(controller:setSelection({other.id,imported.id}))
w=open({})
assert(w.buttons.SelectionOnly and not w.sourceIndex)
w.buttons.Origins:click()
assert(w.sourceIndex.byId[imported.id]=="board:src")
w.buttons.Origins:click()
assert(w.sourceIndex.byId["local"]=="local" and w.height<=600 and w.width<=800 and w.fh==28)
w.buttons["layer:default"]:click()
assert(#w.report.selected==2)
w.buttons.SelectionOnly:click()
assert(#w.report.selected==1 and w.report.selected[1].id==imported.id)
assert(w.report.excludedReasons.layer==1 and w.report.excludedReasons.item==1)
w.buttons.Origins:click();w.buttons["origin:local"]:click()
assert(#w.report.selected==0)
w.buttons.Origins:click();w.buttons["origin:board:src"]:click()
assert(#w.report.selected==1 and w.report.selected[1].id==imported.id)
w.buttons.Apply:click()
local chosenOnly=assert(Share.decode(clip))
assert(#chosenOnly.doc.items==1 and chosenOnly.source.items[1].sourceId==imported.id)
assert(chosenOnly.source.boardId==dest.boardId,"filters must not replace local share identity")
clip="untouched"
assert(controller:setSelection({"local",other.id}))
w.buttons.Apply:click()
assert(clip=="untouched" and w.error and w.selectedOnly and #w.report.selected==0 and w.origin=="all")
w.buttons["layer:default"]:click()
local receipt=state.receipts.src
local mapping=receipt.items.a
local saved=mapping.baseline
mapping.baseline="invalid"
w.buttons.Apply:click()
assert(clip=="untouched" and w.error and #w.report.selected==0)
w.buttons.Origins:click();assert(w.buttons["origin:unknown"])
w.buttons["origin:unknown"]:click();w.buttons["layer:default"]:click()
assert(w.selectedOnly and #w.report.selected==0);w.buttons.SelectionOnly:click()
assert(#w.report.selected==1 and w.report.selected[1].id==imported.id)
mapping.baseline=saved
w.buttons.Apply:click();assert(clip=="untouched" and w.error)
w.buttons.Cancel:click()
-- The import view pages over every incoming item. Changing page, cycling
-- filters and locating a preview cannot commit, replan or change camera state.
local incoming=Model.new("tour")
for i=1,14 do assert(Model.add(incoming,{id="pin"..i,kind="text",x=i,y=i,text="example"})) end
local out,r=export.makeDocument(incoming,nil,{fullMap=true})
clip=assert(Share.encode(out,r.source))
local calls,oldPreview=0,state.previewShare
function state:previewShare(...)
    calls=calls+1
    return oldPreview(self,...)
end
local api={cx=102,cy=204}
function api:getCenterWorldX() return self.cx end
function api:getCenterWorldY() return self.cy end
function api:centerOn(x,y) self.cx,self.cy=x,y end
function api:worldToUIX(x,y) return x end
function api:worldToUIY(x,y) return y end
ui.mapAPI=api
w=open({import=true,region={kind="rect",x1=0,y1=0,x2=9.5,y2=9.5}})
assert(w.report.added==9 and w.report.outside==5 and w.buttons["detail:1"] and not w.buttons["detail:7"])
local oldDetail=w.buttons["detail:1"]
w.buttons.detailPageNext:click()
assert(w.buttons["detail:7"] and not w.buttons["detail:1"])
oldDetail:click();assert(not w.focus)
w.buttons["detail:7"]:click();assert(w.focus and api.cx==7 and api.cy==7)
ui.width,ui.height=540,450
w.focus:prerender()
assert(w.focus.width==540 and w.focus.height==450 and w.buttons.Back.x+w.buttons.Back.width<=540)
assert(UI.key(ui,1,false) and not w.focus and UI.isOpen(ui) and api.cx==102 and api.cy==204)
resize(w,540,450);assert(w.buttons["detail:7"] and not w.buttons["detail:1"])
resize(w,800,600)
w.buttons.Details:click()
assert(w.detailFilter=="outside" and w.buttons["detail:10"] and not w.buttons["detail:7"])
local reason=""
for _,l in ipairs(w.lines) do if l.warning then reason=reason..l.text end end
assert(reason:find("ReasonOutside") and not reason:find("outside or crossing"))
w.buttons.Details:click();assert(w.detailFilter=="added" and w.buttons["detail:1"])
assert(calls==1 and state.writes==2)
receipt.revision=receipt.revision+1
w.buttons.Apply:click()
assert(w.error and calls==2 and state.writes==2 and w.detailPage==1 and not w.detailFilter)
receipt.revision=receipt.revision-1
w.buttons.Cancel:click()
clip=combined
w=open({import=true})
w.buttons.merge:click()
assert(w.report.conflicts>=1 and w.buttons.Details)
w.buttons.Details:click()
assert(w.detailFilter=="conflicts")
local warningText=""
for _,l in ipairs(w.lines) do if l.warning then warningText=warningText..l.text end end
assert(warningText:find("ReasonEdited") or warningText:find("ReasonOrder"))
assert(not warningText:find("local edits") and not warningText:find("unsafe layer order"))
w.buttons.Cancel:click()
-- A new source descriptor invalidates the previous preview even without a
-- pack text or canvas revision change.
w=open({sources=sources})
w.buttons["source:native"]:click()
sources.nativeCount=2
local previousClip=clip
w.buttons.Apply:click()
assert(w.error and clip==previousClip and not w.native and not w.previewPackJson)
w.buttons.Cancel:click()

-- Recheck visibility at confirmation even if a caller bypassed revision stamps.
do
    local board=Model.new("safety")
    assert(Model.add(board,{id="visible",kind="note",x=1,y=1,text="public"}))
    assert(Model.add(board,{id="hidden",kind="note",x=1,y=2,text="private",style={visible=false}}))
    local picked={visible=true,hidden=true,gone=true}
    state.controller={doc=board,selectionSet=function() return picked end}
    state.session={receipts={}}
    clip="unchanged"
    w=open({})
    assert(w.selectionSize==2)
    w.buttons.SelectionOnly:click()
    w.buttons["layer:default"]:click()
    assert(#w.report.selected==1 and w.report.excludedReasons.hidden==1)
    board.items[1].text="changed"
    w.buttons.Apply:click()
    assert(clip=="unchanged" and w.error and #w.report.selected==0)
    w.buttons["layer:default"]:click()
    board.items[1].style={visible=false}
    w.buttons.Apply:click()
    assert(clip=="unchanged" and w.error and #w.report.selected==0)
    board.items[1].style=nil
    w.buttons["layer:default"]:click()
    board.layers[1].visible=false
    w.buttons.Apply:click()
    assert(clip=="unchanged" and w.error and not w.buttons["layer:default"])
    board.layers[1].visible=true
    w.buttons.Cancel:click()
    w=open({})
    w.buttons["layer:default"]:click()
    state.validateContext=function() return false end
    w.buttons.Apply:click()
    assert(clip=="unchanged" and state.writes==2)
    state.validateContext=nil
    w.buttons.Apply:click()
    assert(not clip:find("private",1,true) and #assert(Share.decode(clip)).doc.items==1)
    w.buttons.Cancel:click()
    w=open({import=true})
    assert(w.report and w.report.added==1)
    state.validateContext=function() return false end
    w.buttons.Apply:click()
    assert(state.writes==2 and state.controller.doc==board and #board.items==2)
    state.validateContext=nil
    w.buttons.Cancel:click()
end
-- Area grouping is additive to exact region tests and never lists hidden notes.
do
    local Map=require("CML_MapIndex")
    local ensure,at,revision=Map.ensure,Map.at,Map.revision
    local version,pending,calls=1,true,0
    Map.ensure=function() if not pending then return {maps={}} end end
    Map.revision=function() return version end
    Map.at=function(x,y)
        calls=calls+1
        if x<5 then return {dir="City"} end
        if x>10 then return {dir="West"} end
    end
    local board=Model.new("areas")
    for i=1,14 do assert(Model.add(board,{id="pin"..i,kind="note",x=i,y=2,text="local"})) end
    assert(Model.add(board,{id="invisible",kind="note",x=1,y=2,text="secret",style={visible=false}}))
    assert(Model.add(board,{id="edge",kind="rect",x1=2,y1=1,x2=6,y2=3}))
    state.controller={doc=board,selectionSet=function() return {edge=true} end}
    w=open({region={kind="rect",x1=0,y1=0,x2=4.5,y2=4}})
    w.buttons["layer:default"]:click()
    assert(#w.report.selected==4 and #w.report.crossed==1)
    w.buttons.Areas:click();assert(not w.areas and calls==0)
    pending=false
    w.buttons.Areas:click();w.buttons.Areas:click()
    assert(#w.areas.groups==3 and calls==15 and w.areas.groups[1].count==5)
    w.buttons["area:1"]:click()
    assert(w.report.excludedReasons.area==10 and w.report.excludedReasons.hidden==1)
    assert(#w.report.selected==4 and #w.report.crossed==1)
    w.buttons.Crossing:click()
    w.buttons.Areas:click();w.buttons["area:all"]:click()
    assert(not w.crossing and #w.report.selected==4)
    w.buttons.Areas:click();w.buttons["area:1"]:click()
    w.buttons.Crossing:click()
    w.buttons.Origins:click();w.buttons["origin:local"]:click()
    assert(not w.crossing and #w.report.selected==4)
    w.buttons.Crossing:click();w.buttons.SelectionOnly:click()
    assert(not w.crossing and #w.report.selected==0)
    w.buttons.SelectionOnly:click()
    local cached=w.output
    w.buttons.Exclusions:click();assert(w.buttons.excludedPageNext)
    w.buttons.excludedPageNext:click()
    assert(w.output==cached,"pagination reuses the detached export")
    for _,l in ipairs(w.lines) do assert(not l.text:find("invisible") and not l.text:find("secret")) end
    w.buttons.Crossing:click()
    assert(#w.report.selected==5 and calls==15)
    w.buttons.Apply:click()
    assert(#assert(Share.decode(clip)).doc.items==5 and not clip:find("secret"))
    version=2;clip="unchanged"
    w.buttons.Apply:click()
    assert(w.error and not w.areas and not w.area and #w.report.selected==0 and clip=="unchanged")
    w.buttons.Cancel:click()
    Map.ensure,Map.at,Map.revision=ensure,at,revision
end
-- Simulate a full-width Chinese font and max-length IDs without non-ASCII Lua.
do
    local Json=require("CML_Json")
    local wide=assert(Json.decode([["\u6765\u6e90"]]))
    local oldText,oldWidth=getText,tm.MeasureStringX
    getText=function(k) return string.rep(wide,9) end
    tm.MeasureStringX=function(_,font,str) return #require("CML_TextLayout").splitChars(str)*28 end
    local board=Model.new("largeFont")
    board.layers[1].name=string.rep("a",128)
    state.controller={doc=board}
    w=open({})
    w.buttons.Origins:click()
    for _,l in ipairs(w.lines) do assert(tm:MeasureStringX(UIFont.Small,l.text)<=w.inner) end
    assert(w.buttons["layer:default"].tooltip:find("<LINE>",1,true))
    w.buttons.Cancel:click()
    getText,tm.MeasureStringX=oldText,oldWidth
end
-- The selected-only entry enables the selected layers but never widens a
-- region, bypasses edge approval or drops the filter when selection is lost.
do
    local board=Model.new("group_preview")
    local picked={p1=true,p2=true,p3=true}
    for i=1,4 do
        assert(Model.add(board,{id="p"..i,kind="text",text="label",x=i==3 and 16 or i,y=1,groupId=i<4 and "family" or nil}))
    end
    state.controller={doc=board,selectionSet=function() return picked end}
    state.session={receipts={}}
    w=open({region=opts.region})
    assert(w.buttons.ExportSelected and #w.output.items==0)
    w.buttons.ExportSelected:click()
    assert(w.selectedOnly and #w.output.items==2 and w.report.groups[1].selected==2)
    w.buttons["group:family"]:click();assert(#w.output.items==3 and w.report.groups[1].completed)
    w.buttons.Apply:click();local saved=clip
    local sent=assert(Share.decode(clip));assert(#sent.groups==1 and #sent.doc.items==3)
    w.buttons["group:family"]:click();assert(#w.output.items==2 and not w.report.source.groups)
    w.buttons.ImportSelection:click();assert(w.report.groupsSkipped==1 and w.report.groupsCreated==0)
    w.buttons.ReturnExport:click();assert(w.selectedOnly and #w.output.items==2)
    picked={};w.buttons.Apply:click();assert(w.error and w.selectedOnly and clip==saved and not w.buttons.ExportSelected)
    w.buttons["layer:default"]:click();w.buttons.Apply:click()
    assert(w.error and clip==saved and #w.output.items==0)
    w.buttons.Cancel:click()
    local calls=state.writes
    w=open({import=true});assert(w.report.groupsCreated==1)
    board.items[1].locked=true;w.buttons.Apply:click()
    assert(w.error and state.writes==calls and UI.isOpen(ui));w.buttons.Cancel:click()
    board.items[1].locked=nil
    picked={p1=true,p2=true}
    w=open({region=opts.region,selectedOnly=true})
    assert(w.selectedOnly and #w.output.items==2 and not w.buttons["group:family"] and w.report.groups[1].reasons.item)
    w.buttons.Cancel:click()
end
Clipboard=nil w=open({import=true}) assert(w.error and not w.report)
w.buttons.Cancel:click() assert(not UI.isOpen(ui))
-- Cold open and repeated filtering with a full board of import mappings.
do
    local Json=require("CML_Json")
    local doc=Model.new("receiver")
    doc.revision=5000
    local rec={boardId="sender",revision=5000,destination="receiver",localRevision=5000,layers={default="default"},items={}}
    for i=1,5000 do
        local id="n"..i
        local v={id=id,kind="note",x=i,y=0,layerId="default",text="test",revision=i,generation=i}
        doc.items[i]=v
        rec.items[id]={localId=id,revision=i,generation=i,order=i,baseline=Json.encode(v)}
    end
    state.controller.doc=doc
    state.session={receipts={sender=rec}}
    ui.width,ui.height,fh=800,600,28
    local decode,calls=Json.decode,0
    Json.decode=function(...) calls=calls+1;return decode(...) end
    local w=open({})
    assert(calls==0 and not w.sourceIndex)
    w.buttons.Origins:click()
    assert(calls==5000 and #w.sourceIndex.groups==1)
    w.buttons["origin:board:sender"]:click()
    w.buttons["layer:default"]:click()
    assert(#w.report.selected==5000)
    w.buttons["layer:default"]:click()
    w.buttons.Origins:click()
    w.buttons["origin:all"]:click()
    assert(calls==5000 and state.writes==2)
    Json.decode=decode
    w.buttons.Cancel:click()
end
print("P4 SHARE UI PASS")
