local uiText=require("CML_GlyphFallback").translate
-- CustomMapLabels P1b -- ModOptions Panel & Safe Accessors
-- Pure ASCII source code.

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Options = {}
local ThemeStore = require("CML_ThemeStore")
local Theme = require("CML_Theme")
local Choices = require("CML_ThemeChoices")
local Locale = require("CML_Locale")

Options.MOD_OPTIONS_ID = "CustomMapLabels"

Options.DEFAULTS = {
    haloCategories = ThemeStore.defaults().haloCategories,
    custom = false,
    masterSwitch = true,
    enableModLabels = true,
    enableVanillaRewrite = true,
    enableVanillaExtra = false,
    scaleMultiplier = 1.0,
    colorMode = 1, -- 1 = CML Classic Colors, 2 = Inherit Map Layer Style
    debugCoordPicker = false,
    hideCovered = true,
    discoverMaps = false,
    uiMode = "modern",
    modernTheme = "obsidian",
    density = "standard",
    bigLabelStyle = "follow",
    onboarded = false,
    showBilingualSubtitle = false,
    matchPerspective = true,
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

function Options.themeChoiceIds()
    local ids={}
    for _,row in ipairs(Choices.list()) do ids[#ids+1]=row.id end
    return ids
end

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
    if id == "haloCategories" then return Options.getPreferences().haloCategories end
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
    local saved, err
    if Options.themeLoaded then
        saved, err = Options.applyPreferences(Options.getPreferences())
    else
        -- These controls were built from fallback values. Refresh them before
        -- accepting another Apply, never submit them over recovered choices.
        local _, problem = Options.loadTheme()
        saved, err = false, problem or "theme preferences reloaded"
    end
    if not saved then
        print("[CustomMapLabels] theme preferences: " .. tostring(err))
        Options.syncThemeControls(require("CML_Theme").getPreferences())
        -- Non-theme settings still take effect if ModStorage is unavailable.
        if CML.markDirty then CML.markDirty(true) end
    end
    return saved, err
end

local function comboChoice(control, values, fallback)
    local index = readControlValue(control, nil)
    return values[index] or fallback
end

-- ModOptions stores a selected index and creates a separate ISComboBox when
-- MainOptions opens. Its element can have an unapplied selection of its own.
local function rebuildThemes(prefs,preserve)
    local control=Options.controls.modernTheme
    if not control then return end
    local old=control._cmlRows or {}
    local selected=readControlValue(control,nil)
    local box=control.element
    local rows=Choices.list()
    local function ensure(row)
        for i,item in ipairs(rows) do if Choices.same(item,row) then return i end end
        rows[#rows+1]={id=row.id,version=row.version,basePreset=row.basePreset,unavailable=true}
        return #rows
    end
    local committed=ensure(Choices.current(prefs.modernTheme,prefs.custom and prefs.custom.community,rows))
    local index=preserve and old[selected] and ensure(old[selected]) or committed
    local pending=preserve and box and old[box.selected] and ensure(old[box.selected]) or index
    control._cmlRows=rows
    if box and box.expanded and box.hidePopup then box:hidePopup();box.expanded=false end
    if box and box.clear then box:clear() end
    if control.values then control.values={} end
    for i,row in ipairs(rows) do
        local label=Choices.label(row)
        -- addItem translates a key immediately. Pretranslated labels include
        -- dynamic version text and must not be treated as translation keys.
        if control.values then control.values[i]=label else control:addItem(label,i==index) end
        if box and box.addOption then box:addOption(label) end
    end
    control:setValue(index)
    if box then box.selected=pending end
end
function Options.refreshThemeChoices()
    rebuildThemes(Theme.getPreferences(),true)
end

function Options.getPreferences()
    local prefs = Theme.getPreferences()
    local controls = Options.controls
    local combo=controls.modernTheme
    local row=combo and combo._cmlRows and combo._cmlRows[readControlValue(combo,nil)]
    local density=comboChoice(controls.density, { "compact", "standard", "comfortable" }, prefs.density)
    if row and not Choices.same(row,Choices.current(prefs.modernTheme,prefs.custom and prefs.custom.community,combo._cmlRows)) then
        local changedDensity=density~=prefs.density
        prefs.modernTheme=row.basePreset
        prefs.custom=row.version and Choices.dto(row) or false
        Choices.applyDefaults(row,prefs)
        if not changedDensity then density=prefs.density end
    end
    prefs.uiMode = comboChoice(controls.uiMode, { "modern", "classic" }, prefs.uiMode)
    prefs.density = density
    prefs.bigLabelStyle = comboChoice(controls.bigLabelStyle, { "follow", "modern_halo", "vanilla_print", "modern_clean" }, prefs.bigLabelStyle)
    if Locale.allowsEnglishSubtitle() then
        prefs.showBilingualSubtitle = readControlValue(controls.showBilingualSubtitle, prefs.showBilingualSubtitle)
    end
    prefs.matchPerspective = readControlValue(controls.matchPerspective, prefs.matchPerspective)
    if controls.haloCategories then
        for i, meta in ipairs(Options.CATEGORY_ORDER) do
            local value = controls.haloCategories:getValue(i)
            if type(value) == "boolean" then prefs.haloCategories[meta.key] = value end
        end
    end
    return prefs
end

local function setCombo(control, values, value)
    if not control then return end
    for i, v in ipairs(values) do if v == value then control:setValue(i) return end end
end

function Options.syncThemeControls(prefs)
    if type(prefs) ~= "table" then return end
    local halo = Options.controls.haloCategories
    if halo and halo.setValue and prefs.haloCategories then
        for i, meta in ipairs(Options.CATEGORY_ORDER) do halo:setValue(i, prefs.haloCategories[meta.key]) end
    end
    setCombo(Options.controls.uiMode, { "modern", "classic" }, prefs.uiMode)
    rebuildThemes(prefs,false)
    setCombo(Options.controls.density, { "compact", "standard", "comfortable" }, prefs.density)
    setCombo(Options.controls.bigLabelStyle, { "follow", "modern_halo", "vanilla_print", "modern_clean" }, prefs.bigLabelStyle)
    if Options.controls.showBilingualSubtitle and Options.controls.showBilingualSubtitle.setValue then Options.controls.showBilingualSubtitle:setValue(prefs.showBilingualSubtitle == true) end
    if Options.controls.matchPerspective and Options.controls.matchPerspective.setValue then Options.controls.matchPerspective:setValue(prefs.matchPerspective == true) end
end

-- Apply a theme from an in-game picker without requiring the ModOptions screen.
-- The complete normalized preference object is persisted so a partial picker
-- action never resets unrelated display choices.
function Options.applyPreferences(partial)
    if type(partial) ~= "table" then return false, "invalid preferences" end
    local loaded, problem = Options.loadTheme()
    if not loaded then return false, problem end
    local Theme = require("CML_Theme")
    local old = Theme.getPreferences()
    local next = Theme.getPreferences()
    for k, v in pairs(partial) do next[k] = v end
    local ok, err = Theme.setPreferences(next)
    if not ok then return false, err end
    local normalized = Theme.getPreferences()
    local saved, saveErr = ThemeStore.save(normalized)
    if not saved then Theme.setPreferences(old); return false, saveErr end
    for k, v in pairs(normalized) do Options.DEFAULTS[k] = v end
    Options.syncThemeControls(normalized)
    if CML.markDirty then CML.markDirty(true) end
    return true
end

local function onForceRefreshClicked()
    if CML.reloadAll then
        CML.reloadAll()
    elseif CML.markDirty then
        CML.markDirty(true)
    end
end

function Options.loadTheme()
    if Options.themeLoaded then return true end
    local stored, problem = ThemeStore.load()
    if Options.themeLoaded == nil then Theme.refreshCommunityThemes() end
    if problem then
        Options.themeLoaded=false
        return false, problem
    end
    for k,v in pairs(stored) do Options.DEFAULTS[k]=v end
    Theme.setPreferences(stored)
    Options.themeLoaded=true
    if Options._initialized then Options.syncThemeControls(stored) end
    return true
end

function Options.init()
    Options.loadTheme()
    if Options._initialized then
        return Options.panel
    end
    if not PZAPI or not PZAPI.ModOptions then
        return nil
    end

    local title = getText and uiText("UI_CML_PanelTitle") or "UI_CML_PanelTitle"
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

    panel:addTitle("UI_CML_SectionTheme")
    local mode = panel:addComboBox("uiMode", "UI_CML_UIMode_Text", "UI_CML_UIMode_Tooltip")
    mode:addItem("UI_CML_UIMode_Modern", Options.DEFAULTS.uiMode == "modern")
    mode:addItem("UI_CML_UIMode_Classic", Options.DEFAULTS.uiMode == "classic")
    Options.controls.uiMode = mode
    local theme = panel:addComboBox("modernTheme", "UI_CML_ModernTheme_Text", "UI_CML_ModernTheme_Tooltip")
    Options.controls.modernTheme = theme
    rebuildThemes(Theme.getPreferences(),false)
    CML.refreshThemeChoices=Options.refreshThemeChoices
    local density = panel:addComboBox("density", "UI_CML_Density_Text", "UI_CML_Density_Tooltip")
    for _, id in ipairs({ "compact", "standard", "comfortable" }) do density:addItem("UI_CML_Density_" .. id, id == Options.DEFAULTS.density) end
    Options.controls.density = density
    local label = panel:addComboBox("bigLabelStyle", "UI_CML_BigLabelStyle_Text", "UI_CML_BigLabelStyle_Tooltip")
    for _, id in ipairs({ "follow", "modern_halo", "vanilla_print", "modern_clean" }) do label:addItem("UI_CML_BigLabel_" .. id, id == Options.DEFAULTS.bigLabelStyle) end
    Options.controls.bigLabelStyle = label
    local halo = panel:addMultipleTickBox("haloCategories", "UI_CML_HaloCategories_Text", "UI_CML_HaloCategories_Tooltip")
    for _, meta in ipairs(Options.CATEGORY_ORDER) do
        halo:addTickBox(meta.uiKey, Options.DEFAULTS.haloCategories[meta.key])
    end
    Options.controls.haloCategories = halo

    if Locale.allowsEnglishSubtitle() then
        Options.controls.showBilingualSubtitle = panel:addTickBox("showBilingualSubtitle", "UI_CML_BilingualSubtitle_Text", Options.DEFAULTS.showBilingualSubtitle, "UI_CML_BilingualSubtitle_Tooltip")
    end
    Options.controls.matchPerspective = panel:addTickBox("matchPerspective", "UI_CML_Studio_Perspective", Options.DEFAULTS.matchPerspective, "UI_CML_Studio_PerspectiveHelp")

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
        return onApplyOptions()
    end

    Options._initialized = true
    return panel
end

CML.Options = Options

if Events and Events.OnGameBoot and not CML._optionsEventsRegistered then
    Events.OnGameBoot.Add(Options.init)
    -- MainOptions loads its own cached values after creating our controls.
    -- Restore the in-game picker's committed choices before the next apply.
    if Events.OnMainMenuEnter then
        Events.OnMainMenuEnter.Add(function()
            if Locale and type(Locale.refreshModListing) == "function" then
                Locale.refreshModListing(Options.MOD_OPTIONS_ID)
            end
            if Options.themeLoaded then
                local activeTheme = Theme
                if type(activeTheme) ~= "table" then
                    local ok, loaded = pcall(require, "CML_Theme")
                    if ok and type(loaded) == "table" then activeTheme = loaded end
                end
                if activeTheme and type(activeTheme.getPreferences) == "function" then
                    Options.syncThemeControls(activeTheme.getPreferences())
                end
            end
        end)
    end
    CML._optionsEventsRegistered = true
end

return Options
