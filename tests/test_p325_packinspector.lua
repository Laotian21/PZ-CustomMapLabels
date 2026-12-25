if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end
local Props=require("CML_CanvasProperties")
local Toolbar=require("CML_CanvasToolbar")
assert(type(Props.open)=="function")
assert(type(Toolbar.open)=="function")
assert(Props.openPack==nil and Toolbar.openPack==nil and Toolbar.openPackIcons==nil)
print("P3.27b unified inspector and toolbar contract PASS")
