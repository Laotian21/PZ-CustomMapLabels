local uiText=require("CML_GlyphFallback").translate
-- Source selectors are keyed by logical map and label key, never Workshop ID.
local Registry=require("CML_Registry")
local Map=require("CML_MapIndex")
local Names=require("CML_MapNames")
local Visibility=require("CML_Visibility")
local Sources={}

local function reset(combo)
    if combo.clear then combo:clear() else combo.options={} end
end

local function signature(win)
    local fields={win.templateId or ""}
    for _,box in ipairs(win.textBoxes) do
        local text=win:readBox(box)
        fields[#fields+1]=#text..":"..text
    end
    local style={}
    for k,v in pairs(win.stylePatch or {}) do style[#style+1]=k.."="..tostring(v) end
    table.sort(style)
    return table.concat(fields,"|").."|"..table.concat(style,",")
end

function Sources.remember(win)
    win.sourceBaseline=signature(win)
    win.switchConfirm=nil
    win.confirmOutside=nil
end

function Sources.maySwitch(win,target)
    local current=signature(win)
    local token=target.."|"..current
    if win.sourceBaseline and current~=win.sourceBaseline and win.switchConfirm~=token then
        win.switchConfirm=token
        win.statusMsg=uiText("UI_CML_Draft_DiscardChanges")
        win.statusIsError=true
        return false
    end
    win.switchConfirm=nil
    return true
end

local function rowsFor(win)
    local cand=win.candidates[win.selectedCandIdx]
    if cand and cand.isCataloged then
        return CustomMapLabels.DebugTool.listMapLabels("mod",win.initX,win.initY,cand.logicalId)
    end
    return {}
end

function Sources.refresh(win)
    local combo=win.labelCombo
    if not combo then return end
    reset(combo)
    win.labelKeys={}
    if not win.selectedCandIdx then
        combo:addOption(uiText("UI_CML_Draft_NotMod"))
        combo:setSelected(1)
        combo:setEnabled(false)
        return
    end
    local selected
    for i,row in ipairs(rowsFor(win)) do
        local name=Registry.singleLine(row.textCn)
        local en=Registry.singleLine(row.textEn)
        if name=="" then name=en elseif en~="" and name~=en then name=name.." / "..en end
        if name=="" then name=row.key end
        if Visibility.get(row.scope,row.id,row.key) then name=uiText("UI_CML_Draft_AlwaysTag").." "..name end
        combo:addOption(name.."  ("..row.x..", "..row.y..")  "..row.key)
        win.labelKeys[i]=row.key
        if win.boundRow and row.id==win.boundRow.id and row.key==win.boundRow.key then selected=i end
    end
    combo:addOption(uiText("UI_CML_Draft_NewChoice"))
    win.labelIndex=selected or (#win.labelKeys+1)
    combo:setSelected(win.labelIndex)
    combo:setEnabled(true)
end

function Sources.choose(win,combo)
    local i=combo.selected
    if i==win.labelIndex or not win.selectedCandIdx then return end
    combo:setSelected(win.labelIndex)
    local key=win.labelKeys[i]
    if not Sources.maySwitch(win,"label:"..(key or "+")) then return end
    if not key then win:onNewLabel();return end
    for _,row in ipairs(rowsFor(win)) do
        if row.key==key then win:loadRow(row,win.selectedCandIdx);return end
    end
    Sources.refresh(win)
    win.statusMsg=uiText("UI_CML_Draft_Stale")
    win.statusIsError=true
end

function Sources.chooseFilter(win,combo)
    win.sourceFilter=win.filterIds[combo.selected]
    win:showList("mod",true)
end

function Sources.filter(win,rows)
    local combo=win.sourceCombo
    if not combo then return rows end
    reset(combo)
    local ids,counts,titles={},{},{}
    for _,row in ipairs(rows) do
        if not counts[row.id] then
            ids[#ids+1]=row.id
            counts[row.id]=0
            titles[row.id]=Names.caption(Names.logical(row.id),row.source)
        end
        counts[row.id]=counts[row.id]+1
    end
    table.sort(ids,function(a,b)
        if titles[a]==titles[b] then return a<b end
        return titles[a]<titles[b]
    end)
    win.filterIds={}
    combo:addOption(uiText("UI_CML_Draft_AllSources").."  ("..#rows..")")
    combo:setSelected(1)
    for i,id in ipairs(ids) do
        combo:addOption(titles[id].."  ("..counts[id]..")")
        win.filterIds[i+1]=id
        if win.sourceFilter==id then combo:setSelected(i+1) end
    end
    if not counts[win.sourceFilter] then win.sourceFilter=nil;return rows end
    local filtered={}
    for _,row in ipairs(rows) do
        if row.id==win.sourceFilter then filtered[#filtered+1]=row end
    end
    return filtered
end

-- Check the terrain of all folders for this map, including lower layers.
-- Unknown ownership or partial enumeration cannot prove a point is outside.
function Sources.check(win,rec)
    if rec.scope~="mod" then return end
    local id=rec.modIds[1]
    local ids={[id]=true}
    local entry=Registry.mods[Registry.modsById[rec.id]]
    if entry then
        local related=false
        for _,alias in ipairs(entry.modIds) do
            local clean=Registry.trimLeadingSlash(alias)
            ids[clean]=true
            if clean==id then related=true end
        end
        for _,cand in ipairs(win.candidates) do
            if cand.modId==id and cand.isCataloged and cand.logicalId==rec.id then related=true end
        end
        if not related then return "WrongId" end
    end
    local j=Map.ensure()
    if not j or j.unresolved then return end
    local entries={}
    for _,m in ipairs(j.maps) do
        if ids[m.modId] then
            if not m.lots or m.ambiguous or m.issue then return end
            entries[#entries+1]=m
        end
    end
    if #entries>0 and not Map.scopeContains(entries,rec.label.x,rec.label.y) then
        return "WrongMap",Map.revision()
    end
end

return Sources
