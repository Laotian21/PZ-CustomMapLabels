if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Manager=require("CML_PackManager")
local Session=require("CML_PackSession")
local Runtime=require("CML_CanvasRuntime")
local Storage=require("CML_Storage")
local Json=require("CML_Json")
local Guide=require("CML_Guide")
local Controller=require("CML_CanvasController")

local ui={}
Manager.reset()
assert(Manager.setSessionHiddenRegion(ui,"pack_a","region_1","tok1"))
local m=assert(Manager.getSessionHiddenRegion(ui))
assert(m.packId=="pack_a" and m.regionId=="region_1" and m.token=="tok1")
assert(not Manager.clearSessionHiddenRegion(ui,"wrong"))
assert(Manager.clearSessionHiddenRegion(ui,"tok1") and not Manager.getSessionHiddenRegion(ui))
assert(Session.get(nil)==nil)
print("P3.27b session mask contract PASS")

-- Memory-backed storage shim so commit/reimport exercises real schema and guide validation.
local files={}
local origList,origRead,origWrite=Storage.listPacks,Storage.readPack,Storage.writePack
local origReadStates,origWriteStates=Storage.readStates,Storage.writeStates
local origReadLock,origWriteLock=Storage.readEditingLock,Storage.writeEditingLock
local memStates,lockWrites=nil,0
Storage.listPacks=function()
    local names={};for k in pairs(files) do names[#names+1]=k end;table.sort(names);return names,nil
end
Storage.readPack=function(name)
    if files[name] then return files[name],nil end
    return nil,"missing"
end
Storage.writePack=function(name,content) files[name]=content;return true,nil end
Storage.readStates=function() return memStates,nil end
Storage.writeStates=function(v) memStates=v;return true,nil end
Storage.readEditingLock=function() return nil,nil end
Storage.writeEditingLock=function() lockWrites=lockWrites+1;return true,nil end

local function fakeToolbar(state)
    return {x=0,y=0,width=0,height=0,buttons={},standardOnly=state.standardOnly==true,
        contains=function() return false end,hitRects=function() return {} end,
        setVisible=function() end,closePanel=function() end,isVisible=function() return true end}
end

local origAttach=Runtime.attachPackSession
local function makeHeadlessAttach()
    return function(map,session)
        local c=assert(Controller.new(session.doc))
        local s=Runtime.attachPackSession
        -- Reuse the real Runtime state methods by stubbing only Toolbar.open / guardClose.
        local Toolbar=require("CML_CanvasToolbar")
        local origOpen,origClose=Toolbar.open,Toolbar.close
        Toolbar.open=function(u,st) u._cmlCanvasToolbar=fakeToolbar(st);return u._cmlCanvasToolbar end
        Toolbar.close=function(u) u._cmlCanvasToolbar=nil end
        local ok,state,why=pcall(origAttach,map,session)
        Toolbar.open,Toolbar.close=origOpen,origClose
        assert(ok and state,tostring(why or state))
        return state
    end
end
Runtime.attachPackSession=makeHeadlessAttach()

local function makeMap()
    return {width=1280,height=760,isVisible=function() return true end,removeChild=function() end,
        mapAPI={uiToWorldX=function(_,x) return x end,uiToWorldY=function(_,y) return y end,
            worldToUIX=function(_,x) return x end,worldToUIY=function(_,y) return y end,
            getZoomF=function() return 14 end}}
end

-- 1. Standard pack: click on map canvas does NOT close session, and unchanged symbols save cleanly without hasColor leak.
local stdPackId="p327_std_local"
local stdJson=assert(Json.encode({
    schemaVersion=1,packId=stdPackId,name={en="Std",cn="Std"},author="QA",version="1.0.0",
    defaultEnabled=true,requiredIconMods=Json.array({}),
    regions={{id="r1",name={en="R1",cn="R1"},defaultEnabled=true,scope={type="global",modIds=Json.array({})},
        symbols={
            {id="keep_me",kind="text",text="Untouched",x=101.25,y=202.75,r=.25,g=.5,b=.75,a=1,scale=1.1,rotation=15,anchorX=.5,anchorY=.5,applyZoom=true,minZoom=0,maxZoom=24,layerID="text-note"},
            {id="edit_me",kind="text",text="Before",x=150,y=250,r=1,g=1,b=1,a=1,scale=1,rotation=0,anchorX=.5,anchorY=.5,applyZoom=true,minZoom=0,maxZoom=24,layerID="text-note"},
        }},
        {id="r2",name={en="R2",cn="R2"},defaultEnabled=true,scope={type="global",modIds=Json.array({})},
        symbols={
            {id="other_reg",kind="text",text="Region Two",x=500,y=600,r=1,g=0,b=0,a=1,scale=1,rotation=0,anchorX=.5,anchorY=.5,applyZoom=true,minZoom=0,maxZoom=24,layerID="text-note"},
        }}}
}))
files[stdPackId..".json"]=stdJson
Manager.reset()
assert(Manager.reload())
local map=makeMap()
local sess=assert(Session.open(map,stdPackId,"r1",{expectedSource="file"}))
assert(sess.standardOnly==true and map._cmlCanvasToolbar.standardOnly==true)
-- Regression guard: clicking the map canvas in a pack session MUST keep the session open.
assert(Runtime.down(map,400,400,false)==true)
assert(Session.isEditing(map) and map._cmlPackSession==sess,"Runtime.down must not close pack session")
assert(not map._cmlCanvasRuntime:canRestore() and not map._cmlCanvasRuntime:reloadDisk())
-- Edit only the second item, leave the first untouched.
sess.doc.items[2].text="After"
sess.state:changed()
local diff=assert(Session.diff(map))
assert(diff.modified==1 and diff.added==0 and diff.deleted==0)
local ok,err,res=Session.commit(map)
assert(ok,tostring(err))
assert(not Session.isEditing(map) and not Manager.getSessionHiddenRegion(map))
assert(lockWrites==0 and Manager.getEditingLock()==nil,"pure-memory pack commit must never touch editing_lock.json")
local savedDto=assert(Json.decode(files[stdPackId..".json"]))
assert(savedDto.regions[1].symbols[1].id=="keep_me" and savedDto.regions[1].symbols[1].x==101.25 and savedDto.regions[1].symbols[1].hasColor==nil,"unchanged symbol must stay exact and clean")
assert(savedDto.regions[1].symbols[2].text=="After")
assert(#savedDto.regions[2].symbols==1 and savedDto.regions[2].symbols[1].id=="other_reg")
print("P3.27b standard save zero-drift & Runtime.down PASS")

-- 2. Standard-to-guide upgrade: unlocks toolbar.standardOnly, clears upgraded region's base symbols (no double-render), keeps other region's base symbols.
sess=assert(Session.open(map,stdPackId,"r1",{expectedSource="file"}))
assert(Session.upgrade(map)==true)
assert(sess.standardOnly==false and sess.upgraded==true and map._cmlCanvasToolbar.standardOnly==false,"upgrade must unlock icon catalog")
assert(Session.diff(map).upgraded==true)
ok,err,res=Session.commit(map)
assert(ok,tostring(err))
local upgradedGuide,gErr,upgradedPack=Guide.decode(files[stdPackId..".json"])
assert(upgradedGuide and upgradedPack,tostring(gErr))
assert(#upgradedPack.regionsById.r1.symbols==0,"upgraded region must clear base region.symbols to prevent double-render")
assert(#upgradedPack.regionsById.r2.symbols==1,"other untouched region must keep its base symbols")
assert(#upgradedGuide.doc.items==2 and upgradedGuide.regionByItem[upgradedGuide.doc.items[1].id]=="r1")
print("P3.27b standard-to-guide upgrade without double-render PASS")

-- 3. Guide pack in-place edit: adding a new item and deleting an old item must pass updated regionMap cleanly.
sess=assert(Session.open(map,stdPackId,"r1",{expectedSource="file"}))
assert(sess.standardOnly==false)
local deleteId=sess.doc.items[1].id
assert(sess.state.controller:setSelection({deleteId},deleteId) and sess.state.controller:deleteSelected())
assert(sess.state.controller:create({kind="line",points={{x=10,y=10},{x=80,y=90}}}))
sess.state:changed()
diff=assert(Session.diff(map))
assert(diff.added==1 and diff.deleted==1)
ok,err=Session.commit(map)
assert(ok,tostring(err))
local editedGuide,eErr=Guide.decode(files[stdPackId..".json"])
assert(editedGuide,tostring(eErr))
assert(#editedGuide.doc.items==2,"guide pack after +1/-1 must persist both items with valid regionByItem")
local hasLine=false
for _,it in ipairs(editedGuide.doc.items) do
    assert(editedGuide.regionByItem[it.id]=="r1","new and kept guide items must map to r1")
    if it.kind=="line" then hasLine=true end
end
assert(hasLine,"new line item must survive guide in-place commit")
print("P3.27b guide in-place add/delete regionMap PASS")

-- 4. API pack auto-derives <packId>_local and dirty close protects unsaved work.
local apiPackId="p327_session_api"
assert(Manager.registerPack({
    schemaVersion=1,packId=apiPackId,name="Session API",version="1.0.0",
    regions={{id="r1",name="R1",scope={type="vanilla",modIds={}},symbols={{
        id="s1",kind="text",text="Electrical",x=100,y=200,r=.1,g=.2,b=.3,a=1,
        scale=1,rotation=0,anchorX=.5,anchorY=.5,applyZoom=true
    }}}}
},"p327_test_mod"))
sess=assert(Session.open(map,apiPackId,"r1",{expectedSource="api"}))
assert(sess.standardOnly==true and sess.targetPackId==apiPackId.."_local")
sess.doc.items[1].x=105;sess.state:changed()
assert(Session.close(map)==false,"dirty close must remain in session")
assert(Manager.getSessionHiddenRegion(map)~=nil,"dirty close keeps mask")
assert(Session.discard(map,true))
assert(Manager.getSessionHiddenRegion(map)==nil,"forced close clears mask")
assert(lockWrites==0)

Runtime.attachPackSession=origAttach
Storage.listPacks,Storage.readPack,Storage.writePack=origList,origRead,origWrite
Storage.readStates,Storage.writeStates=origReadStates,origWriteStates
Storage.readEditingLock,Storage.writeEditingLock=origReadLock,origWriteLock
Manager.reset()
print("P3.27b ALL REAL-PATH PACK SESSION TESTS PASS")
