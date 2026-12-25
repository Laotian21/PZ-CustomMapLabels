local uiText=require("CML_GlyphFallback").translate
-- CustomMapLabels_Packs -- Expansion ModOptions Panel & Safe Accessors
-- Pure ASCII source code.

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local PacksOptions = {}

PacksOptions.MOD_OPTIONS_ID = "CustomMapLabels_Packs"

PacksOptions.DEFAULTS = {
    enableQuickTogglePins = false,
}

PacksOptions.panel = nil
PacksOptions.controls = {}
PacksOptions._overrides = {}
PacksOptions._initialized = false

local function readControlValue(control, fallback)
    if type(control) == "table" then
        if type(control.getValue) == "function" then
            local val = control:getValue()
            if val ~= nil then
                return val
            end
        end
        if control.value ~= nil then
            return control.value
        end
        if control.selected ~= nil then
            return control.selected
        end
    elseif control ~= nil then
        return control
    end
    return fallback
end

function PacksOptions.get(id)
    local ctrl = PacksOptions.controls[id]
    if ctrl ~= nil then
        return readControlValue(ctrl, PacksOptions.DEFAULTS[id])
    end
    if PacksOptions._overrides[id] ~= nil then
        return PacksOptions._overrides[id]
    end
    return PacksOptions.DEFAULTS[id]
end

function PacksOptions.areQuickTogglePinsEnabled()
    return PacksOptions.get("enableQuickTogglePins") == true
end

-- Runtime & ModOptions tickbox sync. Never calls global PZAPI.ModOptions:save() because
-- vanilla ModOptions.lua rewrites unrelated mods' OtherOptions lines without newlines!
function PacksOptions.setQuickTogglePinsEnabled(enabled)
    local val = enabled == true
    local ctrl = PacksOptions.controls.enableQuickTogglePins
    if type(ctrl) == "table" then
        if type(ctrl.setValue) == "function" then
            local ok, err = pcall(ctrl.setValue, ctrl, val)
            if not ok then
                return false, tostring(err)
            end
        else
            ctrl.value = val
        end
    end
    PacksOptions._overrides.enableQuickTogglePins = val
    if CML.PackManagerUI and CML.PackManagerUI.invalidateQuickPinCache then
        CML.PackManagerUI.invalidateQuickPinCache()
    end
    return true, nil
end

local function onApplyOptions()
    if CML.PackManagerUI and CML.PackManagerUI.invalidateQuickPinCache then
        CML.PackManagerUI.invalidateQuickPinCache()
    end
    if CML.markDirty then
        CML.markDirty(true)
    end
end

local function onReloadPacksClicked()
    if CML.reloadAll then
        CML.reloadAll()
    elseif CML.reloadPacks then
        CML.reloadPacks()
    end
end

function PacksOptions.init()
    if PacksOptions._initialized then
        return PacksOptions.panel
    end
    if not PZAPI or not PZAPI.ModOptions then
        return nil
    end

    local title = getText and uiText("UI_CML_Packs_OptionsTitle") or "UI_CML_Packs_OptionsTitle"
    local panel = PZAPI.ModOptions:create(PacksOptions.MOD_OPTIONS_ID, title)
    PacksOptions.panel = panel

    panel:addTitle("UI_CML_Packs_OptionsSection")

    local initialQuickPins = PacksOptions.DEFAULTS.enableQuickTogglePins
    if PacksOptions._overrides.enableQuickTogglePins ~= nil then
        initialQuickPins = PacksOptions._overrides.enableQuickTogglePins == true
    end

    PacksOptions.controls.enableQuickTogglePins = panel:addTickBox(
        "enableQuickTogglePins",
        "UI_CML_EnableQuickPins_Text",
        initialQuickPins,
        "UI_CML_EnableQuickPins_Tooltip"
    )

    PacksOptions.controls.reloadPacks = panel:addButton(
        "reloadPacks",
        "UI_CML_Btn_ReloadPacks",
        "UI_CML_Packs_ReloadTooltip",
        onReloadPacksClicked
    )

    panel.apply = function(self)
        onApplyOptions()
    end

    PacksOptions._initialized = true
    return panel
end

CML.PacksOptions = PacksOptions

if Events and Events.OnGameBoot and not CML._packsOptionsEventsRegistered then
    Events.OnGameBoot.Add(PacksOptions.init)
    if Events.OnMainMenuEnter then
        Events.OnMainMenuEnter.Add(function()
            local ok, loc = pcall(require, "CML_Locale")
            if ok and type(loc) == "table" and type(loc.refreshModListing) == "function" then
                loc.refreshModListing(PacksOptions.MOD_OPTIONS_ID)
            end
        end)
    end
    CML._packsOptionsEventsRegistered = true
end

return PacksOptions
