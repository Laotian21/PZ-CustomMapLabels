-- Pure ASCII source. Runtime locale helpers shared by rendering and UI previews.
local Locale = {}

local function languageCode()
    if Translator and type(Translator.getLanguage) == "function" then
        local ok, lang = pcall(function()
            local value = Translator.getLanguage()
            return value and value:name() or ""
        end)
        if ok and type(lang) == "string" then
            return lang:upper()
        end
    end
    return ""
end

Locale.languageCode=languageCode
function Locale.isChinese()
    local code = languageCode()
    return code == "CN" or code == "CH" or code == "ZH"
end

-- Only B42 Simplified Chinese offers English subtitles. Main label
-- translations and personal overrides keep their existing locale rules.
function Locale.allowsEnglishSubtitle()
    return languageCode() == "CN"
end

-- B42 may cache the English manifest before the selected language is
-- available. Re-read only this module's own Mod.json at menu entry. The
-- stock selector keeps the same Mod object and uses its display fields.
local function refreshListing(id)
    local info = getModInfoByID(id)
    if not info or type(info.getId) ~= "function" or info:getId() ~= id then return false end
    Translator.readModTranslation(info)
    return true
end

function Locale.refreshModListing(id)
    if id ~= "CustomMapLabels" and id ~= "CustomMapLabels_Packs" then return false end
    if type(getModInfoByID) ~= "function" or not Translator
        or type(Translator.readModTranslation) ~= "function" then return false end
    local ok, refreshed = pcall(refreshListing, id)
    return ok and refreshed == true
end

return Locale
