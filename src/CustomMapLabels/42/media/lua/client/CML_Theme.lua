-- P3.15 theme runtime. The module has no storage or ISUI side effects.
local Data=require("CML_ThemeData")
local Theme={data=Data}
local Store=require("CML_ThemeStore")
local revision=0
local preview,resolved,committedStyle
local prefs={haloCategories=Data.categories,custom=false,uiMode=Data.defaultUiMode,modernTheme=Data.defaultModernTheme,density="standard",
    splitModAndVanilla=true,haloThicknessPreset="standard",sourceProfiles=Data.defaultProfiles,
    matchPerspective=true,matchPerspectiveCategories=Data.perspectiveCategories,
    bigLabelStyle="follow",showBilingualSubtitle=false,onboarded=false}
local function copy(v,seen)
    if type(v)~="table" then return v end
    seen=seen or {}
    if seen[v] then return seen[v] end
    local out={}
    seen[v]=out
    for k,x in pairs(v) do out[copy(k,seen)]=copy(x,seen) end
    return out
end
local function normalize(p)
    if type(p)~="table" then return nil,"preferences must be a table" end
    local out=copy(prefs)
    for k,v in pairs(p) do
        if k=="uiMode" and (v=="modern" or v=="classic") then out.uiMode=v
        elseif k=="modernTheme" and type(v)=="string" and Data.presets[v] and v~="classic_vanilla" then out.modernTheme=v
        elseif k=="haloCategories" and Data.validCategories(v) then out.haloCategories=copy(v)
        elseif k=="splitModAndVanilla" and type(v)=="boolean" then out[k]=v
        elseif k=="haloThicknessPreset" and Data.validThickness(v) then out[k]=v
        elseif k=="sourceProfiles" and Data.validProfiles(v) then out[k]=copy(v)
        elseif k=="matchPerspective" and type(v)=="boolean" then out[k]=v
        elseif k=="matchPerspectiveCategories" and Data.validPerspectiveCategories(v) then out[k]=copy(v)
        elseif k=="custom" and (v==false or Store.validateTheme(v)) then out.custom=copy(v)
        elseif k=="density" and Data.densities[v] then out.density=v
        elseif k=="bigLabelStyle" and (v=="follow" or Data.bigLabelStyles[v]) then out.bigLabelStyle=v
        elseif k=="showBilingualSubtitle" and type(v)=="boolean" then out.showBilingualSubtitle=v
        elseif k=="onboarded" and type(v)=="boolean" then out.onboarded=v
        else return nil,"invalid preference: "..tostring(k) end
    end
    if out.custom and out.custom.basePreset~=out.modernTheme then out.custom=false end
    return out
end
local function current()
    if resolved then return resolved end
    local cfg=preview or prefs
    if cfg.uiMode=="classic" then return Data.presets.classic_vanilla end
    local p=Data.presets[cfg.modernTheme]
    local dto=cfg.custom
    if dto then
        p=copy(p)
        if dto.accent then
            local a=Data.color(dto.accent)
            p.colors.accent=a
            p.colors.accentFg=Data.accentForeground(a)
        end
        for _,k in ipairs({"panelOpacity","useNinePatch","useBgTexture","customFrame","frameFillColor","frameBorderColor"}) do
            if dto[k]~=nil then p[k]=dto[k] end
        end
    end
    resolved=p
    return p
end
-- Only visual consumers read the transient palette. Engine and persistence
-- always see the last committed preferences, even if the map is rebuilt.
function Theme.preview(partial)
    local next=partial and normalize(partial) or nil
    if partial and not next then return false end
    preview,resolved=next,nil
    revision=revision+1
    return true
end
local function color(r,g,b,a) return {r=r,g=g,b=b,a=a or 1} end
Theme.color=color
Theme.copy=copy
Theme.current=function() return current() end
Theme.density=function() return Data.densities[(preview or prefs).density] or Data.densities.standard end
Theme.revision=function() return revision end
Theme.isClassic=function() return (preview or prefs).uiMode=="classic" end
Theme.getPreferences=function() return copy(prefs) end
Theme.setPreferences=function(partial)
    local next,err=normalize(partial)
    if not next then return false,err end
    prefs,resolved,committedStyle=next,nil,nil
    revision=revision+1
    return true
end
Theme.setPreset=function(id)
    if id=="classic_vanilla" then return Theme.setPreferences({uiMode="classic"}) end
    if type(id)~="string" or not Data.presets[id] then return false,"unknown theme" end
    return Theme.setPreferences({uiMode="modern",modernTheme=id,custom=false})
end
function Theme.resolveBigLabelStyle(cfg)
    local id=cfg.bigLabelStyle
    if id=="follow" then id=cfg.uiMode=="classic" and "vanilla_print" or "modern_halo" end
    if id~="modern_halo" then return Data.bigLabelStyles.vanilla_print end
    local style=copy(Data.bigLabelStyles.modern_halo)
    style.splitModAndVanilla=cfg.splitModAndVanilla~=false
    style.haloThicknessPreset=cfg.haloThicknessPreset or style.haloThicknessPreset
    style.sourceProfiles=copy(cfg.sourceProfiles or Data.defaultProfiles)
    -- The stored choice survives language changes. Only Chinese runtimes use it.
    style.showBilingualSubtitle=cfg.showBilingualSubtitle==true
    style.matchPerspective=cfg.matchPerspective~=false
    style.matchPerspectiveCategories=copy(cfg.matchPerspectiveCategories or Data.perspectiveCategories)
    return style
end
Theme.getBigLabelStyle=function()
    if not committedStyle then committedStyle=Theme.resolveBigLabelStyle(prefs) end
    return committedStyle
end
Theme.paint=function(button,role)
    if not button then return button end
    local p=current()
    local colors=p.colors or {}
    local key=role=="primary" and "primaryBtnBg" or role=="danger" and "danger" or
        (role=="selected" and "content3" or role=="light" and "content2" or "content2")
    local bg=colors[key] or colors.content2 or color(0.12,0.14,0.16)
    local hover=role=="danger" and (colors.danger or bg) or colors.content3 or bg
    local border=(role=="primary" or role=="selected") and (colors.accent or bg) or colors.borderStrong or bg
    button.backgroundColor=copy(bg)
    if role=="light" then button.backgroundColor.a=0 end
    button.backgroundColorMouseOver=copy(hover)
    button.borderColor=copy(border)
    local textColor = role=="primary" and (colors.primaryBtnFg or colors.fgPrimary) or colors.fgPrimary
    button.textColor=copy(textColor or color(1,1,1))
    if button.borderColorEnabled then
        button.borderColorEnabled=copy(button.borderColor)
        button.backgroundColorEnabled=copy(button.backgroundColor)
    end
    button._cmlThemeRevision=revision
    return button
end
return Theme
