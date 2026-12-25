-- Local canvas export files (canvas_exports/*.json) and read-only cross-save
-- canvas discovery (canvas/*.scope.a/.b). Strictly isolated from packs/*.json
-- Label Packs: never writes to packs/ and never mutates other saves' files.
local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Export=require("CML_CanvasExport")
local Share=require("CML_CanvasShare")
local Coverage=require("CML_CoverageStore")
local Files={}

Files.EXPORT_DIR="canvas_exports"
Files.CANVAS_DIR="canvas"
Files.MAX_SCAN=128
Files.FOLDER_HINT="Zomboid/mod_storage/custommaplabels_packs/canvas_exports"

local LIMIT=5*(Model.MAX_CHARS or 1048576)+32768
local customBackend=nil

local WIN_RESERVED={
    CON=true,PRN=true,AUX=true,NUL=true,
    COM1=true,COM2=true,COM3=true,COM4=true,COM5=true,COM6=true,COM7=true,COM8=true,COM9=true,
    LPT1=true,LPT2=true,LPT3=true,LPT4=true,LPT5=true,LPT6=true,LPT7=true,LPT8=true,LPT9=true,
}

function Files.setBackend(backend) customBackend=backend end
function Files.resetBackend() customBackend=nil end
function Files.exportFolderHint() return Files.FOLDER_HINT end

local function backend()
    if customBackend then return customBackend end
    if type(getModStorage)~="function" then return nil,"ModStorage unavailable" end
    local ok,ms=pcall(getModStorage)
    if not ok or not ms or not ms.reader or not ms.exists then return nil,"ModStorage unavailable" end
    return ms
end

local function listEntries(ms,dir)
    if not ms or not ms.list then return nil,"ModStorage list unavailable" end
    local ok,raw=pcall(function() return ms:list(dir) end)
    if not ok then return nil,tostring(raw) end
    if raw==nil then return {} end
    local out={}
    local okJava,isJava=pcall(function()
        return (type(raw)=="userdata" or type(raw)=="table") and raw.size~=nil and raw.get~=nil
    end)
    if okJava and isJava then
        local okN,n=pcall(function() return raw:size() end)
        if not okN or type(n)~="number" then return nil,"directory list size failed" end
        for i=0,math.min(n,Files.MAX_SCAN*4)-1 do
            local okV,v=pcall(function() return raw:get(i) end)
            if okV and type(v)=="string" then out[#out+1]=v end
        end
        return out
    end
    if type(raw)=="table" then
        for _,v in ipairs(raw) do
            if type(v)=="string" then out[#out+1]=v end
        end
        return out
    end
    return {}
end

local function readBounded(ms,relPath,limit)
    local okE,exists=pcall(ms.exists,ms,relPath)
    if not okE or exists~=true then return nil,"not_found" end
    local okR,reader=pcall(ms.reader,ms,relPath)
    if not okR or not reader then return nil,"read_failed" end
    local lines,total,truncated={},0,false
    local okLoop=pcall(function()
        while true do
            local line=reader:readLine()
            if line==nil then break end
            total=total+#line+(#lines>0 and 1 or 0)
            if total>limit then truncated=true;break end
            lines[#lines+1]=line
        end
    end)
    if reader.close then pcall(reader.close,reader) end
    if not okLoop then return nil,"read_failed" end
    if truncated then return nil,"too_large" end
    return table.concat(lines,"\n")
end

local function writeVerified(ms,relPath,content)
    if not ms.writer then return false,"writer_unavailable" end
    local okW,writer=pcall(ms.writer,ms,relPath)
    if not okW or not writer then return false,"write_open_failed" end
    local wrote=pcall(writer.write,writer,content)
    local closed=not writer.close or pcall(writer.close,writer)
    if not wrote or not closed then return false,"write_failed" end
    local verify=readBounded(ms,relPath,math.max(#content+64,Share.MAX_CHARS))
    if verify~=content then return false,"verify_failed" end
    return true
end

function Files.isSafeFilename(name)
    if type(name)~="string" or #name==0 or #name>120 then return false end
    if name:find("[/\\:]") or name:find("%.%.",1,false) or name:find("%c") then return false end
    if not name:lower():match("%.json$") then return false end
    local stem=name:sub(1,-6):upper()
    local base=stem:match("^([^%.]+)") or stem
    if base=="" or WIN_RESERVED[base] then return false end
    return true
end

function Files.sanitizeName(raw)
    local stem=type(raw)=="string" and raw or "canvas_export"
    if stem:lower():sub(-5)==".json" then stem=stem:sub(1,-6) end
    stem=stem:gsub("[^A-Za-z0-9_%-]","_"):gsub("_+","_"):gsub("^_+",""):gsub("_+$","")
    if stem=="" then stem="canvas_export" end
    if WIN_RESERVED[stem:upper()] then stem="cml_"..stem end
    if #stem>96 then stem=stem:sub(1,96) end
    local fname=stem..".json"
    if not Files.isSafeFilename(fname) then return nil,"invalid_filename" end
    return fname
end

local function timeTag()
    if type(os)=="table" and type(os.date)=="function" then
        local ok,s=pcall(os.date,"%m%d_%H%M")
        if ok and type(s)=="string" and s:match("^[0-9_]+$") then return s end
    end
    if type(getTimestampMs)=="function" then
        local ok,ms=pcall(getTimestampMs)
        if ok and type(ms)=="number" then return string.format("%.0f",ms%100000000) end
    end
    return "backup"
end

function Files.defaultExportName()
    local ctx=Coverage.context()
    local world=ctx and ctx.scope and ctx.scope.world or "board"
    local rawPrefix=world.."_"..timeTag()
    local base=Files.sanitizeName(rawPrefix) or ("canvas_"..timeTag()..".json")
    local ms=backend()
    if not ms then return base end
    local stem=base:sub(1,-6)
    local candidate=base
    for i=2,99 do
        local ok,exists=pcall(ms.exists,ms,Files.EXPORT_DIR.."/"..candidate)
        if not ok or exists~=true then return candidate end
        candidate=stem:sub(1,88).."_"..tostring(i)..".json"
    end
    return candidate
end

-- Save a pure canvas share JSON (never accepts combined packJson payloads).
function Files.saveExport(text,filename,overwrite)
    if type(text)~="string" or #text==0 or #text>Share.MAX_CHARS then return false,"invalid_payload" end
    local decoded,err=Share.decode(text)
    if not decoded or not decoded.doc or decoded.packJson~=nil then
        return false,err or "not_pure_canvas"
    end
    local ms,berr=backend()
    if not ms then return false,berr end
    local fname,ferr=Files.sanitizeName(filename or Files.defaultExportName())
    if not fname then return false,ferr end
    local rel=Files.EXPORT_DIR.."/"..fname
    if not overwrite then
        local okE,exists=pcall(ms.exists,ms,rel)
        if okE and exists==true then return false,"exists",fname end
    end
    local ok,werr=writeVerified(ms,rel,text)
    if not ok then return false,werr end
    return true,fname
end

function Files.listExports()
    local ms,berr=backend()
    if not ms then return nil,berr end
    local rawList,lerr=listEntries(ms,Files.EXPORT_DIR)
    if not rawList then return nil,lerr end
    local seen,names={},{}
    for _,entry in ipairs(rawList) do
        local cleaned=entry:gsub("^"..Files.EXPORT_DIR.."[/\\]","")
        if Files.isSafeFilename(cleaned) and not seen[cleaned] then
            seen[cleaned]=true
            names[#names+1]=cleaned
        end
    end
    table.sort(names,function(a,b) return a>b end)
    local out={}
    for i=1,math.min(#names,Files.MAX_SCAN) do
        local fname=names[i]
        local rel=Files.EXPORT_DIR.."/"..fname
        local raw,rerr=readBounded(ms,rel,Share.MAX_CHARS)
        if not raw then
            out[#out+1]={filename=fname,valid=false,reason=rerr or "read_failed"}
        else
            local okD,decoded=pcall(Share.decode,raw)
            if okD and decoded and decoded.doc and decoded.packJson==nil then
                out[#out+1]={
                    filename=fname,
                    valid=true,
                    size=#raw,
                    boardId=decoded.source and decoded.source.boardId or decoded.doc.boardId,
                    itemCount=#(decoded.doc.items or {}),
                    layerCount=#(decoded.doc.layers or {}),
                }
            else
                out[#out+1]={filename=fname,valid=false,size=#raw,reason="not_canvas"}
            end
        end
    end
    return out
end

function Files.readExport(filename)
    if not Files.isSafeFilename(filename) then return nil,"invalid_filename" end
    local ms,berr=backend()
    if not ms then return nil,berr end
    local raw,rerr=readBounded(ms,Files.EXPORT_DIR.."/"..filename,Share.MAX_CHARS)
    if not raw then return nil,rerr end
    local decoded,derr=Share.decode(raw)
    if not decoded or not decoded.doc or decoded.packJson~=nil then
        return nil,derr or "not_canvas"
    end
    return raw,decoded
end

function Files.deleteExport(filename)
    if not Files.isSafeFilename(filename) then return false,"invalid_filename" end
    local ms,berr=backend()
    if not ms or not ms.delete then return false,berr or "delete_unavailable" end
    local rel=Files.EXPORT_DIR.."/"..filename
    local ok,res=pcall(ms.delete,ms,rel)
    if not ok or res==false then return false,"delete_failed" end
    return true
end

-- Pure read-only slot decoder for other saves' canvas/*.scope.a/.b files.
local function restoreFollow(doc,follow)
    if type(follow)~="table" or Json.getContainerType(follow)~="array" or #follow==0 then return true end
    local byId={}
    for _,item in ipairs(doc.items or {}) do byId[item.id]=item end
    for _,itemId in ipairs(follow) do
        local item=byId[itemId]
        if item and (item.kind=="text" or item.kind=="note") and type(item.style)=="table" then
            item.style.fontId="@follow";item.style.fontVersion=1
        end
    end
    return true
end

local function unpackReadOnlySlot(raw)
    local ok,rec=pcall(Json.decode,raw,{maxDepth=12,maxLength=LIMIT})
    if not ok or type(rec)~="table" or type(rec.payload)~="string" or type(rec.scope)~="string" then return nil end
    local gen=tonumber(rec.generation)
    if not gen or gen<1 or gen~=math.floor(gen) then return nil end
    local okDoc,doc=pcall(Model.decode,rec.payload)
    if not okDoc or not doc then return nil end
    if type(rec.follow)=="table" then pcall(restoreFollow,doc,rec.follow) end
    return {generation=gen,doc=doc,scopeRaw=rec.scope}
end

local function parseScopeMeta(scopeRaw,isAccount)
    local ok,obj=pcall(Json.decode,scopeRaw,{maxDepth=6,maxLength=4096})
    if not ok or type(obj)~="table" then return nil end
    if isAccount then
        if type(obj.world)~="string" or type(obj.account)~="string" then return nil end
        local okW,wObj=pcall(Json.decode,obj.world,{maxDepth=4,maxLength=2048})
        if not okW or type(wObj)~="table" or type(wObj.world)~="string" then return nil end
        return {
            mode=tostring(wObj.mode or ""),
            world=wObj.world,
            host=type(wObj.host)=="string" and wObj.host or nil,
            port=type(wObj.port)=="string" and wObj.port or nil,
            account=obj.account,
            steam=obj.steam,
            isMultiplayer=true,
        }
    end
    if type(obj.world)~="string" then return nil end
    return {
        mode=tostring(obj.mode or ""),
        world=obj.world,
        host=type(obj.host)=="string" and obj.host or nil,
        isMultiplayer=type(obj.host)=="string" and obj.host~="",
    }
end

local function currentSaveBase()
    local ctx=Coverage.context()
    if not ctx or type(ctx.file)~="string" or type(ctx.key)~="string" then return nil end
    if not ctx.scope.host then return "world_"..ctx.file..".scope" end
    local ok,name,steam=pcall(Coverage.localAccount)
    if not ok or not name then return nil end
    local key=Json.encode({world=ctx.key,account=name,steam=steam})
    if not key then return nil end
    return "account_"..Coverage.scopeFile(key)..".scope"
end

local function isSafeScopeBase(base)
    return type(base)=="string" and (base:match("^world_[0-9_]+%.scope$")~=nil or base:match("^account_[0-9_]+%.scope$")~=nil)
end

local function loadBestSaveSlot(ms,base)
    if not isSafeScopeBase(base) then return nil,"invalid_save_base" end
    local best=nil
    for _,suf in ipairs({".a",".b"}) do
        local raw=readBounded(ms,Files.CANVAS_DIR.."/"..base..suf,LIMIT)
        if raw then
            local slot=unpackReadOnlySlot(raw)
            if slot and (not best or slot.generation>best.generation) then best=slot end
        end
    end
    if not best then return nil,"no_valid_snapshot" end
    return best
end

function Files.listOtherSaves()
    local ms,berr=backend()
    if not ms then return nil,berr end
    local rawList,lerr=listEntries(ms,Files.CANVAS_DIR)
    if not rawList then return nil,lerr end
    local curBase=currentSaveBase()
    local okAcc,localName,localSteam=pcall(Coverage.localAccount)
    local hasLocalAccount=okAcc and type(localName)=="string" and localName~=""
    local seen,bases={},{}
    for _,entry in ipairs(rawList) do
        local cleaned=entry:gsub("^"..Files.CANVAS_DIR.."[/\\]","")
        local base=cleaned:match("^(world_[0-9_]+%.scope)%.[ab]$")
            or cleaned:match("^(account_[0-9_]+%.scope)%.[ab]$")
        if base and base~=curBase and not seen[base] then
            seen[base]=true
            bases[#bases+1]=base
        end
    end
    table.sort(bases)
    local out={}
    for i=1,math.min(#bases,Files.MAX_SCAN) do
        local base=bases[i]
        local isAccount=base:sub(1,8)=="account_"
        local slot=loadBestSaveSlot(ms,base)
        if slot and slot.doc and #(slot.doc.items or {})>0 then
            local meta=parseScopeMeta(slot.scopeRaw,isAccount)
            if meta then
                -- Only expose multiplayer boards belonging to the active local account.
                local allowed=not isAccount or (hasLocalAccount and meta.account==localName and meta.steam==localSteam)
                if allowed then
                    local title=meta.world
                    if meta.isMultiplayer and meta.host then title=meta.host.." / "..meta.world
                    elseif meta.mode~="" then title=meta.world.." ("..meta.mode..")" end
                    out[#out+1]={
                        base=base,
                        title=title,
                        world=meta.world,
                        mode=meta.mode,
                        host=meta.host,
                        isMultiplayer=meta.isMultiplayer==true,
                        boardId=slot.doc.boardId,
                        itemCount=#(slot.doc.items or {}),
                        layerCount=#(slot.doc.layers or {}),
                        generation=slot.generation,
                    }
                end
            end
        end
    end
    table.sort(out,function(a,b)
        if a.itemCount~=b.itemCount then return a.itemCount>b.itemCount end
        return a.title<b.title
    end)
    return out
end

-- Read another save's winning canvas snapshot read-only and wrap it into a pure
-- canvas Share envelope (packJson=nil) so it goes straight through ShareUI's
-- preview, deduplication receipts, layer filters, and rollback-safe commit.
function Files.readOtherSave(base)
    if not isSafeScopeBase(base) then return nil,"invalid_save_base" end
    if base==currentSaveBase() then return nil,"same_save" end
    local ms,berr=backend()
    if not ms then return nil,berr end
    local slot,serr=loadBestSaveSlot(ms,base)
    if not slot or not slot.doc then return nil,serr or "no_valid_snapshot" end
    local isAccount=base:sub(1,8)=="account_"
    local meta=parseScopeMeta(slot.scopeRaw,isAccount)
    if not meta then return nil,"invalid_scope" end
    if isAccount then
        local okAcc,localName,localSteam=pcall(Coverage.localAccount)
        if not okAcc or localName~=meta.account or localSteam~=meta.steam then
            return nil,"account_mismatch"
        end
    end
    local doc=slot.doc
    if #(doc.items or {})==0 then return nil,"empty_board" end
    local allLayers={}
    for _,l in ipairs(doc.layers or {{id="default"}}) do allLayers[l.id]=true end
    local out,report=Export.makeDocument(doc,nil,{fullMap=true,includeHidden=true,layerIds=allLayers})
    if not out or not report then return nil,report or "export_failed" end
    local raw,eerr=Share.encode(out,report.source,nil)
    if not raw then return nil,eerr or "encode_failed" end
    local decoded,derr=Share.decode(raw)
    if not decoded or not decoded.doc or decoded.packJson~=nil then
        return nil,derr or "decode_failed"
    end
    return raw,decoded
end

return Files
