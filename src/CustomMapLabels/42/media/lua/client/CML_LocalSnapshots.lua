-- Each local feature owns two independent checked slots. Never write to the
-- current slot or accept a form based on a different disk snapshot.
local Json=require("CML_JsonCodec")
local function snapshots(prefix,valid)
    local function path(i) return prefix..i..".json" end
    local function readSlot(store,i)
        local exists=store:exists(path(i))
        if exists==false then return nil end
        if exists~=true then error("unknown file status") end
        local reader=store:reader(path(i))
        if not reader then error("personal labels not readable") end
        local ok,raw,tail=pcall(function() return reader:readLine(),reader:readLine() end)
        reader:close()
        if not ok then error("read failed") end
        if not raw or tail then return false end
        local doc=Json.decode(raw,{maxDepth=5})
        if Json.getContainerType(doc)~="object" or doc.schema~=1 or type(doc.seq)~="number" or doc.seq<1 or doc.seq>999999999
            or doc.seq~=math.floor(doc.seq) or Json.getContainerType(doc.entries)~="object" then return false end
        for k,p in pairs(doc.entries) do
            if #k>300 or Json.getContainerType(p)~="object" or not valid(p,k,doc.seq) then return false end
        end
        doc.slot,doc.raw=i,raw
        return doc
    end

    local function load(store)
        local a,b=readSlot(store,0),readSlot(store,1)
        if a and (not b or a.seq>b.seq) then return a end
        if b then return b end
        if a==false or b==false then error("invalid personal labels") end
        return {entries=Json.object(),seq=0,slot=1}
    end


    local function commit(store,prev)
        local raw=Json.encode({schema=1,seq=prev.seq+1,entries=prev.entries})
        if not raw or #raw>Json.DEFAULT_MAX_LENGTH then return false end
        local slot=1-prev.slot
        local writer=store:writer(path(slot))
        if not writer then return false end
        local ok=pcall(function() writer:write(raw) end)
        writer:close()
        if not ok then return false end
        local check=readSlot(store,slot)
        if not check or check.raw~=raw then return false end
        return check
    end
    return {load=load,commit=commit}
end
return snapshots
