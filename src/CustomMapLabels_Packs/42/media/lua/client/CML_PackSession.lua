-- Unified in-memory pack editing session facade.
-- The legacy renderer remains an implementation detail while all lifecycle
-- ownership and region masking are centralized here.
local Legacy = require("CML_PackCanvas")
local PackManager = require("CML_PackManager")
local Editor = require("CML_PackEditor")

local Session = {}
local sequence = 0

local function nextToken()
    sequence = sequence + 1
    return tostring(sequence) .. ":" .. tostring(getTimestampMs and getTimestampMs() or sequence)
end

function Session.open(ui, editor, packCtx)
    editor = editor or Editor
    local s = Legacy.open(ui, editor)
    if not s then return nil end
    local lock = editor.getActiveLockSummary and editor.getActiveLockSummary() or nil
    local packId = packCtx and packCtx.packId or lock and (lock.targetPackId or lock.packId)
    local regionId = packCtx and packCtx.regionId or lock and lock.regionId
    if type(packId) == "string" and type(regionId) == "string" then
        if not s.sessionToken then s.sessionToken = nextToken() end
        s.packSession = true
        s.packContext = { packId = packId, regionId = regionId, token = s.sessionToken,
            standardOnly = packCtx and packCtx.standardOnly == true or false }
        PackManager.setSessionHiddenRegion(ui, packId, regionId, s.sessionToken)
    end
    return s
end

function Session.close(ui, force)
    local s = ui and ui._cmlPackCanvas
    if s and s.packContext then
        PackManager.clearSessionHiddenRegion(ui, s.packContext.token)
        s.packContext = nil
    end
    return Legacy.close(ui, force)
end

function Session.isEditing(ui) return Legacy.isEditing(ui) end
function Session.down(ui, x, y, outside) return Legacy.down(ui, x, y, outside) end
function Session.move(ui, x, y, outside) return Legacy.move(ui, x, y, outside) end
function Session.up(ui, x, y, outside) return Legacy.up(ui, x, y, outside) end
function Session.key(ui, key, release) return Legacy.key(ui, key, release) end
function Session.consumesEscape(ui) return Legacy.consumesEscape(ui) end
function Session.render(ui) return Legacy.render(ui) end

function Session.get(ui)
    return ui and ui._cmlPackCanvas
end

function Session.clearAll()
    for _, ui in ipairs({ ISWorldMap_instance }) do
        if ui and ui._cmlPackCanvas then Session.close(ui, true) end
    end
end

return Session
