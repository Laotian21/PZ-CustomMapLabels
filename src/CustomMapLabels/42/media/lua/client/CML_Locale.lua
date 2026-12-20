-- Pure ASCII source. Runtime locale helpers shared by rendering and UI previews.
local Locale = {}

function Locale.isChinese()
    if Translator and type(Translator.getLanguage) == "function" then
        local ok, lang = pcall(function()
            local value = Translator.getLanguage()
            return value and value:name() or ""
        end)
        if ok and type(lang) == "string" then
            local upper = lang:upper()
            return upper == "CN" or upper == "ZH" or upper == "CH"
        end
    end
    return false
end

return Locale
