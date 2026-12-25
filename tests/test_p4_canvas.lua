-- P4 C-a1 object and independent persistence contract.
if package and package.path then package.path="src/CustomMapLabels_Packs/42/media/lua/client/?.lua;src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local Model=require("CML_CanvasModel")
local Store=require("CML_CanvasStore")
local files={}
local fault,writes=nil,0
local afterWrite,forbiddenA,forbiddenB,oldReads
oldReads=0
local old=getModStorage
getModStorage=function()
    return {
        exists=function(_,p) if fault=="inspect" then return nil end; return files[p]~=nil end,
        reader=function(_,p)
            if p==forbiddenA or p==forbiddenB then oldReads=oldReads+1 end
            if fault=="reader" then return nil end
            local raw=files[p]
            local used=false
            return {readLine=function() if used then return nil end used=true;return raw end,close=function() return fault~="readClose" end}
        end,
        writer=function(_,p)
            if fault=="writer" then return nil end
            writes=writes+1
            return {write=function(_,s)
                if fault=="write" then return false end
                files[p]=fault=="partial" and s:sub(1,17) or s
                if afterWrite then afterWrite(p) end
            end,close=function() return fault~="writeClose" end}
        end,
        delete=function(_,p) files[p]=nil;return true end,
    }
end
local d=assert(Model.new("personal_main"))
assert(Model.add(d,{kind="text",x=10,y=20,text="A",style={fontSize=18,r=1,g=.2,b=.1}}))
assert(Model.add(d,{kind="freehand",points={{x=1,y=2},{x=3,y=4}},style={width=3,dash="solid"}}))
local raw=assert(Model.encode(d))
assert(#raw>0 and Model.decode(raw).items[1].text=="A")
assert(Store.write("personal_main",d))
local loaded=assert(Store.read("personal_main"))
assert(#loaded.items==2 and loaded.revision==d.revision)
local oldText=loaded.items[1].text
assert(Model.update(loaded,loaded.items[1].id,{text="B"}))
assert(loaded.items[1].text=="B")
assert(not Model.update(loaded,loaded.items[1].id,{points={{x=0/0,y=1}}}))
assert(loaded.items[1].text=="B" and loaded.items[1].points==nil)
assert(Model.remove(loaded,loaded.items[2].id))
assert(Store.write("personal_main",loaded))
assert(#Store.read("personal_main").items==1)
assert(not Model.add(loaded,{id=loaded.items[1].id,kind="note",x=1,y=2,text="dup"}))
assert(not Model.decode('{"format":"CML_CANVAS_V1","version":1,"boardId":"x","items":[{"id":"a","kind":"bad"}]}'))
assert(Store.delete("personal_main") and not Store.read("personal_main"))
-- Legacy naked documents migrate only after a successful read. Keep their
-- original bytes intact, including when a future write is interrupted.
files["canvas/legacy.json"]=raw
local legacy=assert(Store.read("legacy"))
assert(not Store.create("legacy"))
assert(Model.update(legacy,legacy.items[1].id,{text="new"}))
assert(Store.write("legacy",legacy))
assert(files["canvas/legacy.json"]==raw and Store.read("legacy").items[1].text=="new")
local fresh=assert(Model.new("fresh"))
fault="partial"
assert(not Store.write("fresh",fresh))
fault=nil
assert(Store.write("fresh",fresh) and Store.delete("fresh"))
local stale=assert(Store.read("legacy"))
assert(Store.write("legacy",legacy))
assert(not Store.write("legacy",stale))
assert(Store.delete("legacy") and not Store.read("legacy"))
files["canvas/broken.json"]="{"
local start=writes
assert(not Store.create("broken") and not Store.write("broken",d))
assert(writes==start and files["canvas/broken.json"]=="{")
assert(not Store.read("../escape") and not Store.create("../escape"))
local Coverage=require("CML_CoverageStore")
local saveName,client,host,port,clock=getCurrentSaveName,isClient,getServerIP,getServerPort,getTimestampMs
local world="SecretWorldA"
local mp=false
local address="private.example"
getCurrentSaveName=function() if world then return "C:/opaque/Sandbox/"..world end end
isClient=function() return mp end
getServerIP=function() return address end
getServerPort=function() return "16261" end
getTimestampMs=function() return 1770000000123 end
local function slot(letter) return "canvas/world_"..Coverage.context().file..".scope."..letter end
local a,b=slot("a"),slot("b")
local first=assert(Store.openCurrent())
local other=assert(Store.openCurrent())
assert(Store.isCurrent(first) and writes==start and first.doc.boardId~=other.doc.boardId)
assert(Model.add(first.doc,{kind="text",x=1,y=2,text="one"}))
assert(Store.saveCurrent(first))
assert(not Store.saveCurrent(other) and not files[b])
local intact=files[a]
local share=assert(Model.encode(first.doc))
assert(not share:find(world) and not share:find("opaque") and not share:find(Coverage.context().file,1,true))
assert(Model.update(first.doc,first.doc.items[1].id,{text="two"}))
for _,failure in ipairs({"inspect","reader","readClose","writer","write"}) do
    fault=failure
    assert(not Store.saveCurrent(first) and files[a]==intact and not files[b],failure)
    if failure~="writer" and failure~="write" then assert(not Store.openCurrent(),failure) end
end
fault="partial"
local partialOk,partialErr=Store.saveCurrent(first)
assert(not partialOk and files[a]==intact and not files[b])
fault=nil
local recoveredAfterPartial=Store.openCurrent()
assert(recoveredAfterPartial and recoveredAfterPartial.doc.items[1].text=="one")
assert(Store.saveCurrent(first) and Store.openCurrent().doc.items[1].text=="two")
local newer=files[b]
files[b]="{}"
assert(Store.openCurrent().doc.items[1].text=="one")
files[b]='{"version":2}'
assert(not Store.openCurrent())
files[b]="bad"
local recovered=assert(Store.openCurrent())
assert(recovered.doc.items[1].text=="one")
files[a]=""
assert(not Store.openCurrent())
files[a],files[b]=intact,newer
local before=writes
assert(not Store.saveCurrent(recovered) and writes==before)
local current=assert(Store.openCurrent())
files[a]="changed inactive slot"
assert(not Store.saveCurrent(current) and writes==before)
files[a]=intact
world="SecretWorldB"
assert(not Store.isCurrent(current) and not Store.saveCurrent(current) and writes==before)
local foreign=assert(Store.openCurrent())
assert(#foreign.doc.items==0 and foreign.doc.boardId~=current.doc.boardId)
files[slot("a")]=intact
assert(not Store.openCurrent() and not Store.saveCurrent(foreign))
files[slot("a")]=nil
world=nil
assert(not Store.openCurrent() and not Store.isCurrent(current))
world="SecretWorldA"
mp=true
local oldName,oldMode,oldSteam=getClientUsername,getSteamModeActive,getCurrentUserSteamID
local account,steamId,steamMode="FirstAccount","76561198000000001",true
getClientUsername=function() return account end
getSteamModeActive=function() return steamMode end
getCurrentUserSteamID=function() return steamId end
local legacyFile=Coverage.context().file
forbiddenA,forbiddenB=slot("a"),slot("b")
files[forbiddenB]="unowned old bytes"
local online=assert(Store.openCurrent())
assert(online.previousBoard and #online.doc.items==0 and not Store.isCurrent(current))
assert(not online.route.base:find(account,1,true) and not online.route.base:find(steamId,1,true))
assert(Model.add(online.doc,{kind="text",x=1,y=2,text="account one"}))
assert(Store.saveCurrent(online))
local wire=assert(Model.encode(online.doc))
assert(not wire:find(address,1,true) and not wire:find(account,1,true) and not wire:find(steamId,1,true))
assert(not Store.openCurrent().previousBoard)
local firstPath=online.route.base..".a"
local firstBytes=files[firstPath]
account="OtherAccount"
assert(not Store.isViewing(online) and not Store.isCurrent(online) and not Store.saveCurrent(online))
local second=assert(Store.openCurrent())
assert(#second.doc.items==0 and second.previousBoard and second.route.base~=online.route.base)
assert(Coverage.context().file==legacyFile and Store.saveCurrent(second))
files[second.route.base..".b"]=firstBytes
assert(not Store.openCurrent() and not Store.saveCurrent(second))
account="FirstAccount"
steamId="76561198000000002"
assert(not Store.isViewing(online) and not Store.isCurrent(online) and #Store.openCurrent().doc.items==0)
steamId=nil
assert(not Store.isViewing(online) and not Store.openCurrent())
steamMode=false
assert(#Store.openCurrent().doc.items==0 and not Store.isViewing(online))
account=" "
assert(not Store.openCurrent() and not Store.saveCurrent(online))
getClientUsername=function() error("offline") end
assert(not Store.openCurrent() and not Store.isViewing(online))
getClientUsername=function() return account end
account,steamMode,steamId="FirstAccount",true,"76561198000000001"
assert(Store.isViewing(online) and Store.openCurrent().doc.items[1].text=="account one")
assert(files[firstPath]==firstBytes and not files[forbiddenA] and files[forbiddenB]=="unowned old bytes" and oldReads==0)
address="another.example"
assert(not Store.isCurrent(online) and not Store.saveCurrent(online))
mp=false
getClientUsername,getSteamModeActive,getCurrentUserSteamID=oldName,oldMode,oldSteam
assert(Store.isCurrent(current))
-- A race after the write is visible even if the target matches exactly.
afterWrite=function() files[b]="other writer" end
assert(not Store.saveCurrent(current) and files[b]=="other writer")
afterWrite=nil
files[a],files[b]=intact,newer
fault="writeClose"
assert(not Store.saveCurrent(current) and files[b]==newer)
fault=nil
getCurrentSaveName,isClient,getServerIP,getServerPort,getTimestampMs=saveName,client,host,port,clock
getModStorage=old
print("P4 C-a1 canvas model/store tests passed")
