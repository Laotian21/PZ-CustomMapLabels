if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Manager=require("CML_PackManager")
local Session=require("CML_PackSession")
local ui={}
Manager.reset()
assert(Manager.setSessionHiddenRegion(ui,"pack_a","region_1","tok1"))
local m=assert(Manager.getSessionHiddenRegion(ui))
assert(m.packId=="pack_a" and m.regionId=="region_1" and m.token=="tok1")
assert(not Manager.clearSessionHiddenRegion(ui,"wrong"))
assert(Manager.clearSessionHiddenRegion(ui,"tok1") and not Manager.getSessionHiddenRegion(ui))
assert(Session.get(nil)==nil)
print("P3.27b session mask contract PASS")
