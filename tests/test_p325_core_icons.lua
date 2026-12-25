-- P3.25 icon catalog contract. The catalog must remain safe when B42 registry is absent.
if package and package.path then package.path="D:/github/PZ-CustomMapLabels/src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
MapSymbolDefinitions={getInstance=function() return {getSymbolById=function(_,id)
    if id=="Apple" then return {getTexturePath=function() return "media/ui/apple.png" end,getWidth=function() return 32 end,getHeight=function() return 32 end} end
end} end}
local C=require("CML_IconCatalog")
assert(C.get("Apple") and C.get("Apple").available)
assert(C.get("DefinitelyMissing") == nil)
local ok,item=C.register("DefinitelyMissing",{source="third_party",category="third_party"}); assert(ok and item.missing and item.source=="third_party")
assert(#C.list("apple") == 1)
assert(C.noteRecent("Apple")); assert(#C.recent()==1)
assert(C.toggleFavorite("Apple") == true and C.isFavorite("Apple"))
assert(C.setColor("Apple",{r=1,g=.5,b=0,a=1}) and C.color("Apple").r==1)
local old=MapSymbolDefinitions
MapSymbolDefinitions=nil
local ok2,x=C.register("NoRegistry",{source="third_party"}); assert(ok2 and x.missing)
MapSymbolDefinitions=old
print("p325_core_icons: ok")
