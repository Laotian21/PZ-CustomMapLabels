-- UI labels only. Never feed translated strings back into coverage,
-- directory lookup, storage keys or draft source IDs.
local Registry=require("CML_Registry")
local Names={}

local function translated(key)
    local pair=CustomMapLabels.Engine and CustomMapLabels.Engine.buildNames[key]
    local text=pair and CustomMapLabels.Engine.localDraftName(pair)
    if not text and getTextOrNull then text=getTextOrNull(key) end
    if text and text~=key and text~="" then return Registry.singleLine(text) end
end

function Names.logical(id)
    if not id then return nil end
    local title=translated("UI_CML_MapName_"..id)
    if title then return title end
    -- External registrations and newly authored maps may lack a UI key.
    -- Never name a multi-town map after an arbitrary child label.
    local entry=Registry.mods[Registry.modsById[id]]
    local town
    for _,label in ipairs(entry and entry.labels or {}) do
        if label.type=="Town" then
            if town then return nil end
            town=label
        end
    end
    if town and town.key then
        local engine=CustomMapLabels.Engine
        return (engine and engine.getDraftDisplayText(town.key)) or translated(town.key)
    end
end

function Names.directory(dir,modId,ambiguous)
    if dir=="Muldraugh, KY" then return translated("UI_CML_Coverage_BaseMap") or dir end
    if ambiguous or not modId then return dir end
    local id=Registry.trimLeadingSlash(modId)
    local logical
    for _,entry in ipairs(Registry.mods) do
        for _,alias in ipairs(entry.modIds) do
            if Registry.trimLeadingSlash(alias)==id then
                if logical and logical~=entry.id then return dir end
                logical=entry.id
            end
        end
    end
    return Names.logical(logical) or dir
end

function Names.caption(name,raw)
    if not name or name=="" or name==raw then return raw end
    return name.." / "..raw
end

return Names
