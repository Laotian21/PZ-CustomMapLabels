if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local Registry=require("CML_ThemeRegistry")
local Theme=require("CML_Theme")
local def={id="author.skin",version=1,basePreset="obsidian",nameKey="UI_CML_Theme_author_skin",
    colors={accent="#123456"},assets={emblemBadge={path="media/ui/author/badge.png",width=32,height=32}}}
assert(Registry.registerPreset(def))
assert(Theme.setPreset("author.skin"))
local prefs=Theme.getPreferences()
assert(prefs.modernTheme=="obsidian" and prefs.custom and prefs.custom.community.id=="author.skin")
assert(Theme.current().id=="author.skin")
local palette=Theme.getCanvasPalette()
assert(palette.ink and palette.fill and palette.background)
assert(palette.ink.r and palette.fill.r and palette.background.r)
assert(not Theme.setPreset("missing.skin"))
assert(Theme.setPreset("atlas_light") and Theme.current().id=="atlas_light")
assert(Theme.setPreset("classic_vanilla") and Theme.isClassic())
print("P5 theme runtime passed")
