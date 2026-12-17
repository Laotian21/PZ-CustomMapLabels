-- CustomMapLabels_Packs -- Expansion ModOptions Panel & Safe Accessors
-- Pure ASCII source code.

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local PacksOptions = {}

PacksOptions.MOD_OPTIONS_ID = "CustomMapLabels_Packs"

PacksOptions.DEFAULTS = {
    enableQuickTogglePins = true,
}

PacksOptions.panel = nil
PacksOptions.controls = {}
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
    return readControlValue(PacksOptions.controls[id], PacksOptions.DEFAULTS[id])
end

function PacksOptions.areQuickTogglePinsEnabled()
    return PacksOptions.get("enableQuickTogglePins") == true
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

    local title = getText and getText("UI_CML_Packs_OptionsTitle") or "Custom Map Labels: Packs"
    local panel = PZAPI.ModOptions:create(PacksOptions.MOD_OPTIONS_ID, title)
    PacksOptions.panel = panel

    panel:addTitle("UI_CML_Packs_OptionsSection")

    PacksOptions.controls.enableQuickTogglePins = panel:addTickBox(
        "enableQuickTogglePins",
        "UI_CML_EnableQuickPins_Text",
        PacksOptions.DEFAULTS.enableQuickTogglePins,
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
    CML._packsOptionsEventsRegistered = true
end

return PacksOptions
