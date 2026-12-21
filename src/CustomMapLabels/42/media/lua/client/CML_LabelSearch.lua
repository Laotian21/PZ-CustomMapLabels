-- Search indices live only as long as the source list. Display strings and
-- row identities remain untouched. Lua 5.1 uses UTF-8, Kahlua uses UTF-16.
local Registry=require("CML_Registry")
local Names=require("CML_MapNames")
local Search={}
local utf16=pcall(string.char,256)
local readings
local function digit(n) return n<=57 and n-48 or n-87 end
local function reading(cp,nextCp)
    if cp<19968 or cp>40959 then return nil end
    -- Common place-name readings differ from the isolated character.
    if cp==37325 and nextCp==24198 then return "chong" end
    if cp==38271 and nextCp and nextCp~=32773 then return "chang" end
    if cp==34892 and nextCp==19994 then return "hang" end
    if not readings then readings=require("CML_PinyinData") end
    local offset=cp-19968
    local block=readings.blocks[math.floor(offset/256)+1]
    local i=offset%256*2+1
    local index=digit(block:byte(i))*36+digit(block:byte(i+1))
    local s=readings.syllables[index+1]
    if s~="" then return s end
end
local function code(s,i)
    if i>#s then return nil,i end
    local n=s:byte(i)
    if not n or utf16 or n<128 then return n,i+1 end
    if n>=224 and n<240 and i+2<=#s then
        return (n-224)*4096+(s:byte(i+1)%64)*64+s:byte(i+2)%64,i+3
    end
    return -1,i+(n>=240 and 4 or 2)
end
local function roman(s)
    local full,initials={},{}
    local i,previous=1,nil
    while i<=#s do
        local n,after=code(s,i)
        local p
        if n>=19968 and n<=40959 then
            p=reading(n,code(s,after))
            if previous==38134 and n==34892 then p="hang" end
        elseif n>=48 and n<=57 or n>=97 and n<=122 then
            p=s:sub(i,i)
        end
        if p then
            full[#full+1]=p
            initials[#initials+1]=p:sub(1,1)
        end
        i,previous=after,n
    end
    return table.concat(full),table.concat(initials)
end
local function clean(value)
    return (Registry.singleLine(value):lower():gsub("[%s_%-%.%,/\\%(%)]+",""))
end
local function add(list,value)
    if value and value~="" then
        local text=clean(value)
        if text~="" then list[#list+1]=text end
    end
end
function Search.record(row)
    local names,meta={},{}
    add(names,row.textCn);add(names,row.textEn)
    add(names,row.name);add(names,row.title)
    add(names,row.mapName)
    if row.base then add(names,row.base.cn);add(names,row.base.en) end
    add(meta,row.key);add(meta,row.id);add(meta,row.source)
    add(meta,row.logicalId);add(meta,row.modId);add(meta,row.dir);add(meta,row.workshopId)
    if row.x and row.y then
        add(meta,row.x);add(meta,row.y)
        add(meta,tostring(row.x)..","..tostring(row.y))
    end
    if row.scope=="mod" or row.logicalId then
        local entry=Registry.mods[Registry.modsById[row.logicalId or row.id]]
        if entry then
            if not row.mapName then add(names,Names.logical(entry.id)) end
            add(meta,entry.workshopId)
            for _,id in ipairs(entry.modIds or {}) do add(meta,id) end
        end
    end
    return {row=row,names=names,meta=table.concat(meta," ")}
end
local function score(record,q)
    local best=7
    for _,v in ipairs(record.names) do
        local at=v:find(q,1,true)
        if at then
            if v==q then return 1 end
            best=math.min(best,at==1 and 2 or 3)
        end
    end
    if best<7 then return best end
    if q:find("^[a-z0-9]+$") then
        if not record.py then
            local full,initials={},{}
            for _,v in ipairs(record.names) do
                if v:find("[^ -~]") then
                    local p,s=roman(v)
                    full[#full+1],initials[#initials+1]=p,s
                end
            end
            record.py,record.abbr=table.concat(full," "),table.concat(initials," ")
        end
        if record.py:find(q,1,true) then return 4 end
        if record.abbr:find(q,1,true) then return 5 end
    end
    if record.meta:find(q,1,true) then return 6 end
    return 7
end
-- Rows already have a deterministic distance/source order. Stable buckets
-- keep that order for equally good matches without sorting on each keystroke.
function Search.filter(rows,query,index)
    local q=clean(query)
    if q=="" then return rows end
    local groups={{},{},{},{},{},{}}
    local parts={}
    for word in tostring(query):gmatch("%S+") do add(parts,word) end
    for _,row in ipairs(rows) do
        local record=index[row]
        if not record then record=Search.record(row);index[row]=record end
        local rank=score(record,q)
        if rank==7 and #parts>1 then
            rank=1
            for _,word in ipairs(parts) do
                rank=math.max(rank,score(record,word))
                if rank==7 then break end
            end
        end
        local bucket=groups[rank]
        if bucket then bucket[#bucket+1]=row end
    end
    local hits={}
    for _,group in ipairs(groups) do
        for _,row in ipairs(group) do hits[#hits+1]=row end
    end
    return hits
end

return Search
