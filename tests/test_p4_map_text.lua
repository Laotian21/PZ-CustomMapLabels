-- Core only. Native and package text opt in separately. Never touch shared,
-- masked, unreadable, missing or recycled symbols, even during restoration.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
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
local a,b=m("A<br>B",true,false),m("Private shared",true,true)
local c,d=m("???",true,false),m("Pack",false,false)
local e,f,g=m("Was hidden",true,false),m("Unknown",true,nil),m("Translation",true,false)
e.visible=false;g.key="UI_KEY"
local function capture(s)
    return {x=s:getWorldX(),y=s:getWorldY(),rotation=10,anchorX=.25,anchorY=.75,
        layerID=s:getLayerID(),scale=1,r=.1,g=.3,b=.8,a=.8,applyZoom=false,matchPerspective=true,minZoom=-1,maxZoom=-1}
end
local function sync()
    assert(M.release());local t=M.begin(ui,api,true,capture,function() end)
    for _,v in ipairs(api.list) do if v~=d then M.add(t,"native",v) end end
    M.add(t,"pack",d,"pack/area/1",d.name)
    M.finish(t,{},true);M.render(ui)
    assert(b.writes+c.writes+e.writes+f.writes+g.writes==0)
    return t
end
local old=Store.defaults();assert(old.modernNotes==false and old.modernPackText==false and old.mapFont=="follow" and old.unifiedFont=="native")
Theme.setPreferences({uiMode="modern",bigLabelStyle="modern_halo",modernNotes=true,modernPackText=false,matchPerspective=false})
local t=sync()
assert(#t.notes==1 and d.visible and not a.visible)
assert(t.notes[1].h==8 and t.notes[1].matchPerspective and #t.notes[1].rows==1 and t.notes[1].rows[1].text==a.name)
assert(t.notes[1].angle==10 and t.notes[1].anchorX==.25 and t.notes[1].anchorY==.75)
assert(M.bounds(ui,a) and not M.bounds(ui,d))
local calls=api.n
for i=1,10 do assert(not M.check(ui));M.render(ui) end
assert(api.n==calls)
ui.symbolsUI.currentTool={};assert(M.check(ui) and M.pause(ui) and a.visible)
assert(#sync().notes==0 and a.visible and d.visible)
ui.symbolsUI.currentTool=nil;assert(M.check(ui))
Theme.setPreferences({modernNotes=false,modernPackText=true})
t=sync();assert(#t.notes==1 and a.visible and not d.visible and t.notes[1].inherit)
api.Symbols=false;assert(M.check(ui));assert(#sync().notes==0 and d.visible)
api.Symbols=true;Theme.setPreferences({modernNotes=true});assert(#sync().notes==2)
a.fail=true;assert(not M.release() and d.visible and not a.visible)
a.fail=nil;assert(M.release() and a.visible)
M.setProvider({start=function(u,st) st.blocked=true end});assert(#sync().notes==1 and a.visible)
M.setProvider(nil);assert(#sync().notes==2)
local n=a.writes;a.name="reused";M.reset();assert(a.writes==n and d.visible)
a.visible=true;Theme.setPreferences({uiMode="classic"});assert(#sync().notes==0 and a.visible)
Theme.setPreferences({uiMode="modern",modernNotes=true,modernPackText=false})
function isClient() return true end
function a:canClientModify() return false end
assert(#sync().notes==0 and a.visible)
function a:canClientModify() return true end
assert(#sync().notes==1 and not a.visible)
local tex={isReady=function() return true end,getWidth=function() return 2048 end,getHeight=function() return 2048 end}
function tex:split() return self end
function getTexture() return tex end
AngelCodeFont={new=function(path) return {isLoading=function() return false end,isSdf=function() return false end,
    getWidth=function() return 48 end,getLineHeight=function() return path:find("rice") and 39 or 38 end,
    drawString=function() end} end}
function ui.javaObject:DrawPolygon() end
assert(Theme.setPreferences({unifiedFont="slate",mapFont="ink",notesFont="follow",packFont="rice",modernPackText=true}))
t=sync()
assert(#t.notes==2 and t.font=="ink" and t.notes[1].fontId=="slate" and t.notes[2].fontId=="rice",
    table.concat({#t.notes,t.font,t.notesFont,t.packFont,tostring(t.notes[1] and t.notes[1].fontId),
        tostring(t.notes[1] and t.notes[1].fontIssue),tostring(t.notes[2] and t.notes[2].fontId),
        tostring(t.notes[2] and t.notes[2].fontIssue)},","))
assert(Theme.setPreferences({notesFont="native",packFont="follow"}) and M.check(ui))
t=sync()
assert(t.notes[1].fontId=="native" and t.notes[2].fontId=="slate")
assert(Theme.setPreferences({bigLabelStyle="vanilla_print"}) and M.check(ui))
assert(#sync().notes==0 and a.visible and d.visible)
assert(Theme.setPreferences({bigLabelStyle="modern_clean"}) and M.check(ui))
t=sync()
assert(#t.notes==2 and not a.visible and not d.visible and not t.notes[1].haloStyle and not t.notes[2].shadow)
table.remove(api.list,1);n=a.writes;M.reset();assert(n==a.writes)
local code=assert(Store.encodeTheme({basePreset="obsidian",mapFont="reed",modernNotes=true,modernPackText=false}))
local dto=assert(Store.decodeTheme(code));assert(dto.mapFont=="reed" and dto.modernNotes and not dto.modernPackText)
assert(not Store.encodeTheme({basePreset="obsidian",mapFont="fake"}))
print("PASS opt-in map text, native tools, owner changes, leases and font preferences")
