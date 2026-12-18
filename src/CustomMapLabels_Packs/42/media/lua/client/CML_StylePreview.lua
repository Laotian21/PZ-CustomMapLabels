-- Render a detached focus sample through the normal ownership transaction.
-- Only scalar values and a registration token survive between frames.
local Engine=require("CML_Engine")
local Preview={}

function Preview.filter(ui,items)
    local w=ui and ui._cmlStyle
    if not w then return end
    w.live=nil
    local uid=w.model.base[w.model.focus].uid
    for i,item in ipairs(items) do
        if item.uid==uid then table.remove(items,i); break end
    end
end

local function apply(sym,s,mult)
    s.scale=s.scale*mult
    Engine.applySymbolProps(sym,s)
end

function Preview.render(ctx)
    local w=ctx.mapUI and ctx.mapUI._cmlStyle
    if not w then return end
    w.live,w.missing=nil,nil
    if not ctx.masterOn then return end
    local s=w.model:current()
    w.missing=s.kind=="texture" and not ctx.isTextureSymbolDefined(s.symbolId)
    if w.missing then return end
    local meta={uid=s.uid,kind=s.kind,packId=w.model.row.entry.packId,regionId=w.model.row.regionId,symbolId=s.id}
    local index
    local token={}
    local ok,err,fail=ctx.tracker:applyTransaction(ctx.symAPI,function(tx)
        local sym,record
        if s.kind=="text" then
            sym,record=tx.createTranslatedText(s.text,s.layerID,s.x,s.y,meta)
        else
            sym,record=tx.createTexture(s.symbolId,s.x,s.y,meta)
        end
        if not sym then return false end
        apply(sym,s,ctx.scaleMultiplier)
        if not tx.finalize(sym) then return false end
        index=ctx.symAPI:getSymbolCount()-1
        if index>=0 and ctx.symAPI:getSymbolByIndex(index)~=sym then
            -- Some API versions group symbols by layer instead of appending.
            local last=index
            index=-1
            for i=0,last-1 do
                if ctx.symAPI:getSymbolByIndex(i)==sym then index=i; break end
            end
        end
        if index<0 then return false end
        record.styleToken=token
        return true
    end)
    if ok then
        w.live={token=token,index=index,x=s.x,y=s.y,uid=s.uid,mult=ctx.scaleMultiplier}
    else
        ctx.stats.rollbackFailures=(ctx.stats.rollbackFailures or 0)+(fail or 0)
        ctx.addRenderDiag("warning","STYLE_SAMPLE_FAILED",meta.packId,s.uid,err)
    end
end

-- Never rebind a moved symbol's base fingerprint. Positions and target
-- switches go through a normal rebuild, once at the end of the gesture.
local function update(w,s)
    local handle=w.live
    local api=Engine._resolveMapSymbolsAPI(w.map)
    if not api or handle.index>=api:getSymbolCount() then return false end
    local sym=api:getSymbolByIndex(handle.index)
    local tracker=Engine._tracker
    local rec=tracker.owned[sym]
    if not rec or rec.styleToken~=handle.token or not tracker:isOwned(api,sym) then return false end
    local ok=pcall(apply,sym,s,handle.mult)
    -- Recheck ownership even on a partial setter failure.
    local valid=tracker:finalize(api,sym)
    return valid and ok
end

function Preview.change(w,finish)
    local s=w.model:current()
    local h=w.live
    if h and h.uid==s.uid and h.x==s.x and h.y==s.y then
        local ok,updated=pcall(update,w,s)
        if ok and updated then return end
        w.live=nil
    end
    if finish then
        w.live=nil
        Engine.markDirty(false)
    end
end

return Preview
