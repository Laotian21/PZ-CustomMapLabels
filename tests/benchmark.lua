-- Optional KahluaRunner third argument. Uses only the P3 test fixtures.
-- Timings are VM milliseconds, not GPU frame times or actual disk I/O.
local h=...
local pm=require("CML_PackManager")
local editor=require("CML_PackEditor")
local engine=require("CML_Engine")
local exporter=require("CML_PackExporter")
local selection=require("CML_SelectionTool")
local storage=require("CML_Storage")
local json=require("CML_Json")
local options=require("CML_Options")
local oldGet=options.get
options.get=function(key)
    if key=="enableVanillaExtra" or key=="discoverMaps" then return false end
    if key=="hideCovered" or key=="masterSwitch" then return true end
    return oldGet(key)
end
local function measure(fn,n)
    local t=benchClock()
    for i=1,(n or 1) do fn(i) end
    return (benchClock()-t)/(n or 1)
end
local function ms(v) return math.floor(v*1000+0.5)/1000 end
local function median(fn,n)
    local times={}
    for i=1,(n or 3) do times[i]=measure(fn) end
    table.sort(times)
    return times[math.floor(#times/2)+1]
end
local function scope(id)
    return {type="mod",modIds={id},center={x=10400,y=9600}}
end
local function build(n)
    local packs={}
    for first=1,n,2000 do
        local pid="bench"..tostring(#packs+1)
        local symbols=json.array()
        for j=first,math.min(n,first+1999) do
            local s={id="mark"..j,x=10050+(j%100)*9,y=9250+math.floor(j/100)*9}
            if j%2==0 then s.kind="texture";s.symbolId="House"
            else s.kind="text";s.text="Shop "..j end
            symbols[#symbols+1]=s
        end
        packs[#packs+1]={schemaVersion=1,packId=pid,name="Bench",version="1.0.0",defaultEnabled=true,
            regions={{id="r",name="City",defaultEnabled=true,scope=scope("TopMod"),symbols=symbols}}}
    end
    return packs
end
local function run(n,overlap)
    local lock,states
    storage.setBackend({kind="memory",listPacks=function() return {} end,
        readStates=function() return states end,writeStates=function(s) states=s;return true end,
        readEditingLock=function() return lock end,writeEditingLock=function(s) lock=s;return true end})
    pm.reset()
    engine.resetSession()
    editor.setSaveContextProvider(function()
        return {saveName="Bench",serverKey="singleplayer",characterKey="A"}
    end)
    local ui,symbols,api=h.reset(overlap)
    ISWorldMap_instance=ui
    local note=h.make("text",10060,9270,{tran="private"})
    symbols[1]=note
    local packs=build(n)
    local load=measure(function()
        for _,p in ipairs(packs) do assert(pm.registerPack(p,"bench")) end
    end)
    packs=nil
    local function sync()
        assert(engine.sync(ui))
        assert(engine.getTrackedCount()==n,"tracked "..engine.getTrackedCount().." expected "..n)
        assert(#symbols==n+1 and symbols[1]==note and note:isUserDefined())
    end
    local first=measure(sync)
    local owner,cell=require("CML_MapIndex").at(10180,9510)
    assert(owner and owner.modId=="TopMod" and #cell.maps==(overlap and 2 or 1),"invalid benchmark coverage")
    local heap0=benchHeap()
    local rebuild=median(sync)
    local pan=measure(function(i)
        ui.dragging=true
        ui._mx=i%900
        api.getZoomF=function() return 10+(i%40)/10 end
        ui:prerender()
        ui:render()
        ui.dragging=false
    end,120)
    local scan=median(function()
        local result=exporter.scanSymbols(h.api,nil,{fullMap=true})
        assert(result.complete and result.matchedTotal==1)
    end)
    local reopen=measure(function()
        ui:close()
        ui:ShowWorldMap()
        assert(#symbols==n+1 and symbols[1]==note and engine.getTrackedCount()==n)
    end,8)
    local delta=benchHeap()-heap0
    local off=measure(function()
        assert(pm.setPackEnabled("bench1",false))
        assert(engine.sync(ui))
        assert(engine.getTrackedCount()==n-math.min(n,2000))
    end)
    local on=measure(function() assert(pm.setPackEnabled("bench1",true));sync() end)
    local edit,outline,selectScan,wall,slices,freeze=0,0,0,0,0,0
    local withOutline,withoutOutline=0,0
    if not overlap then
        local ok,why=editor.unlockRegion(ui,"bench1","r")
        assert(ok,tostring(why))
        edit=median(function()
            local d=editor.computeEditDiff(ui)
            assert(d.ok and d.complete and d.unchanged==math.min(n,2000) and not d.personalConflict,tostring(d.err))
        end)
        assert(editor.discardAndRelock(ui))
        assert(symbols[1]==note and #symbols==n+1)
        engine.resetSession()
        pm.reset()
        for i=#symbols,1,-1 do symbols[i]=nil end
        for i=1,n do
            local s=h.make("text",10050+(i%100)*9,9250+math.floor(i/100)*9,{tran="Note "..i})
            s.renderOutline=h.outline
            symbols[i]=s
        end
        assert(selection.start(ui))
        local session=ui._cmlSelectionSession
        session.ops={assert(exporter.makeRectOp("add",10000,9000,11500,10500))}
        session.revision=session.revision+1
        local function render() selection.render(ui) end
        repeat
            local elapsed=measure(render)
            selectScan=math.max(selectScan,elapsed)
            wall=wall+elapsed
            slices=slices+1
            assert(slices<1000)
        until not session.cachedScan.pending
        assert(session.cachedScan.matchedTotal==n)
        outline=median(render,5)
        freeze=measure(function()
            local done=exporter.scanSymbols(h.api,session.ops,{skipFingerprint=true})
            assert(done.complete and done.matchedTotal==n and done.exportedCount==math.min(n,2000))
        end)
        local function full(skip)
            local result=exporter.scanSymbols(h.api,nil,{fullMap=true,skipFingerprint=skip})
            assert(result.complete and result.matchedTotal==n and result.exportedCount==math.min(n,2000))
            assert((result.items[1].fp==nil)==skip)
        end
        withOutline=median(function() full(false) end)
        withoutOutline=median(function() full(true) end)
        selection.stop(ui)
    end
    print("BENCH "..table.concat({overlap and "overlap" or "single",n,ms(load),ms(first),ms(rebuild),
        ms(pan),ms(reopen),ms(scan),ms(off),ms(on),ms(edit),ms(selectScan),ms(outline),ms(delta),ms(wall),slices,ms(freeze),ms(withOutline),ms(withoutOutline)},","))
end
print("BENCH layout,n,register,first,sync,pan,reopen,exportScan,off,on,editDiff,maxSlice,outline,heapDeltaKiB,totalPreview,slices,freeze,fullWithFp,fullDialog")
run(50,false)
for _,n in ipairs({100,500,2000,5000}) do
    run(n,false)
    run(n,true)
end
print("BENCH PASS")
