-- CustomMapLabels P1b -- ModOptions Panel & Safe Accessors
-- Pure ASCII source code.

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Options = {}

Options.MOD_OPTIONS_ID = "CustomMapLabels"

Options.DEFAULTS = {
    masterSwitch = true,
    enableModLabels = true,
    enableVanillaRewrite = true,
    enableVanillaExtra = false,
    scaleMultiplier = 1.0,
    colorMode = 1, -- 1 = CML Classic Colors, 2 = Inherit Map Layer Style
    debugCoordPicker = false,
    hideCovered = true,
    discoverMaps = false,
}

Options.CATEGORY_ORDER = {
    { key = "Town", uiKey = "UI_CML_Category_Town", default = true },
    { key = "POI", uiKey = "UI_CML_Category_POI", default = true },
    { key = "Building", uiKey = "UI_CML_Category_Building", default = true },
    { key = "Water", uiKey = "UI_CML_Category_Water", default = true },
    { key = "Forest", uiKey = "UI_CML_Template_Forest", default = true },
    { key = "Street", uiKey = "UI_CML_Template_Street", default = true },
}

Options.panel = nil
Options.controls = {}
Options._initialized = false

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

function Options.get(id)
    return readControlValue(Options.controls[id], Options.DEFAULTS[id])
end

function Options.isCategoryEnabled(category)
    local catBox = Options.controls.categoryFilter
    for idx, meta in ipairs(Options.CATEGORY_ORDER) do
        if meta.key == category then
            if type(catBox) == "table" and type(catBox.getValue) == "function" then
                local val = catBox:getValue(idx)
                if val ~= nil then
                    return val == true
                end
            end
            return meta.default
        end
    end
    return true
end

function Options.getScaleMultiplier()
    local mult = tonumber(Options.get("scaleMultiplier")) or 1.0
    if mult < 0.25 then
        mult = 0.25
    elseif mult > 3.0 then
        mult = 3.0
    end
    return mult
end

function Options.getColorMode()
    local mode = tonumber(Options.get("colorMode")) or 1
    if mode ~= 2 then
        return 1
    end
    return 2
end

function Options.isDebugPickerEnabled()
    return Options.get("debugCoordPicker") == true
end

local function onApplyOptions()
    if CML.markDirty then
        CML.markDirty(true)
    end
end

local function onForceRefreshClicked()
    if CML.reloadAll then
        CML.reloadAll()
    elseif CML.markDirty then
        CML.markDirty(true)
    end
end

function Options.init()
    if Options._initialized then
        return Options.panel
    end
    if not PZAPI or not PZAPI.ModOptions then
        return nil
    end

    local title = getText and getText("UI_CML_PanelTitle") or "Custom Map Labels"
    local panel = PZAPI.ModOptions:create(Options.MOD_OPTIONS_ID, title)
    Options.panel = panel

    -- Basic Switches
    panel:addTitle("UI_CML_SectionBasic")

    Options.controls.masterSwitch = panel:addTickBox(
        "masterSwitch",
        "UI_CML_MasterSwitch_Text",
        Options.DEFAULTS.masterSwitch,
        "UI_CML_MasterSwitch_Tooltip"
    )

    Options.controls.enableModLabels = panel:addTickBox(
        "enableModLabels",
        "UI_CML_EnableModLabels_Text",
        Options.DEFAULTS.enableModLabels,
        "UI_CML_EnableModLabels_Tooltip"
    )

    Options.controls.enableVanillaRewrite = panel:addTickBox(
        "enableVanillaRewrite",
        "UI_CML_EnableVanillaRewrite_Text",
        Options.DEFAULTS.enableVanillaRewrite,
        "UI_CML_EnableVanillaRewrite_Tooltip"
    )

    Options.controls.enableVanillaExtra = panel:addTickBox(
        "enableVanillaExtra",
        "UI_CML_EnableVanillaExtra_Text",
        Options.DEFAULTS.enableVanillaExtra,
        "UI_CML_EnableVanillaExtra_Tooltip"
    )

    panel:addSeparator()

    -- Categories & Appearance
    for _, id in ipairs({ "hideCovered", "discoverMaps" }) do
        Options.controls[id] = panel:addTickBox(id, "UI_CML_" .. id, Options.DEFAULTS[id], "UI_CML_" .. id .. "_Help")
    end
    panel:addSeparator()
    panel:addTitle("UI_CML_SectionDisplay")

    local catBox = panel:addMultipleTickBox(
        "categoryFilter",
        "UI_CML_CategoryFilter_Text",
        "UI_CML_CategoryFilter_Tooltip"
    )
    for _, meta in ipairs(Options.CATEGORY_ORDER) do
        catBox:addTickBox(meta.uiKey, meta.default)
    end
    Options.controls.categoryFilter = catBox

    Options.controls.scaleMultiplier = panel:addSlider(
        "scaleMultiplier",
        "UI_CML_ScaleMultiplier_Text",
        0.5,
        2.0,
        0.1,
        Options.DEFAULTS.scaleMultiplier,
        "UI_CML_ScaleMultiplier_Tooltip"
    )

    local colorCombo = panel:addComboBox(
        "colorMode",
        "UI_CML_ColorMode_Text",
        "UI_CML_ColorMode_Tooltip"
    )
    colorCombo:addItem("UI_CML_ColorMode_CML", true)
    colorCombo:addItem("UI_CML_ColorMode_LayerDefault", false)
    Options.controls.colorMode = colorCombo

    panel:addSeparator()

    -- Maintainer & Debug Tools
    panel:addTitle("UI_CML_SectionTools")

    Options.controls.debugCoordPicker = panel:addTickBox(
        "debugCoordPicker",
        "UI_CML_DebugPicker_Text",
        Options.DEFAULTS.debugCoordPicker,
        "UI_CML_DebugPicker_Tooltip"
    )

    Options.controls.forceRefresh = panel:addButton(
        "forceRefresh",
        "UI_CML_ForceRefresh_Text",
        "UI_CML_ForceRefresh_Tooltip",
        onForceRefreshClicked
    )

    panel.apply = function(self)
        onApplyOptions()
    end

    Options._initialized = true
    return panel
end

CML.Options = Options

if Events and Events.OnGameBoot and not CML._optionsEventsRegistered then
    Events.OnGameBoot.Add(Options.init)
    CML._optionsEventsRegistered = true
end

return Options
