-- Local provenance derived only from import receipts. This is not an author
-- identity, a layer filter or a new field in either sharing protocol.
local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Sources={}
local function id(s)
    return type(s)=="string" and #s<=96 and s:match("^[A-Za-z0-9_.:%-]+$")~=nil
end
local function revision(n,max)
    return type(n)=="number" and type(max)=="number" and n>=0 and n<=max and n==math.floor(n)
end
local function object(t)
    return type(t)=="table" and t~=Json.null and Json.getContainerType(t)~="array"
end
-- The modal keeps the finished index for its lifetime. Do not retain receipt
-- strings in a module cache across boards or assume the VM supports weak keys.
local function matches(v,m,doc,layers)
    local raw=m.baseline
    if type(raw)~="string" or #raw>Model.MAX_CHARS then return false end
    local original=Json.decode(raw,{maxDepth=8,maxLength=Model.MAX_CHARS})
    -- Local moves and undo may change layer and revision. Check the original
    -- layer against the receipt and the local creation stamp against the item.
    return Model.validateItem(original) and original.generation~=nil
        and original.id==v.id and original.kind==v.kind and layers[original.layerId]==true
        and original.generation==v.generation and revision(v.revision,doc.revision)
        and original.revision<=v.revision
end
local function mappingValid(key,m,r)
    if not object(m) or not revision(m.revision,r.revision) then return false end
    if m.generation~=nil and (not revision(m.generation,m.revision) or m.generation<1) then return false end
    if m.order~=nil and (not revision(m.order,Model.MAX_ITEMS) or m.order<1) then return false end
    if id(key) then return true end
    -- Reused source IDs get a generation suffix in the local receipt only.
    if type(key)~="string" then return false end
    local first,suffix=key:match("^([^~]+)~(%d+)$")
    return id(first) and object(r.items[first]) and r.items[first].generation~=m.generation
        and suffix==string.format("%.0f",m.generation or 0)
end
function Sources.index(doc,receipts)
    local byId,groups,live,claimed,counts={},{},{},{},{}
    local index={byId=byId,groups=groups}
    if not object(doc) or not id(doc.boardId) or type(doc.items)~="table" then return index end
    local uncertain=receipts~=nil and not object(receipts)
    for _,v in ipairs(doc.items) do
        if object(v) and id(v.id) then
            if live[v.id] then claimed[v.id]="unknown" end
            live[v.id]=v
        end
    end
    if object(receipts) then
        for source,r in pairs(receipts) do
            if not object(r) or not object(r.items) then
                uncertain=true
            else
                local valid=id(source) and r.boardId==source and r.destination==doc.boardId
                    and revision(r.revision,Model.MAX_REVISION) and revision(r.localRevision,doc.revision)
                local layers={}
                if object(r.layers) then
                    for key,layer in pairs(r.layers) do
                        if id(key) and id(layer) and #key<=64 and #layer<=64 then layers[layer]=true end
                    end
                end
                local origin=valid and ("board:"..source)
                for key,m in pairs(r.items) do
                    if not object(m) or not id(m.localId) then
                        uncertain=true
                    else
                        local item=live[m.localId]
                        if item then
                            if not claimed[item.id] and valid and mappingValid(key,m,r) and matches(item,m,doc,layers) then
                                claimed[item.id]=origin
                            else claimed[item.id]="unknown" end
                        end
                    end
                end
            end
        end
    end
    for localId in pairs(live) do
        local key=claimed[localId] or (uncertain and "unknown" or "local")
        byId[localId]=key
        counts[key]=(counts[key] or 0)+1
    end
    local boards={}
    for key in pairs(counts) do if key~="local" and key~="unknown" then boards[#boards+1]=key end end
    table.sort(boards)
    local function add(key,board)
        if counts[key] then groups[#groups+1]={key=key,count=counts[key],boardId=board} end
    end
    add("local")
    for _,key in ipairs(boards) do add(key,key:sub(7)) end
    add("unknown")
    return index
end
function Sources.filter(index,originKey,selectionSet)
    local any=originKey==nil or originKey=="all"
    if any and selectionSet==nil then return nil end
    local out={}
    if not object(index) or not object(index.byId) then return out end
    if not any and originKey~="local" and originKey~="unknown"
        and (type(originKey)~="string" or originKey:sub(1,6)~="board:" or not id(originKey:sub(7))) then return out end
    if selectionSet~=nil then
        if not object(selectionSet) then return out end
        for k,v in pairs(selectionSet) do if not id(k) or type(v)~="boolean" then return out end end
    end
    for key,origin in pairs(index.byId) do
        if (any or origin==originKey) and (not selectionSet or selectionSet[key]==true) then out[key]=true end
    end
    return out
end
return Sources
