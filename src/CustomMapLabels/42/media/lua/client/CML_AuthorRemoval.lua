-- Deletion is an explicit author operation. The queue contains a frozen
-- before-image, never a key-only request or an alias/workshop lookup.
local Registry=require("CML_Registry")
local Engine=require("CML_Engine")
local Removal={}
local fields={"key","x","y","type","scale","rotation","anchorX","anchorY","minZoom","maxZoom",
    "r","g","b","a","matchPerspective","applyZoom","layerID","userDefined"}

local function owners(scope)
    if scope=="mod" then return Registry.mods end
    if scope=="extra" then return Registry.vanillaGroups end
    return {}
end

local function snapshot(label,esc,read)
    local parts={}
    for _,k in ipairs(fields) do
        local v=label[k]
        if v~=nil then
            if type(v)=="string" then v=esc(v)
            elseif type(v)=="boolean" or type(v)=="number" then v=tostring(v)
            else return end
            parts[#parts+1]=esc(k)..":"..v
        end
    end
    local en,cn=read(label,"en"),read(label,"cn")
    if en=="" or cn=="" then return end
    parts[#parts+1]='"text":{"cn":'..esc(cn)..',"en":'..esc(en)..'}'
    return "{"..table.concat(parts,",").."}"
end

function Removal.plan(row,esc,read)
    if not row or not row.key or not row.rawLabel then return end
    local label,group,index,sourceKey
    if row.scope=="vanilla" then
        local site=Engine.vanillaSites[row.id]
        if not site or not site.override or not Engine.activeSites[row.id] then return end
        label,sourceKey=site.override,site.sourceKey
    else
        for _,entry in ipairs(owners(row.scope)) do
            if entry.id==row.id then
                for i,item in ipairs(entry.labels) do
                    if item.key==row.key then
                        if label then return end
                        label,group,index=item,entry,i
                    end
                end
            end
        end
    end
    if not label or row.rawLabel~=label or label.key~=row.key or label.x~=row.x or label.y~=row.y then return end
    if read(label,"cn")~=row.textCn or read(label,"en")~=row.textEn then return end
    local before=snapshot(label,esc,read)
    if not before then return end
    local shared,names=0,0
    local function count(item)
        if item.key==label.key then shared=shared+1 end
        if read(item,"cn")==row.textCn or read(item,"en")==row.textEn then names=names+1 end
    end
    for _,scope in ipairs({"mod","extra"}) do
        for _,entry in ipairs(owners(scope)) do
            for i,item in ipairs(entry.labels) do
                if entry~=group or index~=i then count(item) end
            end
        end
    end
    -- A built-in rewrite or a native source may still need this translation.
    if Registry.isRewriteKey(label.key) then shared=shared+1 end
    for id,site in pairs(Engine.vanillaSites) do
        if row.scope~="vanilla" or id~=row.id then
            if site.override then
                count(site.override)
                if site.sourceKey==label.key then shared=shared+1 end
            else count({key=site.sourceKey}) end
        end
    end
    local last=group and #group.labels==1 or false
    local raw='{"action":"deleteLabel","scope":'..esc(row.scope)..',"id":'..esc(row.id)..
        ',"last":'..tostring(last)..',"before":'..before
    if sourceKey then raw=raw..',"sourceKey":'..esc(sourceKey) end
    return {raw=raw.."}",row=row,group=group,index=index,last=last,shared=shared,names=names}
end

function Removal.confirm(old,esc,read,write,ui)
    local now=Removal.plan(old.row,esc,read)
    if not now or now.raw~=old.raw or now.shared~=old.shared or now.names~=old.names then
        return false,"UI_CML_Remove_Stale"
    end
    local ok,err=write(now.raw)
    if not ok then return false,err end
    local row=now.row
    if now.group then table.remove(now.group.labels,now.index)
    else Engine.vanillaSites[row.id].override=nil end
    if now.shared==0 then Engine.setDraftTranslation(row.key,nil,nil) end
    Engine.markDirty(false)
    local synced=Engine.sync(ui)
    return true,synced and "UI_CML_Remove_Done" or "UI_CML_Draft_SyncFailed"
end

return Removal
