-- CustomMapLabels v3.0 -- Registry & Public Extension API
-- Third-party map mods can call CustomMapLabels.registerMod / registerTemplate / registerVanillaGroup / registerRewrite.

local TemplatesData = require("generated/CML_TemplatesData")
local ModLabelsData = require("generated/CML_ModLabelsData")
local VanillaData = require("generated/CML_VanillaData")
local VanillaRewritesData = require("generated/CML_VanillaRewritesData")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

CML.VERSION = "3.0.0"

-- One isolated registry for each build. Existing consumers retain the
-- live facade, including previously captured registration functions.
local function newRegistry()
    local Registry = {}
    Registry.templates = {}
    Registry.resolvedTemplates = {}
    Registry.mods = {}
    Registry.modsById = {}
    Registry.vanillaGroups = {}
    Registry.vanillaGroupsById = {}
    Registry.rewritesExact = {}
    Registry.rewritesNormalized = {}
    Registry.rewriteDefaultSource = {}
    Registry.rewriteKeys = {}
    Registry.retiredSources = {}

    function Registry.normalizeModId(modId)
        if type(modId) ~= "string" then
            return ""
        end
        return modId:gsub("[^%w]", ""):lower()
    end

    function Registry.trimLeadingSlash(modId)
        if type(modId) ~= "string" then
            return ""
        end
        return (modId:gsub("^\\+", ""))
    end

    -- Compact captions only. Preserve line breaks in stored map labels.
    function Registry.singleLine(text)
        local s = tostring(text or "")
        s = s:gsub("<%s*[Bb][Rr]%s*/?%s*>", " "):gsub("<[Ll][Ii][Nn][Ee]>", " ")
        s = s:gsub("\\[rn]", " "):gsub("%s+", " ")
        return (s:gsub("^ ", ""):gsub(" $", ""))
    end

    function Registry.normalizeSourceText(text)
        if type(text) ~= "string" then
            return ""
        end
        local s = text:gsub("<[Bb][Rr]%s*/?>", " ")
        s = s:gsub("%s+", " ")
        s = s:gsub("^%s+", ""):gsub("%s+$", "")
        return s:lower()
    end

    function Registry.generateHeuristicKey(text)
        if type(text) ~= "string" or text == "" then
            return nil
        end
        local processed = text:gsub("<[Bb][Rr]%s*/?>", " ")
        local sanitized = processed:gsub("[^%w%s]", ""):gsub("%s+", "")
        if sanitized == "" then
            return nil
        end
        return "MapLabel_" .. sanitized
    end

    local function notifyDirty()
        if Registry==CML.Registry and CML.markDirty then
            CML.markDirty(false)
        end
    end

    function Registry.registerTemplate(name, def)
        if type(name) ~= "string" or name == "" or type(def) ~= "table" then
            return false
        end
        Registry.templates[name] = def
        Registry.resolvedTemplates = {}
        notifyDirty()
        return true
    end

    function Registry.resolveTemplate(name)
        if type(name) ~= "string" or name == "" then
            return nil
        end
        if Registry.resolvedTemplates[name] ~= nil then
            return Registry.resolvedTemplates[name] or nil
        end

        local chain = {}
        local visited = {}
        local current = name
        while current do
            if visited[current] then
                print("[CustomMapLabels] Warning: circular template inheritance at '" .. tostring(current) .. "'")
                Registry.resolvedTemplates[name] = false
                return nil
            end
            local tpl = Registry.templates[current]
            if not tpl then
                Registry.resolvedTemplates[name] = false
                return nil
            end
            visited[current] = true
            table.insert(chain, tpl)
            current = tpl.inherits
        end

        local resolved = {}
        for i = #chain, 1, -1 do
            for k, v in pairs(chain[i]) do
                if k ~= "inherits" then
                    resolved[k] = v
                end
            end
        end

        Registry.resolvedTemplates[name] = resolved
        return resolved
    end

    function Registry.buildLabelProps(conciseLabel)
        if type(conciseLabel) ~= "table" then
            return nil
        end
        local tpl = Registry.resolveTemplate(conciseLabel.type or "POI")
        local full = {}
        if tpl then
            for k, v in pairs(tpl) do
                full[k] = v
            end
        end
        for k, v in pairs(conciseLabel) do
            full[k] = v
        end
        full.category = full.category or (tpl and tpl.category) or "POI"
        return full
    end

    function Registry.registerMod(entry)
        if type(entry) ~= "table" or type(entry.labels) ~= "table" then
            return false
        end

        local modIds = {}
        if type(entry.modIds) == "table" then
            for _, id in ipairs(entry.modIds) do
                if type(id) == "string" and id ~= "" then
                    table.insert(modIds, Registry.trimLeadingSlash(id))
                end
            end
        elseif type(entry.modId) == "string" and entry.modId ~= "" then
            table.insert(modIds, Registry.trimLeadingSlash(entry.modId))
        end

        if #modIds == 0 then
            return false
        end

        local logicalId = entry.id or Registry.normalizeModId(modIds[1])
        local normalizedEntry = {
            id = logicalId,
            workshopId = entry.workshopId,
            modIds = modIds,
            labels = entry.labels,
        }

        local existingIdx = Registry.modsById[logicalId]
        if existingIdx then
            Registry.mods[existingIdx] = normalizedEntry
        else
            table.insert(Registry.mods, normalizedEntry)
            Registry.modsById[logicalId] = #Registry.mods
        end

        notifyDirty()
        return true
    end

    function Registry.registerVanillaGroup(groupId, labels, defaultEnabled)
        if type(groupId) ~= "string" or groupId == "" or type(labels) ~= "table" then
            return false
        end
        local groupEntry = {
            id = groupId,
            defaultEnabled = defaultEnabled ~= false,
            labels = labels,
        }
        local existingIdx = Registry.vanillaGroupsById[groupId]
        if existingIdx then
            Registry.vanillaGroups[existingIdx] = groupEntry
        else
            table.insert(Registry.vanillaGroups, groupEntry)
            Registry.vanillaGroupsById[groupId] = #Registry.vanillaGroups
        end
        notifyDirty()
        return true
    end

    function Registry.registerRewrite(sources, key)
        if type(key) ~= "string" or key == "" then
            return false
        end
        local sourceList = type(sources) == "table" and sources or { sources }
        local registeredAny = false
        for _, src in ipairs(sourceList) do
            if type(src) == "string" and src ~= "" then
                Registry.rewritesExact[src] = key
                local norm = Registry.normalizeSourceText(src)
                if norm ~= "" then
                    Registry.rewritesNormalized[norm] = key
                end
                if not Registry.rewriteDefaultSource[key] then
                    Registry.rewriteDefaultSource[key] = src
                end
                registeredAny = true
            end
        end
        if registeredAny then
            Registry.rewriteKeys[key] = true
            notifyDirty()
        end
        return registeredAny
    end

    function Registry.findRewriteKey(rawText)
        if type(rawText) ~= "string" or rawText == "" then
            return nil
        end

        local exact = Registry.rewritesExact[rawText]
        if exact then
            return exact
        end

        local norm = Registry.normalizeSourceText(rawText)
        local byNorm = Registry.rewritesNormalized[norm]
        if byNorm then
            return byNorm
        end

        -- B42 still caches old MapLabel translations after a data-only
        -- refresh. Never resurrect a removed explicit source by guessing.
        if Registry.retiredSources[norm] then return nil end
        -- Case-preserving fallback for third-party map mods with hardcoded English labels
        local heuristic = Registry.generateHeuristicKey(rawText)
        if heuristic and getTextOrNull and getTextOrNull(heuristic) then
            return heuristic
        end

        return nil
    end

    function Registry.getDefaultSourceForRewrite(key)
        return Registry.rewriteDefaultSource[key]
    end

    function Registry.isRewriteKey(key)
        return Registry.rewriteKeys[key] == true
    end

    function Registry.getAllManagedKeys()
        local exact = {}
        local lower = {}

        local function collect(labels)
            for _, lbl in ipairs(labels) do
                if type(lbl.key) == "string" and lbl.key ~= "" then
                    exact[lbl.key] = true
                    lower[lbl.key:lower()] = lbl.key
                end
            end
        end

        for _, modEntry in ipairs(Registry.mods) do
            collect(modEntry.labels)
        end
        for _, grp in ipairs(Registry.vanillaGroups) do
            collect(grp.labels)
        end

        return exact, lower
    end
    return Registry
end

local Registry=newRegistry()
local fields={}
for k,v in pairs(Registry) do if type(v)=="table" then fields[#fields+1]=k end end

-- Bootstrap built-in generated datasets
if type(TemplatesData) == "table" then
    for name, def in pairs(TemplatesData) do
        Registry.registerTemplate(name, def)
    end
end

if type(ModLabelsData) == "table" then
    for _, entry in ipairs(ModLabelsData) do
        Registry.registerMod(entry)
    end
end

if type(VanillaData) == "table" then
    for _, grp in ipairs(VanillaData) do
        Registry.registerVanillaGroup(grp.id, grp.labels, grp.defaultEnabled)
    end
end

if type(VanillaRewritesData) == "table" then
    for _, rw in ipairs(VanillaRewritesData) do
        Registry.registerRewrite(rw.sources, rw.key)
    end
end

-- Only public registrations survive a generated-data reload. Draft
-- previews have a separate path and are replaced by the new build.
Registry.previewMod=Registry.registerMod
local extensions={}
local function remember(method)
    local register=Registry[method]
    Registry[method]=function(a,b,c)
        if not register(a,b,c) then return false end
        extensions[#extensions+1]={method=method,a=a,b=b,c=c}
        return true
    end
end
remember("registerTemplate")
remember("registerMod")
remember("registerVanillaGroup")
remember("registerRewrite")

function Registry.newBuild()
    return newRegistry()
end

function Registry.applyExtensions(target)
    for _,e in ipairs(extensions) do
        if not target[e.method](e.a,e.b,e.c) then error("registration failed: "..e.method) end
    end
    for _,old in ipairs({Registry.retiredSources,Registry.rewritesNormalized}) do
        for source in pairs(old) do
            if not target.rewritesNormalized[source] then target.retiredSources[source]=true end
        end
    end
end

function Registry.exchange(target)
    local previous={}
    for _,k in ipairs(fields) do
        previous[k]=Registry[k]
        Registry[k]=target[k]
    end
    return previous
end

-- Public API facade
CML.Registry = Registry
CML.registerTemplate = Registry.registerTemplate
CML.registerMod = Registry.registerMod
CML.registerVanillaGroup = Registry.registerVanillaGroup
CML.registerRewrite = Registry.registerRewrite

return Registry
