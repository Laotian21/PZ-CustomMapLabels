-- Private, cross-save style library. Never serialize an item or a controller.
local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Layout=require("CML_TextLayout")
local translate=require("CML_GlyphFallback").translate
local P={LIMIT=24,MAX_CHARS=24*128*1024+16384}
local builtinDefs={
    {
        id="builtin_icon_sticker",
        nameKey="UI_CML_CanvasStyles_BuiltinSticker",
        sample={
            kind="icon",
            style={
                ink={r=1,g=1,b=1,a=1},
                stroke=2,
                halo={r=1,g=1,b=1,a=1},
                shadow={color={r=0,g=0,b=0,a=1},strength=.18},
                tintMode="auto",
                opacity=1
            }
        }
    },
    {
        id="builtin_icon_clean",
        nameKey="UI_CML_CanvasStyles_BuiltinClean",
        sample={
            kind="icon",
            style={
                ink={r=1,g=1,b=1,a=1},
                stroke=0,
                tintMode="auto",
                opacity=1
            }
        }
    }
}
local function hydrateBuiltin(def)
    return {
        id=def.id,
        name=translate(def.nameKey),
        builtin=true,
        sample=Model.clone(def.sample)
    }
end
function P.builtins(kind)
    local out={}
    for _,def in ipairs(builtinDefs) do
        if not kind or def.sample.kind==kind then
            out[#out+1]=hydrateBuiltin(def)
        end
    end
    return out
end
function P.findBuiltin(id)
    if type(id)~="string" then return nil end
    for _,def in ipairs(builtinDefs) do
        if def.id==id then return hydrateBuiltin(def) end
    end
end
function P.findAny(t,id)
    local found,idx=P.find(t,id)
    if found then return found,idx end
    return P.findBuiltin(id),nil
end
local function nameOf(v)
    if type(v)~="string" or #v>192 or v:find("%c") then return nil end
    local name=v:match("^%s*(.-)%s*$")
    if name~="" and #Layout.splitChars(name)<=40 then return name end
end
local function only(t,keys)
    if type(t)~="table" or t==Json.null or Json.getContainerType(t)=="array" then return false end
    for k in pairs(t) do if not keys[k] then return false end end
    return true
end
local function valid(t)
    if not only(t,{version=true,generation=true,items=true}) or t.version~=1 or type(t.generation)~="number"
        or t.generation<1 or t.generation>Model.MAX_REVISION or t.generation~=math.floor(t.generation)
        or Json.getContainerType(t.items)~="array" or #t.items>P.LIMIT then return false end
    local seen,names={},{}
    for _,v in ipairs(t.items) do
        if not only(v,{id=true,name=true,sample=true}) or type(v.id)~="string" or not v.id:match("^p%d+$")
            or #v.id>18 or seen[v.id] or not v.name or nameOf(v.name)~=v.name or names[v.name:lower()]
            or not require("CML_CanvasStyles").validSample(v.sample) or v.sample.style.lineColors then return false end
        seen[v.id],names[v.name:lower()]=true,true
    end
    return true
end
local function path(i) return "canvas/named_styles_v1_"..i..".json" end
local function read(store,i)
    local exists=store:exists(path(i))
    if exists==false then return false end
    assert(exists==true)
    local reader=assert(store:reader(path(i)))
    local ok,raw,tail=pcall(function() return reader:readLine(),reader:readLine() end)
    assert(reader:close()~=false and ok and not tail)
    if raw==nil then return "" end
    assert(type(raw)=="string" and #raw<=P.MAX_CHARS)
    return raw
end
local function inspect()
    local store=getModStorage()
    local disk={read(store,1),read(store,2)}
    local best={generation=0,side=2,items=Json.array({})}
    for i=1,2 do
        if disk[i] then
            local t=Json.decode(disk[i],{maxDepth=12,maxLength=P.MAX_CHARS})
            -- A truncated inactive side is recoverable. Never overwrite
            -- readable data from another schema or an ambiguous generation.
            if t~=nil then
                assert(valid(t) and t.generation~=best.generation)
                if t.generation>best.generation then best=t;best.side=i end
            end
        end
    end
    assert(best.generation>0 or (not disk[1] and not disk[2]))
    best.disk=disk
    return best,store
end
function P.load()
    local ok,t=pcall(inspect)
    if ok then return t end
end
function P.find(t,id)
    if t then for i,v in ipairs(t.items) do if v.id==id then return v,i end end end
end
local function sameDisk(a,b) return a[1]==b[1] and a[2]==b[2] end
local function write(t,store)
    local data={version=1,generation=t.generation+1,items=t.items}
    assert(valid(data))
    local raw=assert(Json.encode(data))
    assert(#raw<=P.MAX_CHARS and sameDisk(t.disk,{read(store,1),read(store,2)}))
    local i=3-t.side
    local w=assert(store:writer(path(i)))
    local ok,wrote=pcall(w.write,w,raw)
    local closed,result=pcall(w.close,w)
    local actual=read(store,i)
    if not ok or wrote==false or not closed or result==false or actual~=raw then
        -- Delete only bytes attributable to this failed write. Leave any
        -- concurrently replaced or unidentifiable file intact.
        if store.delete and actual and (actual==raw or raw:sub(1,#actual)==actual)
            and read(store,i)==actual then store:delete(path(i)) end
        return nil,"Failed"
    end
    local current=inspect()
    if current.disk[i]~=raw or current.disk[t.side]~=t.disk[t.side] then return nil,"Stale" end
    return current
end
-- Confirmations name the exact target and use the snapshot that was shown.
local function change(expected,op,id,input,sample,confirm)
    local t,store=inspect()
    if not expected or not sameDisk(expected.disk,t.disk) then return nil,"Stale" end
    local name=nameOf(input)
    local current,index=P.find(t,id)
    if op=="Delete" then
        if not current then return nil,"Stale" end
        if confirm~=id then return nil,"ConfirmDelete",id end
        table.remove(t.items,index)
    else
        if not name then return nil,"InvalidName" end
        local other
        for _,v in ipairs(t.items) do if v.name:lower()==name:lower() then other=v end end
        if op=="Rename" then
            if not current then return nil,"Stale" end
            if other and other~=current then return nil,"Duplicate" end
            current.name=name
        elseif op=="Save" then
            if not require("CML_CanvasStyles").validSample(sample) or sample.style.lineColors then return nil,"Unavailable" end
            if other then
                if confirm~=other.id then return nil,"ConfirmReplace",other.id end
                other.sample=Model.clone(sample);id=other.id
            else
                if #t.items>=P.LIMIT then return nil,"Full" end
                id="p"..string.format("%.0f",t.generation+1)
                t.items[#t.items+1]={id=id,name=name,sample=Model.clone(sample)}
            end
        else return nil,"Failed" end
    end
    local saved,why=write(t,store)
    return saved,why,id
end
function P.change(...)
    local ok,t,why,id=pcall(change,...)
    if not ok then return nil,"Failed" end
    return t,why,id
end
return P
