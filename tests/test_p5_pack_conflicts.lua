if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local E=require("CML_PackExporter")
local C=require("CML_PackConflicts")
local function eq(a,b,msg) assert(a==b,(msg or "").." expected "..tostring(b).." got "..tostring(a)) end
local function has(res,action,reason)
    for _,d in ipairs(res.decisions or {}) do
        if d.action==action and (not reason or d.reason==reason) then return d end
    end
end
local function text(x,y,s,extra)
    local t={kind="text",x=x,y=y,text=s,layerID="text-note",id="legacy"}
    if extra then for k,v in pairs(extra) do t[k]=v end end
    return t
end
local function icon(x,y,id,extra)
    local t={kind="texture",x=x,y=y,symbolId=id,id="legacy"}
    if extra then for k,v in pairs(extra) do t[k]=v end end
    return t
end
-- Different text near the same point is preserved by default.
do
    local r=E.mergeSymbols({text(100,100,"1F Pharmacy")},{text(100.4,100.3,"2F Warehouse")})
    eq(r.replacedCount,0,"changed text does not replace")
    eq(r.addedCount,1,"changed text coexists")
    eq(#r.items,2,"changed text keeps both")
    assert(has(r,C.ACTION_COEXIST,"no_exact_payload"))
end
-- Exact text and layer, with one candidate, is a conservative automatic update.
do
    local r=E.mergeSymbols({text(100,100,"Pharmacy",{r=0})},{text(100,100,"Pharmacy",{r=0})})
    eq(r.replacedCount,1,"same text unique replaces")
    eq(r.addedCount,0,"same text is not added")
    eq(#r.items,1,"same text leaves one item")
    assert(has(r,C.ACTION_REPLACE,"same_payload_unique"))
end
-- Explicit matching source keys prove an authored text update even when the body changes.
do
    local r=E.mergeSymbols({text(100,100,"Old",{sourceKey="native-7"})},
        {text(100.2,100.1,"Updated",{sourceKey="native-7"})})
    eq(r.replacedCount,1,"strong source evidence permits same-origin update")
    assert(has(r,C.ACTION_REPLACE,"proven_source_unique"))
end
-- A second nearby object makes even an exact-content candidate ambiguous.
do
    local r=E.mergeSymbols({text(100,100,"Depot"),text(100.2,100.1,"1F Pharmacy")},
        {text(100.1,100.1,"Depot")})
    eq(r.replacedCount,0,"nearby competing object prevents automatic replacement")
    eq(r.addedCount,1,"ambiguous row remains separate")
    assert(has(r,C.ACTION_COEXIST,"ambiguous_candidate"))
end
-- Different icons never replace each other.
do
    local r=E.mergeSymbols({icon(100,100,"House")},{icon(100.4,100.3,"Apple")})
    eq(r.replacedCount,0,"other icon does not replace")
    eq(#r.items,2,"other icon coexists")
end
-- Candidate references in public decisions point to original source positions.
do
    local r=E.mergeSymbols({false,text(100,100,"Depot")},{text(100.2,100.1,"New label")})
    local d=has(r,C.ACTION_COEXIST,"no_exact_payload")
    assert(d,"candidate decision exists")
    eq(d.candidates[1],2,"candidate source index survives invalid base filtering")
    eq(d.candidateBaseIndices[1],1,"normalized base index is also available")
    eq(d.candidateEligibleIndices[1],1,"planner index is retained for diagnostics")
end
-- Explicit user choice can target a nearby icon with a different symbol ID.
do
    local r=E.mergeSymbols({icon(100,100,"House")},{icon(100.2,100.1,"Apple")},
        {decisions={[1]={action="replace",baseIndex=1}}})
    eq(r.replacedCount,1,"explicit icon replacement applied")
    eq(#r.items,1,"explicitly chosen icon target replaced")
end
-- Two exact candidates are ambiguous and remain coexisting.
do
    local r=E.mergeSymbols({text(100,100,"Depot"),text(100.8,100.5,"Depot")},{text(100.4,100.2,"Depot")})
    eq(r.replacedCount,0,"ambiguous candidates do not replace")
    eq(r.addedCount,1,"ambiguous candidate is added")
    assert(has(r,C.ACTION_COEXIST,"ambiguous_candidate"))
end
-- Two new rows cannot claim one old row. The first exact row replaces, the second coexists.
do
    local r=E.mergeSymbols({text(100,100,"Depot")},{text(100,100,"Depot"),text(100.3,100.2,"Depot")})
    eq(r.replacedCount,1,"one base is claimed once")
    eq(r.addedCount,1,"second player row coexists")
    eq(#r.items,2,"one replacement plus one new row")
end
-- Explicit source and region evidence block automatic cross-source updates.
do
    local r=E.mergeSymbols({text(100,100,"Depot",{sourceKey="pack-A",regionId="north"})},
        {text(100.2,100.1,"Depot",{sourceKey="pack-B",regionId="south"})})
    eq(r.replacedCount,0,"cross-source row does not replace")
    eq(#r.items,2,"cross-source row coexists")
    assert(has(r,C.ACTION_COEXIST,"source_mismatch") or has(r,C.ACTION_COEXIST,"cross_region"))
end
-- A locked base row is retained, and a failed revalidation is also retained.
do
    local locked=C.merge({text(100,100,"Depot",{locked=true})},{text(100,100,"Depot")})
    eq(locked.replaced,0,"locked row does not replace")
    assert(has(locked,C.ACTION_COEXIST,"locked"))
    local calls=0
    local stale=C.merge({text(100,100,"Depot")},{text(100,100,"Depot")},{revalidate=function() calls=calls+1;return false,"revision_changed" end})
    eq(calls,1,"revalidation called")
    eq(stale.replaced,0,"stale row does not replace")
    assert(has(stale,C.ACTION_COEXIST,"revision_changed"))
end
-- Explicit decisions can replace a changed text, skip it, or force coexistence.
do
    local forced=E.mergeSymbols({text(100,100,"Old")},{text(100.2,100.1,"New")},{decisions={[1]={action="replace",baseIndex=1}}})
    eq(forced.replacedCount,1,"explicit replacement applied")
    assert(has(forced,C.ACTION_REPLACE,"explicit_replace"))
    local skipped=E.mergeSymbols({text(100,100,"Old")},{text(100.2,100.1,"New")},{decisions={[1]={action="skip"}}})
    eq(skipped.skippedCount,1,"explicit skip recorded")
    eq(#skipped.items,1,"explicit skip keeps base")
    local coexist=E.mergeSymbols({text(100,100,"Old")},{text(100.2,100.1,"New")},{decisions={[1]={action="coexist"}}})
    eq(coexist.addedCount,1,"explicit coexist adds row")
    assert(has(coexist,C.ACTION_COEXIST,"explicit_coexist"))
end
-- IDs and order are not source proof. Same ID with changed body remains coexistence.
do
    local r=E.mergeSymbols({text(100,100,"Old")},{text(100.2,100.1,"New")})
    eq(r.replacedCount,0,"legacy IDs do not prove origin")
    assert(r.decisions[1].playerIndex==1 and r.decisions[1].playerX~=nil and r.decisions[1].baseX~=nil)
end
do
    for _,style in ipairs({{r=1},{rotation=15},{scale=2},{applyZoom=false},{anchorY=0}}) do
        local player=text(1,1,"A",{r=0,g=0,b=0,a=1,scale=1,rotation=0,anchorX=0.5,anchorY=0.5,matchPerspective=false,applyZoom=true,minZoom=0,maxZoom=24})
        for k,v in pairs(style) do player[k]=v end
        local base=text(1,1,"A",{r=0,g=0,b=0,a=1,scale=1,rotation=0,anchorX=0.5,anchorY=0.5,matchPerspective=false,applyZoom=true,minZoom=0,maxZoom=24})
        local r=E.mergeSymbols({base},{player})
        assert(has(r,C.ACTION_COEXIST,"style_mismatch"))
    end
    local rounded=E.mergeSymbols({text(100,100,"Same")},{text(100.004,100,"Same")})
    eq(rounded.replacedCount,1,"coordinates equal at export precision may deduplicate")
    local shifted=E.mergeSymbols({text(100,100,"Same")},{text(100.04,100,"Same")})
    eq(shifted.replacedCount,0,"same payload at changed position remains separate")
    assert(has(shifted,C.ACTION_COEXIST,"position_mismatch"))
    local uncertain=C.merge({text(0,0,"A"),text(0.7,0,"Other")},{text(0.6,0,"A"),text(0.8,0,"A")})
    -- First player is ambiguous and coexists, so neither original base is claimed.
    eq(uncertain.replaced,0,"all nearby base rows prevent auto-dedup")
    eq(uncertain.coexist,2,"all incoming rows remain visible")
    local b,p={text(0,0,"A")},{text(0,0,"A")}
    eq(C.merge(b,p,{playerSourceKey="x"}).replaced,0,"missing source")
    eq(C.merge(b,p,{playerRegionId="x"}).replaced,0,"missing region")
    eq(C.merge(b,p,{decisions={{action="replace",eligibleIndex=9}}}).replaced,0,"wrong eligible index")
    eq(C.merge(b,{false}).skipped,1,"invalid player")
    local across={text(1.25,0,"A"),text(-0.1,0,"A"),text(0,0,"A")}
    local result=C.merge(across,p)
    eq(table.concat(result.decisions[1].candidates,","),"1,2,3","cell order")
    eq(C.merge(across,p,{epsilon=0}).decisions[1].baseIndex,3,"zero radius")
    local base,players={},{}
    for i=1,2000 do base[i]=text(i*10,0,"A");players[i]=text(i*10,0,"A") end
    eq(C.merge(base,players).replaced,2000,"sparse region")
end
print("PASS P5b conservative merge conflicts, explicit decisions, locks and revalidation")
