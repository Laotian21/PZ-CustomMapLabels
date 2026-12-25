if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local M=require("CML_NativeMigration")
local files={}
M.setBackend({read=function(p) return files[p] end,write=function(p,v) files[p]=v;return true end,delete=function(p) files[p]=nil;return true end})
local removed={}
local ok,j= M.begin({{id="a",kind="text",text="A"},{id="b",kind="icon",symbolId="Apple"}},
    {saveHash="saveA",batchId="batch1",remove=function(item) removed[#removed+1]=item.id;return true end})
assert(ok and j.status=="cleaned" and #removed==2)
local saved=assert(M.read("saveA","batch1")); assert(saved.status=="cleaned" and #saved.items==2)
local restored=0
assert(M.restore(saved,function(item) restored=restored+1;return true end) and restored==2)
local failed=M.begin({{id="c"}},{saveHash="saveA",batchId="batch2",remove=function() return false end})
assert(not failed)
print("P3.27c native migration transaction PASS")
