if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local real=require
local packs={
    standard={packId="standard",regionsById={r1={name={en="North",cn="North Area"},symbols={{}}}}},
    guide={packId="guide",guide=true,regionsById={r1={name="Guide",symbols={}}}},
}
local calls={}
function require(k)
    if k=="CML_PackManager" then
        return {getPack=function(id) local p=packs[id]; if not p then return nil end; return p,p.guide and "file" or (id=="standard" and "file" or "api"),id..".json" end}
    end
    if k=="CML_PackEditor" then
        return {
            unlockRegion=function(map,id,reg,opts) calls.unlock={map=map,id=id,reg=reg,opts=opts}; return true,"ok" end,
            computeEditDiff=function(map,opts) calls.diff={map=map,opts=opts}; return {ok=true} end,
            saveAndRelock=function(map,opts) calls.save={map=map,opts=opts}; return true,nil,{filename="x.json",targetPackId="x",originalPackId="base"},{ok=true} end,
            discardAndRelock=function(map,opts) calls.discard={map=map,opts=opts}; return true end,
        }
    end
    return real(k)
end
local Draft=require("CML_PackDraft")
local p=assert(Draft.policy("standard")); assert(p.canEdit and p.canSaveInPlace and not p.readOnly and p.mode=="standard_draft")
local a=assert(Draft.policy("guide")); assert(a.readOnly and not a.canEdit and a.canDerive and a.mode=="guide_read_only")
local q=assert(Draft.preview("standard","r1")); assert(q.symbolCount==1 and not q.requiresNewFile)
local ok=assert(Draft.begin("map","standard","r1")); assert(calls.unlock.opts.draftPolicy=="standard_draft")
local guideOk=assert(Draft.begin("map","guide","r1")); assert(guideOk and calls.unlock.opts.draftPolicy=="guide_read_only")
local d=assert(Draft.diff("map")); assert(calls.diff.opts.strictDisk==true)
local s,saveErr,saveReview=Draft.save("map"); assert(s==true and not saveErr and calls.save and saveReview.derived==true)
assert(Draft.discard("map")); assert(calls.discard)
local cap=Draft.bannerCapabilities(); assert(cap.canvasEditing and cap.sourceReview and cap.safeDerivedGuide)
print("P3.25 pack draft core PASS")
