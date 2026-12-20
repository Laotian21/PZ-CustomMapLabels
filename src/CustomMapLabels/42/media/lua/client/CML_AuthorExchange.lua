-- Local author exchange only. Never touch symbols, the live registry or the
-- consumer's queue. An archive is published once, outside the watched tree.
local Json=require("CML_JsonCodec")
local Exchange={}
local archive="author_archive"
local maxBatch,maxBytes,maxRead=64,131072,2097152
-- B42 logs error() even inside pcall. Expected validation and storage
-- failures must return statuses, including an empty or fully delivered queue.
local function exists(s,path)
    local found=s:exists(path)
    if type(found)=="boolean" then return found end
end
local function list(s,path)
    local files=s:list(path)
    if not files then return nil,"IO" end
    local java=files.size and files.get
    local count=java and files:size() or #files
    if count<0 or count>4096 then return nil,"Limit" end
    local names={}
    for i=1,count do
        local name
        if java then name=files:get(i-1) else name=files[i] end
        if type(name)~="string" or names[name] then return nil,"IO" end
        names[name]=true
    end
    return names
end
local function read(s,path,limit)
    local r=s:reader(path)
    if not r then return nil,"IO" end
    local ok,raw,reason=pcall(function()
        local lines,n={},0
        while true do
            local line=r:readLine()
            if line==nil then break end
            n=n+#line+(#lines>0 and 1 or 0)
            if n>limit or #lines>maxBatch+2 then return nil,"Limit" end
            lines[#lines+1]=line
        end
        return table.concat(lines,"\n")
    end)
    if r:close()==false or not ok then return nil,"IO" end
    return raw,reason
end
local function write(s,path,raw)
    if exists(s,path)~=false then return false end
    local w=s:writer(path)
    if not w then return false end
    local ok,v=pcall(function() return w:write(raw) end)
    return w:close()~=false and ok and v~=false and read(s,path,#raw)==raw
end
local function pair(s,base,limit)
    local mark,err=read(s,base..".ready",48)
    if not mark then return nil,err end
    local raw,reason=read(s,base..".json",limit)
    if not raw then return nil,reason end
    -- Workbench files use ASCII escapes, so UTF-8 and UTF-16 lengths agree.
    if raw:find("[^%z\1-\127]") or mark~="ready:"..tostring(#raw) then return nil,"Invalid" end
    local again,issue=read(s,base..".ready",48)
    if not again then return nil,issue end
    if again~=mark then return nil,"Changed" end
    return raw
end
local function keys(t,spec)
    if Json.getContainerType(t)~="object" then return false end
    for k in pairs(t) do if not spec[k] then return false end end
    return true
end
local function text(v)
    return type(v)=="string" and v:find("%S")
end
local function names(t)
    return keys(t,{cn=true,en=true}) and text(t.cn) and text(t.en)
end
local function numeric(v)
    return type(v)=="number" and math.abs(v)<(math.huge or 1/0)
end
local fields={key=true,x=true,y=true,type=true,text=true,scale=true,rotation=true,
    anchorX=true,anchorY=true,minZoom=true,maxZoom=true,r=true,g=true,b=true,a=true}
local snapshot={layerID=true,userDefined=true,applyZoom=true,matchPerspective=true}
for k in pairs(fields) do snapshot[k]=true end
local function validate(d)
    if Json.getContainerType(d)~="object" then return false end
    if d.scope~="mod" and d.scope~="extra" and d.scope~="vanilla" then return false end
    if type(d.id)~="string" or #d.id>64 or not d.id:match("^[A-Za-z0-9_%-]+$") then return false end
    local remove=d.action=="deleteLabel"
    if remove then
        if not keys(d,{scope=true,id=true,action=true,before=true,last=true,sourceKey=true})
            or type(d.last)~="boolean" then return false end
        if d.scope=="vanilla" then
            if not text(d.sourceKey) or d.last then return false end
        elseif d.sourceKey~=nil then return false end
    else
        if not keys(d,{scope=true,id=true,label=true,modIds=true,name=true,workshopId=true})
            or not names(d.name) or type(d.workshopId)~="string" or not d.workshopId:match("^[0-9]*$")
            or Json.getContainerType(d.modIds)~="array" or #d.modIds~=(d.scope=="mod" and 1 or 0)
            or (d.scope=="mod" and not text(d.modIds[1])) then return false end
    end
    local l=remove and d.before or d.label
    if not keys(l,remove and snapshot or fields) or not text(l.type) or not names(l.text)
        or type(l.key)~="string" or #l.key>80 or not l.key:match("^MapLabel_[A-Za-z0-9_]+$")
        or (d.scope=="vanilla" and l.key~="MapLabel_CML_Vanilla_"..d.id)
        or not numeric(l.x) or not numeric(l.y) or math.abs(l.x)>100000 or math.abs(l.y)>100000 then return false end
    for k,v in pairs(l) do
        if k=="layerID" then
            if not text(v) then return false end
        elseif not fields[k] then
            if type(v)~="boolean" then return false end
        elseif k~="type" and k~="key" and k~="text" and not numeric(v) then return false end
    end
    if not remove and ((l.minZoom==nil)~=(l.maxZoom==nil) or not l.scale or l.scale<=0 or l.scale>50) then return false end
    local lo,hi=l.minZoom or 0,l.maxZoom or 24
    if lo<0 or hi>24 or lo>hi or math.abs(l.rotation or 0)>360 then return false end
    for _,key in ipairs({"anchorX","anchorY","r","g","b","a"}) do
        local n=l[key]
        if n~=nil and (n<0 or n>1) then return false end
    end
    return true
end
local function order(a,b)
    if #a.ts~=#b.ts then return #a.ts<#b.ts end
    if a.ts~=b.ts then return a.ts<b.ts end
    if #a.seq~=#b.seq then return #a.seq<#b.seq end
    return a.seq<b.seq
end
local function source(stem)
    if type(stem)~="string" then return nil end
    local t,q=stem:match("^draft_([0-9]+)_([0-9]+)$")
    if not t or #t>20 or #q>12 or t:match("^0%d") or q:match("^0%d") then return nil end
    return {ts=t,seq=q,id=stem}
end
local function envelope(ids,rows)
    return '{"format":"CML_AUTHOR_BATCH_V1","sources":["'..table.concat(ids,'","')..
        '"],"drafts":[\n'..table.concat(rows,",\n").."\n]}"
end
local function scan(s)
    local queue,ordered={},{}
    local files,err=list(s,"drafts")
    if not files then return nil,err end
    for name in pairs(files) do
        local stem=name:match("^(draft_[0-9]+_[0-9]+)%.ready$")
        if stem then
            local row=source(stem)
            if not row then return nil,"Invalid" end
            queue[stem]=row
            ordered[#ordered+1]=row
        end
    end
    if #ordered==0 then return nil,"Empty" end
    if not s.exists or not s.reader or not s.writer then return nil,"IO" end
    table.sort(ordered,order)
    local budget=maxRead
    -- Read only overlapping history. Each committed file doubles as a
    -- receipt, including when the watcher already claimed part of a batch.
    local history,issue=list(s,archive)
    if not history then return nil,issue end
    for name in pairs(history) do
        local first,last=name:match("^batch_(draft_%d+_%d+)__(draft_%d+_%d+)%.ready$")
        local start,finish=source(first),source(last)
        if first and (not start or not finish or order(finish,start)) then return nil,"Invalid" end
        if first and not order(finish,ordered[1]) and not order(ordered[#ordered],start) then
            local raw,reason=pair(s,archive.."/"..name:sub(1,-7),math.min(maxBytes,budget))
            if not raw then return nil,reason end
            budget=budget-#raw
            local header,body=raw:match('^{"format":"CML_AUTHOR_BATCH_V1","sources":(%[.-%]),"drafts":%[\n(.*)\n%]}$')
            local ids=header and Json.decode(header)
            if Json.getContainerType(ids)~="array" or #ids>maxBatch or ids[1]~=first or ids[#ids]~=last then return nil,"Invalid" end
            local lines,prev={},nil
            for line in (body.."\n"):gmatch("([^\n]+)\n") do
                local item=source(ids[#lines+1])
                if not item or (prev and not order(prev,item)) then return nil,"Invalid" end
                prev=item
                local row=line:gsub(",$","")
                lines[#lines+1]=row
                local current=queue[item.id]
                if current and current.prior then return nil,"Conflict" end
                if current then current.prior=row end
            end
            if #lines~=#ids or envelope(ids,lines)~=raw then return nil,"Invalid" end
        end
    end
    local ids,rows,removed,bytes={},{},0,64
    for _,item in ipairs(ordered) do
        local raw,reason=pair(s,"drafts/"..item.id,math.min(32768,budget))
        if not raw then return nil,reason end
        budget=budget-#raw
        local line=raw:match("^%[\n  ({[^\n]+})\n%]$")
        if not line then return nil,"Invalid" end
        if item.prior then
            if line~=item.prior then return nil,"Changed" end
        else
            bytes=bytes+#item.id+#line+6
            if bytes>maxBytes then break end
            local record=Json.decode(line,{maxDepth=5,maxLength=32768})
            if not validate(record) then return nil,"Invalid" end
            if record.action=="deleteLabel" then removed=removed+1 end
            rows[#rows+1]=line
            ids[#ids+1]=item.id
            if #rows==maxBatch then break end
        end
    end
    if #rows==0 then return nil,"Empty" end
    local raw=envelope(ids,rows)
    if #raw>maxBytes then return nil,"Limit" end
    local base=archive.."/batch_"..ids[1].."__"..ids[#ids]
    -- A payload without a receipt was never published. Resume only if the
    -- entire file still equals the freshly rebuilt, confirmed payload.
    local ready,payload=exists(s,base..".ready"),exists(s,base..".json")
    if ready==nil or payload==nil then return nil,"IO" end
    if ready or (payload and read(s,base..".json",maxBytes)~=raw) then return nil,"Conflict" end
    return {raw=raw,count=#ids,removed=removed,base=base,resume=payload}
end
local function run(previous)
    if type(getModStorage)~="function" then return nil,"IO" end
    local s=getModStorage()
    if not s or not s.list then return nil,"IO" end
    local plan,reason=scan(s)
    if not plan then return nil,reason end
    if not previous or previous~=plan.raw then return plan,"Confirm" end
    local path=plan.base..".json"
    if plan.resume then
        if read(s,path,maxBytes)~=plan.raw then return nil,"Conflict" end
    elseif not write(s,path,plan.raw) then return nil,"IO" end
    if not write(s,plan.base..".ready","ready:"..tostring(#plan.raw)) then return nil,"IO" end
    if not Clipboard or not Clipboard.setClipboard then return plan,"Archived" end
    local ok,copied=pcall(function() return Clipboard.setClipboard(plan.raw) end)
    return plan,ok and copied~=false and "Copied" or "Archived"
end
function Exchange.step(previous)
    local ok,plan,status=pcall(run,previous)
    if ok then return plan,status end
    return nil,"IO"
end
return Exchange
