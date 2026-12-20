-- Keep provider identity independent of translated labels and combo indices.
local uiText=require("CML_GlyphFallback").translate
local Choices={}
local function copy(value)
    if type(value)~="table" then return value end
    local result={}
    for k,v in pairs(value) do result[k]=copy(v) end
    return result
end
function Choices.same(a,b)
    return a~=nil and b~=nil and a.id==b.id and a.version==b.version and a.basePreset==b.basePreset
end
function Choices.key(row)
    return row.id.."|"..tostring(row.version or 0).."|"..row.basePreset
end
function Choices.list()
    local rows={}
    for _,id in ipairs({"obsidian","atlas_dark","atlas_light","stealth"}) do
        rows[#rows+1]={id=id,basePreset=id,nameKey="UI_CML_Theme_"..id}
    end
    local Theme=require("CML_Theme")
    local list=Theme.listPresets or Theme.communityPresets
    for _,d in ipairs(list and list() or {}) do
        rows[#rows+1]={id=d.id,basePreset=d.basePreset,version=d.version,nameKey=d.nameKey,
            density=d.density,sourceProfiles=copy(d.sourceProfiles)}
    end
    return rows
end
function Choices.current(base,ref,rows)
    local row={basePreset=base,id=ref and ref.id or base,version=ref and ref.version or nil}
    for _,candidate in ipairs(rows or Choices.list()) do
        if Choices.same(row,candidate) then return candidate end
    end
    row.unavailable=true
    return row
end
function Choices.label(row)
    if row.unavailable then
        if getText then return uiText("UI_CML_Theme_UnavailableVersion",row.id,tostring(row.version)) end
        return row.id
    end
    local key=row.nameKey
    if not getText or not key then return row.id end
    if row.version and getTextOrNull and not getTextOrNull(key) then return row.id end
    local value=uiText(key)
    if not value or value=="" or value==key then return row.id end
    return value
end
function Choices.dto(row)
    local d={basePreset=row.basePreset}
    if row.version then d.community={id=row.id,version=row.version} end
    return d
end
function Choices.applyDefaults(row,draft)
    if not row.unavailable then
        if row.density then draft.density=row.density end
        if row.sourceProfiles then draft.sourceProfiles=copy(row.sourceProfiles) end
    end
    return draft
end
function Choices.next(row)
    local rows=Choices.list()
    for i,v in ipairs(rows) do
        if Choices.same(row,v) then return rows[i%#rows+1] end
    end
    return rows[1]
end
return Choices
