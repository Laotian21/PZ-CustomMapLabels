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

function Locale.isChinese()
    local code = languageCode()
    return code == "CN" or code == "CH" or code == "ZH"
end

-- Only B42 Simplified Chinese offers English subtitles. Main label
-- translations and personal overrides keep their existing locale rules.
function Locale.allowsEnglishSubtitle()
    return languageCode() == "CN"
end

return Locale
