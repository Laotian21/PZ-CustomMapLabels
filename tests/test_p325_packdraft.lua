if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local real=require
local packs={
    standard={packId="standard",regionsById={r1={name={en="North",cn="North"},symbols={}}}},
    guide={packId="guide",guide=true,regionsById={r1={name="Guide",symbols={}}}},
}
function require(k)
    if k=="CML_PackManager" then
        return {getPack=function(id) local p=packs[id]; if not p then return nil end; return p,"file",id..".json" end,
            getPacks=function() local out={};for id,p in pairs(packs) do out[#out+1]={packId=id,pack=p,source="file",sourceId=id..".json",rawText="{}"} end;return out end}
    end
    if k=="CML_PackSession" then return {open=function() return {active=true} end,diff=function() return {ok=true} end,commit=function() return true end,discard=function() return true end} end
    return real(k)
end
local Draft=require("CML_PackDraft")
local p=assert(Draft.policy("standard"));assert(p.canEdit and p.canSaveInPlace and not p.readOnly and p.mode=="standard_draft")
local g=assert(Draft.policy("guide"));assert(g.canEdit and g.canSaveInPlace and not g.readOnly and g.mode=="guide")
local q=assert(Draft.preview("standard","r1"));assert(q.symbolCount==0 and not q.requiresNewFile)
assert(Draft.begin("map","standard","r1"))
assert(Draft.diff("map").ok)
assert(Draft.save("map"))
assert(Draft.discard("map"))
print("P3.27b pack draft policy and session handoff PASS")
