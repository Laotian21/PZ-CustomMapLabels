-- P3.15 personal perspective override checks. Pure ASCII Lua source.
if package and package.path then package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;" .. package.path end
local Personal = require("CML_PersonalLabels")
local function ok(v,m) if not v then error(m) end end

ok(Personal.valid({groundOverride=true}), "ground override accepts true")
ok(Personal.valid({groundOverride=false}), "ground override accepts false")
ok(Personal.valid({cn="Local",groundOverride=true}), "ground override can share text patch")
ok(not Personal.valid({groundOverride=1}), "ground override rejects non boolean")
ok(not Personal.valid({groundOverride="true"}), "ground override rejects string")
local props={}
Personal.apply(props,{groundOverride=true})
ok(props.groundOverride==true, "apply true override")
Personal.apply(props,{groundOverride=false})
ok(props.groundOverride==false, "apply false override")
local memory={}
local store={}
function store:exists(k) return memory[k]~=nil end
function store:writer(k)
    return {write=function(self,s) memory[k]=s end,close=function() end}
end
function store:reader(k)
    local s=memory[k]
    return {readLine=function() local result=s;s=nil;return result end,close=function() end}
end
function getModStorage() return store end
local row={scope="vanilla",id="10754_9926",key="MapLabel_Muldraugh"}
Personal.reset()
local first=Personal.snapshot()
ok(Personal.save(row,{groundOverride=false},first),"save horizontal override")
Personal.reset()
ok(Personal.get(row.scope,row.id,row.key).groundOverride==false,"read back explicit false")
ok(not Personal.save(row,{groundOverride=true},first),"stale editor cannot overwrite a new choice")
ok(Personal.save(row,{groundOverride=true},Personal.snapshot()),"change to ground")
Personal.reset()
ok(Personal.get(row.scope,row.id,row.key).groundOverride==true,"read back explicit true")
ok(Personal.save(row,{},Personal.snapshot()),"return to category default")
Personal.reset()
ok(Personal.get(row.scope,row.id,row.key)==nil,"default does not leave a sparse override")
for path in pairs(memory) do ok(path:find("personal_labels_",1,true)==1,"write only personal slots") end
print("test_p315_personal: all assertions passed")
