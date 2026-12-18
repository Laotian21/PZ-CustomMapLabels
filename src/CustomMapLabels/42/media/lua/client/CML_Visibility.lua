-- Local player preference. No draft, pack, savegame or global ModOptions writes.
-- Alternate two checked snapshots. A torn write cannot truncate the last good one.
local Visibility={}
local state
local function token(scope,owner,key)
    if scope=="vanilla" then return "vanilla:"..owner end
    if not owner or not key then return nil end
    return scope..":"..owner..":"..key
end

local function path(slot)
    return "always_visible_"..slot..".txt"
end

local function readSlot(store,slot)
    local exists=store:exists(path(slot))
    if exists==false then return nil end
    if exists~=true then error("unknown preference file status") end
    local input=store:reader(path(slot))
    if not input then error("unreadable preference file") end
    local ok,snapshot=pcall(function()
        local header=input:readLine() or ""
        local version,count=header:match("^CML1 (%d+) (%d+)$")
        if not version or #version>9 or #count>5 or tonumber(count)>20000 then return false end
        local keys={}
        for i=1,tonumber(count) do
            local id=input:readLine()
            if not id or #id>300 or not id:match("^[A-Za-z0-9_:%.%-]+$") or keys[id] then return false end
            keys[id]=true
        end
        if input:readLine()~="END" or input:readLine()~=nil then return false end
        return {keys=keys,version=tonumber(version),slot=slot}
    end)
    input:close()
    if not ok then error("preference read failed") end
    return snapshot
end

local function load(store)
    local a,b=readSlot(store,0),readSlot(store,1)
    if a and (not b or a.version>b.version) then return a end
    if b then return b end
    if a==false or b==false then error("invalid preference snapshots") end
    return {keys={},slot=1,version=0}
end

function Visibility.reset() state=nil end
function Visibility.reload()
    local ok,data=pcall(function()
        local store=getModStorage and getModStorage()
        if store then return load(store) end
    end)
    ok=ok and data~=nil
    if ok then state=data elseif not state then state={keys={}} end
    return ok
end

function Visibility.get(scope,owner,key)
    if not state then Visibility.reload() end
    return state.keys[token(scope,owner,key)]==true
end

-- The extra namespace keeps every original CML1 pin intact, even on downgrade.
local function hiddenId(scope,owner,key)
    local id=token(scope,owner,key)
    return id and "hidden:"..id
end

function Visibility.hidden(scope,owner,key)
    if not scope then return false end
    if not state then Visibility.reload() end
    return state.keys[hiddenId(scope,owner,key)]==true
end

local function sameKeys(a,b)
    for k in pairs(a) do if not b[k] then return false end end
    for k in pairs(b) do if not a[k] then return false end end
    return true
end

local function save(id,enabled,expected)
    if not expected and (not id or #id>300 or not id:match("^[A-Za-z0-9_:%.%-]+$")) then return false end
    local store=getModStorage and getModStorage()
    if not store then return false end
    local current=load(store)
    if expected then
        if state~=expected or current.version~=expected.version or not sameKeys(current.keys,expected.keys) then
            return false
        end
        current.keys={}
    else
        if (current.keys[id]==true)==enabled then state=current;return true end
        current.keys[id]=enabled or nil
    end
    local ids={}
    for k in pairs(current.keys) do ids[#ids+1]=k end
    if #ids>20000 then return false end
    table.sort(ids)
    local slot,version=1-current.slot,current.version+1
    local lines={"CML1 "..version.." "..#ids}
    for _,k in ipairs(ids) do lines[#lines+1]=k end
    lines[#lines+1]="END"
    local writer=store:writer(path(slot))
    if not writer then return false end
    local ok=pcall(function() writer:write(table.concat(lines,"\n").."\n") end)
    writer:close()
    if not ok then return false end
    local check=readSlot(store,slot)
    if not check or check.version~=version then return false end
    if not sameKeys(current.keys,check.keys) then return false end
    state=check
    return true
end

function Visibility.set(scope,owner,key,enabled)
    local ok,result=pcall(save,token(scope,owner,key),enabled==true)
    return ok and result==true
end

function Visibility.setHidden(scope,owner,key,hidden)
    local ok,result=pcall(save,hiddenId(scope,owner,key),hidden==true)
    return ok and result==true
end

-- Return a one-shot action bound to the exact preview, never expose mutable keys.
function Visibility.reviewReset()
    if not state then Visibility.reload() end
    local expected=state
    local pins,hidden=0,0
    for k in pairs(expected.keys) do
        if k:find("^hidden:") then hidden=hidden+1 else pins=pins+1 end
    end
    return pins,hidden,function()
        if not expected then return false end
        local ok,result=pcall(save,nil,nil,expected)
        expected=nil
        return ok and result==true
    end
end

return Visibility
