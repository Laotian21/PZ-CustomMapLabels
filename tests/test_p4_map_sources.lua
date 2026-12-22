-- Integration with the Packs source provider and managed guide layers.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Medium="Medium",Small="Small",SdfBold="SDF"}
local M=require("CML_MapText")
local Theme=require("CML_Theme")
local Store=require("CML_ThemeStore")
local layer={}
function layer:getFillStops() return 1 end
function layer:getFillZoom() return 0 end
function layer:getFillRed() return 51 end
function layer:getFillGreen() return 98 end
function layer:getFillBlue() return 127 end
function layer:getFillAlpha() return 255 end
local api={Symbols=true,PlaceNames=true,list={},n=0}
function api:getSymbolsAPIv2() return self end
function api:getBoolean(k) return self[k] end
function api:getSymbolCount() self.n=self.n+1;return #self.list end
function api:getSymbolByIndex(i) return self.list[i+1] end
function api:getZoomF() return 14 end
function api:getWorldScale() return 1 end
function api:worldToUIX(x,y) return x end
function api:worldToUIY(x,y) return y end
function api:getStyleAPI() return self end
function api:getLayerByName(id) if id=="text-note" then return layer end end
function api:getTextLayoutWidth(t,l) return 30 end
function api:getTextLayoutHeight(t,l) return 8 end
function api:getDisplayScale(l,s,z) return 1 end
local ui={mapAPI=api,javaObject={DrawTextSdfRotated=function() end},width=640,height=360,symbolsUI={},prerender=function() end,drawTextZoomed=function() end}
local function m(text,user,shared)
    local v={name=text,user=user,shared=shared,visible=true,writes=0}
    function v:getWorldX() return 140 end
    function v:getWorldY() return 180 end
    function v:isText() return true end
    function v:isTexture() return false end
    function v:getUntranslatedText() return self.key end
    function v:getTranslatedText() return self.name end
    function v:getDisplayX() return 135 end
    function v:getDisplayY() return 174 end
    function v:getDisplayWidth() return 30 end
    function v:getDisplayHeight() return 8 end
    function v:hasCustomColor() return self.user end
    function v:isUserDefined() return self.user end
    function v:isShared() return self.shared end
    function v:getScale() return 1 end
    function v:getAnchorX() return .25 end
    function v:getAnchorY() return .75 end
    function v:getRed() return .1 end
    function v:getGreen() return .3 end
    function v:getBlue() return .8 end
    function v:getAlpha() return .8 end
    function v:isMatchPerspective() return true end
    function v:isApplyZoom() return false end
    function v:getRotation() return 10 end
    function v:getLayerID() return "text-note" end
    function v:getMinZoom() return -1 end
    function v:getMaxZoom() return -1 end
    function v:isVisible() return self.visible end
    function v:setVisible(new)
        if new==true and self.fail then error("restore") end
        self.writes=self.writes+1;self.visible=new
    end
    api.list[#api.list+1]=v
    return v
end
function isClient() return false end
local Bridge=require("CML_NoteBridge")
local Links=require("CML_NoteLinks")
local Sources=require("CML_MapSources")
local Engine=require("CML_Engine")
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local Pack=require("CML_PackManager")
Pack.getEditingLockStatus=function() return "missing" end
ui.javaObject.getAPIv3=function() return api end
api.getDefaultTextLayerID=function() return "text-note" end
local one=m("Private",true,false)
local two=m("Shared",true,true)
local redacted=m("???",true,false)
function redacted:getWorldX() return 500 end
local foreign=m("External",false,false)
local label=m("Catalog",false,false)
function label:getDisplayX() return 30 end
local real=Engine.verifyMapSource
Engine.verifyMapSource=function(_,s,kind,key) return s==label and kind=="label" and key=="catalog/safe" and s.name=="Catalog" end
local function capture(s)
    return {x=140,y=180,rotation=10,anchorX=.25,anchorY=.75,layerID="text-note",scale=1,r=.1,g=.3,b=.8,a=.8,applyZoom=false,matchPerspective=true,minZoom=-1,maxZoom=-1}
end
local doc=assert(Model.new("private"))
local controller=assert(Controller.new(doc))
local session={doc=doc}
controller.noteSession=session
local state={session=session,controller=controller,ui=ui,changed=function() end,validateContext=function() return true end}
ui._cmlCanvasRuntime=state
M.setProvider(Sources)
local function sync()
    assert(M.release());local st=M.begin(ui,api,true,capture,function() end)
    for _,v in ipairs(api.list) do if v.user then M.add(st,"native",v) end end
    M.add(st,"label",label,"catalog/safe",label.name)
    M.finish(st,{},true);M.render(ui);Sources.beforeDraw(ui)
    assert(two.writes+foreign.writes+redacted.writes==0)
    return st
end
Theme.setPreferences({uiMode="modern",modernNotes=false,modernPackText=false})
local st=sync()
assert(not st.private and one.visible)
local rows=assert(Bridge.hits(ui,145,178));assert(#rows==1 and rows[1].sym==one)
local hit=rows[1];local style=hit.item.style
assert(style.fontSize==8 and style.fixedSize and style.anchorX==.25 and style.rotation==10 and style.matchPerspective)
assert(Bridge.take(state,hit,"replace"));local id=controller.selectedId
st=sync();assert(st.live[id] and not one.visible and ui._cmlCanvasFilter(controller:selected()))
local calls=api.n
for i=1,20 do assert(not M.check(ui));Sources.beforeDraw(ui) end
assert(api.n==calls)
ui.symbolsUI.currentTool={};assert(M.check(ui));assert(M.pause(ui) and one.visible and not ui._cmlCanvasFilter(controller:selected()))
sync();assert(one.visible);ui.symbolsUI.currentTool=nil;sync();assert(not one.visible)
assert(controller:updateLayer("default",{visible=false}));assert(M.check(ui));sync();assert(one.visible)
assert(controller:undoOnce());sync();assert(not one.visible)
local extra=m("neighbor",true,false);sync();assert(one.visible and Sources.inactive(ui).id==id)
table.remove(api.list);sync();assert(not one.visible)
session.nativeRefs,session.linkIndex=nil,nil
sync();assert(one.visible and Sources.inactive(ui).id==id)
assert(Bridge.take(state,assert(Bridge.hits(ui,145,178))[1],"relink",controller:selected()))
sync();assert(not one.visible)
local cat=assert(Bridge.hits(ui,40,177))[1];assert(cat.kind=="label" and cat.item.text=="Catalog")
assert(Bridge.take(state,cat,"replace"));st=sync();assert(not label.visible and not one.visible)
Theme.setPreferences({uiMode="classic"});sync();assert(one.visible and label.visible)
Theme.setPreferences({uiMode="modern"});sync();assert(not one.visible and not label.visible)
assert(M.release());label.name="reused";sync();assert(label.visible and not one.visible)
ui._cmlSourceFailure(Links.revision(ui).byId[id]);assert(one.visible);sync();assert(one.visible)
assert(Bridge.unlink(state));assert(controller:undoOnce());sync();assert(one.visible)
-- Managed layers are picked from their own painted cache. A stale revision
-- or disabled region must never activate a local override of a different item.
local Layer=require("CML_GuideLayer")
local Renderer=require("CML_CanvasRenderer")
local oldVisit=Pack.visitActiveGuideItems
local guideText="Guide"
Pack.visitActiveGuideItems=function(_,visit)
    visit({kind="text",id="p1",text=guideText,x=330,y=190,layerId="default",style={fontSize=12}},
        {id="default",visible=true},nil,"guide","west",{boardId="source",sourceId="s1",revision=1})
end
local function show(enabled)
    Layer.sync(ui,{},enabled)
    local st=sync()
    Layer.render(ui,st.guideFilter,st)
    return st
end
show(true)
local first=assert(Bridge.hits(ui,330,190))[1];assert(first.kind=="guide" and first.item.text==guideText)
assert(Bridge.take(state,first,"copy"));local copy=controller.selectedId
assert(not Links.get(ui,copy));assert(Bridge.take(state,first,"replace"));local linked=controller.selectedId
st=show(true);assert(st.live[linked] and st.guideFilter and not st.guideFilter(Layer.sources(ui)[1].item))
assert(not Bridge.hits(ui,330,190));assert(ui._cmlCanvasFilter(Links.revision(ui).byId[linked]))
st=show(false);assert(not st.live[linked] and not ui._cmlCanvasFilter(Links.revision(ui).byId[linked]))
guideText="Updated";st=show(true);assert(not st.live[linked] and not st.guideFilter)
assert(not Bridge.take(state,first,"copy"));assert(Bridge.hits(ui,330,190)[1].item.text==guideText)
guideText="Guide";assert(show(true).live[linked]);ui._cmlHidePackLayer=true;assert(not show(true).live[linked])
ui._cmlHidePackLayer=nil;Layer.reset();Pack.visitActiveGuideItems=oldVisit
M.reset();Sources.detach(ui);Engine.verifyMapSource=real
print("PASS picking, calibration, replacement leases, recovery and ownership")
