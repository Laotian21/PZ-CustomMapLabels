if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end
local real=require
local packs={guide={packId="guide",guide={doc={items={}}},regionsById={r1={name={en="North",cn="Bei"},symbols={{id="s1"}}}}}}
function require(k)
    if k=="CML_PackManager" then
        return {getPack=function(id) local p=packs[id];return p,p and "file" or nil,p and "guide.json" or nil end,
            getPacks=function() return {{packId="guide",pack=packs.guide,source="file",sourceId="guide.json",rawText="stable"}} end}
    end
    if k=="CML_PackSession" then return {open=function() return {active=true} end,diff=function() return {ok=true} end,commit=function() return true end,discard=function() return true end} end
    return real(k)
end
local Draft=require("CML_PackDraft")
local p=assert(Draft.policy("guide"));assert(p.canEdit and p.canSaveInPlace and not p.readOnly and p.mode=="guide")
local q=assert(Draft.preview("guide","r1"));assert(not q.readOnly and q.symbolCount==1)
assert(Draft.begin("map","guide","r1"))
print("P3.27b local guide in-place policy PASS")
