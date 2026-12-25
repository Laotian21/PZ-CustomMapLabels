-- Regression test: OnMainMenuEnter / lifecycle hooks must survive a nil
-- require("CML_Engine") (e.g. upstream load failure, third-party require hook,
-- or partial debug reload) and self-heal once CustomMapLabels.Engine appears.
-- Pure ASCII source code.

local function assertTrue(cond, msg)
    if not cond then error("ASSERT FAILED: " .. tostring(msg or "expected true")) end
end

local function assertEq(a, b, msg)
    if a ~= b then error("ASSERT FAILED: " .. tostring(msg or "") .. " expected=" .. tostring(b) .. " actual=" .. tostring(a)) end
end

local listeners = {}
local function makeEvent(name)
    listeners[name] = {}
    return {
        Add = function(fn) table.insert(listeners[name], fn) end,
        Remove = function(fn)
            for i = #listeners[name], 1, -1 do
                if listeners[name][i] == fn then table.remove(listeners[name], i) end
            end
        end,
    }
end

Events = {
    OnGameBoot = makeEvent("OnGameBoot"),
    OnGameStart = makeEvent("OnGameStart"),
    OnMainMenuEnter = makeEvent("OnMainMenuEnter"),
    OnTickEvenPaused = makeEvent("OnTickEvenPaused"),
    OnFillWorldObjectContextMenu = makeEvent("OnFillWorldObjectContextMenu"),
}

function getDebug() return true end
function getText(k) return tostring(k) end
function getTextOrNull(k) return nil end
MainScreen = { instance = { inGame = true } }

ISWorldMap = {
    createChildren = function(self) return "created" end,
    close = function(self) return "closed" end,
    initDataAndStyle = function(self) return "init" end,
    ShowWorldMap = function(...) return "shown" end,
    prerender = function(self) return "pre" end,
    render = function(self) return "post" end,
}
ISWorldMapSymbols = {
    setCurrentTool = function(self, tool) self.currentTool = tool end,
}
WorldMapOptions = {
    onTickBox = function(self) return true end,
}
ISWorldMap_instance = setmetatable({
    width = 800,
    height = 600,
    symbolsUI = { isVisible = function() return false end },
}, { __index = ISWorldMap })

-- Intercept require("CML_Engine") to simulate PZ LuaManager returning nil when
-- CML_Engine.lua failed upstream or a third-party require wrapper dropped it.
local origRequire = require
local blockEngine = true
local blockLocale = false
require = function(name)
    if blockEngine and name == "CML_Engine" then
        return nil
    end
    if blockLocale and name == "CML_Locale" then
        return nil
    end
    return origRequire(name)
end

-- 1. Load CML_Hooks while require("CML_Engine") returns nil and CML.Engine is nil.
local Hooks = require("CML_Hooks")
assertTrue(type(Hooks) == "table", "Hooks should still load")
assertTrue(#listeners.OnMainMenuEnter >= 1, "OnMainMenuEnter listener registered")

-- Firing OnMainMenuEnter / OnGameStart / ISWorldMap hooks must NOT throw.
for _, fn in ipairs(listeners.OnMainMenuEnter) do fn() end
for _, fn in ipairs(listeners.OnGameStart) do fn() end
assertEq(ISWorldMap_instance:initDataAndStyle(), "init")
assertEq(ISWorldMap.ShowWorldMap(), "shown")
assertEq(ISWorldMap_instance:prerender(), "pre")
assertEq(ISWorldMap_instance:close(), "closed")
assertTrue(WorldMapOptions:onTickBox(1, true, { getName = function() return "Symbols" end }))
ISWorldMapSymbols.setCurrentTool({ mapUI = ISWorldMap_instance }, { name = "text" })

-- 2. Load CML_Packs_Options and CML_Packs_Bootstrap while Engine is still nil.
local PacksOptions = require("CML_Packs_Options")
assertTrue(type(PacksOptions) == "table", "PacksOptions should load")
local Bootstrap = require("CML_Packs_Bootstrap")
assertTrue(type(Bootstrap) == "table", "Bootstrap should load with nil Engine")

-- Even with CML_Locale returning nil on OnMainMenuEnter, options listeners stay safe.
blockLocale = true
for _, fn in ipairs(listeners.OnMainMenuEnter) do fn() end
blockLocale = false

-- 3. Once CustomMapLabels.Engine becomes available (e.g. populated globally or
-- reloaded), OnMainMenuEnter must self-heal and invoke resetSession + register
-- packs providers cleanly.
local resets = 0
local dirtyCalls = 0
local syncCalls = 0
local providers = {}
local reloadHooks = {}
local fakeEngine = {
    resetSession = function() resets = resets + 1 end,
    markDirty = function() dirtyCalls = dirtyCalls + 1 end,
    getTrackedCount = function() return 0 end,
    isDirty = function() return true end,
    hasActiveTrackedState = function() return false end,
    areTrackedSymbolsAlive = function() return true end,
    onAnnotationsReinitialized = function() end,
    sync = function() syncCalls = syncCalls + 1; return true end,
    registerSyncProvider = function(id, p) providers[id] = p end,
    registerReloadHook = function(id, fn) reloadHooks[id] = fn end,
    _activeLabelOverlay = {},
}
CustomMapLabels.Engine = fakeEngine

for _, fn in ipairs(listeners.OnMainMenuEnter) do fn() end
assertEq(resets, 1, "Hooks OnMainMenuEnter must self-heal via CustomMapLabels.Engine")
assertTrue(providers.vector_packs ~= nil, "Packs Bootstrap must self-heal sync provider registration")
assertTrue(reloadHooks.vector_packs ~= nil, "Packs Bootstrap must self-heal reload hook registration")

-- Subsequent lifecycle hooks now invoke the recovered Engine normally.
assertEq(ISWorldMap.ShowWorldMap(), "shown")
assertEq(syncCalls, 1, "ShowWorldMap should sync with recovered Engine")
for _, fn in ipairs(listeners.OnGameStart) do fn() end
assertTrue(dirtyCalls >= 1, "OnGameStart should mark recovered Engine dirty")

print("ALL NIL-ENGINE HOOKS REGRESSION TESTS PASSED!")
