-- Safe, read-only aggregation for the P3.25 unified marker overview.
-- Rows are tagged with one verified owner. Mutating an original marker always
-- requires an explicit action selected by the caller.
local Overview={}

local function text(v)
    if type(v)=="string" then return v end
    return v==nil and "" or tostring(v)
end
local function lower(v) return text(v):lower() end
local function has(row,word)
    return lower(row.id).." "..lower(row.text).." "..lower(row.textCn).." "..
        lower(row.textEn).." "..lower(row.type).." "..lower(row.sourceId)
end
local function viewport(row,opts)
    if not opts.viewport then return true end
    if opts.inViewport then
        local ok,result=pcall(opts.inViewport,row,opts.viewport)
        return ok and result==true
    end
    local v=opts.viewport
    return type(row.x)=="number" and type(row.y)=="number" and
        row.x>=v.x1 and row.x<=v.x2 and row.y>=v.y1 and row.y<=v.y2
end
local function stable(source,id,key)
    source=text(source);id=text(id);key=text(key)
    if source=="" or id=="" then return nil end
    return source..":"..id..(key~="" and ":"..key or "")
end
local function normalize(row,source)
    local r={}
    for k,v in pairs(row or {}) do r[k]=v end
    r.source=r.source or source
    r.sourceId=text(r.sourceId or r.packId or r.modId or r.owner or r.id)
    r.type=r.type or r.kind or (r.isTexture and "icon" or "text")
    r.type=lower(r.type)
    if r.type=="poi" or r.type=="label" or r.type=="textlabel" then r.type="text" end
    if r.source=="mine" then r.source="personal" end
    if r.source=="mod" or r.source=="extra" then r.source="pack" end
    r.id=r.id or r.key
    r.uid=r.uid or stable(r.source,r.id,r.key)
    r.text=r.text or r.textCn or r.textEn or r.name or r.key or r.id
    r.editable=r.editable==true
    r.locatable=r.locatable~=false
    return r
end
local function add(out,rows,source)
    for _,row in ipairs(rows or {}) do out[#out+1]=normalize(row,source) end
end

-- opts.rows may contain already-normalized rows. The provider form keeps this
-- module independent from the optional packs package and from Java UI classes.
function Overview.collect(opts)
    opts=opts or {};local out={}
    if opts.rows then add(out,opts.rows,"canvas") else
        add(out,opts.canvas,"canvas")
        add(out,opts.personal,"personal")
        add(out,opts.vanillaNotes,"vanilla_note")
        add(out,opts.vanillaIcons,"vanilla_icon")
        add(out,opts.packs,"pack")
    end
    table.sort(out,function(a,b) return (a.uid or "")<(b.uid or "") end)
    return out
end

function Overview.filter(rows,opts)
    opts=opts or {};local out={};local query=lower(opts.query)
    local sources=opts.sources;local types=opts.types
    for _,row in ipairs(rows or {}) do
        local function selected(set,value)
            if not set then return true end
            local hasTrue=false
            local hasFalse=false
            for _,v in pairs(set) do
                if v==true then hasTrue=true elseif v==false then hasFalse=true end
            end
            if set[value]==false then return false end
            -- A mixed include/exclude map keeps unspecified sources visible.
            -- This preserves the provider contract while a single positive
            -- source filter remains exclusive for the UI chips.
            if hasTrue and hasFalse then return set[value]~=false end
            if hasTrue then return set[value]==true end
            return set[value]~=false
        end
        local sourceOK=selected(sources,row.source)
        local typeOK=selected(types,row.type)
        local queryOK=query=="" or has(row):find(query,1,true)~=nil
        if sourceOK and typeOK and queryOK and (not opts.viewportOnly or viewport(row,opts)) then
            out[#out+1]=row
        end
    end
    return out
end

function Overview.count(rows)
    local out={total=0,bySource={},byType={}}
    for _,r in ipairs(rows or {}) do
        out.total=out.total+1
        out.bySource[r.source]=(out.bySource[r.source] or 0)+1
        out.byType[r.type]=(out.byType[r.type] or 0)+1
    end
    return out
end

function Overview.locate(row)
    if not row or row.locatable==false then return nil,"unlocatable" end
    return {action="locate",uid=row.uid,source=row.source,x=row.x,y=row.y}
end

-- Return safe actions. The UI must invoke the chosen callback explicitly.
function Overview.actions(row)
    if not row then return {} end
    if row.source=="canvas" then
        return {"inspect","locate"}
    elseif row.source=="personal" or row.source=="vanilla_note" or row.source=="vanilla_icon" then
        return {"copy_to_canvas","edit_original","locate"}
    elseif row.source=="pack" then
        return {"open_pack","override_canvas","locate"}
    end
    return {"locate"}
end
function Overview.copyToCanvas(row,callback)
    if not row or (row.source~="personal" and row.source~="vanilla_note" and row.source~="vanilla_icon") then
        return false,"source_not_copyable"
    end
    if type(callback)~="function" then return false,"explicit_callback_required" end
    local ok,result=pcall(callback,row)
    return ok and result~=false,result
end
function Overview.dispatch(row,action,handlers)
    if not row or type(action)~="string" then return false,"invalid_action" end
    local allowed=false
    for _,v in ipairs(Overview.actions(row)) do if v==action then allowed=true end end
    if not allowed then return false,"action_not_allowed" end
    local fn=handlers and handlers[action]
    if type(fn)~="function" then return false,"handler_required" end
    local ok,result=pcall(fn,row)
    return ok and result~=false,result
end
return Overview
