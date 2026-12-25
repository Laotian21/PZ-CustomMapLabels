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
function ISPanel:isVisible() return self.visible~=false end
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
    return {x=x,y=y,width=w,height=h,title=title,initialise=noop,setEnable=function(self,v) self.enabled=v end,setTitle=function(self,v) self.title=v end,
        setX=ISPanel.setX,setY=ISPanel.setY,setWidth=ISPanel.setWidth,click=function(self) fn(target,self) end}
end
local UI=require("CML_CanvasShareUI")
local Model=require("CML_CanvasModel")
local Share=require("CML_CanvasShare")
function isClient() return false end
local Mixed=require("CML_MixedExport")
local Preview=require("CML_ExportPreview")
local Review=require("CML_ExportReview")
local Json=require("CML_Json")
local Manager=require("CML_PackManager")
local Store=require("CML_CanvasStore")
local Storage=require("CML_Storage")
local Exporter=require("CML_PackExporter")
local Export=require("CML_CanvasExport")
local Engine=require("CML_Engine")
local Guide=require("CML_Guide")
local Links=require("CML_NoteLinks")
local Bridge=require("CML_NoteBridge")
local files,aux,states={},{},nil
Storage.setBackend({listPacks=function() local a={} for k in pairs(files) do a[#a+1]=k end return a end,
    readPack=function(f) return files[f] end,writePack=function(f,s) files[f]=s;return true end,
    deletePack=function(f) files[f]=nil;return true end,readHistory=function(k) return aux[k] end,
    writeHistory=function(k,v) aux[k]=v;return true end,readStates=function() return states end,
    writeStates=function(v) states=v;return true end,readEditingLock=function() return nil end})
Manager.reset();assert(Manager.reload())
local ui=ISPanel:new(0,0,800,600)
local function fixed(v) return function() return v end end
local function note(text,x,y)
    local sym={text=text}
    for k,v in pairs({isUserDefined=true,isText=true,isTexture=false,isShared=false,getWorldX=x,getWorldY=y,
        getLayerID="text-note",getScale=1,getRotation=0,getAnchorX=.5,getAnchorY=.5,getMinZoom=0,getMaxZoom=24,
        getRed=.2,getGreen=.2,getBlue=.2,getAlpha=1,isMatchPerspective=false,isApplyZoom=true}) do sym[k]=fixed(v) end
    sym.getUntranslatedText=noop
    function sym:getTranslatedText() return self.text end
    return sym
end
local native=note("Old pharmacy",2.125,2.125)
local marks={native,note("2F storage",2.125,2.125),note("Away",150,149)}
local api={getSymbolCount=function() return #marks end,getSymbolByIndex=function(_,i) return marks[i+1] end,
    getWorldScale=fixed(1),getDefaultTextLayerID=fixed("text-note"),getTextLayoutHeight=fixed(16),getDisplayScale=fixed(1)}
ui.mapAPI=api;Engine._resolveMapSymbolsAPI=function() return api end
local doc=Model.new("author")
assert(Model.add(doc,{kind="text",text="1F pharmacy",x=3,y=4,style={fontSize=16,shadow={strength=.3,color="#102030"}}}))
assert(Model.add(doc,{kind="text",text="Copy",x=3,y=4,style={rotation=17,matchPerspective=true}}))
assert(Model.add(doc,{kind="arrow",points={{x=1,y=1},{x=7,y=8}}}))
assert(Model.add(doc,{kind="text",text="Outside",x=60,y=80}))
local session={doc=doc,receipts={}}
local state={controller={doc=doc},session=session,ui=ui}
ui._cmlCanvasRuntime=state
Store.isCurrent=function(v) return v==session end
local source=assert(Bridge.readNative(api,native))
local draft=doc.items[1]
assert(Links.bind(state,draft,source))
local ref=Links.reference(ui,draft.id);ref.cohort=assert(Bridge.cohort(ui,source))
local ops={Exporter.makeRectOp("add",0,0,10,10)}
local current=true
local function scan() return Exporter.scanSymbols(api,ops,{skipFingerprint=true}) end
local ctx={valid=function() return current end,scan=scan,ops=ops,meta=function() return {packId="mall",regionId="west",scopeType="global"} end}
local function preview(pick,n)
    local board,report=assert(Export.makeDocument(doc,{ops=ops},{itemIds=pick}))
    return {map=ui,doc=doc,output=board,report=report,native=n,regionPack=false}
end
local w=preview(nil,true)
local frozen=assert(Mixed.preview(ctx,w,"guide",false))
assert(frozen.merged==1 and frozen.artCount==3 and frozen.symbolCount==1 and frozen.skipped==0)
assert(frozen.raw:find("1F pharmacy") and frozen.raw:find("2F storage") and frozen.raw:find("Copy"))
for _,key in ipairs({"Outside","Away","Old pharmacy","nativeRefs","private","stamp","cohort","wrapper"}) do assert(not frozen.raw:find(key,1,true),key) end
assert(Mixed.confirm(ctx,w,frozen)==frozen.raw)
local standard=assert(Mixed.preview(ctx,w,"standard",false))
assert(standard.symbolCount==2 and standard.merged==0 and standard.skipped==3 and not standard.raw:find("1F pharmacy"))
assert(standard.raw:find("Old pharmacy") and not standard.raw:find("Copy"))
local simp=assert(Mixed.preview(ctx,w,"simplify",false))
assert(simp.merged==1 and simp.skipped==1 and #simp.differences==2 and simp.symbolCount==3)
assert(simp.differences[1].original.text==native.text and simp.differences[1].new.text==draft.text)
local metaBefore=ctx.meta
ctx.meta=function() local m=metaBefore();m.applyRecommendedMinZoom=true;m.recommendedMinZoom=13.5;return m end
local raised=assert(Mixed.preview(ctx,w,"simplify",false))
assert(raised.differences[1].new.minZoom==13.5 and raised.differences[2].new.minZoom==13.5)
local review=raised.differences[2]
assert(review.fromCanvas and not raised.differences[1].fromCanvas and review.original.minZoom==0)
assert(review.original.rotation==17 and review.original.matchPerspective and review.original.anchorX==0)
for _,field in ipairs({"rotation","matchPerspective","anchorX","anchorY","applyZoom","maxZoom","layerID"}) do
    assert(review.original[field]~=nil and review.original[field]==review.new[field],field)
end
for _,sym in ipairs(Json.decode(raised.raw).regions[1].symbols) do assert(sym.minZoom==13.5) end
ctx.meta=metaBefore
assert(simp.differences[2].original.text=="Copy" and Mixed.confirm(ctx,w,simp)==simp.raw)
local half=assert(Mixed.preview(ctx,preview({[doc.items[2].id]=true},true),"guide",false))
assert(half.nativeOnly==1 and half.merged==0 and half.raw:find("Old pharmacy") and not half.raw:find("1F pharmacy"))
local other=assert(Mixed.preview(ctx,preview({[draft.id]=true},false),"guide",false))
assert(other.artOnly==1 and other.symbolCount==0 and other.artCount==1 and Guide.decode(other.raw))
local onlyBoard=assert(Share.encode(w.output,w.report.source))
assert(not onlyBoard:find("Old pharmacy") and not onlyBoard:find("stamp"))
current=false;assert(not Mixed.confirm(ctx,w,frozen));current=true
native.text="Changed";assert(not Mixed.confirm(ctx,w,frozen));native.text="Old pharmacy"
marks[4]=note("Another",2.125,2.125)
local ambiguous=assert(Mixed.preview(ctx,w,"guide",false))
assert(ambiguous.merged==0 and ambiguous.unverified==1 and ambiguous.raw:find("Old pharmacy"))
marks[4]=nil;assert(Mixed.confirm(ctx,w,frozen)==frozen.raw)
local initial=assert(Mixed.preview(ctx,w,"guide",true));assert(not initial.overwrite and not files["mall.json"])
assert(Mixed.confirm(ctx,w,initial));assert(Storage.readPack("mall.json")==initial.raw)
assert(not Mixed.confirm(ctx,w,initial))
local existing=Manager.getPacks()[1];existing.rawSnapshot=existing.rawText
local region=existing.pack.regions[1]
local meta={packId="mall",regionId="west",scopeType="global",basePack=existing.pack,targetRegionId="west"}
local kept=assert(Mixed.standard(scan().items,meta,existing));assert(#Guide.decode(kept).doc.items==3)
meta.packId="other";assert(not Mixed.standard(scan().items,meta,existing));meta.packId="mall"
local details={entry=existing,region=region,update=true,valid=ctx.valid,scan=scan,ops=ops,shareId="subset",
    meta=function() return {packId="mall",regionId="west",scopeType="global",basePack=existing.pack,targetRegionId="west"} end}
local part=preview({[draft.id]=true},false);part.regionPack=true
local update=assert(Mixed.preview(details,part,"guide",true))
assert(update.update and update.totalArt==3 and update.overwrite and update.previousArt==3)
local share=assert(Mixed.preview(details,part,"guide",false))
assert(not share.update and share.packId=="subset" and not share.raw:find("Copy"))
-- Re-check active pack ownership even if a cached overlay still exists.
-- The simplified comparison must show the old pack text, not a second copy.
local MapText=require("CML_MapText")
local Sources=require("CML_MapSources")
local oldGet,oldCandidate,oldLock=MapText.get,Sources.candidate,Manager.getEditingLockStrict
local symbol=region.symbols[1]
local copy=doc.items[2]
assert(Links.bind(state,copy,{kind="pack",key=symbol.uid,stamp="pack-source"}))
local row={kind="pack",key=symbol.uid,raw=symbol,replaced=copy}
local lease={verified=true,api=api,links=Links.revision(ui),items={row},live={[copy.id]=true}}
MapText.get=function() return lease end
Sources.candidate=function(m,v,st) assert(m==ui and v==row and st==lease);return copy end
local packPair=preview({[copy.id]=true},false);packPair.regionPack=true
local bundled=assert(Mixed.preview(details,packPair,"guide",false))
assert(bundled.symbolCount==0 and bundled.merged==1 and bundled.artCount==1 and not bundled.raw:find("2F storage",1,true))
local plain=assert(Mixed.preview(details,packPair,"standard",false))
assert(plain.merged==0 and plain.symbolCount==1 and plain.raw:find("2F storage",1,true) and not plain.raw:find("Copy",1,true))
local converted=assert(Mixed.preview(details,packPair,"simplify",false))
assert(converted.symbolCount==1 and converted.merged==1 and converted.differences[1].original.text=="2F storage")
assert(converted.raw:find("Copy",1,true) and not converted.raw:find("2F storage",1,true))
Sources.candidate=noop
assert(not Mixed.confirm(details,packPair,bundled) and not Mixed.confirm(details,packPair,converted))
local unverified=assert(Mixed.preview(details,packPair,"guide",false))
assert(unverified.merged==0 and unverified.unverified==1 and unverified.symbolCount==1)
assert(Links.unlink(state,copy))
MapText.get,Sources.candidate=oldGet,oldCandidate
Manager.getEditingLockStrict=function() return {targetPackId="mall"},nil,"ok" end
local locked,why=Mixed.preview(ctx,w,"guide",true)
assert(not locked and why=="UI_CML_ToolsLocked" and Mixed.preview(ctx,w,"guide",false))
Manager.getEditingLockStrict=function() return nil,"error","io_error" end
locked,why=Mixed.preview(ctx,w,"guide",true)
assert(not locked and why=="UI_CML_Mix_LockUnknown")
Manager.getEditingLockStrict=oldLock
local clip="unchanged"
Clipboard={getClipboard=function() return clip end,setClipboard=function(s) clip=s end}
local function open()
    local ok,win=UI.open(ui,state,{region={ops=ops},sources={nativeCount=2,native=true,mixed=ctx},includePack=true,packJson=standard.raw})
    assert(ok and win.frozenMix,win and win.status)
    win.buttons["layer:default"]:click();assert(win.frozenMix and win.frozenMix.merged==1,win.status)
    return win
end
local win=open();win.buttons.Apply:click();assert(clip==frozen.raw,win.status)
win.buttons["mode:simplify"]:click();assert(win.frozenMix and win.frozenMix.mode=="simplify",win.status)
win.buttons.Apply:click();assert(Review.isOpen(win));win.buttons.Cancel:click();assert(UI.isOpen(ui))
assert(not win.body:isVisible(),"review must hide the scrolling form")
local ownerDraws=0;win.drawText=function() ownerDraws=ownerDraws+1 end
win:render();assert(ownerDraws==0,"share footer painted over the review")
assert(UI.key(ui,1,false) and not Review.isOpen(win) and UI.isOpen(ui) and clip==frozen.raw)
win:render();assert(ownerDraws>0 and win.body:isVisible(),"share form and footer did not return")
win.buttons.Apply:click();win._cmlExportReviewState.panel.confirm:click();assert(clip==simp.raw and native.text=="Old pharmacy")
win.buttons["mode:board"]:click();win.buttons.Apply:click();assert(clip==onlyBoard and not win.previewPackJson)
UI.close(ui);win=open();win.buttons.saveMix:click();assert(win.frozenMix.overwrite and win.saveMix)
local saves=0;ctx.saved=function() saves=saves+1 end
win.buttons.Apply:click();assert(win.confirmMix and saves==0)
win.buttons["source:native"]:click();assert(not win.confirmMix and saves==0)
win.buttons.Apply:click();assert(win.confirmMix);current=false;win.buttons.Apply:click();assert(win.error and not win.confirmMix and saves==0)
current=true;win.buttons.Apply:click();win.buttons.Apply:click();assert(saves==1 and not UI.isOpen(ui))
assert(Guide.decode(Storage.readPack("mall.json")) and native.text=="Old pharmacy")
-- Exercise the automatic area-export UI, not just Sources.mode. Every click
-- must invalidate the previous output, including when the last chip is off.
local sources=require("CML_ExportSources")
local choices=sources.get({})
choices.counts.native=2
local provider={nativeCount=2,native=true,choices=choices,mixed=ctx}
local opened,review=UI.open(ui,state,{region={ops=ops},sources=provider})
assert(opened and review.exportMode=="guide" and choices.counts.canvas==3)
assert(review.frozenMix and review.frozenMix.raw==frozen.raw and not review.buttons.Scope)
local function toggle(k) review.buttons["source:"..k]:click() end
toggle("canvas")
assert(not choices.canvas and review.exportMode=="standard" and #review.output.items==0)
assert(not review.frozenMix.raw:find("1F pharmacy") and review.frozenMix.raw:find("Old pharmacy"))
local previous=clip
toggle("native")
assert(not review.frozenMix and review.exportMode=="empty" and not review.buttons.Apply.enabled)
review.buttons.Apply:click();assert(clip==previous)
toggle("canvas")
assert(review.exportMode=="board" and not review.native and not review.regionPack and not review.frozenMix)
review.buttons.Apply:click();assert(clip==onlyBoard)
review.buttons["mode:simplify"]:click()
assert(review.frozenMix and review.exportMode=="simplify" and #review.frozenMix.skippedItems==1)
review.buttons.Apply:click()
local loss=review._cmlExportReviewState
assert(Review.isOpen(review) and #loss.entries==3 and loss.entries[3].omitted)
assert(Review.step(review,-1) and loss.index==3 and loss.entries[3].kind=="arrow")
assert(UI.key(ui,1,false) and not Review.isOpen(review))
review.buttons["mode:simplify"]:click()
assert(review.exportMode=="board" and not review.frozenMix)
choices.native=true
clip="stale"
review.buttons.Apply:click()
assert(clip=="stale" and review.exportMode=="guide")
UI.close(ui)
choices.counts.native=0;provider.nativeCount=0
opened,review=UI.open(ui,state,{region={ops=ops},sources=provider})
assert(opened and choices.native and review.exportMode=="board" and review.buttons.Apply.enabled)
review.buttons.Apply:click();assert(clip==onlyBoard and not clip:find("Old pharmacy"))
review.buttons["layer:default"]:click()
assert(review.exportMode=="empty" and not review.buttons.Apply.enabled)
review.buttons["layer:default"]:click();assert(review.exportMode=="board")
UI.close(ui)
print("Mixed export UI, selected sides, explicit review, native identity, guide persistence and frozen writes passed")
