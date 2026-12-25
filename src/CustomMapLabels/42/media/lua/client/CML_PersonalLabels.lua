-- Per-player sparse overrides. No author, pack or savegame writes.
local Json=require("CML_JsonCodec")
local Style=require("CML_Style")
local Templates=require("CML_AuthorTemplates")
local Tracker=require("CML_SymbolTracker")
local Registry=require("CML_Registry")
local Personal={}
local state
local function token(scope,id,key)
    if scope=="vanilla" then return "vanilla:"..id end
    if type(id)~="string" or type(key)~="string" or id:find(":",1,true) then return nil end
    return scope..":"..id..":"..key
end

-- Only attach to a unique, currently registered source, never a name match.
function Personal.unique(scope,id,key)
    if scope=="vanilla" then return true end
    local group
    if scope=="mod" then group=Registry.mods[Registry.modsById[id]]
    elseif scope=="extra" then group=Registry.vanillaGroups[Registry.vanillaGroupsById[id]] end
    local n=0
    for _,label in ipairs(group and group.labels or {}) do
        if label.key==key then n=n+1 end
    end
    return n==1 and token(scope,id,key)~=nil
end

local function valid(p)
    if type(p)~="table" or not Style.any(p) then return false end
    local numbers={}
    for k,v in pairs(p) do
        if k=="cn" or k=="en" then
            if not Tracker.isTrackableText(v) or #v>256 or v:find("%c") or not v:find("%S") then return false end
        elseif k=="groundOverride" then
            if type(v)~="boolean" then return false end
        else numbers[k]=v end
    end
    return not Style.any(numbers) or Style.new({Style.defaults}):stage(numbers)
end

local slots=require("CML_LocalSnapshots")("personal_labels_",valid)

function Personal.reset() state=nil end
function Personal.reload()
    local ok,data=pcall(function() return slots.load(getModStorage()) end)
    if ok then state=data elseif not state then state={entries={}} end
    return ok
end

function Personal.snapshot()
    if not state then Personal.reload() end
    return state.raw
end
function Personal.matchesSnapshot(raw)
    local ok,current=pcall(function() return slots.load(getModStorage()) end)
    return ok and current.raw==raw
end

function Personal.get(scope,id,key)
    if not state then Personal.reload() end
    local p=state.entries[token(scope,id,key)]
    if p and Personal.unique(scope,id,key) then return p end
end

function Personal.apply(props,patch,kind,lang)
    if not patch then return end
    local zoom=Templates.valid(kind,patch.minZoom or props.minZoom,patch.maxZoom or props.maxZoom)
    for k,v in pairs(patch) do
        if k=="cn" or k=="en" then
            if k==lang then props.personalText=v end
        elseif k=="groundOverride" then
            props.groundOverride=v
        elseif zoom or (k~="minZoom" and k~="maxZoom") then props[k]=v end
    end
end

function Personal.valid(patch)
    return not Style.any(patch) or valid(patch)
end

local function save(row,patch,expected)
    local id=token(row.scope,row.id,row.key)
    if not id or #id>300 or not Personal.unique(row.scope,row.id,row.key) then return false end
    if not Personal.valid(patch) then return false end
    local store=getModStorage()
    local prev=slots.load(store)
    if prev.raw~=expected or prev.seq>=999999999 then return false end
    prev.entries[id]=Style.any(patch) and Json.object(patch) or nil
    local check=slots.commit(store,prev)
    if not check then return false end
    state=check
    return true
end

function Personal.save(row,patch,expected)
    local ok,result=pcall(save,row,patch,expected)
    return ok and result==true
end

return Personal
