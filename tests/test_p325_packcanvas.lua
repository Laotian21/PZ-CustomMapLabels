-- P3.27b uses the shared canvas runtime. The old second canvas is gone.
if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end
if io and io.open then
    local f=io.open("src/CustomMapLabels_Packs/42/media/lua/client/CML_PackCanvas.lua","rb")
    assert(f==nil,"legacy CML_PackCanvas.lua must be deleted")
    if f then f:close() end
end
local Session=require("CML_PackSession")
assert(type(Session.open)=="function" and type(Session.diff)=="function" and type(Session.discard)=="function")
print("P3.27b unified pack session replacement PASS")
