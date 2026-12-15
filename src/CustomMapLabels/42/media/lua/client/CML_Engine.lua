-- CustomMapLabels v3.0 — Synchronization Engine
-- Features:
--   * Full managed-key cleanup (prevents ghost labels when map mods are deactivated)
--   * O(N + M) activated mod indexing (exact, slash-trimmed, normalized fallback)
--   * Reversible vanilla hardcoded landmark translation
--   * Category filtering, global scale multiplier, and map layer color inheritance

local Registry = require("CML_Registry")
local Options = require("CML_Options")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Engine = {}
Engine._dirty = true
Engine._sessionRewrites = {} -- [rewriteKey] = originalSourceText

local function buildPositionKey(x, y)
    return tostring(math.floor((x or 0) + 0.5)) .. ":" .. tostring(math.floor((y or 0) + 0.5))
end

function Engine.isDirty()
    return Engine._dirty
end

function Engine.resetSession()
    Engine._dirty = true
    Engine._sessionRewrites = {}
end

function Engine.buildActivatedModsIndex()
    local index = {
        exact = {},
        trimmed = {},
        normalized = {},
    }
    if not getActivatedMods then
        return index
    end
    local activated = getActivatedMods()
    if not activated then
        return index
    end
    local count = activated:size()
    for i = 0, count - 1 do
        local raw = activated:get(i)
        if type(raw) == "string" and raw ~= "" then
            index.exact[raw] = true
            local trimmed = Registry.trimLeadingSlash(raw)
            index.trimmed[trimmed] = true
            local norm = Registry.normalizeModId(trimmed)
            if norm ~= "" then
                index.normalized[norm] = true
            end
        end
    end
    return index
end

function Engine.isAnyModIdActivated(modIds, activatedIndex)
    if type(modIds) ~= "table" or not activatedIndex then
        return false
    end
    for _, rawId in ipairs(modIds) do
        if activatedIndex.exact[rawId] then
            return true
        end
        local trimmed = Registry.trimLeadingSlash(rawId)
        if activatedIndex.trimmed[trimmed] then
            return true
        end
        local norm = Registry.normalizeModId(trimmed)
        if norm ~= "" and activatedIndex.normalized[norm] then
            return true
        end
    end
    return false
end

local function captureSymbolProps(sym)
    return {
        x = sym:getWorldX(),
        y = sym:getWorldY(),
        layerID = sym:getLayerID(),
        r = sym:getRed(),
        g = sym:getGreen(),
        b = sym:getBlue(),
        a = sym:getAlpha(),
        scale = sym:getScale(),
        rotation = sym:getRotation(),
        anchorX = sym:getAnchorX(),
        anchorY = sym:getAnchorY(),
        matchPerspective = sym:isMatchPerspective(),
        applyZoom = sym:isApplyZoom(),
        minZoom = sym:getMinZoom(),
        maxZoom = sym:getMaxZoom(),
        userDefined = false,
    }
end

local function applySymbolProps(sym, props)
    sym:setRGBA(props.r, props.g, props.b, props.a)
    sym:setScale(props.scale)
    sym:setRotation(props.rotation)
    sym:setAnchor(props.anchorX, props.anchorY)
    sym:setMatchPerspective(props.matchPerspective)
    sym:setApplyZoom(props.applyZoom)
    sym:setMinZoom(props.minZoom)
    sym:setMaxZoom(props.maxZoom)
    sym:setUserDefined(props.userDefined == true)
end

local function resolveMapSymbolsAPI(mapUI)
    local target = mapUI or ISWorldMap_instance
    if not target or not target.javaObject then
        return nil
    end
    local mapAPI = target.javaObject:getAPIv3()
    if not mapAPI then
        return nil
    end
    return mapAPI:getSymbolsAPIv2()
end

function Engine.sync(mapUI)
    local symAPI = resolveMapSymbolsAPI(mapUI)
    if not symAPI then
        Engine._dirty = true
        return false
    end

    local masterOn = Options.get("masterSwitch") == true
    local modLabelsOn = masterOn and (Options.get("enableModLabels") == true)
    local vanillaRewriteOn = masterOn and (Options.get("enableVanillaRewrite") == true)
    local vanillaExtraOn = masterOn and (Options.get("enableVanillaExtra") == true)
    local scaleMultiplier = Options.getScaleMultiplier()
    local colorMode = Options.getColorMode()

    local managedExact, managedLower = Registry.getAllManagedKeys()
    local indicesToRemove = {}
    local symbolsToRebuild = {}

    local totalSymbols = symAPI:getSymbolCount()
    for i = 0, totalSymbols - 1 do
        local sym = symAPI:getSymbolByIndex(i)
        if sym and sym:isText() and not sym:isUserDefined() then
            local untranslated = sym:getUntranslatedText()
            if type(untranslated) == "string" and untranslated ~= "" then
                local isManaged = managedExact[untranslated] or (managedLower[untranslated:lower()] ~= nil)
                if isManaged then
                    table.insert(indicesToRemove, i)
                elseif Registry.isRewriteKey(untranslated) or Engine._sessionRewrites[untranslated] then
                    if not vanillaRewriteOn then
                        local originalText = Engine._sessionRewrites[untranslated]
                            or Registry.getDefaultSourceForRewrite(untranslated)
                        if originalText then
                            local props = captureSymbolProps(sym)
                            props.newText = originalText
                            table.insert(indicesToRemove, i)
                            table.insert(symbolsToRebuild, props)
                        end
                    end
                elseif not untranslated:find("^MapLabel_") then
                    local rewriteKey = Registry.findRewriteKey(untranslated)
                    if rewriteKey then
                        if managedExact[rewriteKey] or managedLower[rewriteKey:lower()] then
                            -- Our managed label owns this landmark; remove duplicate hardcoded text
                            table.insert(indicesToRemove, i)
                        elseif vanillaRewriteOn and getTextOrNull and getTextOrNull(rewriteKey) then
                            Engine._sessionRewrites[rewriteKey] = untranslated
                            local props = captureSymbolProps(sym)
                            props.newText = rewriteKey
                            table.insert(indicesToRemove, i)
                            table.insert(symbolsToRebuild, props)
                        end
                    end
                end
            end
        end
    end

    -- Remove in descending index order to keep lower indices valid
    if #indicesToRemove > 0 then
        table.sort(indicesToRemove, function(a, b) return a > b end)
        local removed = {}
        for _, idx in ipairs(indicesToRemove) do
            if not removed[idx] then
                symAPI:removeSymbolByIndex(idx)
                removed[idx] = true
            end
        end
    end

    -- Apply vanilla rewrites or restorations
    for _, props in ipairs(symbolsToRebuild) do
        local sym = symAPI:addUntranslatedText(props.newText, props.layerID or "text-place", props.x, props.y)
        if sym then
            applySymbolProps(sym, props)
        end
    end

    -- Collect active labels to insert
    local labelsToInsert = {}
    local seenPlacement = {}

    local function enqueueLabels(labels)
        for _, rawLabel in ipairs(labels) do
            local full = Registry.buildLabelProps(rawLabel)
            if full and full.key and Options.isCategoryEnabled(full.category) then
                if (not getTextOrNull) or getTextOrNull(full.key) then
                    local dedupe = full.key .. "@" .. buildPositionKey(full.x, full.y)
                    if not seenPlacement[dedupe] then
                        seenPlacement[dedupe] = true
                        table.insert(labelsToInsert, full)
                    end
                end
            end
        end
    end

    if modLabelsOn then
        local activatedIndex = Engine.buildActivatedModsIndex()
        for _, modEntry in ipairs(Registry.mods) do
            if Engine.isAnyModIdActivated(modEntry.modIds, activatedIndex) then
                enqueueLabels(modEntry.labels)
            end
        end
    end

    if vanillaExtraOn then
        for _, grp in ipairs(Registry.vanillaGroups) do
            if grp.defaultEnabled ~= false then
                enqueueLabels(grp.labels)
            end
        end
    end

    for _, data in ipairs(labelsToInsert) do
        local sym = symAPI:addUntranslatedText(data.key, data.layerID or "text-place", data.x, data.y)
        if sym then
            local r, g, b, a
            if colorMode == 2 then
                -- RGBA 0,0,0,0 tells B42 WorldMapTextSymbol to inherit the layer's default theme color
                r, g, b, a = 0.0, 0.0, 0.0, 0.0
            else
                r = data.r or 0.0
                g = data.g or 0.0
                b = data.b or 0.0
                a = data.a or 1.0
            end

            applySymbolProps(sym, {
                r = r,
                g = g,
                b = b,
                a = a,
                scale = (data.scale or 1.0) * scaleMultiplier,
                rotation = data.rotation or 0.0,
                anchorX = data.anchorX or 0.5,
                anchorY = data.anchorY or 0.5,
                matchPerspective = data.matchPerspective ~= false,
                applyZoom = data.applyZoom ~= false,
                minZoom = data.minZoom or 0.0,
                maxZoom = data.maxZoom or 24.0,
                userDefined = false,
            })
        end
    end

    Engine._dirty = false
    return true
end

function Engine.markDirty(syncNowIfReady)
    Engine._dirty = true
    if syncNowIfReady and ISWorldMap_instance and MainScreen and MainScreen.instance and MainScreen.instance.inGame then
        Engine.sync(ISWorldMap_instance)
    end
end

CML.Engine = Engine
CML.sync = Engine.sync
CML.markDirty = Engine.markDirty

return Engine
