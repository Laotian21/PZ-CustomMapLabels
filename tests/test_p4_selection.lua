if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
function isClient() return false end
local now=1000
function getTimestampMs() return now end
function getText(k) return k end
local function noop() end
local W={}
function W:derive() local c=setmetatable({},{__index=self}) c.__index=c return c end
function W:new(x,y,w,h) return setmetatable({x=x,y=y,width=w,height=h,visible=true,children={}},self) end
function W:initialise() self:createChildren() end
function W:addChild(child) self.children[child]=true end
function W:removeChild(child) self.children[child]=nil end
function W:setVisible(v) self.visible=v end
function W:isVisible() return self.visible end
function W:setTitle(v) self.title=v end
function W:setEnable(v) self.enabled=v end
function W:titleBarHeight() return 24 end
W.createChildren=noop W.addToUIManager=noop W.removeFromUIManager=noop W.unfocus=noop
ISPanel=W:derive() ISButton=W:derive() ISCollapsableWindow=W:derive() ISTextEntryBox=W:derive()
function ISButton:new(x,y,w,h,title,target,onclick)
    local b=W.new(self,x,y,w,h) b.title=title b.click=function() return onclick(target,b) end return b
end
function ISTextEntryBox:new(text,x,y,w,h) local b=W.new(self,x,y,w,h) b.text=text return b end
function ISTextEntryBox:getInternalText() return self.text end
function ISTextEntryBox:setText(v) self.text=v end
local S=require("CML_SelectionTool")
local E=require("CML_PackExporter")
local Engine=require("CML_Engine")
local Json=require("CML_Json")
local Export=require("CML_CanvasExport")
local Model=require("CML_CanvasModel")
local Share=require("CML_CanvasShare")
local CML=CustomMapLabels
local ui=ISPanel:new(0,0,800,600)
local api={getSymbolCount=function() return 0 end}
Engine._resolveMapSymbolsAPI=function() return api end
require("CML_PackManager").getPacks=function() return {} end
local busy,opts,outline,fail=false
CML.isCanvasEditing=function() return busy end
CML.openCanvasShare=function(map,o)
    assert(map==ui and not S.isExportModalOpen(map))
    if fail then return false,"UI_CML_CanvasShareUI_Unavailable" end
    opts=o return true
end
CML.copySelectionToCanvas=function(map,r)
    assert(not S.isActive(map)) outline=r return not fail
end
local region={ops={E.makeRectOp("add",1,1,10,10),E.makePolyOp("add",{{x=12,y=1},{x=15,y=5},{x=12,y=5}})}}
busy=true
assert(not S.start(ui) and not S.openFullMapExportModal(ui) and not S.startWithRegion(ui,region))
busy=false
assert(not S.startWithRegion(ui,{ops={E.makeRectOp("sub",1,1,3,3)}}))
assert(not S.startWithRegion(ui,{ops={E.makeRectOp("add",1,1,1,3)}}))
assert(S.startWithRegion(ui,region))
local s=ui._cmlSelectionSession
region.ops[1].rect.x1=-10 region.ops[2].points[1].x=-10
assert(s.ops[1].rect.x1==1 and s.ops[2].points[1].x==12)
s.ops[3]=E.makeRectOp("sub",5,5,7,7)
local modal=assert(S.openExportModal(ui))
assert(modal.canvasBtn and modal.combinedBtn.enabled and not modal.saveLocalBtn.enabled and modal.scan.exportedCount==0)
assert(modal:onShareCombined() and opts.sources.mixed.initialGuide and not opts.packJson)
assert(not S.openExportModal(ui) and not S.undo(ui) and not S.clear(ui))
opts.onClose()
s.ops[1].rect.x1=-20
assert(modal.canvasBtn:click() and not modal:isVisible() and S.isExportModalOpen(ui))
assert(not opts.packJson and opts.region.ops[1].rect.x1==1 and opts.region.ops[3].mode=="sub")
local doc=Model.new("test")
assert(Model.add(doc,{kind="text",id="a",x=2,y=2,text="inside"}))
assert(Model.add(doc,{kind="text",id="b",x=6,y=6,text="removed"}))
local board,report=Export.makeDocument(doc,opts.region)
assert(#board.items==1 and #report.excluded==1)
assert(not S.openExportModal(ui) and S.onKeyRelease(ui,1) and not modal:isVisible())
assert(not S.clear(ui) and not S.setMode(ui,"pen") and #s.ops==3)
opts.region.ops[1].rect.x1=-30 opts.onClose()
assert(S.onKeyRelease(ui,1) and modal:isVisible() and modal.frozenOps[1].rect.x1==1)
fail=true assert(not modal:onShareCanvas() and modal:isVisible()) fail=false
local sym={text="native"}
local function constant(v) return function() return v end end
for k,v in pairs({isUserDefined=true,isText=true,isTexture=false,isShared=false,getWorldX=2,getWorldY=2,
    getLayerID="text-note",getScale=1,getRotation=0,getAnchorX=0.5,getAnchorY=0.5,getMinZoom=0,getMaxZoom=24,
    getRed=1,getGreen=1,getBlue=1,getAlpha=1,isMatchPerspective=false,isApplyZoom=true}) do sym[k]=constant(v) end
sym.getUntranslatedText=noop
function sym:getTranslatedText() return self.text end
api.getSymbolCount=constant(1)
api.getSymbolByIndex=constant(sym)
modal.playerScan=E.scanSymbols(api,modal.frozenOps,{skipFingerprint=true})
modal:recomputeEffectiveExport()
assert(modal.scan.exportedCount==1)
modal.scan.truncated=true assert(not modal:onShareCombined() and modal:isVisible())
modal.scan.truncated=false
modal:writeBoxText(modal.packIdBox,"example") modal:writeBoxText(modal.regionIdBox,"area")
assert(modal:onShareCombined(),modal.statusMsg)
assert(opts.includePack and Json.decode(opts.packJson).schemaVersion==1 and opts.region.ops[1].rect.x1==1)
assert(Share.encode(board,report.source,opts.packJson))
local mixed=require("CML_MixedExport")
local w={map=ui,doc=doc,output=board,report=report,native=true,opts=opts,full=false}
local frozen=assert(mixed.preview(opts.sources.mixed,w,"guide",false))
assert(frozen.symbolCount==1 and frozen.artCount==1 and not frozen.raw:find("removed",1,true))
assert(mixed.confirm(opts.sources.mixed,w,frozen)==frozen.raw)
local function valid() return opts.validatePack(opts.packJson,opts.region) end
assert(valid())
sym.text="changed" assert(not valid() and not mixed.confirm(opts.sources.mixed,w,frozen)) sym.text="native" assert(valid())
sym.getWorldX=constant(6) assert(not valid()) sym.getWorldX=constant(2)
api.getSymbolByIndex=noop assert(not valid()) api.getSymbolByIndex=constant(sym)
opts.region.ops[1].rect.x1=0 assert(not valid()) opts.region.ops[1].rect.x1=1
assert(not opts.validatePack("changed",opts.region))
opts.onClose() assert(not valid() and modal:isVisible())
local manager=require("CML_PackManager")
local current,original=true,manager.sourceIsCurrent
manager.sourceIsCurrent=function(entry) return current and entry.sourceId=="roads.json" and entry.rawSnapshot=="original" end
modal.existingPacks={{packId="roads",sourceId="roads.json",source="local",rawSnapshot="original",pack=Json.decode(opts.packJson)}}
modal.sourceMode="pack_only"
modal:recomputeEffectiveExport()
assert(modal:onShareCombined(),modal.statusMsg)
assert(valid()) current=false assert(not valid()) current=true
sym.text="unrelated" assert(valid())
opts.onClose()
-- Updating an existing pack keeps other regions on disk, but sharing must
-- never attach them or points outside the frozen selection.
local fixture=modal.existingPacks[1].pack
local firstRegion=fixture.regions[1]
firstRegion.symbols[1].text="inside pack"
firstRegion.symbols[1].x=4
firstRegion.symbols[2]={kind="text",id="outside",x=50,y=50,text="private"}
fixture.regions[2]={id="other",name="Other",scope={type="global"},symbols={{kind="text",id="other",x=3,y=2,text="other region"}}}
fixture.author="roads author"
modal:writeBoxText(modal.authorBox,fixture.author)
modal:writeBoxText(modal.packIdBox,"roads")
modal.existingPacks[2]={packId="roads_share"}
modal.targetMode="update"
modal:recomputeEffectiveExport()
sym.text="native"
assert(modal:onShareCombined(),modal.statusMsg)
local sources=opts.sources
assert(sources.pack and not sources.native and sources.nativeCount==1)
local nativeOnly=assert(sources.build(true,false))
local regionOnly=assert(sources.build(false,true))
local both=assert(sources.build(true,true))
assert(not sources.build(false,false) and opts.packJson==regionOnly)
for _,raw in ipairs({nativeOnly,regionOnly,both}) do
    assert(#Json.decode(raw).regions==1 and not raw:find("private") and not raw:find("other region"))
    assert(Json.decode(raw).packId=="roads_share_2")
end
assert(modal:readBoxText(modal.packIdBox)=="roads")
assert(not nativeOnly:find("roads author") and regionOnly:find("roads author") and both:find("roads author"))
assert(nativeOnly:find("native") and not nativeOnly:find("inside pack"))
assert(regionOnly:find("inside pack") and not regionOnly:find("native"))
assert(both:find("native") and both:find("inside pack"))
assert(opts.validatePack(both,opts.region,true,true))
current=false
assert(opts.validatePack(nativeOnly,opts.region,true,false) and not opts.validatePack(both,opts.region,true,true))
current=true sym.text="later"
assert(opts.validatePack(regionOnly,opts.region,false,true) and not opts.validatePack(both,opts.region,true,true))
assert(not opts.validatePack(nativeOnly,opts.region,false,true))
sym.text="native"
manager.sourceIsCurrent=original
opts.onClose() now=now+250 assert(S.onKeyRelease(ui,1) and not S.isExportModalOpen(ui) and S.isActive(ui))
assert(not s.toolbar.toolSlots.canvasOutline,"trim duplicate canvas outline button")
local savedOps=s.ops
S.stop(ui)
assert(CML.copySelectionToCanvas(ui,{ops=savedOps})==true and outline.ops[3].mode=="sub")
modal=assert(S.openFullMapExportModal(ui))
assert(modal:onShareCanvas() and not opts.region and not opts.packJson)
assert(not opts.sources.native and not opts.sources.pack and opts.sources.nativeCount==1)
local wholeNative=assert(opts.sources.build(true,false))
assert(opts.validatePack(wholeNative,nil,true,false))
sym.text="changed after preview"
assert(not opts.validatePack(wholeNative,nil,true,false))
sym.text="native"
opts.onClose()
-- Respect the v1 explicit opt-in and verify permissions again before copying.
local originalClient=isClient
isClient=constant(true)
-- Private notes have no network author. The MP modify check must still pass.
sym.isAuthorLocalPlayer=function() error("private author getter") end
sym.canClientModify=constant(true)
assert(modal:onToggleIncludeShared(false) and modal:checkNativeSource())
local writes=0
Clipboard={setClipboard=function() writes=writes+1 end}
modal:writeBoxText(modal.packIdBox,"private")
modal:writeBoxText(modal.regionIdBox,"area")
assert(modal:onCopyJson() and writes==1)
sym.canClientModify=constant(false)
local denied=E.scanSymbols(api,nil,{fullMap=true,includeShared=true})
assert(denied.complete and denied.exportedCount==0 and denied.skippedByReason.private_locked==1)
modal.pendingOverwrite={formSig=modal:computeFormSignature()}
assert(not modal:onSaveLocal() and not modal.pendingOverwrite and modal.statusMsg=="UI_CML_Area_Stale")
assert(not modal:onCopyJson() and writes==1)
for _,bad in ipairs({noop,constant(1),function() error("getter failed") end}) do
    sym.canClientModify=bad
    assert(not E.scanSymbols(api,nil,{fullMap=true}).complete)
end
sym.canClientModify=nil
assert(not E.scanSymbols(api,nil,{fullMap=true}).complete)
sym.canClientModify=constant(true)
isClient=nil
assert(not modal:checkNativeSource() and not E.scanSymbols(api,nil,{fullMap=true}).complete)
isClient=function() error("mode failed") end
assert(not modal:checkNativeSource() and not E.scanSymbols(api,nil,{fullMap=true}).complete)
isClient=constant(false)
assert(not modal:checkNativeSource())
isClient=constant(true)
sym.isShared=constant(true)
sym.isAuthorLocalPlayer=constant(true)
sym.canClientModify=constant(true)
modal:onToggleIncludeShared(false)
assert(modal:onShareCanvas() and opts.sources.nativeCount==0 and opts.sources.sharedExcluded==1)
assert(not opts.sources.includeShared and not opts.sources.build(true,false))
opts.onClose()
modal:onToggleIncludeShared(true)
assert(modal:onShareCanvas() and opts.sources.nativeCount==1 and opts.sources.includeShared)
local shared=assert(opts.sources.build(true,false))
assert(opts.validatePack(shared,nil,true,false))
sym.canClientModify=constant(false)
assert(not modal:onCopyJson() and writes==1)
assert(not opts.validatePack(shared,nil,true,false))
sym.canClientModify=constant(true)
sym.isAuthorLocalPlayer=constant(false)
assert(not opts.validatePack(shared,nil,true,false))
sym.isAuthorLocalPlayer=noop
assert(not opts.validatePack(shared,nil,true,false))
opts.onClose()
modal:onToggleIncludeShared(true)
assert(modal:onShareCanvas() and opts.sources.nativeCount==0 and not opts.sources.build(true,false))
opts.onClose()
sym.isShared=constant(false)
isClient=originalClient
modal:close()
api=nil
assert(S.openFullMapExportModal(ui) and not opts.region and S.isExportModalOpen(ui))
assert(not S.start(ui) and S.onKeyRelease(ui,1)) opts.onClose()
assert(S.start(ui) and S.openExportModal(ui) and opts.region.ops[3].mode=="sub")
S.closeForWorldMap(ui) opts.onClose() assert(not S.isActive(ui) and not S.isExportModalOpen(ui))
print("P4 SELECTION PASS")
