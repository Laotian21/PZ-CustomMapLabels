-- P3.15 theme runtime. The module has no storage or ISUI side effects.
local Data=require("CML_ThemeData")
local Theme={data=Data}
local Fonts=require("CML_UIFonts")
local Store=require("CML_ThemeStore")
local Registry=require("CML_ThemeRegistry")
local revision,assetRevision,registryRevision=0,0,Registry.revision()
local preview,resolved,committedStyle,committedPalette
local function syncRegistry()
    local generation=Registry.revision()
    if generation==registryRevision then return end
    registryRevision=generation
    resolved,committedStyle,committedPalette=nil,nil,nil
    assetRevision,revision=assetRevision+1,revision+1
end
local function onProvidersChanged()
    syncRegistry()
    local cml=rawget(_G,"CustomMapLabels")
    if cml and cml.refreshThemeChoices then cml.refreshThemeChoices() end
end
local prefs={uiFont="native",canvasFont="native",mapFont="native",modernNotes=false,modernPackText=false,haloCategories=Data.categories,custom=false,uiMode=Data.defaultUiMode,modernTheme=Data.defaultModernTheme,density="standard",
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
        elseif (k=="uiFont" or k=="canvasFont" or k=="mapFont") and Data.validFont(v) then out[k]=v
        elseif k=="density" and Data.densities[v] then out.density=v
        elseif k=="bigLabelStyle" and (v=="follow" or Data.bigLabelStyles[v]) then out.bigLabelStyle=v
        elseif k=="showBilingualSubtitle" and type(v)=="boolean" then out.showBilingualSubtitle=v
        elseif (k=="modernNotes" or k=="modernPackText") and type(v)=="boolean" then out[k]=v
        elseif k=="onboarded" and type(v)=="boolean" then out.onboarded=v
        else return nil,"invalid preference: "..tostring(k) end
    end
    if out.custom and out.custom.basePreset~=out.modernTheme then out.custom=false end
    return out
end
local function resolve(cfg)
    if cfg.uiMode=="classic" then return Data.presets.classic_vanilla end
    local p
    local dto=cfg.custom
    if dto and dto.community then
        p=Registry.resolve(dto.community,cfg.modernTheme)
    else
        p=Data.presets[cfg.modernTheme]
    end
    p=copy(p)
    if dto then
        if dto.accent then
            local a=Data.color(dto.accent)
            p.colors.accent=a
            p.colors.accentFg=Data.accentForeground(a)
        end
        for _,k in ipairs({"panelOpacity","useNinePatch","useBgTexture","customFrame","frameFillColor","frameBorderColor"}) do
            if dto[k]~=nil then p[k]=dto[k] end
        end
    end
    return p
end
local function current()
    syncRegistry()
    if not resolved then resolved=resolve(preview or prefs) end
    return resolved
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
Theme.revision=function() syncRegistry();return revision end
Theme.assetRevision=function() syncRegistry();return assetRevision end
Theme.isClassic=function() return (preview or prefs).uiMode=="classic" end
function Theme.getUIFont()
    local visual=preview or prefs
    return visual.uiMode=="classic" and "native" or visual.uiFont
end
function Theme.getCanvasFont()
    return prefs.uiMode=="classic" and "native" or prefs.canvasFont
end
-- Live map ownership always uses committed settings. A studio preview does
-- not take symbols away from a running vanilla edit or alter the save.
function Theme.getMapFont()
    return prefs.uiMode=="classic" and "native" or prefs.mapFont
end
function Theme.modernText(kind)
    return prefs.uiMode=="modern" and ((kind=="native" and prefs.modernNotes)
        or (kind=="pack" and prefs.modernPackText) or (kind=="label" and prefs.bigLabelStyle~="vanilla_print")) or false
end
function Theme.modernMode() return prefs.uiMode=="modern" end
Fonts.bind(Theme.getUIFont,Theme.density)
Theme.getPreferences=function() return copy(prefs) end
Theme.setPreferences=function(partial)
    local next,err=normalize(partial)
    if not next then return false,err end
    local prevRef=prefs.custom and prefs.custom.community
    local nextRef=next.custom and next.custom.community
    if next.modernTheme~=prefs.modernTheme or next.uiMode~=prefs.uiMode
        or (nextRef and nextRef.id)~=(prevRef and prevRef.id)
        or (nextRef and nextRef.version)~=(prevRef and prevRef.version) then
        assetRevision=assetRevision+1
    end
    prefs,resolved,committedStyle,committedPalette=next,nil,nil,nil
    revision=revision+1
    return true
end
Theme.setPreset=function(id)
    if id=="classic_vanilla" then return Theme.setPreferences({uiMode="classic"}) end
    if type(id)~="string" then return false,"unknown theme" end
    if Data.presets[id] and id~="classic_vanilla" then
        return Theme.setPreferences({uiMode="modern",modernTheme=id,custom=false})
    end
    for _,def in ipairs(Registry.listPresets()) do
        if def.id==id then
            return Theme.setPreferences({uiMode="modern",modernTheme=def.basePreset,
                density=def.density,sourceProfiles=def.sourceProfiles,custom={basePreset=def.basePreset,community={id=def.id,version=def.version}}})
        end
    end
    return false,"unknown theme"
end
function Theme.registerPreset(def)
    local ok,why=Registry.registerPreset(def)
    if ok then onProvidersChanged() end
    return ok,why
end
function Theme.refreshCommunityThemes()
    local ok,issues=Registry.refresh()
    if ok then onProvidersChanged() end
    return ok,issues
end
function Theme.listPresets() return Registry.listPresets() end
Theme.communityPresets=Theme.listPresets
function Theme.themeNameKey(id)
    if Data.presets[id] then return "UI_CML_Theme_"..id end
    for _,def in ipairs(Registry.listPresets()) do
        if def.id==id then return def.nameKey end
    end
    return "UI_CML_Theme_Missing"
end
-- Canvas objects store independent RGBA values. A Studio preview must never
-- leak into newly saved artwork. Keep unbacked strokes dark on a light map.
local function canvasPalette(c)
    local function intensity(v) return .21*v.r+.72*v.g+.07*v.b end
    local function rgba(v,a,limit)
        local light=intensity(v)
        local k=limit and light>limit and limit/light or 1
        return color(v.r*k,v.g*k,v.b*k,a)
    end
    local background=rgba(c.content2,.88)
    local note=c.fgPrimary
    if math.abs(intensity(note)-intensity(background))<.4 then
        note=intensity(background)>.5 and color(.04,.05,.07) or color(.98,.98,.98)
    end
    local ink=intensity(c.fgPrimary)<.55 and c.fgPrimary or c.content2
    return {ink=rgba(ink,1,.42),stroke=rgba(c.accent,1,.48),
        fill=rgba(c.accent,.24),background=background,noteInk=rgba(note,1)}
end
function Theme.getCanvasPalette()
    if prefs.uiMode=="classic" then return nil end
    syncRegistry()
    if not committedPalette then committedPalette=canvasPalette(resolve(prefs).colors) end
    return copy(committedPalette)
end
function Theme.resolveBigLabelStyle(cfg)
    -- Classic always prints. Keep the stored modern choice for the next switch.
    if cfg.uiMode=="classic" or cfg.bigLabelStyle=="vanilla_print" then
        return Data.bigLabelStyles.vanilla_print
    end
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
    syncRegistry()
    if not committedStyle then committedStyle=Theme.resolveBigLabelStyle(prefs) end
    return committedStyle
end
local function mix(a,b,k,alpha)
    return color(a.r+(b.r-a.r)*k,a.g+(b.g-a.g)*k,a.b+(b.b-a.b)*k,alpha or 1)
end
local function luma(c) return .21*c.r+.72*c.g+.07*c.b end
function Theme.resolveButton(role,state)
    state=state or {}
    local c=current().colors
    local selected=state.selected or role=="selected"
    local bg,hover,fg,edge,marker=c.content3,c.content4,c.fgPrimary,c.borderStrong,nil
    if role=="primary" then
        bg,fg=c.primaryBtnBg,c.primaryBtnFg
        hover=mix(bg,fg,.09);edge=bg
    elseif role=="danger" then
        bg,hover=mix(c.content2,c.danger,.11),mix(c.content2,c.danger,.19)
        fg,edge,marker=c.danger,c.danger,"danger"
    elseif role=="light" then
        bg,hover=mix(c.content4,c.content4,0,0),mix(c.content4,c.content4,0,.78)
    end
    if selected then
        bg,hover=mix(c.content2,c.accent,.16),mix(c.content2,c.accent,.23)
        fg,edge,marker=c.accent,c.accent,"selected"
    end
    if state.disabled then
        bg,fg=mix(c.content2,c.content4,.36),mix(c.fgSecondary,c.fgPrimary,.14)
        hover,edge,marker=bg,c.borderSubtle,"disabled"
    elseif math.abs(luma(fg)-luma(hover))<.39 then
        fg=math.abs(luma(c.fgPrimary)-luma(hover))>.39 and c.fgPrimary or Data.accentForeground(hover)
    end
    return {bg=bg,hover=hover,pressed=state.disabled and bg or mix(hover,fg,.075),
        fg=fg,border=edge,icon=fg,marker=marker,selected=selected}
end
Theme.paint=function(button,role,state)
    if not button then return button end
    Fonts.attach(button,nil,true)
    local style=Theme.resolveButton(role,state)
    button.backgroundColor=copy(style.bg)
    button.backgroundColorMouseOver=copy(style.hover)
    button.backgroundColorPressed=copy(style.pressed)
    button.borderColor=copy(style.border)
    button.textColor=copy(style.fg)
    if button.textureColor then button.textureColor=copy(style.icon) end
    if button.borderColorEnabled or button.backgroundColorEnabled then
        local enabled=state and state.disabled and Theme.resolveButton(role,{selected=state.selected}) or style
        button.borderColorEnabled=copy(enabled.border)
        button.backgroundColorEnabled=copy(enabled.bg)
    end
    button._cmlButtonStyle=style
    button._cmlThemeRevision=revision
    return button
end
return Theme
