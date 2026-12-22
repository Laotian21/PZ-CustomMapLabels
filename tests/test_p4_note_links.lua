if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local files,world={},"home"
function isClient() return false end
function getCurrentSaveName() return "Sandbox/"..world end
function getTimestampMs() return 1700000000000 end
function getModStorage()
    return {exists=function(_,path) return files[path]~=nil end,
        reader=function(_,path) local raw=files[path];return {readLine=function() local v=raw;raw=nil;return v end,close=function() end} end,
        writer=function(_,path) return {write=function(_,raw) files[path]=raw end,close=function() end} end}
end
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local Store=require("CML_CanvasStore")
local Bridge=require("CML_NoteBridge")
local Links=require("CML_NoteLinks")
local Pack=require("CML_PackManager")
local Json=require("CML_Json")
local ui={mapAPI={getZoomF=function() return 11 end}}
local function open()
    local s=assert(Store.openCurrent());local c=assert(Controller.new(s.doc));c.noteSession=s
    local state={session=s,controller=c,ui=ui,changed=function(self) self.dirty=true end,validateContext=function(self) return Store.isCurrent(self.session) end}
    ui._cmlCanvasRuntime=state
    return state,c,s
end
local state,c,s=open()
local rows={{kind="guide",key="pack/region/shape",stamp="private author revision",x1=10,x2=15,y1=20,y2=25,
    item={kind="arrow",id="author",layerId="sender",groupId="authorGroup",locked=true,points={{x=4,y=5},{x=9,y=12}}}}}
local real=require
function require(k)
    if k=="CML_MapSources" then return {collect=function() return rows end} end
    return real(k)
end
local lock="missing"
Pack.getEditingLockStatus=function() return lock end
assert(not Bridge.hits(ui,123,456))
local hit=assert(Bridge.hits(ui,11,21))[1]
assert(Bridge.take(state,hit,"copy"));assert(c:selected().id~="author" and not c:selected().locked and not c:selected().groupId)
assert(not Links.get(ui,c.selectedId) and c:selected().layerId=="default")
assert(Bridge.take(state,hit,"replace"))
local id=c.selectedId
local function active() return Links.replacement(ui,"guide",hit.key,hit.stamp) end
assert(active().id==id and Links.revision(ui)==Links.revision(ui))
assert(not Bridge.take(state,hit,"replace") and #c.doc.items==2)
assert(c:undoOnce() and not active() and #c.doc.items==1)
assert(c:redoOnce() and active().id==id)
assert(c:updateSelected({style={visible=false}}) and not active());assert(c:undoOnce() and active())
assert(c:updateLayer("default",{visible=false}) and not active());assert(c:undoOnce() and active())
assert(c:deleteSelected() and not active());assert(c:undoOnce() and active())
assert(c:duplicate(2,3) and not Links.get(ui,c.selectedId));assert(c:undoOnce() and active())
assert(Bridge.unlink(state) and not active());assert(c:undoOnce() and active())
assert(not Links.replacement(ui,"guide",hit.key,"new stamp"))
local raw=assert(Model.encode(c.doc));assert(not raw:find("private author",1,true))
assert(Store.saveCurrent(s));Store.releaseCurrent(s);Store.clearReopenCache()
state,c,s=open();assert(active().id==id and s.version==4 and s.doc.version==1)
assert(c:setSelection({id},id));assert(Bridge.unlink(state));assert(Store.saveCurrent(s));Store.releaseCurrent(s)
state,c,s=open();assert(not active())
lock="io_error";assert(not Bridge.hits(ui,11,21));lock="missing"
rows[2]=Model.clone(hit);assert(not Bridge.take(state,hit,"replace"));rows[2]=nil
world="other";assert(not Bridge.take(state,hit,"copy"));state,c,s=open();assert(#c.doc.items==0 and not active())
assert(require("CML_NoteBridgeUI").open)
print("P4 local associations, history, generations, scope and privacy passed")
