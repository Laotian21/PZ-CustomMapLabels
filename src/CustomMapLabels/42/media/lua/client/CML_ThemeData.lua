-- Static P3.15 theme data. Pure ASCII and safe without UI initialization.
local Data={}
Data.schemaVersion=2
Data.categories={Town=true,Forest=false,POI=false,Building=false,Street=false,Water=false}
-- Perspective matching is independent from the outline category filter.  It
-- defaults on for every supported map layer, while the user can override a
-- single category without changing whether that category uses modern text.
Data.perspectiveCategories={Town=true,Forest=true,POI=true,Building=true,Street=true,Water=true}
function Data.validCategories(t)
    if type(t)~="table" then return false end
    for k in pairs(Data.categories) do if type(t[k])~="boolean" then return false end end
    for k in pairs(t) do if Data.categories[k]==nil then return false end end
    return true
end
Data.validPerspectiveCategories=Data.validCategories
Data.defaultUiMode="modern"
Data.defaultModernTheme="obsidian"
Data.classicModeId="classic_vanilla"
Data.densities={
    compact={rowHeight=30,padSm=6,padMd=10,padLg=14,gap=6,controlHeight=26},
    standard={rowHeight=38,padSm=8,padMd=14,padLg=18,gap=10,controlHeight=32},
    comfortable={rowHeight=46,padSm=10,padMd=18,padLg=22,gap=14,controlHeight=38},
}
local function color(hex,a)
    local h=tostring(hex or "#000000"):gsub("#","")
    return {r=(tonumber(h:sub(1,2),16) or 0)/255,
        g=(tonumber(h:sub(3,4),16) or 0)/255,
        b=(tonumber(h:sub(5,6),16) or 0)/255,a=a or 1,hex="#"..h:sub(1,6)}
end
Data.color=color
function Data.accentForeground(a)
    return color(a.r*.21+a.g*.72+a.b*.07>.52 and "#111318" or "#FFFFFF")
end
local darkEdge=color("#171C26",.92)
function Data.labelEdge(r,g,b,halo)
    if r*.21+g*.72+b*.07>.72 and halo.r*.21+halo.g*.72+halo.b*.07>.72 then return darkEdge end
    return halo
end
local function rgba(r,g,b,a)
    return {r=r/255,g=g/255,b=b/255,a=a,hex=nil}
end
local function palette(raw)
    local p={}
    for k,v in pairs(raw) do p[k]=v end
    return p
end
local base="media/ui/cml/"
local function preset(id,mode,radius,opacity,grain,usePatch,useTexture,colors,frame,bg,emblem,watermark)
    return {id=id,mode=mode,radius=radius,panelOpacity=opacity,paperGrain=grain,
        useNinePatch=usePatch,useBgTexture=useTexture,colors=colors,
        customFrame=false,frameFillColor="#181B22",frameBorderColor="#FFFFFF",
        assets={ninePatchFrame=frame,bgTexture=bg,emblemBadge=emblem,watermark=watermark,panelBackdropSprite=nil,
            modalShadow=base.."widgets/modal_shadow_b42_9patch.png"}}
end
Data.presets={}
Data.presets.obsidian=preset("obsidian","dark",{panel=10,card=8,control=6,pill=999},0.94,false,true,true,
    palette({canvas=color("#0B0D11"),content1=color("#111318"),content2=color("#181B22"),content3=color("#20242E"),content4=color("#2A303D"),
        borderSubtle=rgba(255,255,255,0.08),borderStrong=rgba(255,255,255,0.16),fgPrimary=color("#F4F5F7"),fgSecondary=color("#A1A7B5"),fgMuted=color("#6B7280"),
        accent=color("#F59E0B"),accentFg=color("#111318"),primaryBtnBg=color("#F4F5F7"),primaryBtnFg=color("#0F1115"),success=color("#34D399"),
        warning=color("#FBBF24"),danger=color("#F87171"),info=color("#60A5FA")}),base.."frames/frame_obsidian_b42_9patch.png",base.."textures/tex_obsidian.png",base.."emblems/obsidian_mark.png")
Data.presets.atlas_dark=preset("atlas_dark","dark",{panel=6,card=5,control=4,pill=999},0.95,true,true,true,
    palette({canvas=color("#141210"),content1=color("#1C1917"),content2=color("#25211E"),content3=color("#2F2A25"),content4=color("#3B352E"),
        borderSubtle=rgba(197,165,114,0.18),borderStrong=rgba(197,165,114,0.34),fgPrimary=color("#F5EFE6"),fgSecondary=color("#BEB3A4"),fgMuted=color("#857A6C"),
        accent=color("#D97745"),accentFg=color("#1C1917"),primaryBtnBg=color("#D97745"),primaryBtnFg=color("#1A1512"),success=color("#6E9E75"),
        warning=color("#E0A84B"),danger=color("#D95D52"),info=color("#7DA3B8")}),base.."frames/frame_atlas_dark_b42_9patch.png",base.."textures/tex_atlas_dark.png",base.."emblems/wax_seal.png",base.."emblems/compass.png")
Data.presets.atlas_light=preset("atlas_light","light",{panel=6,card=5,control=4,pill=999},0.95,true,true,true,
    palette({canvas=color("#DFD6C3"),content1=color("#EFE9DC"),content2=color("#E6DEC9"),content3=color("#DCD2BA"),content4=color("#CFC4A8"),
        borderSubtle=rgba(56,45,34,0.14),borderStrong=rgba(56,45,34,0.28),fgPrimary=color("#261F18"),fgSecondary=color("#594D3F"),fgMuted=color("#857664"),
        accent=color("#B44C2E"),accentFg=color("#FFFDF8"),primaryBtnBg=color("#2A221B"),primaryBtnFg=color("#F7F1E5"),success=color("#2D6A4F"),
        warning=color("#A16207"),danger=color("#B91C1C"),info=color("#2C5E7A")}),base.."frames/frame_atlas_light_b42_9patch.png",base.."textures/tex_parchment.png",base.."emblems/wax_seal.png",base.."emblems/compass.png")
Data.presets.stealth=preset("stealth","dark",{panel=8,card=6,control=5,pill=999},0.84,false,true,true,
    palette({canvas=color("#091017"),content1=color("#0E1722"),content2=color("#142130"),content3=color("#1B2C40"),content4=color("#243952"),
        borderSubtle=rgba(125,211,252,0.14),borderStrong=rgba(125,211,252,0.28),fgPrimary=color("#EBF4FF"),fgSecondary=color("#93AFCB"),fgMuted=color("#5E7B99"),
        accent=color("#38BDF8"),accentFg=color("#08121C"),primaryBtnBg=color("#38BDF8"),primaryBtnFg=color("#08121C"),success=color("#2DD4BF"),
        warning=color("#FB923C"),danger=color("#FB7185"),info=color("#38BDF8")}),base.."frames/frame_stealth_b42_9patch.png",base.."textures/tex_obsidian.png",base.."emblems/stealth_reticle.png")
Data.presets.classic_vanilla=preset("classic_vanilla","classic",{panel=0,card=0,control=0,pill=0},0.92,false,false,false,
    palette({canvas=color("#121212"),content1=color("#1B1B1B"),content2=color("#262626"),content3=color("#333333"),content4=color("#3A3A3A"),
        borderSubtle=rgba(160,160,160,0.35),borderStrong=rgba(210,210,210,0.55),fgPrimary=color("#E6E6E6"),fgSecondary=color("#B3B3B3"),fgMuted=color("#808080"),
        accent=color("#C8D6B9"),accentFg=color("#111111"),primaryBtnBg=color("#2D4A3E"),primaryBtnFg=color("#F2F2F2"),success=color("#78C27A"),
        warning=color("#E6B85C"),danger=color("#D96B6B"),info=color("#7AAAD9")}),nil,nil)
Data.bigLabelStyles={
    modern_halo={id="modern_halo",haloColor=color("#F5F3EC",0.92),haloThicknessPx=5,
        haloThicknessPreset="standard",haloThicknessScale={none=0,thin=.075,standard=.105,bold=.145},
        splitModAndVanilla=true,showBilingualSubtitle=false,mapShadow=false,
        matchPerspective=true,matchPerspectiveCategories=Data.perspectiveCategories},
    modern_clean={id="modern_clean",haloColor=color("#000000",0),haloThicknessPx=0,
        haloThicknessPreset="none",haloThicknessScale={none=0},
        splitModAndVanilla=true,showBilingualSubtitle=false,mapShadow=false,
        matchPerspective=true,matchPerspectiveCategories=Data.perspectiveCategories},
    vanilla_print={id="vanilla_print",haloColor=color("#000000",0),haloThicknessPx=0,
        showBilingualSubtitle=false,mapShadow=false},
}
-- Persist only RGB strings. Opacity belongs to the rendering style.
Data.defaultProfiles={
    vanilla={followMapColor=true,textColor="#1A1D24",haloColor="#F5F3EC"},
    mod={followMapColor=false,textColor="#164E63",haloColor="#FDF4D7"},
}
Data.bigLabelStyles.modern_halo.sourceProfiles=Data.defaultProfiles
Data.bigLabelStyles.modern_clean.sourceProfiles=Data.defaultProfiles
function Data.validLabelStyle(id)
    return type(id)=="string" and (id=="follow" or Data.bigLabelStyles[id]~=nil)
end
function Data.validThickness(v)
    return type(v)=="string" and Data.bigLabelStyles.modern_halo.haloThicknessScale[v]~=nil
end
local function rgb(v)
    return type(v)=="string" and v:match("^#%x%x%x%x%x%x$")~=nil
end
function Data.validProfiles(v)
    if type(v)~="table" then return false end
    for k in pairs(v) do if not Data.defaultProfiles[k] then return false end end
    for id,default in pairs(Data.defaultProfiles) do
        local p=v[id]
        if type(p)~="table" or type(p.followMapColor)~="boolean"
            or not rgb(p.textColor) or not rgb(p.haloColor) then return false end
        for k in pairs(p) do if default[k]==nil then return false end end
    end
    return true
end
Data.fontIds={"native","ink","rice","reed","slate"}
local fontSet={}
for _,id in ipairs(Data.fontIds) do fontSet[id]=true end
function Data.validFont(id) return type(id)=="string" and fontSet[id]==true end
Data.fontSources={"uiFont","mapFont","notesFont","packFont","canvasFont"}
local fontSources={}
for _,key in ipairs(Data.fontSources) do fontSources[key]=true end
function Data.isFontSource(key) return fontSources[key]==true end
function Data.validFontSource(id) return id=="follow" or Data.validFont(id) end
function Data.hasUnifiedFonts(prefs)
    if prefs.unifiedFont~=nil or prefs.notesFont~=nil or prefs.packFont~=nil then return true end
    for _,key in ipairs(Data.fontSources) do if prefs[key]=="follow" then return true end end
    return false
end
Data.fontProfiles={vanilla={id="vanilla"},noto_sans={id="noto_sans"},wenkai={id="wenkai"},signage={id="signage"}}
return Data
